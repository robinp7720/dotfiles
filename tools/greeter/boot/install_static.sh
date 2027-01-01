#!/usr/bin/env bash
# Promote the running, tested UKI. Leave the UKI untouched until a kernel update.
set -euo pipefail
export PATH=/usr/bin LC_ALL=C
umask 077
cd /
id=arch-odyssey-static.efi
image=/boot/EFI/Linux/$id
previous=arch-odyssey.efi
preset=/etc/mkinitcpio.d/linux.preset
conf=/boot/loader/loader.conf
assets=/usr/local/share/odyssey-static
hook=/etc/initcpio/install/static_handoff
backup=/var/backups/odyssey-static
[[ $EUID == 0 ]]
mountpoint -q /boot
test ! -e /var/lib/pacman/db.lck
test -s "$image"
grep -Fq ' quiet plymouth.enable=0 ' /proc/cmdline
grep -Fxq "PRESETS=('default' 'fallback' 'angular')" "$preset"
for path in "$assets" "$backup" "$hook" "$preset.static"; do
  [[ ! -e $path && ! -L $path ]] || { echo "Target exists: $path" >&2; exit 1; }
done
check_boot() {
  local status
  status=$(bootctl status --no-pager)
  grep -Fq "Current Entry: $id" <<< "$status"
  grep -Fq "Default Entry: $1" <<< "$status"
  if compgen -G '/sys/firmware/efi/efivars/LoaderEntryOneShot-*' >/dev/null; then
    echo 'Another boot is queued.' >&2
    return 1
  fi
}
check_boot "$previous"
work=$(mktemp -d /var/tmp/odyssey-static.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
sha256sum "$image" "/boot/EFI/Linux/$previous" /boot/EFI/{Linux,Recovery}/arch-linux.efi /etc/kernel/cmdline > "$work/keep.sha256"
# Keep a disk default even if firmware settings are lost.
cp "$conf" "$work/loader.conf"
test "$(grep -Ec '^[[:space:]]*default[[:space:]]' "$work/loader.conf")" = 1
sed -E "s/^default[[:space:]]+arch-linux[.]efi$/default $id/" "$work/loader.conf" > "$work/new.conf"
grep -Fxq "default $id" "$work/new.conf"
mkdir "$work"/{trial,probe}
(cd "$work/trial"; lsinitcpio -x "$image")
files="$work/trial/usr/lib/odyssey"
diff -qr "$files" /run/odyssey
objcopy --dump-section .splash="$work/opening.bmp" --dump-section .linux="$work/kernel" --dump-section .cmdline="$work/args" "$image" "$work/trial.efi"
cmp "$work/kernel" /boot/vmlinuz-linux
test "$(tr -d '\0' < "$work/args" | sed 's/ *$//')" = "$(cat /proc/cmdline)"
sed "s/^PRESETS=.*/PRESETS=('default' 'fallback' 'angular' 'static')/" "$preset" > "$work/linux.preset"
cat >> "$work/linux.preset" <<'PRESET'

# Static wallpaper uses its own command line. Keep splash on the other entries.
static_uki="/boot/EFI/Linux/arch-odyssey-static.efi"
static_options="--cmdline /usr/local/share/odyssey-static/cmdline --osrelease /usr/local/share/odyssey-static/os-release --splash /usr/local/share/odyssey-static/opening.bmp -S plymouth -A static_handoff"
PRESET
bash -n "$work/linux.preset"
sed -e 's/^PRESETS=.*/PRESETS=(static)/' \
    -e "s|^static_uki=.*|static_uki=\"$work/update.efi\"|" \
    -e 's/^static_options="/static_options="--nopost /' "$work/linux.preset" > "$work/probe.preset"
grep -Fxq 'PRESETS=(static)' "$work/probe.preset"
grep -Fxq "static_uki=\"$work/update.efi\"" "$work/probe.preset"
install -d -m700 "$backup"
cp -p "$preset" "$backup/linux.preset"
cp "$work/keep.sha256" "$work/loader.conf" "$backup/"
rollback() {
  set +e
  echo 'Reverting incomplete static setup.' >&2
  if [[ -e "$work/selecting" ]]; then bootctl set-default "$previous"; fi
  if [[ -e "$work/disk-default" ]]; then
    cp "$backup/loader.conf" "$tmp" && mv -f "$tmp" "$conf"
    sync -f /boot
  fi
  if [[ -n ${tmp:-} ]]; then rm -f -- "$tmp"; fi
  if [[ -e "$work/publishing" ]]; then cp -p "$backup/linux.preset" "$preset"; fi
  rm -f -- "$hook" "$preset.static"
  mv "$backup" "$backup.failed-$(date +%s)"
  rm -rf -- "$assets" "$work"
}
trap rollback EXIT
install -d -m755 "$assets" "$assets/files"
cp --preserve=mode "$files/"* "$assets/files/"
install -m644 "$work/opening.bmp" "$assets/opening.bmp"
cat /proc/cmdline > "$assets/cmdline"
sed 's/^PRETTY_NAME=.*/PRETTY_NAME="Arch Linux (Static wallpaper)"/' /etc/os-release > "$assets/os-release"
cat > "$hook" <<'HOOK'
build() {
  local src dir=/usr/local/share/odyssey-static/files
  for src in "$dir"/*; do
    add_file "$src" "/usr/lib/odyssey/${src##*/}"
  done
  add_file "$dir/odyssey.conf" /usr/lib/tmpfiles.d/odyssey.conf 644
}
HOOK
chmod 644 "$hook" "$assets/os-release" "$assets/cmdline"
mkinitcpio -n -p "$work/probe.preset"
root="$work/probe"
(cd "$root"; lsinitcpio -x "$work/update.efi")
objcopy --dump-section .splash="$work/rebuilt.bmp" --dump-section .linux="$work/rebuilt.kernel" --dump-section .cmdline="$work/rebuilt.args" "$work/update.efi" "$work/check.efi"
cmp "$work/kernel" "$work/rebuilt.kernel"
cmp "$work/opening.bmp" "$work/rebuilt.bmp"
cmp "$work/args" "$work/rebuilt.args"
test -L "$root/init"
test -L "$root/usr/lib/systemd/system/sysinit.target.wants/systemd-tpm2-setup-early.service"
test ! -e "$root/usr/bin/plymouthd"
test ! -e "$root/usr/lib/systemd/system/plymouth-start.service"
systemd-tmpfiles --root="$root" --create odyssey.conf
diff -qr "$files" "$root/run/odyssey"
(cd "$files"; stat -c '%a %u %g %n' -- *) > "$work/modes"
(cd "$root/run/odyssey"; stat -c '%a %u %g %n' -- *) | diff -u "$work/modes" -
(
  cd "$root/run"
  setpriv --reuid=greeter --regid=greeter --init-groups /usr/bin/bash -ec '
    for f in start.sh launch.sh shell-greeter; do test -x odyssey/$f; done
    for f in start.sh launch.sh libaquamarine.so.15 system.sha256 greeter.lua greeter.toml hyprland.desktop background.png; do test -r odyssey/$f; done
    odyssey/shell-greeter --check-config --config odyssey/greeter.toml
  '
)
SYSTEMD_UNIT_PATH="$root/run/systemd/system:" systemd-analyze verify --man=no greetd.service odyssey-finish.service graphical.target
cmp "$backup/linux.preset" "$preset"
test ! -e /var/lib/pacman/db.lck
check_boot "$previous"
install -m644 "$work/linux.preset" "$preset.static"
touch "$work/publishing"
mv "$preset.static" "$preset"
cmp "$work/linux.preset" "$preset"
cmp "$backup/loader.conf" "$conf"
tmp=$(mktemp /boot/loader/.static.XXXXXXXX)
cp "$work/new.conf" "$tmp"
cmp "$work/new.conf" "$tmp"
touch "$work/disk-default"
mv -f "$tmp" "$conf"
sync -f /boot
cmp "$work/new.conf" "$conf"
touch "$work/selecting"
bootctl set-default "$id"
check_boot "$id"
sha256sum -c "$work/keep.sha256"
sha256sum "$conf" "$preset" "$hook" "$assets/"{cmdline,opening.bmp,os-release} "$assets/files/"* > "$backup/installed.sha256"
trap 'rm -rf -- "$work"' EXIT
echo 'Verified static default, preset rebuild, greeter access, unchanged Angular and recovery images.'
