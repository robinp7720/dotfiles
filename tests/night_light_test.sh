#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT_UNDER_TEST="$ROOT_DIR/scripts/night_light.sh"

fail() {
  printf 'not ok - %s\n' "$*" >&2
  exit 1
}

main() {
  local tmpdir fake_bin
  tmpdir="$(mktemp -d)"
  trap "rm -rf '$tmpdir'" EXIT
  fake_bin="$tmpdir/bin"
  mkdir -p "$fake_bin"

  # A fake hyprsunset IPC that remembers the temperature in a file.
  cat >"$fake_bin/hyprctl" <<'FAKE_HYPRCTL'
#!/usr/bin/env bash
state="$FAKE_KELVIN_FILE"
case "$*" in
  "hyprsunset temperature") cat "$state" ;;
  "hyprsunset temperature "*) printf '%s\n' "$3" >"$state"; echo ok ;;
  "hyprsunset identity") echo 6000 >"$state"; echo ok ;;
  *) exit 1 ;;
esac
FAKE_HYPRCTL
  chmod +x "$fake_bin/hyprctl"
  export FAKE_KELVIN_FILE="$tmpdir/kelvin"
  export XDG_CONFIG_HOME="$tmpdir/empty"
  echo 6000 >"$FAKE_KELVIN_FILE"

  run() { PATH="$fake_bin:$PATH" "$SCRIPT_UNDER_TEST" "$@"; }

  [[ "$(run status)" == off ]] || fail "neutral temperature should report off"
  run toggle
  [[ "$(cat "$FAKE_KELVIN_FILE")" == 4000 ]] || fail "toggle should warm the screen"
  [[ "$(run status)" == on ]] || fail "a warm temperature should report on"
  run toggle
  [[ "$(cat "$FAKE_KELVIN_FILE")" == 6000 ]] || fail "toggle should restore neutral colors"
  NIGHT_LIGHT_KELVIN=3500 run on
  [[ "$(cat "$FAKE_KELVIN_FILE")" == 3500 ]] || fail "on should honor NIGHT_LIGHT_KELVIN"

  # Desktop Settings keeps a temperature per machine and applies it while on.
  export XDG_CONFIG_HOME="$tmpdir/config"
  local saved="$XDG_CONFIG_HOME/hypr/night_light.local"
  mkdir -p "$XDG_CONFIG_HOME/hypr"
  run set 3000
  [[ "$(cat "$FAKE_KELVIN_FILE")" == 3000 ]] || fail "set should apply while the light is on"
  [[ "$(run show)" == '{"enabled": true, "kelvin": 3000, "changed": true}' ]] || fail "show should report the saved temperature"
  for kelvin in 0 900 6000 30000 warm '3000; id' ''; do
    if run set "$kelvin" 2>/dev/null; then fail "set should refuse '$kelvin'"; fi
  done
  [[ "$(cat "$saved")" == 3000 ]] || fail "a refused temperature should not be saved"
  echo broken >"$saved"
  run on
  [[ "$(cat "$FAKE_KELVIN_FILE")" == 4000 ]] || fail "a broken file should fall back to the default"
  run off
  run set 3500
  [[ "$(run status)" == off ]] || fail "set should not turn the light on"
  run toggle
  [[ "$(cat "$FAKE_KELVIN_FILE")" == 3500 ]] || fail "toggle should use the saved temperature"
  run set 4000
  [[ ! -e "$saved" ]] || fail "the default should not be kept as a change"

  run off
  [[ "$(run status)" == off ]] || fail "off should restore neutral colors"
  if run bogus 2>/dev/null; then
    fail "unknown commands should fail"
  fi

  printf 'ok - night light tests passed\n'
}

main "$@"
