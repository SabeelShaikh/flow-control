#!/bin/zsh
# Builds a shareable copy of Flow Control: dist/FlowControl-<version>.zip
# Universal (Apple silicon + Intel), ad-hoc signed (no Apple Developer ID), with install steps.
# It doesn't touch the copy installed on this Mac (that's build.sh).
set -euo pipefail
cd "$(dirname "$0")"
VERSION=${1:-1.0}

SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
[[ -d $SDK ]] || SDK=$(xcrun --show-sdk-path)
mkdir -p build dist
for arch in arm64 x86_64; do
  swiftc -O -parse-as-library -sdk "$SDK" -target $arch-apple-macos14.0 Sources/*.swift -o build/FlowControl-$arch
done
lipo -create build/FlowControl-arm64 build/FlowControl-x86_64 -output build/FlowControl-universal

STAGE=build/package
rm -rf "$STAGE"; mkdir -p "$STAGE"
APP="$STAGE/Flow Control.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/FlowControl-universal "$APP/Contents/MacOS/FlowControl"
cp AppIcon.icns Mouse.png "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.local.flowcontrol</string>
  <key>CFBundleName</key><string>Flow Control</string>
  <key>CFBundleDisplayName</key><string>Flow Control</string>
  <key>CFBundleExecutable</key><string>FlowControl</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>Flow Control $VERSION</string>
</dict>
</plist>
PLIST
codesign --force --sign - --identifier com.local.flowcontrol "$APP"

cat > "$STAGE/How to install.txt" <<'TXT'
Flow Control — for the Amkette XS Flow Plus mouse
==================================================

Lighting, per-app colours, button mapping, macros, DPI, and extras for Claude and Figma.
Needs macOS 14 (Sonoma) or later and an Amkette XS Flow Plus (2.4G receiver or USB-C cable).

INSTALL
1. Drag "Flow Control" into your Applications folder.
2. Open it. macOS will say it can't check the app, because it isn't from the App Store
   or an identified developer. Click Done (not Move to Bin).
3. Open System Settings → Privacy & Security, scroll down, and click "Open Anyway"
   next to Flow Control. Confirm with your password or Touch ID.
4. Open Flow Control again. Allow "Input Monitoring" when asked (it's how the app talks
   to the mouse). For the wheel and button features, also allow "Accessibility".

USING IT
- Flow Control runs in the background with no Dock icon, and starts when you log in.
- To open its window, open Flow Control from Applications or Spotlight.
- Closing the window keeps your settings working. To stop it: General → Quit Flow Control.

UNINSTALL
1. In Flow Control: General → Quit Flow Control.
2. Delete Flow Control from Applications.
3. Delete ~/Library/LaunchAgents/com.local.flowcontrol.plist and ~/.config/mouse-rgb.
TXT

ZIP="dist/FlowControl-$VERSION.zip"
rm -f "$ZIP"
(cd "$STAGE" && zip -qry -X "../../$ZIP" .)
echo "Built $ZIP ($(du -h "$ZIP" | cut -f1))"
