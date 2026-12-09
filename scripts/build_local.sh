#!/bin/bash
# Local build for a fork: builds the Mac host on your own Mac, bundles it,
# ad-hoc signs it and creates a .dmg. Unlike scripts/build_mac.sh this
# DISABLES Sparkle auto-updates — otherwise the app could download the
# upstream release and overwrite this patched build.
#
# Usage:
#   chmod +x scripts/build_local.sh
#   scripts/build_local.sh              # arm64 only (recommended on Apple Silicon)
#   scripts/build_local.sh --universal  # arm64 + x86_64
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
UNIVERSAL=0
[ "${1:-}" = "--universal" ] && UNIVERSAL=1

echo "==> Checking Xcode tools"
xcode-select -p >/dev/null || { echo "Run: xcode-select --install"; exit 1; }
xcrun --find swift >/dev/null

echo "==> Stopping any running SideScreen"
pkill -x SideScreen 2>/dev/null || true

echo "==> Building version $VERSION"
cd "$ROOT_DIR/MacHost"
if [ "$UNIVERSAL" = "1" ]; then
    swift build -c release --disable-sandbox --arch arm64 --arch x86_64
    BIN_DIR="$(swift build -c release --disable-sandbox --arch arm64 --arch x86_64 --show-bin-path)"
else
    swift build -c release --disable-sandbox
    BIN_DIR="$(swift build -c release --disable-sandbox --show-bin-path)"
fi

APP_DIR="$ROOT_DIR/KyiMal.app"
echo "==> Creating $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$APP_DIR/Contents/Frameworks"
cp "$BIN_DIR/SideScreen" "$APP_DIR/Contents/MacOS/"
cp -R "$BIN_DIR/Sparkle.framework" "$APP_DIR/Contents/Frameworks/"
cp "$ROOT_DIR/MacHost/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/"

# Same bundle id as the official app on purpose: UserDefaults (saved profile
# and layout) and Screen Recording / Accessibility permissions carry over.
# Sparkle checks and feed URL are removed so this build is never replaced.
cat > "$APP_DIR/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>SideScreen</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.sidescreen.app</string>
    <key>CFBundleName</key>
    <string>Kyi Mal</string>
    <key>CFBundleDisplayName</key>
    <string>Kyi Mal (local build)</string>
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

echo "==> Ad-hoc signing (including Sparkle helpers)"
"$ROOT_DIR/scripts/sign_app.sh" "$APP_DIR" -

echo "==> Creating DMG"
DMG_DIR="$(mktemp -d)"
cp -R "$APP_DIR" "$DMG_DIR/"
ln -s /Applications "$DMG_DIR/Applications"
DMG_PATH="$ROOT_DIR/KyiMal-${VERSION}-local.dmg"
hdiutil create -volname "Kyi Mal (local)" -srcfolder "$DMG_DIR" -ov -format UDZO "$DMG_PATH"
rm -rf "$DMG_DIR"

echo ""
echo "==> Done"
echo "App: $APP_DIR"
echo "DMG: $DMG_PATH"
echo "Auto-updates: DISABLED (safe — upstream releases will not replace this build)"
echo ""
echo "Install: open the DMG and drag KyiMal.app to Applications."
echo "If macOS says the app is damaged: sudo xattr -dr com.apple.quarantine /Applications/KyiMal.app"
