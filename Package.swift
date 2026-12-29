// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Fommi",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "Fommi")
    ]
)
