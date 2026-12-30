#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$(realpath "$0")")"
python -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
.venv/bin/python models.py
cargo build --locked --release
mkdir -p "$HOME/.local/bin" "$HOME/.config/systemd/user"
ln -sfn "$PWD/target/release/local-ai" "$HOME/.local/bin/local-ai"
for unit in local-ai-index.service local-ai-index.timer; do
  ln -sfn "$PWD/$unit" "$HOME/.config/systemd/user/$unit"
done
if [[ -n "${XDG_SESSION_ID:-}" ]] && [[ "$(loginctl show-session "$XDG_SESSION_ID" -p Class --value)" == user ]]; then
  systemctl --user set-environment XDG_SESSION_CLASS=user
fi
systemctl --user daemon-reload
systemctl --user enable --now local-ai-index.timer
systemctl --user start local-ai-index.service
