#!/bin/sh
# Build a Release copy of Klipp and install it to /Applications.
set -eu
cd "$(dirname "$0")/.."
xcodegen generate --quiet
xcodebuild -project Klipp.xcodeproj -scheme Klipp -configuration Release -derivedDataPath build -quiet build
osascript -e 'quit app "Klipp"' 2>/dev/null || true
rm -rf /Applications/Klipp.app
ditto build/Build/Products/Release/Klipp.app /Applications/Klipp.app
open /Applications/Klipp.app
