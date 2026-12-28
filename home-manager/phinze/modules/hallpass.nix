# Hallpass: the permission switches to flip after a reinstall, one app at a
# time. macOS only takes grants ahead of time from a device management service,
# so a person has to flip them; this opens each page and checks off what is on.
#
# List only what is meant to be on. An app that asks for more should be refused.
{
  config,
  inputs,
  pkgs,
  ...
}:
{
  imports = [ inputs.hallpass.homeManagerModules.default ];

  programs.hallpass = {
    enable = pkgs.stdenv.hostPlatform.isDarwin;
    signingIdentity = "Apple Development: Paul Hinze (TU9XPVJW28)";
    steps = [
      {
        title = "Karabiner-Elements";
        group = "Do these first";
        app = "org.pqrs.Karabiner-Elements.Settings";
        needs = [
          {
            permission = "systemExtension";
            client = "org.pqrs.Karabiner-DriverKit-VirtualHIDDevice";
            label = "Karabiner, under Driver Extensions";
          }
          {
            permission = "accessibility";
            client = "org.pqrs.Karabiner-Core-Service";
            label = "Karabiner-Core-Service";
          }
        ];
      }
      {
        title = "Tailscale";
        group = "Do these first";
        app = "io.tailscale.ipn.macsys";
        needs = [
          {
            permission = "systemExtension";
            client = "io.tailscale.ipn.macsys.network-extension";
            label = "Tailscale, under Network Extensions";
          }
        ];
      }
      {
        title = "1Password";
        group = "Do these first";
        app = "com.1password.1password";
        note = "Its own setup asks for what it needs. Say no to screen recording.";
        needs = [
          {
            permission = "manual";
            label = "Turn on CLI integration, in its Developer settings";
          }
        ];
      }
      {
        title = "Rex";
        group = "Do these first";
        app = "com.superlogical.rex";
        note = "The switches are for Rex Server, not Rex.";
        needs = [
          {
            permission = "accessibility";
            client = "com.superlogical.rex.server";
            label = "Rex Server";
          }
          {
            permission = "screenRecording";
            client = "com.superlogical.rex.server";
            label = "Rex Server";
          }
        ];
      }
      {
        title = "Tinycast";
        group = "Do these first";
        app = "com.abueammar.tinycast";
        needs = [ "accessibility" ];
      }
      {
        title = "Rectangle";
        group = "Do these first";
        app = "com.knollsoft.Rectangle";
        needs = [ "accessibility" ];
      }
      {
        title = "Zoom";
        group = "Before you need them";
        app = "us.zoom.xos";
        note = "Say no if it asks to override system protections.";
        needs = [
          "screenRecording"
          "microphone"
          "camera"
        ];
      }
      {
        title = "Granola";
        group = "Before you need them";
        app = "com.granola.app";
        needs = [
          "screenRecording"
          "microphone"
        ];
      }
      {
        title = "Google Chrome";
        group = "Before you need them";
        app = "com.google.Chrome";
        needs = [ "screenRecording" ];
      }
      {
        title = "CleanShot X";
        group = "Before you need them";
        app = "pl.maketheweb.cleanshotx";
        needs = [
          "accessibility"
          "screenRecording"
        ];
      }
      {
        title = "Handy";
        group = "Before you need them";
        app = "com.pais.handy";
        needs = [
          "accessibility"
          "microphone"
        ];
      }
      {
        title = "Rocket";
        group = "Before you need them";
        app = "net.matthewpalmer.Rocket";
        needs = [ "accessibility" ];
      }
      {
        title = "Understudy";
        group = "Before you need them";
        needs = [
          {
            permission = "systemExtension";
            client = "ph.inze.understudy.camera";
            label = "Understudy, under Camera Extensions";
          }
        ];
      }
      {
        title = "Calendar";
        group = "Finishing touches";
        app = "com.apple.iCal";
        note = "MeetingBar reads its calendars from here.";
        needs = [
          {
            permission = "manual";
            label = "Add your Google accounts, with Calendars on";
            url = "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension";
          }
          {
            permission = "manual";
            label = "In Calendar > Settings > Accounts > Delegation, tick shared calendars";
          }
        ];
      }
      {
        title = "MeetingBar";
        group = "Finishing touches";
        app = "leits.MeetingBar";
        needs = [
          {
            permission = "manual";
            label = "Use macOS Calendar as the source";
          }
          {
            permission = "manual";
            label = "Pick your calendars";
          }
        ];
      }
      {
        title = "Menu bar";
        group = "Finishing touches";
        needs = [
          {
            permission = "menuBar";
            label = "Only MeetingBar and iStat Menus";
          }
          {
            permission = "manual";
            label = "Command-drag MeetingBar to the left of iStat";
          }
        ];
      }
      {
        title = "Web apps";
        group = "Finishing touches";
        note = "In Safari, open each page and choose File > Add to Dock. Keep the names exact.";
        needs = [
          {
            permission = "manual";
            label = "rig, from rig.swallow-galaxy.ts.net";
          }
          {
            permission = "manual";
            label = "Plannotator, from foxtrotbase.swallow-galaxy.ts.net:7298";
          }
        ];
      }
      {
        title = "Notifications";
        group = "Finishing touches";
        needs = [
          {
            permission = "notifications";
            label = "terminal-notifier, as Banners or Alerts";
          }
        ];
      }
      {
        title = "iMessage reader";
        group = "Finishing touches";
        note = "Add ~/.local/libexec/pim-imsgd with the + button. Press Command-Shift-G in the file picker to type the path.";
        needs = [
          {
            permission = "fullDiskAccess";
            client = "${config.home.homeDirectory}/.local/libexec/pim-imsgd";
            label = "pim-imsgd";
          }
        ];
      }
    ];
  };
}
