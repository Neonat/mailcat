#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

mkdir -p .build/cache .build/module-cache dist
export CLANG_MODULE_CACHE_PATH="$ROOT_DIR/.build/module-cache"
export SWIFTPM_CACHE_PATH="$ROOT_DIR/.build/cache"

swift build -c release --disable-sandbox --cache-path "$ROOT_DIR/.build/cache"

BUILD_DIR="$(mktemp -d "$ROOT_DIR/dist/build.XXXXXX")"
APP_DIR="$BUILD_DIR/Mailcat.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICONSET_DIR="$BUILD_DIR/Mailcat.iconset"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$ICONSET_DIR"
cp "$ROOT_DIR/.build/release/mailcat" "$MACOS_DIR/mailcat"
if [[ -f "$ROOT_DIR/Config/google-client.json" ]]; then
  cp "$ROOT_DIR/Config/google-client.json" "$RESOURCES_DIR/google-client.json"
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
