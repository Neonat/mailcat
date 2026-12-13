#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

MODE="${1:---local}"
case "$MODE" in
  --local|--preview|--release) ;;
  *) echo "Usage: $0 [--local|--preview|--release]" >&2; exit 2 ;;
esac
if [[ "$MODE" == --release ]]; then
  if [[ "${DEVELOPER_ID_APPLICATION:-}" != "Developer ID Application: "* || -z "${NOTARY_PROFILE:-}" ]]; then
    echo "A release needs DEVELOPER_ID_APPLICATION and NOTARY_PROFILE. See docs/release.md." >&2
    exit 1
  fi
fi

if [[ "$MODE" != --local ]]; then
  CONFIG="$ROOT_DIR/Config/google-macos.plist"
  if [[ ! -f "$CONFIG" ]]; then
    echo "Missing Config/google-macos.plist. See docs/release.md." >&2
    exit 1
  fi
  BUNDLE_ID="io.github.neonat.mailcat"
  CLIENT_ID="$(plutil -extract CLIENT_ID raw "$CONFIG")"
  SCHEME="$(plutil -extract REVERSED_CLIENT_ID raw "$CONFIG")"
  if [[ "$(plutil -extract BUNDLE_ID raw "$CONFIG")" != "$BUNDLE_ID" ||
        ! "$CLIENT_ID" =~ ^[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$ ||
        "$SCHEME" != "com.googleusercontent.apps.${CLIENT_ID%%.*}" ]]; then
    echo "The Google client, callback scheme or bundle ID does not match Mailcat." >&2
    exit 1
  fi
fi

mkdir -p .build/cache .build/module-cache dist
export CLANG_MODULE_CACHE_PATH="$ROOT_DIR/.build/module-cache"
export SWIFTPM_CACHE_PATH="$ROOT_DIR/.build/cache"

BUILD_DIR="$(mktemp -d "$ROOT_DIR/dist/build.XXXXXX")"
APP_DIR="$BUILD_DIR/Mailcat.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICONSET_DIR="$BUILD_DIR/Mailcat.iconset"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$ICONSET_DIR"
SWIFT_ARGS=(-c release --disable-sandbox --cache-path "$ROOT_DIR/.build/cache")
if [[ "$MODE" == --local ]]; then
  swift build "${SWIFT_ARGS[@]}"
  cp "$(swift build "${SWIFT_ARGS[@]}" --show-bin-path)/mailcat" "$MACOS_DIR/mailcat"
  if [[ -f "$ROOT_DIR/Config/google-client.json" ]]; then
    cp "$ROOT_DIR/Config/google-client.json" "$RESOURCES_DIR/google-client.json"
  fi
else
  # Start with an empty app. Never copy Config or merge a previous development bundle.
  for ARCH in arm64 x86_64; do
    TRIPLE="$ARCH-apple-macosx14.0"
    swift build "${SWIFT_ARGS[@]}" --triple "$TRIPLE" --product mailcat
    BIN_DIR="$(swift build "${SWIFT_ARGS[@]}" --triple "$TRIPLE" --show-bin-path)"
    cp "$BIN_DIR/mailcat" "$BUILD_DIR/mailcat-$ARCH"
  done
  lipo -create "$BUILD_DIR/mailcat-arm64" "$BUILD_DIR/mailcat-x86_64" -output "$MACOS_DIR/mailcat"
  lipo "$MACOS_DIR/mailcat" -verify_arch arm64 x86_64
fi

for SIZE in 16 32 128 256 512; do
  DOUBLE_SIZE=$((SIZE * 2))
  sips -z "$SIZE" "$SIZE" "$ROOT_DIR/Assets/mailcat-logo-cat-slim.png" \
    --out "$ICONSET_DIR/icon_${SIZE}x${SIZE}.png" >/dev/null
  sips -z "$DOUBLE_SIZE" "$DOUBLE_SIZE" "$ROOT_DIR/Assets/mailcat-logo-cat-slim.png" \
    --out "$ICONSET_DIR/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/Mailcat.icns"

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>mailcat</string>
  <key>CFBundleIdentifier</key><string>local.mailcat</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>Mailcat</string>
  <key>CFBundleDisplayName</key><string>Mailcat</string>
  <key>CFBundleIconFile</key><string>Mailcat.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

if [[ "$MODE" != --local ]]; then
  INFO="$CONTENTS_DIR/Info.plist"
  plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$INFO"
  plutil -insert GIDClientID -string "$CLIENT_ID" "$INFO"
  plutil -insert CFBundleURLTypes -json '[{"CFBundleTypeRole":"Editor","CFBundleURLSchemes":[]}]' "$INFO"
  plutil -insert CFBundleURLTypes.0.CFBundleURLSchemes.0 -string "$SCHEME" "$INFO"
  plutil -lint "$INFO"
  if [[ -n "$(find "$CONTENTS_DIR" -type f ! -path "$INFO" ! -path "$MACOS_DIR/mailcat" ! -path "$RESOURCES_DIR/Mailcat.icns" -print -quit)" ]]; then
    echo "Unexpected files in the distribution bundle. Stopping before signing." >&2
    exit 1
  fi

  if [[ "$MODE" == --release ]]; then
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$APP_DIR"
    codesign --verify --strict "$APP_DIR"
    ditto -c -k --keepParent "$APP_DIR" "$BUILD_DIR/submission.zip"
    xcrun notarytool submit "$BUILD_DIR/submission.zip" --keychain-profile "$NOTARY_PROFILE" \
      --wait --output-format json > "$BUILD_DIR/notarization.json"
    if [[ "$(plutil -extract status raw "$BUILD_DIR/notarization.json")" != Accepted ]]; then
      echo "Notarization failed. See $BUILD_DIR/notarization.json." >&2
      exit 1
    fi
    xcrun stapler staple "$APP_DIR"
    xcrun stapler validate "$APP_DIR"
    spctl --assess --type execute "$APP_DIR"
    OUTPUT="$ROOT_DIR/dist/release"
    ZIP="Mailcat.zip"
  else
    codesign --force --options runtime --sign - "$APP_DIR"
    OUTPUT="$ROOT_DIR/dist/preview"
    ZIP="Mailcat-Preview.zip"
    echo "Local preview only. This app has no Developer ID signature or notarization."
  fi
  codesign --verify --strict "$APP_DIR"
  ditto -c -k --keepParent "$APP_DIR" "$BUILD_DIR/$ZIP"
  (cd "$BUILD_DIR" && shasum -a 256 "$ZIP" > "$ZIP.sha256")
  mkdir -p "$OUTPUT"
  if [[ -e "$OUTPUT/Mailcat.app" ]]; then
    mv "$OUTPUT/Mailcat.app" "$BUILD_DIR/previous.app"
  fi
  mv "$APP_DIR" "$BUILD_DIR/$ZIP" "$BUILD_DIR/$ZIP.sha256" "$OUTPUT/"
  echo "Built $OUTPUT/$ZIP"
  exit 0
fi

codesign --force --sign - "$APP_DIR"
codesign --verify --strict "$APP_DIR"

DESTINATION="$ROOT_DIR/dist/Mailcat.app"
if [[ -e "$DESTINATION" ]]; then
  mv "$DESTINATION" "$BUILD_DIR/previous.app"
fi
LEGACY_DESTINATION="$ROOT_DIR/dist/Mail Sorter.app"
if [[ -e "$LEGACY_DESTINATION" ]]; then
  mv "$LEGACY_DESTINATION" "$BUILD_DIR/previous-name.app"
fi
mv "$APP_DIR" "$DESTINATION"
echo "Built $DESTINATION"
