"""Probe the launchers with a pseudo-terminal, without starting either compositor."""
import configparser
import os
from pathlib import Path
import pty
import select
import shlex
import subprocess
import sys
import tomllib

ROOT = Path(__file__).resolve().parents[1]


def verify_launcher(command, executable):
    argv = shlex.split(command)
    assert argv[-1] == executable
    # Substitute a harmless program for the compositor, keeping the real redirect.
    probe = (
        "import os; assert os.isatty(0); "
        "os.write(1, b'greeter stdout probe\\n'); os.write(2, b'greeter stderr probe\\n')"
    )
    master, slave = pty.openpty()
    try:
        subprocess.run(
            [*argv[:-1], sys.executable, "-c", probe],
            stdin=slave, stdout=slave, stderr=slave, check=True, timeout=5,
        )
        assert not select.select([master], [], [], 0.1)[0], f"{executable} leaked to tty"
    finally:
        os.close(slave)
        os.close(master)


def main():
    greetd = tomllib.loads((ROOT / "greetd/config.toml").read_text())
    verify_launcher(greetd["default_session"]["command"], "/usr/local/libexec/shell-greeter-compositor")
    config = tomllib.loads((ROOT / "shell-greeter/config.toml").read_text())
    assert config["session_dirs"][:2] == ["/etc/shell-greeter/wayland-sessions", "/usr/share/wayland-sessions"]
    assert config["initial_session"] == "wayland:hyprland.desktop"
    desktop = configparser.ConfigParser(interpolation=None)
    desktop.read(ROOT / "shell-greeter/wayland-sessions/hyprland.desktop")
    verify_launcher(desktop["Desktop Entry"]["Exec"], "/usr/bin/start-hyprland")
    print("Both launchers retain tty input and route output away from the screen.")


if __name__ == "__main__":
    main()
