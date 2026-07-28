#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$SCRIPT_DIR/Parrocchettami"
APP_BUNDLE="$APP_DIR/.build/Parrocchettami.app"

export PARROCCHETTAMI_HOME="$SCRIPT_DIR"

echo "Building Parrocchettami..."
cd "$APP_DIR"
swift build -c release 2>&1

BIN_DIR="$(swift build -c release --show-bin-path)"
BIN_SRC="$BIN_DIR/Parrocchettami"
DIARIZER_SRC="$BIN_DIR/ParrocchettamiDiarizer"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"
mkdir -p "$APP_BUNDLE/Contents/Resources/bin"

cp "$BIN_SRC" "$APP_BUNDLE/Contents/MacOS/Parrocchettami"
cp "$DIARIZER_SRC" "$APP_BUNDLE/Contents/Resources/bin/ParrocchettamiDiarizer"
cp "$SCRIPT_DIR/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSE"
cp "$SCRIPT_DIR/THIRD_PARTY_NOTICES.md" "$APP_BUNDLE/Contents/Resources/THIRD_PARTY_NOTICES.md"
mkdir -p "$APP_BUNDLE/Contents/Resources/Tutorial"
cp "$SCRIPT_DIR/Assets/Tutorial/"*.png "$APP_BUNDLE/Contents/Resources/Tutorial/"

# Bundle Sparkle framework
SPARKLE_SRC="$(swift build -c release --show-bin-path)/Sparkle.framework"
if [ -d "$SPARKLE_SRC" ]; then
    mkdir -p "$APP_BUNDLE/Contents/Frameworks"
    cp -Rf "$SPARKLE_SRC" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
    codesign --force --sign - "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework" >/dev/null 2>&1 || true
fi

"$SCRIPT_DIR/scripts/bundle-opusdec.sh" "$APP_BUNDLE"
if [ -f "$APP_BUNDLE/Contents/Resources/bin/opusdec" ]; then
    codesign --force --sign - "$APP_BUNDLE/Contents/Resources/lib/"*.dylib >/dev/null 2>&1 || true
    codesign --force --sign - --entitlements "$APP_DIR/Helper.entitlements" "$APP_BUNDLE/Contents/Resources/bin/opusdec" >/dev/null 2>&1 || true
fi
codesign --force --sign - --entitlements "$APP_DIR/Helper.entitlements" \
    "$APP_BUNDLE/Contents/Resources/bin/ParrocchettamiDiarizer" >/dev/null 2>&1 || true

# --- App Icon ---
ICON_SOURCE="$SCRIPT_DIR/parrocchettami.icon"
ICON_KEY=""
if [ -f "$ICON_SOURCE/icon.json" ]; then
    echo "Generating app icon..."
    ICON_BUILD_DIR="$APP_DIR/.build/AppIconAssets"
    ICON_PARTIAL_PLIST="$APP_DIR/.build/AppIconPartial.plist"
    rm -rf "$ICON_BUILD_DIR"
    mkdir -p "$ICON_BUILD_DIR"
    xcrun actool \
        --compile "$ICON_BUILD_DIR" \
        --platform macosx \
        --minimum-deployment-target 14.0 \
        --app-icon parrocchettami \
        --output-partial-info-plist "$ICON_PARTIAL_PLIST" \
        --warnings \
        --errors \
        --notices \
        "$ICON_SOURCE"
    cp "$ICON_BUILD_DIR/Assets.car" "$APP_BUNDLE/Contents/Resources/Assets.car"
    cp "$ICON_BUILD_DIR/parrocchettami.icns" "$APP_BUNDLE/Contents/Resources/parrocchettami.icns"
    ICON_KEY="    <key>CFBundleIconFile</key>
    <string>parrocchettami</string>
    <key>CFBundleIconName</key>
    <string>parrocchettami</string>"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>Parrocchettami</string>
    <key>CFBundleIdentifier</key>
    <string>com.parrocchettami.app</string>
    <key>CFBundleName</key>
    <string>Parrocchettami</string>
    <key>CFBundleVersion</key>
    <string>1.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Parrocchettami needs microphone access to record audio for transcription.</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <false/>
    </dict>
$ICON_KEY
    <key>LSEnvironment</key>
    <dict>
        <key>PARROCCHETTAMI_HOME</key>
        <string>$SCRIPT_DIR</string>
    </dict>
</dict>
</plist>
PLIST

echo "Launching Parrocchettami..."
xattr -dr com.apple.quarantine "$APP_BUNDLE" 2>/dev/null || true
pkill -f Parrocchettami 2>/dev/null || true
sleep 1
open -n "$APP_BUNDLE"
