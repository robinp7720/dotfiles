#!/usr/bin/env bash
# Exercise the monitor lifecycle without touching a compositor or receiver.
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cast="$root/scripts/cast_display.sh"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
export PATH="$work:$PATH" XDG_RUNTIME_DIR="$work" LOG="$work/actions"
export XDG_CURRENT_DESKTOP=Hyprland
unset HYPRLAND_INSTANCE_SIGNATURE

cat > "$work/hyprctl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
echo "$*" >> "$LOG"
case "$*" in
  '-j monitors all') echo "${EXISTING:-[]}" ;;
  'output create headless CAST-1') echo "${REPLY:-ok}" ;;
  '-j monitors')
    if [[ ! -e "$LOG.ready" ]]; then
      touch "$LOG.ready"
      echo '[]'
    else
      echo '[{"name":"CAST-1","activeWorkspace":{"name":"3"}}]'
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
echo "b ${RUNNING:-false}"
STUB
ln -s /usr/bin/true "$work/notify-send"
chmod +x "$work/"{hyprctl,gnome-network-displays,busctl}

"$cast"
diff -u - "$LOG" <<'EXPECTED'
-j monitors all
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
echo 'Network display lifecycle passed.'
