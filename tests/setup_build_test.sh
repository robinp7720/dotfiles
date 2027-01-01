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
    (submodule / {'hymission': 'CMakeLists.txt', 'tpm-fido': 'go.mod'}.get(submodule.name, 'Cargo.toml')).touch()
elif name == 'go':
    source = repo / 'tools/tpm-fido'
    assert args[:3] == ['build', '-C', str(source)] and (source / 'go.mod').is_file()
    assert '-mod=readonly' in args and '-buildvcs=true' in args
    if os.environ.get('SETUP_TEST_FAIL') == 'tpm-fido':
        sys.exit(20)
    output = Path(args[args.index('-o') + 1])
    output.write_text('built authenticator')
    output.chmod(0o755)
elif name == 'cmp':
    # Simulate the installed system policy without depending on the host.
    if args[-1] != '/usr/share/polkit-1/actions/io.github.psanford.tpm-fido.policy':
        os.execv('/usr/bin/cmp', ['cmp', *args])
elif name == 'makepkg':
    assert Path(os.environ['PKGDEST']) == Path.cwd()
    assert Path(os.environ['BUILDDIR']) == Path(os.environ['SRCDEST']) == Path.cwd()
    for file in ('PKGBUILD', '99-tpm-fido-support.rules', 'io.github.psanford.tpm-fido.policy', 'LICENSE'):
        assert Path(file).is_file()
    package = Path.cwd() / 'tpm-fido-support-1-1-any.pkg.tar.zst'
    if args == ['--packagelist']:
        print(package)
    else:
        package.touch()
elif name == 'sudo':
    if args[:2] == ['pacman', '-U']:
        assert '--needed' in args and Path(args[-1]).is_file()
    else:
        assert args[:4] == ['usermod', '--append', '--groups', 'tss,uhid']
elif name == 'cargo':
    assert args[:4] == ['build', '--release', '--locked', '--bins']
    manifest = Path(args[args.index('--manifest-path') + 1])
    target = Path(args[args.index('--target-dir') + 1])
    assert target == manifest.parent / 'target'
    assert manifest.is_file()
    if not os.environ.get('SETUP_TEST_RERUN'):
        assert not (home / '.zshrc').is_symlink()
    tool = manifest.parent.name
    if os.environ.get('SETUP_TEST_FAIL') == tool:
        sys.exit(17)
    for binary in {'bar': ['vigil'], 'vigil-auth': ['vigil-auth'], 'kite': ['kite-mail'], 'launcher': ['Luma', 'luma-mail-eds'], 'tv-mode': ['tv-mode'], 'greeter': ['shell-greeter'], 'wallpaper-adapter': ['luma-wallpaper-dotfiles'], 'settings': ['shell-settings']}[tool]:
        output = target / 'release' / binary
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text('#!/usr/bin/env bash\nexit 0\n')
        output.chmod(0o755)
elif name == 'pkg-config':
    assert args[0] == '--cflags' and 'hyprland' in args
    print('-I/test/headers')
elif name == 'c++':
    assert '-I/test/headers' in args and str(repo / 'tools/greeter/hyprland/login_background.cpp') in args
    if os.environ.get('SETUP_TEST_FAIL') == 'login-background':
        sys.exit(21)
    Path(args[args.index('-o') + 1]).write_text('built background')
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
        shutil.copy2(root / 'scripts/setup_common.sh', repo / 'scripts')
        shutil.copy2(root / 'scripts/setup_tpm_fido.sh', repo / 'scripts/setup_tpm_fido.sh')
        (repo / 'systemd/user').mkdir(parents=True)
        shutil.copy2(root / 'systemd/user/vigil-auth.service', repo / 'systemd/user')
        shutil.copy2(root / 'systemd/user/tpm-fido.service', repo / 'systemd/user')
        (repo / 'tools/tpm-fido').mkdir(parents=True)
        if missing_submodule != 'tpm-fido':
            (repo / 'tools/tpm-fido/go.mod').touch()
        shutil.copy2(root / 'scripts/configure_luma_wallpapers.sh', repo / 'scripts/configure_luma_wallpapers.sh')
        shutil.copy2(root / 'scripts/install_hyprland_plugins.sh', repo / 'scripts/install_hyprland_plugins.sh')
        (repo / 'scripts/hyprland_plugin_abi.py').write_text('print("test-abi")\n')
        (repo / 'scripts/build_greeter_handoff.sh').write_text('#!/bin/sh\nexit 42\n')
        (repo / 'scripts/build_greeter_handoff.sh').chmod(0o755)
        (repo / 'scripts/awww_wallpaper_watcher.sh').write_text('#!/bin/sh\n[ "$1" = --init-theme ]\n')
        (repo / 'scripts/awww_wallpaper_watcher.sh').chmod(0o755)
        for directory in ('hypr', 'kitty', 'matugen', 'niri', 'nvim', 'shell-greeter', 'greetd', 'tv-mode', 'bar'):
            (repo / directory).mkdir()
        for script in ('preview.sh', 'launch_kitty.sh'):
            (repo / 'scripts' / script).touch()
        (repo / 'zshrc').touch()
        (home / '.zshrc').write_text('original shell config\n')
        for tool in ('bar', 'launcher', 'vigil-auth', 'kite', 'tv-mode', 'greeter', 'wallpaper-adapter', 'settings', 'hypr-swipe-events', 'hymission'):
            directory = repo / 'tools' / tool
            directory.mkdir(parents=True)
            if tool != missing_submodule and tool != 'hypr-swipe-events':
                (directory / ('CMakeLists.txt' if tool == 'hymission' else 'Cargo.toml')).touch()
        for tool in ('kite', 'settings'):
            shutil.copytree(root / 'tools' / tool / 'data', repo / 'tools' / tool / 'data')
        plugins = base / 'data/hyprland/plugins'
        if upgrade or failure:
            plugins.mkdir(parents=True)
            (plugins / 'hymission.so').write_text('previous overview')
            (plugins / 'hymission.so.abi').write_text('previous-abi\n')
        if upgrade:
            build = repo / 'tools/hymission/build-cmake'
            build.mkdir()
            (build / '.setup-abi').write_text('previous-abi\n')
            (home / '.local/bin').mkdir(parents=True)
            (home / '.local/bin/tpm-fido').write_text('previous authenticator')
            override = home / '.config/systemd/user/tpm-fido.service.d/passkeys.conf'
            override.parent.mkdir(parents=True)
            override.write_text('[Service]\nRestartSec=10s\n')
            (repo / 'systemd/user/vigil.service').touch()
            (home / '.config/systemd/user/vigil.service').symlink_to('/dev/null')
            (home / '.config/niri').symlink_to('../unrelated')
            (home / '.config/Luma').symlink_to(repo / 'Luma')
            state = base / 'data/tpm-fido/credentials.json'
            state.parent.mkdir(parents=True)
            state.write_text('leave this file alone')
        for name in ('cargo', 'cmake', 'make', 'git', 'systemctl', 'go', 'cmp', 'pkcheck', 'sudo', 'makepkg', 'pkg-config', 'c++'):
            stub = stubs / name
            stub.write_text(stub_source)
            stub.chmod(0o755)
        env = dict(os.environ, HOME=str(home), PATH=f'{stubs}:/usr/bin:/bin',
                   INSTALL_SYSTEM_CONFIG='0', INSTALL_TPM_FIDO='1', AUTO_ENABLE_SPOTIFY_SERVICE='0',
                   XDG_CONFIG_HOME=str(home / '.config'), XDG_DATA_HOME=str(base / 'data'), CARGO_TARGET_DIR=str(base / 'foreign-target'),
                   SETUP_TEST_REPO=str(repo), SETUP_TEST_LOG=str(base / 'commands'),
                   SETUP_TEST_FAIL=failure)
        result = subprocess.run(['bash', str(repo / 'setup.sh')], env=env,
                                capture_output=True, text=True)
        commands = (base / 'commands').read_text().splitlines()
        assert not any(line.startswith('sudo ') for line in commands)
        if failure:
            assert result.returncode != 0, result.stdout
            assert (home / '.zshrc').read_text() == 'original shell config\n'
            assert not (home / '.config').exists()
            assert not list(home.glob('.zshrc.bak.*'))
            assert not any(line.startswith('systemctl ') for line in commands)
            assert (plugins / 'hymission.so').read_text() == 'previous overview'
            assert (plugins / 'hymission.so.abi').read_text() == 'previous-abi\n'
            assert not (plugins / 'hypr-swipe-events.so').exists()
            assert not (plugins / 'login-background.so').exists()
            assert not (home / '.local/bin/tpm-fido').exists()
        else:
            assert result.returncode == 0, result.stderr
            for binary in ('vigil', 'vigil-auth', 'Luma', 'luma-mail-eds', 'kite-mail', 'tv-mode', 'luma-wallpaper-dotfiles', 'shell-settings', 'hymission-search-input'):
                assert (home / '.local/bin' / binary).is_file(), binary
            for name, tool in [('vigil', 'bar'), ('tv-mode', 'tv-mode')]:
                assert (home / '.local/bin' / name).resolve() == repo / 'tools' / tool / 'target/release' / name
                assert (home / '.config' / name).resolve() == repo / tool
            for folder, suffix in [('applications', 'desktop'), ('icons/hicolor/scalable/apps', 'svg')]:
                for tool, name in [('kite', 'Kite'), ('settings', 'ShellSettings')]:
                    asset = base / 'data' / folder / f'io.github.robinp7720.{name}.{suffix}'
                    assert asset.is_file() and asset.resolve() == repo / 'tools' / tool / 'data' / asset.name
            assert (home / '.config/Luma/style.css').is_file()
            assert (home / '.config/Luma/style.css').resolve() == repo / 'Luma/style.css'
            assert (plugins / 'hypr-swipe-events.so').is_file()
            assert (plugins / 'login-background.so').read_text() == 'built background'
            assert (plugins / 'login-background.so.abi').read_text() == 'test-abi\n'
            assert (plugins / 'hymission.so').read_text() == 'built overview'
            assert (plugins / 'hymission.so.abi').read_text() == 'test-abi\n'
            assert len([line for line in commands if line.startswith('cargo ')]) == 8
            assert commands.count('systemctl --user enable --now gcr-ssh-agent.socket') == 1
            assert (home / '.local/bin/tpm-fido').resolve() == repo / 'tools/tpm-fido/tpm-fido'
            assert (home / '.local/bin/tpm-fido').read_text() == 'built authenticator'
            assert (home / '.config/systemd/user/vigil-auth.service').resolve() == repo / 'systemd/user/vigil-auth.service'
            unit = repo / 'systemd/user/tpm-fido.service'
            assert (home / '.config/systemd/user/tpm-fido.service').resolve() == unit
            assert f'systemctl --user --no-reload enable --force {unit}' in commands
            assert '--insecure-auto-approve' not in unit.read_text()
            assert not (home / '.ssh').exists()
            assert any(line.startswith('git ') for line in commands) == bool(missing_submodule)
            assert len(list(home.glob('.zshrc.bak.*'))) == 1
            if upgrade:
                assert any('--clean-first' in line for line in commands)
                assert any('--fresh' in line for line in commands)
                # The second run must keep masks, equivalent links and backups intact.
                subprocess.run(['bash', str(repo / 'setup.sh')], env=dict(env, SETUP_TEST_RERUN='1'),
                               check=True, capture_output=True)
                assert (base / 'commands').read_text().count('--clean-first') == 1
                assert (base / 'commands').read_text().count('--fresh') == 1
                assert (home / '.config/systemd/user/vigil.service').readlink() == Path('/dev/null')
                assert (home / '.config/niri').resolve() == repo / 'niri'
                assert [p.readlink() for p in (home / '.config').glob('niri.bak.*')] == [Path('../unrelated')]
                assert not (repo / 'Luma/style.css').is_symlink()
                assert not list((repo / 'Luma').glob('*.bak.*'))
                assert [p.read_text() for p in home.glob('.zshrc.bak.*')] == ['original shell config\n']
                # Exercise a standalone update without rebuilding the desktop.
                shutil.copytree(root / 'tpm-fido', repo / 'tpm-fido')
                (repo / 'tools/tpm-fido/LICENSE').touch()
                (repo / 'tools/tpm-fido/packaging').mkdir()
                (repo / 'tools/tpm-fido/packaging/io.github.psanford.tpm-fido.policy').touch()
                log = base / 'commands'
                log.write_text('')
                command = ['bash', str(repo / 'setup.sh'), '--tpm-fido-only']
                binary = home / '.local/bin/tpm-fido'
                inode = binary.stat().st_ino
                subprocess.run(command, env=dict(env, INSTALL_SYSTEM_CONFIG='1'), check=True,
                               capture_output=True, text=True)
                assert 'sudo pacman -U' in log.read_text() and 'cargo build' not in log.read_text()
                assert binary.stat().st_ino == inode
                assert [p.read_text() for p in binary.parent.glob('tpm-fido.bak.*')] == ['previous authenticator']
                assert override.read_text() == '[Service]\nRestartSec=10s\n'
                assert state.read_text() == 'leave this file alone'
                log.write_text('')
                subprocess.run(command, env=dict(env, INSTALL_TPM_FIDO='0'), check=True, capture_output=True)
                assert not log.read_text()

check()
check(upgrade=True)
for submodule in ('bar', 'launcher', 'hymission', 'tpm-fido'):
    check(missing_submodule=submodule)
for failure in ('bar', 'launcher', 'vigil-auth', 'kite', 'tv-mode', 'greeter', 'wallpaper-adapter', 'settings', 'login-background', 'hymission', 'hypr-swipe-events', 'tpm-fido'):
    check(failure=failure)
print('Setup builds every tool, initializes missing submodules, and preserves installation on build failure.')
PY
