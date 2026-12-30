// swift-tools-version: 6.2
import Foundation
import PackageDescription

// scripts/sdk.sh builds the host archive before SwiftPM or Xcode links Fommi.
let archive = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent(".build/libFommiCode.a").path

let package = Package(
    name: "Fommi",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-certificates.git", exact: "1.23.1")
    ],
    targets: [
        .systemLibrary(name: "FommiCode", path: "PairCode/bridge"),
        .executableTarget(name: "Fommi", dependencies: [
            "FommiCode",
            .product(name: "X509", package: "swift-certificates")
        ], resources: [.process("Shared/Resources")], linkerSettings: [.unsafeFlags(["-Xlinker", archive])]),
        .testTarget(name: "FommiTests", dependencies: ["Fommi"])
    ]
)
