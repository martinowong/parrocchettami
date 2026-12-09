#!/usr/bin/env bash
# Stage optional engines, never model weights, into a development or release bundle.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$SCRIPT_DIR/Parrocchettami"
APP_BUNDLE="$1"
BIN_DIR="$2"
fluid_checkout="${3:-$APP_DIR/.build}/checkouts/FluidAudio"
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

cp "$BIN_DIR/ParrocchettamiFluidTranscriber" "$cohere_bin/cohere-metal" "$APP_BUNDLE/Contents/Resources/bin/"
cp -R "$cohere_bin/cohere-metal_CohereMetal.bundle" "$APP_BUNDLE/Contents/Resources/bin/"
cp "$SCRIPT_DIR/scripts/setup-cohere.sh" "$APP_BUNDLE/Contents/Resources/bin/"
cp "$fluid_checkout/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSE-FluidAudio"
cp -R "$fluid_checkout/ThirdPartyLicenses" "$APP_BUNDLE/Contents/Resources/FluidAudio-ThirdPartyLicenses"
cp "$cohere/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSE-cohere-metal"
