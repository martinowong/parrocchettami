#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="Parrocchettami"
BUNDLE_ID="com.parrocchettami.app"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PACKAGE_DIR="$ROOT_DIR/Parrocchettami"

build_binary() {
  cd "$PACKAGE_DIR"
  bash "$ROOT_DIR/scripts/build-macos.sh"
  bash "$ROOT_DIR/scripts/build-macos.sh" --show-bin-path
}

case "$MODE" in
  run)
    exec "$ROOT_DIR/run.sh"
    ;;
  --debug|debug)
    BIN_DIR="$(build_binary | tail -n 1)"
    exec lldb -- "$BIN_DIR/Parrocchettami"
    ;;
  --logs|logs)
    "$ROOT_DIR/run.sh"
    exec /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    "$ROOT_DIR/run.sh"
    exec /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    "$ROOT_DIR/run.sh"
    sleep 1
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
