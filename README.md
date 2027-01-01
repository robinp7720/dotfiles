# Robin's Dotfiles

Personal configuration for a Wayland desktop built around Hyprland and Niri. The repository installs compositor configuration, a generated visual theme, lock and login surfaces, helper scripts, Vigil, Luma, Kite Mail, TV mode, and the shell greeter.

## Highlights

- **Hyprland and Niri** share the same launch, lock, wallpaper, and cockpit workflows.
- **Vigil** is the always-visible desktop cockpit and notification server. It provides workspaces, urgent context, quick settings, timers, media, notifications, volume/brightness and idle-lock displays, and monitor-aware control-center placement.
- **Luma** is the command palette for applications, files, windows, passwords, system controls, and Vigil handoffs.
- **[Kite Mail](tools/kite/README.md)** uses GTK 4 and GNOME Online Accounts to read and send email. Run `kite-mail --demo` for a sample inbox.
- **[Desktop Settings](tools/settings/README.md)** changes the bar, notifications, idle and lock timing, window spacing and motion for one machine without editing tracked files.
- **Dynamic Matugen themes** cover Vigil, Luma, Hyprland, Hyprlock, Niri, Kitty, TV mode, and the native shell greeter.
- **Focused-output locking** renders a privacy-bounded Hyprlock dashboard with calendar, timer, media, network, power, and notification-count context.
- **Controller-first TV mode** temporarily moves the session to the TV and restores the previous monitor and service state afterwards.

## Installation on Arch Linux

Start with an up-to-date Arch system, Git and a regular account with sudo
access. Clone into `~/.dotfiles` because the shortcuts, wallpaper paths and
user units use that location. Run both scripts as the desktop user.

```bash
git clone https://github.com/robinp7720/dotfiles.git ~/.dotfiles
cd ~/.dotfiles
./install_dependencies.sh
./setup.sh
```

To inspect an existing machine without installing anything, run
`./install_dependencies.sh --check`. It checks the packages, shell plugins
and toolchains even on machines that predate the metapackage.

### Packages and updates

[arch/PKGBUILD](arch/PKGBUILD) defines the common build and runtime
dependencies. The installer bootstraps missing `base-devel` tools, keeps
existing Rust and Go toolchains, and builds `robin-dotfiles-meta` in a
temporary directory with [makepkg](https://man.archlinux.org/man/makepkg.8.en).
Pacman records the dependencies and accepts installed providers such as
`awww-git`. The package contains no files or install hooks. No AUR helper
is required.

After updating the checkout and its submodules, run `./install_dependencies.sh`
and `./setup.sh` again. The installer skips an up-to-date metapackage.
When editing its dependency list, increment `pkgrel`.
To remove just the package record, use `sudo pacman -R robin-dotfiles-meta`.
The desktop packages and user configuration remain installed.

Hyprland is the default session. Install `niri` for the alternative session,
or `xorg-server` and `xorg-xinit` for X11 logins. See `optdepends` in the
recipe for optional Luma controls. Calendar providers, Steam, Kodi, Spotify,
Codex, [local AI](tools/local-ai/README.md) and hardware-specific drivers
are separate. The optional `hyprshade.timer` needs Hyprshade and the
`vibrance` and `blue-light-filter` shaders.

### Desktop setup

`setup.sh` initializes missing submodules for the selected tools, builds the
Rust applications with their lockfiles, and builds the gesture and login background plugins
against the installed Hyprland. The binaries remain in the checkout so
rebuilding a tool updates its link in `~/.local/bin`.

Setup links the configuration under `~/.config`, creates missing Matugen
palettes without running reload hooks, and reloads the systemd user manager.
It backs up conflicting files, directories and symlinks beside their original
paths as `*.bak.<timestamp>`. Reruns preserve existing palettes, service
masks and Luma preferences. Hyprland and the greeter installer select the laptop profile when Linux reports a connected eDP panel on any GPU. Otherwise they select the desktop profile.

Use `INSTALL_SYSTEM_CONFIG=0 ./setup.sh` to skip sudo, the private greeter
backend build and system installation. Otherwise, when sudo is available,
setup installs the greeter and backs up the old system files under
`/var/backups/shell-greeter`. It leaves running login sessions alone. On a
fresh machine, enable `greetd.service` only if you intend to use it as the
display manager. See [the greeter guide](tools/greeter/README.md) for
previews and rollback.

### Desktop authentication

Hyprland and Niri start `vigil-auth.service` through the shared desktop startup
script. This GTK4 Polkit agent handles system authorization and TPM passkey
verification. SSH, keyring, login and terminal sudo prompts keep their own
handlers. The bar only watches for a per-output session bus name and can restart
without closing the prompt.

The agent reads `~/.config/vigil/auth.css` and the Matugen palette on each
request. Press Enter to submit or Escape to cancel. Details shows the Polkit
action and any supplied program and command line. The agent declines overlapping
requests and cancels a pending conversation when the session lock script runs
or its output disconnects.

After upgrading an existing session, log out and back in to switch agents.
Check registration failures with `journalctl --user -u vigil-auth.service`.
For a temporary rollback with `polkit-gnome` installed, stop the companion with
`systemctl --user stop vigil-auth.service`, then run
`/usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1` from the session.
Only one Polkit agent can register for the same login.

#### Optional Howdy support for Polkit

On the enrolled laptop, run `tools/vigil-auth/install_howdy.sh` after
`./setup.sh`. It builds `vigil-auth-howdy` with `makepkg` and installs it
with pacman. The installer checks the `robin` enrollment, IR camera path,
Howdy's `workaround = off` setting and the existing mask on the vendor
`10-howdy.conf`. The Polkit helper keeps its private `/dev` and gets access
to the configured IR camera only.

Review the action in **Details** before choosing **Use face**. The camera
starts only when you choose that button. **Use password** has initial focus,
and a failed scan falls back to the usual password prompt. A face match alone
can approve a Polkit request, including TPM passkey verification.
[Howdy warns that face recognition is weaker than a password](https://github.com/boltgolt/howdy#a-note-on-security).

Run `sudo pacman -R vigil-auth-howdy` to remove the override and return to
the distribution's Polkit policy. Login, sudo and screen lock use separate
PAM policies.

### TPM passkeys

On machines with `/dev/tpmrm0`, the dependency installer adds Go and
`tpm2-tss`. Setup builds the [tpm-fido fork](https://github.com/robinp7720/tpm-fido)
from `tools/tpm-fido` and links it at `~/.local/bin/tpm-fido`. Run
`./setup.sh --tpm-fido-only` to update just the authenticator. Set
`INSTALL_TPM_FIDO=0` to skip it or `INSTALL_TPM_FIDO=1` to stage it before
the TPM is available.

On Arch, setup installs the local `tpm-fido-support` package for the Polkit
action, UHID module and device permissions. It adds your account to `tss`
and `uhid` if needed. The latter permits creating virtual input devices.
After a group change, log out of all sessions or reboot. A user-only run
expects system support to be installed already.

The user service replaces the packaged startup link under the same name.
It requires Polkit verification by default. Existing machine-specific
overrides in `~/.config/systemd/user/tpm-fido.service.d/` still apply.
Keep automatic approval disabled unless you accept that any process with
access to the authenticator can request signatures without confirmation.
Setup leaves credential state under `$XDG_DATA_HOME/tpm-fido` (normally
`~/.local/share/tpm-fido`) untouched.

Check the effective configuration with `systemctl --user cat tpm-fido.service`
and its status with `systemctl --user status tpm-fido.service`.

### Zsh

Kitty starts Zsh without changing the account login shell. The installer clones
Oh My Zsh only if absent. It keeps an existing custom autosuggestions plugin
or installs Arch's `zsh-autosuggestions` package. `./setup.sh` links `zshrc`
to `~/.zshrc`. The `update` alias uses Paru, Yay or pacman in that order.
The Agnoster prompt uses the configured Nerd Font. Press Ctrl-R to search
history or Ctrl-T to preview and insert a file with fzf.

### Login keyring and SSH

The system greeter installer adds optional GNOME Keyring hooks to
`/etc/pam.d/greetd`. Log out and sign back in with your password to unlock
the Login keyring. Its password must match your account password. If they
differ, change the Login keyring password in Passwords and Keys (Seahorse).

User setup enables `gcr-ssh-agent.socket`. Hyprland sets `SSH_AUTH_SOCK`
directly and systemd passes it to `niri-session`'s compositor service.
GCR discovers SSH keys with a matching `.pub` file in `~/.ssh`. Check with
`ssh-add -l`. On first use of an encrypted key, enter its passphrase and
select automatic unlocking to save it in the keyring. Setup never copies
SSH keys or stores passphrases.

### Hyprland gesture plugins

Three-finger swipes drive a Mission Control overview from hymission. Swiping up
gathers the windows of the current workspace below a row of workspaces along
the top; swiping down gathers the windows from every workspace on the monitor
under the cursor. Both track the fingers and settle on release, and swiping the
opposite way closes the overview. Horizontal swipes switch workspaces, inside
the overview as well.

hymission comes from a fork at `tools/hymission`
([robinp7720/hymission](https://github.com/robinp7720/hymission), tracking
[gfhdhytghd/hymission](https://github.com/gfhdhytghd/hymission) as `upstream`).
Upstream's two-sided gesture spans every monitor on its wide side, and its
overview always reserves room for window search. The fork adds a
`forceall_only_active_monitor` option that keeps the wide side on one monitor
and a `search_enabled` option that removes search and its header. With an
upstream build, the config falls back to the same scopes on discrete swipes
that do not follow the fingers, and search stays. To rebuild both gesture
plugins, the login background plugin and the `hymission-search-input`
helper after a Hyprland upgrade, run

```bash
./scripts/install_hyprland_plugins.sh
```

Plugins must be rebuilt against the headers matching the installed Hyprland.
The build requires `make`, CMake, a C++23 compiler, GTK 4, gtk4-layer-shell,
libadwaita, and development files for Hyprland, Pixman, libdrm, Pango/Cairo,
libinput, libudev, Wayland, xkbcommon, and Lua. If the running Hyprland
matches the build, `hyprctl reload` loads a previously skipped plugin.
Plugins already in use pick up their rebuild at the next session start.

The Lua config loads only plugins with a matching build ABI. Stale plugins
can crash during static initialization before their own version checks run.
The installer verifies the development headers and writes a `.so.abi` file
for each successfully built local plugin. Hymission builds incrementally
until the ABI changes, which triggers a fresh CMake configuration and rebuild.
A compatible local hymission build takes precedence over a Hyprpm copy.

Restart the session after initial installation. When migrating an existing Hyprland session from `.conf` to Lua, use `hyprctl reload full-reset` once to switch parsers. Individual changes can be applied with `hyprctl reload`, `systemctl --user restart vigil.service`, or `systemctl --user restart awww-daemon.service awww-wallpaper.service`.

## Repository Layout

- `arch/PKGBUILD` — desktop dependency metapackage
- `tpm-fido/` — optional device rules and Polkit support package
- `hypr/`, `niri/` — compositor configuration and monitor layouts
- `bar/` — tracked Vigil runtime configuration and CSS
- `kitty/` — terminal configuration
- `matugen/` — theme source templates; generated outputs should not be edited directly
- `greetd/`, `shell-greeter/` — login screen configuration; `nwg-hello/` retains the legacy fallback
- `scripts/` — wallpaper, lockscreen, calendar, media, and session helpers
- `wallpapers/` — the four images used by the active wallpaper mapping
- `systemd/user/` — Vigil, wallpaper, TV-mode, Spotify, and Codex units
- `tools/bar`, `tools/launcher` — Vigil and Luma Git submodules
- `tools/hymission` — Git submodule with the Mission Control overview plugin fork
- `tools/logiops` — Git submodule with the Logitech device support fork; built and installed separately from `setup.sh`
- `tools/vigil-auth` — GTK4 Polkit agent with a separate user service
- `tools/kite` — GTK 4 mail client, desktop entry and icon
- `tools/settings` — libadwaita settings app for Vigil and Hyprland
- `tools/wallpaper-adapter` — Luma integration for awww and Matugen
- `tools/tv-mode` — controller-first couch-session tool
- `tools/greeter` — Rust/GTK4 login surface using greetd IPC
- `tv-mode/` — TV-mode configuration and theme
- `tests/` — desktop, theme, lock, wallpaper, and service contracts

## Everyday Controls

| Shortcut | Action |
| --- | --- |
| `Super+Space` | Toggle Luma search |
| `Super+Tab` | Toggle open-window search |
| `Super+Shift+Space` | Toggle desktop controls in Luma |
| `Super+P` | Toggle password search |
| `Super+/` | Search keyboard shortcuts (Niri: its own overlay) |
| `Super+Shift+V` | Search clipboard history |
| `Super+B` | Toggle quick settings on the focused output |
| `Super+Shift+N` | Toggle the notification inbox |
| `Super+L` | Lock through the shared session-lock lifecycle |
| `Super+T` | Start TV mode |
| `Super+Shift+T` | Cast to a network display |
| `Super+Arrow` | Focus a neighboring window |
| `Super+Shift+Arrow` | Move a window in that direction |
| `Super+Ctrl+Arrow` | Resize the current split |
| `Super+grave` | Return to the previous workspace |
| `Super+F` / `Super+Shift+F` | Toggle maximized / fullscreen |
| `Super+V` | Toggle floating |
| `Super+Ctrl+Space` | Cycle keyboard layouts |
| `Print` / `Shift+Print` | Screenshot an area / the focused monitor (Niri keeps its own `Print` UI; `Super+Print` is shared) |

The search button on every bar opens Luma on that monitor; right-click it for
windows. Luma's All, Apps, Windows, Controls, and Files filters preserve the search
text and are also available with `Ctrl+1` through `Ctrl+5`. Use the arrow keys and
Enter to select a result, or Escape to close. Repeating a shortcut closes its
surface; requesting a different mode or settings page switches to it.

Luma's Controls filter includes Vigil's live settings and actions. Opening Luma
closes an open quick-settings panel, and selecting a settings result hands control
back to Vigil. Matching windows appear in the initial search ranking beside apps.
Status checks have time limits and run off the UI thread.

Luma stays ready for 30 seconds after closing for faster repeat openings, then
exits automatically. Adjust `ui.idle_timeout_seconds` in
`~/.config/Luma/config.json` (`0` exits immediately). Closed windows release their
search state and stop polling. Vigil wakes immediately for launcher and settings
requests; live status updates reuse existing search results.

Vigil's control center is also available from the command line:

```bash
vigil control-center open
vigil control-center toggle
vigil control-center open --context notifications --output DP-3
vigil control-center close
```

### Cast a virtual monitor

Open **Cast** in Vigil Quick Settings or press **Super+Shift+T**. Luma
Controls also finds the page when you search for **AirPlay** or **Cast**.
Only one session runs at a time. Reopen Cast to stop it before switching
receivers.

On Hyprland, casting creates **CAST-1** to the right of your desktop. Select
it under **Monitors** in the screen picker. The local senders size it to
the negotiated video stream during setup. The session keeps that mode
through Hyprland reloads and removes its output on cancellation, failure
or disconnect. An existing output named `CAST-1` is left alone.

#### AirPlay

Install [Doubletake 0.7](https://github.com/omarroth/doubletake/releases/tag/v0.7.0)
(`doubletake-bin` on the AUR), `avahi` and `pinentry`. Enable
`avahi-daemon.service`. Use the Linux GStreamer build with `gst-plugin-pipewire`,
`gst-plugins-good`, `gst-plugins-bad`, `gst-plugins-ugly`, `gst-libav` and
`libfdk-aac`. On Intel graphics install `gst-plugin-va` and
`intel-media-driver` for DMA-BUF capture and hardware encoding.

1. Enable AirPlay on the receiver and connect both devices to the same LAN.
   Select the **AirPlay** entry in Cast. Only IPv4 receivers advertising
   screen mirroring appear. Audio-only speakers are excluded.
2. Accept any receiver prompt and enter its PIN or AirPlay password if asked.
   Select **CAST-1** in the monitor picker on Hyprland, or choose a monitor
   on Niri. Pairings are saved in `$XDG_CONFIG_HOME/vigil-cast/airplay.json`
   (default `~/.config/vigil-cast/airplay.json`). The picker opens on every cast.
3. For sound, select **doubletake** in Vigil's audio outputs. Reopen Cast
   and choose **Stop casting** to end sharing and remove the virtual monitor.

The [local Doubletake build](tools/doubletake/build.sh) creates the monitor
after pairing, just before the picker opens. It starts with the advertised
mirroring size, then applies the final width, height and frame rate before
encoding. Rebuild older local copies to enable this callback. The packaged
sender uses a fixed 1080p monitor.

The local build also fixes MacBook Air model `MacBookAir8,1`. This model advertises
PTP clock synchronization but can reject the session during setup. The patch
starts with NTP for this model and keeps the usual negotiation for other
receivers. A failed clock setup can surface as an HTTP 400 audio error
even during a silent stream.

With Go 1.25 or newer, Make, patch, GStreamer and libfdk-aac installed,
run these commands from the dotfiles root. Vigil prefers `vigil-doubletake`
on the user service path and falls back to `doubletake`.

```bash
tools/doubletake/build.sh
mkdir -p "$HOME/.local/bin"
ln -s "$PWD/tools/doubletake/target/vigil-doubletake" "$HOME/.local/bin/vigil-doubletake"
```

The sender uses UDP 60000–60002 for timing and audio. On this laptop
`public-mdns` allows inbound traffic on those three ports permanently.
The helper makes no firewall changes when starting or stopping a cast.
To apply the same rule on another machine after reviewing the zone, run

```bash
sudo firewall-cmd --permanent --zone=public-mdns --add-port=60000-60002/udp
sudo firewall-cmd --zone=public-mdns --add-port=60000-60002/udp
```

#### Miracast and Chromecast

Install [GNOME Network Displays](https://aur.archlinux.org/packages/gnome-network-displays)
0.99 (`gnome-network-displays` on the AUR). Build the
[local helpers](tools/network-displays/README.md) with
`tools/network-displays/build.sh` for the permanent Miracast zone and
audio cleanup fixes. Vigil uses the packaged daemon when the local build
is absent.

1. On the Philips 32PFS6908/12, choose **Sources → Screen Mirroring**.
2. In Cast, select **32PFS6908/12** under **Miracast**.
   The similarly named `PHILIPS_TV_` Chromecast entry lacks the receiver
   used for desktop video.
3. Share **CAST-1** under **Monitors** in the screen picker and accept
   the TV prompt. The picker starts at 1920×1080, 30 Hz. The local Miracast
   helper then chooses an advertised progressive mode up to 1080p and
   resizes the same output. Chromecast uses a fixed 1080p stream.
   The notification shows the workspace number.
4. Drag windows to the right or use **Super+Shift+number** to send a
   window to the indicated workspace. For TV audio, select the receiver
   in Vigil's audio outputs.
5. Reopen Cast and choose **Stop casting**. Closing Quick Settings leaves
   the stream running. When the stream ends, the virtual monitor is removed.

Niri uses its screen sharing portal and needs `xdg-desktop-portal-gnome`.
The original standalone picker remains available via `scripts/cast_display.sh`.

#### Wi-Fi discovery

Miracast uses Wi-Fi Direct and NetworkManager's temporary peer connection
in the permanent `P2P-WiFi-Display` firewalld zone. The regular Wi-Fi
connection stays in its own zone.

AirPlay and Chromecast discovery use Avahi and mDNS. The optional
[NetworkManager dispatcher](networkmanager/wifi_mdns.sh) assigns the
existing `public-mdns` zone to Wi-Fi client profiles using the public or
default zone when they connect. It preserves custom zones. This machine's
`public-mdns` zone allows the same services as `public` plus mDNS and
the three AirPlay UDP ports, including on public Wi-Fi. Other devices on
a shared network can discover locally advertised services. Network
isolation can still prevent casting.

To opt in on another machine, first review the two zones and ensure
`public-mdns` exists. Install the hook with
`sudo install -o root -g root -m755 networkmanager/wifi_mdns.sh /etc/NetworkManager/dispatcher.d/90-wifi-mdns`.
Removing that file stops automatic assignment. To restore a profile's
default zone, use `nmcli connection modify "PROFILE" connection.zone ""`.

## Configuration Notes

- Hyprland loads `hypr/hyprland.lua` and native Lua modules in `hypr/hyprland-config/` (Hyprland 0.55+). To override detection, set `HYPRLAND_PROFILE=laptop` or `HYPRLAND_PROFILE=desktop` before starting Hyprland, or use `--config ~/.config/hypr/hyprland-config/laptop.lua`. Matugen generates `hypr/colors.lua` and reloads the palette. Vigil, Luma, TV mode, and display helpers use the Lua IPC API; rebuild the tools when migrating.
- Hyprland seeds each profile once from `hypr/monitor_layouts/default.lua` (desktop) or `hypr/monitor_layouts/laptop.lua`. At login, `hypr/monitors.lua` links to the active local copy, `monitors-desktop.lua` or `monitors-laptop.lua`. Git ignores all three so nwg-displays edits stay on this machine. Desktop game modes only change the desktop copy. To reset a profile, remove its local copy while logged out and start that profile again. Niri uses `niri/outputs.kdl`.
- `scripts/awww_wallpapers.conf` maps wallpapers to outputs. `awww-daemon.service` owns the sole wallpaper daemon; `awww-wallpaper.service` applies images and follows output changes.
- The filenames under `wallpapers/` identify the original Wallhaven images.
- Personal shell settings can remain in `~/.config/environment`. Setup preserves that file; it is not needed by the desktop helpers and should not be copied into Git with credentials.
- Matugen writes generated palettes to ignored runtime paths. Run `matugen image <wallpaper> -c ~/.config/matugen/config.toml` to refresh them.
- Colors, geometry, motion, and reduced-motion options are documented in [the desktop design contract](matugen/UI_STYLE.md). Vigil reloads its theme automatically after Matugen generation.
- `scripts/session_lock.sh` closes transient Vigil UI, refreshes lock-safe context, and uses `swaylock` only as an emergency fallback.
- The Howdy laptop can opt into [face unlock on wake](tools/hyprlock/README.md). Super+L keeps the camera off until you press Enter with an empty password field or click the face unlock prompt.
- Vigil owns `org.freedesktop.Notifications`; normal notification clients such as `notify-send` continue to work.
- Set `AUTO_ENABLE_SPOTIFY_SERVICE=0` while running setup to skip the optional Bluetooth Spotify service.
- Codex maintenance runs at compositor login, at most once successfully per boot with a default 24-hour cooldown; it is not a daily timer. It first invokes Codex to group and commit all existing changes with relevant messages (nested submodules before their parent pointers), then attempts one evidenced improvement in an independent checkout. Commit-only failures stop the improvement pass. Automation leaves commits local; publish them separately, pushing submodules before the parent.
- Unregistered nested Git checkouts cause maintenance to skip before invoking Codex. Register them as submodules or exclude standalone local checkouts in the containing repository's `.git/info/exclude`. Automation commits are unsigned because signing agents are unavailable in the sandbox; normal Git signing settings are unchanged.
- Improvements require a valid JSON report and independent checks before integration. The wrapper only fast-forwards a still-clean, unchanged live checkout. Failed or concurrent runs retain the isolated checkout for inspection. Supported automatic edits are shell helpers, user service units, selected compositor configs, and documentation; submodule and automation changes require a separate task.
- Persistent automation settings go in `~/.config/codex-self-improve/environment` as `NAME=value` lines (systemd EnvironmentFile syntax). Use `CODEX_SELF_IMPROVE_DISABLED=1` to disable it. `CODEX_SELF_IMPROVE_AUTO_COMMIT=0` (or manual `--no-commit`) skips dirty repositories and retains validated improvements in isolation, without changing the live checkout. The launcher also imports these settings from the login environment.
- Run `scripts/codex_self_improve.sh --force` to bypass the boot/cooldown gates. Optional settings include `CODEX_SELF_IMPROVE_MODEL`, `CODEX_SELF_IMPROVE_PROFILE`, `CODEX_SELF_IMPROVE_COOLDOWN_HOURS` (default 24), and `CODEX_SELF_IMPROVE_TIMEOUT_SECONDS` (default 1800 per agent/validation phase). The unit also has a two-hour total timeout.
- Inspect `~/.local/state/codex-self-improve/last-summary.txt` and `last-run.log`. Valid failure reports include the agent's explanation in the summary and failure notification. Every attempt has its own directory under `runs/`, including skipped attempts; JSON reports, validation output, and candidate patches are retained there. Successful temporary checkouts are removed, while failed/pending checkouts remain for manual review and cleanup. Runtime dependencies include Codex, Git, jq, and util-linux `flock`.

## Validation

```bash
./install_dependencies.sh --check
makepkg -D arch --printsrcinfo
for script in setup.sh install_dependencies.sh scripts/*.sh hypr/scripts/modes/*.sh; do bash -n "$script" || exit 1; done
for test_file in tests/*.sh scripts/tests/*.sh; do bash "$test_file" || exit 1; done
niri validate -c niri/config.kdl
Hyprland --config hypr/hyprland-config/desktop.lua --verify-config
Hyprland --config hypr/hyprland-config/laptop.lua --verify-config
cargo test --manifest-path tools/bar/Cargo.toml
cargo test --manifest-path tools/launcher/Cargo.toml
cargo test --manifest-path tools/tv-mode/Cargo.toml
cargo test --manifest-path tools/greeter/Cargo.toml
```

Visible changes should also be checked with screenshots on the primary and reduced outputs. Long-session changes should verify that Vigil retains one audio subscriber and that awww owns one wallpaper layer per output.

## License

No explicit license has been provided. Treat the contents as personal reference unless you have permission to reuse them.
