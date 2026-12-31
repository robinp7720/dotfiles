# Network display helpers

Run `tools/network-displays/build.sh` as the desktop user after installing
`gnome-network-displays` 0.99 and its build dependencies (including Meson,
Ninja and glib2-devel). The script uses the cached Paru source archive when
available, checks its SHA-256 digest and builds the two headless programs
from [GNOME Network Displays 0.99.0](https://gitlab.gnome.org/GNOME/gnome-network-displays/-/tree/0.99.0)
with the local patches. Upstream is licensed under GPL-3.0-or-later.
No system binary, Polkit policy or firewall rule is installed by this build.

Reopen Vigil's Cast page to pick up a new build. Move the local `target`
directory aside to return to the packaged version.

- The daemon launches the stream helper next to itself. Vigil starts discovery
  on demand and waits for the selected receiver's stream unit before releasing
  the daemon. The desktop portal still prompts for the capture source.
- For a Vigil-owned Hyprland session the stream selects the largest
  advertised progressive Miracast mode up to 1920×1080, preferring 30 Hz
  at equal sizes. It calls `scripts/cast_monitor.sh` with the receiver UUID
  and selected mode before starting video. If no usable mode is advertised,
  it keeps the original 1080p30 fallback.
- The stock helper queries firewalld with a 500 ms timeout. A machine that
  requires authentication for that query can time out before the user responds.
  Use the existing permanent `P2P-WiFi-Display` zone when installed. NetworkManager
  assigns it to the Wi-Fi Direct interface. Firewalld continues to enforce
  the zone. If the zone is absent, allow time for normal authorization.
- Audio teardown synchronizes with the PulseAudio main loop and stops the
  loop before releasing its context. Stopping a session also exits the stream
  helper while the screen picker is open.
