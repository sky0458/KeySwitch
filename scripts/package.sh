#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --arch arm64 --arch x86_64 --product KeySwitch
bin_dir="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
app="dist/KeySwitch.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin_dir/KeySwitch" "$app/Contents/MacOS/KeySwitch"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
lipo "$app/Contents/MacOS/KeySwitch" -verify_arch arm64 x86_64
lipo -archs "$app/Contents/MacOS/KeySwitch"
codesign --force --sign - "$app"
codesign --verify --strict --verbose=2 "$app"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/KeySwitch.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname KeySwitch -srcfolder "$stage" -format UDZO -ov "dist/KeySwitch-$version-universal.dmg"
shasum -a 256 "dist/KeySwitch-$version-universal.dmg" > "dist/KeySwitch-$version-universal.dmg.sha256"
