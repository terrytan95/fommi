#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sdk.sh
swift build --sdk "$sdk" --product Fommi
bin=$(swift build --sdk "$sdk" --show-bin-path)
mkdir -p .build/app
stage=$(mktemp -d .build/app/stage.XXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/Fommi.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Fommi" "$app/Contents/MacOS/"
cp macOS/Info.plist "$app/Contents/"
cp -R "$bin/Fommi_Fommi.bundle" macOS/Fommi.icns "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
# Replace only the local debug bundle after the new signature verifies.
target=.build/app/Fommi.app
if [[ -e "$target" ]]; then
    [[ ! -L "$target" && "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == dev.terrytan.Fommi ]]
    swift -e 'import Darwin
        if renamex_np(CommandLine.arguments[1], CommandLine.arguments[2], UInt32(RENAME_SWAP)) != 0 {
            perror("replace debug app")
            exit(1)
        }' "$app" "$target"
else
    mv "$app" "$target"
fi
echo "$PWD/$target"
