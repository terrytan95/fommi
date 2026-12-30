#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
project=FommiMobile.xcodeproj
scheme=FommiMobile
xcodebuild -list -project "$project" -json |
    python3 -c 'import json,sys; project=json.load(sys.stdin)["project"]; assert "FommiMobile" in project["schemes"] and "FommiMobileUITests" in project["targets"]; print(project)'
mkdir -p .build/mobile
run=$(mktemp -d .build/mobile/run.XXXXXX)
args=(-project "$project" -scheme "$scheme" -configuration Debug -derivedDataPath "$PWD/.build/mobile/DerivedData" -parallel-testing-enabled NO)
xcodebuild "${args[@]}" -destination 'generic/platform=iOS Simulator' build-for-testing
app=.build/mobile/DerivedData/Build/Products/Debug-iphonesimulator/Fommi.app
key=UIApplicationSceneManifest.UIApplicationSupportsMultipleScenes
[[ "$(plutil -extract "$key" raw -expect bool "$app/Info.plist")" == false ]] || {
    echo "The controller must have a single workspace for its session and local library." >&2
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
