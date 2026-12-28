// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "EchoMind",
    platforms: [.iOS(.v17), .macOS(.v13)],
    targets: [
        .target(name: "EchoCore", path: "Core"),
        .testTarget(name: "EchoCoreTests", dependencies: ["EchoCore"], path: "CoreTests")
    ],
    swiftLanguageModes: [.v6]
)
