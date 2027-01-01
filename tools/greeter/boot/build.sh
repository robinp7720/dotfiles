#!/usr/bin/env bash
# --stage-static queues a single boot without Plymouth. Only Angular supports --install.
set -euo pipefail
export PATH=/usr/bin LC_ALL=C
umask 077
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
theme=$(realpath "${1:?pass output of prepare.sh}")
mode=${2:---check}
case "$mode" in
  --check) ;;
  --stage|--stage-static|--install) [[ $EUID = 0 ]] || exit 1 ;;
  *) exit 2 ;;
esac
cd /
work=$(mktemp -d /tmp/odyssey-angular.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
k=$(uname -r)
kernel=/usr/lib/modules/$k/vmlinuz
test -r "$kernel"
test "$(id -u greeter)" = 965
test -s /usr/share/hypr/wall0.png
test -x /usr/local/bin/shell-greeter
test -x /usr/local/libexec/shell-greeter-compositor
test -s /etc/systemd/system/odyssey-plymouth-handoff.service
test -f /etc/systemd/system/greetd.service.d/60-odyssey-handoff.conf
backend="$here/../target/boot-handoff"
(cd "$backend" && sha256sum --check --status build.sha256 && sha256sum --check --status system.sha256)
test ! -e /var/lib/pacman/db.lck
cmp /proc/cmdline /etc/kernel/cmdline
mkdir "$work/hooks" "$work/files" "$work/theme"
units=(greetd.service odyssey-plymouth-handoff.service plymouth-quit.service plymouth-quit-wait.service)
hooks=(-A angular_handoff)
id=arch-odyssey-opening.efi
if [[ $mode == --stage-static ]]; then
  id=arch-odyssey-static.efi
  units+=(plymouth-read-write.service plymouth-start.service)
  hooks=(-S plymouth -A static_handoff)
  source "$here/static.sh"
  prepare_static
else
  cp /etc/kernel/cmdline "$work/boot.args"
  install -m644 "$theme/opening.bmp" "$work/opening.bmp"
  for file in background.png plymouth.png progress-{0..29}.png odyssey.{plymouth,script} LICENSE; do
    test -s "$theme/$file"
    install -m644 "$theme/$file" "$work/theme/"
  done
  sed -i 's|/usr/share/plymouth/themes/odyssey|/run/plymouth/themes/odyssey|g' "$work/theme/odyssey.plymouth"
  for file in plymouth-start plymouth-switch-root; do
    install -m644 "$here/trial/$file.conf" "$work/$file.conf"
  done
  for file in greetd.conf park.conf skip.conf odyssey-finish.service odyssey.conf; do
    install -m644 "$here/trial/$file" "$work/files/"
  done
  sed 's/^PRETTY_NAME=.*/PRETTY_NAME="Arch Linux (Angular)"/' /etc/os-release > "$work/os-release"
  cat > "$work/hooks/angular_handoff" <<'HOOK'
build() {
  local src ANGULAR_STAGE="${ANGULAR_STAGE:-/usr/local/share/odyssey-boot}"
  add_binary /usr/lib/plymouth/script.so
  for src in plymouth-start plymouth-switch-root; do
    add_file "$ANGULAR_STAGE/$src.conf" "/etc/systemd/system/$src.service.d/90-odyssey.conf" 644
  done
  # The host and the stock initramfs retain the user's chosen distribution theme.
  # Start on the firmware framebuffer while xe initializes. Keep Plymouth's
  # normal fallback for firmware modes it cannot use.
  sed -i -e '/^[[:space:]]*\(UseSimpledrm\|UseSimpledrmNoLuks\|ShowDelay\)[[:space:]]*=/d' \
    -e 's/^Theme=.*/Theme=odyssey\nUseSimpledrm=1\nShowDelay=0/' "$BUILDROOT/etc/plymouth/plymouthd.conf"
  for src in "$ANGULAR_STAGE"/theme/*; do
    add_file "$src" "/usr/share/plymouth/themes/odyssey/${src##*/}" 644
  done
  for src in "$ANGULAR_STAGE"/files/*; do
    add_file "$src" "/usr/lib/odyssey/${src##*/}"
  done
  add_file "$ANGULAR_STAGE/files/odyssey.conf" /usr/lib/tmpfiles.d/odyssey.conf 644
}
HOOK
fi
install -m644 "$here/trial/greeter.lua" "$work/files/"
python -I -S - "$work/opening.bmp" <<'PYTHON'
import struct, sys
from pathlib import Path
bmp = Path(sys.argv[1]).read_bytes()
assert bmp[:2] == b'BM' and len(bmp) == 54 + 2880 * 1800 * 3
assert struct.unpack_from('<IIIIHHI', bmp, 10) == (54, 40, 2880, 1800, 1, 24, 0)
assert struct.unpack_from('<HH', Path('/sys/kernel/boot_params/data').read_bytes(), 18) == (2880, 1800)
PYTHON
test "$(gzip -dc "$theme/console.bgra.gz" | wc -c)" -eq $((2880 * 1800 * 4))
install -m644 "$theme/console.bgra.gz" "$here/trial/observe.py" "$backend/system.sha256" "$work/files/"
install -m755 "$backend/libaquamarine.so.15" "$here"/trial/{handoff,start,launch}.sh "$here/../target/release/shell-greeter" "$work/files/"
sed 's|/usr/local/libexec/shell-greeter-compositor|/run/odyssey/start.sh|' /etc/greetd/config.toml > "$work/files/greetd.toml"
sed 's|^wallpaper = .*|wallpaper = "/run/odyssey/background.png"|' /etc/shell-greeter/config.toml > "$work/files/greeter.toml"
# The last trial's private mounts may still be visible while preparing this one.
sed -e 's|^Exec=/usr/bin/systemd-cat|Exec=/usr/bin/env SHELL_TRANSITION_WALLPAPER=/run/odyssey/background.png /usr/bin/systemd-cat|' \
  -e 's| -- .*/usr/bin/start-hyprland$| -- /run/odyssey/launch.sh desktop|' \
  /etc/shell-greeter/wayland-sessions/hyprland.desktop > "$work/files/hyprland.desktop"
chmod 644 "$work/files/"{greeter.toml,*.desktop}
grep -Fq '/run/odyssey/start.sh' "$work/files/greetd.toml"
grep -Fq 'wallpaper = "/run/odyssey/background.png"' "$work/files/greeter.toml"
grep -Fxq 'Exec=/usr/bin/env SHELL_TRANSITION_WALLPAPER=/run/odyssey/background.png /usr/bin/systemd-cat --identifier=odyssey-hyprland --level-prefix=no -- /run/odyssey/launch.sh desktop' "$work/files/hyprland.desktop"
ANGULAR_STAGE="$work" MKINITCPIO_INSTALL="$work/hooks:/etc/initcpio/install:/usr/lib/initcpio/install" \
  mkinitcpio -n --nopost -k "$k" --kernelimage "$kernel" --cmdline "$work/boot.args" \
  --osrelease "$work/os-release" --splash "$work/opening.bmp" \
  "${hooks[@]}" -U "$work/test.efi"
root="$work/root"
mkdir "$root"
(cd "$root"; lsinitcpio -x "$work/test.efi")
objcopy --dump-section .splash="$work/packed.bmp" --dump-section .cmdline="$work/cmdline" --dump-section .linux="$work/kernel" "$work/test.efi" "$work/check.efi"
cmp "$work/kernel" "$kernel"
cmp "$work/packed.bmp" "$work/opening.bmp"
test "$(tr -d '\0' < "$work/cmdline" | sed 's/ *$//')" = "$(cat "$work/boot.args")"
test -L "$root/init"
for mod in nvme xe; do test -n "$(find "$root/usr/lib/modules" -name "$mod.ko*" -print -quit)"; done
test "$(modinfo -F filename btrfs)" = '(builtin)'
for f in /usr/lib/systemd/system-generators/systemd-tpm2-generator /usr/lib/systemd/system/tpm2.target /etc/vconsole.conf /usr/lib/nvpcr/*.nvpcr; do
  cmp "$root$f" "$f"
done
test -L "$root/usr/lib/systemd/system/sysinit.target.wants/systemd-tpm2-setup-early.service"
diff -qr "$work/files" "$root/usr/lib/odyssey"
if [[ $mode != --stage-static ]]; then
  cmp /usr/lib/plymouth/script.so "$root/usr/lib/plymouth/script.so"
  for setting in Theme=odyssey UseSimpledrm=1 ShowDelay=0; do
    grep -Fxq "$setting" "$root/etc/plymouth/plymouthd.conf"
  done
  cmp /usr/lib/plymouth/renderers/drm.so "$root/usr/lib/plymouth/renderers/drm.so"
  grep -Fq 'Plymouth.SetDisplayHotplugFunction' "$work/theme/odyssey.script"
  diff -qr "$work/theme" "$root/usr/share/plymouth/themes/odyssey"
  test -x "$root/usr/bin/busybox"
  for unit in plymouth-start plymouth-switch-root; do
    cmp "$work/$unit.conf" "$root/etc/systemd/system/$unit.service.d/90-odyssey.conf"
  done
  # Plymouth also prints file tracing to its default VT. Check the packed image.
  if tr -d '\0' < "$work/cmdline" | grep -Eq '(^|[[:space:]])plymouth[.]debug([=[:space:]]|$)' ||
     grep -Eq '^[[:space:]]*ExecStart[^=]*=.*--debug([=[:space:]-]|$)' \
       "$root/usr/lib/systemd/system/plymouth-start.service" \
       "$root/etc/systemd/system/plymouth-start.service.d/"*.conf; then
    echo 'Refusing to queue a splash with console tracing enabled.' >&2
    exit 1
  fi
  # Exercise the exact copy commands in the extracted initrd before loading the theme.
  (
    cd "$root"
    usr/bin/busybox mkdir -p run/plymouth/themes
    usr/bin/busybox cp -R usr/share/plymouth/themes/odyssey run/plymouth/themes/
    diff -qr "$work/theme" run/plymouth/themes/odyssey
    grep -Fxq 'ImageDir=/run/plymouth/themes/odyssey' run/plymouth/themes/odyssey/odyssey.plymouth
    grep -Fxq 'ScriptFile=/run/plymouth/themes/odyssey/odyssey.script' run/plymouth/themes/odyssey/odyssey.plymouth
  )
  systemd-analyze verify --root="$root" --man=no plymouth-start.service plymouth-switch-root.service initrd-switch-root.target
fi
# Simulate the initrd -> /run transfer and verify the actual unit graph.
if [[ $EUID != 0 ]]; then
  sed -i 's/ 0 0 - / - - - /' "$root/usr/lib/tmpfiles.d/odyssey.conf"
fi
systemd-tmpfiles --root="$root" --create odyssey.conf
if [[ $mode == --stage-static ]]; then
  verify_static
else
  cmp "$root/run/odyssey/background.png" "$work/theme/background.png"
fi
for f in shell-greeter start.sh launch.sh handoff.sh; do test -x "$root/run/odyssey/$f"; done
for unit in "${units[@]}"; do
  test -s "$root/run/systemd/system/$unit.d/90-odyssey-trial.conf"
done
SYSTEMD_UNIT_PATH="$root/run/systemd/system:" systemd-analyze verify --man=no "${units[@]}" odyssey-finish.service graphical.target
echo 'Verified boot components, theme, temporary runtime files and systemd ordering.'
du -h "$work/test.efi"
if [[ $mode == --check ]]; then exit 0; fi

# Run against each extracted image, including the final preset rebuild. A byte
# comparison alone misses changes in file access caused by a restrictive umask.
check_greeter_access() (
  cd "$1/run"
  setpriv --reuid=greeter --regid=greeter --init-groups /usr/bin/bash -ec '
    for f in start.sh launch.sh shell-greeter; do test -x "odyssey/$f"; done
    for f in start.sh launch.sh libaquamarine.so.15 system.sha256 greeter.lua greeter.toml hyprland.desktop background.png; do
      test -r "odyssey/$f"
    done
    odyssey/shell-greeter --check-config --config odyssey/greeter.toml
  '
)
check_greeter_access "$root"
# Only read layout metadata on the live machine. The trial paints at the greeter.
python -I -S "$root/run/odyssey/observe.py" --check-console
mountpoint -q /boot
cmp "$kernel" /boot/vmlinuz-linux
grep -Exq 'default[[:space:]]+arch-linux\.efi' /boot/loader/loader.conf
sha256sum /boot/loader/loader.conf /boot/EFI/{Linux,Recovery}/arch-linux.efi > "$work/keep.sha256"
image=/boot/EFI/Linux/$id
verify_default() {
  bootctl list --no-pager > "$work/entries" || return 1
  awk '/title:/ {d=($0 ~ /\(default\)/)} $1=="id:" && d && $2==want {ok=1} END{exit !ok}' want="$1" "$work/entries"
}
test ! -e "$image"
test ! -e "$image.tmp"
test "$(df -B1 --output=avail /boot | tail -1)" -gt "$(($(stat -c %s "$work/test.efi") + 67108864))"
if compgen -G '/sys/firmware/efi/efivars/LoaderEntryOneShot-*' >/dev/null; then
  echo 'An existing one-shot boot is pending. Leaving it unchanged.' >&2
  exit 1
fi
baseline=arch-linux.efi
if [[ $mode == --stage* ]] && verify_default arch-odyssey.efi; then
  baseline=arch-odyssey.efi
  sha256sum "/boot/EFI/Linux/$baseline" >> "$work/keep.sha256"
fi
verify_default "$baseline"
if [[ $mode == --install ]]; then
  source "$here/install.sh"
  exit 0
fi
rollback() {
  set +e
  echo 'Withdrawing the unverified trial entry.' >&2
  if [[ -e "$work/selected" ]]; then bootctl set-oneshot ''; fi
  for f in "$image.tmp" "$image"; do
    if [[ -f "$f" ]]; then unlink "$f"; fi
  done
  rm -rf -- "$work"
}
trap rollback EXIT
cp "$work/test.efi" "$image.tmp"
cmp "$work/test.efi" "$image.tmp"
mv "$image.tmp" "$image"
sync -f /boot
verify_default "$baseline"
grep -Fq "$id" "$work/entries"
touch "$work/selected"
bootctl set-oneshot "$id"
verify_default "$id"
sha256sum -c "$work/keep.sha256"
cmp "$work/test.efi" "$image"
trap 'rm -rf -- "$work"' EXIT
grep -E 'title:| id:' "$work/entries"
echo "Verified one-shot selection. The persistent default remains $baseline."
