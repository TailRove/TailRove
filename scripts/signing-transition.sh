#!/bin/bash
# Every stable version includes a new legacy envelope around that version's
# final stapled image. No older bridge, fallback URL or intermediate tag needed.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
[[ $# == 1 && $1 =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || exit 2
version=$1
out=".build/developer-id/$version"
verified="$out/verified"
name="TailRove-$version-arm64"
legacy="$name.dmg"
modern="$name-notarized.dmg"
[[ ! -e "$verified/$legacy" && ! -e "$verified/$legacy.sha256" ]]
source scripts/developer-id.sh
original=$(scripts/release-signing.sh)
developer=$(developer_identity)
identifier=com.mriverodorta.TailRemoteClient
(cd "$verified"; shasum -a 256 -c "$modern.sha256")
image="$verified/$modern"
verify_developer_image "$image" "$developer"
xcrun stapler validate "$image"
spctl --assess --type open --context context:primary-signature "$image"
verify_developer_app "$out/TailRove.app"
plist="$out/TailRove.app/Contents/Info.plist"
[[ "$(plutil -extract ViewerPreviousSigner raw "$plist")" == "$original" ]]
[[ "$(plutil -extract ViewerReleaseVersion raw "$plist")" == "$version" ]]
build=$(plutil -extract ViewerBuildTime raw "$plist")
[[ "$build" =~ ^[1-9][0-9]+$ ]]
work=$(mktemp -d /private/tmp/TailRove-envelope.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
source scripts/core.sh
compile_core -Osize
app="$work/volume/TailRove.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc "${core_module[@]}" -D PUBLIC_RELEASE -D SIGNING_TRANSITION -swift-version 6 -warnings-as-errors \
    -target arm64-apple-macosx14.0 -module-cache-path "${VIEWER_MODULE_CACHE:-$work/modules}" \
    -Osize -whole-module-optimization -Xlinker -dead_strip Sources/ViewerUpdate.swift scripts/SigningTransition.swift \
    -o "$app/Contents/MacOS/TailRove"
cp -X "$plist" "$app/Contents/Info.plist"
plist="$app/Contents/Info.plist"
plutil -remove ViewerPreviousSigner "$plist"
plutil -replace CFBundleVersion -string "$((build-1))" "$plist"
plutil -replace ViewerBuildTime -integer "$((build-1))" "$plist"
plutil -insert ViewerSigningTransition -bool true "$plist"
plutil -insert ViewerImageDigest -string "$(shasum -a 256 "$image" | cut -d' ' -f1)" "$plist"
plutil -insert ViewerImageRule -string "($(developer_rule "$identifier.release")) and certificate leaf = H\"$developer\"" "$plist"
plutil -insert ViewerApplicationRule -string "($(developer_rule "$identifier")) and certificate leaf = H\"$developer\"" "$plist"
cp -X "$image" "$app/Contents/Resources/Signed.dmg"
cp -X "$out/TailRove.app/Contents/Resources/AppIcon.icns" "$app/Contents/Resources/"
scripts/install-notices.sh "$app/Contents/Resources"
cp LICENSE "$work/volume/LICENSE.txt"
cp "Licensing/Third Party Notices.txt" "$work/volume/"
printf 'Automatic signing transition only. For a new installation, use %s.\nTailRove %s, AGPL-3.0-only. Provided without warranty.\nSource: https://github.com/mriverodorta/TailRove/tree/v%s\n' "$modern" "$version" "$version" > "$work/volume/Read Me.txt"
codesign --force --timestamp=none --sign "$original" "$app"
codesign --verify --deep --strict -R="identifier \"$identifier\" and certificate leaf = H\"$original\"" "$app"
hdiutil create -quiet -srcfolder "$work/volume" -format UDZO -fs HFS+ -volname "TailRove Update" "$work/$legacy"
codesign --sign "$original" --timestamp=none --identifier "$identifier.release" "$work/$legacy"
codesign --verify --strict -R="identifier \"$identifier.release\" and certificate leaf = H\"$original\"" "$work/$legacy"
[[ $(stat -f %z "$work/$legacy") -le 67108864 ]]
(cd "$work"; shasum -a 256 "$legacy" > "$legacy.sha256")
mv "$work/$legacy" "$work/$legacy.sha256" "$verified/"
echo "Both channels prepared privately. Test the actual legacy updaters before publishing."
