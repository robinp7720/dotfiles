#!/usr/bin/env bash
# Add optional keyring support to the packaged Arch greetd stack in place.
set -euo pipefail

pam="${1:?expected path to greetd PAM file}"
backup="${2:?expected backup directory}/etc/pam.d"
if [[ ! -f "$pam" || -L "$pam" ]]; then
  printf 'Expected a regular greetd PAM file at %s\n' "$pam" >&2
  exit 1
fi

staged="$(mktemp "${pam}.XXXXXX")"
trap 'rm -f -- "$staged"' EXIT
cp --preserve=mode,ownership "$pam" "$staged"
# PAM evaluates each type separately. Append missing hooks after all login
# rules so the password and pam_systemd runtime directory are available.
awk '
  { print }
  $2 == "include" && $3 == "system-local-login" { login[$1] = NR }
  $1 ~ /^-?(auth|session)$/ && $0 ~ /pam_gnome_keyring[.]so/ {
    sub(/^-/, "", $1)
    if (!login[$1] || $2 != "optional" || $3 != "pam_gnome_keyring.so" ||
        ($1 == "session" && $4 != "auto_start") || seen[$1]++) invalid = 1
  }
  END {
    if (invalid || !login["auth"] || !login["session"]) {
      print "Unexpected greetd PAM stack. Review keyring integration manually." > "/dev/stderr"
      exit 1
    }
    if (!seen["auth"]) print "auth       optional     pam_gnome_keyring.so"
    if (!seen["session"]) print "session    optional     pam_gnome_keyring.so auto_start"
  }
' "$pam" > "$staged"

if ! cmp -s "$pam" "$staged"; then
  install -d -m 700 "$backup"
  cp -a "$pam" "$backup/greetd"
  mv -f "$staged" "$pam"
fi
