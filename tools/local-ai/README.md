# Local AI on Arch Linux

Press **Super+D** in a text field, speak, then press **Super+D** again.
Whisper Base detects the language. Dictation stops after 29 seconds and
types a single line with wtype. The recorder keeps audio in memory. It
doesn't use the clipboard or press Enter. It compares the focused window
before and after recording and discards the result on a mismatch. Stay in
the same field, since a window can contain multiple tabs and fields.

Open Luma with **Super+Space** and type `semantic: travel receipts`.
Ordinary file queries still use Luma's existing backend. Multilingual MiniLM
compares the query with overlapping passages in GNOME LocalSearch's extracted
text. The highest scoring passage determines each document's rank. The
first 128 tokens of a query are used. A score below 0.25 is filtered out.

## Commands

```bash
local-ai transcribe recording.wav
local-ai search "Tierarzt für meinen Hund"
local-ai index
local-ai chat "Explain the difference between suspend and hibernate"
local-ai benchmark --seconds 12
```

The chat model is Qwen2.5 1.5B Instruct in INT4. To keep it loaded for
scripts or an editor, run `local-ai serve`. Stop with Ctrl+C. This is a
loopback-only, unauthenticated, non-streaming subset of the OpenAI API.
Local processes can use it while it runs. It accepts text messages, up to
512 output tokens, and no tools. The model has no access to the search
cache or shell through this API.

```bash
curl -s http://127.0.0.1:8765/v1/models
curl -s http://127.0.0.1:8765/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"Qwen2.5-1.5B-Instruct","messages":[{"role":"user","content":"Hello"}]}'
```

Auto selection tries NPU for Whisper and MiniLM, GPU then NPU for Qwen,
and falls back to CPU if unavailable at load time. Force a particular
device with `LOCAL_AI_DEVICE=NPU local-ai chat "Hello"`. Model compilation
on the first run can take several seconds. The CLI starts a new process for
each query. The timer only loads MiniLM when document contents change.

## Setup

From a graphical login on Arch with Rust, Python 3.14 and the dotfiles
installed, run the following. Omit the group change if already in render.
Log out and back in after joining the group.

```bash
sudo pacman -S --needed python python-gobject localsearch tinysparql sqlite \
  pipewire ffmpeg wtype libnotify alsa-utils intel-npu-driver intel-npu-compiler \
  intel-compute-runtime
sudo usermod -aG render "$USER"
```

```bash
cd ~/.dotfiles
git submodule update --init tools/launcher
cargo build --release --locked --manifest-path tools/launcher/Cargo.toml --bin Luma
tools/local-ai/install.sh
```

Restart an older Luma background process or log back in to load the
updated provider. The installer builds the Rust CLI, links it into
`~/.local/bin`, installs OpenVINO GenAI in a private environment, downloads
pinned model revisions from Hugging Face and enables a user timer. Runtime
inference uses local files. The models occupy about 1.1 GiB under
`~/.local/share/local-ai`. Compiled models under its `cache` directory use
additional space and can be regenerated. Rerun the installer if the checkout moves.

## Index and privacy

`localsearch index` shows the indexed directories. Only local files with
extracted text are eligible. Scans without OCR and unsupported formats
won't match. Every ten minutes the timer reads the LocalSearch graph via
TinySPARQL, re-embeds changed documents and removes missing entries. Failed
refreshes roll back. The separate SQLite cache contains paths, content
digests and embeddings. Treat it as sensitive. The default directory is
`~/.cache/local-ai`. LocalSearch retains its own original index. Luma's
normal file history settings still apply.

```bash
localsearch status
systemctl --user status local-ai-index.timer
journalctl --user -u local-ai-index.service -n 15
systemctl --user disable --now local-ai-index.timer
```

The last command stops scheduled refreshes. Run
`systemctl --user enable --now local-ai-index.timer` to restore them.

## Measurements on the OmniBook Ultra 14

Mean warm latency and average battery discharge during a 12-second loop per
device on a Core Ultra 7 356H. Watts cover the entire laptop, including
background activity. They are approximate and exclude the first two
seconds of each run. Times exclude process startup and compilation.

| Workload | CPU | Intel GPU | Intel NPU |
| --- | ---: | ---: | ---: |
| Whisper Base INT8, ALSA Front Center clip | 169.3 ms / 53.0 W | 33.4 ms / 32.5 W | 28.5 ms / 29.1 W |
| MiniLM INT8, one padded 128-token input | 5.6 ms / 50.1 W | 1.3 ms / 35.5 W | 1.6 ms / 19.3 W |
| Qwen2.5 INT4, count in words, up to 24 output tokens | 376.6 ms / 48.2 W | 256.5 ms / 41.7 W | 627.0 ms / 30.3 W |

Run `cargo test --release` and `.venv/bin/python -m unittest -v` in this
directory after installation. The dictation tests inject a speech sample
and intercept the typing command.
