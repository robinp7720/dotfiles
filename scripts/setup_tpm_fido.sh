#!/usr/bin/env bash
# Sourced by setup.sh. Stage both builds before changing a running authenticator.
set -euo pipefail

tpm_source="$DIR/tools/tpm-fido"
tpm_policy="io.github.psanford.tpm-fido.policy"
tpm_system=0

build_tpm_fido() {
  if [[ ! -f "$tpm_source/go.mod" ]]; then
    git -C "$DIR" submodule update --init --recursive -- tools/tpm-fido
  fi
  tpm_stage="$(mktemp -d)"
  trap 'rm -r -- "$tpm_stage"' EXIT
  echo "Building tpm-fido"
  go build -C "$tpm_source" -mod=readonly -trimpath -buildvcs=true -o "$tpm_stage/tpm-fido" .

  if [[ "${INSTALL_SYSTEM_CONFIG:-1}" == 1 ]] && command -v sudo >/dev/null; then
    tpm_system=1
    cp "$DIR/tpm-fido/"{PKGBUILD,99-tpm-fido-support.rules} \
      "$tpm_source/packaging/$tpm_policy" "$tpm_source/LICENSE" "$tpm_stage/"
    (
      cd "$tpm_stage"
      export PKGDEST="$tpm_stage"
      makepkg --clean --noconfirm
      makepkg --packagelist > package-path
    )
  fi
}

install_tpm_fido_support() {
  local policy="/usr/share/polkit-1/actions/$tpm_policy"
  local username groups
  local -a options=(--needed --noconfirm)
  # Adopt the manually installed policy only if it is identical and unowned.
  if [[ -f "$policy" && ! -L "$policy" ]] && cmp -s "$tpm_stage/$tpm_policy" "$policy" &&
      ! pacman -Qo "$policy" >/dev/null 2>&1; then
    options+=(--overwrite "${policy#/}")
  fi
  sudo pacman -U "${options[@]}" "$(<"$tpm_stage/package-path")"

  # Arch's sysusers hooks create tss and uhid. Query the account database so
  # repeated setup in the original login session doesn't add the groups again.
  username="$(id -un)"
  groups=" $(id -nG "$username") "
  if [[ "$groups" != *" tss "* || "$groups" != *" uhid "* ]]; then
    sudo usermod --append --groups tss,uhid "$username"
  fi
}

install_tpm_fido() {
  local unit="$DIR/systemd/user/tpm-fido.service"
  local units="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
  local binary="$tpm_source/tpm-fido"
  local pid reload device
  if [[ "$tpm_system" == 1 ]]; then
    install_tpm_fido_support
  fi
  if ! cmp -s "$tpm_source/packaging/$tpm_policy" "/usr/share/polkit-1/actions/$tpm_policy" ||
      ! command -v pkcheck >/dev/null; then
    warn "Missing or different tpm-fido Polkit policy. Check system setup before enabling the service."
    return 0
  fi

  # Keep the existing inode on identical builds. Replace changed executables
  # atomically so a failed build or a concurrent login cannot see a partial file.
  if [[ ! -x "$binary" || -L "$binary" ]] || ! cmp -s "$tpm_stage/tpm-fido" "$binary"; then
    local next
    next="$(mktemp "$tpm_source/.tpm-fido.XXXXXXXX")"
    install -m755 "$tpm_stage/tpm-fido" "$next"
    mv -T -- "$next" "$binary"
  fi
  mkdir -p "$HOME/.local/bin" "$units"
  link_path "$binary" "$HOME/.local/bin/tpm-fido"
  if symlink_points_to "$units/tpm-fido.service" /dev/null; then
    warn "Leaving masked tpm-fido.service disabled"
    return 0
  fi
  link_path "$unit" "$units/tpm-fido.service"
  # Replace the vendor's default.target.wants link under the same unit name.
  # Local drop-ins remain in effect. Never start a second authenticator.
  systemctl --user --no-reload enable --force "$unit"
  reload="$(systemctl --user show -p NeedDaemonReload --value tpm-fido.service 2>/dev/null || true)"
  if ! systemctl --user daemon-reload; then
    warn "tpm-fido enabled for next login (no user manager available)"
    return 0
  fi
  for device in /dev/tpmrm0 /dev/uhid; do
    if [[ ! -c "$device" || ! -r "$device" || ! -w "$device" ]]; then
      warn "tpm-fido needs read/write access to $device. Check system setup and log out fully or reboot."
      return 0
    fi
  done
  pid="$(systemctl --user show -p MainPID --value tpm-fido.service)"
  if [[ "$reload" == yes || ! "$binary" -ef "/proc/$pid/exe" ]]; then
    systemctl --user restart tpm-fido.service
  fi
  systemctl --user is-active --quiet tpm-fido.service
}
