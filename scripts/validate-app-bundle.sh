#!/usr/bin/env bash
set -euo pipefail

APP_BUNDLE="${1:-}"
if [ -z "$APP_BUNDLE" ] || [ ! -d "$APP_BUNDLE" ]; then
    echo "Usage: $0 /path/to/Parrocchettami.app" >&2
    exit 2
fi

PLIST="$APP_BUNDLE/Contents/Info.plist"
EXECUTABLE="$APP_BUNDLE/Contents/MacOS/Parrocchettami"

test -f "$PLIST"
test -x "$EXECUTABLE"
plutil -lint "$PLIST" >/dev/null

assert_plist_value() {
    local key="$1"
    local expected="$2"
    local actual
    actual="$(plutil -extract "$key" raw -o - "$PLIST")"
    if [ "$actual" != "$expected" ]; then
        echo "Unexpected $key: expected '$expected', got '$actual'" >&2
        exit 1
    fi
}

assert_plist_value CFBundlePackageType APPL
assert_plist_value CFBundleExecutable Parrocchettami
assert_plist_value CFBundleIdentifier com.parrocchettami.app
assert_plist_value LSMinimumSystemVersion 14.0

MICROPHONE_USAGE="$(plutil -extract NSMicrophoneUsageDescription raw -o - "$PLIST")"
if [ -z "$MICROPHONE_USAGE" ]; then
    echo "NSMicrophoneUsageDescription must not be empty" >&2
    exit 1
fi

echo "Bundle validation passed: $APP_BUNDLE"
