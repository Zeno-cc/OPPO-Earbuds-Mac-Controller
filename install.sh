#!/bin/sh
# Downloads the published v1.6.0 DMG and installs it into /Applications.
#   curl -fsSL https://raw.githubusercontent.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/main/install.sh | sh
set -eu

APP="OPPO Earbuds Mac Controller.app"
URL="https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/download/v1.6.0/OPPO-Earbuds-Mac-Controller-v1.6.0-macOS.dmg"
VERSION="1.6.0"
DESTINATION=${1:-/Applications}
[ "$#" -le 1 ] || { echo 'Usage: sh install.sh [installation-directory]' >&2; exit 2; }
[ -d "$DESTINATION" ] || { echo "Installation directory does not exist: $DESTINATION" >&2; exit 1; }

TMP=$(mktemp -d)
MOUNT="$TMP/mount"
STAGING=""
OLD_MOVED=0
INSTALLED=0
mkdir -p "$MOUNT"
cleanup() {
    result=$?
    trap - EXIT
    if [ "$OLD_MOVED" = 1 ] && [ "$INSTALLED" = 0 ]; then
        rm -rf "$DESTINATION/$APP"
        if ! mv "$STAGING/previous.app" "$DESTINATION/$APP"; then
            echo "Could not restore the previous App. Recover it from: $STAGING/previous.app" >&2
            STAGING=""
            result=1
        fi
    fi
    hdiutil detach "$MOUNT" >/dev/null 2>&1 || true
    [ -z "$STAGING" ] || rm -rf "$STAGING"
    rm -rf "$TMP"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

validate_app() {
    candidate=$1
    plist="$candidate/Contents/Info.plist"
    plutil -lint "$plist" >/dev/null
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = com.aniketbudhwani.budsbar ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist")" = BudsBar ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundlePackageType' "$plist")" = APPL ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist")" = 26.0 ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")" = "$VERSION" ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")" = "$VERSION" ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :SURequireSignedFeed' "$plist")" = true ]
    [ -n "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$plist")" ]
    [ -x "$candidate/Contents/MacOS/BudsBar" ]
    file -b "$candidate/Contents/MacOS/BudsBar" | grep -q 'Mach-O.*executable'
    for asset in Assets.car AppIcon.icns Sparkle-LICENSE.txt; do
        [ -s "$candidate/Contents/Resources/$asset" ]
    done
    [ -x "$candidate/Contents/Frameworks/Sparkle.framework/Sparkle" ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$candidate/Contents/Frameworks/Sparkle.framework/Resources/Info.plist")" = 2.9.6 ]
    codesign --verify --deep --strict "$candidate"
}

echo "Downloading ${APP}..."
curl -fsSL "$URL" -o "$TMP/app.dmg"
hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT" "$TMP/app.dmg" >/dev/null

echo 'Validating the downloaded App…'
validate_app "$MOUNT/$APP"
STAGING=$(mktemp -d "$DESTINATION/.budsbar-install.XXXXXX")
ditto "$MOUNT/$APP" "$STAGING/new.app"
validate_app "$STAGING/new.app"
if [ -e "$DESTINATION/$APP" ]; then
    mv "$DESTINATION/$APP" "$STAGING/previous.app"
    OLD_MOVED=1
fi
mv "$STAGING/new.app" "$DESTINATION/$APP"

# The build is ad-hoc signed, so Gatekeeper would otherwise refuse a downloaded copy.
xattr -dr com.apple.quarantine "$DESTINATION/$APP"
INSTALLED=1

echo "Installed to $DESTINATION. Launching…"
open "$DESTINATION/$APP"
