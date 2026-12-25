#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
bash tools/engine.sh
swift build --package-path native --product DeepDive -c release
app="build/DeepDive.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp native/Resources/Info.plist "$app/Contents/"
cp native/.build/release/DeepDive "$app/Contents/MacOS/DeepDive.new"
mv -f "$app/Contents/MacOS/DeepDive.new" "$app/Contents/MacOS/DeepDive"
"$app/Contents/MacOS/DeepDive" --icon build/DeepDive.iconset
iconutil -c icns build/DeepDive.iconset -o "$app/Contents/Resources/DeepDive.icns"
mkdir -p "$app/Contents/Resources/engine"
rsync -a --delete --exclude=__pycache__ engine/ "$app/Contents/Resources/engine/"
cp third_party/Freefall/LICENSE "$app/Contents/Resources/Freefall-LICENSE.txt"
cp third_party/MiniSkydive/LICENSE "$app/Contents/Resources/MiniSkydive-LICENSE.txt"
codesign --force --sign - --identifier io.github.xxwtiancai.DeepDive "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"
