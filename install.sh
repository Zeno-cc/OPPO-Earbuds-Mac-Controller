#!/bin/sh
# Downloads the published v1.6.0 DMG and installs it into /Applications.
#   curl -fsSL https://raw.githubusercontent.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/main/install.sh | sh
set -eu

APP="OPPO Earbuds Mac Controller.app"
URL="https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/download/v1.6.0/OPPO-Earbuds-Mac-Controller-v1.6.0-macOS.dmg"
VERSION="1.6.0"
# Explicit repository-only candidate path. The public curl installer stays on 1.6.
LOCAL_DMG=""
if [ "${1:-}" = --candidate ]; then
    [ "$#" = 3 ] && [ -f "$2" ] && [ -n "$3" ] || { echo 'Usage: sh install.sh --candidate file.dmg installation-directory' >&2; exit 2; }
    ROOT=$(cd "$(dirname "$0")" && pwd)
    VERSION=1.7.0
    LOCAL_DMG=$2
    shift 2
fi
DESTINATION=${1:-/Applications}
[ "$#" -le 1 ] || { echo 'Usage: sh install.sh [installation-directory]' >&2; exit 2; }
[ -d "$DESTINATION" ] || { echo "Installation directory does not exist: $DESTINATION" >&2; exit 1; }

CURRENT="$DESTINATION/$APP/Contents/Info.plist"
if [ -f "$CURRENT" ]; then
    current_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$CURRENT")
    case "$current_version:$VERSION" in
        1.6.0:1.7.0|"$VERSION:$VERSION"|1.[0-5].*:*) ;;
        *) echo "Refusing unsupported replacement $current_version → $VERSION" >&2; exit 1 ;;
    esac
fi

TMP=$(mktemp -d)
MOUNT="$TMP/mount"
STAGING=""
NEW_MOVED=0
INSTALLED=0
mkdir -p "$MOUNT"
cleanup() {
    result=$?
    trap - EXIT
    if [ "$INSTALLED" = 0 ] && [ "$NEW_MOVED" = 1 ]; then
        rm -rf "$DESTINATION/$APP"
    fi
    if [ "$INSTALLED" = 0 ] && [ -n "$STAGING" ] && [ -d "$STAGING/previous.app" ]; then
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
    [ "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$plist")" = 'chxgDHUhLhcw1xtYUoAtEgFdxYAQppGxNavRHTO42qI=' ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$plist")" = 'https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/latest/download/appcast.xml' ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :SUVerifyUpdateBeforeExtraction' "$plist")" = true ]
    [ -x "$candidate/Contents/MacOS/BudsBar" ]
    file -b "$candidate/Contents/MacOS/BudsBar" | grep -q 'Mach-O.*executable'
    for asset in Assets.car AppIcon.icns Sparkle-LICENSE.txt; do
        [ -s "$candidate/Contents/Resources/$asset" ]
    done
    [ -x "$candidate/Contents/Frameworks/Sparkle.framework/Sparkle" ]
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$candidate/Contents/Frameworks/Sparkle.framework/Resources/Info.plist")" = 2.9.6 ]
    codesign --verify --deep --strict "$candidate"
    if [ -n "$LOCAL_DMG" ]; then
        bash "$ROOT/scripts/verify-app-bundle.sh" "$candidate" --distribution || exit "$?"
    fi
}

if [ -n "$LOCAL_DMG" ]; then
    IMAGE=$LOCAL_DMG
else
    echo "Downloading ${APP}..."
    IMAGE="$TMP/app.dmg"
    curl -fsSL "$URL" -o "$IMAGE"
fi
hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT" "$IMAGE" >/dev/null

echo 'Validating the downloaded App…'
validate_app "$MOUNT/$APP"
STAGING=$(mktemp -d "$DESTINATION/.budsbar-install.XXXXXX")
ditto "$MOUNT/$APP" "$STAGING/new.app"
validate_app "$STAGING/new.app"
if [ -e "$DESTINATION/$APP" ]; then
    mv "$DESTINATION/$APP" "$STAGING/previous.app"
fi
mv "$STAGING/new.app" "$DESTINATION/$APP"
NEW_MOVED=1
# Only the previously published 1.6 build needs legacy quarantine handling.
if [ "$VERSION" = 1.6.0 ]; then
    xattr -dr com.apple.quarantine "$DESTINATION/$APP"
fi
open "$DESTINATION/$APP"
INSTALLED=1
echo "Installed to $DESTINATION."
