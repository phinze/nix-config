{ config, pkgs, ... }:
# The Hermes trial's page at https://hermes.<tailnet>.ts.net/, a Tailscale
# Service like rig-window.nix; the notes there on approving it apply here too.
#
# The VM isn't on the tailnet and can't start a connection to it, so pixiu
# relays one port inward and takes connections only from this host
# (phinze/infra, ansible/pixiu-hermes-net.yml). The page asks for a password.
#
# It has a name of its own because browsers share cookies between ports:
# served as pixiu, an agent's page would be sent the Proxmox login.
#
# tailscaled can't proxy to another tailnet machine itself (its connections skip
# the tunnel, and time out), so a local socket makes that hop. Only root can
# open it.
let
  socket = "/run/hermes-web.sock";
  tailscale = "${config.services.tailscale.package}/bin/tailscale";
in
{
  systemd.sockets.hermes-web = {
    description = "Local end of the Hermes page relay";
    wantedBy = [ "sockets.target" ];
    listenStreams = [ socket ];
    socketConfig.SocketMode = "0600";
  };

  systemd.services.hermes-web = {
    description = "Relay the Hermes page to pixiu";
    requires = [ "hermes-web.socket" ];
    after = [ "hermes-web.socket" ];
    serviceConfig = {
      ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd 100.98.136.77:9120";
      DynamicUser = true;
    };
  };

  systemd.services.hermes-web-serve = {
    description = "Serve the Hermes page as svc:hermes over Tailscale";
    after = [ "tailscaled.service" ];
    requires = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStartPre = "${tailscale} wait";
      ExecStart = "${tailscale} serve --service=svc:hermes --https=443 unix:${socket}";
      ExecStop = "${tailscale} serve --service=svc:hermes --https=443 off";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
