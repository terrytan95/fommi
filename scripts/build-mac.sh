#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sdk.sh
output=.build/app
optimized=false
args=(--sdk "$sdk")
if [[ "$#" == 1 && "$1" == "--optimized" ]]; then
    optimized=true
    args+=(-c release -debug-info-format none -Xswiftc -file-prefix-map -Xswiftc "$PWD=."
           -Xcc "-ffile-prefix-map=$PWD=." -Xcxx "-ffile-prefix-map=$PWD=.")
elif [[ "$#" != 0 ]]; then
    echo "Usage: $0 [--optimized]" >&2
    exit 2
fi
swift build "${args[@]}" --product Fommi
bin=$(swift build "${args[@]}" --show-bin-path)
mkdir -p "$output"
stage=$(mktemp -d "$output/stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Fommi.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Fommi" "$app/Contents/MacOS/"
if [[ "$optimized" == true ]]; then
    xcrun strip -S "$app/Contents/MacOS/Fommi"
    if LC_ALL=C grep -aFq "$HOME/" "$app/Contents/MacOS/Fommi"; then
        echo "The optimized binary still contains a user-specific path." >&2
        exit 1
    fi
fi
cp macOS/Info.plist "$app/Contents/"
cp -R "$bin/Fommi_Fommi.bundle" macOS/Fommi.icns macOS/Fommi-Dark.icns macOS/*.lproj "$app/Contents/Resources/"
resources="$app/Contents/Resources"
cp Sources/Fommi/Shared/Resources/PrivacyInfo.xcprivacy "$resources/"
plutil -lint "$resources/PrivacyInfo.xcprivacy"
for bundle in "$bin"/swift-crypto_*.bundle; do
    if [[ -d "$bundle" ]]; then cp -R "$bundle" "$resources/"; fi
done
for package in swift-certificates swift-asn1 swift-crypto; do
    mkdir -p "$resources/Notices/$package"
    cp ".build/checkouts/$package/"{LICENSE,NOTICE}.txt "$resources/Notices/$package/"
done
for locale in "$app"/Contents/Resources/*.lproj/InfoPlist.strings; do
    plutil -lint "$locale"
done
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
# Replace only a local build after the new signature verifies.
target="$output/Fommi.app"
if [[ -e "$target" ]]; then
    [[ ! -L "$target" && "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == dev.terrytan.Fommi ]]
    swift -e 'import Darwin
        if renamex_np(CommandLine.arguments[1], CommandLine.arguments[2], UInt32(RENAME_SWAP)) != 0 {
            perror("replace local app")
            exit(1)
        }' "$app" "$target"
else
    mv "$app" "$target"
fi
echo "$PWD/$target"
