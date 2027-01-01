# Shell greeter

Rust/GTK4 login surface for greetd. It shows the desktop's rail, wallpapers and
Vigil Auth panel before login (see [the design contract](../../matugen/UI_STYLE.md)).
Authentication stays in greetd/PAM; the greeter only sends protocol requests and
renders their replies. It supports arbitrary secret/visible prompts, information,
errors, cancellation, remembered accounts/sessions, and installed Wayland/X11
sessions. Session commands retain their desktop-entry arguments; no shell parses
credentials or desktop entry commands. X11 entries use the existing startx path.

A rejected answer explicitly cancels greetd's failed authentication session and
opens a fresh prompt with the error still visible and the input focused. Submitted
credentials are cleared; retries never resend them. Each new attempt also clears
stale authentication left by a disconnected client. Cancellation is acknowledged
before proceeding, including a bounded second cancel when greetd's exited PAM
worker reports a broken pipe. Connection and session-creation failures remain
manual retries to avoid repeated automatic authentication attempts.

## Development

```sh
cargo test --locked --manifest-path tools/greeter/Cargo.toml
cargo clippy --locked --manifest-path tools/greeter/Cargo.toml --all-targets -- -D warnings
cargo build --release --locked --manifest-path tools/greeter/Cargo.toml
tools/greeter/target/release/shell-greeter --config shell-greeter/config.toml --check-config
tools/greeter/target/release/shell-greeter --config shell-greeter/config.toml --preview
```

Run previews in an isolated layer-shell compositor, since the panel takes keyboard
focus. Preview never opens GREETD_SOCK, writes remembered state, starts desktops,
or invokes power commands. Enter `wrong` for an authentication error, `otp` for a
second visible prompt, or `disconnect` for a simulated service failure. Other
responses complete the demonstration. Success previews the fade to the wallpaper
and back, then leaves the preview open.

For an end-to-end GTK test against a fake greetd socket, run
`tests/greeter_wayland_smoke.py` with the three isolated compositor environment
variables documented in its header. This verifies the actual widget-to-protocol
path without PAM or real session startup, including two rejected passwords,
cleanup after a broken pipe, and a successful retry with a second PAM prompt.

Start the isolated Hyprland itself with `HYPRLAND_NO_SD_VARS=1`,
`HYPRLAND_NO_SD_TARGET=1`, and `HYPRLAND_NO_SD_NOTIFY=1`, and a minimal config
without desktop startup commands. A separate Wayland socket alone does not
isolate user systemd: without these flags, starting/exiting a nested compositor
can replace the live activation environment and stop the live desktop services.

## Interaction motion

The panel enters with a short slide and fade; the rail stays still. Buttons have
a small spring return; new prompts slide in, rejected answers nudge the response
area, and accepted launch shows a checkmark while the panel lifts into the
existing fade. Motion never delays authentication or focus. Pressing a key or
pointer button settles the entrance immediately. Interrupted effects continue
from their current position; settled and unmapped widgets release their frame
callbacks. The wallpaper stays static.

GTK's animation setting and `SHELL_SESSION_REDUCED_MOTION=1` cover all of these
interactions, CSS transitions, the spinner, and the session curtain. Disabling
GTK animations during a movement settles it immediately; pending status text
remains visible.

In the isolated compositor environment described above, also run:

```sh
# Export XDG_RUNTIME_DIR, WAYLAND_DISPLAY, HYPRLAND_INSTANCE_SIGNATURE from
# the matching GREETER_TEST_* values. Each GTK test needs its own process.
cargo test --locked --manifest-path tools/greeter/Cargo.toml motion::tests::gtk_motion_lifecycle -- --ignored --test-threads=1
cargo test --locked --manifest-path tools/greeter/Cargo.toml ui::tests::animated_preview_interactions -- --ignored --test-threads=1
python3 tests/greeter_motion_wayland_smoke.py
```

Repeat the two GTK tests with `SHELL_SESSION_REDUCED_MOTION=1`. The motion test
checks actual transforms, pointer targeting, interrupted and repeated effects,
callback cleanup, and switching GTK animations off mid-flight. The UI test covers
retry focus, additional prompts, cancellation, simulated service failure,
power-confirmation focus and scrolling, and preview success without persistence.
Run it on a short/scaled output too. The screenshot test checks intermediate
entrance frames and a static reduced-motion entrance; set
`GREETER_TEST_ARTIFACT_DIR` to save the captures.

See the [captured entrance](../../artifacts/shell-greeter/motion-entrance.gif)
and [verification notes](../../artifacts/shell-greeter/README.md).

## Session handoff

The greeter and the selected Hyprland session share tty1. Both launch through
`systemd-cat` so diagnostic output goes to the journal while input stays on
the seat. The greeter checks its private session directory first, preserving
the `wayland:hyprland.desktop` ID and leaving other desktop entries alone.
Check both launches after a fresh boot with
`journalctl -b -t odyssey-greeter -t odyssey-hyprland`.
Run `python3 tests/greeter_tty_test.py` to check output routing on a pseudo-TTY.

After greetd acknowledges session launch, the greeter covers every output
over 240 ms before exiting. Failed authentication or launch never fades the UI.
The cover shows each output's published wallpaper and an empty rail, so only the
panel and the rail's contents appear to leave. The desktop reveal starts from
the same picture. An unreadable image falls back to black. Setting
`SHELL_TRANSITION_WALLPAPER` to an image replaces the published one for the
desktop reveal, as the Odyssey boot images do.

Between the two, Hyprland would clear its first frames to black. The
`login-background` plugin draws the published wallpaper from the first frame.
The session entry sets `ODYSSEY_DEFER_PLUGINS=1`, which also moves the desktop
plugins behind the curtain. Without a compatible plugin build, a black gap remains.

Keep the greeter's display mode equal to the desktop's. On Odyssey a change of
color format or colorimetry is a full modeset, and blocked the display for about
1.3 seconds each time. The desktop therefore publishes its monitor layout, which
`hyprland.lua` applies over the snapshot made at installation. Count the remaining
ones after a login with
`journalctl -b -t odyssey-hyprland -g 'drm: Modesetting' -o short-monotonic`.

The fade alone cannot prevent a monitor losing its signal. Aquamarine 0.16.0
explicitly disables KMS outputs during backend destruction. The greeter's
`shell-greeter-compositor` launcher opts into a private patched build that skips
that shutdown disable, allowing its existing `drmModeCloseFB` cleanup to leave
the last frame scanning out until the next compositor replaces it. Ordinary
monitor disconnection still disables the output. This changes neither the
system library nor the desktop session's backend.

The private build is pinned to upstream revision
`b77d67648336223a6c8fb88844ae316e7b72b574`. The launcher checks fingerprints of
Hyprland, the system Aquamarine library and the build's shared dependencies before
loading it; a mismatch falls back to stock Aquamarine. Rebuild and reinstall the
private backend after compatible package upgrades. Other Aquamarine versions use
the stock backend until the patch is reviewed for that version. This removes one
known signal interruption; driver and VT handoff may still cause a modeset, so
uninterrupted physical output must be checked with a real login on the target GPU.

Hyprland's desktop startup helper runs `shell-greeter --desktop-reveal` before
restarting the wallpaper and bar services. This mode does not load greeter
configuration, contact greetd or read/write authentication state. It reports
`ready` on stdout after drawing an opaque curtain on every discovered output;
the startup script waits at most two seconds for that handshake. Once awww has
an image and Vigil has a visible surface on every active output for two successive
checks, the curtain fades away over 320 ms. After four seconds it reveals anyway.
The transparent input region and absent keyboard focus keep it purely cosmetic.
New outputs receive matching curtains while the helper is running.

GTK's reduced-motion setting or `SHELL_SESSION_REDUCED_MOTION=1` skips both
animations and the desktop readiness wait. Turning GTK animations off during a
transition releases it immediately. The greeter setting belongs to the greeter
account; a user-session preference alone does not change that separate account.
Desktop reveal currently targets Hyprland with awww and Vigil; other selected
sessions still receive the greeter fade-out but use their own startup behavior.

`tests/session_transition_wayland_smoke.py` exercises real GTK surfaces in an
isolated Hyprland using fixture readiness queries, captured fade frames, the
missing-service timeout and reduced motion. It requires grim and Python Pillow.
This and the fake-greetd test do not establish physical VT/display handoff timing;
that requires a real logout/login acceptance pass.
An isolated fake-greetd capture of the fade is saved in
[`artifacts/shell-greeter/handoff-fade.png`](../../artifacts/shell-greeter/handoff-fade.png).

The panel prefers DP-3, falls back to the first connector in sorted order, and
moves when outputs disappear. It adapts to scaling and scrolls at short heights.
The wallpaper fills every output, with an opaque fallback if it cannot be read.
Configuration is validated before connecting to Wayland or greetd.

## Odyssey laptop boot and login

This setup targets the existing Odyssey systemd-boot, mkinitcpio, TPM, greetd
and private Aquamarine installation. It assumes greeter UID 965 and the
2880×1800 eDP-1 panel at scale 1.2. The firmware framebuffer must also be 2880×1800. It needs ImageMagick and the Angular
theme installed in `/usr/share/plymouth/themes/angular`, libpng and the private
backend build dependencies listed below. Run from the repo root.

```sh
cargo build --locked --release --manifest-path tools/greeter/Cargo.toml
scripts/build_greeter_handoff.sh --boot-trial
theme=$(mktemp -d)
tools/greeter/boot/prepare.sh "$theme"
tools/greeter/boot/build.sh "$theme" --check
# Choose one deployment mode after checking the image.
# For one boot only
sudo tools/greeter/boot/build.sh "$theme" --stage
# For a first persistent installation from the stock Arch entry
sudo tools/greeter/boot/build.sh "$theme" --install
```

The persistent installer preserves the stock Arch and recovery images and
adds an `angular` preset to `/etc/mkinitcpio.d/linux.preset`. It builds the
new preset in temporary storage and checks it before selecting
`arch-odyssey.efi` with `bootctl set-default`. Kernel updates rebuild all
three images. The hook at `/etc/initcpio/install/angular_handoff` reads a
root-owned snapshot from `/usr/local/share/odyssey-boot`. Its contents include
the login configuration and binaries. Later desktop edits and greeter builds
do not update the snapshot. The installer refuses to overwrite an existing
snapshot. The previous preset is in `/var/backups/odyssey-angular/linux.preset`.

The EFI splash is a still of Angular frame zero composited on the login
wallpaper. The 1440×900 wallpaper is prepared in advance and doubled to
the firmware resolution for the bitmap. Motion begins when Plymouth draws.

Preparation softens and dims a snapshot of the published login wallpaper.
The boot image on the EFI partition contains that image, Angular frames and
license, the greeter and its trial configuration. Use public assets only.
Wallpaper changes require rebuilding the trial. The normal Plymouth theme,
default boot entry and recovery image stay in place.

Both Hyprland instances use a separate Aquamarine build.
It initializes the first 2880×1800 XRGB8888 display buffer with the wallpaper
after the normal buffer clear. Only the greeter keeps its outputs enabled on
exit. If the installed libraries change, the launchers use the installed
backend. A missing image or failed buffer mapping leaves the normal clear
in place. A physical output reset can still interrupt the signal.

On Odyssey, check the pixel copy with a separate offscreen GPU buffer.
This test needs the Intel render node and does not change the active display.

```sh
c++ -std=c++23 -O2 tests/greeter_first_frame.cpp $(pkg-config --cflags --libs gbm libdrm libpng) -o "$theme/verify"
"$theme/verify" "$theme/background.png"
```

The Angular initrd sets `UseSimpledrm=1` and `ShowDelay=0` in its initrd so Plymouth can
start on the firmware framebuffer while xe initializes. The script resizes
the wallpaper and recenters Angular when the native display appears. If the
firmware mode is unsuitable, Plymouth can wait for xe. A brief pause can
still occur while the firmware framebuffer is unavailable. Check initial
display ownership with `journalctl -b -o short-monotonic -u plymouth-start`.

Before Plymouth starts, the initrd copies the theme to
`/run/plymouth/themes/odyssey`. The descriptor, script and frames stay
accessible when Plymouth changes root before the Intel renderer is ready.
The initrd orders Plymouth's root change after udev cleanup. It inherits
the stock daemon command because Plymouth's `--debug-file` option also
sends traces to tty1 before and after the animation.

The initrd copies temporary files into `/run`. Private bind
mounts give greetd and its children the Angular greeter and a matching Hyprland
background. Plymouth releases the seat before greetd starts. If deactivation
fails, the ordinary quit units run. Otherwise a separate service waits up to
seven seconds for the login panel marker before asking Plymouth to quit.
This wait runs independently of login. The greeter logs its first frame request
and presentation time when GTK supplies feedback. Exercise the marker in the
isolated compositor with `GREETER_TEST_FRAME_MARKER=1 python3 tests/greeter_wayland_smoke.py`.

While the greeter owns the display, the finish service prepares the dormant console
framebuffer with a copy of the public login wallpaper. This covers the gap
between compositors on the laptop panel. It checks the active VT, graphics
mode, framebuffer owner, pixel format, geometry and row pitch before writing.
It leaves VT switching and console driver bindings alone. A configuration
mismatch skips the copy.

On the authenticated desktop, Hyprland normally clears its first rendered
frame while loading the background asynchronously. The temporary
`login-background` plugin loads the same `wall0.png` into Hyprland's background
texture before drawing that frame and skips the startup zoom and fade. When
the `session-transition` layer maps, the config reloads to unload the plugin
and enable the usual desktop plugins. A two-second timer triggers the reload
if the layer never appears, including with reduced motion.

Setup installs this plugin in the user's Hyprland plugin directory. To rebuild
it separately, run `scripts/install_hyprland_plugins.sh --login-only` as the
desktop user. The next Odyssey login uses it without rebuilding the boot image.
Missing or incompatible builds fall back to Hyprland's asynchronous background.
Check `journalctl -b -t odyssey-hyprland -g 'odyssey: desktop wallpaper ready'`
for the initial texture upload.

The finish service uses Python to watch for the greeter UI process to exit
for up to five minutes. It then samples tty1's text/graphics mode, display
activity and framebuffer owner names for four seconds. It never reads screen
pixels or keyboard input. This runs independently of the login session.

After boot, compare the splash and greeter display modes and check both
transitions visually. Use the monotonic journal to measure the delay.

```sh
journalctl -b -o short-monotonic -g 'odyssey: initial display buffer'
journalctl -b -o short-monotonic -u odyssey-plymouth-handoff -u odyssey-finish -u greetd
journalctl -b -o short-monotonic -t odyssey-greeter -t odyssey-hyprland
```

To cancel a pending trial, use `sudo bootctl set-oneshot ''`. Hold Space at
startup to select the regular Arch Linux or recovery entry. The boot after the
trial uses the persistent default. Once back on the normal image, remove only
`/boot/EFI/Linux/arch-odyssey-early.efi` to retire the trial before rebuilding.

## Deployment and rollback

`setup.sh` builds the greeter before installation and uses the narrow installer
below for root-owned files. `INSTALL_SYSTEM_CONFIG=0` skips all system changes.
For a greeter-only update after building:

```sh
scripts/build_greeter_handoff.sh
sudo bash scripts/install_greeter.sh "$USER"
scripts/awww_wallpaper_watcher.sh --greeter-only
```

The standalone executable lives in `/usr/local/bin`, the minimal compositor and
configuration in `/etc/shell-greeter`, and remembered state in the private,
greeter-owned `/var/lib/shell-greeter`. No executable or configuration required
before login is linked into a user's home. Setup copies the desktop owner's
0xProto font into `/usr/local/share/fonts/shell-greeter` so a user-only font
installation also works before login. Arch's `ttf-0xproto-nerd` supplies the
fallback family. Cantarell comes from the system. GTK4, GTK4 Layer Shell, greetd,
Hyprland/start-hyprland, the two interface fonts, and Python/GObject/GdkPixbuf for
asset publication are required. Install `gnome-keyring` for its PAM module.
X11 additionally needs startx and Xorg.

Building the private backend also requires Git, CMake, Ninja, a C++23 compiler,
pkg-config, `hyprwayland-scanner` and Aquamarine's development dependencies.
Setup reuses the tested library while its build script, patch, test harness,
artifacts and installed library hashes still match. A rebuild runs the upstream
non-display tests and a fake-KMS harness against the real backend. Stock
shutdown disables outputs, opt-in shutdown retains them and hotplug still
disables them. All paths release output objects and notify listeners. Run
`bash tests/greeter_handoff_launcher_test.sh` to check matching, stale and missing
dependency manifests. These tests never open a GPU or change the active session.
The installed library and its manifest live under
`/usr/local/lib/shell-greeter/handoff`, readable by the greeter without `/home`.
Renaming its `system.sha256` manifest disables the private backend for subsequent
greeter launches and restores the standard library without changing the UI.

The wallpaper watcher publishes what the desktop shows, using an atomic `current`
symlink in `/var/cache/shell-greeter`: Vigil's `colors.css` as `theme.css`, the
default image as `wallpaper`, other images by connector in `outputs/`, and the
values from `monitors.lua` in `monitors`. It runs at session start, after a
wallpaper or theme change, and after a Hyprland reload. Unchanged assets are left
alone. `--greeter-only` publishes without touching the desktop.

Only the desktop owner can publish assets; the greeter only reads them. It never
runs the owner's code: colors must be plain definitions, and the monitor layout
is a line of values per output, checked again by the greeter's compositor.
Disabled outputs are left out so a docked layout cannot blank the login screen.
A failed publication retains the old generation, and one previous generation is
kept. The pre-login process resolves all paths to one generation at startup.

The installer adds optional `pam_gnome_keyring.so` authentication and session
hooks to the existing Arch `/etc/pam.d/greetd` stack. PAM uses the password
from normal authentication to unlock the Login keyring when the session
opens. This applies to the next password login. It does not change screen
unlock or password changes. A keyring failure does not block login.

Installation backs up prior system files under `/var/backups/shell-greeter` and
switches greetd's configuration last. It does **not** restart greetd or terminate
the active desktop. Restart greetd only after ending the desktop session, or
reboot to activate the new configuration. Authentication, real compositor
handoff, X11 startup, return to greeter, multi-monitor hotplug, and power actions
need a real login-session acceptance pass; previews do not prove these paths.

Setup leaves any previous nwg-hello installation in place. To roll back,
restore `etc/greetd/config.toml` from the printed backup directory to
`/etc/greetd/config.toml`, then restart greetd from a TTY after ending the desktop
session (or reboot). To undo keyring integration separately, restore
`etc/pam.d/greetd` from the backup made when the hooks were added to
`/etc/pam.d/greetd`. Check for subsequent local changes before restoring.
