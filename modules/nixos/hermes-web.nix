{ config, ... }:
# The Hermes trial's page at https://hermes.<tailnet>.ts.net/, a Tailscale
# Service like rig-window.nix; the notes there on approving it apply here too.
#
# The VM isn't on the tailnet and can't start a connection to it, so pixiu
# relays one port inward and takes connections only from this host
# (phinze/infra, ansible/pixiu-hermes-net.yml). The page asks for a password.
#
# It has a name of its own because browsers share cookies between ports:
# served as pixiu, an agent's page would be sent the Proxmox login.
let
  tailscale = "${config.services.tailscale.package}/bin/tailscale";
in
{
  systemd.services.hermes-web-serve = {
    description = "Serve the Hermes page as svc:hermes over Tailscale";
    after = [ "tailscaled.service" ];
    requires = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStartPre = "${tailscale} wait";
      ExecStart = "${tailscale} serve --service=svc:hermes --https=443 http://100.98.136.77:9120";
      ExecStop = "${tailscale} serve --service=svc:hermes --https=443 off";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
