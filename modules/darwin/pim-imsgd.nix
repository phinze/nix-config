# The LaunchAgent that runs pim-imsgd, the broker holding Full Disk Access for
# reading iMessage. home-manager installs and signs the binary
# (home-manager/phinze/modules/pim-imsgd.nix explains why).
#
# This lives in nix-darwin rather than home-manager because of how the grant
# is attributed. macOS gives FDA to the process launchd started, so that
# process has to be pim-imsgd. home-manager's launchd module rewrites every
# agent into `/bin/sh -c "/bin/wait4path /nix/store && exec ..."`, which would
# put a shell in that position. nix-darwin's serviceConfig.ProgramArguments
# goes into the plist as written. The wait4path guard isn't needed anyway: the
# signed binary lives in ~/.local/libexec, outside the store.
{ config, ... }:
let
  home = config.users.users.${config.system.primaryUser}.home;
  dataDir = "${home}/.local/share/pim";
in
{
  launchd.user.agents.pim-imsgd.serviceConfig = {
    ProgramArguments = [ "${home}/.local/libexec/pim-imsgd" ];
    # One broker per connection, with the connection as stdin/stdout. Nothing
    # runs between connections.
    inetdCompatibility.Wait = false;
    Sockets.Listener = {
      SockPathName = "${dataDir}/imsgd.sock";
      SockPathMode = 384; # 0600
    };
    # The audit log: which methods ran against which chat, never content.
    StandardErrorPath = "${dataDir}/imsgd.log";
  };
}
