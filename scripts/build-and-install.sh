#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-/tmp/SmartLidBuild}"
INSTALL_DIR="${INSTALL_DIR:-$HOME/Applications}"
APP_NAME="SmartLid.app"

echo "Building $APP_NAME (Release, arm64)..."
xcodebuild \
  -project "$PROJECT_DIR/SmartLid.xcodeproj" \
  -scheme SmartLid \
  -configuration Release \
  -arch arm64 \
  -derivedDataPath "$BUILD_DIR" \
  CODE_SIGN_IDENTITY="-" \
  build

BUILT_APP="$BUILD_DIR/Build/Products/Release/$APP_NAME"
if [ ! -d "$BUILT_APP" ]; then
  echo "Error: Built app not found at $BUILT_APP" >&2
  exit 1
fi

mkdir -p "$INSTALL_DIR"
DEST_APP="$INSTALL_DIR/$APP_NAME"

# Stop any running SmartLid instance cleanly before replacing bundle
if pgrep -x SmartLid >/dev/null 2>&1; then
  pkill -TERM -x SmartLid || true
  sleep 1
fi

rm -rf "$DEST_APP"
cp -R "$BUILT_APP" "$DEST_APP"

echo "Installed: $DEST_APP"
codesign -dv --verbose=2 "$DEST_APP" 2>&1 | head -n 6
