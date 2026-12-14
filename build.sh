#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="${BUILD_DIR:-build}/FocusBar.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
minimum=$(plutil -extract LSMinimumSystemVersion raw Info.plist)
swiftc -target "$(uname -m)-apple-macosx$minimum" -swift-version 5 -O -warnings-as-errors main.swift -o "$app/Contents/MacOS/FocusBar" -framework Cocoa -framework WebKit
cp Info.plist "$app/Contents/"
cp index.html "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built $app"
