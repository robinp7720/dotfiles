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

receiver=""
if (( $# )); then
  [[ $# == 2 && "$1" == --receiver && "$2" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] ||
    fail "Expected --receiver followed by a network display UUID."
  receiver="$2"
elif ! is_hyprland_session; then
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

output=""
stream=""
cleanup() {
  if [[ -n "${child_pid:-}" ]]; then
    kill "$child_pid" 2>/dev/null || true
    wait "$child_pid" 2>/dev/null || true
  fi
  if [[ -n "$stream" ]]; then
    systemctl --user stop --no-block "$stream" || true
  fi
  if [[ -n "$output" ]]; then
    hyprctl output remove "$output" >/dev/null || notify-send "Network display" "Could not remove $output."
  fi
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

if is_hyprland_session; then
  name=CAST-1
  monitors="$(hyprctl -j monitors all)" || fail "Cannot reach Hyprland."
  if jq -e --arg name "$name" 'any(.[]; .name == $name)' <<< "$monitors" >/dev/null; then
    fail "$name already exists. Leave it in place or remove it before casting."
  fi

  [[ "$(hyprctl output create headless "$name")" == ok ]] ||
    fail "Hyprland could not create $name."
  output="$name"

  # Wait for hotplug before the portal enumerates monitors.
  for _ in {1..40}; do
    workspace="$(hyprctl -j monitors | jq -r --arg name "$output" \
      '.[] | select(.name == $name) | .activeWorkspace.name // empty')"
    [[ -n "$workspace" ]] && break
    sleep 0.05
  done
  [[ -n "$workspace" ]] || fail "$output did not become ready."

  if [[ -n "$receiver" ]]; then
    notify-send "Cast workspace $workspace" "Share $output in the monitor picker. Open Cast in Vigil to stop." || true
  else
    notify-send "Cast workspace $workspace" "Share $output in the monitor picker, then choose the receiver. Close GNOME Network Displays to remove $output." || true
  fi
fi

if [[ -n "$receiver" ]]; then
  # The manager owns discovery. It launches an independent stream service.
  # Keep the manager alive until its transient unit has been handed off.
  manager=org.gnome.NetworkDisplays.Manager
  result="$(busctl --user --timeout=4s --json=short call "$manager" \
    /org/gnome/NetworkDisplays/Manager "$manager" StartStream s "$receiver")" ||
    fail "Display unavailable. Reopen Cast and select the receiver again."
  expected="gnome-network-displays-stream-$receiver.service"
  [[ "$(jq -r '.data[0]' <<< "$result")" == "$expected" ]] ||
    fail "Unexpected response from Network Displays."
  stream="$expected"
  systemctl --user is-active --quiet "$stream" || fail "Could not start the display stream."
  systemd-notify --ready
  systemctl --user wait "$stream" 9>&- &
  child_pid=$!
  wait "$child_pid" || fail "The display stream failed."
  unset child_pid
  stream=""
  exit 0
fi

gnome-network-displays 9>&- &
child_pid=$!
status=0
wait "$child_pid" || status=$?
unset child_pid
(( status == 0 )) || fail "GNOME Network Displays exited with status $status."
