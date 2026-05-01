#!/bin/bash
# build.sh — Compiles FocusDim.app
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/build"
APP_DIR="$BUILD_DIR/FocusDim.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

echo "🧹  Cleaning build directory..."
rm -rf "$BUILD_DIR"
mkdir -p "$MACOS" "$RESOURCES"

echo "🔨  Compiling Swift sources..."
swiftc \
    "$SCRIPT_DIR/Sources/main.swift" \
    "$SCRIPT_DIR/Sources/AppDelegate.swift" \
    "$SCRIPT_DIR/Sources/OverlayWindow.swift" \
    -o "$MACOS/FocusDim" \
    -target arm64-apple-macosx12.0 \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -framework Cocoa \
    -framework ApplicationServices \
    -O

echo "📦  Assembling app bundle..."
cp "$SCRIPT_DIR/Info.plist" "$CONTENTS/Info.plist"

# Add a minimal icon (SF Symbol rendered as icns placeholder)
# Users can replace Resources/AppIcon.icns with their own
cat > "$RESOURCES/AppIcon.icns" << 'EOF'
EOF

echo "✅  Build complete: $APP_DIR"
echo ""
echo "To run:"
echo "  open \"$APP_DIR\""
echo ""
echo "⚠️  On first launch, macOS will ask for Accessibility permission."
echo "   Go to System Settings → Privacy & Security → Accessibility and enable FocusDim."
