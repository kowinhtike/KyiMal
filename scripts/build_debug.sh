#!/bin/bash
# Continuous-development build for Kyi Mal (Mac).
#
# Unlike build_local.sh this produces a SEPARATE app with its own bundle id
# (com.kyimal.app.debug), so it can live next to the release build — and next to
# upstream Side Screen, which still uses com.sidescreen.app.
# It is ad-hoc signed with an explicit, stable designated requirement:
#   designated => identifier "com.kyimal.app.debug"
# macOS TCC (Screen Recording / Accessibility / Local Network) keys off that
# requirement, so permissions granted once survive later binary changes.
#
# Usage:
#   chmod +x scripts/build_debug.sh
#   scripts/build_debug.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
BUNDLE_ID="com.kyimal.app.debug"

echo "==> Checking Xcode tools"
xcode-select -p >/dev/null || { echo "Run: xcode-select --install"; exit 1; }
xcrun --find swift >/dev/null

echo "==> Stopping any running debug build"
pkill -x SideScreenDebug 2>/dev/null || true

echo "==> Building version $VERSION (debug variant)"
cd "$ROOT_DIR/MacHost"
swift build -c release --disable-sandbox
BIN_DIR="$(swift build -c release --disable-sandbox --show-bin-path)"

APP_DIR="$ROOT_DIR/KyiMalDebug.app"
echo "==> Creating $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$APP_DIR/Contents/Frameworks"
cp "$BIN_DIR/SideScreen" "$APP_DIR/Contents/MacOS/SideScreenDebug"
cp -R "$BIN_DIR/Sparkle.framework" "$APP_DIR/Contents/Frameworks/"
cp "$ROOT_DIR/MacHost/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/"

cat > "$APP_DIR/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>SideScreenDebug</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleName</key>
    <string>Kyi Mal Debug</string>
    <key>CFBundleDisplayName</key>
    <string>Kyi Mal (debug)</string>
    <key>CFBundleVersion</key>
    <string>$VERSION</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <false/>
    <key>SUEnableAutomaticChecks</key>
    <false/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Kyi Mal needs screen recording access to capture your virtual display and stream it to your Android device.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Kyi Mal needs Local Network access so your Android tablet can connect over WiFi.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_sidescreen._tcp</string>
    </array>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing with stable identity ($BUNDLE_ID)"
SIDESCREEN_CODE_REQUIREMENT="identifier \"$BUNDLE_ID\"" \
  "$ROOT_DIR/scripts/sign_app.sh" "$APP_DIR" -

echo "==> Creating DMG"
DMG_DIR="$(mktemp -d)"
cp -R "$APP_DIR" "$DMG_DIR/"
ln -s /Applications "$DMG_DIR/Applications"
DMG_PATH="$ROOT_DIR/KyiMal-${VERSION}-debug.dmg"
hdiutil create -volname "Kyi Mal (debug)" -srcfolder "$DMG_DIR" -ov -format UDZO "$DMG_PATH"
rm -rf "$DMG_DIR"

echo ""
echo "==> Done"
echo "App: $APP_DIR"
echo "DMG: $DMG_PATH"
echo "Bundle ID: $BUNDLE_ID"
echo "Auto-updates: DISABLED"
echo ""
echo "Install: open the DMG and drag KyiMalDebug.app to Applications."
echo "Grant Screen Recording / Accessibility / Local Network once; future debug builds reuse the same identity."
