#!/usr/bin/env bash

set -euo pipefail

DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  echo "Usage: $0 [--tpm-fido-only]"
  echo "  --tpm-fido-only  Update the authenticator without rebuilding the desktop."
  echo "  INSTALL_SYSTEM_CONFIG=0 skips system changes. INSTALL_TPM_FIDO accepts auto, 0 or 1."
}

if (( $# > 1 )); then usage >&2; exit 2; fi
case "${1:-}" in
  ""|--tpm-fido-only) ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac
if (( EUID == 0 )); then
  echo "Run $0 as your desktop user. The system installers use sudo." >&2
  exit 1
fi
source "$DIR/scripts/setup_common.sh"
install_system=0
case "${INSTALL_SYSTEM_CONFIG:-1}" in
  0) ;;
  1) if command -v sudo >/dev/null; then install_system=1; fi ;;
  *) echo "INSTALL_SYSTEM_CONFIG must be 0 or 1" >&2; exit 2 ;;
esac

warn() {
  printf 'Warning: %s\n' "$*" >&2
}

symlink_points_to() {
  [[ -L "$1" && "$(readlink -- "$1")" == "$2" ]]
}

link_path() {
  local src="$1" target="$2" backup

  if [[ ! -e "$src" ]]; then
    warn "skipping $target because $src is missing"
    return 0
  fi
  # A relative link or a parent directory already linked into this checkout
  # can expose the same file. Moving it would replace the source itself.
  if [[ "$target" -ef "$src" ]] || symlink_points_to "$target" "$src"; then
    return 0
  fi
  if [[ -e "$target" || -L "$target" ]]; then
    backup="$target.bak.$(date +%s%N)"
    echo "Backing up $target to $backup"
    mv -Tn -- "$target" "$backup"
  fi
  ln -sT -- "$src" "$target"
}

remove_managed_symlink() {
  if symlink_points_to "$1" "$2"; then
    rm -f -- "$1"
  fi
}

link_binary() {
  local src="$DIR/tools/$1/target/release/$2" target="$HOME/.local/bin/$2"
  if [[ -x "$src" ]]; then
    link_path "$src" "$target"
  else
    remove_managed_symlink "$target" "$src"
    warn "skipping $2 because $src is missing or not executable"
  fi
}

echo "Setting up dotfiles from $DIR"

if [[ "$tpm_fido" == 1 ]]; then
  source "$DIR/scripts/setup_tpm_fido.sh"
  build_tpm_fido
else
  echo "Skipping tpm-fido (disabled or no TPM resource manager)"
fi
if [[ "${1:-}" == --tpm-fido-only ]]; then
  if [[ "$tpm_fido" == 1 ]]; then install_tpm_fido; fi
  exit 0
fi

# Complete every build before changing installed configuration or services.
for tool in bar launcher; do
  if [[ ! -f "$DIR/tools/$tool/Cargo.toml" ]]; then
    git -C "$DIR" submodule update --init --recursive -- "tools/$tool"
  fi
done

for tool in bar launcher vigil-auth kite tv-mode greeter wallpaper-adapter settings; do
  echo "Building $tool (release)"
  cargo build --release --locked --bins \
    --manifest-path "$DIR/tools/$tool/Cargo.toml" \
    --target-dir "$DIR/tools/$tool/target"
done

if [[ "$install_system" == 1 ]]; then
  "$DIR/scripts/build_greeter_handoff.sh"
fi
echo "Building and installing Hyprland gesture plugins"
"$DIR/scripts/install_hyprland_plugins.sh"

echo "Linking desktop configuration"
link_path "$DIR/zshrc" "$HOME/.zshrc"
mkdir -p "$HOME/.config"
for dir in hypr kitty matugen niri nvim shell-greeter greetd tv-mode; do
  link_path "$DIR/$dir" "$HOME/.config/$dir"
done
link_path "$DIR/bar" "$HOME/.config/vigil"

# Preserve Luma preferences and any configured wallpaper integration.
mkdir -p "$HOME/.config/Luma"
link_path "$DIR/Luma/style.css" "$HOME/.config/Luma/style.css"
"$DIR/scripts/configure_luma_wallpapers.sh"
"$DIR/scripts/awww_wallpaper_watcher.sh" --init-theme

# Only retire legacy links that point to this checkout.
for dir in anyrun bspwm cairo-dock dunst eww polybar rofi sxhkd waybar; do
  remove_managed_symlink "$HOME/.config/$dir" "$DIR/$dir"
done
remove_managed_symlink "$HOME/.config/cockpit-bar" "$DIR/bar"

echo "Linking scripts and desktop tools"
mkdir -p "$HOME/.local/bin"
link_path "$DIR/scripts/launch_kitty.sh" "$HOME/.local/bin/kitty"
link_path "$DIR/scripts/preview.sh" "$HOME/.local/bin/preview"
link_binary bar vigil
link_binary vigil-auth vigil-auth
link_binary launcher Luma
link_binary launcher luma-mail-eds
link_binary kite kite-mail
link_binary tv-mode tv-mode
link_binary wallpaper-adapter luma-wallpaper-dotfiles
link_binary settings shell-settings
remove_managed_symlink "$HOME/.local/bin/cockpit-bar" "$DIR/tools/bar/target/release/cockpit-bar"
remove_managed_symlink "$HOME/.local/bin/rofi" "$DIR/scripts/rofi_wrapper.sh"

data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
mkdir -p "$data_home/applications" "$data_home/icons/hicolor/scalable/apps"
for app in kite/data/io.github.robinp7720.Kite settings/data/io.github.robinp7720.ShellSettings; do
  link_path "$DIR/tools/$app.desktop" "$data_home/applications/${app##*/}.desktop"
  link_path "$DIR/tools/$app.svg" "$data_home/icons/hicolor/scalable/apps/${app##*/}.svg"
done

# Link user systemd units
mkdir -p "$HOME/.config/systemd/user"
for unit in "$DIR"/systemd/user/*.service "$DIR"/systemd/user/*.timer; do
  [[ -e "$unit" ]] || continue
  # Installed together with its binary, only on TPM-enabled hosts.
  [[ "${unit##*/}" != tpm-fido.service ]] || continue
  target="$HOME/.config/systemd/user/${unit##*/}"
  if symlink_points_to "$target" /dev/null; then
    warn "leaving masked ${unit##*/} disabled"
    continue
  fi
  link_path "$unit" "$target"
done
remove_managed_symlink \
  "$HOME/.config/systemd/user/cockpit-bar.service" \
  "$DIR/systemd/user/cockpit-bar.service"

if [[ "$tpm_fido" == 1 ]]; then
  install_tpm_fido
fi

if command -v systemctl >/dev/null 2>&1; then
  if ! systemctl --user daemon-reload; then
    warn "systemctl --user daemon-reload failed"
  fi
  # GCR also exports SSH_AUTH_SOCK to the user manager for niri-session.
  if ! systemctl --user enable --now gcr-ssh-agent.socket; then
    warn "failed to enable/start gcr-ssh-agent.socket"
  fi
  if [[ "${AUTO_ENABLE_SPOTIFY_SERVICE:-1}" == "1" ]]; then
    if command -v pactl >/dev/null 2>&1 && command -v spotify >/dev/null 2>&1; then
      if ! systemctl --user enable --now auto-spotify.service; then
        warn "failed to enable/start auto-spotify.service"
      fi
    else
      warn "skipping auto-spotify.service enablement because pactl or spotify is unavailable"
    fi
  fi
fi

# Install the standalone login surface only when system installation is enabled.
if [[ "$install_system" == 1 ]]; then
  sudo bash "$DIR/scripts/install_greeter.sh" "$(id -un)" "${HYPRLAND_PROFILE:-}"
  if ! "$DIR/scripts/awww_wallpaper_watcher.sh" --greeter-only; then
    warn "greeter installed with fallback assets; wallpaper publication failed"
  fi
else
  echo "Skipping system greeter installation (disabled or sudo unavailable)"
fi
