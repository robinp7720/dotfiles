#!/usr/bin/env python3
"""Capture real entrance frames in an explicitly isolated Wayland compositor.

Use the three GREETER_TEST_* compositor variables from greeter_wayland_smoke.py.
Optional GREETER_TEST_ARTIFACT_DIR saves a contact sheet, GIF, and settled view.
Authentication and power actions are simulated; no session is started.
"""
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
from PIL import Image, ImageDraw

root = Path(__file__).resolve().parent.parent
required = ('GREETER_TEST_RUNTIME_DIR', 'GREETER_TEST_WAYLAND_DISPLAY',
            'GREETER_TEST_HYPRLAND_INSTANCE_SIGNATURE')
if not all(os.environ.get(key) for key in required):
    raise SystemExit('Explicit isolated compositor environment required; see module docstring')
env = dict(os.environ, XDG_RUNTIME_DIR=os.environ[required[0]],
           WAYLAND_DISPLAY=os.environ[required[1]],
           HYPRLAND_INSTANCE_SIGNATURE=os.environ[required[2]],
           GDK_BACKEND='wayland', GTK_A11Y='none')
env.pop('SHELL_SESSION_REDUCED_MOTION', None)


def ipc(*args):
    return subprocess.check_output(['hyprctl', *args], env=env, text=True)


def panel_mapped():
    return any(layer['namespace'] == 'shell-greeter'
               for output in json.loads(ipc('-j', 'layers')).values()
               for level in output['levels'].values() for layer in level)


assert not panel_mapped(), 'Close other greeter previews in the isolated compositor first'
output = sorted(m['name'] for m in json.loads(ipc('-j', 'monitors')))[0]


def capture():
    return Image.open(io.BytesIO(subprocess.check_output(
        ['grim', '-t', 'ppm', '-s', '1', '-o', output, '-'], env=env))).convert('RGB')


with tempfile.TemporaryDirectory(prefix='greeter-motion-frames-') as temp:
    base = Path(temp)
    config = base / 'config.toml'
    config.write_text(f'preferred_output = {json.dumps(output)}\n'
                      f'state = {json.dumps(str(base / "state.json"))}\n')
    binary = root / 'tools/greeter/target/release/shell-greeter'
    for reduced in (False, True):
        with (base / 'client.log').open('w') as log:
            process = subprocess.Popen([str(binary), '--config', str(config), '--preview'],
                                       env=dict(env, SHELL_SESSION_REDUCED_MOTION=str(int(reduced))),
                                       stdout=log, stderr=log)
            try:
                deadline = time.monotonic() + 5
                while not panel_mapped():
                    assert process.poll() is None, 'Preview exited unexpectedly'
                    assert time.monotonic() < deadline, 'Preview did not map'
                    time.sleep(.005)
                frames = []
                started = time.monotonic()
                while time.monotonic() - started < .55:
                    frame = capture()
                    frames.append((time.monotonic() - started, frame))
                    time.sleep(.015)
                # The title has no caret, spinner, or minute rollover; changes are entrance motion.
                width, height = frames[0][1].size
                title = (width // 2 - 150, height // 2 - 130, width // 2 + 150, height // 2 - 60)
                crops = [frame.crop(title).tobytes() for _, frame in frames]
                if reduced:
                    assert len(set(crops)) == 1, 'Reduced-motion entrance changed between frames'
                else:
                    assert len(set(crops)) >= 3, 'No intermediate entrance frames captured'
                    time.sleep(.2)
                    settled = capture()
                    time.sleep(.08)
                    assert settled.crop(title).tobytes() == capture().crop(title).tobytes(), 'Entrance did not settle'
                    frames.append((time.monotonic() - started, settled))
                    if directory := os.environ.get('GREETER_TEST_ARTIFACT_DIR'):
                        destination = Path(directory)
                        destination.mkdir(parents=True, exist_ok=True)
                        frames[-1][1].save(destination / 'motion-login.png')
                        chosen = [frames[round(i * (len(frames) - 1) / 3)] for i in range(4)]
                        panel = (width // 2 - 220, 0, width // 2 + 220, height)
                        sheet = Image.new('RGB', (440 * 4, height + 28), '#171b1e')
                        draw = ImageDraw.Draw(sheet)
                        for i, (elapsed, frame) in enumerate(chosen):
                            draw.text((i * 440 + 24, 8), f'{elapsed * 1000:.0f} ms after mapping', fill='white')
                            sheet.paste(frame.crop(panel), (i * 440, 28))
                        sheet.save(destination / 'motion-entrance.png')
                        panels = [frame.crop(panel) for _, frame in frames]
                        durations = [max(20, round((frames[i + 1][0] - frames[i][0]) * 1000))
                                     for i in range(len(frames) - 1)] + [1200]
                        panels[0].save(destination / 'motion-entrance.gif', save_all=True,
                                       append_images=panels[1:], duration=durations, loop=0)
                assert not (base / 'state.json').exists(), 'Preview persisted session state'
            finally:
                process.terminate()
                process.wait(timeout=5)
            assert not (base / 'client.log').read_text(), (base / 'client.log').read_text()
    print('Greeter entrance: intermediate rendered frames, settled layout, and static reduced motion passed.')
