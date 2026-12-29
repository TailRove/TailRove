#!/bin/bash
# Notarize the signed DMG containing the already stapled app. Never publish or install it here.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
[[ $# == 1 && "$1" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc\.[1-9][0-9]*)?$ ]] || exit 2
source scripts/developer-id.sh
version=$1
signer=$(developer_identity)
source scripts/notary-request.sh
out="$PWD/.build/developer-id/$version"
name="TailRove-$version-arm64-notarized.dmg"
image="$out/$name"
app="$out/TailRove.app"
[[ -s "$image" && ! -e "$out/verified" ]] || { echo "Missing candidate or already finalized." >&2; exit 1; }
[[ "$(plutil -extract ViewerReleaseVersion raw "$app/Contents/Info.plist")" == "$version" ]]
verify_stapled_app "$app"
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
    verify_stapled_app "$work/volume/TailRove.app"
    codesign --verify --strict -R="cdhash H\"$expected\"" "$work/volume/TailRove.app"
    hdiutil detach -quiet "$work/volume"
    mounted=false
}
check_contents "$image"
digest=$(shasum -a 256 "$image" | cut -d' ' -f1)
notarize_payload "$image" "$out" "$work"
mkdir "$work/verified"
final="$work/verified/$name"
cp "$image" "$final"
[[ "$(shasum -a 256 "$final" | cut -d' ' -f1)" == "$digest" ]]
xcrun stapler staple "$final"
xcrun stapler validate "$final"
verify_developer_image "$final" "$signer"
spctl --assess --type open --context context:primary-signature --verbose=2 "$final"
check_contents "$final"
scripts/test-release-image.sh --developer-id "$app" "$final" "$version" "$signer"
(cd "$work/verified"; shasum -a 256 "$name" > "$name.sha256"; shasum -a 256 -c "$name.sha256")
mv "$work/verified" "$out/verified"
echo "Verified private image and checksum in $out/verified"
