#!/usr/bin/env bash
# Keep a separate Hyprland output for the lifetime of GNOME Network Displays.
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/session_common.sh"

fail() {
  printf '%s\n' "$1" >&2
  notify-send -u critical "Network display" "$1" || true
  exit 1
}

command -v gnome-network-displays >/dev/null ||
  fail "Install gnome-network-displays to cast to a TV."

# Other compositors provide their own sources through the screen sharing portal.
if ! is_hyprland_session; then
  exec gnome-network-displays
fi

# GApplication forwards a second launch to the original process and exits
# immediately. Don't tear down a screen while the user is still selecting it.
exec 9>"${XDG_RUNTIME_DIR:?}/cast-display.lock"
flock -n 9 || fail "A casting session is already open."
if [[ "$(busctl --user call org.freedesktop.DBus /org/freedesktop/DBus \
    org.freedesktop.DBus NameHasOwner s org.gnome.NetworkDisplays)" == 'b true' ]]; then
  fail "Close GNOME Network Displays before starting a virtual monitor."
fi

output=CAST-1
monitors="$(hyprctl -j monitors all)" || fail "Cannot reach Hyprland."
if jq -e --arg name "$output" 'any(.[]; .name == $name)' <<< "$monitors" >/dev/null; then
  fail "$output already exists. Leave it in place or remove it before casting."
fi

cleanup() {
  if [[ -n "${picker_pid:-}" ]]; then
    kill "$picker_pid" 2>/dev/null || true
    wait "$picker_pid" 2>/dev/null || true
  fi
  hyprctl output remove "$output" >/dev/null || notify-send "Network display" "Could not remove $output."
}

[[ "$(hyprctl output create headless "$output")" == ok ]] ||
  fail "Hyprland could not create $output."
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# Wait for hotplug before the portal enumerates monitors.
for _ in {1..40}; do
  workspace="$(hyprctl -j monitors | jq -r --arg name "$output" \
    '.[] | select(.name == $name) | .activeWorkspace.name // empty')"
  [[ -n "$workspace" ]] && break
  sleep 0.05
done
[[ -n "$workspace" ]] || fail "$output did not become ready."

notify-send "Cast workspace $workspace" "Share $output in the monitor picker, then choose the receiver. Close GNOME Network Displays to remove $output." || true
gnome-network-displays 9>&- &
picker_pid=$!
status=0
wait "$picker_pid" || status=$?
unset picker_pid
(( status == 0 )) || fail "GNOME Network Displays exited with status $status."
