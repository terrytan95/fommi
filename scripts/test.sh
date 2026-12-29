#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sdk.sh
plugins="$dev/usr/lib/swift/host/plugins/testing"
args=(--disable-xctest --sdk "$sdk")
# Standalone CLT 27.2 ships the macro plugin outside Swift Build's search paths.
if [[ -f "$plugins/libTestingMacros.dylib" ]]; then
    args+=(-Xswiftc -plugin-path -Xswiftc "$plugins")
fi
swift test "${args[@]}" "$@"
