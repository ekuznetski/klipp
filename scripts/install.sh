#!/bin/sh
# Build a Release copy of Klipp and install it to /Applications.
set -eu
cd "$(dirname "$0")/.."
xcodegen generate --quiet
xcodebuild -project Klipp.xcodeproj -scheme Klipp -configuration Release -derivedDataPath build -quiet build

dest=/Applications/Klipp.app
ditto build/Build/Products/Release/Klipp.app "$dest.new"

pkill -x Klipp || true
i=0
while pgrep -x Klipp >/dev/null; do
    i=$((i + 1))
    if [ "$i" -gt 50 ]; then
        echo "Klipp is still running; quit it and run this script again." >&2
        rm -rf "$dest.new"
        exit 1
    fi
    sleep 0.1
done

rm -rf "$dest.old"
if [ -d "$dest" ]; then mv "$dest" "$dest.old"; fi
mv "$dest.new" "$dest"
rm -rf "$dest.old"
open "$dest"
