"""Sample display ownership for four seconds at the first greeter exit."""
import array
import fcntl
import os
from pathlib import Path
import re
import select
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


def main():
    fd = greeter_fd()
    if fd is None:
        print('No greeter to observe')
        return
    states = sorted(Path('/sys/kernel/debug/dri').glob('[0-9]*/state'))
    def sample():
        return tty_mode(), [display(path.read_text()) for path in states]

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
    main()
