#!/bin/zsh
# Builds Glint.app and (with --install) copies it to /Applications.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Glint.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build

# Icon
if [[ ! -f build/AppIcon.icns || scripts/makeicon.swift -nt build/AppIcon.icns ]]; then
  swift scripts/makeicon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$APP/Contents/Info.plist"

swiftc -O -suppress-warnings -swift-version 5 -target arm64-apple-macos15.2 \
  -module-name Glint \
  Sources/*.swift \
  -o "$APP/Contents/MacOS/Glint"

# A stable identity keeps macOS privacy permissions across rebuilds (ad-hoc signing resets them).
if security find-identity -p codesigning | grep -q "Glint Local Signing"; then
  codesign --force --deep --sign "Glint Local Signing" "$APP"
else
  codesign --force --deep --sign - "$APP"
fi
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Glint 2>/dev/null || true
  sleep 0.5
  rm -rf /Applications/Glint.app
  cp -R "$APP" /Applications/Glint.app
  echo "Installed /Applications/Glint.app"
fi
