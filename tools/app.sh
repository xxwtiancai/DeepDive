#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
swift build --package-path native --product DeepDive -c release
app="build/DeepDive.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp native/Resources/Info.plist "$app/Contents/"
cp native/.build/release/DeepDive "$app/Contents/MacOS/"
"$app/Contents/MacOS/DeepDive" --icon build/DeepDive.iconset
iconutil -c icns build/DeepDive.iconset -o "$app/Contents/Resources/DeepDive.icns"
codesign --force --sign - --identifier io.github.xxwtiancai.DeepDive "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"
