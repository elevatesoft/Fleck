// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FleckCleanup",
    platforms: [.macOS(.v14)],
    products: [.library(name: "FleckCleanup", targets: ["FleckCleanup"])],
    targets: [
        .target(name: "FleckCleanup"),
        .executableTarget(name: "cleanup-check", dependencies: ["FleckCleanup"]),
        .testTarget(name: "FleckCleanupTests", dependencies: ["FleckCleanup"]),
    ]
)
