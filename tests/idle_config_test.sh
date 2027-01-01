#!/usr/bin/env bash
# Check which idle rules the real hypridle registers from the tracked config.
# It runs for a moment beside the live one; no delay is short enough to fire.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -z "${WAYLAND_DISPLAY:-}" ]] || ! command -v hypridle >/dev/null; then
  printf 'Skipping idle config test: needs hypridle and a Wayland session.\n'
  exit 0
fi

TEMP_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT

check() {
  local name="$1" overrides="$2" expected="$3" directory="$TEMP_ROOT/$1" actual
  mkdir "$directory"
  cp "$ROOT/hypr/hypridle.conf" "$ROOT/hypr/hypridle.defaults.conf" "$directory/"
  if [[ -n "$overrides" ]]; then
    printf '%b' "$overrides" > "$directory/hypridle.local.conf"
  fi
  # The live instance already answers lock and sleep signals.
  sed -i '/^general {/,/^}/d' "$directory/hypridle.conf"
  timeout 1 stdbuf -oL -eL hypridle -c "$directory/hypridle.conf" > "$directory/log" 2>&1 || true
  actual="$(sed -n 's/.*Registered timeout rule for \([0-9]*\)s:.*/\1/p' "$directory/log" | paste -sd' ')"
  if [[ "$actual" != "$expected" ]] || grep -Fq 'Config error in' "$directory/log"; then
    printf '%s: expected rules "%s", got "%s"\n' "$name" "$expected" "$actual" >&2
    cat "$directory/log" >&2
    return 1
  fi
}

pids=()
check defaults '' '150 150 270 300 380 1800' & pids+=("$!")
check overrides '$lock_seconds = 600\n$dim_seconds = 60\n' '60 60 570 600 380 1800' & pids+=("$!")
check never_lock '$lock_seconds =\n' '150 150 380 1800' & pids+=("$!")
check never_anything '$dim_seconds =\n$lock_seconds =\n$screen_off_seconds =\n$suspend_seconds =\n' '' & pids+=("$!")
for pid in "${pids[@]}"; do
  wait "$pid"
done
printf 'Idle delays, overrides and disabled steps verified.\n'
