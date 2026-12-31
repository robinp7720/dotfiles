#!/usr/bin/env bash
# Keep a separate Hyprland output for the lifetime of a casting session.
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/session_common.sh"

fail() {
  printf '%s\n' "$1" >&2
  notify-send -u critical "Network display" "$1" || true
  exit 1
}

receiver=""
airplay=""
if [[ "${1:-}" == --airplay ]]; then
  [[ $# == 4 && "$2" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ &&
    "$3" =~ ^[1-9][0-9]{0,4}$ && "$3" -le 65535 &&
    "$4" =~ ^([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}$ ]] ||
    fail "Expected --airplay followed by an IPv4 address, port and device ID."
  IFS=. read -r -a octets <<< "$2"
  for octet in "${octets[@]}"; do
    (( 10#$octet <= 255 )) || fail "Invalid AirPlay address."
  done
  [[ -n "${WAYLAND_DISPLAY:-}" ]] || fail "AirPlay requires a Wayland screen picker."
  # Prefer the private sender with the MacBook Air timing fix.
  sender=doubletake
  if command -v vigil-doubletake >/dev/null; then
    sender=vigil-doubletake
  fi
  if ! command -v "$sender" >/dev/null || ! command -v pinentry-qt >/dev/null; then
    fail "Install Doubletake 0.7 and pinentry for AirPlay."
  fi
  airplay="$2"
else
  command -v gnome-network-displays >/dev/null ||
    fail "Install gnome-network-displays to cast to a TV."
  if (( $# )); then
    [[ $# == 2 && "$1" == --receiver && "$2" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] ||
      fail "Expected --receiver followed by a network display UUID."
    receiver="$2"
  elif ! is_hyprland_session; then
    exec gnome-network-displays
  fi
fi

# GApplication forwards a second launch to the original process and exits
# immediately. Don't tear down a screen while the user is still selecting it.
exec 9>"${XDG_RUNTIME_DIR:?}/cast-display.lock"
flock -n 9 || fail "A casting session is already open."
if [[ -z "$airplay" && "$(busctl --user call org.freedesktop.DBus /org/freedesktop/DBus \
    org.freedesktop.DBus NameHasOwner s org.gnome.NetworkDisplays)" == 'b true' ]]; then
  fail "Close GNOME Network Displays before starting a virtual monitor."
fi

output=""
stream=""
group_stopped=0
cleanup() {
  if [[ -n "${child_pid:-}" ]]; then
    if (( ! group_stopped )); then
      kill "$child_pid" 2>/dev/null || true
    fi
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

# systemd stops the whole control group. A second TERM forces Doubletake
# to exit before it can disconnect from the receiver.
if [[ -n "${NOTIFY_SOCKET:-}" ]]; then
  trap 'group_stopped=1; exit 0' TERM
fi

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

  if [[ -n "$receiver$airplay" ]]; then
    notify-send "Cast workspace $workspace" "Share $output in the monitor picker. Open Cast in Vigil to stop." || true
  else
    notify-send "Cast workspace $workspace" "Share $output in the monitor picker, then choose the receiver. Close GNOME Network Displays to remove $output." || true
  fi
fi

if [[ -n "$airplay" ]]; then
  # Pairings survive reconnects. Never reuse a previous portal selection
  # (the monitor may have been destroyed and recreated since then).
  umask 077
  dir="${XDG_CONFIG_HOME:-$HOME/.config}/vigil-cast"
  mkdir -p -- "$dir"
  creds="$dir/airplay.json"
  if [[ -f "$creds" ]]; then
    tmp="$(mktemp "$dir/.airplay.XXXXXX")"
    if ! jq 'del(.[].restore_token)' "$creds" > "$tmp" || ! mv -- "$tmp" "$creds"; then
      rm -f -- "$tmp"
      fail "Cannot read AirPlay pairings."
    fi
  fi

  # Send only explicitly routed audio. The portal handles monitor selection.
  unset DOUBLETAKE_CODE
  systemd-notify --ready
  coproc SENDER {
    exec "$sender" -target "$airplay" -port "$3" -device-id "$4" -creds "$creds" \
      -audio-source output -port-range 60000-60002 9>&-
  }
  child_pid=$SENDER_PID
  input=${SENDER[1]}
  # Doubletake 0.7 prints prompts to stdout without a newline. Keep the
  # PIN out of command arguments, the environment and the journal.
  while IFS= read -r -d ':' prompt; do
    case "$prompt" in
      *"Enter the "*"PIN"|*"Enter the "*"receiver"|*"Enter the "*"password")
        response="$(printf 'SETTITLE AirPlay\nSETDESC Enter the AirPlay PIN or receiver password for %s\nSETPROMPT AirPlay code\nGETPIN\nBYE\n' "$airplay" |
          pinentry-qt | sed -n 's/^D //p')" || exit 1
        [[ -n "$response" ]] || exit 0
        printf '%s\n' "${response//%25/%}" >&"$input"
        unset response
        ;;
      *) fail "Unexpected AirPlay prompt. Check the Doubletake version." ;;
    esac
  done <&"${SENDER[0]}"
  status=0
  wait "$child_pid" || status=$?
  unset child_pid
  (( status == 0 )) || fail "AirPlay failed. Check receiver access and UDP ports 60000–60002. See journalctl --user -u vigil-cast.service."
  exit 0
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
