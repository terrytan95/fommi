# CLT 27.2 lacks SwiftUIMacros. Use its bundled 26 SDK without changing xcode-select.
dev=$(xcode-select -p)
sdk=$(xcrun --sdk macosx --show-sdk-path)
if [[ "$dev" == */CommandLineTools && -d "$dev/SDKs/MacOSX26.sdk" ]]; then
    sdk="$dev/SDKs/MacOSX26.sdk"
fi

# Link one native implementation of the six-digit exchange into both Apple targets.
pairlib="$PWD/.build/libFommiCode.a"
mkdir -p .build
(cd PairCode && CGO_ENABLED=1 MACOSX_DEPLOYMENT_TARGET=26.0 CGO_CFLAGS=-mmacosx-version-min=26.0 SDKROOT="$sdk" go build -trimpath -mod=readonly -buildmode=c-archive \
    -ldflags="-s -w" -o "$pairlib" ./mac)
