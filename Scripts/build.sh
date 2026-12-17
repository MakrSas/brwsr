#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
CONFIGURATION="${CONFIGURATION:-release}"
mkdir -p "$ROOT/dist"
APP_NAME=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$ROOT/Assets/Info.plist")
APP="$ROOT/dist/$APP_NAME.app"
STAGE=$(mktemp -d "$ROOT/.build-package.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
BUNDLE="$STAGE/$APP_NAME.app"
RES="$BUNDLE/Contents/Resources"
mkdir -p "$BUNDLE/Contents/MacOS" "$RES" "$STAGE/raster"
swift build -c "$CONFIGURATION" -j "${JOBS:-3}" --product brwsr
BIN=$(swift build -c "$CONFIGURATION" --show-bin-path)
install -m 755 "$BIN/brwsr" "$BUNDLE/Contents/MacOS/brwsr"
install -m 644 Assets/Info.plist "$BUNDLE/Contents/Info.plist"
mkdir "$RES/QuietReader"
for file in manifest.json popup.js popup.html; do
    install -m 644 "Examples/QuietReader/$file" "$RES/QuietReader/$file"
done
# Compile the original layered Icon Composer document. Also rasterize the
# catalog from the bundle for a real multi-resolution pre-Tahoe .icns.
xcrun actool "$ROOT/Assets/AppIcon.icon" --compile "$RES" --platform macosx \
    --target-device mac --minimum-deployment-target 15.4 --output-format human-readable-text --warnings --errors
test -s "$RES/Assets.car"
xcrun swiftc Scripts/Bitmap.swift Scripts/Icon.swift -o "$STAGE/render-icon"
"$STAGE/render-icon" "$BUNDLE" "$STAGE/raster"
python3 Scripts/raster.py "$STAGE/raster" "$RES/AppIcon.icns"
plutil -lint "$BUNDLE/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$BUNDLE"
codesign --verify --strict --verbose=2 "$BUNDLE"
# Only replace this script's generated bundle, never an installed app.
if [[ -e "$APP" ]]; then mv "$APP" "$STAGE/previous.app"; fi
mv "$BUNDLE" "$APP"
ditto -c -k --norsrc --keepParent "$APP" "$ROOT/dist/$APP_NAME.zip"
echo "Built $APP"
