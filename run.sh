#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$SCRIPT_DIR/Parrocchettami"
APP_BUNDLE="${TMPDIR:-/tmp}/parrocchettami-engine-lab/Parrocchettami Engine Lab.app"
cohere="${COHERE_SOURCE_DIR:-$APP_DIR/.build/cohere-metal-src}"
rev=03ee5b8c0597c8bd414875944ddacbac96985d58
if [[ ! -d "$cohere/.git" ]]; then
    mkdir -p "$cohere"
    git -C "$cohere" init -q
    git -C "$cohere" fetch --depth 1 https://github.com/BradleyFarquharson/cohere-metal.git "$rev"
    git -C "$cohere" checkout -q --detach FETCH_HEAD
fi
[[ "$(git -C "$cohere" rev-parse HEAD)" == "$rev" ]] || { echo "Unexpected Cohere revision" >&2; exit 1; }
swift build --package-path "$cohere" -c release --product cohere-metal
cohere_bin="$(swift build --package-path "$cohere" -c release --show-bin-path)"

export PARROCCHETTAMI_HOME="$SCRIPT_DIR"

echo "Building Parrocchettami..."
cd "$APP_DIR"
swift build -c release 2>&1

BIN_SRC="$(swift build -c release --show-bin-path)/Parrocchettami"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"
mkdir -p "$APP_BUNDLE/Contents/Resources/bin"

cp "$BIN_SRC" "$APP_BUNDLE/Contents/MacOS/Parrocchettami Engine Lab"
cp "$(dirname "$BIN_SRC")/ParrocchettamiFluidTranscriber" "$cohere_bin/cohere-metal" "$APP_BUNDLE/Contents/Resources/bin/"
cp -R "$cohere_bin/cohere-metal_CohereMetal.bundle" "$APP_BUNDLE/Contents/Resources/bin/"
cp "$SCRIPT_DIR/scripts/setup-cohere.sh" "$APP_BUNDLE/Contents/Resources/bin/"
cp "$cohere/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSE-cohere-metal"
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
    <string>Parrocchettami Engine Lab</string>
    <key>CFBundleIdentifier</key>
    <string>com.parrocchettami.engine-lab</string>
    <key>CFBundleName</key>
    <string>Parrocchettami Engine Lab</string>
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
xattr -cr "$APP_BUNDLE"
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
echo "Built: $APP_BUNDLE"
if [[ "${1:-}" != --build-only ]]; then open "$APP_BUNDLE"; fi
