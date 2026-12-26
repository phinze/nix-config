# Common config for all darwin hosts
{
  inputs,
  pkgs,
  lib,
  config,
  ...
}:
let
  pkgs-unstable = import inputs.nixpkgs-unstable {
    system = pkgs.stdenv.hostPlatform.system;
    config.allowUnfree = true;
  };
in
{
  imports = [
    ../modules/darwin/colima.nix
    ../modules/darwin/ca-distrust.nix
    ../modules/darwin/launchd-launchers.nix
  ];
  environment.systemPackages = [
    pkgs.mosh
  ];

  # Fonts land in /Library/Fonts/Nix Fonts, which nix-darwin rsyncs on every
  # activation and prunes when an entry leaves this list. Commit Mono is the
  # terminal face (see home-manager/phinze/ghostty.nix); the Nerd Font build
  # carries the patched glyph range so editors without their own symbol
  # fallback get the icons too.
  fonts.packages = [ pkgs.nerd-fonts.commit-mono ];

  # Add Homebrew to PATH
  environment.systemPath = [ "/opt/homebrew/bin" ];

  # Trying out Determinate Nix which means we have to turn off nix-darwin's nix mgmt.
  nix.enable = false;

  # Explicitly disable zsh management to avoid /etc/zshrc and /etc/zprofile conflicts
  programs.zsh.enable = false;

  # This will be the main user shell
  programs.fish.enable = true;

  # The platform the configuration will be used on.
  nixpkgs.hostPlatform = "aarch64-darwin";

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # Used for backwards compatibility, please read the changelog before changing.
  # $ darwin-rebuild changelog
  system.stateVersion = 4;

  # Set Git commit hash for darwin-version.
  system.configurationRevision = inputs.self.rev or inputs.self.dirtyRev or "unknown-rev";

  # Tell nix-darwin about primaryUser for root migration circa 25.05
  system.primaryUser = "phinze";

  # Get dock out of the way
  system.defaults.dock.autohide = true;

  # Clear all hotcorner behaviors
  system.defaults.dock.wvous-bl-corner = 1;
  system.defaults.dock.wvous-br-corner = 1;
  system.defaults.dock.wvous-tl-corner = 1;
  system.defaults.dock.wvous-tr-corner = 1;

  # Leave edge-drag snapping to Rectangle: no native tiling, and no
  # Mission Control when a window hits the top edge
  system.defaults.WindowManager.EnableTilingByEdgeDrag = false;
  system.defaults.WindowManager.EnableTopTilingByEdgeDrag = false;
  system.defaults.WindowManager.EnableTilingOptionAccelerator = false;
  # No first-class nix-darwin option for this one yet
  system.defaults.CustomUserPreferences."com.apple.dock".enterMissionControlByTopWindowDrag = false;

  system.defaults.CustomUserPreferences."com.knollsoft.Rectangle" = {
    alternateDefaultShortcuts = true; # Rectangle's recommended set, not Spectacle's
    allowAnyShortcut = true;
    subsequentExecutionMode = 0;
    hideMenubarIcon = true;
    launchOnLogin = true;
    SUEnableAutomaticChecks = false; # homebrew owns updates
    # Skip first-run prompts; we disable native tiling ourselves above
    wasWelcomeDisplayed = true;
    internalTilingNotified = true;
  };

  # Clear all persistent apps from Dock
  # TODO: empty set here doesn't actively clear; maybe add this feature upstream?
  system.defaults.dock.persistent-apps = [ ];

  # Pin downloads folder to the dock
  # NOTE: static-only HAS to be false, or else no folder pinning works
  system.defaults.dock.static-only = false;

  # Pin downloads folder to the dock
  system.activationScripts.configureDock.text =
    let
      dock = import ../modules/darwin/dock.nix {
        dockItems = [
          {
            tile-data = {
              file-data = {
                _CFURLString = "file://${config.users.users.phinze.home}/Downloads";
                _CFURLStringType = 15;
              };
              showas = 1; # view content as fan
              arrangement = 2; # sort by date added
              displayas = 0; # display as stack
            };
            tile-type = "directory-tile";
          }
        ];
        inherit lib config;
      };
    in
    ''
      sudo -u ${config.system.primaryUser} ${dock}
      sudo -u ${config.system.primaryUser} killall Dock
    '';

  # I'll use iStat Menus for clock
  system.defaults.menuExtraClock.IsAnalog = true;

  # No natural scrolling
  system.defaults.NSGlobalDomain."com.apple.swipescrolldirection" = false;

  # Native macOS: Caps Lock → Control
  # Hammerspoon handles: Control tap → Escape, Cmd+Tab → Hyper+W
  system.keyboard.enableKeyMapping = true;
  system.keyboard.remapCapsLockToControl = true;

  # Raise file descriptor limit; default 256 is too low for nvim + many LSPs.
  # Started through a named launcher so Login Items shows "limit-maxfiles",
  # not "launchctl".
  phinze.launchers.limit-maxfiles.args = [
    "/bin/launchctl"
    "limit"
    "maxfiles"
    "524288"
    "524288"
  ];
  launchd.daemons.limit-maxfiles = {
    serviceConfig = {
      Label = "limit.maxfiles";
      ProgramArguments = [ config.phinze.launchers.limit-maxfiles.path ];
      RunAtLoad = true;
      ServiceIPC = false;
    };
  };

  # System prompt for sudo operations, preserved within tmux with pam_reattach
  # TODO: This can be reverted to home-manager options once
  #       https://github.com/LnL7/nix-darwin/pull/1020/ is merged in some form
  # security.pam.enableSudoTouchIdAuth = true;
  environment.etc."pam.d/sudo_local" = {
    enable = true;
    text = ''
      auth       optional       ${pkgs.pam-reattach}/lib/pam/pam_reattach.so
      auth       sufficient     pam_tid.so
    '';
  };

  users.users.phinze = {
    name = "phinze";
    home = "/Users/phinze";

    # NOTE: this does not actually set shell to fish, see https://github.com/LnL7/nix-darwin/issues/779
    # To workaround on system bootstrap, need to manually:
    #   - Add /etc/profiles/per-user/phinze/bin/fish to /etc/shells
    #   - chsh -s /etc/profiles/per-user/phinze/bin/fish
    shell = pkgs.fish;
  };

  homebrew.enable = true;

  # Remove homebrew things unmanaged by nix. As of nix-darwin's #1789/#1805
  # (in our pin since the 2026-06-18 bump), the module emits `--force-cleanup`
  # itself for "uninstall", so we no longer hand-force that flag. That same
  # change stamps `trusted: true` onto our non-official tap entries in the
  # generated Brewfile, satisfying Homebrew 6's HOMEBREW_REQUIRE_TAP_TRUST
  # gate declaratively (brew bundle persists it to trust.json for us), so
  # there's no more manual `brew trust`.
  homebrew.onActivation.cleanup = "uninstall";

  # Autoupdate everything homebrew
  homebrew.global.autoUpdate = true;

  homebrew.taps = [
    {
      name = "smokris/getwindowid";
      clone_target = "https://github.com/smokris/homebrew-getwindowid";
    }
    {
      name = "mirendev/tap";
      clone_target = "https://github.com/mirendev/homebrew-tap";
    }
    {
      name = "stuible/tap";
      clone_target = "https://github.com/stuible/homebrew-tap";
    }
  ];

  homebrew.brews = [
    "media-control"
    "smokris/getwindowid/getwindowid"
  ];

  homebrew.casks = [
    "1password"
    "1password-cli"
    "ableton-live-lite"
    "balenaetcher"
    "bambu-studio"
    "blackhole-2ch"
    "claude"
    "cleanshot"
    "discord"
    "elgato-control-center"
    "finicky"
    "firefox"
    "ghostty"
    "godot"
    "google-chrome"
    "granola"
    "handy"
    "istat-menus"
    "jump-desktop"
    "karabiner-elements"
    "keepingyouawake"
    "keymapp"
    "libreoffice"
    "meetingbar"
    "mirendev/tap/miren" # Miren deploy CLI, via the tap declared above
    "obs"
    "orcaslicer"
    "raycast"
    "rectangle"
    "rocket"
    "screenflow"
    "slack"
    "steam"
    # Hides macOS 27.3's Protection Override indicator for trusted apps only.
    # Trust and file access are granted in the app. Uninstalling the cask puts
    # the macOS settings it changed back.
    "stuible/tap/disbar"
    "tailscale-app"
    "zen"
    "zoom"
  ];

  homebrew.masApps = {
    "Xcode" = 497799835;
    "Flighty" = 1358823008;
    # Declared so cleanup keeps it: removing an App Store app from
    # /Applications trips macOS's App Management guard on the installer's
    # bash, which fails the whole activation.
    "1Password for Safari" = 1569813296;
  };

  # Colima for Docker on macOS
  services.colima = {
    enable = true;
    package = pkgs-unstable.colima; # Use newer version from unstable
    docker = true;
    cpus = 4;
    memory = 8;
    disk = 100;
    vmType = "vz";
    vzRosetta = true; # Rosetta for fast amd64 translation (5x faster than QEMU)
    mountType = "virtiofs"; # Best mount performance with vz
    arch = "aarch64";
  };
}
