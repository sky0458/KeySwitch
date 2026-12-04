#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
dmg="dist/KeySwitch-$version-universal.dmg"
shasum -a 256 -c "$dmg.sha256"
hdiutil verify "$dmg"
mount="$(mktemp -d)"
cleanup() { hdiutil detach "$mount" >/dev/null 2>&1 || true; rmdir "$mount" 2>/dev/null || true; }
trap cleanup EXIT
hdiutil attach "$dmg" -readonly -nobrowse -mountpoint "$mount"
app="$mount/KeySwitch.app"
plutil -lint "$app/Contents/Info.plist"
codesign --verify --strict --verbose=2 "$app"
lipo "$app/Contents/MacOS/KeySwitch" -verify_arch arm64 x86_64
test -L "$mount/Applications"
