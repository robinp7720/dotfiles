#!/usr/bin/env bash
# Sourced by build.sh after image, ESP and default checks. Keep the two
# existing preset outputs intact, including their original splash screens.
set -euo pipefail
[[ ${mode:-} == --install && $EUID == 0 && -s $work/keep.sha256 ]]
preset=/etc/mkinitcpio.d/linux.preset
hook=/etc/initcpio/install/angular_handoff
assets=/usr/local/share/odyssey-boot
backup=/var/backups/odyssey-angular
id=arch-odyssey.efi
image=/boot/EFI/Linux/$id
for path in "$hook" "$assets" "$backup" "$image" "$image.tmp" "$preset.angular"; do
  if [[ -e "$path" || -L "$path" ]]; then
    echo "Installation target exists: $path" >&2
    exit 1
  fi
done
if compgen -G '/sys/firmware/efi/efivars/LoaderEntryDefault-*' >/dev/null; then
  echo 'A firmware boot entry override is already present.' >&2
  exit 1
fi
grep -Fxq "PRESETS=('default' 'fallback')" "$preset"
grep -Fxq 'ALL_kver="/boot/vmlinuz-linux"' "$preset"
sed "s/^PRESETS=.*/PRESETS=('default' 'fallback' 'angular')/" "$preset" > "$work/linux.preset"
cat >> "$work/linux.preset" <<'PRESET'

# Rebuild the graphical handoff together with the stock and recovery UKIs.
angular_uki="/boot/EFI/Linux/arch-odyssey.efi"
angular_options="--osrelease /usr/local/share/odyssey-boot/os-release --splash /usr/local/share/odyssey-boot/opening.bmp -A angular_handoff"
PRESET
bash -n "$work/linux.preset"
# Test only the new preset with its output redirected to scratch storage.
sed -e 's/^PRESETS=.*/PRESETS=(angular)/' \
    -e "s|^angular_uki=.*|angular_uki=\"$work/update.efi\"|" \
    -e 's/^angular_options="/angular_options="--nopost /' "$work/linux.preset" > "$work/probe.preset"
grep -Fxq 'PRESETS=(angular)' "$work/probe.preset"
grep -Fxq "angular_uki=\"$work/update.efi\"" "$work/probe.preset"

install -d -m700 "$backup"
cp -p "$preset" "$backup/linux.preset"
cp /boot/loader/loader.conf "$work/keep.sha256" "$backup/"
undo_install() {
  set +e
  echo 'Rolling back the incomplete Angular install.' >&2
  if [[ -f "$work/selecting" ]]; then bootctl set-default ''; fi
  if [[ -f "$work/publishing" ]]; then cp -p "$backup/linux.preset" "$preset"; fi
  for f in "$image" "$image.tmp" "$preset.angular" "$hook"; do
    if [[ -f "$f" ]]; then unlink "$f"; fi
  done
  mv "$backup" "$backup.failed-$(date +%s)"
  rm -rf -- "$assets" "$work"
}
trap undo_install EXIT
install -d -m755 "$assets"
# build.sh uses umask 077. Preserve the staged 0644/0755 file modes explicitly.
install -d -m755 "$assets/theme" "$assets/files"
for dir in theme files; do
  cp --preserve=mode "$work/$dir/"* "$assets/$dir/"
done
install -m644 "$work/"{opening.bmp,os-release,plymouth-start.conf,plymouth-switch-root.conf} "$assets/"
# The installed hook always reads the root-owned snapshot.
sed 's|^  local src ANGULAR_STAGE=.*|  local src ANGULAR_STAGE=/usr/local/share/odyssey-boot|' "$work/hooks/angular_handoff" > "$work/permanent-hook"
install -m644 "$work/permanent-hook" "$hook"
mkinitcpio -n -p "$work/probe.preset"
mkdir "$work/update"
(cd "$work/update"; lsinitcpio -x "$work/update.efi")
systemd-tmpfiles --root="$work/update" --create odyssey.conf
check_greeter_access "$work/update"
objcopy --dump-section .splash="$work/update.bmp" --dump-section .linux="$work/update.kernel" \
  --dump-section .cmdline="$work/update.cmdline" "$work/update.efi" "$work/update-copy.efi"
cmp "$work/update.bmp" "$work/opening.bmp"
cmp "$work/update.kernel" "$kernel"
cmp "$work/update.cmdline" "$work/cmdline"
for path in usr/lib/odyssey usr/share/plymouth/themes/odyssey etc/plymouth usr/lib/tmpfiles.d/odyssey.conf \
  etc/systemd/system/plymouth-{start,switch-root}.service.d usr/lib/systemd/system-generators/systemd-tpm2-generator; do
  diff -qr "$root/$path" "$work/update/$path"
done
test -L "$work/update/init"
test -L "$work/update/usr/lib/systemd/system/sysinit.target.wants/systemd-tpm2-setup-early.service"
test ! -e /var/lib/pacman/db.lck
cmp "$backup/linux.preset" "$preset"
cp "$work/update.efi" "$image.tmp"
cmp "$work/update.efi" "$image.tmp"
mv "$image.tmp" "$image"
sync -f /boot
verify_default arch-linux.efi
grep -Fq "$id" "$work/entries"
install -m644 "$work/linux.preset" "$preset.angular"
touch "$work/publishing"
mv "$preset.angular" "$preset"
cmp "$work/linux.preset" "$preset"
touch "$work/selecting"
bootctl set-default "$id"
verify_default "$id"
sha256sum -c "$work/keep.sha256"
cmp "$work/update.efi" "$image"
sha256sum "$image" "$preset" "$hook" > "$backup/installed.sha256"
trap 'rm -rf -- "$work"' EXIT
grep -E 'title:| id:' "$work/entries"
echo 'Verified persistent Angular default, preset rebuild and unchanged stock and recovery images.'
