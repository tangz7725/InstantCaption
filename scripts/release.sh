#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${TARGET_ARCH:-$(uname -m)}" == arm64 ]] || { echo "This release script is arm64 only" >&2; exit 1; }
version=${1:-0.1.0-beta.1}
base=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ && "${version%%-*}" == "$base" ]] || { echo "Check version in Info.plist"; exit 1; }
mkdir -p dist .build
stage=$(mktemp -d .build/release.XXXXXX)
app="$stage/即时字幕.app"
name="InstantCaption-$version-arm64.dmg"
bash scripts/fetch.sh
bash scripts/unit.sh
OUTPUT="$app" SWIFT_FLAGS="" bash scripts/build.sh
test -z "$(find "$app" -iname '*.gguf' -print -quit)"
ln -s /Applications "$stage/Applications"
hdiutil create -srcfolder "$stage" -volname InstantCaption -format UDZO -fs HFS+ "$stage.dmg"
hdiutil verify "$stage.dmg"
test "$(stat -f %z "$stage.dmg")" -lt 2147483648
mv "$stage.dmg" "dist/$name"
(cd dist && shasum -a 256 "$name" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
