#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
stage=$(mktemp -d .build/tailnet-tests.XXXXXX)
trap 'rm -rf "$stage"' EXIT
export FOMMI_TEST_RELAY="$PWD/$stage/relay.test"
(cd PairCode && go test -mod=readonly -race -count=1 ./...)
(cd TailnetBridge
    go test -mod=readonly -race -count=1 -tags ts_omit_logtail ./...
    go test -mod=readonly -tags ts_omit_logtail -c -o "$FOMMI_TEST_RELAY" .
)
./scripts/test.sh --filter 'tailnet|localizationKeysAndFormatArguments'
