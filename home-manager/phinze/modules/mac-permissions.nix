# mac-permissions: walk through the macOS permission switches, and the menu bar
# ones, after a reinstall.
#
# macOS only takes pre-granted privacy permissions from a profile installed by
# a device management service, so nothing here can grant anything. It opens
# each System Settings pane in turn and says what to switch on, which turns a
# week of stray prompts into one sitting.
#
# An app only shows up in a pane once it has asked, so the first step launches
# them all. Keep the lists to what is meant to be on: an app that asks for more
# than its line here should be refused.
{
  lib,
  pkgs,
  ...
}:
let
  launch = [
    "Karabiner-Elements"
    "Rectangle"
    "Raycast"
    "Rocket"
    "Handy"
    "CleanShot X"
    "1Password"
    "Granola"
    "Rex"
    "MeetingBar"
    "iStat Menus"
    "Tailscale"
    "zoom.us"
  ];

  privacy =
    anchor: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?${anchor}";

  steps = [
    {
      title = "Login Items & Extensions";
      url = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension";
      items = [
        "Karabiner-Elements driver extension"
        "Tailscale network extension"
        "Understudy camera extension"
      ];
    }
    {
      # macOS 27.3 renamed this for apps that aren't assistive tools.
      title = "Accessibility, or System & App Protection Override";
      url = privacy "Privacy_Accessibility";
      items = [
        "Karabiner-Elements"
        "Rectangle"
        "Raycast"
        "Rocket"
        "Handy"
        "CleanShot X"
        "1Password"
        "Granola"
        "Rex, and its server"
      ];
    }
    {
      title = "Screen & System Audio Recording";
      url = privacy "Privacy_ScreenCapture";
      items = [
        "CleanShot X"
        "Granola"
        "Rex, and its server"
        "Google Chrome"
        "zoom.us"
      ];
    }
    {
      title = "Full Disk Access";
      url = privacy "Privacy_AllFiles";
      items = [ "pim-imsgd, from ~/.local/libexec (add it with +)" ];
    }
    {
      title = "Microphone";
      url = privacy "Privacy_Microphone";
      items = [
        "Handy"
        "Granola"
        "zoom.us"
      ];
    }
    {
      title = "Notifications";
      url = "x-apple.systempreferences:com.apple.Notifications-Settings.extension";
      items = [ "terminal-notifier: Banners or Alerts" ];
    }
    {
      title = "Menu Bar";
      url = "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension";
      items = [
        "Allow in the Menu Bar: on for MeetingBar and iStat Menus, off for everything else"
        "Never show: Wi-Fi, Battery, Now Playing, Siri, Spotlight"
        "Then Command-drag MeetingBar to the left of iStat Menus"
      ];
    }
  ];

  total = toString (lib.length steps);

  mac-permissions = pkgs.writeShellApplication {
    name = "mac-permissions";
    text = ''
      pause() { read -r -p "Press Enter when done. " _; }

      echo "Launching the apps, so each one asks for what it needs."
      for app in ${lib.escapeShellArgs launch}; do
        /usr/bin/open -g -a "$app" || echo "  not installed: $app"
      done
      pause
    ''
    + lib.concatStrings (
      lib.imap1 (i: step: ''

        printf '\n%s\n' ${lib.escapeShellArg "${toString i}/${total}  ${step.title}"}
        printf '  - %s\n' ${lib.escapeShellArgs step.items}
        /usr/bin/open ${lib.escapeShellArg step.url}
        pause
      '') steps
    )
    + ''

      printf '\nDone. Log out and back in so every app picks up its grants.\n'
    '';
  };
in
lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
  home.packages = [ mac-permissions ];
}
