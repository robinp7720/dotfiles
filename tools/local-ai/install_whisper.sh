#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$(realpath "$0")")"
mkdir -p "$HOME/.config/systemd/user"
for unit in local-ai-whisper.socket local-ai-whisper.service; do
  ln -sfn "$PWD/$unit" "$HOME/.config/systemd/user/$unit"
done
systemctl --user daemon-reload
systemctl --user enable --now local-ai-whisper.socket
