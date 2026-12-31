#!/usr/bin/env bash
# Explicit opt-in for the enrolled laptop. Build unprivileged, install via pacman.
set -euo pipefail

dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../scripts/setup_common.sh
source "$dir/../../scripts/setup_common.sh"
service=/etc/pam.d/polkit-1
mask=/etc/systemd/system/polkit-agent-helper@.service.d/10-howdy.conf
camera="$(awk -F'[= ]' '/^DeviceAllow=/{print $2}' "$dir/howdy/50-vigil-howdy.conf")"
if [[ "$(id -un)" != robin || ! -s /etc/howdy/models/robin.dat ||
      ! -f /usr/lib/security/pam_howdy.so || ! -c "$camera" ]] ||
  ! grep -Fxq "device_path = $camera" /etc/howdy/config.ini ||
  ! grep -Eq '^workaround[[:space:]]*=[[:space:]]*off[[:space:]]*$' /etc/howdy/config.ini; then
  echo 'Requires the enrolled robin account, configured IR camera and Howdy with workaround = off.' >&2
  exit 1
fi
if [[ "$(readlink "$mask" || true)" != /dev/null ]]; then
  echo 'Expected the laptop mask on the vendor 10-howdy.conf. Review Polkit camera access first.' >&2
  exit 1
fi
if ! diff -B -w <(tail -n 4 "$dir/howdy/polkit-1") <(grep -Ev '^#|^[[:space:]]*$' /usr/lib/pam.d/polkit-1); then
  echo 'The vendor Polkit PAM policy has changed. Review it before installing.' >&2
  exit 1
fi
if [[ -L "$service" ]] || { [[ -e "$service" ]] &&
  { ! cmp -s "$dir/howdy/polkit-1" "$service" ||
    [[ "$(pacman -Qqo "$service" || true)" != vigil-auth-howdy ]]; }; }; then
  echo "Refusing to overwrite an existing policy at $service" >&2
  exit 1
fi

stage="$(mktemp -d)"
trap 'rm -r -- "$stage"' EXIT
cp "$dir/howdy/"{PKGBUILD,pam_vigil_choice.c,polkit-1,50-vigil-howdy.conf} "$stage/"
makepkg_in_stage "$stage" --clean
package="$(makepkg_in_stage "$stage" --packagelist)"
[[ -f "$package" ]]
pkexec /usr/bin/pacman -U --needed --noconfirm "$package"
cmp "$dir/howdy/polkit-1" "$service"
echo 'Polkit will offer Howdy on the next authentication request.'
