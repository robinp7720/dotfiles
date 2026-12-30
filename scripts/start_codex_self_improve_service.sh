#!/usr/bin/env bash

set -euo pipefail

if ! command -v systemctl >/dev/null 2>&1; then
  exit 0
fi

unit_source="$HOME/.dotfiles/systemd/user/codex-self-improve.service"
unit_target="$HOME/.config/systemd/user/codex-self-improve.service"

if [[ "$unit_target" -ef /dev/null ]]; then
  exit 0
fi

if [[ -f "$unit_source" && ! -e "$unit_target" && ! -L "$unit_target" ]]; then
  mkdir -p "$HOME/.config/systemd/user"
  ln -sT "$unit_source" "$unit_target"
  systemctl --user daemon-reload >/dev/null 2>&1 || true
fi

vars=(
  CODEX_SELF_IMPROVE_DISABLED
  CODEX_SELF_IMPROVE_AUTO_COMMIT
  CODEX_SELF_IMPROVE_COOLDOWN_HOURS
  CODEX_SELF_IMPROVE_TIMEOUT_SECONDS
  CODEX_SELF_IMPROVE_MODEL
  CODEX_SELF_IMPROVE_PROFILE
  CODEX_SELF_IMPROVE_NOTIFY_FAILURES
  DBUS_SESSION_BUS_ADDRESS
  DESKTOP_SESSION
  DISPLAY
  HYPRLAND_INSTANCE_SIGNATURE
  NIRI_SOCKET
  WAYLAND_DISPLAY
  XAUTHORITY
  XDG_CURRENT_DESKTOP
  XDG_RUNTIME_DIR
  XDG_SESSION_DESKTOP
  XDG_SESSION_ID
)

imported=()

for name in "${vars[@]}"; do
  if [[ -n "${!name:-}" ]]; then
    imported+=("$name")
  fi
done

if ((${#imported[@]} > 0)); then
  systemctl --user import-environment "${imported[@]}" >/dev/null 2>&1 || true
fi

systemctl --user start --no-block codex-self-improve.service >/dev/null 2>&1 || true
