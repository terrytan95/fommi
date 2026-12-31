#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sdk.sh
app_version=$(./scripts/version.sh)
output=.build/app
optimized=false
universal=false
profile=
args=(--sdk "$sdk")
if [[ "$#" == 1 && ( "$1" == "--optimized" || "$1" == "--universal-internal" ) ]]; then
    if [[ "$1" == "--universal-internal" ]]; then
        [[ "$(uname -m)" == arm64 ]] || { echo "Expected the Apple silicon build Mac." >&2; exit 1; }
        universal=true
        identity=$(security find-identity -v -p codesigning | awk '/"Apple Development:/ {print $2}')
        [[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] || { echo "Expected one valid Apple Development identity." >&2; exit 1; }
        args+=(--disable-automatic-resolution)
    fi
    optimized=true
    args+=(-c release -debug-info-format none -Xswiftc -file-prefix-map -Xswiftc "$PWD=."
           -Xcc "-ffile-prefix-map=$PWD=." -Xcxx "-ffile-prefix-map=$PWD=.")
elif [[ "$#" == 2 && "$1" == "--development-profile" && -f "$2" ]]; then
    profile=$2
elif [[ "$#" != 0 ]]; then
    echo "Usage: $0 [--optimized | --universal-internal | --development-profile PATH]" >&2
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
    if [[ "$universal" == true ]]; then
        GOOS=darwin GOARCH=amd64 CC="$(xcrun --sdk macosx --find clang)" \
            build_pair_archive "$PWD/$stage/intel.a" "-arch x86_64"
        xcrun lipo -create "$pairlib" "$stage/intel.a" -output "$stage/universal.a"
        mv "$stage/universal.a" "$pairlib"
        intel=("${args[@]}" --triple "x86_64-apple-macosx$mac_minimum")
        swift build "${intel[@]}" --product Fommi
        intel_bin=$(swift build "${intel[@]}" --show-bin-path)
        xcrun lipo -create "$app/Contents/MacOS/Fommi" "$intel_bin/Fommi" -output "$stage/Fommi"
        mv "$stage/Fommi" "$app/Contents/MacOS/Fommi"
    fi
    xcrun strip -S "$app/Contents/MacOS/Fommi"
    if LC_ALL=C grep -aFq "$HOME/" "$app/Contents/MacOS/Fommi"; then
        echo "The optimized binary still contains a user-specific path." >&2
        exit 1
    fi
fi
cp macOS/Info.plist "$app/Contents/"
plutil -replace CFBundleShortVersionString -string "$app_version" "$app/Contents/Info.plist"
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
(cd PairCode && bash ../scripts/go-notices.sh ./mac) > "$resources/Notices/PairCode.txt"
for locale in "$app"/Contents/Resources/*.lproj/InfoPlist.strings; do
    plutil -lint "$locale"
done
plutil -lint "$app/Contents/Info.plist"
if [[ -n "$profile" ]]; then
    # Use an existing Apple Development profile only on an explicit signed build.
    cp "$profile" "$app/Contents/embedded.provisionprofile"
    security cms -D -i "$app/Contents/embedded.provisionprofile" |
        python3 -c '
import datetime, plistlib, re, sys
p = plistlib.loads(sys.stdin.buffer.read())
prefix = p["ApplicationIdentifierPrefix"][0]
team = p["TeamIdentifier"][0]
ent = p["Entitlements"]
app = prefix + ".dev.terrytan.Fommi"
group = app + ".pairing"
if not (re.fullmatch("[A-Z0-9]{10}", prefix) and re.fullmatch("[A-Z0-9]{10}", team)
        and "OSX" in p["Platform"] and p.get("ProvisionedDevices")
        and p["ExpirationDate"] > datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
        and ent["com.apple.application-identifier"] in (app, prefix + ".*")
        and all(any(allowed in (key, prefix + ".*") for allowed in ent["keychain-access-groups"])
                for key in (app, group))):
    sys.exit("Expected an unexpired Mac development profile for Fommi and its pairing access group.")
plistlib.dump({"com.apple.application-identifier": app, "com.apple.developer.team-identifier": team,
               "keychain-access-groups": [app, group]}, sys.stdout.buffer)
' > "$stage/entitlements.plist"
    codesign --force --sign "Apple Development" --entitlements "$stage/entitlements.plist" "$app"
    team=$(plutil -extract 'com\.apple\.developer\.team-identifier' raw "$stage/entitlements.plist")
    codesign -dv "$app" 2>&1 | grep -Fxq "TeamIdentifier=$team"
elif [[ "$universal" == true ]]; then
    # Internal installers use the development identity without embedding a device profile.
    codesign --force --sign "$identity" "$app"
else
    codesign --force --sign - "$app"
fi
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
