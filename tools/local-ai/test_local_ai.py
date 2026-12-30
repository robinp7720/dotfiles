"""Run after installation. No microphone, live keyboard or network required."""
import json
import os
from pathlib import Path
import subprocess
import socket
import tempfile
import time
import unittest

from api import parse_request

CLI = Path(__file__).resolve().parent / "target/release/local-ai"


class Tests(unittest.TestCase):
    def test_api_validation(self):
        messages = [{"role": "user", "content": "Hello"}]
        self.assertEqual(parse_request({"messages": messages}), (messages, 128))
        for bad in [{"stream": True}, {"messages": []}, {"max_tokens": -1},
                    {"model": "wrong"}, {"messages": [{"role": "user", "content": []}]}]:
            with self.assertRaises(ValueError):
                parse_request({"messages": messages, **bad})

    def test_dictation(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            env = dict(os.environ, XDG_RUNTIME_DIR=tmp, NIRI_SOCKET="", HYPRLAND_INSTANCE_SIGNATURE="", PATH=tmp + ":/usr/bin")
            for name, script in {
                "pw-record": """ffmpeg -v error -i /usr/share/sounds/alsa/Front_Center.wav -ar 16000 -ac 1 -f s16le -
touch "$XDG_RUNTIME_DIR/ready"
exec sleep 5""",
                "hyprctl": """if [[ "$2" == locked ]]; then echo '{"locked":false}'; else cat "$XDG_RUNTIME_DIR/window"; fi""",
                "wtype": 'cat > "$XDG_RUNTIME_DIR/typed"',
                "notify-send": "true",
            }.items():
                tool = root / name
                tool.write_text("#!/usr/bin/env bash\nset -euo pipefail\n" + script + "\n")
                tool.chmod(0o700)

            def begin():
                (root / "window").write_text(json.dumps({"address": "first"}))
                proc = subprocess.Popen([CLI, "dictate"], env=env, stderr=subprocess.PIPE)
                for _ in range(100):
                    if (root / "ready").exists():
                        (root / "ready").unlink()
                        return proc
                    time.sleep(0.02)
                proc.kill()
                self.fail(proc.communicate()[1])

            def run(command):
                subprocess.run([CLI, command], env=env, check=True, timeout=2)

            with begin() as proc:
                run("dictate")
                _, err = proc.communicate(timeout=40)
                self.assertEqual(proc.returncode, 0, err)
                self.assertIn("front center", (root / "typed").read_text().lower())
                (root / "typed").unlink()

            run("cancel")  # Idle cancellation must never start the microphone.
            with begin() as proc:
                run("cancel")
                self.assertEqual(proc.wait(timeout=2), 0)
                self.assertFalse((root / "typed").exists())

            with begin() as proc:
                (root / "window").write_text(json.dumps({"address": "other"}))
                _, err = proc.communicate(timeout=2)
                self.assertIn(b"Window changed", err)
                self.assertFalse((root / "typed").exists())

            # A brief change away and back can be missed by polling the final window.
            with socket.socket(socket.AF_UNIX) as events:
                env["HYPRLAND_INSTANCE_SIGNATURE"] = "mock"
                folder = root / "hypr/mock"
                folder.mkdir(parents=True)
                events.bind(str(folder / ".socket2.sock"))
                events.listen()
                events.settimeout(2)
                with begin() as proc, events.accept()[0] as stream:
                    stream.sendall(b"activewindowv2>>other\nactivewindowv2>>first\n")
                    _, err = proc.communicate(timeout=2)
                    self.assertIn(b"Window changed", err)
                    self.assertFalse((root / "typed").exists())
                env["HYPRLAND_INSTANCE_SIGNATURE"] = ""

            with socket.socket(socket.AF_UNIX) as worker:
                worker.bind(str(root / "local-ai-whisper.sock"))
                worker.listen()
                worker.settimeout(2)
                with begin() as proc, worker.accept()[0] as stream:
                    stream.settimeout(2)
                    run("dictate")
                    self.assertTrue(stream.recv(1024))  # Whisper has received audio.
                    run("cancel")
                    self.assertEqual(proc.wait(timeout=2), 0)
                    self.assertFalse((root / "typed").exists())
                self.assertFalse((root / "local-ai.sock").exists())


if __name__ == "__main__":
    unittest.main()
