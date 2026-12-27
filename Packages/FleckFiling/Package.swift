// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FleckFiling",
    platforms: [.macOS(.v14)],
    products: [.library(name: "FleckFiling", targets: ["FleckFiling"])],
    targets: [
        .target(name: "FleckFiling"),
        .executableTarget(name: "filing-check", dependencies: ["FleckFiling"]),
        .testTarget(name: "FleckFilingTests", dependencies: ["FleckFiling"]),
    ]
)
