#!/usr/bin/env bash
# Keep the trial backend limited to the two Hyprland launches.
set -euo pipefail
dir=/run/odyssey
unset AQ_PRESERVE_OUTPUTS_ON_EXIT ODYSSEY_FIRST_FRAME
args=()
if [[ $1 == greeter ]]; then
  args=(-- --config /etc/shell-greeter/hyprland.lua)
elif [[ $1 == desktop ]]; then
  export ODYSSEY_DEFER_PLUGINS=1
fi
if [[ -r "$dir/libaquamarine.so.15" ]] && sha256sum --check --status "$dir/system.sha256"; then
  export ODYSSEY_FIRST_FRAME=1
  export LD_LIBRARY_PATH="$dir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  if [[ $1 == greeter ]]; then export AQ_PRESERVE_OUTPUTS_ON_EXIT=1; fi
  printf 'odyssey: %s using first-frame backend\n' "$1" >&2
else
  printf 'odyssey: %s using installed backend\n' "$1" >&2
  if [[ $1 == greeter ]]; then exec /usr/local/libexec/shell-greeter-compositor; fi
fi
exec /usr/bin/start-hyprland "${args[@]}"
