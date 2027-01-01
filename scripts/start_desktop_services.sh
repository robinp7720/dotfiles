#!/usr/bin/env bash
set -euo pipefail

# Run once from the compositor so every service gets the new session's sockets.
: "${WAYLAND_DISPLAY:?WAYLAND_DISPLAY is required}"
case "${1:-}" in
  hyprland)
    : "${HYPRLAND_INSTANCE_SIGNATURE:?HYPRLAND_INSTANCE_SIGNATURE is required}"
    # Point nwg-displays and greeter publication at the same layout before
    # restarting the wallpaper watcher. A read-only config must not block login.
    "${XDG_CONFIG_HOME:-$HOME/.config}/hypr/scripts/select_monitors.sh" "${HYPRLAND_PROFILE:-desktop}" ||
      echo "Could not select the active monitor layout" >&2
    export NIRI_SOCKET=
    ;;
  niri)
    : "${NIRI_SOCKET:?NIRI_SOCKET is required}"
    export HYPRLAND_INSTANCE_SIGNATURE=
    ;;
  *)
    printf 'Usage: %s hyprland|niri\n' "$0" >&2
    exit 1
    ;;
esac

# A systemd-launched compositor may lack the login session ID. Polkit needs
# the graphical login, not the user manager's own session.
if [[ -z "${XDG_SESSION_ID:-}" ]]; then
  XDG_SESSION_ID="$(loginctl show-user "$UID" -p Display --value 2>/dev/null || true)"
  export XDG_SESSION_ID
fi

# LocalSearch checks the login class in the user manager at activation.
if [[ -z "${XDG_SESSION_CLASS:-}" && -n "${XDG_SESSION_ID:-}" ]]; then
  XDG_SESSION_CLASS="$(loginctl show-session "$XDG_SESSION_ID" -p Class --value 2>/dev/null || true)"
  export XDG_SESSION_CLASS
fi

# Keep D-Bus activation's full environment, but explicitly import session values
# into systemd. Empty compositor variables also clear the previous session.
dbus-update-activation-environment --all
vars=(
  WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE NIRI_SOCKET
  XDG_RUNTIME_DIR XDG_SESSION_ID XDG_SESSION_CLASS XDG_SESSION_DESKTOP XDG_SESSION_TYPE DBUS_SESSION_BUS_ADDRESS
  DISPLAY SSH_AUTH_SOCK BROWSER
)
imported=()
for name in "${vars[@]}"; do
  if [[ -v "$name" ]]; then
    imported+=("$name")
  fi
done
systemctl --user import-environment "${imported[@]}"

# Wait only for the curtain's first opaque frame, never for desktop readiness.
# The helper watches this compositor and reveals independently after startup.
# Missing helpers, reduced motion and display failures cannot block login.
if [[ "$1" == hyprland ]] && command -v shell-greeter >/dev/null 2>&1; then
  read -r -t 2 transition_ready < <(shell-greeter --desktop-reveal) || true
fi

services=(
  vigil.service
  vigil-auth.service
  awww-daemon.service
  awww-wallpaper.service
  hypridle.service
  cliphist.service
)
# Retries during a compositor restart can exhaust systemd's start limit. The
# fresh session environment is installed now, so allow a new startup attempt.
# On first login systemd has no state for unloaded units. Passing those to
# reset-failed aborts startup, and an empty argument list resets unrelated units.
loaded="$(systemctl --user list-units --all --plain --no-legend "${services[@]}" | awk '$2 == "loaded" {print $1}')"
if [[ -n "$loaded" ]]; then
  mapfile -t loaded_services <<< "$loaded"
  systemctl --user reset-failed "${loaded_services[@]}"
fi
systemctl --user restart "${services[@]}"
