#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../ios"
version=3.7.5
destination="Vendor/$version"
[[ -d "$destination/MobileVLCKit.xcframework" && -f "$destination/COPYING.txt" ]] && exit 0
mkdir -p Vendor
staging=$(mktemp -d Vendor/.player.XXXXXX)
trap 'rm -rf "$staging"' EXIT
archive="$staging/player.tar.xz"
curl --fail --location --retry 2 -o "$archive" "https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-$version-a213fd11-6de05adc.tar.xz"
echo "a76f7a6cfcde4209b56f943e6e18400659d8a7a93ff482f8b1d059468d11e6be  $archive" | shasum -a 256 -c -
tar -xf "$archive" -C "$staging" MobileVLCKit-binary/MobileVLCKit.xcframework MobileVLCKit-binary/COPYING.txt
mv "$staging/MobileVLCKit-binary" "$destination"
