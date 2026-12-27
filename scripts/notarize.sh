#!/bin/bash
# Submit only the signed outer container. Never publish or install it here.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
[[ $# == 1 && "$1" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc\.[1-9][0-9]*)?$ ]] || exit 2
source scripts/developer-id.sh
version=$1
signer=$(developer_identity)
profile=${TAILROVE_NOTARY_PROFILE:-TailRove-Notary}
out="$PWD/.build/developer-id/$version"
name="TailRove-$version-arm64-notarized.dmg"
image="$out/$name"
app="$out/TailRove.app"
[[ -s "$image" && ! -e "$out/verified" ]] || { echo "Missing candidate or already finalized." >&2; exit 1; }
[[ "$(plutil -extract ViewerReleaseVersion raw "$app/Contents/Info.plist")" == "$version" ]]
verify_developer_app "$app"
verify_developer_image "$image" "$signer"
mkdir "$out/.notary-lock" || { echo "Check for an active submission." >&2; exit 1; }
work="$out/.notary-lock"
mounted=false
cleanup() {
    if $mounted; then hdiutil detach -quiet "$work/volume" || return 1; fi
    rm -rf "$work"
}
trap cleanup EXIT
check_contents() {
    local expected
    expected=$(codesign -d --verbose=4 "$app" 2>&1 | sed -n 's/^CDHash=//p')
    [[ "$expected" =~ ^[a-fA-F0-9]{40}$ ]]
    hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$work/volume" "$1"
    mounted=true
    verify_developer_app "$work/volume/TailRove.app"
    codesign --verify --strict -R="cdhash H\"$expected\"" "$work/volume/TailRove.app"
    if [[ $2 == stapled ]]; then
        spctl --assess --type execute --verbose=2 "$work/volume/TailRove.app"
    fi
    hdiutil detach -quiet "$work/volume"
    mounted=false
}
check_contents "$image" candidate
receipt="$out/notary-submission.json"
digest=$(shasum -a 256 "$image" | cut -d' ' -f1)
if [[ ! -e "$receipt" ]]; then
    [[ ! -e "$out/submitted.sha256" ]] || {
        echo "Submission interrupted. Check notarytool history before retrying." >&2; exit 1;
    }
    xcrun notarytool history --keychain-profile "$profile" --output-format json >/dev/null
    printf '%s\n' "$digest" > "$out/submitted.sha256"
    xcrun notarytool submit "$image" --keychain-profile "$profile" --no-wait --output-format json > "$receipt"
fi
[[ "$digest" == "$(cat "$out/submitted.sha256")" ]] || { echo "Submitted image changed." >&2; exit 1; }
id=$(plutil -extract id raw "$receipt")
[[ "$id" =~ ^[a-fA-F0-9-]{36}$ ]] || exit 1
echo "Waiting for Apple. Run this command again to resume after a timeout."
if ! xcrun notarytool wait "$id" --keychain-profile "$profile" --timeout 15m --output-format json > "$work/result.json"; then
    xcrun notarytool info "$id" --keychain-profile "$profile" --output-format json > "$work/result.json"
fi
mv "$work/result.json" "$out/notary-result.json"
[[ "$(plutil -extract id raw "$out/notary-result.json")" == "$id" ]]
status=$(plutil -extract status raw "$out/notary-result.json")
if [[ "$status" == "In Progress" ]]; then
    echo "Apple is still processing the submission. Rerun to resume." >&2
    exit 1
elif [[ "$status" != Accepted ]]; then
    xcrun notarytool log "$id" --keychain-profile "$profile" > "$out/notary-log.json"
    echo "Apple did not accept the image. Review the private notary log." >&2
    exit 1
fi
mkdir "$work/verified"
final="$work/verified/$name"
cp "$image" "$final"
[[ "$(shasum -a 256 "$final" | cut -d' ' -f1)" == "$digest" ]]
xcrun stapler staple "$final"
xcrun stapler validate "$final"
verify_developer_image "$final" "$signer"
spctl --assess --type open --context context:primary-signature --verbose=2 "$final"
check_contents "$final" stapled
scripts/test-release-image.sh --developer-id "$app" "$final" "$version" "$signer"
(cd "$work/verified"; shasum -a 256 "$name" > "$name.sha256"; shasum -a 256 -c "$name.sha256")
mv "$work/verified" "$out/verified"
echo "Verified private image and checksum in $out/verified"
