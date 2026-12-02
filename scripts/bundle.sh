#!/bin/bash
# Builds build/Launcher.app from the Swift package.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Launcher
bin="$(swift build -c release --show-bin-path)/Launcher"

app=build/Launcher.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Launcher"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app" >/dev/null
echo "Built $app"
