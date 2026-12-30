#!/usr/bin/env bash
set -euo pipefail
# Suppress desktop integration only for the disposable login compositor.
export HYPRLAND_NO_SD_TARGET=1 HYPRLAND_NO_SD_NOTIFY=1 HYPRLAND_NO_SD_VARS=1
export GSETTINGS_BACKEND=memory GIO_USE_VFS=local
export XDG_CONFIG_HOME="$XDG_RUNTIME_DIR/greeter-config"
export XDG_DATA_HOME="$XDG_RUNTIME_DIR/greeter-data"
mkdir -p -m700 "$XDG_CONFIG_HOME" "$XDG_DATA_HOME"
export SHELL_TRANSITION_WALLPAPER=/run/odyssey/background.png
export SHELL_GREETER_FRAME_MARKER="$XDG_RUNTIME_DIR/odyssey-panel"
printf 'greeter: beginning compositor startup\n' >&2
exec /usr/local/libexec/shell-greeter-compositor
