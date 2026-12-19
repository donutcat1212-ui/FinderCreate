#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
command -v dmgbuild >/dev/null || { echo "Install dmgbuild 2.0.0 to package the app" >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/tmp}/findercreate-package.XXXXXX")
trap 'rm -rf "$work"' EXIT
export FINDERCREATE_BUILD_DIR="$work" FINDERCREATE_UNIVERSAL=1
export FINDERCREATE_SIGN_IDENTITY="${FINDERCREATE_SIGN_IDENTITY:--}"
./build.sh build
app="$work/FinderCreate.app"
for binary in "$app"/Contents/{MacOS/FinderCreate,PlugIns/FinderCreateExtension.appex/Contents/MacOS/FinderCreateExtension}; do
    xcrun lipo "$binary" -verify_arch arm64 x86_64
done
mkdir -p build
dmgbuild -s Packaging/dmg.py -D app="$app" FinderCreate "$work/FinderCreate.dmg"
hdiutil verify -quiet "$work/FinderCreate.dmg"
mv "$work/FinderCreate.dmg" build/FinderCreate.dmg
(cd build && shasum -a 256 FinderCreate.dmg > FinderCreate.dmg.sha256)
