#!/usr/bin/env bash
# Build the small local fork without changing the distribution package.
set -euo pipefail

dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
revision=67fcb792c0ba89ded31d3b0685e4a5723cb7046f
mkdir -p "$dir/target"
work="$(mktemp -d "$dir/target/build.XXXXXXXX")"
trap 'rm -r -- "$work"' EXIT
git clone --quiet --depth 1 --branch v0.9.8 --no-checkout \
  https://github.com/hyprwm/hyprlock.git "$work/src"
git -C "$work/src" checkout --quiet --detach "$revision"
git -C "$work/src" apply "$dir/hyprlock.patch"
cp "$dir"/Face.{cpp,hpp} "$work/src/src/auth/"
cmake -S "$work/src" -B "$work/build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DHYPRLOCK_COMMIT="face-${revision:0:8}" -DHYPRLOCK_VERSION_COMMIT="${revision:0:8}"
cmake --build "$work/build" --parallel "${BUILD_JOBS:-6}" --target hyprlock
"$work/build/hyprlock" --version
mv -fT "$work/build/hyprlock" "$dir/target/hyprlock-face"
