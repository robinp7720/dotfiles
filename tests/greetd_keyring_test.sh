#!/usr/bin/env bash
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
pam="$work/greetd"
installer="$root/scripts/install_greetd_keyring.sh"
cat > "$work/original" <<'PAM'
#%PAM-1.0
auth       required     pam_securetty.so
auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
session    include      system-local-login
# Keep local customizations.
session    optional     pam_umask.so
PAM
cp "$work/original" "$pam"
chmod 640 "$pam"
"$installer" "$pam" "$work/first"
cmp "$work/original" "$work/first/etc/pam.d/greetd"
[[ "$(stat -c %a "$pam")" == 640 ]]
cp "$work/original" "$work/expected"
cat >> "$work/expected" <<'PAM'
auth       optional     pam_gnome_keyring.so
session    optional     pam_gnome_keyring.so auto_start
PAM
cmp "$work/expected" "$pam"
"$installer" "$pam" "$work/repeat"
cmp "$work/expected" "$pam"
[[ ! -e "$work/repeat" ]]

# Complete a partial installation without duplicating an existing rule.
sed -i '$d' "$pam"
"$installer" "$pam" "$work/partial"
cmp "$work/expected" "$pam"

# Do not replace custom stacks or follow symlinks.
reject_stack() {
  cp "$pam" "$work/before"
  if "$installer" "$pam" "$work/rejected" 2>/dev/null; then
    echo "Unexpectedly accepted a custom PAM configuration" >&2
    exit 1
  fi
  cmp "$work/before" "$pam"
  [[ ! -e "$work/rejected" ]]
}
sed -i 's/auto_start/only_if=login/' "$pam"
reject_stack
sed 's/system-local-login/custom-login/' "$work/original" > "$pam"
reject_stack
ln -sf "$work/original" "$pam"
reject_stack
[[ -L "$pam" ]]
grep -Fq '"$ROOT/scripts/install_greetd_keyring.sh" /etc/pam.d/greetd "$backup"' "$root/scripts/install_greeter.sh"
echo "Verified greetd keyring hooks, backup, repeat installation and custom PAM protection."
