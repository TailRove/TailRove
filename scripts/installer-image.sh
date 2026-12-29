#!/bin/bash
# Prepare Finder metadata before signing. No Finder scripting or user preference changes.
set -euo pipefail
umask 077
[[ $# == 3 && -d "$1/$2" && ! -e "$3" && "$3" == *.dmg ]] || exit 2
source_dir=$1
bundle=$2
output=$3
work=$(mktemp -d /private/tmp/TailRove-layout.XXXXXXXX)
mount="$work/TailRove"
mounted=false
cleanup() {
    if $mounted; then hdiutil detach -quiet "$mount" || { echo "Unmount $mount before removing $work" >&2; return 1; }; fi
    rm -rf -- "$work"
}
trap cleanup EXIT
mkdir "$work/wheels"
python3 -I -m pip --disable-pip-version-check download --quiet --no-cache-dir --no-deps \
    --only-binary=:all: --require-hashes -r scripts/installer-wheels.txt --dest "$work/wheels"
layout() {
    python3 -IB scripts/finder-layout.py "$work/wheels" "$1" "$mount" "$bundle"
}

# Both resolutions share the same point geometry. The 456-point window includes a 32-point title bar.
for scale in 1 2; do
    sips -s format tiff -z "$((424*scale))" "$((680*scale))" Brand/MidnightRibbon.png \
        --out "$work/$scale.tiff" >/dev/null
done
mkdir "$source_dir/.background"
tiffutil -cathidpicheck "$work/1.tiff" "$work/2.tiff" -out "$source_dir/.background/MidnightRibbon.tiff"
mv "$source_dir"/*.txt "$source_dir/.background/"
hdiutil create -quiet -srcfolder "$source_dir" -format UDRW -fs HFS+ -volname TailRove "$work/base.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$mount" "$work/base.dmg"
mounted=true
chflags hidden "$mount/.background"
layout write
hdiutil detach -quiet "$mount"
mounted=false
hdiutil convert -quiet "$work/base.dmg" -format UDZO -o "$work/final.dmg"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount" "$work/final.dmg"
mounted=true
layout verify
for file in "$source_dir/.background/"*; do
    cmp "$file" "$mount/.background/${file##*/}"
done
hdiutil detach -quiet "$mount"
mounted=false
mv "$work/final.dmg" "$output"
