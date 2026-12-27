#!/bin/bash
# Prepare a disposable test kit on the signing Mac. This never publishes anything.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
[[ $# == 2 && "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$2" == /* && ! -e "$2" ]] || exit 2
version=$1
kit=$2
mkdir "$kit"
work=$(mktemp -d /private/tmp/TailRove-fixtures.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
source scripts/core.sh
compile_core -Osize
flags=(-swift-version 6 -warnings-as-errors -D PUBLIC_RELEASE -target arm64-apple-macosx14.0 -module-cache-path "${VIEWER_MODULE_CACHE:-$work/modules}" "${core_module[@]}")
for v in 1.8.0 1.9.0 1.9.1; do
    mkdir "$work/$v"
    git archive "v$v" Sources/{Protocol,ViewerUpdate,GitHubRelease,ReleaseImage}.swift | tar -xf - -C "$work/$v"
    swiftc "${flags[@]}" "$work/$v/Sources/"*.swift Tests/TransitionUpdate.swift -o "$kit/check-$v"
    file="TailRove-$v-arm64.dmg"
    if [[ -n "${TR_FIXTURES:-}" ]]; then
        cp -X "$TR_FIXTURES/$file" "$kit/"
    else
        curl --proto '=https' --proto-redir '=https' -fsSL --max-filesize 67108864 --max-time 120 --retry 2 \
            "https://github.com/mriverodorta/TailRove/releases/download/v$v/$file" -o "$kit/$file"
    fi
done
swiftc "${flags[@]}" -D NEW_VIEWER Sources/{Protocol,ViewerUpdate,GitHubRelease,ReleaseImage}.swift Tests/TransitionUpdate.swift -o "$kit/check-new"
source scripts/developer-id.sh
id=com.mriverodorta.TailRemoteClient
scripts/release-signing.sh > "$kit/original"
printf '(%s) and certificate leaf = H"%s"\n' "$(developer_rule "$id")" "$(developer_identity)" > "$kit/target"
printf '%s\n' "$version" > "$kit/version"
cp -X ".build/developer-id/$version/verified/TailRove-$version-arm64"*.dmg* "$kit/"
cp scripts/test-signing-transition.sh "$kit/test.sh"
