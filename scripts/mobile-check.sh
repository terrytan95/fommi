#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app_version=$(./scripts/version.sh)
project=FommiMobile.xcodeproj
scheme=FommiMobile
xcodebuild -list -project "$project" -json |
    python3 -c 'import json,sys; project=json.load(sys.stdin)["project"]; assert "FommiMobile" in project["schemes"] and "FommiMobileUITests" in project["targets"]; print(project)'
mkdir -p .build/mobile
run=$(mktemp -d .build/mobile/run.XXXXXX)
args=(-project "$project" -scheme "$scheme" -configuration Debug -derivedDataPath "$PWD/.build/mobile/DerivedData" -parallel-testing-enabled NO)
xcodebuild "${args[@]}" -destination 'generic/platform=iOS Simulator' build-for-testing
app=.build/mobile/DerivedData/Build/Products/Debug-iphonesimulator/Fommi.app
[[ "$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")" == "$app_version" ]] || {
    echo "Unexpected mobile app version. Expected $app_version." >&2
    exit 1
}
python3 - "$app/Info.plist" <<'PYICONS'
import pathlib, plistlib, sys
info = plistlib.loads(pathlib.Path(sys.argv[1]).read_bytes())
icons = {path.stem for path in pathlib.Path("Mobile/Assets.xcassets").glob("Icon*.appiconset")}
assert icons, "Missing alternate icon sets"
for family in ("CFBundleIcons", "CFBundleIcons~ipad"):
    registered = info[family]["CFBundleAlternateIcons"]
    assert set(registered) == icons, (family, icons ^ set(registered))
    assert all(registered[key]["CFBundleIconName"] == key for key in icons)
print(len(icons), "alternate icons registered for iPhone and iPad")
PYICONS
key=UIApplicationSceneManifest.UIApplicationSupportsMultipleScenes
[[ "$(plutil -extract "$key" raw -expect bool "$app/Info.plist")" == true ]] || {
    echo "The controller needs a separate presentation scene for an external display." >&2
    exit 1
}
role=UIWindowSceneSessionRoleExternalDisplayNonInteractive
delegate="UIApplicationSceneManifest.UISceneConfigurations.$role.0.UISceneDelegateClassName"
[[ "$(plutil -extract "$delegate" raw -expect string "$app/Info.plist")" == Fommi.ExternalDisplayDelegate ]] || {
    echo "External displays must use the presentation-only delegate." >&2
    exit 1
}
if [[ "$#" -eq 0 ]]; then
    echo "Simulator build complete. Pass simulator UDIDs to run UI tests."
    exit 0
fi
for udid in "$@"; do
    [[ "$udid" =~ ^[[:xdigit:]-]{36}$ ]] || { echo "Invalid simulator identifier" >&2; exit 2; }
    result="$run/$udid.xcresult"
    xcodebuild "${args[@]}" -destination "platform=iOS Simulator,id=$udid" -resultBundlePath "$result" test-without-building
    xcrun xcresulttool get test-results summary --path "$result" |
        python3 -c 'import json,sys; summary=json.load(sys.stdin); print(summary["result"],summary["passedTests"],"passed"); assert summary["passedTests"]>0 and summary["failedTests"]==0'
    xcrun xcresulttool export attachments --path "$result" --output-path "$run/screenshots/$udid"
done
echo "Review the UI test attachments in $run/screenshots"
