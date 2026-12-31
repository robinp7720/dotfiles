#!/usr/bin/env bash
# Called synchronously by the sender before it starts capturing frames.
set -euo pipefail

state="${XDG_RUNTIME_DIR:?}/vigil-cast"
owner="${1:?missing session}"
mode="${2:?missing mode}"
# Serialize late callbacks with Stop. Complete hotplug before teardown runs.
trap '' TERM HUP INT
exec 8>"$state/lock"
flock 8
[[ -f "$state/owner" && "$(<"$state/owner")" == "$owner" ]] || exit 1

# Only bounded integer modes from the receiver may reach Hyprland's Lua API.
[[ "$mode" =~ ^([1-9][0-9]{2,3})x([1-9][0-9]{2,3})@([1-9][0-9]{0,2})$ ]] || exit 1
width=${BASH_REMATCH[1]}
height=${BASH_REMATCH[2]}
fps=${BASH_REMATCH[3]}
(( width <= 4096 && height <= 4096 && width * height <= 4096 * 2160 && fps <= 120 )) || exit 1

name=CAST-1
create=0
if [[ ! -f "$state/mode" ]]; then
  monitors="$(hyprctl -j monitors all)"
  jq -e --arg name "$name" 'all(.[]; .name != $name)' <<< "$monitors" >/dev/null || {
    notify-send "Network display" "$name already exists. Close it before casting." || true
    exit 1
  }
  create=1
elif [[ "$(<"$state/mode")" == "$mode" ]]; then
  exit 0
fi

[[ "$(hyprctl eval "hl.monitor({ output = \"$name\", mode = \"$mode\", position = \"auto-right\", scale = 1 })")" == ok ]] || exit 1
if (( create )); then
  [[ "$(hyprctl output create headless "$name")" == ok ]] || exit 1
fi
printf '%s\n' "$mode" > "$state/mode"

# The portal and encoder both need the hotplug or mode change to have landed.
for _ in {1..40}; do
  workspace="$(hyprctl -j monitors | jq -r --arg name "$name" \
    --argjson w "$width" --argjson h "$height" --argjson fps "$fps" \
    '.[] | select(.name == $name and .width == $w and .height == $h and
       (.refreshRate | round) == $fps) | .activeWorkspace.name // empty')"
  if [[ -n "$workspace" ]]; then
    echo "$name on workspace $workspace at $mode" >&2
    if (( create )); then
      notify-send "Cast workspace $workspace" "Share $name in the monitor picker." || true
    fi
    exit 0
  fi
  sleep 0.05
done
echo "$name did not switch to $mode" >&2
exit 1
