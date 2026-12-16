# Sourced by build and bundle verification. Pin the Apple certificate class and team.
require_distribution_identity() {
    [[ ${BUDSBAR_TEAM_ID:-} =~ ^[A-Z0-9]{10}$ ]] || {
        echo 'Set BUDSBAR_TEAM_ID to the expected 10-character Team ID.' >&2; return 1;
    }
    case "${BUDSBAR_SIGN_IDENTITY:-}" in
        "Developer ID Application: "?*" ($BUDSBAR_TEAM_ID)") ;;
        *) echo 'Set BUDSBAR_SIGN_IDENTITY to the full Developer ID Application name for this team.' >&2; return 1 ;;
    esac
}

verify_distribution_signature() {
    local target=$1 signature requirement
    require_distribution_identity || return 1
    requirement="anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$BUDSBAR_TEAM_ID\""
    /usr/bin/codesign --verify --strict --all-architectures -R="$requirement" "$target" || return 1
    signature=$(/usr/bin/codesign -dv --verbose=4 "$target" 2>&1) || return 1
    grep -Fxq "Authority=$BUDSBAR_SIGN_IDENTITY" <<< "$signature" &&
        grep -Fxq "TeamIdentifier=$BUDSBAR_TEAM_ID" <<< "$signature" &&
        grep -q '^Timestamp=.' <<< "$signature" &&
        grep -Eq 'flags=.*[(,]runtime[,)]' <<< "$signature" || {
            echo "Invalid distribution identity, timestamp or runtime: $target" >&2; return 1;
        }
}

sparkle_components() {
    local base="$1/Versions/Current"
    printf '%s\n' "$base/XPCServices/Downloader.xpc" "$base/XPCServices/Installer.xpc" \
        "$base/Autoupdate" "$base/Updater.app" "$1"
}
