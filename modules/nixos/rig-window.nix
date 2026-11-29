{ config, pkgs, ... }:
# The rig web window at https://rig.<tailnet>.ts.net/, a Tailscale Service.
# Safari marks a plain-http origin "Not Secure", and an installed web app
# wears that in its title bar, so the window gets a tailnet https name.
# Tailscale serve terminates TLS with a cert it fetches and renews itself, and
# proxies to the socket phinze's `rig serve --front` answers on
# (home-manager/phinze/modules/rig-surfaces.nix). rig takes the caller from
# the X-Forwarded-For tailscale serve sets and gates it like any tailnet peer.
#
# svc:rig itself lives in the admin console (Services), with this host
# approved to serve it; nix can't declare either. If the approval page shows
# no host after advertising, `tailscale serve drain svc:rig` and then
# `tailscale serve advertise svc:rig` makes it appear.
#
# The socket is under phinze's runtime dir, which is keyed by a uid nix
# doesn't pin, so the path is resolved when the unit runs. tailscaled is root
# and reaches it through the 0700 dir; rig serve may start later, and until
# then a request gets a 502 rather than anything else answering.
let
  tailscale = config.services.tailscale.package;
  serve = pkgs.writeShellScript "rig-window-serve" ''
    set -eu
    exec ${tailscale}/bin/tailscale serve --service=svc:rig --https=443 \
      "unix:/run/user/$(${pkgs.coreutils}/bin/id -u phinze)/rig/front.sock"
  '';
in
{
  systemd.services.rig-window-serve = {
    description = "Serve the rig web window as svc:rig over Tailscale";
    after = [ "tailscaled.service" ];
    requires = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStartPre = "${tailscale}/bin/tailscale wait";
      ExecStart = serve;
      ExecStop = "${tailscale}/bin/tailscale serve --service=svc:rig --https=443 off";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
