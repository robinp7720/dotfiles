#!/usr/bin/env bash
# Opt in to the face-only service on this Howdy-enabled laptop.
set -euo pipefail

dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
service=/etc/pam.d/hyprlock-face
if [[ "$(id -un)" != robin || ! -f /etc/pam.d/login ||
      ! -f /usr/lib/security/pam_howdy.so ]] ||
  ! grep -Eq '^workaround[[:space:]]*=[[:space:]]*off[[:space:]]*$' /etc/howdy/config.ini; then
  echo 'Requires the robin account, Arch login policy and Howdy with workaround = off.' >&2
  exit 1
fi
if [[ -L "$service" ]] || { [[ -e "$service" ]] && ! cmp -s "$dir/hyprlock-face" "$service"; }; then
  echo "Refusing to overwrite an existing policy at $service" >&2
  exit 1
fi
"$dir/build.sh"
if [[ ! -e "$service" ]]; then
  pkexec /usr/bin/install -o root -g root -m 0644 "$dir/hyprlock-face" "$service"
fi
cmp "$dir/hyprlock-face" "$service"
echo 'Face unlock is ready for the next desktop lock.'
