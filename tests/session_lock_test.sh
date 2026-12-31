#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() {
  printf 'not ok - %s\n' "$*" >&2
  exit 1
}

assert_contains() {
  local file="$1"
  local expected="$2"
  grep -Fq -- "$expected" "$file" || fail "$file did not contain: $expected"
}

make_stubs() {
  local bin_dir="$1"
  mkdir -p "$bin_dir"

  cat > "$bin_dir/hyprctl" <<'EOF'
#!/usr/bin/env bash
if [[ "${TEST_COMPOSITOR:-hyprland}" != "hyprland" ]]; then exit 1; fi
printf '%s\n' "$*" >> "${TEST_LOG:?}"
case "$*" in
  "monitors -j") printf '%s\n' '[]' ;;
  "monitors") printf '%s\n' 'Monitor DP-5' ;;
  "activeworkspace -j") printf '%s\n' '{"name":"2","monitor":"DP-5"}' ;;
esac
EOF

  cat > "$bin_dir/niri" <<'EOF'
#!/usr/bin/env bash
if [[ "${TEST_COMPOSITOR:-hyprland}" != "niri" ]]; then exit 1; fi
printf '%s\n' "$*" >> "${TEST_LOG:?}"
case "$*" in
  "msg outputs") printf '%s\n' 'Output DP-4' ;;
  "msg --json focused-output") printf '%s\n' '{"name":"DP-4"}' ;;
esac
EOF

  cat > "$bin_dir/pgrep" <<'EOF'
#!/usr/bin/env bash
exit "${TEST_PGREP_EXIT:-1}"
EOF

  cat > "$bin_dir/pkill" <<'EOF'
#!/usr/bin/env bash
printf 'pkill %s\n' "$*" >> "${TEST_LOG:?}"
EOF

  cat > "$bin_dir/hyprlock" <<'EOF'
#!/usr/bin/env bash
printf 'hyprlock %s\n' "$*" >> "${TEST_LOG:?}"
exit "${TEST_HYPRLOCK_EXIT:-0}"
EOF

  cat > "$bin_dir/swaylock" <<'EOF'
#!/usr/bin/env bash
printf 'swaylock %s\n' "$*" >> "${TEST_LOG:?}"
EOF

  cat > "$bin_dir/vigil" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == "lockscreen snapshot" ]]; then
  printf '%s\n' '{"type":"lockscreen","snapshot":{"active_timer_label":"Tea & code","active_timer_remaining_seconds":90,"network_label":"Ethernet & lab","power_label":"Performance","unread_notifications":2}}'
else
  printf 'vigil %s\n' "$*" >> "${TEST_LOG:?}"
fi
EOF

  cat > "$bin_dir/local-ai" <<'EOF'
#!/usr/bin/env bash
printf 'local-ai %s\n' "$*" >> "${TEST_LOG:?}"
EOF

  cat > "$bin_dir/noop" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

  cat > "$bin_dir/render" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${TEST_RUNTIME_CONFIG:?}"
EOF

  cat > "$bin_dir/brightnessctl" <<'EOF'
#!/usr/bin/env bash
printf 'brightnessctl %s\n' "$*" >> "${TEST_LOG:?}"
EOF

  cat > "$bin_dir/wluma" <<'EOF'
#!/usr/bin/env bash
[[ "$*" == "status --json" && -n "${TEST_WLUMA:-}" ]] || exit 1
printf '{"idle":{"enabled":%s},"outputs":[{"type":"backlight"}]}\n' "$TEST_WLUMA"
EOF

  chmod +x "$bin_dir"/*
}

test_runtime_renderer() {
  local workdir="$1"
  local bin_dir="$2"
  local rendered="$workdir/rendered.conf"

  PATH="$bin_dir:/usr/bin:/bin" \
  TEST_LOG="$workdir/renderer.log" \
    "$ROOT_DIR/scripts/render_hyprlock_config.sh" \
      --output DP-5 \
      --destination "$rendered" >/dev/null
  assert_contains "$rendered" 'monitor = DP-5'
  assert_contains "$rendered" 'text = Press Enter to unlock'
  assert_contains "$rendered" 'swap_font_color = false'
  assert_contains "$rendered" 'placeholder_text = $PAMPROMPT'
  [[ "$(grep -Fc 'monitor = DP-5' "$rendered")" -eq 11 ]] ||
    fail "renderer did not target every dashboard widget"
  [[ "$(stat -c %a "$rendered")" == "600" ]] || fail "runtime config is not user-only"
  if grep -Eq 'face:enabled|face:toggle|\$FACE(ICON|STATUS)' "$rendered"; then
    fail "stock Hyprlock received settings reserved for the fork"
  fi

  "$ROOT_DIR/scripts/render_hyprlock_config.sh" --face --output DP-5 \
    --destination "$rendered" >/dev/null
  assert_contains "$rendered" 'pam:module = login'
  assert_contains "$rendered" 'face:enabled = true'
  assert_contains "$rendered" 'text = $FACEICON'
  assert_contains "$rendered" 'text = $FACESTATUS'
  assert_contains "$rendered" 'swap_font_color = true'
  assert_contains "$rendered" 'fail_color = $lock_error'
  if grep -Fq 'swap_font_color = false' "$rendered"; then fail 'stock colors leaked into face config'; fi
  assert_contains "$rendered" 'onclick = face:toggle'
  assert_contains "$rendered" 'hide_cursor = false'
  assert_contains "$rendered" 'ignore_empty_input = true'
  # Measure the actual widgets so other labels at the same offset can't mask a mismatch.
  local icon_position input_position
  icon_position="$(awk '/text = \$FACEICON/ {icon=1} icon && /position =/ {print $3, $4; exit}' "$rendered")"
  input_position="$(awk '/^input-field \{/ {field=1} field && /position =/ {print $3, $4; exit}' "$rendered")"
  [[ -n "$icon_position" && "$icon_position" == "$input_position" ]] ||
    fail "face icon and password dots must share a position"
  if grep -Eq 'position = .*%' "$rendered"; then
    fail "widget offsets must scale with the type, independently of the aspect ratio"
  fi
  assert_contains "$rendered" 'size = 52%, 64'
  [[ "$(grep -Fc 'monitor = DP-5' "$rendered")" -eq 12 ]] ||
    fail "face unlock widgets did not stay on the focused output"

  PATH="$bin_dir:/usr/bin:/bin" \
  TEST_LOG="$workdir/renderer.log" \
    "$ROOT_DIR/scripts/render_hyprlock_config.sh" \
      --output 'DP-5;exec=unsafe' \
      --destination "$rendered" >/dev/null
  ! grep -Fq 'exec=unsafe' "$rendered" || fail "unsafe connector reached generated config"

  : > "$workdir/renderer.log"
  PATH="$bin_dir:/usr/bin:/bin" \
  TEST_LOG="$workdir/renderer.log" \
  TEST_COMPOSITOR=hyprland \
    "$ROOT_DIR/scripts/render_hyprlock_config.sh" \
      --destination "$rendered" >/dev/null
  assert_contains "$rendered" 'monitor = DP-5'

  : > "$workdir/renderer.log"
  PATH="$bin_dir:/usr/bin:/bin" \
  TEST_LOG="$workdir/renderer.log" \
  TEST_COMPOSITOR=niri \
    "$ROOT_DIR/scripts/render_hyprlock_config.sh" \
      --destination "$rendered" >/dev/null
  assert_contains "$rendered" 'monitor = DP-4'
}

test_shared_lock_launcher() {
  local workdir="$1"
  local bin_dir="$2"
  local log="$workdir/lock.log"
  local runtime_config="$workdir/runtime.conf"
  : > "$runtime_config"
  : > "$log"

  PATH="$bin_dir:/usr/bin:/bin" \
  HOME="$workdir/home" \
  TEST_LOG="$log" \
  TEST_RUNTIME_CONFIG="$runtime_config" \
  HYPRLOCK_BIN="$bin_dir/hyprlock" \
  SWAYLOCK_BIN="$bin_dir/swaylock" \
  VIGIL_BIN="$bin_dir/vigil" \
  RENDER_CONFIG_BIN="$bin_dir/render" \
  ALBUM_ART_UPDATE_BIN="$bin_dir/noop" \
    "$ROOT_DIR/scripts/session_lock.sh"

  assert_contains "$log" "pkill --signal USR1 --require-handler --env WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-} -u $(id -u) -x vigil-auth"
  assert_contains "$log" 'local-ai cancel'
  assert_contains "$log" 'vigil control-center close'
  grep -Fxq "hyprlock --config $runtime_config --no-fade-in" "$log" ||
    fail "expected Hyprlock to wait for the screenshot and skip the fade-in"

  : > "$log"
  PATH="$bin_dir:/usr/bin:/bin" \
  HOME="$workdir/home" \
  TEST_LOG="$log" \
  TEST_RUNTIME_CONFIG="$runtime_config" \
  TEST_HYPRLOCK_EXIT=19 \
  HYPRLOCK_BIN="$bin_dir/hyprlock" \
  SWAYLOCK_BIN="$bin_dir/swaylock" \
  VIGIL_BIN="" \
  RENDER_CONFIG_BIN="$bin_dir/render" \
  ALBUM_ART_UPDATE_BIN="$bin_dir/noop" \
    "$ROOT_DIR/scripts/session_lock.sh"
  assert_contains "$log" 'swaylock --daemonize'

  : > "$log"
  PATH="$bin_dir:/usr/bin:/bin" \
  HOME="$workdir/home" \
  TEST_LOG="$log" \
  TEST_RUNTIME_CONFIG="$runtime_config" \
  TEST_PGREP_EXIT=0 \
  HYPRLOCK_BIN="$bin_dir/hyprlock" \
  SWAYLOCK_BIN="$bin_dir/swaylock" \
  VIGIL_BIN="$bin_dir/vigil" \
  RENDER_CONFIG_BIN="$bin_dir/render" \
  ALBUM_ART_UPDATE_BIN="$bin_dir/noop" \
    "$ROOT_DIR/scripts/session_lock.sh"
  [[ ! -s "$log" ]] || fail "active locker should make the launcher a no-op"
}

test_face_launcher() (
  local workdir="$1"
  local bin_dir="$2"
  local repo="$workdir/face"
  local log="$workdir/face.log"
  mkdir -p "$repo/scripts" "$repo/tools/hyprlock/target" "$repo/pam.d"
  # Test the installed and missing policy paths without depending on host PAM.
  sed "s|/etc/pam.d/|$repo/pam.d/|g" "$ROOT_DIR/scripts/session_lock.sh" > "$repo/scripts/session_lock.sh"
  cp "$ROOT_DIR/tools/hyprlock/hyprlock-face" "$repo/tools/hyprlock/"
  cp "$repo/tools/hyprlock/hyprlock-face" "$repo/pam.d/"
  touch "$repo/pam.d/login"
  cat > "$repo/tools/hyprlock/target/hyprlock-face" <<'EOF'
#!/usr/bin/env bash
set -eu
grep -Fq 'face:enabled = true' "$2"
printf 'face %s\n' "$*" >> "$TEST_LOG"
exit "${TEST_FACE_EXIT:-0}"
EOF
  chmod +x "$repo/tools/hyprlock/target/hyprlock-face"
  unset HYPRLOCK_BIN
  export PATH="$bin_dir:/usr/bin:/bin" TEST_LOG="$log" HOME="$workdir/home"
  export RENDER_CONFIG_BIN="$ROOT_DIR/scripts/render_hyprlock_config.sh"
  export ALBUM_ART_UPDATE_BIN="$bin_dir/noop" HYPRLOCK_RUNTIME_CONFIG="$repo/runtime.conf"
  bash "$repo/scripts/session_lock.sh"
  assert_contains "$log" "face --config $repo/runtime.conf --no-fade-in"
  if grep -q '^hyprlock ' "$log"; then fail 'stock locker ran after face unlock'; fi

  : > "$log"
  TEST_FACE_EXIT=1 bash "$repo/scripts/session_lock.sh"
  assert_contains "$log" "face --config $repo/runtime.conf --no-fade-in"
  assert_contains "$log" "hyprlock --config $repo/runtime.conf --no-fade-in"
  if grep -Fq 'face:enabled' "$repo/runtime.conf"; then fail 'stock fallback used fork settings'; fi

  : > "$log"
  echo 'different policy' > "$repo/pam.d/hyprlock-face"
  bash "$repo/scripts/session_lock.sh"
  if grep -q '^face ' "$log"; then fail 'unexpected PAM policy enabled the fork'; fi
  assert_contains "$log" "hyprlock --config $repo/runtime.conf --no-fade-in"
)

test_compositor_dpms_and_context() {
  local workdir="$1"
  local bin_dir="$2"
  local log="$workdir/actions.log"
  : > "$log"

  PATH="$bin_dir:/usr/bin:/bin" TEST_LOG="$log" TEST_COMPOSITOR=hyprland \
    "$ROOT_DIR/scripts/session_display.sh" off
  assert_contains "$log" 'dispatch hl.dsp.dpms({ action = "off" })'
  if grep -q '^pkill ' "$log"; then fail 'screen off requested a scan'; fi

  : > "$log"
  PATH="$bin_dir:/usr/bin:/bin" TEST_LOG="$log" TEST_COMPOSITOR=niri WAYLAND_DISPLAY=test-display \
    "$ROOT_DIR/scripts/session_display.sh" on
  assert_contains "$log" 'msg action power-on-monitors'
  assert_contains "$log" "pkill --signal URG --require-handler --env WAYLAND_DISPLAY=test-display -u $(id -u) -x hyprlock-face"
  assert_contains "$log" 'brightnessctl --class=backlight -r'

  PATH="$bin_dir:/usr/bin:/bin" TEST_LOG="$log" TEST_WLUMA=false \
    "$ROOT_DIR/scripts/session_display.sh" dim
  assert_contains "$log" 'brightnessctl --class=backlight -s set 10'

  : > "$log"
  local action
  for action in dim restore on; do
    PATH="$bin_dir:/usr/bin:/bin" TEST_LOG="$log" TEST_WLUMA=true \
      "$ROOT_DIR/scripts/session_display.sh" "$action"
  done
  assert_contains "$log" 'dispatch hl.dsp.dpms({ action = "on" })'
  if grep -Fq brightnessctl "$log"; then
    fail 'idle and wake actions must leave brightness to Wluma'
  fi

  local summary timer indicators
  indicators="$(VIGIL_BIN="$bin_dir/vigil" "$ROOT_DIR/scripts/lockscreen_context.sh" indicators)"
  [[ "$indicators" == '󰂚 2'* && "$indicators" != *lab* && "$indicators" != *Performance* ]] ||
    fail "unexpected lockscreen indicators: $indicators"
  summary="$(VIGIL_BIN="$bin_dir/vigil" "$ROOT_DIR/scripts/lockscreen_context.sh" summary)"
  timer="$(VIGIL_BIN="$bin_dir/vigil" "$ROOT_DIR/scripts/lockscreen_context.sh" timer)"
  [[ "$summary" == 'Ethernet &amp; lab  ·  Performance  ·  2 unread' ]] ||
    fail "unexpected lockscreen summary: $summary"
  [[ "$timer" == 'Focus · Tea &amp; code · 1:30' ]] ||
    fail "unexpected lockscreen timer: $timer"
}

main() {
  local workdir
  local bin_dir
  workdir="$(mktemp -d)"
  trap "rm -rf -- '$workdir'" EXIT
  bin_dir="$workdir/bin"
  make_stubs "$bin_dir"

  test_runtime_renderer "$workdir" "$bin_dir"
  test_shared_lock_launcher "$workdir" "$bin_dir"
  test_face_launcher "$workdir" "$bin_dir"
  test_compositor_dpms_and_context "$workdir" "$bin_dir"

  printf 'ok - session lock integration tests passed\n'
}

main "$@"
