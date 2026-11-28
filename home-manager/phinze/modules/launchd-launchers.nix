# Give home-manager LaunchAgents their own names in Login Items, keeping the
# wait-for-/nix/store guard.
#
# home-manager starts every agent as
#   /bin/sh -c "/bin/wait4path /nix/store && exec <program>"
# and macOS Background Task Management names an agent after the basename of
# ProgramArguments[0], so System Settings > Login Items showed a row of
# identical "sh" entries.
#
# Instead, each agent whose program lives in the store gets a launcher script
# named after the agent, copied (not symlinked) to ~/.local/libexec/launchd.
# That path is on the root volume, so it exists before determinate-nixd has
# unlocked /nix, and the launcher itself runs wait4path before exec'ing into
# the store. Agents whose program is already outside the store (an app in
# ~/Applications) are run directly and need no guard.
#
# Upstream home-manager (after release-26.05) has waitForNixStore = false,
# which names the agent too but drops the guard: its launcher sits in the
# store, and launchd gives up on a job whose program does not exist yet.
# nix-darwin's plan for its own daemons (nix-darwin#1219) matches this one.
#
# The plists are regenerated from config.launchd.agents and swapped into the
# generation's LaunchAgents link, so home-manager's activation (bootout,
# install, bootstrap, cleanup) is reused unchanged.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  launcherDir = "${config.home.homeDirectory}/.local/libexec/launchd";

  agents = lib.mapAttrs (
    name: a:
    let
      cnf = a.config;
      args =
        lib.optional (cnf.Program != null) cnf.Program
        ++ lib.optionals (cnf.ProgramArguments != null) cnf.ProgramArguments;
    in
    assert lib.assertMsg (
      builtins.match "[A-Za-z0-9._-]+" name != null
    ) "launchd-launchers: agent name '${name}' is not usable as a file name";
    rec {
      inherit cnf args;
      useLauncher = lib.hasPrefix builtins.storeDir (lib.head args);
      launcher = pkgs.writeTextFile {
        name = "launchd-launcher-${name}";
        executable = true;
        text = ''
          #!/bin/sh
          # Launcher for the ${cnf.Label} LaunchAgent, installed by
          # nix-config's home-manager/phinze/modules/launchd-launchers.nix.
          /bin/wait4path /nix/store && exec ${lib.escapeShellArgs args}
        '';
      };
      launcherPath = "${launcherDir}/${name}";
    }
  ) (lib.filterAttrs (_: a: a.enable) config.launchd.agents);

  launched = lib.filterAttrs (_: a: a.useLauncher) agents;

  # The trailing comment names the launcher's store path. launchd ignores it,
  # but it changes the plist whenever the program does, which is what makes
  # home-manager restart the agent, and it keeps the program alive against GC.
  toPlist =
    a:
    pkgs.writeText "${a.cnf.Label}.plist" (
      lib.generators.toPlist { escape = true; } (
        removeAttrs (lib.filterAttrsRecursive (_: v: v != null) a.cnf) [ "Program" ]
        // {
          ProgramArguments = if a.useLauncher then [ a.launcherPath ] else a.args;
        }
      )
      + lib.optionalString a.useLauncher "\n<!-- launcher: ${a.launcher} -->\n"
    );

  agentsDrv = pkgs.linkFarm "home-manager-agents-launched" (
    lib.mapAttrsToList (_: a: {
      name = "${a.cnf.Label}.plist";
      path = toPlist a;
    }) agents
  );
in
{
  config = lib.mkIf (pkgs.stdenv.hostPlatform.isDarwin && agents != { }) {
    home.extraBuilderCommands = lib.mkAfter ''
      rm "$out/LaunchAgents"
      ln -s ${agentsDrv} "$out/LaunchAgents"
    '';

    # Launchers must be in place before setupLaunchAgents bootstraps any
    # RunAtLoad agent that points at them.
    home.activation.installLaunchdLaunchers =
      lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "writeBoundary" ]
        ''
          run mkdir -p ${lib.escapeShellArg launcherDir}
          ${lib.concatStrings (
            lib.mapAttrsToList (name: a: ''
              if ! cmp -s ${a.launcher} ${lib.escapeShellArg a.launcherPath}; then
                verboseEcho "Installing launchd launcher ${name}"
                run install -m 555 ${a.launcher} ${lib.escapeShellArg "${a.launcherPath}.new"}
                run mv -f ${lib.escapeShellArg "${a.launcherPath}.new"} ${lib.escapeShellArg a.launcherPath}
              fi
            '') launched
          )}
          # Remove launchers for agents that no longer exist. A running agent
          # has already exec'd past its launcher, so this cannot break it.
          find ${lib.escapeShellArg launcherDir} -mindepth 1 -maxdepth 1 \
            ${lib.concatMapStrings (n: "! -name ${lib.escapeShellArg n} ") (lib.attrNames launched)}\
            -print0 | while IFS= read -r -d "" stale; do
              verboseEcho "Removing stale launchd launcher $stale"
              run rm -f "$stale"
            done
        '';
  };
}
