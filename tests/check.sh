#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bash -n notion_sync.sh
plutil -lint -- Info.plist com.focusbar.*.plist.example
/usr/bin/python3 -B -m unittest discover -s tests -p 'test_*.py'
env -i HOME="$work" PATH=/usr/bin:/bin /usr/bin/python3 -B whoop_pull.py
env -i HOME="$work" PATH=/usr/bin:/bin bash notion_sync.sh
[[ ! -e "$work/.config/focusbar" ]]
swiftc -warnings-as-errors -D FOCUSBAR_TESTS main.swift tests/Checks.swift -o "$work/checks"
"$work/checks"
BUILD_DIR="$work" ./build.sh
app="$work/FocusBar.app/Contents"
codesign --verify --deep --strict "$work/FocusBar.app"
cmp index.html "$app/Resources/index.html"
minimum=$(otool -l "$app/MacOS/FocusBar" | awk '$1 == "minos" {print $2}')
[[ "$minimum" == 13.0 && "$minimum" == "$(plutil -extract LSMinimumSystemVersion raw "$app/Info.plist")" ]]
echo "Verified minimum macOS $minimum"
