#!/bin/bash
# Create a private candidate locally. This script never tags or publishes.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
bridge=false
developer=false
timestamp=--timestamp=none
suffix=""
if [[ "${1:-}" == --bridge ]]; then
    [[ $# == 3 && $2 == --release && $3 == 1.8.0 ]] || exit 2
    bridge=true
    shift
fi
product=TailRove
bundle=TailRove
if $bridge; then product=TailRemoteClient; bundle="TailRemote Client"; fi
out=.build
mode=local
if [[ $# == 0 ]]; then
    bundle="TailRove Dev"
    signer=$(scripts/local-signing.sh)
    identifier=local.tailremoteclient.viewer
    version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
else
    [[ $# == 2 ]] || exit 2
    mode=$1
    identifier=com.mriverodorta.TailRemoteClient
    version=$2
    case "$mode" in
        --release)
            [[ "$version" =~ ^1\.([0-8]\.[0-9]+|9\.[01])(-rc\.[0-9]+)?$ ]] || exit 2
            signer=$(scripts/release-signing.sh); out=".build/releases/$version" ;;
        --developer-id)
            source scripts/developer-id.sh
            signer=$(developer_identity)
            developer=true
            suffix=-notarized
            timestamp=--timestamp
            out=".build/developer-id/$version"
            ;;
        *) exit 2 ;;
    esac
fi
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc\.[1-9][0-9]*)?$ ]] || exit 2
app="$out/TailRove.app"
if [[ "$mode" == local ]]; then app="$out/$bundle.app"; fi
[[ "${version%-rc.*}" == "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" ]]
if [[ $# != 0 ]]; then
    [[ "$version" == "$(plutil -extract ViewerReleaseVersion raw "$app/Contents/Info.plist")" ]]
    [[ ! -e "$out/$product-$version-arm64$suffix.dmg" ]] || exit 1
fi
codesign --verify --deep --strict -R="identifier \"$identifier\" and certificate leaf = H\"$signer\"" "$app"
if $developer; then scripts/notarize-app.sh "$version"; fi
test -s "$app/Contents/Resources/WebRTC-LICENSE.txt"
cmp LICENSE "$app/Contents/Resources/LICENSE.txt"
work=$(mktemp -d /private/tmp/TailRove-image.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
mkdir "$work/volume"
staged="$work/volume/$bundle.app"
ditto "$app" "$staged"
if $developer; then verify_stapled_app "$staged"; fi
if $bridge; then
    # 1.7.2 pins both the volume entry and the executable name.
    mv "$staged/Contents/MacOS/TailRove" "$staged/Contents/MacOS/TailRemoteClient"
    plutil -replace CFBundleExecutable -string TailRemoteClient "$staged/Contents/Info.plist"
    codesign --force --sign "$signer" --timestamp=none "$staged"
    codesign --verify --strict --deep -R="identifier \"$identifier\" and certificate leaf = H\"$signer\"" "$staged"
fi
ln -s /Applications "$work/volume/Applications"
cp LICENSE "$work/volume/LICENSE.txt"
if [[ $# != 0 ]]; then
    printf 'TailRove %s, AGPL-3.0-only. Provided without warranty.\nSource and build scripts: https://github.com/mriverodorta/TailRove/tree/v%s\n' "$version" "$version" > "$work/volume/Source.txt"
fi
notices="$work/volume/Third Party Notices.txt"
scripts/install-notices.sh --check
cmp "Licensing/Third Party Notices.txt" "$staged/Contents/Resources/Third Party Notices.txt"
cp "$staged/Contents/Resources/Third Party Notices.txt" "$notices"
name="$product-$version-arm64$suffix.dmg"
scripts/installer-image.sh "$work/volume" "$bundle.app" "$work/$name"
codesign --sign "$signer" "$timestamp" --identifier "$identifier.release" "$work/$name"
codesign --verify --strict -R="identifier \"$identifier.release\" and certificate leaf = H\"$signer\"" "$work/$name"
if $developer; then verify_developer_image "$work/$name" "$signer"; fi
scripts/test-release-image.sh "$mode" "$app" "$work/$name" "$version" "$signer"
mv "$work/$name" "$out/"
if $developer; then
    echo "Private candidate: $out/$name. Run scripts/notarize.sh $version before distribution."
    exit 0
fi
cd "$out"
shasum -a 256 "$name" > "$name.sha256"
shasum -a 256 -c "$name.sha256"
