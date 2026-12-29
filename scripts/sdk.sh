# CLT 27.2 lacks SwiftUIMacros. Use its bundled 26 SDK without changing xcode-select.
dev=$(xcode-select -p)
sdk=$(xcrun --sdk macosx --show-sdk-path)
if [[ "$dev" == */CommandLineTools && -d "$dev/SDKs/MacOSX26.sdk" ]]; then
    sdk="$dev/SDKs/MacOSX26.sdk"
fi
