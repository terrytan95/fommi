#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app_version=$(./scripts/version.sh)
root="$PWD"
mkdir -p .build/windows
stage=$(mktemp -d "$root/.build/windows/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
cp -R Windows/{go.mod,go.sum,*.go,internal} "$stage/"
cd "$stage"
go mod verify
helper="resources$(go env GOEXE)"
go build -mod=readonly -o "$helper" ./internal/resources
# The staging tree can be nested in a different checkout. Never stamp a parent repository.
for arch in amd64 arm64; do
    "./$helper" create "$arch" "$root/Mobile/Assets.xcassets/AppIcon.appiconset/Fommi.png" "$app_version"
    exe="Fommi-$arch.exe"
    GOOS=windows GOARCH="$arch" CGO_ENABLED=0 go build -buildvcs=false -mod=readonly -trimpath -ldflags "-H=windowsgui" -o "$exe" .
    "./$helper" verify "$arch" "$exe" "$app_version"
    echo "$arch · Fommi $app_version, PE GUI, both icons and standard-user manifest verified"
done
{
    echo "Go runtime"
    goroot=$(go env GOROOT)
    if [[ -f "$goroot/LICENSE" ]]; then
        cat "$goroot/LICENSE"
    else
        # Homebrew installs Go in libexec and keeps the license one directory above.
        cat "$goroot/../LICENSE"
    fi
    for module in github.com/rodrigocfd/windigo github.com/skip2/go-qrcode golang.org/x/sys; do
        go list -m "$module"
        dir=$(go list -m -f '{{.Dir}}' "$module")
        cat "$dir"/LICENSE*
    done
} > ThirdPartyNotices.txt
mv Fommi-*.exe ThirdPartyNotices.txt "$root/.build/windows/"
