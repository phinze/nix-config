# Named launchers for nix-darwin launchd jobs, so System Settings > Login Items
# lists them by name instead of "sh" or "launchctl".
#
# macOS names a launchd job after the basename of ProgramArguments[0]. Jobs
# that start /bin/launchctl directly show up as "launchctl", and nix-darwin's
# `command`/`script` jobs (activate-system) as "sh", because they run
#   /bin/sh -c "/bin/wait4path /nix/store && exec <script>"
#
# Each entry in phinze.launchers becomes a root-owned script at
# /usr/local/libexec/nix-launchd/<name>, written during activation as a real
# file (not a symlink into the store). That path sits on the root volume, so it
# exists at boot before determinate-nixd unlocks /nix, and a launcher whose
# command lives in the store waits for /nix/store first. A job opts in by
# pointing ProgramArguments at config.phinze.launchers.<name>.path.
#
# The home-manager side is home-manager/phinze/modules/launchd-launchers.nix.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  dir = "/usr/local/libexec/nix-launchd";
  cfg = config.phinze.launchers;

  launcherScript =
    name: l:
    pkgs.writeTextFile {
      name = "nix-launchd-${name}";
      executable = true;
      text = ''
        #!/bin/sh
        # Launcher installed by nix-config's modules/darwin/launchd-launchers.nix.
        ${lib.optionalString l.waitForNixStore "/bin/wait4path /nix/store && "}exec ${lib.escapeShellArgs l.args}
      '';
    };
in
{
  options.phinze.launchers = lib.mkOption {
    default = { };
    description = "Named launchers for launchd jobs, keyed by the name Login Items should show.";
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        {
          options = {
            args = lib.mkOption {
              type = lib.types.nonEmptyListOf lib.types.str;
              description = "Command the launcher execs.";
            };
            waitForNixStore = lib.mkOption {
              type = lib.types.bool;
              default = lib.any (lib.hasInfix builtins.storeDir) config.args;
              defaultText = "whether any argument mentions the Nix store";
              description = "Run /bin/wait4path /nix/store before exec'ing.";
            };
            path = lib.mkOption {
              type = lib.types.str;
              readOnly = true;
              default = "${dir}/${name}";
              description = "Where the launcher is installed; use it as ProgramArguments[0].";
            };
          };
        }
      )
    );
  };

  config = {
    assertions = lib.mapAttrsToList (name: _: {
      assertion = builtins.match "[A-Za-z0-9._-]+" name != null;
      message = "phinze.launchers: '${name}' is not usable as a file name";
    }) cfg;

    # extraActivation runs before nix-darwin's launchd step, so a launcher is in
    # place before any plist that points at it is (re)loaded.
    system.activationScripts.extraActivation.text = lib.mkAfter ''
      echo "installing launchd launchers..." >&2
      mkdir -p ${dir}
      ${lib.concatStrings (
        lib.mapAttrsToList (name: l: ''
          if ! cmp -s ${launcherScript name l} ${l.path}; then
            install -m 555 -o root -g wheel ${launcherScript name l} ${l.path}.new
            mv -f ${l.path}.new ${l.path}
          fi
        '') cfg
      )}
      find ${dir} -mindepth 1 -maxdepth 1 \
        ${lib.concatMapStrings (n: "! -name ${lib.escapeShellArg n} ") (lib.attrNames cfg)}\
        -exec rm -f {} +
    '';

    # nix-darwin's own boot-time activation, otherwise "sh".
    phinze.launchers.nix-darwin-activate.args = [
      "${config.launchd.daemons.activate-system.command}"
    ];
    launchd.daemons.activate-system.serviceConfig.ProgramArguments = lib.mkForce [
      cfg.nix-darwin-activate.path
    ];
  };
}
