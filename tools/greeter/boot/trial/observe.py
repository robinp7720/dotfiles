"""Prepare the dormant console and trace the first desktop handoff."""
import array
import fcntl
import gzip
import os
from pathlib import Path
import re
import select
import struct
import sys
import time


def greeter_fd():
    for process in Path('/proc').glob('[0-9]*'):
        try:
            if process.stat().st_uid == 965 and (process / 'comm').read_text().strip() == 'shell-greeter':
                return os.pidfd_open(int(process.name))
        except OSError:
            continue
    return None


def tty_mode():
    # KDGETMODE only. Never read the keyboard or set the mode.
    try:
        fd = os.open('/dev/tty1', os.O_RDONLY | os.O_NOCTTY | os.O_NONBLOCK)
        try:
            mode = array.array('i', [0])
            fcntl.ioctl(fd, 0x4B3B, mode)
            return {0: 'text', 1: 'graphics'}.get(mode[0], 'other')
        finally:
            os.close(fd)
    except OSError:
        return 'unknown'


def display(state):
    active = re.findall(r'^\s*active=([01])$', state, re.M)
    owners = re.findall(r'^\s*allocated by = ([^\n]+)', state, re.M)
    return ''.join(active), tuple(sorted(set(owners)))


WIDTH, HEIGHT = 2880, 1800
ROW = WIDTH * 4


def console_stride(fixed, variable):
    # linux/fb.h, x86-64. Accept only the unrotated, unpanned xedrmfb panel.
    name, size, kind, _, visual, pitch = struct.unpack_from('<16s8x4I8xI', fixed)
    if name.rstrip(b'\0') != b'xedrmfb' or kind != 0 or visual != 2:
        return None
    if not ROW <= pitch <= 2 * ROW or size < pitch * HEIGHT:
        return None
    v = struct.unpack_from('<40I', variable)
    if v[:8] != (WIDTH, HEIGHT, WIDTH, HEIGHT, 0, 0, 32, 0):
        return None
    if v[8:17] != (16, 8, 0, 8, 8, 0, 0, 8, 0) or v[20] or v[34]:
        return None
    return pitch


def padded_image(pixels, pitch):
    if len(pixels) != ROW * HEIGHT:
        raise ValueError('Unexpected console image size')
    if pitch == ROW:
        return pixels
    output = bytearray(pitch * HEIGHT)
    for y in range(HEIGHT):
        output[y*pitch:y*pitch+ROW] = pixels[y*ROW:(y+1)*ROW]
    return output


def framebuffer_pitch(fd):
    fixed = fcntl.ioctl(fd, 0x4602, bytes(80))  # FBIOGET_FSCREENINFO
    variable = fcntl.ioctl(fd, 0x4600, bytes(160))  # FBIOGET_VSCREENINFO
    return console_stride(fixed, variable)


def hidden(mode, cards, owner="Hyprland"):
    return mode == 'graphics' and bool(cards) and all(
        active.count('1') == 1 and owners == (owner,) for active, owners in cards
    )


def prepare_console(sample, owner="Hyprland"):
    # A stock text VT must remain usable. Never change its mode, bind a driver,
    # write over a visible console, or touch a different display configuration.
    with gzip.open('/run/odyssey/console.bgra.gz', 'rb') as image:
        pixels = image.read(ROW * HEIGHT + 1)
    fd = os.open('/dev/fb0', os.O_WRONLY | os.O_CLOEXEC | os.O_NOFOLLOW)
    try:
        pitch = framebuffer_pitch(fd)
        if pitch is None:
            return 'unsupported framebuffer'
        data = padded_image(pixels, pitch)
        if Path('/sys/class/tty/tty0/active').read_text().strip() != 'tty1' or not hidden(*sample(), owner=owner):
            return 'console not safely hidden'
        written = os.write(fd, data)
        if written != len(data):
            return 'incomplete write'
        return f'wallpaper ready, pitch {pitch}'
    finally:
        os.close(fd)


def display_sampler():
    states = sorted({p.resolve() for p in Path('/sys/kernel/debug/dri').glob('[0-9]*/state')})

    def sample():
        return tty_mode(), [display(path.read_text()) for path in states]

    return sample


def trace_greeter():
    sample = display_sampler()
    previous = None
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        current = sample()
        if current != previous:
            print('Splash handoff', current)
            previous = current
        if hidden(*current):
            break
        time.sleep(.025)
    # Separate compositor startup from time spent loading the GTK panel.
    while time.monotonic() < deadline:
        fd = greeter_fd()
        if fd is not None:
            os.close(fd)
            print('Greeter UI process observed')
            break
        time.sleep(.05)


def main():
    fd = greeter_fd()
    if fd is None:
        print('No greeter to observe')
        return
    sample = display_sampler()

    try:
        print('Handoff console', prepare_console(sample))
    except (OSError, EOFError, ValueError) as error:
        print('Handoff console skipped', error)
    previous = sample()
    print('Before greeter exit', previous)
    if not select.select([fd], [], [], 300)[0]:
        return
    os.close(fd)
    print('Greeter UI exited')
    deadline = time.monotonic() + 4
    while time.monotonic() < deadline:
        current = sample()
        if current != previous:
            print('Display handoff', current)
            previous = current
        time.sleep(.025)
    print('Desktop display sample', previous)


if __name__ == '__main__':
    if sys.argv[1:] == ['--check-console']:
        with open('/dev/fb0', 'rb', buffering=0) as device:
            pitch = framebuffer_pitch(device.fileno())
            if not pitch:
                raise SystemExit('Console layout unsupported, skipping trial')
            print(f'Console layout verified, pitch {pitch}')
    elif sys.argv[1:] == ['--splash']:
        sample = display_sampler()
        print('Splash display', sample())
        print('Splash console', prepare_console(sample, 'plymouthd'))
    elif sys.argv[1:] == ['--trace-greeter']:
        trace_greeter()
    elif len(sys.argv) == 1:
        main()
