#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
local_app="$PWD/build/DeepDive.app"
installed=/Applications/DeepDive.app
target="$local_app"
# Keep the install choice without publishing a second .app to Launch Services.
marker="$PWD/build/.installed"
if [[ -f "$marker" && -d "$installed" ]]; then target="$installed"; fi
if [[ -L "$local_app" ]]; then
  if [[ "$(readlink "$local_app")" != "$installed" ]]; then
    echo "Unexpected link at $local_app, refusing to replace it." >&2
    exit 1
  fi
  target="$installed"
fi
if [[ "${1:-}" == --install ]]; then target="$installed"; fi
if [[ "${1:-}" == --path ]]; then echo "$target"; exit 0; fi
if [[ -L "$target" || ! -w "$(dirname "$target")" ]]; then
  echo "Cannot install safely at $target." >&2
  exit 1
fi

bash tools/engine.sh
swift build --package-path native --product DeepDive -c release
stage=$(mktemp -d build/.bundle.XXXXXXXX)
app="$stage/DeepDive.app"
cleanup() {
  if [[ -d "$stage/previous.app" && ! -e "$target" ]]; then
    mv "$stage/previous.app" "$target"
  fi
  if [[ -d "$stage/local.app" && ! -e "$local_app" ]]; then
    mv "$stage/local.app" "$local_app"
  fi
  rm -rf "$stage"
}
trap cleanup EXIT
mkdir -p "$app/Contents/"{MacOS,Resources}
cp native/Resources/Info.plist "$app/Contents/"
cp native/.build/release/DeepDive "$app/Contents/MacOS/DeepDive"
native/.build/release/DeepDive --icon "$stage/DeepDive.iconset"
iconutil -c icns "$stage/DeepDive.iconset" -o "$app/Contents/Resources/DeepDive.icns"
mkdir -p "$app/Contents/Resources/engine"
rsync -a --exclude=__pycache__ engine/ "$app/Contents/Resources/engine/"
cp third_party/Freefall/LICENSE "$app/Contents/Resources/Freefall-LICENSE.txt"
cp third_party/MiniSkydive/LICENSE "$app/Contents/Resources/MiniSkydive-LICENSE.txt"
bash tools/sign-app.sh "$app"

# Never overwrite an unrelated installation. Skip replacing an identical signed build.
if [[ "$target" == "$installed" && -e "$target" ]]; then
  requirement=$(codesign -d -r- "$target" 2>&1 | sed -n 's/^designated => //p')
  if [[ ! -O "$target" || -z "$requirement" ]] ||
     ! codesign --verify --strict "$target" ||
     ! codesign --verify --strict -R="$requirement" "$app"; then
    echo "The installed DeepDive belongs to another user or signing identity. Left it unchanged." >&2
    exit 1
  fi
fi
digest() { codesign -d -vvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
if [[ ! -e "$target" || "$target" != "$installed" || "$(digest "$app")" != "$(digest "$target")" ]]; then
  if [[ -e "$target" ]]; then mv "$target" "$stage/previous.app"; fi
  mv "$app" "$target"
fi
if [[ "$target" == "$installed" ]]; then
  touch "$marker"
  if [[ -L "$local_app" ]]; then
    unlink "$local_app"
  elif [[ -e "$local_app" ]]; then
    mv "$local_app" "$stage/local.app"
  fi
else
  rm -f "$marker"
fi
echo "$target"
