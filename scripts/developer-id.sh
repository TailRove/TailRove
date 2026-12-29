#!/bin/bash
# Shared by the local distribution steps. Keep credentials in Keychain.
set -euo pipefail

developer_team() {
    if [[ ! ${TAILROVE_TEAM_ID:-} =~ ^[A-Z0-9]{10}$ ]]; then
        echo "Set TAILROVE_TEAM_ID to your ten-character Apple Developer team ID." >&2
        return 1
    fi
}

developer_identity() {
    developer_team || return 1
    local hash
    hash=$(/usr/bin/security find-identity -v -p codesigning "$HOME/Library/Keychains/login.keychain-db" |
        awk -F'"' -v team="$TAILROVE_TEAM_ID" -v pick="${TAILROVE_DEVELOPER_SHA1:-}" '
            $2 ~ /^Developer ID Application: / && $2 ~ (" \\(" team "\\)$") {
                split($1, a, " ")
                if (!pick || toupper(pick) == toupper(a[2])) print a[2]
            }' | sort -u)
    if [[ ! "$hash" =~ ^[[:xdigit:]]{40}$ ]]; then
        echo "Expected one valid Developer ID Application identity for the selected team in login Keychain. Specify TAILROVE_DEVELOPER_SHA1 if renewing." >&2
        return 1
    fi
    printf '%s\n' "$hash"
}

developer_rule() {
    developer_team || return 1
    # Apple's Developer ID CA and Developer ID Application certificate extensions.
    printf 'identifier "%s" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "%s"' "$1" "$TAILROVE_TEAM_ID"
}

verify_developer_app() {
    local app=$1 rule item details signer entitlements
    signer=$(developer_identity) || return 1
    rule=$(developer_rule com.mriverodorta.TailRemoteClient)
    /usr/bin/codesign --verify --deep --strict -R="$rule" "$app" || return 1
    for item in "$app" "$app/Contents/Frameworks/WebRTC.framework"; do
        /usr/bin/codesign --verify --strict -R="certificate leaf = H\"$signer\"" "$item" || return 1
        details=$(/usr/bin/codesign -d --verbose=4 "$item" 2>&1)
        grep -Fqx "TeamIdentifier=$TAILROVE_TEAM_ID" <<< "$details" || return 1
        grep -q '^Timestamp=' <<< "$details" || { echo "Missing secure timestamp" >&2; return 1; }
        grep -Eq 'flags=.*runtime' <<< "$details" || { echo "Missing hardened runtime" >&2; return 1; }
        # This distribution path does not provision capabilities. Reject debug or
        # library-validation exceptions instead of inheriting a development profile.
        entitlements=$(/usr/bin/codesign -d --entitlements - "$item" 2>/dev/null) || return 1
        if [[ -n "$entitlements" ]]; then
            echo "Unexpected entitlements in the base Developer ID build." >&2
            return 1
        fi
    done
    [[ ! -e "$app/Contents/embedded.provisionprofile" ]] || return 1
}

verify_stapled_app() {
    verify_developer_app "$1" || return 1
    xcrun stapler validate "$1" || return 1
    spctl --assess --type execute --verbose=2 "$1" || return 1
    syspolicy_check distribution "$1"
}

verify_developer_image() {
    local image=$1 signer=$2 rule
    rule=$(developer_rule com.mriverodorta.TailRemoteClient.release)
    /usr/bin/codesign --verify --strict -R="($rule) and certificate leaf = H\"$signer\"" "$image" || return 1
    /usr/bin/codesign -d --verbose=4 "$image" 2>&1 | grep '^Timestamp=' >/dev/null
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    [[ $# == 0 ]] || exit 2
    developer_identity
fi
