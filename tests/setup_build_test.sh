#!/usr/bin/env bash
# Exercise setup from an unbuilt checkout without touching the live desktop.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
python3 - "$ROOT" <<'PY'
from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile

root = Path(sys.argv[1])
stub_source = r'''#!/usr/bin/env python3
from pathlib import Path
import os
import sys

name = Path(sys.argv[0]).name
args = sys.argv[1:]
repo = Path(os.environ['SETUP_TEST_REPO'])
home = Path(os.environ['HOME'])
log = Path(os.environ['SETUP_TEST_LOG'])
with log.open('a') as stream:
    stream.write(name + ' ' + ' '.join(args) + '\n')

if name == 'git':
    assert args[:6] == ['-C', str(repo), 'submodule', 'update', '--init', '--recursive']
    assert args[6] == '--'
    submodule = repo / args[7]
    (submodule / ('CMakeLists.txt' if submodule.name == 'hymission' else 'Cargo.toml')).touch()
elif name == 'cargo':
    assert args[:4] == ['build', '--release', '--locked', '--bins']
    manifest = Path(args[args.index('--manifest-path') + 1])
    target = Path(args[args.index('--target-dir') + 1])
    assert target == manifest.parent / 'target'
    assert manifest.is_file()
    assert not (home / '.zshrc').is_symlink()
    tool = manifest.parent.name
    if os.environ.get('SETUP_TEST_FAIL') == tool:
        sys.exit(17)
    for binary in {'bar': ['vigil'], 'kite': ['kite-mail'], 'launcher': ['Luma', 'luma-mail-eds'], 'tv-mode': ['tv-mode'], 'greeter': ['shell-greeter'], 'wallpaper-adapter': ['luma-wallpaper-dotfiles']}[tool]:
        output = target / 'release' / binary
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text('#!/usr/bin/env bash\nexit 0\n')
        output.chmod(0o755)
elif name == 'cmake':
    source = repo / 'tools/hymission'
    build = source / 'build-cmake'
    if args[0] == '-S':
        assert Path(args[1]) == source and (source / 'CMakeLists.txt').is_file()
        assert Path(args[args.index('-B') + 1]) == build
        build.mkdir(exist_ok=True)
    else:
        assert args[:2] == ['--build', str(build)]
        assert 'hymission' in args and 'hymission-search-input' in args
        if os.environ.get('SETUP_TEST_FAIL') == 'hymission':
            sys.exit(18)
        (build / 'libhymission.so').write_text('built overview')
        (build / 'hymission-search-input').touch()
elif name == 'make':
    assert args[:3] == ['-C', str(repo / 'tools/hypr-swipe-events'), 'install']
    if os.environ.get('SETUP_TEST_FAIL') == 'hypr-swipe-events':
        sys.exit(19)
    destination = Path(args[3].removeprefix('PLUGIN_DIR='))
    destination.mkdir(parents=True, exist_ok=True)
    (destination / 'hypr-swipe-events.so').touch()
elif name == 'systemctl':
    assert (home / '.local/bin/vigil').is_file()
    assert (home / '.local/bin/Luma').is_file()
    assert (home / '.local/bin/luma-mail-eds').is_file()
    assert (home / '.local/bin/tv-mode').is_file()
else:
    raise AssertionError(name)
'''

def check(failure='', missing_submodule='', upgrade=False):
    with tempfile.TemporaryDirectory(prefix='dotfiles setup build ') as temporary:
        base = Path(temporary)
        repo, home, stubs = [base / name for name in ('repo', 'home', 'stubs')]
        for directory in (repo, home, stubs):
            directory.mkdir()
        shutil.copy2(root / 'setup.sh', repo / 'setup.sh')
        (repo / 'Luma').mkdir()
        (repo / 'Luma/style.css').touch()
        (repo / 'scripts').mkdir()
        shutil.copy2(root / 'scripts/configure_luma_wallpapers.sh', repo / 'scripts/configure_luma_wallpapers.sh')
        shutil.copy2(root / 'scripts/install_hyprland_plugins.sh', repo / 'scripts/install_hyprland_plugins.sh')
        (repo / 'scripts/hyprland_plugin_abi.py').write_text('print("test-abi")\n')
        (repo / 'scripts/build_greeter_handoff.sh').write_text('#!/bin/sh\nexit 0\n')
        (repo / 'scripts/build_greeter_handoff.sh').chmod(0o755)
        (repo / 'zshrc').touch()
        (home / '.zshrc').write_text('original shell config\n')
        for tool in ('bar', 'launcher', 'kite', 'tv-mode', 'greeter', 'wallpaper-adapter', 'hypr-swipe-events', 'hymission'):
            directory = repo / 'tools' / tool
            directory.mkdir(parents=True)
            if tool != missing_submodule and tool != 'hypr-swipe-events':
                (directory / ('CMakeLists.txt' if tool == 'hymission' else 'Cargo.toml')).touch()
        shutil.copytree(root / 'tools/kite/data', repo / 'tools/kite/data')
        plugins = base / 'data/hyprland/plugins'
        if upgrade or failure:
            plugins.mkdir(parents=True)
            (plugins / 'hymission.so').write_text('previous overview')
            (plugins / 'hymission.so.abi').write_text('previous-abi\n')
        for name in ('cargo', 'cmake', 'make', 'git', 'systemctl'):
            stub = stubs / name
            stub.write_text(stub_source)
            stub.chmod(0o755)
        env = dict(os.environ, HOME=str(home), PATH=f'{stubs}:/usr/bin:/bin',
                   INSTALL_SYSTEM_CONFIG='0', AUTO_ENABLE_SPOTIFY_SERVICE='0',
                   XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(base / 'data'), CARGO_TARGET_DIR=str(base / 'foreign-target'),
                   SETUP_TEST_REPO=str(repo), SETUP_TEST_LOG=str(base / 'commands'),
                   SETUP_TEST_FAIL=failure)
        result = subprocess.run(['bash', str(repo / 'setup.sh')], env=env,
                                capture_output=True, text=True)
        commands = (base / 'commands').read_text().splitlines()
        if failure:
            assert result.returncode != 0, result.stdout
            assert (home / '.zshrc').read_text() == 'original shell config\n'
            assert not (home / '.config').exists()
            assert not list(home.glob('.zshrc.bak.*'))
            assert not any(line.startswith('systemctl ') for line in commands)
            assert (plugins / 'hymission.so').read_text() == 'previous overview'
            assert (plugins / 'hymission.so.abi').read_text() == 'previous-abi\n'
            assert not (plugins / 'hypr-swipe-events.so').exists()
        else:
            assert result.returncode == 0, result.stderr
            for binary in ('vigil', 'Luma', 'luma-mail-eds', 'kite-mail', 'tv-mode', 'luma-wallpaper-dotfiles', 'hymission-search-input'):
                assert (home / '.local/bin' / binary).is_file(), binary
            for folder, suffix in [('applications', 'desktop'), ('icons/hicolor/scalable/apps', 'svg')]:
                asset = base / 'data' / folder / f'io.github.robinp7720.Kite.{suffix}'
                assert asset.is_file() and asset.resolve() == repo / 'tools/kite/data' / asset.name
            assert (home / '.config/Luma/style.css').is_file()
            assert (home / '.config/Luma/style.css').resolve() == repo / 'Luma/style.css'
            assert (plugins / 'hypr-swipe-events.so').is_file()
            assert (plugins / 'hymission.so').read_text() == 'built overview'
            assert (plugins / 'hymission.so.abi').read_text() == 'test-abi\n'
            assert len([line for line in commands if line.startswith('cargo ')]) == 6
            assert commands.count('systemctl --user enable --now gcr-ssh-agent.socket') == 1
            assert not (home / '.ssh').exists()
            assert any(line.startswith('git ') for line in commands) == bool(missing_submodule)
            assert len(list(home.glob('.zshrc.bak.*'))) == 1

check()
check(upgrade=True)
for submodule in ('bar', 'launcher', 'hymission'):
    check(missing_submodule=submodule)
for failure in ('bar', 'launcher', 'kite', 'tv-mode', 'greeter', 'wallpaper-adapter', 'hymission', 'hypr-swipe-events'):
    check(failure=failure)
print('Setup builds every tool, initializes missing submodules, and preserves installation on build failure.')
PY
