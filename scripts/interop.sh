#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
dir=$(mktemp -d .build/interop.XXXXXX)
trap 'rm -rf "$dir"' EXIT
export FOMMI_TEST_GO="$PWD/$dir/session.test"
(cd Windows && go test -c -o "$FOMMI_TEST_GO" ./internal/session)
if [[ "${1:-}" == "--all" ]]; then
    ./scripts/test.sh
else
    ./scripts/test.sh --filter swiftAndWindowsEngineInteroperate
fi
