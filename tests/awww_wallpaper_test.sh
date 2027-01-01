#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMP_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT

mkdir -p "$TEMP_ROOT/bin" "$TEMP_ROOT/runtime"
# Keep theme publication isolated from the installed greeter asset directory.
cp "$ROOT/scripts/awww_wallpaper_watcher.sh" "$TEMP_ROOT/watcher.sh"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/publish.log"\n' "$TEMP_ROOT" >"$TEMP_ROOT/publish_greeter_theme.sh"
chmod +x "$TEMP_ROOT/publish_greeter_theme.sh"
touch "$TEMP_ROOT/wallpaper.png"
printf 'default=%s\nDP-1=%s\nDP-2=/missing.png\n' "$TEMP_ROOT/wallpaper.png" "$TEMP_ROOT/wallpaper.png" >"$TEMP_ROOT/wallpapers.conf"

cat >"$TEMP_ROOT/bin/awww" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$1" in
  query)
    count=0
    [[ ! -f "$TEST_ROOT/query-count" ]] || count="$(<"$TEST_ROOT/query-count")"
    count=$((count + 1))
    printf '%s\n' "$count" >"$TEST_ROOT/query-count"
    (( count >= 3 ))
    ;;
  img)
    printf '%s\n' "$*" >>"$TEST_ROOT/awww.log"
    ;;
  *)
    exit 2
    ;;
esac
EOF

cat >"$TEMP_ROOT/bin/hyprctl" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == "monitors" ]] || exit 2
printf '%s\n' 'Monitor DP-1 (ID 0):'
EOF
cat >"$TEMP_ROOT/bin/matugen" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >"$TEST_ROOT/matugen.log"
EOF
chmod +x "$TEMP_ROOT/bin/awww" "$TEMP_ROOT/bin/hyprctl" "$TEMP_ROOT/bin/matugen"

TEST_ROOT="$TEMP_ROOT" \
PATH="$TEMP_ROOT/bin:/usr/bin:/bin" \
XDG_RUNTIME_DIR="$TEMP_ROOT/runtime" \
WAYLAND_DISPLAY="wayland-test" \
AWWW_WALLPAPER_CONFIG="$TEMP_ROOT/wallpapers.conf" \
  "$TEMP_ROOT/watcher.sh" --once --no-theme

[[ "$(<"$TEMP_ROOT/query-count")" -ge 3 ]] \
  || { printf 'watcher did not wait for the supervised daemon\n' >&2; exit 1; }
grep -Fq -- 'img --outputs DP-1' "$TEMP_ROOT/awww.log" \
  || { printf 'watcher did not apply the configured wallpaper\n' >&2; exit 1; }
# A wallpaper chosen without new colors still has to reach the greeter.
grep -Fxq -- "$TEMP_ROOT/wallpaper.png DP-1=$TEMP_ROOT/wallpaper.png" "$TEMP_ROOT/publish.log" \
  || { printf 'watcher did not publish the desktop wallpapers to the greeter\n' >&2; exit 1; }

TEST_ROOT="$TEMP_ROOT" \
PATH="$TEMP_ROOT/bin:/usr/bin:/bin" \
XDG_RUNTIME_DIR="$TEMP_ROOT/runtime" \
WAYLAND_DISPLAY="wayland-test" \
AWWW_WALLPAPER_CONFIG="$TEMP_ROOT/wallpapers.conf" \
HOME="$TEMP_ROOT" \
  "$TEMP_ROOT/watcher.sh" --once

grep -Fq -- "image $TEMP_ROOT/wallpaper.png --prefer saturation" "$TEMP_ROOT/matugen.log" \
  || { printf 'watcher did not make Matugen source selection deterministic\n' >&2; exit 1; }

# First login needs the lock palette even if setup ran from a TTY. Inspect the
# actual Matugen request without invoking reload hooks or accessing /var/cache.
mkdir -p "$TEMP_ROOT/.config/Luma" "$TEMP_ROOT/.dotfiles"
ln -s "$ROOT/wallpapers" "$TEMP_ROOT/.dotfiles/wallpapers"
touch "$TEMP_ROOT/.config/Luma/theme.css"
cat >"$TEMP_ROOT/bin/matugen" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == image && "$2" == "$HOME/.dotfiles/wallpapers/"* && -f "$2" ]]
cp -- "${!#}" "$HOME/initial.toml"
EOF
initial_theme() {
  HOME="$TEMP_ROOT" PATH="$TEMP_ROOT/bin:/usr/bin:/bin" XDG_RUNTIME_DIR="$TEMP_ROOT/runtime" \
    AWWW_WALLPAPER_CONFIG="$ROOT/scripts/awww_wallpapers.conf" AWWW_THEME_WALLPAPER="$TEMP_ROOT/gone.png" \
    "$ROOT/scripts/awww_wallpaper_watcher.sh" --init-theme
}
initial_theme
python3 - "$TEMP_ROOT" <<'PY'
from pathlib import Path
import sys, tomllib
home = Path(sys.argv[1])
templates = tomllib.loads((home / 'initial.toml').read_text())['templates']
assert 'hyprlock' in templates and 'luma' not in templates
for template in templates.values():
    assert set(template) == {'input_path', 'output_path'}
    assert template['output_path'].startswith('~/.config/')
    target = home / template['output_path'][2:]
    target.parent.mkdir(exist_ok=True)
    target.touch()
PY
rm "$TEMP_ROOT/initial.toml"
initial_theme
[[ ! -e "$TEMP_ROOT/initial.toml" ]]

printf 'ok - awww wallpaper watcher contract passed\n'
