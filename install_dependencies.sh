#!/usr/bin/env bash
# Install the Arch packages used by setup.sh and the Hyprland session.
set -euo pipefail

usage() {
  echo "Usage: $0 [--check]"
  echo "  --check  List missing dependencies without installing or cloning anything."
}

if (( $# > 1 )); then usage >&2; exit 2; fi
case "${1:-}" in
  ""|--check) ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac
if ! command -v pacman >/dev/null || ! command -v makepkg >/dev/null; then
  echo "This installer requires Arch Linux with pacman and makepkg." >&2
  exit 1
fi

DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/scripts/setup_common.sh"
# The local recipe is the single list used for both checking and packaging.
source "$DIR/arch/PKGBUILD"

omz="$HOME/.oh-my-zsh"
custom="${ZSH_CUSTOM:-$omz/custom}/plugins/zsh-autosuggestions/zsh-autosuggestions.plugin.zsh"
packaged=/usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh

# These depend on hardware or on tools already managed outside pacman.
extras=()
if ! command -v cargo >/dev/null || ! command -v rustc >/dev/null; then
  extras+=(rust)
fi
if [[ ! -r "$custom" ]]; then
  extras+=(zsh-autosuggestions)
fi
if [[ "$tpm_fido" == 1 ]]; then
  extras+=(polkit tpm2-tss)
  if ! command -v go >/dev/null; then extras+=(go); fi
fi

missing_packages() {
  # A deptest returns 127 for unmet dependencies. Other errors are fatal.
  pacman -T "$@" || [[ $? == 127 ]]
}

install_packages() (
  # makepkg itself needs tools from base-devel, including fakeroot.
  missing="$(missing_packages base-devel "${extras[@]}")"
  if [[ -n "$missing" ]]; then
    mapfile -t packages <<< "$missing"
    sudo pacman -S --needed "${packages[@]}"
  fi
  missing="$(missing_packages "$pkgname>=$pkgver-$pkgrel")"
  if [[ -z "$missing" ]]; then
    return 0
  fi
  stage="$(mktemp -d)"
  trap 'rm -rf -- "$stage"' EXIT
  cp "$DIR/arch/PKGBUILD" "$stage/"
  makepkg_in_stage "$stage" --syncdeps --install --needed --clean
)

if [[ "${1:-}" != --check ]]; then
  if (( EUID == 0 )); then
    echo "Run $0 as your desktop user. Only pacman needs elevated privileges." >&2
    exit 1
  fi
  if [[ ( -e "$omz" || -L "$omz" ) && ! -r "$omz/oh-my-zsh.sh" ]]; then
    echo "Incomplete Oh My Zsh installation at $omz. Leaving it unchanged." >&2
    exit 1
  fi
  install_packages
  if [[ ! -e "$omz" ]]; then
    git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git "$omz"
  fi
fi

# Report all problems in one pass, even when pacman -T finds missing packages.
status=0
pacman -T "${depends[@]}" "${extras[@]}" || status=$?
if [[ ! -r "$omz/oh-my-zsh.sh" ]]; then
  echo "Missing $omz/oh-my-zsh.sh" >&2
  status=1
fi
if [[ ! -r "$custom" && ! -r "$packaged" ]]; then
  echo "Missing Zsh autosuggestions in $custom or $packaged" >&2
  status=1
fi
cargo --version || status=1
rustc --version || status=1
if [[ "$tpm_fido" == 1 ]]; then go version || status=1; fi
exit "$status"
