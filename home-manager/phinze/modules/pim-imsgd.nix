# pim-imsgd: the one process allowed to read iMessage. This half installs and
# signs the binary; modules/darwin/pim-imsgd.nix runs it.
#
# Reading Messages needs Full Disk Access, and macOS gives it to whichever
# process it holds responsible. Granting it to the terminal would hand every
# agent Mail, Safari history and the rest, so instead launchd starts
# pim-imsgd once per connection to a socket (inetd-style). Launched that way
# it is its own responsible process, the FDA grant sits on this one binary,
# and the `imsg rpc` child it spawns inherits it. The broker forwards reads
# only, and only after the client signs a nonce with the "iMessage read
# (pim-imsgd)" key in 1Password, so each session waits on Touch ID. The
# details are in pim-stuff's cmd/pim-imsgd and CLAUDE.md.
#
# The grant is keyed on the binary's code signature. The store copy is
# ad-hoc signed, which names the exact build, so a grant on it would lapse at
# every rebuild. Activation copies it to a stable path and re-signs it with
# the Apple Development identity instead; a grant on that identity survives
# rebuilds. That's verified, not assumed: a v1 → v2 rebuild re-signed this way
# kept its grant with no new toggle. The one-time setup is adding
# ~/.local/libexec/pim-imsgd under Privacy & Security → Full Disk Access.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  pim-imsgd = inputs.pim-stuff.packages.${pkgs.stdenv.hostPlatform.system}.pim-imsgd;
  installed = "${config.home.homeDirectory}/.local/libexec/pim-imsgd";
  # The cert music-stuff signs dj with; its .p12 is in 1Password ("Music CLI
  # Apple Development Certificate"). After a re-mint the name may change.
  identity = "Apple Development: Paul Hinze (TU9XPVJW28)";

  # Also on PATH, so a failed activation-time signing can be retried by hand
  # from a GUI terminal, where the login keychain is certainly unlocked.
  install-pim-imsgd = pkgs.writeShellApplication {
    name = "pim-imsgd-install";
    text = ''
      src=${pim-imsgd}/bin/pim-imsgd
      dst=${installed}
      stamp="$dst.source"
      if [ "''${1:-}" != "--force" ] && [ -x "$dst" ] && [ "$(cat "$stamp" 2>/dev/null)" = "$src" ]; then
        exit 0
      fi
      mkdir -p "$(dirname "$dst")"
      install -m 755 "$src" "$dst.new"
      if /usr/bin/codesign --force -o runtime --identifier dev.phinze.pim-imsgd \
          --sign ${lib.escapeShellArg identity} "$dst.new"; then
        mv -f "$dst.new" "$dst"
        echo "$src" > "$stamp"
        echo "pim-imsgd: installed and signed $dst"
      else
        rm -f "$dst.new"
        echo "pim-imsgd: could not sign with ${identity}; kept the previous binary." >&2
        echo "pim-imsgd: run pim-imsgd-install from a terminal to retry." >&2
        exit 1
      fi
    '';
  };
in
lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
  home.packages = [ install-pim-imsgd ];

  # Never fails the switch: an unsigned broker just reports the database as
  # unreadable, which is a better failure than a stuck activation.
  home.activation.pimImsgd = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${lib.getExe install-pim-imsgd} || true
  '';

  # The socket-activated LaunchAgent is declared on the nix-darwin side
  # (modules/darwin/pim-imsgd.nix): home-manager wraps every agent in
  # `/bin/sh -c wait4path ...`, which would make a shell the process macOS
  # holds responsible, and the grant has to land on pim-imsgd itself.
}
