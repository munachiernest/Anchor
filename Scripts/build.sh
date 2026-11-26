#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-release}"
swift build -c "$config"
bin="$(swift build -c "$config" --show-bin-path)"
bundle="build/Anchor.app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
cp "$bin/Anchor" "$bin/AnchorGuard" "$bundle/MacOS/"
notice="$bundle/Helpers/AnchorNotice.app"
mkdir -p "$notice/Contents/MacOS"
cp "$bin/AnchorNotice" "$notice/Contents/MacOS/"
cp Scripts/Notice-Info.plist "$notice/Contents/Info.plist"
mkdir -p "$bundle/Resources/Anchor Pages"
cp 'Browser/Anchor Pages/'{manifest.json,notices.js} "$bundle/Resources/Anchor Pages/"
cp Art/Monitor.png "$bundle/Resources/"
cp Info.plist "$bundle/"
swift Scripts/icon.swift Art/Monitor.png build/Anchor.iconset
iconutil -c icns build/Anchor.iconset -o "$bundle/Resources/Anchor.icns"
codesign --force --sign - "$bundle/MacOS/AnchorGuard"
codesign --force --sign - "$notice"
codesign --force --sign - build/Anchor.app
codesign --verify --deep --strict build/Anchor.app
