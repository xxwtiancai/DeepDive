#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
bash tools/engine.sh
swift build --package-path native --product DeepDive -c release
mkdir -p build
stage=$(mktemp -d build/.bundle.XXXXXXXX)
app="$stage/DeepDive.app"
trap 'if [[ -d "$stage/previous.app" && ! -e build/DeepDive.app ]]; then mv "$stage/previous.app" build/DeepDive.app; fi; rm -rf "$stage"' EXIT
mkdir -p "$app/Contents/"{MacOS,Resources}
cp native/Resources/Info.plist "$app/Contents/"
cp native/.build/release/DeepDive "$app/Contents/MacOS/DeepDive.new"
mv -f "$app/Contents/MacOS/DeepDive.new" "$app/Contents/MacOS/DeepDive"
"$app/Contents/MacOS/DeepDive" --icon "$stage/DeepDive.iconset"
iconutil -c icns "$stage/DeepDive.iconset" -o "$app/Contents/Resources/DeepDive.icns"
mkdir -p "$app/Contents/Resources/engine"
rsync -a --delete --exclude=__pycache__ engine/ "$app/Contents/Resources/engine/"
cp third_party/Freefall/LICENSE "$app/Contents/Resources/Freefall-LICENSE.txt"
cp third_party/MiniSkydive/LICENSE "$app/Contents/Resources/MiniSkydive-LICENSE.txt"
bash tools/sign-app.sh "$app"
if [[ -e build/DeepDive.app ]]; then mv build/DeepDive.app "$stage/previous.app"; fi
mv "$app" build/DeepDive.app
echo "$PWD/build/DeepDive.app"
