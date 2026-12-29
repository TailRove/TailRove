#!/bin/bash
# Prepare the app ticket before copying the bundle into the Finder image.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
[[ $# == 1 && "$1" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc\.[1-9][0-9]*)?$ ]] || exit 2
source scripts/developer-id.sh
source scripts/notary-request.sh
base="$PWD/.build/developer-id/$1"
app="$base/TailRove.app"
[[ "$(plutil -extract ViewerReleaseVersion raw "$app/Contents/Info.plist")" == "$1" ]]
verify_developer_app "$app"
out="$base/app-notary"
mkdir -p "$out"
work="$out/.notary-lock"
mkdir "$work" || { echo "Check for an active app submission." >&2; exit 1; }
trap 'rm -rf "$work"' EXIT
archive="$out/TailRove-$1.zip"
if ! xcrun stapler validate "$app" >/dev/null 2>&1; then
    # A timeout must resume the original ZIP, including its exact metadata.
    code_hash=$(codesign -dv --verbose=4 "$app" 2>&1 | sed -n 's/^CDHash=//p')
    [[ "$code_hash" =~ ^[a-fA-F0-9]{40}$ ]]
    if [[ ! -e "$archive" ]]; then
        [[ ! -e "$out/submitted.sha256" ]] || { echo "Missing submitted app archive." >&2; exit 1; }
        ditto -c -k --keepParent "$app" "$work/app.zip"
        printf '%s\n' "$code_hash" > "$out/app.cdhash"
        mv "$work/app.zip" "$archive"
    elif [[ "$code_hash" != "$(cat "$out/app.cdhash")" ]]; then
        echo "The app changed after preparing the notarization archive." >&2
        exit 1
    fi
    notarize_payload "$archive" "$out" "$work"
    xcrun stapler staple "$app"
fi
verify_stapled_app "$app"
rm -f "$archive"
