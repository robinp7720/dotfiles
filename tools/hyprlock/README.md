# Wake and retry

This is a local fork of [Hyprlock v0.9.8](https://github.com/hyprwm/hyprlock/tree/v0.9.8).
The build checks out a pinned revision and applies the integration patch and
`Face.cpp` in a temporary directory. Rebuild with `tools/hyprlock/build.sh`
after a Hyprland library ABI change or an update to the patch or Face sources.
Rebuilding requires no root privileges. Keep the system Hyprlock installed.

## Enable on the Howdy laptop

The one-time opt-in is `tools/hyprlock/install.sh` as Robin. It needs Git,
CMake, Ninja, a C++23 compiler, hyprwayland-scanner and the Arch Hyprlock
build dependencies. The interface uses Symbols Nerd Font. The installer
expects Howdy already enrolled with `workaround = off`. Review the
`hyprlock-face` PAM file before approving the polkit prompt. The installer
leaves the existing login, Hyprlock, sudo and Howdy configuration alone.

The launcher selects the local binary only when the installed face policy
matches this checkout. To revert, move `tools/hyprlock/target/hyprlock-face`
out of the way. The next lock uses the system package and its existing PAM
policy. The separate PAM file can then be removed by an administrator.
Normal dotfiles setup does not enroll anyone or install authentication policy.

## Behavior

- Quiet shows the clock on every output. On the focused output, typing
  replaces the face icon with password dots. Escape clears the dots.
  The footer shows calendar, timer and media information when available.
- The fork scales fonts, offsets, input height and artwork together on each
  output. It uses the geometric mean of the compositor scale and the short
  screen edge relative to 1080 pixels. The short edge stays between 900 and
  1440 layout units. Percentages such as input width use the viewport directly.
  Stock Hyprlock uses the template's base dimensions.
- Super+L starts locked with the camera off. Enter with no text or a click
  on the prompt starts a scan. Enter after a timeout retries.
- Hypridle's display-on and resume hooks request a scan via SIGURG, scoped to
  the active user and Wayland display. A wake never grants access by itself.
- Typing, Escape or clicking Use password cancels the scan. Password entry
  goes to the same `login` service included by this laptop's Hyprlock policy.
  Face checks cannot start during another PAM conversation or with text entered.
- A separate, noninteractive PAM transaction must pass Howdy and the account
  checks. The worker has its own process group so cancellation can also stop
  the camera. Results from before suspend and scans older than ten seconds
  are discarded. Howdy controls the normal scan timeout.
- The stock launcher and its fallback do not understand face labels. Only the
  fork receives `--face` output from the runtime renderer.

Run `bash tests/session_lock_test.sh` for the launcher and renderer contracts.
On the enrolled laptop, verify manual locking, recognition after display sleep,
a timeout followed by Enter, and typing during a scan. Keep a second session
available when testing changes to PAM. Inspect events with
`journalctl --user -b -g 'pam_howdy|Wayland session got'`.
