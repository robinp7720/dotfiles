"""Run after installation. No microphone, live keyboard or network required."""
import json
import os
from pathlib import Path
import subprocess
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
            env = dict(os.environ, XDG_RUNTIME_DIR=tmp, NIRI_SOCKET="", PATH=tmp + ":/usr/bin")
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

            for move in [False, True]:
                (root / "window").write_text(json.dumps({"address": "first"}))
                with subprocess.Popen([CLI, "dictate"], env=env, stderr=subprocess.PIPE) as proc:
                    for _ in range(100):
                        if (root / "ready").exists():
                            break
                        time.sleep(0.02)
                    (root / "ready").unlink()
                    if move:
                        (root / "window").write_text(json.dumps({"address": "other"}))
                    subprocess.run([CLI, "dictate"], env=env, check=True)
                    _, err = proc.communicate(timeout=40)
                    if move:
                        self.assertNotEqual(proc.returncode, 0)
                        self.assertIn(b"Window changed", err)
                        self.assertFalse((root / "typed").exists())
                    else:
                        self.assertEqual(proc.returncode, 0, err)
                        self.assertIn("front center", (root / "typed").read_text().lower())
                        (root / "typed").unlink()


if __name__ == "__main__":
    unittest.main()
