#!/usr/bin/env bash
# Exercise the monitor lifecycle without touching a compositor or receiver.
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cast="$root/scripts/cast_display.sh"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
export PATH="$work:/usr/bin:/bin" XDG_RUNTIME_DIR="$work" LOG="$work/actions"
export XDG_CURRENT_DESKTOP=Hyprland
unset HYPRLAND_INSTANCE_SIGNATURE NOTIFY_SOCKET

cat > "$work/hyprctl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
echo "$*" >> "$LOG"
case "$*" in
  '-j monitors all') echo "${EXISTING:-[]}" ;;
  'eval hl.monitor('*)
    [[ "$*" =~ mode\ =\ \"([0-9]+)x([0-9]+)@([0-9]+)\" ]]
    echo "${BASH_REMATCH[1]} ${BASH_REMATCH[2]} ${BASH_REMATCH[3]}" > "$LOG.mode"
    echo ok
    ;;
  'output create headless CAST-1') echo "${REPLY:-ok}" ;;
  '-j monitors')
    if [[ ! -e "$LOG.ready" ]]; then
      touch "$LOG.ready"
      echo '[]'
    else
      read -r width height fps < "$LOG.mode"
      printf '[{"name":"CAST-1","width":%s,"height":%s,"refreshRate":%s,"activeWorkspace":{"name":"3"}}]\n' "$width" "$height" "$fps"
    fi
    ;;
  'output remove CAST-1') echo ok ;;
  *) exit 1 ;;
esac
STUB
cat > "$work/gnome-network-displays" <<'STUB'
#!/usr/bin/env bash
echo picker >> "$LOG"
if [[ "${HOLD:-}" == 1 ]]; then
  echo "$$" > "$LOG.pid"
  exec sleep 10
fi
exit "${RESULT:-0}"
STUB
cat > "$work/busctl" <<'STUB'
#!/usr/bin/env bash
if [[ "$*" == *" StartStream s "* ]]; then
  echo "start ${!#}" >> "$LOG"
  if [[ -n "${WFD_MODE:-}" ]]; then
    "$WFD_HELPER" "${!#}" "$WFD_MODE" || exit 1
  fi
  printf '{"data":["%s"]}\n' "${UNIT:-gnome-network-displays-stream-${!#}.service}"
  exit
fi
echo "b ${RUNNING:-false}"
STUB
cat > "$work/systemctl" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$LOG"
if [[ "$2" == wait && "${HOLD:-}" == 1 ]]; then
  echo "$$" > "$LOG.pid"
  exec sleep 10
fi
STUB
cat > "$work/systemd-notify" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$LOG"
STUB
ln -s /usr/bin/true "$work/notify-send"
chmod +x "$work/"{hyprctl,gnome-network-displays,busctl,systemctl,systemd-notify}

"$cast"
diff -u - "$LOG" <<'EXPECTED'
-j monitors all
eval hl.monitor({ output = "CAST-1", mode = "1920x1080@30", position = "auto-right", scale = 1 })
output create headless CAST-1
-j monitors
-j monitors
picker
output remove CAST-1
EXPECTED

: > "$LOG"
if RESULT=1 "$cast"; then exit 1; fi
[[ "$(tail -1 "$LOG")" == 'output remove CAST-1' ]]

: > "$LOG"
if EXISTING='[{"name":"CAST-1"}]' "$cast"; then exit 1; fi
if RUNNING=true "$cast"; then exit 1; fi
if REPLY='creation failed' "$cast"; then exit 1; fi
if grep -Eq 'picker|output remove' "$LOG"; then exit 1; fi

# A repeated shortcut must not disturb a live session. Stopping the helper
# ends its own picker before the monitor disappears.
: > "$LOG"
HOLD=1 "$cast" &
helper=$!
for _ in {1..100}; do
  [[ -s "$LOG.pid" ]] && break
  sleep 0.02
done
picker="$(cat "$LOG.pid")"
if "$cast"; then exit 1; fi
kill -0 "$picker"
kill -TERM "$helper"
wait "$helper" || [[ "$?" == 143 ]]
if kill -0 "$picker" 2>/dev/null; then exit 1; fi
[[ "$(grep -c '^output remove CAST-1$' "$LOG")" == 1 ]]

: > "$LOG"
XDG_CURRENT_DESKTOP=niri "$cast"
[[ "$(cat "$LOG")" == picker ]]

uuid=609fe145-2000-4807-89ef-20554fbb26df
unit="gnome-network-displays-stream-$uuid.service"
: > "$LOG"
if "$cast" --receiver --invalid; then exit 1; fi
[[ ! -s "$LOG" ]]
if UNIT=other.service "$cast" --receiver "$uuid"; then exit 1; fi
if grep -q other.service "$LOG"; then exit 1; fi
[[ "$(tail -1 "$LOG")" == 'output remove CAST-1' ]]

: > "$LOG"
"$cast" --receiver "$uuid"
diff -u - "$LOG" <<EXPECTED
-j monitors all
eval hl.monitor({ output = "CAST-1", mode = "1920x1080@30", position = "auto-right", scale = 1 })
output create headless CAST-1
-j monitors
start $uuid
--user is-active --quiet $unit
--ready
--user wait $unit
output remove CAST-1
EXPECTED

# Miracast reports the actual mode after the initial portal selection.
: > "$LOG"
WFD_HELPER="$root/scripts/cast_monitor.sh" WFD_MODE=1280x720@60 "$cast" --receiver "$uuid"
[[ "$(cat "$LOG.mode")" == "1280 720 60" ]]
[[ "$(grep -c 'output create headless' "$LOG")" == 1 ]]
[[ "$(tail -1 "$LOG")" == 'output remove CAST-1' ]]
if "$root/scripts/cast_monitor.sh" "$uuid" 1280x720@60; then exit 1; fi

: > "$LOG.pid"
HOLD=1 "$cast" --receiver "$uuid" &
helper=$!
for _ in {1..100}; do
  [[ -s "$LOG.pid" ]] && break
  sleep 0.02
done
[[ -s "$LOG.pid" ]]
kill -TERM "$helper"
wait "$helper" || [[ "$?" == 143 ]]
grep -Fxq -- "--user stop --no-block $unit" "$LOG"
[[ "$(tail -1 "$LOG")" == 'output remove CAST-1' ]]

# AirPlay shares the same monitor and lock, but requires no Network Displays.
export XDG_CONFIG_HOME="$work/config" WAYLAND_DISPLAY=wayland-test
mkdir -p "$XDG_CONFIG_HOME/vigil-cast"
creds="$XDG_CONFIG_HOME/vigil-cast/airplay.json"
echo '{"tv":{"pairing_id":"paired","restore_token":"old-screen"}}' > "$creds"
cat > "$work/doubletake" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
echo "${0##*/} $*" >> "$LOG"
[[ -z "${DOUBLETAKE_CODE:-}" ]]
if [[ "${PAIR:-}" == 1 ]]; then
  printf 'Enter the PIN shown on the receiver: '
  IFS= read -r pin
  [[ "$pin" == "0123" ]]
  echo paired >> "$LOG"
fi
if [[ -n "${VIGIL_CAST_MONITOR:-}" ]]; then
  [[ -z "${REJECT:-}" ]] || exit 1
  "$VIGIL_CAST_MONITOR" "$VIGIL_CAST_OWNER" 1280x720@30
  "$VIGIL_CAST_MONITOR" "$VIGIL_CAST_OWNER" "${FINAL_MODE:-1280x720@30}"
fi
if [[ "${HOLD:-}" == 1 ]]; then
  echo "$$" > "$LOG.pid"
  exec sleep 10
fi
exit "${RESULT:-0}"
STUB
cat > "$work/pinentry-qt" <<'STUB'
#!/usr/bin/env bash
grep -qx GETPIN || exit 1
echo 'D 0123'
STUB
chmod +x "$work/"{doubletake,pinentry-qt}
target=(--airplay 192.0.2.1 7001 AA:BB:CC:DD:EE:FF)
: > "$LOG"
if "$cast" --airplay 192.0.2.1 7001 --debug; then exit 1; fi
if "$cast" --airplay 300.0.2.1 7001 "${target[3]}"; then exit 1; fi
if "$cast" --airplay 192.0.2.1 65536 "${target[3]}"; then exit 1; fi
if WAYLAND_DISPLAY='' "$cast" "${target[@]}"; then exit 1; fi
[[ ! -s "$LOG" ]]

RUNNING=true PAIR=1 DOUBLETAKE_CODE=unrelated "$cast" "${target[@]}"
jq -e '.tv == {"pairing_id":"paired"}' "$creds" >/dev/null
diff -u - "$LOG" <<EXPECTED
-j monitors all
eval hl.monitor({ output = "CAST-1", mode = "1920x1080@30", position = "auto-right", scale = 1 })
output create headless CAST-1
-j monitors
--ready
doubletake -target 192.0.2.1 -port 7001 -device-id AA:BB:CC:DD:EE:FF -creds $creds -audio-source output -port-range 60000-60002
paired
output remove CAST-1
EXPECTED

: > "$LOG"
ln -s doubletake "$work/vigil-doubletake"
XDG_CURRENT_DESKTOP=niri "$cast" "${target[@]}"
grep -q '^vigil-doubletake -target .* -port-range 60000-60002$' "$LOG"
if grep -q CAST-1 "$LOG"; then exit 1; fi
: > "$LOG"
if REJECT=1 "$cast" "${target[@]}"; then exit 1; fi
if grep -q CAST-1 "$LOG"; then exit 1; fi

: > "$LOG"
PAIR=1 FINAL_MODE=1440x900@60 "$cast" "${target[@]}"
[[ "$(grep -c 'output create headless' "$LOG")" == 1 ]]
[[ "$(grep -c 'eval hl.monitor' "$LOG")" == 2 ]]
[[ "$(cat "$LOG.mode")" == "1440 900 60" ]]
[[ "$(grep -E 'paired|output create' "$LOG")" == $'paired\noutput create headless CAST-1' ]]
[[ "$(tail -1 "$LOG")" == 'output remove CAST-1' ]]
[[ ! -e "$work/vigil-cast/mode" && ! -e "$work/vigil-cast/owner" ]]
if "$root/scripts/cast_monitor.sh" stale 1280x720@30; then exit 1; fi
for bad in '10000x1080@30' '800x600@0' '1280x720@30");' '4096x4096@30'; do
  if FINAL_MODE="$bad" "$cast" "${target[@]}"; then exit 1; fi
  [[ "$(tail -1 "$LOG")" == 'output remove CAST-1' ]]
done
: > "$LOG"
if RESULT=1 "$cast" "${target[@]}"; then exit 1; fi
[[ "$(grep -c 'eval hl.monitor' "$LOG")" == 1 ]]
[[ "$(tail -1 "$LOG")" == 'output remove CAST-1' ]]

: > "$LOG.pid"
HOLD=1 "$cast" "${target[@]}" &
helper=$!
for _ in {1..100}; do
  [[ -s "$LOG.pid" ]] && break
  sleep 0.02
done
sender="$(cat "$LOG.pid")"
[[ -n "$sender" ]]
if "$cast" --receiver "$uuid"; then exit 1; fi
kill -TERM "$helper"
wait "$helper" || [[ "$?" == 143 ]]
if kill -0 "$sender" 2>/dev/null; then exit 1; fi
[[ "$(tail -1 "$LOG")" == 'output remove CAST-1' ]]
# A normal systemd stop sends TERM to the whole service and succeeds.
: > "$LOG.pid"
NOTIFY_SOCKET="$work/notify" HOLD=1 "$cast" "${target[@]}" &
helper=$!
for _ in {1..100}; do
  [[ -s "$LOG.pid" ]] && break
  sleep 0.02
done
sender="$(cat "$LOG.pid")"
[[ -n "$sender" ]]
kill -TERM "$helper" "$sender"
wait "$helper"
[[ "$(tail -1 "$LOG")" == 'output remove CAST-1' ]]
echo 'Network display lifecycle passed.'
