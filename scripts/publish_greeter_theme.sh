#!/usr/bin/env bash
# Publish what the desktop shows now (palette, wallpapers, monitor layout) for
# the greeter, without exposing partial generations. Unchanged assets stay put.
set -euo pipefail

usage() {
  printf 'Usage: %s [--root DIR] [--palette CSS] [--monitors LUA] WALLPAPER [OUTPUT=IMAGE ...]\n' "$0" >&2
  exit 2
}
root=/var/cache/shell-greeter
palette="${XDG_CONFIG_HOME:-$HOME/.config}/vigil/colors.css"
monitors="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/monitors.lua"
while [[ "${1:-}" == --* ]]; do
  [[ $# -ge 2 ]] || usage
  case "$1" in
    --root) root="$2" ;;
    --palette) palette="$2" ;;
    --monitors) monitors="$2" ;;
    *) usage ;;
  esac
  shift 2
done
[[ $# -ge 1 ]] || usage
# Installation owns provisioning; an ordinary wallpaper change never asks for sudo.
[[ -d "$root" && -w "$root" ]] || exit 0

python3 - "$root" "$palette" "$monitors" "$@" <<'PY'
from pathlib import Path
import fcntl
import filecmp
import os
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
import gi

gi.require_version('GdkPixbuf', '2.0')
from gi.repository import GdkPixbuf

root, palette, monitors, image = map(Path, sys.argv[1:5])

# The greeter shares Vigil's palette file. Accept color definitions only.
if not palette.is_file():
    raise SystemExit('No desktop palette yet; keeping previous assets')
css = palette.read_text()
color = r'(?:#[0-9a-fA-F]{6}|@\w+)'
found = set()
for line in re.sub(r'/\*.*?\*/', '', css, flags=re.S).splitlines():
    if not line.strip():
        continue
    match = re.fullmatch(rf'@define-color (\w+) (?:{color}|mix\({color}, {color}, [01]?\.\d+\));', line.strip())
    if not match:
        raise SystemExit('Invalid desktop palette; keeping previous greeter assets')
    found.add(match[1])
roles = {'cockpit_shell', 'cockpit_item', 'cockpit_item_hover', 'cockpit_border', 'cockpit_text',
         'cockpit_muted', 'surface', 'primary', 'on_primary', 'tertiary', 'error'}
if not roles <= found:
    raise SystemExit('Incomplete desktop palette; keeping previous greeter assets')

# monitors.lua is code from the user's home. Publish only its values, which the
# greeter's compositor parses again; "-" marks a setting the layout omits.
EXTRACT = r'''
local fields = {"mode", "position", "scale", "transform", "bitdepth", "cm", "vrr"}
local env = {hl = {monitor = function(m)
    if not m.output or m.output == "" or m.disabled or m.mirror then return end
    local line = {m.output}
    for _, key in ipairs(fields) do
        line[#line + 1] = m[key] == nil and "-" or tostring(m[key])
    end
    print(table.concat(line, " "))
end}}
assert(loadfile(arg[1], "t", env))()
'''
layout = ''
if monitors.is_file():
    with tempfile.NamedTemporaryFile('w', suffix='.lua') as script:
        script.write(EXTRACT)
        script.flush()
        try:
            result = subprocess.run(['lua', script.name, str(monitors)], text=True,
                                    capture_output=True, timeout=5)
            lines = result.stdout.splitlines() if result.returncode == 0 else []
        except (OSError, subprocess.TimeoutExpired):
            lines = []
    number = r'-?\d+(?:\.\d+)?'
    valid = re.compile(rf'[\w.:-]+ [\w.@-]+ [\w-]+ (?:auto|-|{number}) (?:-|\d) (?:-|\d+) (?:-|\w+) (?:-|\d)')
    layout = ''.join(line + '\n' for line in lines if valid.fullmatch(line))

# Vigil's main monitor also shows the login form. Its local overrides win.
main_output = ''
for name in ('config.toml', 'config.local.toml'):
    try:
        main_output = tomllib.loads((palette.parent / name).read_text()).get('primary_output', main_output)
    except (OSError, ValueError):
        continue
if not isinstance(main_output, str) or not re.fullmatch(r'[\w:-][\w.:-]*', main_output):
    main_output = ''

# Images by published name. Outputs repeating an image link to its first copy.
copies, links = {'wallpaper': image}, {}
for pair in sys.argv[5:]:
    output, separator, path = pair.partition('=')
    if not separator or not re.fullmatch(r'[\w:-][\w.:-]*', output):
        raise SystemExit(f'Invalid output wallpaper: {pair}')
    name = f'outputs/{output}'
    first = next((known for known, source in copies.items() if source.samefile(path)), None)
    if first:
        links[name] = os.path.relpath(first, 'outputs')
    else:
        copies[name] = Path(path)
texts = {'theme.css': css, 'monitors': layout, 'main-output': main_output}


def unchanged(current):
    published = {str(path.relative_to(current)) for path in current.rglob('*')
                 if path.is_symlink() or not path.is_dir()}
    return (published == {*copies, *links, *texts}
            and all((current / name).read_text() == text for name, text in texts.items())
            and all((current / name).is_symlink() and os.readlink(current / name) == target
                    for name, target in links.items())
            and all(not (current / name).is_symlink()
                    and filecmp.cmp(source, current / name, shallow=False)
                    for name, source in copies.items()))


with (root / '.publish.lock').open('a') as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    if (root / 'current').is_dir() and unchanged((root / 'current').resolve()):
        sys.exit(0)
    for source in copies.values():
        if source.stat().st_size > 64 * 1024 * 1024:
            raise SystemExit('Wallpaper exceeds 64 MiB; keeping previous assets')
        info = GdkPixbuf.Pixbuf.get_file_info(str(source))
        if info[0] is None or info[1] * info[2] > 64_000_000:
            raise SystemExit('Unsupported or oversized wallpaper; keeping previous assets')
        # Decode before publication so a corrupt image cannot replace a working generation.
        GdkPixbuf.Pixbuf.new_from_file(str(source))
    generation = Path(tempfile.mkdtemp(prefix='generation-', dir=root))
    pointer = root / '.current-new'
    try:
        generation.chmod(0o755)
        (generation / 'outputs').mkdir()
        (generation / 'outputs').chmod(0o755)
        for name, source in copies.items():
            shutil.copyfile(source, generation / name)
        for name, text in texts.items():
            (generation / name).write_text(text)
        for name in (*copies, *texts):
            (generation / name).chmod(0o644)
            with (generation / name).open('rb') as stream:
                os.fsync(stream.fileno())
        for name, target in links.items():
            (generation / name).symlink_to(target)
        previous = os.readlink(root / 'current') if (root / 'current').is_symlink() else None
        pointer.unlink(missing_ok=True)
        pointer.symlink_to(generation.name)
        os.replace(pointer, root / 'current')
        # Keep the previous pair for recovery; no unbounded wallpaper cache growth.
        for old in root.glob('generation-*'):
            if old.is_dir() and not old.is_symlink() and old.name not in {generation.name, previous}:
                shutil.rmtree(old)
    except BaseException:
        pointer.unlink(missing_ok=True)
        if not (root / 'current').is_symlink() or os.readlink(root / 'current') != generation.name:
            shutil.rmtree(generation)
        raise
PY
