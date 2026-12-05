#!/bin/bash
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
# An ad-hoc signature pins privacy grants (Accessibility, Automation) to the cdhash, which changes every build.
identity="${LAUNCHER_SIGN_IDENTITY:-$(security find-identity -v -p codesigning \
    | awk '/"Apple Development:/ { print $2; exit }')}"
if [ -z "$identity" ]; then
    echo "warning: no code-signing identity found; signing ad hoc (Accessibility must be re-granted after each build)" >&2
    identity=-
fi
codesign --force --sign "$identity" "$app" >/dev/null
echo "Built $app"
