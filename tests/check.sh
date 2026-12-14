#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -warnings-as-errors -D FOCUSBAR_TESTS main.swift tests/Checks.swift -o "$work/checks"
"$work/checks"
BUILD_DIR="$work" ./build.sh
app="$work/FocusBar.app/Contents"
minimum=$(otool -l "$app/MacOS/FocusBar" | awk '$1 == "minos" {print $2}')
[[ "$minimum" == 13.0 && "$minimum" == "$(plutil -extract LSMinimumSystemVersion raw "$app/Info.plist")" ]]
echo "Verified minimum macOS $minimum"
