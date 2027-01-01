#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
lua "$ROOT/tests/hyprland_plugin_abi_test.lua" "$ROOT"
grep -Fq 'match = { class = ".*" }, idle_inhibit = "fullscreen"' "$ROOT/hypr/hyprland-config/base.lua"
TEMP_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT

verify() {
  local config="$1"
  if ! Hyprland --config "$config" --verify-config > "$TEMP_ROOT/verify.log" 2>&1; then
    cat "$TEMP_ROOT/verify.log" >&2
    return 1
  fi
  if ! grep -Fq 'config ok' "$TEMP_ROOT/verify.log"; then
    cat "$TEMP_ROOT/verify.log" >&2
    return 1
  fi
}

mkdir -p "$TEMP_ROOT/hypr/hyprland-config" "$TEMP_ROOT/greeter"
cp -r "$ROOT/hypr/monitor_layouts" "$TEMP_ROOT/hypr/"
cp "$ROOT/hypr/hyprland.lua" "$TEMP_ROOT/hypr/"
cp "$ROOT/hypr/hyprland-config/"*.lua "$TEMP_ROOT/hypr/hyprland-config/"

# A clean install must work without a generated palette or monitor override.
HYPRLAND_PROFILE=desktop verify "$TEMP_ROOT/hypr/hyprland.lua"
HYPRLAND_PROFILE=laptop verify "$TEMP_ROOT/hypr/hyprland.lua"
verify "$TEMP_ROOT/hypr/hyprland-config/desktop.lua"
verify "$TEMP_ROOT/hypr/hyprland-config/laptop.lua"

# Exercise the real entry point and the greeter's standalone Lua loader with
# synthetic DRM connectors, including a panel on a secondary GPU.
profile_file="$TEMP_ROOT/hypr/hyprland-config/profile.lua"
sed -i "s|/sys/class/drm|$TEMP_ROOT/drm|" "$profile_file"
check_profile() {
  local expected="$1" override="${2:-}"
  [[ "$(HYPRLAND_PROFILE="$override" lua -e 'print(dofile(arg[1]))' - "$profile_file" </dev/null)" == "$expected" ]]
  for name in laptop desktop; do
    printf 'assert("%s" == "%s", "wrong profile")\n' "$name" "$expected" > "$TEMP_ROOT/hypr/monitors-$name.lua"
  done
  HYPRLAND_PROFILE="$override" verify "$TEMP_ROOT/hypr/hyprland.lua"
}
mkdir -p "$TEMP_ROOT/drm/card0-DP-1"
echo connected > "$TEMP_ROOT/drm/card0-DP-1/status"
check_profile desktop
check_profile laptop laptop
mkdir -p "$TEMP_ROOT/drm/card0-eDP-1" "$TEMP_ROOT/drm/card12-eDP-2"
echo disconnected > "$TEMP_ROOT/drm/card0-eDP-1/status"
check_profile desktop
echo connected > "$TEMP_ROOT/drm/card12-eDP-2/status"
check_profile laptop
check_profile desktop desktop
rm "$TEMP_ROOT/hypr/monitors-"{desktop,laptop}.lua

# Machine-local settings load last, so they win over the profile's own input.
cat > "$TEMP_ROOT/hypr/settings.lua" <<'LUA'
hl.config({ general = { gaps_in = 9 } })
hl.config({ decoration = { blur = { enabled = false } } })
hl.config({ animations = { enabled = false } })
hl.config({ input = { sensitivity = -0.2 } })
hl.config({ input = { touchpad = { natural_scroll = false } } })
LUA
HYPRLAND_PROFILE=laptop verify "$TEMP_ROOT/hypr/hyprland.lua"
printf 'hl.config({ general = { gaps_in = "invalid" } })\n' > "$TEMP_ROOT/hypr/settings.lua"
if HYPRLAND_PROFILE=laptop verify "$TEMP_ROOT/hypr/hyprland.lua" 2>/dev/null; then
  printf 'hyprland.lua did not load settings.lua.\n' >&2
  exit 1
fi
rm "$TEMP_ROOT/hypr/settings.lua"

# Render a representative palette and check its native Lua types as well.
python3 - "$ROOT" "$TEMP_ROOT/hypr/colors.lua" <<'PY'
from pathlib import Path
import re, sys
source = Path(sys.argv[1], 'matugen/templates/hyprland-colors.lua').read_text()
source = re.sub(r'\{\{colors\.\w+\.default\.hex_stripped\}\}', '83d2e3', source)
assert '{{' not in source
Path(sys.argv[2]).write_text(source)
PY
for layout in "$ROOT/hypr/monitor_layouts/"*.lua; do
  cp "$layout" "$TEMP_ROOT/hypr/monitors-desktop.lua"
  HYPRLAND_PROFILE=desktop verify "$TEMP_ROOT/hypr/hyprland.lua"
done

cat > "$TEMP_ROOT/ipc.lua" <<'LUA'
-- Constructor validation catches API/schema drift without dispatching actions.
hl.dsp.focus({ monitor = "DP-3" })
hl.dsp.focus({ workspace = "name:tv" })
hl.dsp.focus({ window = "address:0x123" })
hl.dsp.workspace.move({ workspace = "2", monitor = "DP-3" })
hl.dsp.window.move({ workspace = "2", window = "address:0x123", follow = false })
hl.dsp.window.center()
hl.dsp.window.fullscreen_state({ internal = 2, client = 2, action = "set" })
hl.dsp.dpms({ action = "off" })
hl.dsp.exit()
hl.monitor({ output = "DP-3", mode = "3840x2160@60.000", position = "-2160x1092", scale = 1.25, transform = 0, disabled = false })
LUA
verify "$TEMP_ROOT/ipc.lua"

# Greeter paths must work after installation, independently of the user's home.
cp "$ROOT/shell-greeter/hyprland.lua" "$TEMP_ROOT/greeter/"
cp "$ROOT/hypr/monitor_layouts/default.lua" "$TEMP_ROOT/greeter/monitors.lua"
cat > "$TEMP_ROOT/monitors" <<'LAYOUT'
eDP-1 2880x1800@120.0 0x0 1.2 - 10 auto 1
DP-2 3840x2160@60.0 -2160x0 1.25 1 - - -
DP-3 preferred auto auto - - - - ; os.exit()
LAYOUT
sed -i "s|/var/cache/shell-greeter/current/monitors|$TEMP_ROOT/monitors|" "$TEMP_ROOT/greeter/hyprland.lua"
verify "$TEMP_ROOT/greeter/hyprland.lua"
# The published layout wins over the installed snapshot and is never executed.
lua - "$TEMP_ROOT/greeter/hyprland.lua" <<'LUA'
local seen = {}
local quiet = setmetatable({}, {__index = function() return function() end end})
hl = setmetatable({monitor = function(m) seen[m.output] = m end}, {__index = quiet})
require = function() end
dofile(arg[1])
local laptop, portrait = seen["eDP-1"], seen["DP-2"]
assert(laptop.scale == 1.2 and laptop.bitdepth == 10 and laptop.cm == "auto" and laptop.vrr == 1 and laptop.transform == nil)
assert(portrait.position == "-2160x0" and portrait.transform == 1 and portrait.cm == nil)
assert(not seen["DP-3"], "malformed lines must be ignored")
LUA

# Exercise mode switching against a temporary HOME without moving live monitors.
mkdir -p "$TEMP_ROOT/home/.config/hypr/monitor_layouts" "$TEMP_ROOT/bin"
cp "$ROOT/hypr/monitor_layouts/"*.lua "$TEMP_ROOT/home/.config/hypr/monitor_layouts/"
cat > "$TEMP_ROOT/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == "reload" ]] || exit 1
printf 'reload\n' >> "$RELOAD_LOG"
MOCK
chmod +x "$TEMP_ROOT/bin/hyprctl"
export HYPRLAND_PROFILE=desktop
export XDG_CONFIG_HOME="$TEMP_ROOT/home/.config"
select_profile="$ROOT/hypr/scripts/select_monitors.sh"
"$select_profile" desktop
for mode in default game game_external; do
  HOME="$TEMP_ROOT/home" PATH="$TEMP_ROOT/bin:$PATH" RELOAD_LOG="$TEMP_ROOT/reloads" \
    bash "$ROOT/hypr/scripts/modes/$mode.sh"
  cmp "$ROOT/hypr/monitor_layouts/$mode.lua" "$TEMP_ROOT/home/.config/hypr/monitors.lua"
done
[[ "$(wc -l < "$TEMP_ROOT/reloads")" -eq 3 ]]
if HOME="$TEMP_ROOT/home" bash "$ROOT/hypr/scripts/modes/apply_layout.sh" missing.lua 2>/dev/null; then
  printf 'Missing monitor layout should fail.\n' >&2
  exit 1
fi
cmp "$ROOT/hypr/monitor_layouts/game_external.lua" "$TEMP_ROOT/home/.config/hypr/monitors.lua"

# Simulate nwg-displays writing through the active link, then switch back.
active="$XDG_CONFIG_HOME/hypr/monitors.lua"
"$select_profile" laptop
cmp "$ROOT/hypr/monitor_layouts/laptop.lua" "$active"
printf '\n-- laptop adjustment\n' >> "$active"
cp "$active" "$TEMP_ROOT/saved-laptop.lua"
if bash "$ROOT/hypr/scripts/modes/default.sh" 2>/dev/null; then
  echo 'Desktop mode should not apply on the laptop' >&2
  exit 1
fi
"$select_profile" desktop
cmp "$ROOT/hypr/monitor_layouts/game_external.lua" "$active"
"$select_profile" laptop
cmp "$TEMP_ROOT/saved-laptop.lua" "$active"

# Each entry point must ignore a broken override belonging to the other profile.
for profile in laptop desktop; do
  other=desktop
  [[ "$profile" == desktop ]] && other=laptop
  cp "$XDG_CONFIG_HOME/hypr/monitors-$profile.lua" "$TEMP_ROOT/hypr/monitors-$profile.lua"
  echo 'error("wrong profile")' > "$TEMP_ROOT/hypr/monitors-$other.lua"
  HYPRLAND_PROFILE="$profile" verify "$TEMP_ROOT/hypr/hyprland.lua"
  HYPRLAND_PROFILE="$other" verify "$TEMP_ROOT/hypr/hyprland-config/$profile.lua"
done

printf 'Hyprland Lua profiles, palettes, layouts, greeter, and mode switching verified.\n'
