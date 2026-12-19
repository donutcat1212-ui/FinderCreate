#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-build}
case "$mode" in build|install) ;; *) echo "Usage: $0 [build|install]" >&2; exit 2 ;; esac
stage=$(mktemp -d "${TMPDIR:-/tmp}/findercreate-build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/FinderCreate.app"
ext="$app/Contents/PlugIns/FinderCreateExtension.appex"
mkdir -p "$app/Contents/Resources" "$app/Contents/MacOS" "$ext/Contents/MacOS" "$ext/Contents/Resources"
cp Config/FinderCreate.icns "$app/Contents/Resources/"
cp Config/App.plist "$app/Contents/Info.plist"
cp Config/Extension.plist "$ext/Contents/Info.plist"
for bundle in "$app" "$ext"; do
    resources="$bundle/Contents/Resources"
    cp Resources/{text.txt,word.docx,excel.xlsx,powerpoint.pptx,markdown.md,table.csv,rich-text.rtf,data.json,python.py} "$resources/"
    # Always generate an empty template. Never copy a local environment file.
    : > "$resources/environment.env"
    plist=App
    if [[ "$bundle" == "$ext" ]]; then plist=Extension; fi
    for lang in en ru; do
        src="Localization/$lang.lproj"
        dest="$resources/$lang.lproj"
        plutil -lint "$src/Localizable.strings" "$src/$plist.strings" >/dev/null
        mkdir -p "$dest"
        cp "$src/Localizable.strings" "$dest/"
        cp "$src/$plist.strings" "$dest/InfoPlist.strings"
    done
done
build_slice() {
    local target="$1-apple-macos14.0"
    xcrun swiftc -O -target "$target" -framework FinderSync Sources/main.swift App/*.swift DesktopPreview/*.swift Sources/FolderAccess.swift Sources/Templates.swift Sources/CreationRequest.swift Sources/FormatCatalog.swift -o "$stage/app-$1"
    xcrun swiftc -O -target "$target" -module-name FinderCreateMenu -parse-as-library -application-extension \
      -framework FinderSync -Xlinker -e -Xlinker _NSExtensionMain \
      Sources/Templates.swift Sources/FormatCatalog.swift Sources/CreationRequest.swift Sources/FinderCreateExtension.swift -o "$stage/extension-$1"
}
if [[ "${FINDERCREATE_UNIVERSAL:-0}" == 1 ]]; then
    build_slice arm64
    build_slice x86_64
else
    build_slice "$(uname -m)"
fi
xcrun lipo -create "$stage"/app-* -output "$app/Contents/MacOS/FinderCreate"
xcrun lipo -create "$stage"/extension-* -output "$ext/Contents/MacOS/FinderCreateExtension"
plutil -lint "$app/Contents/Info.plist" "$ext/Contents/Info.plist" >/dev/null
identity=${FINDERCREATE_SIGN_IDENTITY:--}
if [[ -z "${FINDERCREATE_SIGN_IDENTITY+x}" ]] && security find-identity -v -p codesigning | /usr/bin/grep -q '"Local Finder New File Code Signing"'; then
    identity="Local Finder New File Code Signing"
fi
codesign --force --sign "$identity" --entitlements Config/Extension.entitlements "$ext"
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
if [[ "$mode" == install ]]; then
    base="$HOME/Applications"
else
    base="${FINDERCREATE_BUILD_DIR:-$HOME/Library/Caches/local.george.FinderCreate/Build}"
fi
mkdir -p "$base"
dest="$base/FinderCreate.app"
if [[ -e "$dest" ]]; then
    id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$dest/Contents/Info.plist")
    [[ "$id" == local.george.FinderCreate ]] || { echo "Unrelated app at $dest" >&2; exit 1; }
fi
/usr/bin/ditto "$app" "$dest"
codesign --verify --deep --strict "$dest"
if [[ "$mode" == install ]]; then
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest"
    pluginkit -a "$dest/Contents/PlugIns/FinderCreateExtension.appex"
    pluginkit -e use -i local.george.FinderCreate.Extension
fi
echo "$dest"
