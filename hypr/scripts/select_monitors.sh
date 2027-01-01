#!/usr/bin/env bash
# nwg-displays writes monitors.lua. Keep its writes local to this profile.
set -euo pipefail

dir="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
case "${1:?expected desktop or laptop}" in
  desktop) layout=default ;;
  laptop) layout=laptop ;;
  *) exit 2 ;;
esac
target="monitors-$1.lua"
cd "$dir"
if [[ -f monitors.lua && ! -L monitors.lua ]]; then
  # Preserve an existing local layout on migration, even if a copy exists.
  if [[ -e "$target" ]]; then
    mv monitors.lua "$(mktemp monitors.lua.backup.XXXXXX)"
  else
    mv monitors.lua "$target"
  fi
fi
if [[ ! -e "$target" ]]; then
  cp "monitor_layouts/$layout.lua" "$target"
fi
ln -sfnT "$target" monitors.lua
