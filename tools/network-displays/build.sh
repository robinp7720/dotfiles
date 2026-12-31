#!/usr/bin/env bash
# Build the two headless helpers privately. Leave the packaged GUI untouched.
set -euo pipefail

dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
version=0.99.0
archive="gnome-network-displays-$version.tar.gz"
source_file="${XDG_CACHE_HOME:-$HOME/.cache}/paru/clone/gnome-network-displays/$archive"
if [[ ! -f "$source_file" ]]; then
  source_file="$work/$archive"
  curl -fsSL "https://gitlab.gnome.org/GNOME/gnome-network-displays/-/archive/$version/$archive" -o "$source_file"
fi
echo "b6314d25be7589c621b106c1712b00277c9b4d01d4796a78e987f10c0c1d1400  $source_file" | sha256sum --check
tar -xf "$source_file" -C "$work"
source_dir="$work/gnome-network-displays-$version"
patch -d "$source_dir" -p1 < "$dir/session.patch"
patch -d "$source_dir" -p1 < "$dir/monitor.patch"
meson setup "$work/build" "$source_dir" -Dbuild_app=false -Dfirewalld_zone=false --buildtype=release
meson compile -C "$work/build" gnome-network-displays-daemon gnome-network-displays-stream
mkdir -p "$dir/target"
for name in gnome-network-displays-stream gnome-network-displays-daemon; do
  install -m755 "$work/build/src/$name" "$dir/target/$name.new"
  mv -f "$dir/target/$name.new" "$dir/target/$name"
done
