#!/usr/bin/env bash
set -euo pipefail

# Swift Build can pass only --sysroot to Clang when linking Swift executables.
# Without -isysroot, Clang can report the deployment target as the SDK version,
# making AppKit use legacy controls even on a current Mac.
sdk="$(xcrun --sdk macosx --show-sdk-path)"
exec swift build --package-path "$(dirname "$0")/../Parrocchettami" \
    -Xswiftc -Xclang-linker -Xswiftc -isysroot \
    -Xswiftc -Xclang-linker -Xswiftc "$sdk" "$@"
