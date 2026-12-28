# Bootstrapping a wiped Mac

The order is load-bearing. GitHub auth has to come before the first switch,
because private flake inputs are fetched at evaluation time and evaluation
fails without it. Homebrew and 1Password have to be installed by hand, because
they are prerequisites of the switch that would otherwise install them.

## What the switch already sets

No need to make any of this permanent yourself:

- Caps Lock remapped to Control
- Natural scrolling off
- Dock autohidden, hot corners disabled, persistent apps cleared, Downloads
  pinned as a stack
- Analog menu bar clock
- Touch ID for `sudo`, including inside tmux via `pam_reattach`
- File descriptor limit raised to 524288
- All three machine names (`ComputerName`, `LocalHostName`, `HostName`)

Caps Lock lands the moment the switch runs, applied with `hidutil property
--set` from an activation script and re-applied at boot, so it needs no logout.
The rest are `defaults write` calls and activation only restarts the Dock, so
log out once afterward to pick up natural scrolling and the other
`NSGlobalDomain` settings.

Set Caps Lock in System Settings if you want it before then. The switch
converges it either way.

Machine names are set at step 8, before Tailscale logs in at step 10, so they
need no attention unless you bring Tailscale up early (see "Work from another
machine" after step 3).

## 0. Erase and install macOS

Skip this if the Mac is already erased and sitting at Setup Assistant.

If the installed macOS is the one you want, try System Settings → General →
Transfer or Reset → Erase All Content and Settings first. It keeps the
installed system, removes everything else, and needs no USB drive. The rest of
this step is for changing versions, or for when that isn't offered.

A USB installer is the predictable route, and the only one when the target is
a new major release. On the old system, with an empty drive of 32 GB or more
plugged in:

```bash
softwareupdate --list-full-installers
softwareupdate --fetch-full-installer --full-installer-version <version>
diskutil eraseDisk JHFS+ INSTALLER GPT <diskN>
sudo "/Applications/Install macOS <name>.app/Contents/Resources/createinstallmedia" \
  --volume /Volumes/INSTALLER --nointeraction
```

`createinstallmedia` wants a Mac OS Extended volume; the `eraseDisk` gives it
one. Wait for `Install media now available`. On Apple silicon the finished
drive holds little more than the installer app, with no `System/` or
`.IABootFiles` at its root. That is expected, and the line above is the real
signal.

Shut down, hold the power button until "Loading startup options" appears, and
pick the installer. Recovery first asks you to "select a volume to recover".
That is an ownership check, not a restore: pick the internal volume and give
your login password (Touch ID does not work in Recovery).

In Disk Utility, choose View → Show All Devices and expand the tree down to
the **Macintosh HD volume group** inside the internal container. Erase that.
Erasing the top-level SSD fails with "disk in use", on purpose, because it
also holds the containers Apple silicon boots from.

**Expect "Activate Mac" right after the erase.** Erasing the volume group
takes the activation record with it, so the Mac has to check in with Apple
before it will do anything else. Join Wi-Fi and, if Activation Lock asks, sign
in with the Apple ID *email address*; a phone number spun indefinitely on
2026-09-28. Do not reboot out of this screen. Doing so leaves Recovery with
"no volumes to recover", and the way back is Erase Mac from the internal
recovery, which reruns the erase and activation and resets the volume name to
Macintosh HD.

Then install from the USB onto the erased volume.

## 1. macOS Setup Assistant, and the old tailnet node

Sign into iCloud, and sign into the App Store specifically, since `mas`
installs `homebrew.masApps` during the switch and needs an account.

If one of them fails with

    Error: No apps found in the App Store for ADAM ID <id>

the ID has most likely been retired rather than anything being wrong with the
account. Check `https://apps.apple.com/us/app/id<id>`: a 404 means it is dead.
Apple folds apps into new universal listings and drops the old Mac-only IDs, so
an entry that worked for years can stop resolving. Already-installed titles
report `Using <name>` and are skipped, so this only surfaces on a machine that
actually has to download the app.

If this machine is already in the tailnet, delete the old node from the
Tailscale admin console now. The name is otherwise taken when the new machine
joins and you get `squonk-2` permanently.

The account's short name must be `phinze`; paths throughout the config are
built from it. Until the switch installs the declared browsers, Safari handles
every web sign-in below (GitHub, Tailscale, 1Password).

## 2. Homebrew

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

No need to run `xcode-select --install` first. The installer handles the
Command Line Tools: a headless `softwareupdate -i`, falling back to
`xcode-select --install` with a GUI popup, then `xcode-select --switch` either
way. That also provides `/usr/bin/git` for step 6.

nix-darwin's `homebrew.*` options manage the Brewfile but do not install
Homebrew. Without it, activation prints `error: Homebrew is not installed,
skipping...` and carries on, so the switch reports success and you are left
with none of the casks. It does not fail, which makes it easy to miss.

## 3. 1Password, and its SSH agent

```bash
brew install --cask 1password
```

Sign in, then open Settings → Developer and turn on both **Use the SSH agent**
and **Integrate with 1Password CLI**. `op` itself arrives with the switch but
has no accounts until the second toggle is on. Verify the socket:

```bash
ls ~/Library/Group\ Containers/2BUA8C4S2C.com.1password/t/agent.sock
```

Nothing can declare this for you. `programs.ssh` points `IdentityAgent` at that
socket and all commit signing goes through it (`modules/git-signing.nix`), so
Nix can write the config that references the socket but cannot create it.

Install it by hand rather than waiting for the declared cask, because you need
a password manager to log into GitHub at step 5.

## Optional: work from another machine

The build and switch are long, and following along from a real keyboard beats
reading instructions off a phone. With Homebrew and the 1Password agent in
place, Tailscale can come up now instead of at step 10. It is the same cask the
config declares, so the switch treats it as already installed.

Set the machine names first. A node keeps whatever name it registered with:

```bash
sudo scutil --set ComputerName squonk
sudo scutil --set LocalHostName squonk
sudo scutil --set HostName squonk
brew install --cask tailscale-app
open -a Tailscale
```

Approve the VPN and system extension prompts, then log in from the menu bar.
There is no `~/.ssh/config` until the switch, so point ssh at the 1Password
agent and forward it explicitly:

```bash
export SSH_AUTH_SOCK=~/Library/Group\ Containers/2BUA8C4S2C.com.1password/t/agent.sock
ssh -A phinze@foxtrotbase
```

Keep that session open. Until bankshot is back, it is the only thing on
foxtrotbase that can sign, so anything there that wants to reach this Mac
depends on it. Rex panes point at bankshot's agent, which is down for now; in
one of those, `export SSH_AUTH_SOCK=~/.ssh/agent.sock` first. 1Password asks
here to approve each use.

For the reverse direction, so an agent on foxtrotbase can reach the Mac, turn
on System Settings → General → Sharing → Remote Login. In its info panel, also
turn on **Allow full disk access for remote users**, or restoring into some
app folders over ssh is refused. Keep the Mac plugged in and awake. Nothing in
the config declares any of this. Home-manager writes `authorized_keys` at the switch, but until
then seed it from the agent:

```bash
mkdir -p -m 700 ~/.ssh
ssh-add -L > ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys
```

Expect a host-key mismatch from foxtrotbase's side, since a reinstall means new
host keys. `ssh-keygen -R squonk` there clears the old entry.

An ssh session cannot use the login keychain, which holds the `gh` token, the
codesigning identities and anything else guarded by it. Steps 5 to 7, the
switch's sudo, and any Keychain writes still belong in a local terminal. A
remote session can run the long `nix build` once step 6 has fetched the
private inputs into the store.

## 4. Determinate Nix

```bash
curl -fsSL https://install.determinate.systems/nix | sh -s -- install --determinate
```

On macOS this now steers you to Determinate's `.pkg` installer instead of
installing directly. Follow it and run the package. `determinate-nixd status`
confirms it afterward.

Determinate specifically, not the upstream installer. `nix-darwin/common.nix`
sets `nix.enable = false` to hand daemon and `/etc/nix/nix.conf` ownership to
Determinate; upstream Nix fights it over the same files.

Open a new shell afterward so `/nix/var/nix/profiles/default/bin` is on PATH.

## 5. gh, authenticated, with the credential helper wired up

```bash
nix profile add nixpkgs#gh
gh auth login
git config --global credential.helper '!/Users/phinze/.nix-profile/bin/gh auth git-credential'
```

Keep the single quotes. macOS's default shell is zsh, and inside double quotes
zsh expands `!$` to the last argument of the previous command, which here is
`login`. The helper silently becomes `loginHOME/.nix-profile/...` and the clone
fails later. `git config --global credential.helper` should echo the path
back intact.

Install gh into the profile rather than using `nix run`. The credential helper
has to invoke a gh that still exists later, and the helper is what lets Nix
fetch the private `git+https` inputs, since Nix shells out to `git` and git
reads the global config.

`gh` stores its token in the login keychain, which releases it only to the
exact binary that asked. Expect a keychain prompt the first time git uses the
helper, and click **Always Allow**. Denied access surfaces as an invalid token
rather than a permissions error, so it is worth recognising.

`nix profile add nixpkgs#gh` works on a bare Determinate install with no
checkout, because its `extra-nix-path` points `nixpkgs` at a FlakeHub weekly
snapshot.

## 6. Clone the config

```bash
mkdir -p ~/src/github.com/phinze
git clone https://github.com/phinze/nix-config.git ~/src/github.com/phinze/nix-config
cd ~/src/github.com/phinze/nix-config
```

Use the ghq path under `~/src`, not `/tmp`, which macOS sweeps.

Confirm auth works before committing to a long build:

```bash
nix eval .#darwinConfigurations.squonk.system.drvPath
```

A `.drv` path means the private inputs are fetching. `Failed to fetch git
repository` means step 5 did not take.

## 7. Signing keys, before the first switch

Two keys have to exist before activation runs. Do both in a local terminal,
since the keychain is out of reach over ssh.

**The Apple Development certificate.** Activation signs bankshot's apps and
`pim-imsgd` with it, and macOS ties their permission grants to that signature.
Without it, bankshot falls back to an ad-hoc signature whose grants lapse at
the next rebuild, and `pim-imsgd` isn't installed. The `.p12` is an attachment
on the 1Password item "Music CLI Apple Development Certificate". A fresh Mac
also lacks the Apple intermediate that makes it valid:

```bash
curl -fsSLO https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer
security import AppleWWDRCAG3.cer -k ~/Library/Keychains/login.keychain-db
security import <file>.p12 -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign
security find-identity -v -p codesigning
```

The last command should list one valid "Apple Development" identity. The
`.p12` import asks for its password in a dialog.

**The host's commit-signing key.** jj fails on every command until this file
exists:

```bash
ssh-keygen -t ecdsa -b 384 -N "" -f ~/.ssh/signing_squonk
```

It's a new key, so add the public half to GitHub as a signing key, and to
`phinze.git.signing.keys` in `home-manager/phinze/home.nix`. Keep the old entry
under another name, or commits it signed stop verifying locally.

## 8. First switch

There is no `darwin-rebuild` yet, and `nh` arrives with home-manager. Build the
system closure as yourself, using the nix-darwin pinned in `flake.lock`, then
activate exactly that closure:

```bash
nix build .#darwinConfigurations.squonk.system
sudo /nix/var/nix/profiles/default/bin/nix-env -p /nix/var/nix/profiles/system --set "$(readlink -f result)"
sudo ./result/sw/bin/darwin-rebuild activate
```

Those two sudo lines are `darwin-rebuild switch` minus its evaluation. Don't
use `sudo darwin-rebuild switch --flake .` here: it evaluates the flake again
as root, root has neither the credential helper nor your fetcher cache, and
the private inputs fail with `could not read Username for
'https://github.com'`. `nh darwin switch` avoids this on later rebuilds,
because it evaluates as you and only escalates to activate. The full `nix-env`
path is needed because sudo resets PATH.

Prefer all of this to `sudo nix run nix-darwin -- switch`, which resolves an
unpinned nix-darwin that need not match what the config expects.

The build is pure nix and touches Homebrew not at all; it only produces the
generated Brewfile. Casks, formulae and Mac App Store apps are installed by
`brew bundle`, which nix-darwin runs from an activation script during the
switch. So expect the long tail of downloads to arrive during activation, not
the build. `.pkg` casks run `sudo installer`, so watch the terminal for a
password prompt; Touch ID for sudo is part of this same activation and isn't
there yet.

Files you wrote by hand that home-manager also manages are moved aside rather
than clobbered: `backupFileExtension = "nix-backup"`, so `~/.ssh/config`
becomes `~/.ssh/config.nix-backup`.

Every rebuild after this one is `nh darwin switch .`.

## 9. Make fish the login shell

nix-darwin's `users.users.<name>.shell` does not actually change the shell
(LnL7/nix-darwin#779), so do it once by hand:

```bash
echo /etc/profiles/per-user/phinze/bin/fish | sudo tee -a /etc/shells
chsh -s /etc/profiles/per-user/phinze/bin/fish
```

## 10. Sign in and grant permissions

None of this is declarable. macOS takes pre-granted privacy permissions only
from a device management service. Restore app preferences first (see below),
then open Hallpass from `~/Applications` and follow it. It asks for Full Disk
Access first, to see which switches are on; turn that off again at the end. If
it won't run, `mac-permissions` covers the same ground from a terminal.

Take it in stages. Apps from Homebrew stay quiet until first opened, and only
then add themselves to Login Items, so let Hallpass open them one at a time and
finish each before the next. Do the first group, then stop if you like: the
rest can wait until you need them. Log out and back in after a group, not
halfway through one. What the config itself starts (belowdeck, bankshot,
Understudy, Colima, the sync) comes up at the first switch regardless, and
macOS announces each as a background item. Turn on Do Not Disturb before the
switch to keep those banners out of the way.

- **Tailscale**: open the app and log in, unless you already did so early. Then
  Settings > CLI integration > Add Now, which puts `tailscale` in
  `/usr/local/bin`. `rig serve` can't start without it.
- **Karabiner-Elements**: Input Monitoring and Accessibility, then approve its
  system extension in Login Items.
- **MeetingBar**: use macOS Calendar as the data source (`finicky.ts` relies on
  it) and pick the calendars again, since their ids change on a new install.
  Before that, add the Google accounts in System Settings > Internet Accounts.
  Calendars shared through Google delegation don't show up until you tick them
  under Delegation for that account, in Calendar > Settings > Accounts.
- **Web apps**: once Tailscale is up, open each page in Safari and choose File >
  Add to Dock. Nix can't make these. Keep the names exact, because the Rex
  actions in `rex.nix` open them by name:
  - `rig`: https://rig.swallow-galaxy.ts.net/
  - `Plannotator`: https://foxtrotbase.swallow-galaxy.ts.net:7298/
- **Raycast, Rectangle, CleanShot, iStat Menus**: Accessibility and Screen
  Recording, plus their licences.
- **belowdeck**: the Stream Deck settings in `configuration.nix` are declarative,
  but the two secrets they rely on live in the login Keychain and a wipe takes
  them with it. Without them the Home Assistant and weather keys render blank
  and `/tmp/belowdeck.log` says so on every startup. Skip `belowdeck setup`
  (it also rewrites a config file the daemon does not read) and seed the
  Keychain directly:

  ```bash
  security add-generic-password -U -s belowdeck -a hass-token -w '<token>'
  security add-generic-password -U -s belowdeck -a openweathermap-api-key -w '<key>'
  launchctl kickstart -k gui/$(id -u)/org.nixos.belowdeck
  ```

  Both values are in the pre-wipe backup image at
  `home/src/github.com/phinze/belowdeck/.env.local`, which is where the
  2026-08-14 recovery got them. Failing that, the Home Assistant value is a
  long-lived access token minted from the Home Assistant profile page, and the
  OpenWeatherMap key comes off the account page for the `Openweathermap` login
  in 1Password. Validate before storing: `GET /api/` with the token as a bearer
  should answer `{"message":"API running."}`, and a `data/3.0/onecall` request
  with the key should return 200. `belowdeck status` verifies the result, though
  it always reports the Stream Deck as not detected while the daemon holds the
  HID device.
- **Colima**: `colima start` on first use, or let the launchd agent handle it.
- **atuin**: `atuin login` to sync shell history, unless you restored
  `~/.local/share/atuin` from a backup. That directory holds `key` and
  `session`, so the login comes back with it.
- **personal-tasks**: `personal-tasks personal login`. The token lives in the
  login Keychain under `veans`, so a wipe takes it with it.
- **terminal-notifier**: allow its notifications (Banners or Alerts), or the
  nix-config-sync Install offers never appear. See
  `nix-darwin/squonk/SYNC.md`.
- **Xcode**: left out of the config so the first switch stays short. Add
  `"Xcode" = 497799835;` to `homebrew.masApps` and switch again when you want
  it; installed any other way, the next switch may remove it. The developer
  directory stays on the Command Line Tools from step 2, so SwiftUI macro
  builds (dj's GUI, for one) fail with `plugin for module 'SwiftUIMacros' not
  found`. Switch once:
  `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.
- **dj** (music-stuff): its own re-provisioning steps live in that repo's
  `CLAUDE.md`, under "After a machine wipe".

### Restore app preferences before the first launch

If you are restoring from a backup, ask two questions per app, in order.

First, does it sync its own settings from the cloud? Raycast does, and pushing
a stale local copy at a cloud-synced app only picks a fight with the sync.
Sign in and let it restore itself.

If it does not, get its preferences in place *before* you launch it the first
time. macOS caches preferences in `cfprefsd` on behalf of running processes,
so an app you have already opened is holding a fresh empty config in memory
and writes it over your restored file when it quits. Restoring first means it
comes up configured, and the permission grants below are all that is left.

Use `defaults import <domain> <file>` rather than copying the plist into
`~/Library/Preferences`, so `cfprefsd` picks the values up instead of
caching over them.

Licences ride along in those files, which is the part worth knowing before you
go hunting through old email: iStat Menus keeps its licence and its whole
menubar layout in `com.bjango.istatmenus.menubar.7`, and CleanShot keeps its
`activationKey` in `pl.maketheweb.cleanshotx`.

An app that was never launched has no live state to clobber, which makes this
free — but only until you open it. Do the restore pass first.

Once the switch has landed, remove the bootstrap scaffolding. Home-manager
provides `gh` and its credential helper from then on, and the hand-written
`~/.gitconfig` shadows home-manager's `~/.config/git/config` if it stays:

```bash
nix profile remove gh
rm ~/.gitconfig
```
