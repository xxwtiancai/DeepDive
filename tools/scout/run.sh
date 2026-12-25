#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
app=build/Scout.app
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Scout</string>
<key>CFBundleName</key><string>Scout</string>
<key>CFBundleIdentifier</key><string>io.github.xxwtiancai.Scout</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc -parse-as-library tools/scout/Scout.swift -o "$app/Contents/MacOS/Scout"
codesign -s - --force "$app"
exec "$app/Contents/MacOS/Scout" "$@"
