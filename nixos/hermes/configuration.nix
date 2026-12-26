# hermes — Hermes Agent trial on Proxmox
#
# An agent runs here, so assume it can read anything on this machine. It gets
# no accounts and nothing private. pixiu walls the VM off from the home network
# and the tailnet (phinze/infra, ansible/pixiu-hermes-net.yml). The ways in are
# Hermes's page, relayed by foxtrotbase (modules/nixos/hermes-web.nix), and SSH
# through pixiu:
#
#   NIX_SSHOPTS="-J pixiu" nixos-rebuild switch --flake .#hermes \
#     --target-host phinze@172.31.250.2 --sudo
{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  keyFile = "/var/lib/hermes-key/env";
  webFile = "/var/lib/hermes-key/web";
  address = "172.31.250.2";

  setKey = pkgs.writeShellApplication {
    name = "hermes-set-key";
    text = ''
      # Prompts for the co-op key, so it never lands in shell history.
      read -rsp "Inference Cooperative key: " key
      echo
      umask 077
      printf 'INFERENCE_COOP_API_KEY=%s\n' "$key" > ${keyFile}
      # Activation is what copies the key file into Hermes's .env.
      /run/current-system/activate
      systemctl restart hermes-agent
    '';
  };

  # `hermes webapp password` refuses to run on a Nix-managed install, so this
  # writes the same scrypt hash. Until there's a password, the page stays off.
  hashPassword = pkgs.writeText "hermes-hash-password.py" ''
    import base64, hashlib, secrets, sys

    def b64(b):
        return base64.b64encode(b).decode()

    salt = secrets.token_bytes(16)
    key = hashlib.scrypt(sys.stdin.buffer.read(), salt=salt, n=2**14, r=8, p=1, dklen=32)
    prefix = "HERMES_DASHBOARD_BASIC_AUTH_"
    print(f"{prefix}USERNAME=phinze")
    print(f"{prefix}PASSWORD_HASH=" + "$".join(["scrypt", "16384", "8", "1", b64(salt), b64(key)]))
    print(f"{prefix}SECRET={secrets.token_hex(32)}")
  '';

  setPassword = pkgs.writeShellApplication {
    name = "hermes-set-password";
    runtimeInputs = [ pkgs.python3 ];
    text = ''
      read -rsp "New password for Hermes's page: " password
      echo
      if [ "''${#password}" -lt 12 ]; then
        echo "Use at least 12 characters. Nothing changed." >&2
        exit 1
      fi
      umask 077
      printf '%s' "$password" | python3 -I ${hashPassword} > ${webFile}.new
      mv ${webFile}.new ${webFile}
      /run/current-system/activate
      systemctl restart hermes-agent
      echo "Saved. Sign in as phinze once Hermes has restarted, in about a minute."
    '';
  };
in
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos/baseline.nix
    inputs.hermes-agent.nixosModules.default
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "hermes";

  services.qemuGuest.enable = true;

  # The baseline pins every flake input into the system, private repos
  # included, and sets a password hash. Both end up in the world-readable Nix
  # store, where the agent could read them.
  nix.registry = lib.mkForce { };
  nix.nixPath = lib.mkForce [ ];
  users.users.phinze.hashedPassword = lib.mkForce null;

  # Not on the tailnet, on purpose.
  services.tailscale.enable = lib.mkForce false;

  networking.useDHCP = false;
  networking.useNetworkd = true;
  networking.nameservers = [
    "1.1.1.1"
    "9.9.9.9"
  ];
  systemd.network.networks."10-uplink" = {
    matchConfig.Type = "ether";
    address = [ "${address}/30" ];
    gateway = [ "172.31.250.1" ];
  };

  networking.firewall.allowedTCPPorts = [ 9120 ];

  services.hermes-agent = {
    enable = true;
    addToSystemPackages = true;
    environmentFiles = [
      keyFile
      webFile
    ];
    settings = {
      # The green DeepSeek V4.1 Flash that Pi defaults to; see pi.nix. The
      # co-op stops requests at the monthly allowance instead of billing.
      model = {
        provider = "custom";
        base_url = "https://gateway.inference.coop/v1";
        default = "deepseek-flash-green";
        key_env = "INFERENCE_COOP_API_KEY";
        context_length = 1000000;
      };
      agent.max_turns = 60;
      approvals.mode = "manual";
      webapp = {
        enabled = true;
        host = address;
        port = 9120;
        public_url = "https://hermes.swallow-galaxy.ts.net";
      };
    };
  };

  # Hermes's activation fails on a missing file, so start with empty ones.
  system.activationScripts.hermes-key = ''
    install -d -m 0700 /var/lib/hermes-key
    for f in ${keyFile} ${webFile}; do
      [ -e "$f" ] || install -m 0600 /dev/null "$f"
    done
  '';
  system.activationScripts.hermes-agent-setup.deps = [ "hermes-key" ];

  environment.systemPackages = [
    setKey
    setPassword
  ];

  system.stateVersion = "26.05";
}
