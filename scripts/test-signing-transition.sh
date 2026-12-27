#!/bin/bash
# Run from a private kit prepared by prepare-transition-test.sh.
set -euo pipefail
cd "$(dirname "$0")"
umask 077
version=$(cat version)
old=$(cat original)
new=$(cat target)
id=com.mriverodorta.TailRemoteClient
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$old" =~ ^[[:xdigit:]]{40}$ ]]
shasum -a 256 -c <<'SUMS'
837746025d97deb5392f1ec280d6a341bee9519c00e59b0527e9bee6d04b1f97  TailRove-1.8.0-arm64.dmg
d8eb59e116e9264bf14d38a7e93e8a3a1b874ff9d75d7fea2407b779a1b65af4  TailRove-1.9.0-arm64.dmg
84882f5c1a0f8250d0ea75f27984787984f249de03cc0811308a344660d86f1d  TailRove-1.9.1-arm64.dmg
SUMS
shasum -a 256 -c "TailRove-$version-arm64"*.sha256
xcrun stapler validate "TailRove-$version-arm64-notarized.dmg" >/dev/null
work=$(mktemp -d /private/tmp/TailRove-trial.XXXXXXXX)
mounted=false
cleanup() {
    if $mounted; then hdiutil detach -quiet "$work/volume" || return 1; fi
    rm -rf "$work"
}
trap cleanup EXIT
for v in 1.8.0 1.9.0 1.9.1; do
    name="TailRove.app"
    if [[ "$v" == 1.9.0 ]]; then name="TailRemote Client.app"; fi
    app="$work/$name"
    image="TailRove-$v-arm64.dmg"
    codesign --verify --strict -R="identifier \"$id.release\" and certificate leaf = H\"$old\"" "$image"
    hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$work/volume" "$image"
    mounted=true
    ditto "$work/volume/TailRove.app" "$app"
    hdiutil detach -quiet "$work/volume"
    mounted=false
    "./check-$v" "$app" "$PWD" "$v" "$version" "identifier \"$id\" and certificate leaf = H\"$old\""
    binary="$app/Contents/MacOS/TailRove"
    build=$(plutil -extract ViewerBuildTime raw "$app/Contents/Info.plist")
    if [[ "$v" == 1.8.0 ]]; then
        result=0
        "$binary" --trial-rollback || result=$?
        [[ $result == 12 ]]
        codesign --verify --deep --strict -R="identifier \"$id\" and certificate leaf = H\"$old\"" "$app"
    fi
    # Simulate an adjacent installation that has an outstanding recovery folder.
    other="TailRove.app"
    if [[ "$name" == "$other" ]]; then other="TailRemote Client.app"; fi
    sibling="$work/.TailRove-Recovery-$other-$((build+1))"
    mkdir "$sibling"
    echo "preserve" > "$sibling/marker"
    "$binary" --trial
    spctl --assess --type execute "$app"
    ./check-new "$app" "$PWD" "$v" "$version" "$new"
    grep -qx preserve "$sibling/marker"
    rm "$sibling/marker"
    rmdir "$sibling"
    mv "$app" "$work/verified-$v.app"
    echo "$v -> $version PASS"
done
echo "All three original updater paths passed on $(sw_vers -productVersion) $(uname -m)"
