#!/usr/bin/env bash
# Build a private sender for Vigil, leaving the packaged CLI untouched.
set -euo pipefail

dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
version=0.7.0
archive="$work/doubletake.tar.gz"
curl -fsSL "https://codeload.github.com/omarroth/doubletake/tar.gz/refs/tags/v$version" -o "$archive"
echo "70d98c7ee0f5a57351dd2207fc76db27a89db159dbb34f5ab337b4788409382d  $archive" | sha256sum --check
tar -xzf "$archive" -C "$work"
cd "$work/doubletake-$version"
patch -p1 < "$dir/macbook-air.patch"
patch -p1 < "$dir/monitor.patch"
go test -tags fdk_aac ./internal/airplay -run 'TestMacBookAirTiming|TestReceiverCompatibility|TestSetupMirrorNoAudio'
make doubletake VERSION="v$version-vigil" COMMIT=3c768321b21e
mkdir -p "$dir/target"
install -m755 bin/doubletake "$dir/target/vigil-doubletake.new"
mv -f "$dir/target/vigil-doubletake.new" "$dir/target/vigil-doubletake"
