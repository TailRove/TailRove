#!/bin/bash
# Called from the repository root for both candidate and stapled images.
set -euo pipefail
umask 077
[[ $# == 5 ]] || exit 2
mode=$1 app=$2 image=$3 version=$4 signer=$5
flags=()
fixture_options=(--timestamp=none)
identifier=com.mriverodorta.TailRemoteClient
case "$mode" in
    local) identifier=local.tailremoteclient.viewer ;;
    --release) flags=(-D PUBLIC_RELEASE) ;;
    --developer-id)
        flags=(-D PUBLIC_RELEASE)
        fixture_options+=(--options runtime)
        ;;
    *) exit 2 ;;
esac
[[ "$signer" =~ ^[[:xdigit:]]{40}$ ]] || exit 2
rule="identifier \"$identifier\" and certificate leaf = H\"$signer\""
/usr/bin/codesign --verify --deep --strict -R="$rule" "$app"
if [[ "$mode" == --developer-id ]]; then
    # Exercise the same designated requirement the running app passes to its updater.
    rule=$(codesign -d -r- "$app" 2>&1 | sed -n 's/^designated => //p')
    [[ -n "$rule" ]] || exit 1
fi
work=$(mktemp -d /private/tmp/TailRove-upgrade.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
# Test against a disposable, older fixture. Only the fixture gets a synthetic version.
ditto "$app" "$work/Previous.app"
if [[ "$mode" != local ]]; then plutil -remove ViewerReleaseVersion "$work/Previous.app/Contents/Info.plist"; fi
plutil -replace CFBundleShortVersionString -string 0.0.0 "$work/Previous.app/Contents/Info.plist"
plutil -replace ViewerBuildTime -integer 1 "$work/Previous.app/Contents/Info.plist"
codesign --force --sign "$signer" "${fixture_options[@]}" "$work/Previous.app"
source scripts/core.sh
compile_core -Osize
swiftc "${core_module[@]}" ${flags[@]+"${flags[@]}"} -swift-version 6 -warnings-as-errors -target arm64-apple-macosx14.0 -module-cache-path "${VIEWER_MODULE_CACHE:-$work/modules}" \
    Sources/{Protocol,ViewerUpdate,GitHubRelease,ReleaseImage}.swift Tests/ReleaseImageTests.swift -o "$work/test"
"$work/test" "$work/Previous.app" "$image" "$version" "$rule"
