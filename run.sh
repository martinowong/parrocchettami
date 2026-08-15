#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$SCRIPT_DIR/Parrocchettami"
RUN_WORK_DIR="${PARROCCHETTAMI_RUN_DIR:-${TMPDIR:-/tmp}/parrocchettami-run}"
APP_BUNDLE="$RUN_WORK_DIR/Parrocchettami.app"

export PARROCCHETTAMI_HOME="$SCRIPT_DIR"

clear_code_signing_metadata() {
    local target="$1"
    xattr -cr "$target"
    # File Provider can restore these two attributes after a broad clear.
    # codesign rejects either one anywhere in a nested bundle.
    xattr -dr com.apple.FinderInfo "$target" 2>/dev/null || true
    xattr -dr 'com.apple.fileprovider.fpfs#P' "$target" 2>/dev/null || true
}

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
    clear_code_signing_metadata "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
    codesign --force --deep --options runtime --sign - \
        "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
fi

"$SCRIPT_DIR/scripts/bundle-opusdec.sh" "$APP_BUNDLE"
if [ -f "$APP_BUNDLE/Contents/Resources/bin/opusdec" ]; then
    for dylib in "$APP_BUNDLE/Contents/Resources/lib/"*.dylib; do
        [ -e "$dylib" ] || continue
        codesign --force --sign - "$dylib"
    done
    codesign --force --options runtime --sign - \
        --entitlements "$APP_DIR/Helper.entitlements" \
        "$APP_BUNDLE/Contents/Resources/bin/opusdec"
fi
codesign --force --options runtime --sign - \
    --entitlements "$APP_DIR/Helper.entitlements" \
    "$APP_BUNDLE/Contents/Resources/bin/ParrocchettamiDiarizer"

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

# Sign only after every resource and Info.plist entry is final. Signing the
# executable before assembly leaves the local development bundle with a stale
# resource seal even though Finder may still launch it.
clear_code_signing_metadata "$APP_BUNDLE"
codesign --force --deep --options runtime --sign - \
    --entitlements "$APP_DIR/Parrocchettami.entitlements" \
    "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "Launching Parrocchettami..."
xattr -dr com.apple.quarantine "$APP_BUNDLE" 2>/dev/null || true
pkill -f Parrocchettami 2>/dev/null || true
sleep 1
open -n "$APP_BUNDLE"
