#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "🚀 Starting Kyi Mal..."

# Kill any existing instance
pkill -f Kyi Mal 2>/dev/null || true
sleep 0.3

# Check if app bundle exists
if [ -d "$ROOT_DIR/KyiMal.app" ]; then
    echo "  Opening KyiMal.app..."
    open "$ROOT_DIR/KyiMal.app"
elif [ -f "$ROOT_DIR/MacHost/.build/release/Kyi Mal" ]; then
    echo "  Running release binary..."
    "$ROOT_DIR/MacHost/.build/release/Kyi Mal" &
elif [ -f "$ROOT_DIR/MacHost/.build/debug/Kyi Mal" ]; then
    echo "  Running debug binary..."
    "$ROOT_DIR/MacHost/.build/debug/Kyi Mal" &
else
    echo "❌ No build found. Building now..."
    "$SCRIPT_DIR/build_mac.sh"
    echo ""
    echo "  Opening KyiMal.app..."
    open "$ROOT_DIR/KyiMal.app"
fi

echo ""
echo "✅ Mac app started!"
echo ""

# Setup USB if device connected
if adb devices 2>/dev/null | grep -q "device$"; then
    echo "📱 Android device detected, setting up USB..."
    adb reverse --remove tcp:8888 2>/dev/null || true
    adb reverse tcp:8888 tcp:8888
    echo "  ✓ Port forwarding ready"
fi

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "Open 'Kyi Mal' on Android and tap Connect"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
