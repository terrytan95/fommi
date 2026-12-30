#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../TailnetBridge"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
command -v go >/dev/null || { echo 'error: Install Go 1.27.4 or newer to build the Tailscale controller.' >&2; exit 1; }
case "${PLATFORM_NAME:?}" in
    iphoneos) suffix= ;;
    iphonesimulator) suffix=-simulator ;;
    *) echo 'error: Expected an iOS device or simulator SDK.' >&2; exit 1 ;;
esac
dest="${DERIVED_FILE_DIR:?}"
mkdir -p "$dest"
stage=$(mktemp -d "$dest/tailnet.XXXXXX")
trap 'rm -rf "$stage"' EXIT
export CGO_ENABLED=1 GOOS=ios CC="$(xcrun --sdk "$PLATFORM_NAME" --find clang)"
export SDKROOT="$(xcrun --sdk "$PLATFORM_NAME" --show-sdk-path)"
archives=()
for arch in ${ARCHS:?}; do
    case "$arch" in
        arm64) export GOARCH=arm64 ;;
        x86_64) export GOARCH=amd64 ;;
        *) echo "error: Unsupported architecture $arch" >&2; exit 1 ;;
    esac
    export CGO_CFLAGS="-isysroot \"$SDKROOT\" -target $arch-apple-ios${IPHONEOS_DEPLOYMENT_TARGET:?}$suffix"
    export CGO_LDFLAGS="$CGO_CFLAGS"
    # Keep diagnostics and sign-in URLs off the log upload service.
    go build -mod=readonly -tags ts_omit_logtail -trimpath -buildmode=c-archive -ldflags="-s -w" -o "$stage/$arch.a" .
    archives+=("$stage/$arch.a")
done
xcrun lipo -create "${archives[@]}" -output "$stage/libFommiTailnet.a"
go list -mod=readonly -tags ts_omit_logtail -deps \
    -f '{{with .Module}}{{if not .Main}}{{.Path}} {{.Version}}|{{.Dir}}{{end}}{{end}}' . |
    LC_ALL=C sort -u > "$stage/modules"
{
    echo "Go runtime"
    goroot=$(go env GOROOT)
    if [[ -f "$goroot/LICENSE" ]]; then cat "$goroot/LICENSE"; else cat "$goroot/../LICENSE"; fi
    while IFS='|' read -r name dir; do
        [[ -n "$name" ]] || continue
        printf '\n\n%s\n' "$name"
        cat "$dir/LICENSE"
        if [[ -f "$dir/NOTICE" ]]; then cat "$dir/NOTICE"; fi
    done < "$stage/modules"
} > "$stage/notices"
grep -q '^tailscale.com v' "$stage/notices"
resources="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}"
mkdir -p "$resources"
mv "$stage/notices" "$resources/TailscaleNotices.txt"
mv "$stage/libFommiTailnet.a" "$dest/libFommiTailnet.a"
