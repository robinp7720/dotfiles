#!/usr/bin/env bash
# Manage display power and idle brightness for the active session.

set -euo pipefail

idle_brightness() {
  # Wluma handles its own idle reduction. External changes can train it.
  if command -v wluma >/dev/null && wluma status --json 2>/dev/null |
      jq -e '.idle.enabled and any(.outputs[]; .type == "backlight")' >/dev/null; then
    return 0
  fi
  command -v brightnessctl >/dev/null || return 0
  if [[ "$1" == dim ]]; then
    brightnessctl --class=backlight -s set 10
  else
    brightnessctl --class=backlight -r >/dev/null 2>&1 || true
  fi
}

action="${1:-}"
case "$action" in
  dim|restore) idle_brightness "$action"; exit 0 ;;
  on|off) ;;
  *)
    printf 'Usage: %s {on|off|dim|restore}\n' "$0" >&2
    exit 2
    ;;
esac

if command -v hyprctl >/dev/null 2>&1 && hyprctl monitors >/dev/null 2>&1; then
  hyprctl dispatch "hl.dsp.dpms({ action = \"$action\" })" >/dev/null
elif command -v niri >/dev/null 2>&1 && niri msg outputs >/dev/null 2>&1; then
  if [[ "$action" == "on" ]]; then
    niri msg action power-on-monitors >/dev/null
  else
    niri msg action power-off-monitors >/dev/null
  fi
else
  printf 'No supported Wayland compositor is available for DPMS control.\n' >&2
  exit 1
fi

if [[ "$action" == "on" ]]; then
  # SIGURG only requests a scan in the fork. Never send an unlock signal.
  if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    pkill --signal URG --require-handler --env "WAYLAND_DISPLAY=$WAYLAND_DISPLAY" \
      -u "$(id -u)" -x hyprlock-face 2>/dev/null || true
  fi
  idle_brightness restore
fi
