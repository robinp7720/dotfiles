#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$(realpath "$0")")"
python -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
.venv/bin/python models.py
cargo build --locked --release
mkdir -p "$HOME/.local/bin" "$HOME/.config/systemd/user"
ln -sfn "$PWD/target/release/local-ai" "$HOME/.local/bin/local-ai"
./install_whisper.sh
./install_localsearch.sh
