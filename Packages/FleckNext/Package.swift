// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FleckNext",
    platforms: [.macOS(.v14)],
    products: [.library(name: "FleckNext", targets: ["FleckNext"])],
    targets: [
        .target(name: "FleckNext"),
        .testTarget(name: "FleckNextTests", dependencies: ["FleckNext"]),
    ]
)
