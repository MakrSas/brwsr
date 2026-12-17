#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
unset DYLD_LIBRARY_PATH DYLD_FALLBACK_LIBRARY_PATH
OUT="$ROOT/dist"
if [[ "${BRWSR_RELEASE_DIR:-0}" == 1 ]]; then OUT="$OUT/Release"; fi
APP="$OUT/brwsr.app"
test -x "$APP/Contents/MacOS/brwsr"
python3 -c 'import ds_store, mac_alias' || {
    echo 'Install the build-only tools per README.md first.' >&2
    exit 1
}
STAGE=$(mktemp -d "$ROOT/.build-package.XXXXXX")
MOUNT="$STAGE/volume"
MOUNTED=false
cleanup() {
    if $MOUNTED; then hdiutil detach "$MOUNT" -quiet || return 1; fi
    # Never recursively remove a still-mounted volume.
    if [[ ! -e "$MOUNT/brwsr.app" ]]; then rm -rf "$STAGE"; fi
}
trap cleanup EXIT
mkdir "$MOUNT"
xcrun swiftc Scripts/Bitmap.swift Scripts/Backdrop.swift -o "$STAGE/backdrop"
"$STAGE/backdrop" "$STAGE/brwsr.rgba"
python3 Scripts/raster.py "$STAGE/brwsr.rgba" "$STAGE/brwsr.tiff" 1440 872
hdiutil create -size 50m -fs HFS+ -volname brwsr -o "$STAGE/installer.dmg"
hdiutil attach -nobrowse -mountpoint "$MOUNT" "$STAGE/installer.dmg"
MOUNTED=true
ditto --noextattr --norsrc "$APP" "$MOUNT/brwsr.app"
ln -s /Applications "$MOUNT/Applications"
mkdir "$MOUNT/.background"
install -m 644 "$STAGE/brwsr.tiff" "$MOUNT/.background/brwsr.tiff"
install -m 644 "$APP/Contents/Resources/AppIcon.icns" "$MOUNT/.VolumeIcon.icns"
xcrun SetFile -a C "$MOUNT"
python3 Scripts/layout.py write "$MOUNT"
hdiutil detach "$MOUNT"
MOUNTED=false
hdiutil convert "$STAGE/installer.dmg" -format UDZO -o "$STAGE/brwsr.dmg"
hdiutil verify "$STAGE/brwsr.dmg"
mkdir -p "$MOUNT"
hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT" "$STAGE/brwsr.dmg"
MOUNTED=true
python3 Scripts/layout.py verify "$MOUNT"
codesign --verify --strict --verbose=2 "$MOUNT/brwsr.app"
python3 Scripts/smoke.py "$MOUNT/brwsr.app"
hdiutil detach "$MOUNT"
MOUNTED=false
mv -f "$STAGE/brwsr.dmg" "$OUT/brwsr.dmg"
(cd "$OUT" && shasum -a 256 brwsr.dmg brwsr.zip > SHA256SUMS)
echo "Verified $OUT/brwsr.dmg and wrote $OUT/SHA256SUMS"
