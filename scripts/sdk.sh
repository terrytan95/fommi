# CLT 27.2 lacks SwiftUIMacros. Use its bundled 26 SDK without changing xcode-select.
dev=$(xcode-select -p)
sdk=$(xcrun --sdk macosx --show-sdk-path)
if [[ "$dev" == */CommandLineTools && -d "$dev/SDKs/MacOSX26.sdk" ]]; then
    sdk="$dev/SDKs/MacOSX26.sdk"
fi

# Link one native implementation of the six-digit exchange into both Apple targets.
pairlib="$PWD/.build/libFommiCode.a"
mac_minimum=$(plutil -extract LSMinimumSystemVersion raw macOS/Info.plist)
[[ "$mac_minimum" =~ ^[0-9]+\.[0-9]+$ ]]
mkdir -p .build
build_pair_archive() {
    local dest=$1 flags="${2:-} -mmacosx-version-min=$mac_minimum"
    (cd PairCode && CGO_ENABLED=1 MACOSX_DEPLOYMENT_TARGET="$mac_minimum" CGO_CFLAGS="$flags" \
        CGO_LDFLAGS="$flags" SDKROOT="$sdk" go build -trimpath -mod=readonly -buildmode=c-archive \
        -ldflags="-s -w" -o "$dest" ./mac)
}
build_pair_archive "$pairlib"
