#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
python3 - "$ROOT" <<'PY'
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(sys.argv[1])
for path, command in (
    ('hypr/hyprland-config/startup.lua', 'hl.exec_cmd("Luma --background")'),
    ('niri/config.kdl', 'spawn-at-startup "Luma" "--background"'),
):
    assert 'polkit-gnome' not in (root / path).read_text()
    assert (root / path).read_text().count(command) == 1, path
services = {
    'vigil.service', 'vigil-auth.service', 'awww-daemon.service', 'awww-wallpaper.service',
    'hypridle.service', 'cliphist.service',
}
mock = '''#!/usr/bin/env python3
import json
import os
from pathlib import Path
import sys
import time

state_path = Path(os.environ['STARTUP_TEST_STATE'])
state = json.loads(state_path.read_text())
args = sys.argv[1:]
if Path(sys.argv[0]).name == 'dbus-update-activation-environment':
    assert args == ['--all'], args
    action = 'dbus'
elif Path(sys.argv[0]).name == 'shell-greeter':
    assert args == ['--desktop-reveal'], args
    action = 'transition'
else:
    assert args.pop(0) == '--user', args
    action = args.pop(0)
state['calls'].append(action)
state_path.write_text(json.dumps(state))
if action == os.environ.get('STARTUP_TEST_FAIL'):
    sys.exit(1)
if action == 'dbus':
    # The import must finish before any service can use its environment.
    time.sleep(0.05)
    state['dbus'] = True
elif action == 'import-environment':
    assert state.get('dbus'), 'systemd imported before D-Bus finished'
    state['environment'] = {key: os.environ[key] for key in args}
elif action == 'list-units':
    assert args[:3] == ['--all', '--plain', '--no-legend']
    for unit in args[3:3 + state['loaded']]:
        print(unit, 'loaded failed failed')
elif action == 'reset-failed':
    assert args and len(args) == state['loaded']
    assert state.get('environment'), 'reset before session import'
    state['rate_limited'] = False
    state['reset_units'] = args
elif action == 'transition':
    assert state.get('environment'), 'curtain before session import'
elif action == 'restart':
    assert not state['rate_limited'], 'service still start-limit-hit'
    assert set(state.get('reset_units', [])) == set(args[:state['loaded']])
    state['started_units'] = args
else:
    raise AssertionError(action)
state_path.write_text(json.dumps(state))
if action == 'transition':
    print('ready', flush=True)
'''

with tempfile.TemporaryDirectory(prefix='desktop-startup-test-') as temp:
    temp = Path(temp)
    # First login and isolated maintenance checkouts have no Matugen output.
    if shutil.which('niri'):
        for config in (root / 'niri').glob('*.kdl'):
            if config.name != 'colors.kdl':
                shutil.copy2(config, temp)
        subprocess.run(['niri', 'validate', '-c', str(temp / 'config.kdl')], check=True)

    bin_dir = temp / 'bin'
    bin_dir.mkdir()
    for name in ('systemctl', 'dbus-update-activation-environment', 'shell-greeter'):
        executable = bin_dir / name
        executable.write_text(mock)
        executable.chmod(0o755)

    loginctl = bin_dir / 'loginctl'
    loginctl.write_text('#!/bin/sh\n[ "$1" = show-user ] && echo 77\n')
    loginctl.chmod(0o755)

    config = temp / "config"
    (config / "hypr/scripts").mkdir(parents=True)
    (config / "hypr/scripts/select_monitors.sh").symlink_to(root / "hypr/scripts/select_monitors.sh")
    (config / "hypr/monitor_layouts").symlink_to(root / "hypr/monitor_layouts")

    def run(compositor, fail='', missing='', loaded=len(services), session_id='42'):
        state_path = temp / 'state.json'
        state_path.write_text(json.dumps({'calls': [], 'rate_limited': bool(loaded), 'loaded': loaded}))
        env = dict(os.environ)
        env.pop('DISPLAY', None)  # Optional, absent in some Wayland sessions.
        env.update(
            XDG_CONFIG_HOME=str(config), HYPRLAND_PROFILE='laptop',
            PATH=f'{bin_dir}:{env["PATH"]}',
            XDG_SESSION_CLASS='user', XDG_SESSION_ID=session_id,
            STARTUP_TEST_STATE=str(state_path), STARTUP_TEST_FAIL=fail,
            WAYLAND_DISPLAY='wayland-new', XDG_CURRENT_DESKTOP=compositor, BROWSER='firefox',
            SSH_AUTH_SOCK='/run/user/1234/gcr/ssh',
            HYPRLAND_INSTANCE_SIGNATURE='hyprland-new', NIRI_SOCKET='/run/niri-new',
        )
        if missing:
            env.pop(missing)
        result = subprocess.run(
            ['bash', str(root / 'scripts/start_desktop_services.sh'), compositor],
            env=env, text=True, capture_output=True,
        )
        if compositor == 'hyprland' and not missing:
            assert (config / 'hypr/monitors.lua').readlink() == Path('monitors-laptop.lua')
        state = json.loads(state_path.read_text())
        if (fail and fail != 'transition') or missing:
            assert result.returncode != 0, (compositor, fail, missing)
            assert 'started_units' not in state, state
            return state
        assert result.returncode == 0, result.stderr
        expected = ['dbus', 'import-environment']
        if compositor == 'hyprland':
            expected += ['transition']
        expected += ['list-units']
        if loaded:
            expected += ['reset-failed']
        assert state['calls'] == expected + ['restart'], state
        assert set(state['started_units']) == services, state
        imported = state['environment']
        assert imported['BROWSER'] == 'firefox', imported
        assert imported['SSH_AUTH_SOCK'] == '/run/user/1234/gcr/ssh', imported
        assert imported['XDG_SESSION_ID'] == (session_id or '77'), imported
        assert imported['XDG_SESSION_CLASS'] == 'user', imported
        assert imported['WAYLAND_DISPLAY'] == 'wayland-new', imported
        assert 'DISPLAY' not in imported, imported
        if compositor == 'hyprland':
            assert imported['HYPRLAND_INSTANCE_SIGNATURE'] == 'hyprland-new', imported
            assert imported['NIRI_SOCKET'] == '', imported
        else:
            assert imported['NIRI_SOCKET'] == '/run/niri-new', imported
            assert imported['HYPRLAND_INSTANCE_SIGNATURE'] == '', imported
        return state

    for compositor, socket in (
        ('hyprland', 'HYPRLAND_INSTANCE_SIGNATURE'), ('niri', 'NIRI_SOCKET'),
    ):
        run(compositor)
        run(compositor, loaded=0, session_id='')
        run(compositor, loaded=2)
        run(compositor, fail='transition')  # Cosmetic failure must not prevent login.
        for fail in ('dbus', 'import-environment', 'list-units', 'reset-failed'):
            run(compositor, fail=fail)
        for missing in ('WAYLAND_DISPLAY', socket):
            assert run(compositor, missing=missing)['calls'] == []

print('Desktop startup: ordered imports, start-limit recovery, compositor switching, and failure handling verified.')
PY
