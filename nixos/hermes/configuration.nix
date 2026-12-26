# hermes — Hermes Agent trial on Proxmox
#
# An agent runs here, so assume it can read anything on this machine. It gets
# no accounts and nothing private. pixiu walls the VM off from the home network
# and the tailnet (phinze/infra, ansible/pixiu-hermes-net.yml), so the only way
# in is SSH through pixiu:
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
    address = [ "172.31.250.2/30" ];
    gateway = [ "172.31.250.1" ];
  };

  services.hermes-agent = {
    enable = true;
    addToSystemPackages = true;
    environmentFiles = [ keyFile ];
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
        host = "127.0.0.1";
        port = 9120;
      };
    };
  };

  # Hermes's activation fails on a missing key file, so start with an empty one.
  system.activationScripts.hermes-key = ''
    install -d -m 0700 /var/lib/hermes-key
    [ -e ${keyFile} ] || install -m 0600 /dev/null ${keyFile}
  '';
  system.activationScripts.hermes-agent-setup.deps = [ "hermes-key" ];

  environment.systemPackages = [ setKey ];

  system.stateVersion = "26.05";
}
