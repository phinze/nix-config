{
  osConfig,
  pkgs,
  lib,
  ...
}:
# A trial of Plannotator's Inbox (2026-12-24) as the one place agents leave
# Paul questions, finished work and things to review. If it sticks it could
# replace the rig web window and the Rex briefing block. Undo it by removing
# this import; ~/.plannotator holds what was sent.
#
# It runs beside the agents because it reads their files from local disk and
# hands answers back to sessions on this host. It publishes itself on the
# tailnet with `tailscale serve`, which writes the host's whole serve config at
# once. That config holds Rex's Unix socket, which tailscaled only takes from
# root, so being the tailscale operator isn't enough and serve goes through
# sudo. Everything else it asks tailscale runs as phinze.
let
  tailscale = pkgs.writeShellScriptBin "tailscale" ''
    if [ "$1" = serve ]; then
      exec /run/wrappers/bin/sudo -n /run/current-system/sw/bin/tailscale "$@"
    fi
    exec /run/current-system/sw/bin/tailscale "$@"
  '';
in
lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && osConfig.networking.hostName == "foxtrotbase") {
  home.packages = [ pkgs.plannotator ];

  # Gives every new Claude session the plannotator_inbox tool.
  home.file.".claude/skills/plannotator".source = pkgs.plannotator.claudePlugin;

  # Without this, rigs would post everything twice: their CLAUDE.md and the
  # recto skill both ask for a briefing.
  home.file.".claude/rules/plannotator-inbox.md".text = ''
    # Plannotator Inbox trial (from 2026-12-24)

    Paul is trying the Plannotator Inbox as the one place agents reach him. If
    you have the `plannotator_inbox` tool, use it for decisions that are
    his, things he has to do, finished work, and diffs or documents to review.
    Then don't also keep a `recto brief`, or put `ask` and `do` blocks in recto
    docs, even where a rig's CLAUDE.md or the recto skill says to. A question
    belongs in one place.

    What else those files say still holds. An Inbox reply is Paul's answer, the
    same as one typed in the pane, but nothing else about approvals changes:
    draft what other people will see, and wait for his go.

    If you don't have the tool, carry on with the briefing as before.

    If you're the chief of staff: a rig's open questions can now be in either
    place, so read both `rig ls`/`rig gates` and `plannotator inbox questions
    list --json`. Tell rigs to put gates in the Inbox, not on their pages. Don't
    repost a rig's question under your own name; name it and link its thread.
    Everything the chief-of-staff skill says about waiting on Paul's own answer
    applies to Inbox answers too.
  '';

  # foxtrotbase is a tagged node, which has no owner, so the Inbox lets nobody
  # in over the tailnet until this names them. The Inbox's own Settings write
  # this file too, so only the one key is set.
  home.activation.plannotatorTailnetOwner = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    cfg="$HOME/.plannotator/config.json"
    $DRY_RUN_CMD mkdir -p "$HOME/.plannotator"
    [ -s "$cfg" ] || $DRY_RUN_CMD ${pkgs.bash}/bin/sh -c 'echo "{}" > "$1"' _ "$cfg"
    if [ -s "$cfg" ] && ! ${pkgs.jq}/bin/jq -e '.inboxTailscaleAllow == ["phinze@github"]' "$cfg" >/dev/null; then
      $DRY_RUN_CMD ${pkgs.bash}/bin/sh -c \
        '${pkgs.jq}/bin/jq ".inboxTailscaleAllow = [\"phinze@github\"]" "$1" > "$1.nix" && mv "$1.nix" "$1"' _ "$cfg"
    fi
  '';

  systemd.user.services.plannotator-inbox = {
    Unit.Description = "Plannotator Inbox, where agents leave questions and work for Paul";
    Service = {
      ExecStart = "${lib.getExe pkgs.plannotator} inbox --no-open";
      Restart = "always";
      RestartSec = "10s";
      # A clean stop exits this way.
      SuccessExitStatus = 143;
      # git, jj, gh and claude, as interactive sessions find them.
      Environment = [
        "PATH=${tailscale}/bin:%h/bin:/etc/profiles/per-user/%u/bin:%h/.nix-profile/bin:/run/current-system/sw/bin:/usr/bin:/bin"
      ];
    };
    Install.WantedBy = [ "default.target" ];
  };
}
