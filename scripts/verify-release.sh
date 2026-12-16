#!/bin/bash
# Recheck one locally prepared release with the production Keychain identity.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
VERSION=${1:?Usage: bash scripts/verify-release.sh 1.7.0 [asset-directory]}
DIR=${2:-"$ROOT/dist/unified/v$VERSION"}
case "$VERSION" in
    1.7.0) ;;
    *) echo 'Supported release version: 1.7.0' >&2; exit 2 ;;
esac
for FIELD in CFBundleVersion CFBundleShortVersionString; do
    [[ "$(/usr/libexec/PlistBuddy -c "Print :$FIELD" "$ROOT/Resources/Info.plist")" == "$VERSION" ]] || {
        echo "Candidate $FIELD must be $VERSION before verifying release assets." >&2; exit 1;
    }
done
ZIP="$DIR/BudsBar-$VERSION.zip"
DMG="$DIR/OPPO-Earbuds-Mac-Controller-v$VERSION-macOS.dmg"
FEED="$DIR/appcast.xml"
[[ -s "$ZIP" && -s "$DMG" && -s "$FEED" ]] || { echo 'Missing release asset' >&2; exit 1; }
source "$ROOT/scripts/sparkle-paths.sh"
sparkle_paths "$ROOT"
KEY=$("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p)
[[ "$KEY" == "$(tr -d '\r\n' < "$ROOT/Resources/SparklePublicKey.txt")" ]] || {
    echo 'Production public key mismatch' >&2; exit 1;
}
"$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$FEED"
SIGNATURE=$(python3 - "$FEED" "$ZIP" "$VERSION" "$KEY" <<'PY'
import plistlib
from pathlib import Path
import sys
import xml.etree.ElementTree as ET
import zipfile

feed, archive, version, public_key = sys.argv[1:]
namespace = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
items = ET.parse(feed).getroot().findall('channel/item')
if len(items) != 1:
    raise SystemExit('Expected exactly one update in appcast')
item = items[0]
enclosure = item.find('enclosure')
expected_url = (f'https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/'
                f'releases/download/v{version}/BudsBar-{version}.zip')
if enclosure is None or enclosure.get('url') != expected_url:
    raise SystemExit('Appcast download URL mismatch')
if enclosure.get('length') != str(Path(archive).stat().st_size):
    raise SystemExit('Appcast archive length mismatch')
if (item.findtext(namespace + 'version') or enclosure.get(namespace + 'version')) != version:
    raise SystemExit('Appcast version mismatch')
if (item.findtext(namespace + 'shortVersionString') or enclosure.get(namespace + 'shortVersionString')) != version:
    raise SystemExit('Appcast short version mismatch')
signature = enclosure.get(namespace + 'edSignature')
if not signature:
    raise SystemExit('Missing archive signature')
with zipfile.ZipFile(archive) as zipped:
    info = plistlib.loads(zipped.read('OPPO Earbuds Mac Controller.app/Contents/Info.plist'))
for field in ('CFBundleVersion', 'CFBundleShortVersionString'):
    if info.get(field) != version:
        raise SystemExit('Archive version mismatch: ' + field)
if info.get('SUPublicEDKey') != public_key:
    raise SystemExit('Archive public key mismatch')
if info.get('BudsBarUpdateTestBuild') or info.get('BudsBarTestFeedURL'):
    raise SystemExit('Test configuration in release archive')
if info.get('LSMinimumSystemVersion') != '26.0':
    raise SystemExit('Minimum macOS changed')
print(signature)
PY
)
"$SPARKLE_BIN/sign_update" --account "$SPARKLE_ACCOUNT" --verify "$ZIP" "$SIGNATURE"
/usr/bin/hdiutil verify "$DMG" >/dev/null
ZIP_STAGE=$(/usr/bin/mktemp -d)
MOUNT=""
trap 'if [[ -n "$MOUNT" ]]; then /usr/bin/hdiutil detach "$MOUNT" >/dev/null 2>&1 || true; rm -rf "$MOUNT"; fi; rm -rf "$ZIP_STAGE"' EXIT
/usr/bin/ditto -x -k "$ZIP" "$ZIP_STAGE"
# The shared bundle verifier enforces real App Intents metadata as well as updater/signature identity.
bash "$ROOT/scripts/verify-app-bundle.sh" "$ZIP_STAGE/OPPO Earbuds Mac Controller.app" --distribution
MOUNT=$(/usr/bin/mktemp -d)
/usr/bin/hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT" "$DMG" >/dev/null
bash "$ROOT/scripts/verify-app-bundle.sh" "$MOUNT/OPPO Earbuds Mac Controller.app" --distribution
DMG_PLIST="$MOUNT/OPPO Earbuds Mac Controller.app/Contents/Info.plist"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$DMG_PLIST")" == "$KEY" ]] || {
    echo 'DMG public key does not match the signed ZIP and production identity' >&2; exit 1;
}
echo 'Release DMG, signed ZIP and signed appcast verified.'
