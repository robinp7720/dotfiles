#!/usr/bin/env bash
# Switch the hyprsunset night light. Luma and Vigil both call this so the
# warm temperature and the on/off test live in one place.
set -euo pipefail

DEFAULT_KELVIN=4000
# hyprsunset reports 6000K when no filter is applied.
NEUTRAL_KELVIN=6000
# The temperature chosen on this machine in Desktop Settings.
SAVED="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/night_light.local"

valid_kelvin() {
  [[ "$1" =~ ^[1-9][0-9]{3}$ && "$1" -lt "$NEUTRAL_KELVIN" ]]
}

saved_kelvin() {
  local kelvin=""
  if [[ -r "$SAVED" ]]; then
    read -r kelvin <"$SAVED" || true
  fi
  if valid_kelvin "$kelvin"; then
    printf '%s\n' "$kelvin"
  fi
}

night_kelvin() {
  local kelvin
  kelvin="${NIGHT_LIGHT_KELVIN:-$(saved_kelvin)}"
  printf '%s\n' "${kelvin:-$DEFAULT_KELVIN}"
}

current_kelvin() {
  hyprctl hyprsunset temperature 2>/dev/null | tr -dc '0-9'
}

is_on() {
  local kelvin
  kelvin="$(current_kelvin)"
  [[ -n "$kelvin" && "$kelvin" -lt "$NEUTRAL_KELVIN" ]]
}

turn_on() {
  hyprctl hyprsunset temperature "$(night_kelvin)" >/dev/null
}

turn_off() {
  hyprctl hyprsunset identity >/dev/null
}

case "${1:-toggle}" in
  on)
    turn_on
    ;;
  off)
    turn_off
    ;;
  toggle)
    if is_on; then
      turn_off
    else
      turn_on
    fi
    ;;
  status)
    if is_on; then
      echo on
    else
      echo off
    fi
    ;;
  set)
    valid_kelvin "${2:-}" || {
      echo "the night light needs a temperature from 1000 to $((NEUTRAL_KELVIN - 1))" >&2
      exit 2
    }
    if [[ "$2" == "$DEFAULT_KELVIN" ]]; then
      rm -f -- "$SAVED"
    else
      printf '%s\n' "$2" >"$SAVED"
    fi
    if is_on; then
      turn_on
    fi
    ;;
  show)
    # For Desktop Settings.
    printf '{"enabled": %s, "kelvin": %s, "changed": %s}\n' \
      "$(is_on && echo true || echo false)" "$(night_kelvin)" \
      "$([[ -n "$(saved_kelvin)" ]] && echo true || echo false)"
    ;;
  *)
    echo "usage: $(basename "$0") [on|off|toggle|status|show|set KELVIN]" >&2
    exit 2
    ;;
esac
