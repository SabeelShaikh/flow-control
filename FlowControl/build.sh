#!/bin/zsh
# Builds Flow Control.app into ~/Applications and runs it at login.
# Signing: uses the "Flow Control Local Signing" certificate if present, so macOS keeps the
# Input Monitoring permission across rebuilds; otherwise falls back to ad-hoc signing.
set -euo pipefail
cd "$(dirname "$0")"

SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
[[ -d $SDK ]] || SDK=$(xcrun --show-sdk-path)
mkdir -p build
swiftc -O -parse-as-library -sdk "$SDK" -target arm64-apple-macos14.0 Sources/*.swift -o build/FlowControl

APP="$HOME/Applications/Flow Control.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/FlowControl "$APP/Contents/MacOS/FlowControl"
[[ -f AppIcon.icns ]] && cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
[[ -f Mouse.png ]] && cp Mouse.png "$APP/Contents/Resources/Mouse.png"
cat > "$APP/Contents/Info.plist" <<EOF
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
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>Local build</string>
</dict>
</plist>
EOF

IDENTITY="Flow Control Local Signing"
HASH=$(security find-identity -p codesigning | awk -v n="\"$IDENTITY\"" 'index($0, n) {print $2; exit}')
if [[ -n $HASH ]]; then
  codesign --force --sign "$HASH" --identifier com.local.flowcontrol "$APP"
  echo "Signed with '$IDENTITY'"
else
  codesign --force --sign - --identifier com.local.flowcontrol "$APP"
  echo "Ad-hoc signed (Input Monitoring must be re-allowed after each rebuild)"
fi

# Replace the old MouseRGB helper with Flow Control at login.
UID_=$(id -u)
OLD=$HOME/Library/LaunchAgents/com.local.mouse-rgb.plist
if [[ -f $OLD ]]; then
  launchctl bootout "gui/$UID_" "$OLD" 2>/dev/null || true
  rm -f "$OLD"
fi
PLIST=$HOME/Library/LaunchAgents/com.local.flowcontrol.plist
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.local.flowcontrol</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/FlowControl</string><string>--background</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
EOF
launchctl bootout "gui/$UID_" "$PLIST" 2>/dev/null || true
# A copy opened by hand (Dock, Desktop shortcut) would keep running the old build: quit it too.
pkill -x FlowControl 2>/dev/null || true
sleep 1
launchctl bootstrap "gui/$UID_" "$PLIST"
echo "Installed $APP"
