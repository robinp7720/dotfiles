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
desktop reveal.

Between the two, Hyprland would clear its first frames to black. The
`login-background` plugin draws the published wallpaper from the first frame.
The session entry sets `ODYSSEY_DEFER_PLUGINS=1`, which also moves the desktop
plugins behind the curtain: mapping it reloads the config, which unloads
`login-background`. A two-second timer does so if the curtain never appears,
including with reduced motion. Without a compatible plugin build, a black gap
remains. Rebuild the plugin alone with
`scripts/install_hyprland_plugins.sh --login-only` as the desktop user, and check
it with `journalctl -b -t odyssey-hyprland -g 'odyssey: desktop wallpaper ready'`.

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

The panel prefers DP-3, falls back to the first connector in sorted order, and
moves when outputs disappear. It adapts to scaling and scrolls at short heights.
The wallpaper fills every output, with an opaque fallback if it cannot be read.
Configuration is validated before connecting to Wayland or greetd.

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
default image as `wallpaper`, other images by connector in `outputs/`, the
values from `monitors.lua` in `monitors`, and Vigil's main monitor in
`main-output`, which shows the login form instead of `preferred_output`. It runs at session start, after a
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
