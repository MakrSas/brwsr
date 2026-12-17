#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
# Avoid loading libraries from unrelated developer toolchains.
unset DYLD_LIBRARY_PATH DYLD_FALLBACK_LIBRARY_PATH
OUT="$ROOT/dist"
if [[ "${BRWSR_QA:-0}" == 1 ]]; then OUT="$OUT/QA"; fi
if [[ "${BRWSR_RELEASE_DIR:-0}" == 1 ]]; then OUT="$OUT/Release"; fi
CONFIGURATION="${CONFIGURATION:-release}"
mkdir -p "$OUT"
APP_NAME=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$ROOT/Assets/Info.plist")
APP="$OUT/$APP_NAME.app"
if [[ -e "$APP" ]] && ps -axo comm= | grep -Fx "$APP/Contents/MacOS/brwsr" >/dev/null; then
    echo "$APP is running. Close it or select another build directory." >&2
    exit 1
fi
STAGE=$(mktemp -d "$ROOT/.build-package.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
BUNDLE="$STAGE/$APP_NAME.app"
RES="$BUNDLE/Contents/Resources"
mkdir -p "$BUNDLE/Contents/MacOS" "$RES"
swift build -c "$CONFIGURATION" -j "${JOBS:-3}" --product brwsr
BIN=$(swift build -c "$CONFIGURATION" --show-bin-path)
install -m 755 "$BIN/brwsr" "$BUNDLE/Contents/MacOS/brwsr"
if [[ "$CONFIGURATION" == release ]]; then
    # Strip local linker records before signing. They can otherwise include
    # the full path of a developer's checkout and private build directory.
    xcrun strip -S -x "$BUNDLE/Contents/MacOS/brwsr"
fi
install -m 644 Assets/Info.plist "$BUNDLE/Contents/Info.plist"
if [[ "${BRWSR_QA:-0}" == 1 ]]; then
    plutil -replace CFBundleIdentifier -string io.github.makrsas.brwsr.qa "$BUNDLE/Contents/Info.plist"
    plutil -remove CFBundleURLTypes "$BUNDLE/Contents/Info.plist"
fi
mkdir "$RES/QuietReader"
for file in manifest.json popup.js popup.html; do
    install -m 644 "Examples/QuietReader/$file" "$RES/QuietReader/$file"
done
# The macOS 26 compiler cannot open a document marked as requiring
# Icon Composer 27's refractivity feature. Use a disposable compatibility
# copy there. Keep all source SVGs, gradients and appearance variants.
ICON="$ROOT/Assets/AppIcon.icon"
if [[ "$(xcrun --sdk macosx --show-sdk-version | cut -d. -f1)" -lt 27 ]]; then
    ditto --noextattr --norsrc "$ICON" "$STAGE/AppIcon.icon"
    ICON="$STAGE/AppIcon.icon"
    python3 - "$ICON/icon.json" <<'PYTHON'
import json
from pathlib import Path
import sys
doc = Path(sys.argv[1])
icon = json.loads(doc.read_text())
features = icon.get("features", [])
if "refractivity" in features:
    features.remove("refractivity")
    if not features:
        del icon["features"]
    for group in icon.get("groups", []):
        group.pop("refractivity", None)
    doc.write_text(json.dumps(icon))
PYTHON
fi
xcrun actool "$ICON" --compile "$RES" --platform macosx \
    --target-device mac --minimum-deployment-target 15.4 --output-format human-readable-text \
    --app-icon AppIcon --output-partial-info-plist "$STAGE/icons.plist" --warnings --errors
test -s "$RES/Assets.car"
test -s "$RES/AppIcon.icns"
plutil -lint "$BUNDLE/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$BUNDLE"
codesign --verify --strict --verbose=2 "$BUNDLE"
ditto -c -k --norsrc --keepParent "$BUNDLE" "$STAGE/$APP_NAME.zip"
if [[ "$CONFIGURATION" == release ]]; then
    python3 - "$STAGE/$APP_NAME.zip" <<'PYTHON'
import sys
import zipfile
with zipfile.ZipFile(sys.argv[1]) as archive:
    for name in archive.namelist():
        if b"/Users/" in archive.read(name) or name.startswith("__MACOSX/"):
            raise SystemExit(f"Unexpected local build metadata in {name}")
PYTHON
fi
# Only replace this script's generated bundle, never an installed app.
if [[ -e "$APP" ]]; then mv "$APP" "$STAGE/previous.app"; fi
mv "$BUNDLE" "$APP"
mv -f "$STAGE/$APP_NAME.zip" "$OUT/$APP_NAME.zip"
echo "Built $APP"
