#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
app=build/Relay.app
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Relay</string>
<key>CFBundleName</key><string>Relay</string>
<key>CFBundleIdentifier</key><string>io.github.xxwtiancai.Relay</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc -parse-as-library tools/relay/Relay.swift -o "$app/Contents/MacOS/Relay"
codesign -s - --force "$app"
exec "$app/Contents/MacOS/Relay" "$@"
