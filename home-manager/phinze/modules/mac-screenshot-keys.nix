# Turn off macOS's own screenshot shortcuts, so CleanShot X can have them.
#
# Each entry is merged in on its own. A plain `defaults write` of the parent
# key, which is what nix-darwin's CustomUserPreferences does, would replace
# every other system shortcut on the Mac.
{
  lib,
  pkgs,
  ...
}:
let
  # Shortcut id = [ character, key code, modifiers ]
  shortcuts = {
    "28" = [
      51
      20
      1179648
    ]; # shift-cmd-3: screen to a file
    "29" = [
      51
      20
      1441792
    ]; # ctrl-shift-cmd-3: screen to the clipboard
    "30" = [
      52
      21
      1179648
    ]; # shift-cmd-4: area to a file
    "31" = [
      52
      21
      1441792
    ]; # ctrl-shift-cmd-4: area to the clipboard
    "184" = [
      53
      23
      1179648
    ]; # shift-cmd-5: screenshot and recording options
  };
  off =
    parameters:
    "<dict><key>enabled</key><false/><key>value</key><dict><key>type</key><string>standard</string><key>parameters</key><array>"
    + lib.concatMapStrings (n: "<integer>${toString n}</integer>") parameters
    + "</array></dict></dict>";
in
{
  home.activation = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    screenshotKeys = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (id: p: ''
          run /usr/bin/defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add ${id} ${lib.escapeShellArg (off p)}
        '') shortcuts
      )}
      # Without this the change waits for the next login.
      run /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u
    '';
  };
}
