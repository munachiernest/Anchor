// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Anchor",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AnchorCore"),
        .executableTarget(name: "Anchor", dependencies: ["AnchorCore"]),
        .executableTarget(name: "AnchorGuard", dependencies: ["AnchorCore"]),
        .executableTarget(name: "AnchorNotice", dependencies: ["AnchorCore"]),
        .testTarget(name: "AnchorCoreTests", dependencies: ["AnchorCore"]),
    ]
)
