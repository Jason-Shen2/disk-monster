#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${VERSION:-$(awk -F'"' '/MARKETING_VERSION:/ {print $2; exit}' project.yml)}"
ARCH_MODE="${ARCH_MODE:-$(uname -m)}"
XCCONFIG="${XCCONFIG:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"

OUT_DIR="$ROOT/build/$VERSION"
APP_NAME="Disk Monster.app"
DMG_NAME="DiskMonster-${VERSION}.dmg"
ZIP_NAME="DiskMonster-${VERSION}.zip"

BUILD_ARGS=(
  -project DiskMonster.xcodeproj
  -scheme DiskMonster
  -configuration Release
  -derivedDataPath .build
)

if [[ "$ARCH_MODE" == "universal" ]]; then
  BUILD_ARGS+=(-destination "generic/platform=macOS" "ARCHS=arm64 x86_64" "ONLY_ACTIVE_ARCH=NO")
else
  BUILD_ARGS+=(-destination "platform=macOS,arch=${ARCH_MODE}")
fi

if [[ -n "$XCCONFIG" ]]; then
  if [[ ! -f "$XCCONFIG" ]]; then
    echo "Error: XCCONFIG not found at $XCCONFIG" >&2
    exit 1
  fi
  BUILD_ARGS+=(-xcconfig "$XCCONFIG")
fi

echo "==> Building Disk Monster v${VERSION} (${ARCH_MODE})..."
xcodebuild "${BUILD_ARGS[@]}" build

PRODUCT="$ROOT/.build/Build/Products/Release/$APP_NAME"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
ditto "$PRODUCT" "$OUT_DIR/$APP_NAME"

echo "==> Verifying code signature..."
codesign --verify --deep --strict --verbose=2 "$OUT_DIR/$APP_NAME"

echo "==> Creating ZIP archive..."
ditto -c -k --keepParent "$OUT_DIR/$APP_NAME" "$OUT_DIR/$ZIP_NAME"

echo "==> Creating DMG installer..."
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$OUT_DIR/$APP_NAME" "$STAGE/$APP_NAME"
ln -s /Applications "$STAGE/Applications"
hdiutil create \
  -volname "Disk Monster ${VERSION}" \
  -srcfolder "$STAGE" \
  -ov \
  -format UDZO \
  "$OUT_DIR/$DMG_NAME"

if [[ -n "$NOTARY_PROFILE" ]]; then
  echo "==> Submitting DMG for Apple Notarization (profile: $NOTARY_PROFILE)..."
  xcrun notarytool submit "$OUT_DIR/$DMG_NAME" --keychain-profile "$NOTARY_PROFILE" --wait
  echo "==> Stapling notarization ticket..."
  xcrun stapler staple "$OUT_DIR/$DMG_NAME"
  xcrun stapler validate "$OUT_DIR/$DMG_NAME"
  echo "==> Gatekeeper assessment..."
  spctl --assess --type open --context context:primary-signature -vv "$OUT_DIR/$DMG_NAME" || true
else
  echo "==> Skipping Apple Notarization (set NOTARY_PROFILE to enable)."
fi

echo "==> Release artifacts ready in $OUT_DIR:"
ls -lh "$OUT_DIR"
