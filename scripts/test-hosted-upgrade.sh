#!/bin/bash
# Run after publication. The shipping updater fetches the second release.
set -euo pipefail
cd "$(dirname "$0")/.."
developer=false
if [[ "${1:-}" == --developer-id ]]; then developer=true; shift; fi
[[ $# == 2 ]] || { echo "Usage: $0 [--developer-id] 1.0.0-rc.1 1.0.0-rc.2" >&2; exit 2; }
for version in "$@"; do
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-rc\.[1-9][0-9]*)?$ ]] || exit 2
done
if $developer; then
    source scripts/developer-id.sh
    signer=$(developer_identity)
else
    signer=$(scripts/release-signing.sh)
fi
identifier=com.mriverodorta.TailRemoteClient
work=$(mktemp -d /private/tmp/TailRove-trial.XXXXXXXX)
mounted=false
cleanup() {
    if $mounted; then hdiutil detach -quiet "$work/volume" || return 1; fi
    rm -rf "$work"
}
trap cleanup EXIT
product=TailRove
bundle=TailRove
if [[ "$1" =~ ^1\.[0-7]\. ]]; then product=TailRemoteClient; bundle="TailRemote Client"; fi
suffix=""
if $developer; then suffix=-notarized; fi
name="$product-$1-arm64$suffix.dmg"
curl --proto '=https' --proto-redir '=https' -fsSL --max-filesize 67108864 --max-time 120 --retry 2 \
    "https://github.com/TailRove/TailRove/releases/download/v$1/$name" -o "$work/$name"
codesign --verify --strict -R="identifier \"$identifier.release\" and certificate leaf = H\"$signer\"" "$work/$name"
if $developer; then
    verify_developer_image "$work/$name" "$signer"
    xcrun stapler validate "$work/$name"
fi
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$work/volume" "$work/$name"
mounted=true
ditto "$work/volume/$bundle.app" "$work/TailRove.app"
hdiutil detach -quiet "$work/volume"
mounted=false
if $developer; then verify_developer_app "$work/TailRove.app"; fi
source scripts/core.sh
compile_core -Osize
src=Sources
if [[ "$1" =~ ^1\.(8\.0|9\.[0-4]|10\.[0-2])$ ]]; then
    # Exercise the exact updater shipped on the source Mac, including the old feed.
    if [[ "$1" =~ ^1\.(8\.0|9\.[01])$ ]]; then
        ! $developer || exit 2
    else
        $developer || exit 2
    fi
    git archive "v$1" Sources/{Protocol,ViewerUpdate,GitHubRelease,ReleaseImage}.swift | tar -xf - -C "$work"
    src="$work/Sources"
fi
swiftc "${core_module[@]}" -D PUBLIC_RELEASE -swift-version 6 -warnings-as-errors -target arm64-apple-macosx14.0 \
    -module-cache-path "${VIEWER_MODULE_CACHE:-$work/modules}" "$src/"{Protocol,ViewerUpdate,GitHubRelease,ReleaseImage}.swift \
    Tests/HostedUpdate.swift -o "$work/verify"
"$work/verify" "$work/TailRove.app" "$1" "$2" "identifier \"$identifier\" and certificate leaf = H\"$signer\""

if ! $developer && [[ "$2" != 1.9.0 && "$2" != 1.9.1 ]]; then
    source scripts/developer-id.sh
    "$work/TailRove.app/Contents/MacOS/TailRove" --trial
    verify_developer_app "$work/TailRove.app"
    spctl --assess --type execute -vv "$work/TailRove.app"
    [[ "$(plutil -extract ViewerReleaseVersion raw "$work/TailRove.app/Contents/Info.plist")" == "$2" ]]
    echo "Hosted signing transition verified."
fi
