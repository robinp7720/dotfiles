#!/usr/bin/env bash
# Install the Arch packages used by setup.sh and the Hyprland session.
set -euo pipefail

if ! command -v pacman >/dev/null; then
  echo "This installer requires Arch Linux with pacman." >&2
  exit 1
fi

packages=(
  # Native builds, including the compositor plugins and greeter handoff.
  base-devel git cmake ninja pkgconf lua wayland wayland-protocols
  libinput libdrm pixman pango cairo libxkbcommon systemd libglvnd
  gtk4 gtk4-layer-shell libadwaita openssl evolution evolution-data-server
  gnome-online-accounts qt6-base qt6-declarative mpv

  # Hyprland session, login and desktop services.
  hyprland hypridle hyprlock hyprsunset xorg-xwayland
  xdg-desktop-portal-hyprland xdg-desktop-portal-gtk xdg-utils
  greetd python python-gobject gdk-pixbuf2 adwaita-icon-theme
  networkmanager bluez bluez-utils power-profiles-daemon polkit-gnome
  gnome-keyring gcr-4 openssh kdeconnect pipewire pipewire-pulse wireplumber libpulse

  # Startup applications, shortcuts, theme and shell helpers.
  firefox kitty neovim zsh fzf eza bat ripgrep fd
  jq playerctl brightnessctl libnotify grim slurp wl-clipboard cliphist
  matugen awww capitaine-cursors imagemagick curl socat cantarell-fonts
  ttf-0xproto-nerd ttf-nerd-fonts-symbols noto-fonts-emoji
)

# Avoid replacing an existing rustup installation with Arch's rust package.
if ! command -v cargo >/dev/null || ! command -v rustc >/dev/null; then
  packages+=(rust)
fi

if [[ "${INSTALL_TPM_FIDO:-auto}" == 1 || ( "${INSTALL_TPM_FIDO:-auto}" == auto && -c /dev/tpmrm0 ) ]]; then
  packages+=(polkit tpm2-tss)
  if ! command -v go >/dev/null; then
    packages+=(go)
  fi
fi

omz="$HOME/.oh-my-zsh"
suggestions="${ZSH_CUSTOM:-$omz/custom}/plugins/zsh-autosuggestions"

case "${1:-}" in
  --check)
    pacman -T "${packages[@]}"
    for file in "$omz/oh-my-zsh.sh" "$suggestions/zsh-autosuggestions.plugin.zsh"; do
      if [[ ! -r "$file" ]]; then
        echo "Missing $file" >&2
        exit 1
      fi
    done
    ;;
  "")
    sudo pacman -S --needed "${packages[@]}"
    if [[ ! -e "$omz" ]]; then
      git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git "$omz"
    fi
    if [[ -r "$omz/oh-my-zsh.sh" && ! -e "$suggestions" ]]; then
      git clone --depth 1 https://github.com/zsh-users/zsh-autosuggestions.git "$suggestions"
    fi
    ;;
  *)
    echo "Usage: $0 [--check]" >&2
    exit 2
    ;;
esac
cargo --version
rustc --version
