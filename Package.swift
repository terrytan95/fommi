// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Fommi",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-certificates.git", exact: "1.23.1")
    ],
    targets: [
        .executableTarget(name: "Fommi", dependencies: [
            .product(name: "X509", package: "swift-certificates")
        ], resources: [.process("Shared/Resources")]),
        .testTarget(name: "FommiTests", dependencies: ["Fommi"])
    ]
)
