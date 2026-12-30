#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app_version=$(./scripts/version.sh)
root="$PWD"
mkdir -p .build/windows
stage=$(mktemp -d "$root/.build/windows/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Windows"
cp -R Windows/{go.mod,go.sum,*.go,internal} "$stage/Windows/"
mkdir "$stage/PairCode"
cp PairCode/{go.mod,go.sum,code.go} "$stage/PairCode/"
cd "$stage/Windows"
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
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 bash "$root/scripts/go-notices.sh" . > ThirdPartyNotices.txt
mv Fommi-*.exe ThirdPartyNotices.txt "$root/.build/windows/"
