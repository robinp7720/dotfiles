#!/usr/bin/env bash

set -euo pipefail

layout_name="${1:?usage: apply_layout.sh <layout.lua>}"
dir="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
source_layout="$dir/monitor_layouts/$layout_name"
target_layout="$dir/monitors-desktop.lua"
if [[ "${HYPRLAND_PROFILE:-}" == laptop || "$(readlink "$dir/monitors.lua" || true)" == monitors-laptop.lua ]]; then
  echo "Desktop monitor modes are unavailable on the laptop profile." >&2
  exit 1
fi

if [[ ! -f "$source_layout" ]]; then
  printf 'Missing Hypr monitor layout: %s\n' "$source_layout" >&2
  exit 1
fi

# Replace the watched module atomically, then apply it immediately.
temporary_layout="$(mktemp "${target_layout}.XXXXXX")"
trap 'rm -f -- "$temporary_layout"' EXIT
cat -- "$source_layout" > "$temporary_layout"
chmod 644 "$temporary_layout"
mv -- "$temporary_layout" "$target_layout"
hyprctl reload
