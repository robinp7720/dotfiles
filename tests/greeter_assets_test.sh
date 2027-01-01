#!/usr/bin/env bash
# Real decoding and publication in an isolated cache, including failed generations.
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/assets"
python3 - "$ROOT" "$work" <<'PY'
from pathlib import Path
import sys, gi

gi.require_version('GdkPixbuf', '2.0')
from gi.repository import GdkPixbuf
root, work = map(Path, sys.argv[1:])
# Shaped like rendered bar-colors.css: a comment, plain roles, then its aliases.
template = (root / 'matugen/templates/bar-colors.css').read_text()
aliases = template.split('<* endfor *>')[1].replace("{{colors.surface.default.hex | grayscale}}", '#121212')
roles = ('surface', 'surface_container_low', 'surface_container_high', 'surface_container_highest',
         'outline_variant', 'on_surface', 'on_surface_variant', 'primary', 'on_primary', 'tertiary', 'error')
(work / 'theme.css').write_text('/*\n * Generated\n */\n' + ''.join(
    f'@define-color {role} #8ecbd6;\n' for role in roles) + aliases)
for name, color in (('wallpaper', 0x8ecbd6ff), ('portrait', 0x406080ff)):
    pixbuf = GdkPixbuf.Pixbuf.new(GdkPixbuf.Colorspace.RGB, False, 8, 2, 2)
    pixbuf.fill(color)
    pixbuf.savev(str(work / f'{name}.png'), 'png', [], [])
PY
cat > "$work/monitors.lua" <<'LUA'
hl.monitor({ output = "DP-2", mode = "3840x2160@60.0", position = "-2160x0", scale = 1.25, transform = 1 })
hl.monitor({ output = "eDP-1", mode = "2880x1800@120.0", position = "0x0", scale = 1.2, bitdepth = 10, cm = "auto", vrr = 1 })
hl.monitor({ output = "DP-9", disabled = true })
hl.monitor({ output = "DP-8; os.exit()", mode = "preferred" })
LUA
publish() {
  "$ROOT/scripts/publish_greeter_theme.sh" --root "$work/assets" --palette "$work/theme.css" --monitors "$work/monitors.lua" \
    "$work/wallpaper.png" "DP-1=$work/wallpaper.png" "DP-2=$work/portrait.png" "DP-3=$work/portrait.png"
}
publish
first="$(readlink "$work/assets/current")"
# Each output keeps the desktop's wallpaper; repeated images are not copied.
cmp "$work/portrait.png" "$work/assets/current/outputs/DP-2"
[[ "$(readlink "$work/assets/current/outputs/DP-1")" == ../wallpaper ]]
[[ "$(readlink "$work/assets/current/outputs/DP-3")" == DP-2 ]]
# Only values leave monitors.lua, and a disabled output can never blank login.
diff - "$work/assets/current/monitors" <<'LAYOUT'
DP-2 3840x2160@60.0 -2160x0 1.25 1 - - -
eDP-1 2880x1800@120.0 0x0 1.2 - 10 auto 1
LAYOUT
# The login form follows Vigil's main monitor, including this machine's choice.
[[ ! -s "$work/assets/current/main-output" ]]
printf 'primary_output = "DP-3"\n' > "$work/config.toml"
publish
[[ "$(cat "$work/assets/current/main-output")" == DP-3 ]]
printf 'primary_output = "DP-2"\n' > "$work/config.local.toml"
publish
[[ "$(cat "$work/assets/current/main-output")" == DP-2 ]]
for broken in 'primary_output = "../x"' 'primary_output = 3' 'primary_output ='; do
  printf '%s\n' "$broken" > "$work/config.local.toml"
  publish
  [[ "$(cat "$work/assets/current/main-output")" =~ ^(DP-3)?$ ]]
done
rm "$work/config.local.toml"
publish
first="$(readlink "$work/assets/current")"
publish
[[ "$(readlink "$work/assets/current")" == "$first" ]] || { printf 'Unchanged assets were republished.\n' >&2; exit 1; }
cmp "$work/wallpaper.png" "$work/assets/current/wallpaper"
cmp "$work/theme.css" "$work/assets/current/theme.css"
cp "$work/theme.css" "$work/good.css"
printf '{{unrendered}}\n' > "$work/theme.css"
if publish >/dev/null 2>&1; then
  printf 'Invalid template must not publish.\n' >&2; exit 1
fi
[[ "$(readlink "$work/assets/current")" == "$first" ]]
cp "$work/good.css" "$work/theme.css"
cp "$work/wallpaper.png" "$work/good.png"
printf 'broken image' > "$work/wallpaper.png"
if publish >/dev/null 2>&1; then
  printf 'Corrupt image must not publish.\n' >&2; exit 1
fi
[[ "$(readlink "$work/assets/current")" == "$first" ]]
cp "$work/good.png" "$work/wallpaper.png"
# A layout that is not plain hl.monitor calls must not run or block colors.
printf 'os.execute("touch %s/ran")\n' "$work" > "$work/monitors.lua"
publish
[[ ! -e "$work/ran" && ! -s "$work/assets/current/monitors" ]]
[[ "$(readlink "$work/assets/current")" != "$first" ]]
[[ -d "$work/assets/$first" ]]
cp "$work/portrait.png" "$work/wallpaper.png"
publish
[[ ! -d "$work/assets/$first" ]]
[[ "$(stat -c '%a' "$work/assets/current/wallpaper")" == 644 ]]
[[ "$(stat -Lc '%a' "$work/assets/current" "$work/assets/current/outputs" | sort -u)" == 755 ]]
printf 'Greeter asset validation, desktop mirroring, atomic publication, and previous-generation retention passed.\n'
