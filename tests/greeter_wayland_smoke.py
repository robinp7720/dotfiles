#!/usr/bin/env python3
"""Exercise the real GTK client in an explicitly supplied isolated compositor.

GREETER_TEST_RUNTIME_DIR=/path/to/private/runtime \
GREETER_TEST_HYPRLAND_INSTANCE_SIGNATURE=isolated-instance \
GREETER_TEST_WAYLAND_DISPLAY=wayland-1 python3 tests/greeter_wayland_smoke.py

Set GREETER_TEST_FRAME_MARKER=1 to check boot timing messages and the ready file.
No PAM or session commands run: the only authentication peer is a fake socket.
Start the isolated compositor with HYPRLAND_NO_SD_VARS=1,
HYPRLAND_NO_SD_TARGET=1 and HYPRLAND_NO_SD_NOTIFY=1 so its lifecycle cannot
replace the live session environment or stop the live desktop services.
"""
from pathlib import Path
import json
import os
import re
import socket
import struct
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parent.parent
runtime = os.environ.get('GREETER_TEST_RUNTIME_DIR')
display = os.environ.get('GREETER_TEST_WAYLAND_DISPLAY')
instance = os.environ.get('GREETER_TEST_HYPRLAND_INSTANCE_SIGNATURE')
if not runtime or not display or not instance:
    raise SystemExit('Explicit isolated compositor variables required; see module docstring')

with tempfile.TemporaryDirectory(prefix='greeter-protocol-') as directory:
    base = Path(directory)
    sessions = base / 'wayland-sessions'
    sessions.mkdir()
    (sessions / 'test.desktop').write_text(
        '[Desktop Entry]\nName=Protocol test\nExec=/bin/true "two words"\nDesktopNames=Test;\n')
    config = base / 'config.toml'
    config.write_text(
        'preferred_output = "missing-test-output"\n'
        f'state = {json.dumps(str(base / "state.json"))}\n'
        f'session_dirs = [{json.dumps(str(sessions))}]\n'
        f'wallpaper = {json.dumps(str(base / "absent-image"))}\n'
        f'theme = {json.dumps(str(base / "absent-theme"))}\n')
    sockpath = base / 'greetd.sock'
    server = socket.socket(socket.AF_UNIX)
    server.bind(str(sockpath))
    server.listen()
    server.settimeout(10)
    env = dict(os.environ, XDG_RUNTIME_DIR=runtime, WAYLAND_DISPLAY=display,
               HYPRLAND_INSTANCE_SIGNATURE=instance,
               GDK_BACKEND='wayland', GTK_A11Y='none', GREETD_SOCK=str(sockpath))

    env.pop('SHELL_GREETER_FRAME_MARKER', None)
    if env.get('GREETER_TEST_FRAME_MARKER') == '1':
        env['SHELL_GREETER_FRAME_MARKER'] = str(base / 'panel-ready')

    def receive(conn):
        def exact(length):
            data = b''
            while len(data) < length:
                chunk = conn.recv(length - len(data))
                assert chunk, 'Client disconnected unexpectedly'
                data += chunk
            return data
        size = struct.unpack('=I', exact(4))[0]
        return json.loads(exact(size))

    def send(conn, value):
        data = json.dumps(value).encode()
        conn.sendall(struct.pack('=I', len(data)) + data)

    def key(*args, delay=.2):
        time.sleep(delay)
        subprocess.run(['wtype', *args], env=env, check=True)

    def capture(name):
        if directory := os.environ.get('GREETER_TEST_ARTIFACT_DIR'):
            destination = Path(directory)
            destination.mkdir(parents=True, exist_ok=True)
            monitors = json.loads(subprocess.check_output(
                ['hyprctl', '-j', 'monitors'], env=env, text=True))
            output = sorted(m['name'] for m in monitors)[0]
            subprocess.run(['grim', '-o', output, str(destination / name)], env=env, check=True)

    with (base / 'client.log').open('w') as log:
        process = subprocess.Popen(
            [str(root / 'tools/greeter/target/release/shell-greeter'), '--config', str(config)],
            env=env, stdout=log, stderr=log)
        try:
            conn, _ = server.accept()
            with conn:
                conn.settimeout(10)
                assert receive(conn) == {'type': 'cancel_session'}
                send(conn, {'type': 'success'})
                assert receive(conn)['type'] == 'create_session'
                for attempt in range(2):
                    send(conn, {'type': 'auth_message', 'auth_message_type': 'secret',
                                'auth_message': 'Password:'})
                    if attempt:
                        time.sleep(.2)
                        capture('greeter-retry.png')
                    # Type during entrance/retry motion; duplicate activation is ignored.
                    key('test-only-wrong-password', delay=.04)
                    key('-k', 'Return', '-k', 'Return', delay=0)
                    assert receive(conn) == {'type': 'post_auth_message_response',
                                             'response': 'test-only-wrong-password'}
                    send(conn, {'type': 'error', 'error_type': 'auth_error',
                                'description': 'Authentication failed. Please try again.'})
                    # greetd retains the failed session until explicitly cancelled.
                    assert receive(conn) == {'type': 'cancel_session'}
                    if attempt == 0:
                        # Its exited PAM worker can make the first cancel report EPIPE,
                        # even though the daemon has removed the failed session.
                        send(conn, {'type': 'error', 'error_type': 'error',
                                    'description': 'Broken pipe'})
                        assert receive(conn) == {'type': 'cancel_session'}
                    send(conn, {'type': 'success'})
                    assert not (base / 'state.json').exists(), 'Failed login persisted state'
                    # A fresh attempt clears any stale daemon state, then asks again.
                    # No clicks or extra Enter presses should be needed to retry.
                    assert receive(conn) == {'type': 'cancel_session'}
                    send(conn, {'type': 'success'})
                    assert receive(conn)['type'] == 'create_session'
                send(conn, {'type': 'auth_message', 'auth_message_type': 'secret',
                            'auth_message': 'Password:'})
                key('test-only-password')
                key('-k', 'Return')
                assert receive(conn) == {'type': 'post_auth_message_response',
                                         'response': 'test-only-password'}
                send(conn, {'type': 'auth_message', 'auth_message_type': 'visible',
                            'auth_message': 'Verification code:'})
                key('123456')
                key('-k', 'Return')
                assert receive(conn) == {'type': 'post_auth_message_response', 'response': '123456'}
                send(conn, {'type': 'success'})
                launch = receive(conn)
                assert launch['type'] == 'start_session'
                assert launch['cmd'] == ['/bin/true', 'two words']
                assert 'XDG_SESSION_TYPE=wayland' in launch['env']
                assert 'XDG_CURRENT_DESKTOP=Test' in launch['env']
                assert not any(e.startswith(('DISPLAY=', 'WAYLAND_DISPLAY=')) for e in launch['env'])
                time.sleep(.2)
                assert process.poll() is None, 'Client exited before launch acknowledgement'
                assert not (base / 'state.json').exists(), 'State persisted before acknowledgement'
                def transition_count():
                    layers = json.loads(subprocess.check_output(
                        ['hyprctl', '-j', 'layers'], env=env, text=True))
                    return sum(layer['namespace'] == 'session-transition'
                               for output in layers.values()
                               for level in output['levels'].values() for layer in level)
                assert transition_count() == 0, 'Greeter faded before acknowledgement'
                if 'SHELL_GREETER_FRAME_MARKER' in env:
                    assert (base / 'panel-ready').is_file(), 'No login panel signal'
                capture('greeter-before.png')
                send(conn, {'type': 'success'})
                deadline = time.monotonic() + 1
                while transition_count() == 0 and time.monotonic() < deadline:
                    time.sleep(.01)
                assert transition_count() > 0, 'Acknowledged login did not animate'
                assert process.poll() is None, 'Greeter exited before its fade finished'
                if os.environ.get('GREETER_TEST_ARTIFACT_DIR'):
                    time.sleep(.07)
                    capture('greeter-fading.png')
                assert process.wait(timeout=10) == 0
                assert transition_count() == 0, 'Greeter left a curtain behind'
                state = json.loads((base / 'state.json').read_text())
                assert state['sessions'][state['user']] == 'wayland:test.desktop'
                assert 'test-only-password' not in (base / 'state.json').read_text()
            messages = (base / 'client.log').read_text()
            if 'SHELL_GREETER_FRAME_MARKER' in env:
                assert re.fullmatch(r'greeter: first GTK frame requested\n'
                                    r'(greeter: first GTK presentation at [0-9]+ us\n)?'
                                    r'greeter: login panel drawn\n', messages), messages
            else:
                assert not messages, messages
            print('GTK/greetd integration: repeated rejection/retry, prompts, argv, environment, acknowledgement and persistence passed.')
        finally:
            if process.poll() is None:
                process.terminate()
                process.wait(timeout=5)
            server.close()
