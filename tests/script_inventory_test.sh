#!/usr/bin/env bash
# Keep runtime references reproducible from the files recorded in Git.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
python3 - "$ROOT" <<'PY'
from pathlib import Path
import re
import subprocess
import sys

root = Path(sys.argv[1])
entries = subprocess.check_output(
    ['git', '-C', str(root), 'ls-files', '--stage', '-z'], text=True
).split('\0')
tracked = {}
for entry in filter(None, entries):
    metadata, path = entry.split('\t', 1)
    tracked[path] = metadata.split()[0]

errors = []
checked = set()

def require(path, origin, executable=True, allow_directory=False):
    checked.add(path)
    target = root / path
    if allow_directory and not path.endswith('.sh') and target.is_dir() and not target.is_symlink():
        # Git records the files inside asset directories, not the directories themselves.
        if not any(name.startswith(path + '/') and mode.startswith('100') and (root / name).is_file()
                   for name, mode in tracked.items()):
            errors.append(f'{origin}: required directory has no tracked files: {path}')
    elif path not in tracked:
        errors.append(f'{origin}: required file is not tracked: {path}')
    elif not target.is_file():
        errors.append(f'{origin}: required file is missing: {path}')
    elif executable and path.endswith('.sh') and tracked[path] != '100755':
        errors.append(f'{origin}: required script is not executable in Git: {path}')

for path in tracked:
    if not path.startswith(('hypr/', 'niri/', 'scripts/', 'systemd/', 'matugen/')):
        continue
    source = root / path
    if not source.is_file():
        continue
    try:
        text = source.read_text()
    except UnicodeError:
        continue
    for reference in re.findall(r'(?:~|%h|/home/robin)/\.dotfiles/([\w./-]+)', text):
        require(reference.rstrip('/'), path, allow_directory=True)
    for match in re.finditer(r'(?m)^.*?\$SCRIPT_DIR/([\w./-]+\.sh).*$', text):
        resolved = (source.parent / match.group(1)).resolve().relative_to(root)
        sourced = re.match(r'\s*(?:source|\.)\s', match.group())
        require(str(resolved), path, executable=not sourced)

for entry in ('setup.sh', 'install_dependencies.sh'):
    for line in (root / entry).read_text().splitlines():
        if line.strip().startswith('remove_managed_symlink '):
            continue
        for script in re.findall(r'"\$DIR/(scripts/[^"]+\.sh)"', line):
            require(script, entry, executable=not line.strip().startswith('source '))
for template in re.findall(r"input_path = '~/.config/matugen/([^']+)'", (root / 'matugen/config.toml').read_text()):
    require('matugen/' + template, 'matugen/config.toml')

if errors:
    raise SystemExit('\n'.join(errors))
print(f'Runtime inventory: {len(checked)} tracked scripts, templates, and assets verified.')
PY
