#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d "${TMPDIR:-/tmp}/findercreate-check.XXXXXX")
trap 'rm -rf "$work"' EXIT
export FINDERCREATE_BUILD_DIR="$work" FINDERCREATE_SIGN_IDENTITY=-
./build.sh build
app="$work/FinderCreate.app/Contents"
ext="$app/PlugIns/FinderCreateExtension.appex/Contents"
for lang in en ru; do
    cmp "$app/Resources/$lang.lproj/Localizable.strings" "$ext/Resources/$lang.lproj/Localizable.strings"
    cmp "Localization/$lang.lproj/App.strings" "$app/Resources/$lang.lproj/InfoPlist.strings"
    cmp "Localization/$lang.lproj/Extension.strings" "$ext/Resources/$lang.lproj/InfoPlist.strings"
done
# Exercise Bundle.main with the real resources, without launching Finder or registering login items.
check="$work/Check.app/Contents"
mkdir -p "$check/MacOS"
cp -R "$app/Resources" "$check/"
cp "$app/Info.plist" "$check/"
plutil -replace CFBundleExecutable -string Check "$check/Info.plist"
plutil -replace CFBundleIdentifier -string local.findercreate.Check "$check/Info.plist"
xcrun swiftc Sources/Templates.swift Sources/FormatCatalog.swift Tests/main.swift -o "$check/MacOS/Check"
for lang in en ru en; do
    "$check/MacOS/Check" -AppleLanguages "($lang)" "$work/catalog" "$lang"
done
