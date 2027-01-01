# Sourced by build.sh for a single boot. All service changes live in the initrd's /run.
prepare_static() {
  install -m644 "$theme/background.png" "$work/files/background.png"
  magick "$work/files/background.png" -alpha off -type TrueColor -depth 8 -compress none "BMP3:$work/opening.bmp"
  sed 's/ splash$/ plymouth.enable=0 systemd.show_status=false rd.systemd.show_status=false loglevel=3/' /etc/kernel/cmdline > "$work/boot.args"
  grep -Fq ' quiet plymouth.enable=0 ' "$work/boot.args"
  sed 's/^PRETTY_NAME=.*/PRETTY_NAME="Arch Linux (Static wallpaper trial)"/' /etc/os-release > "$work/os-release"

  # Retain the login bind mounts and desktop observer independently of Plymouth.
  install -m644 "$here/trial/greetd.conf" "$work/files/"
  cat > "$work/files/odyssey-finish.service" <<'UNIT'
[Unit]
Description=Observe the static wallpaper login and prepare the desktop handoff
After=greetd.service

[Service]
Type=simple
ExecStart=/usr/bin/bash /run/odyssey/handoff.sh static
TimeoutStopSec=3s
UNIT
  printf '%s\n' '[Unit]' 'ConditionKernelCommandLine=!plymouth.enable=0' > "$work/files/skip.conf"
  chmod 644 "$work/files/"{skip.conf,odyssey-finish.service}
  local unit
  {
    echo 'C /run/odyssey 0755 0 0 - /usr/lib/odyssey'
    echo 'C /run/systemd/system/greetd.service.d/90-odyssey-trial.conf 0644 0 0 - /usr/lib/odyssey/greetd.conf'
    echo 'C /run/systemd/system/odyssey-finish.service 0644 0 0 - /usr/lib/odyssey/odyssey-finish.service'
    for unit in "${units[@]:1}"; do
      echo "C /run/systemd/system/$unit.d/90-odyssey-trial.conf 0644 0 0 - /usr/lib/odyssey/skip.conf"
    done
  } > "$work/files/odyssey.conf"
  cat > "$work/hooks/static_handoff" <<'HOOK'
build() {
  local src
  for src in "$ANGULAR_STAGE"/files/*; do
    add_file "$src" "/usr/lib/odyssey/${src##*/}"
  done
  add_file "$ANGULAR_STAGE/files/odyssey.conf" /usr/lib/tmpfiles.d/odyssey.conf 644
}
HOOK
}

verify_static() {
  local unit
  for unit in "${units[@]:1}"; do
    cmp "$work/files/skip.conf" "$root/run/systemd/system/$unit.d/90-odyssey-trial.conf"
  done
  test ! -e "$root/usr/bin/plymouthd"
  test ! -e "$root/usr/bin/plymouth"
  test ! -e "$root/usr/lib/systemd/system/plymouth-start.service"
  cmp "$theme/background.png" "$root/run/odyssey/background.png"
  grep -Fxq 'ExecStart=/usr/bin/bash /run/odyssey/handoff.sh static' "$root/run/systemd/system/odyssey-finish.service"
  systemd-analyze verify --root="$root" --man=no initrd-switch-root.target
}
