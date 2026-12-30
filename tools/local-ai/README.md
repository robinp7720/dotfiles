# Local AI on Arch Linux

Press **Super+D** in a text field, speak, then press **Super+D** again.
Vigil shows elapsed time, the microphone level, a mute warning and
transcription progress. Recording stops automatically at 29 seconds.
Press **Super+Shift+D** or run `local-ai cancel` to discard the recording
or a pending transcript. Switching windows, locking the session or
suspending also cancels dictation. Stay in the same field until the text
appears. The focus check cannot distinguish tabs or fields in one window.

Whisper Base detects the language. Audio stays in memory and wtype inserts
a single line without using the clipboard or pressing Enter. The private
user socket starts Whisper when recording begins. The worker receives
audio only when recording finishes and exits after 90 seconds of inactivity.
Without the socket, the CLI loads Whisper separately for each recording.

Open Luma with **Super+Space** and type `semantic: travel receipts`.
Ordinary file queries still use Luma's existing backend. Multilingual MiniLM
compares the query with overlapping passages in GNOME LocalSearch's extracted
text. The highest scoring passage determines each document's rank. The
first 128 tokens of a query are used. A score below 0.25 is filtered out.

## Commands

```bash
local-ai transcribe recording.wav
local-ai search "Tierarzt für meinen Hund"
localsearch search --semantic --detailed "travel receipts"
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
on the first run can take several seconds. MiniLM stays loaded in the
LocalSearch daemon. Its device selection is independent of LOCAL_AI_DEVICE.

## Setup

From a graphical login on Arch with Rust, Python 3.14 and the dotfiles
installed, run the following. Omit the group change if already in render.
Log out and back in after joining the group.

```bash
sudo pacman -S --needed python localsearch tinysparql glib2-devel meson ninja base-devel \
  openvino openvino-intel-npu-plugin json-glib gobject-introspection \
  pipewire wireplumber ffmpeg wtype libnotify alsa-utils intel-npu-driver intel-npu-compiler \
  intel-compute-runtime
sudo usermod -aG render "$USER"
```

```bash
cd ~/.dotfiles
git submodule update --init tools/bar tools/launcher tools/localsearch
cargo build --release --locked --manifest-path tools/bar/Cargo.toml --bin vigil
systemctl --user restart vigil.service
cargo build --release --locked --manifest-path tools/launcher/Cargo.toml --bin Luma
tools/local-ai/install.sh
```

Restart an older Luma background process or log back in to load the
updated provider. The installer builds the Rust CLI, links it into
`~/.local/bin`, installs OpenVINO GenAI in a private environment, downloads
pinned model revisions from Hugging Face, enables `local-ai-whisper.socket`
and installs the LocalSearch fork. Runtime
inference uses local files. The models occupy about 1.1 GiB under
`~/.local/share/local-ai`. Compiled models under its `cache` directory use
additional space and can be regenerated. Rerun the installer if the checkout moves.

## Native LocalSearch integration

The [fork](../localsearch) is pinned to GNOME LocalSearch 3.12.0 plus the
semantic search changes. The user service runs the custom indexer with
the Arch package's extractor and TinySPARQL. Keep those versions compatible.
Run `tools/local-ai/install_localsearch.sh` to rebuild and test the fork
after an upgrade. It runs its integration test on an isolated bus and store.

`localsearch index` shows the indexed directories. Only local files with
extracted text in the main Documents graph are eligible. Scans without OCR
and unsupported formats won't match. The daemon builds a vector index in
memory at startup and updates it on TinySPARQL notifications. Queries may
return partial results while it warms up. Luma's `semantic:` prefix calls
the daemon over D-Bus. `local-ai search` delegates to `localsearch search
--semantic`. Normal keyword searches, including other clients' SPARQL
queries, retain their original semantics. Luma's file history settings apply.

The older timer and SQLite helper are retired. If upgrading, the obsolete
`~/.cache/local-ai/multilingual-minilm-v1.sqlite` can be removed. It
contains paths and embeddings.

```bash
localsearch status
journalctl --user -u localsearch-3.service -n 15
localsearch search --semantic --limit 5 "travel receipts"
```

To switch back to the packaged service and CLI, remove only these two
installer-managed entries and restart the service. This disables the
semantic prefix and leaves the original TinySPARQL database intact.

```bash
unlink ~/.config/systemd/user/localsearch-3.service.d/50-semantic.conf
unlink ~/.local/bin/localsearch
systemctl --user daemon-reload
systemctl --user restart localsearch-3.service
```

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
