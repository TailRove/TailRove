#!/bin/bash
# Stage both channels together. A draft cannot replace the live latest feed.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
[[ $# == 2 && $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && -s "$2" ]] || exit 2
version=$1
notes=$2
out=".build/developer-id/$version/verified"
legacy="TailRove-$version-arm64.dmg"
modern="TailRove-$version-arm64-notarized.dmg"
source scripts/developer-id.sh
original=$(scripts/release-signing.sh)
developer=$(developer_identity)
identifier=com.mriverodorta.TailRemoteClient
work=$(mktemp -d /private/tmp/TailRove-draft.XXXXXXXX)
mounted=false
cleanup() {
    if $mounted; then hdiutil detach -quiet "$work/mount" || return 1; fi
    rm -rf "$work"
}
trap cleanup EXIT
for image in "$modern" "$legacy"; do
    (cd "$out"; [[ "$(shasum -a 256 "$image")" == "$(cat "$image.sha256")" ]])
done
verify_developer_image "$out/$modern" "$developer"
xcrun stapler validate "$out/$modern"
spctl --assess --type open --context context:primary-signature "$out/$modern"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$work/mount" "$out/$modern"
mounted=true
verify_stapled_app "$work/mount/TailRove.app"
[[ "$(plutil -extract ViewerReleaseVersion raw "$work/mount/TailRove.app/Contents/Info.plist")" == "$version" ]]
hdiutil detach -quiet "$work/mount"
mounted=false
codesign --verify --strict -R="identifier \"$identifier.release\" and certificate leaf = H\"$original\"" "$out/$legacy"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$work/mount" "$out/$legacy"
mounted=true
app="$work/mount/TailRove.app"
codesign --verify --deep --strict -R="identifier \"$identifier\" and certificate leaf = H\"$original\"" "$app"
[[ "$(plutil -extract ViewerReleaseVersion raw "$app/Contents/Info.plist")" == "$version" ]]
[[ "$(plutil -extract ViewerSigningTransition raw "$app/Contents/Info.plist")" == true ]]
cmp "$app/Contents/Resources/Signed.dmg" "$out/$modern"
hdiutil detach -quiet "$work/mount"
mounted=false
[[ "$(git rev-parse "v$version^{commit}")" == "$(git rev-parse HEAD)" ]]
repo=TailRove/TailRove
if [[ "${TAILROVE_MIGRATION_FEED:-}" == 1 ]]; then
    [[ "$version" == 1.10.3 ]] || { echo "Keep the original feed fixed at 1.10.3." >&2; exit 1; }
    repo=mriverodorta/TailRove
fi
gh release create "v$version" --repo "$repo" --draft --verify-tag --notes-file "$notes" \
    --title "TailRove $version" "$out/$modern#Download TailRove for Mac (Apple silicon)" "$out/$modern.sha256#SHA-256 · Mac installer" \
    "$out/$legacy#Automatic updates only · Legacy versions" "$out/$legacy.sha256#SHA-256 · Automatic update package"
