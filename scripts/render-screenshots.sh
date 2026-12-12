#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/build/screenshot-only/Kota.app"
out="$PWD/build/screenshots"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$out/en" "$out/zh"
cp Info.plist "$app/Contents/"
/usr/bin/ditto Resources "$app/Contents/Resources"
xcrun --sdk macosx swiftc -target arm64-apple-macos26.0 -swift-version 5 -O -D KOTA_SCREENSHOT -o "$app/Contents/MacOS/Kota" Core.swift TokenUsage.swift ExtraProviders.swift ExtraPanel.swift App.swift Launch.swift
"$app/Contents/MacOS/Kota" --render-panel "$out/en" --expanded --english
"$app/Contents/MacOS/Kota" --render-panel "$out/zh" --expanded
echo "$out"
