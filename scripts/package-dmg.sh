#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-/tmp/SmartLidBuild}"
DIST_DIR="${DIST_DIR:-$PROJECT_DIR/dist}"
VERSION="${VERSION:-1.0}"
APP_NAME="SmartLid.app"
VOLUME_NAME="SmartLid"
DMG_NAME="SmartLid-${VERSION}-arm64.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
STAGE_DIR="$(mktemp -d /tmp/smartlid-dmg-stage.XXXXXX)"

cleanup() {
  rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

echo "1/3 Building $APP_NAME (Release, arm64)..."
xcodebuild \
  -project "$PROJECT_DIR/SmartLid.xcodeproj" \
  -scheme SmartLid \
  -configuration Release \
  -arch arm64 \
  -derivedDataPath "$BUILD_DIR" \
  CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:--}" \
  build

BUILT_APP="$BUILD_DIR/Build/Products/Release/$APP_NAME"
if [ ! -d "$BUILT_APP" ]; then
  echo "Error: Built app not found at $BUILT_APP" >&2
  exit 1
fi

echo "2/3 Staging DMG contents..."
cp -R "$BUILT_APP" "$STAGE_DIR/$APP_NAME"
ln -s /Applications "$STAGE_DIR/Applications"

echo "3/3 Creating compressed DMG at $DMG_PATH..."
mkdir -p "$DIST_DIR"
rm -f "$DMG_PATH"

hdiutil create \
  -volname "$VOLUME_NAME" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

echo ""
echo "Done: $DMG_PATH"
ls -lh "$DMG_PATH"
shasum -a 256 "$DMG_PATH"
