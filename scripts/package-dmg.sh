#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

source "$ROOT_DIR/scripts/signing.sh"
SIGN_IDENTITY="$(marka_sign_identity)"
NOTARIZE=0
if marka_is_developer_id "$SIGN_IDENTITY" && [[ "${MARKA_NOTARIZE:-1}" != "0" ]]; then
    NOTARIZE=1
    # Fail before the (long) universal build when notarization credentials are missing.
    marka_notary_args >/dev/null
fi
export MARKA_SIGN_IDENTITY="$SIGN_IDENTITY"

UNIVERSAL="${UNIVERSAL:-1}" "$ROOT_DIR/scripts/build-app.sh" release

OUT_DIR="$ROOT_DIR/build"
APP_BUNDLE="$OUT_DIR/Marka.app"
ZIP_PATH="$OUT_DIR/Marka-macos.zip"
DMG_PATH="$OUT_DIR/Marka.dmg"
SUMS_PATH="$OUT_DIR/SHA256SUMS.txt"

rm -f "$ZIP_PATH" "$DMG_PATH" "$SUMS_PATH"

echo "==> Creating disk image ${DMG_PATH}…"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

ditto "$APP_BUNDLE" "$STAGE_DIR/Marka.app"
ln -s /Applications "$STAGE_DIR/Applications"
# The hands-on tutorial next to the app: open Marka.md in Marka to learn it in a few minutes.
mkdir -p "$STAGE_DIR/Marka Tutorial"
cp "$ROOT_DIR/documents/Marka.md" "$STAGE_DIR/Marka Tutorial/"
ditto --norsrc --noextattr --noqtn "$ROOT_DIR/documents/assets" "$STAGE_DIR/Marka Tutorial/assets"
find "$STAGE_DIR/Marka Tutorial" -name .DS_Store -delete

hdiutil create \
    -volname "Marka" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null

if marka_is_developer_id "$SIGN_IDENTITY"; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
    codesign --verify --strict "$DMG_PATH"
fi
if [[ "$NOTARIZE" == "1" ]]; then
    # Notarizing the DMG also notarizes the app inside it, so both tickets can be stapled; the
    # stapled app then goes into the ZIP (Gatekeeper accepts it offline too).
    marka_notarize "$DMG_PATH"
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler staple "$APP_BUNDLE"
    spctl --assess --type execute --verbose=2 "$APP_BUNDLE"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH"
elif marka_is_developer_id "$SIGN_IDENTITY"; then
    echo "warning: Developer ID signed but NOT notarized (MARKA_NOTARIZE=0) - do not publish this build" >&2
fi

echo "==> Creating archive ${ZIP_PATH}…"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "==> Generating SHA-256 checksums…"
(
    cd "$OUT_DIR"
    shasum -a 256 "Marka.dmg" "Marka-macos.zip" > "SHA256SUMS.txt"
)

cat "$SUMS_PATH"
echo "==> Release artifacts ready in ${OUT_DIR}:"
echo "    - ${DMG_PATH}"
echo "    - ${ZIP_PATH}"
echo "    - ${SUMS_PATH}"
