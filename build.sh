#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Kota.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/"
/usr/bin/ditto Resources "$APP/Contents/Resources"
xcrun --sdk macosx swiftc -target arm64-apple-macos26.0 -swift-version 5 -O -o "$APP/Contents/MacOS/Kota" Core.swift TokenUsage.swift ExtraProviders.swift ExtraPanel.swift App.swift Launch.swift
/usr/bin/codesign --force --sign - "$APP"
/usr/bin/codesign --verify --strict "$APP"
"$APP/Contents/MacOS/Kota" --self-test
xcrun --sdk macosx swiftc -swift-version 5 -O -o build/TokenTests Core.swift TokenUsage.swift TokenTests.swift
./build/TokenTests
echo "$PWD/$APP"
