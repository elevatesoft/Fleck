// swift-tools-version: 6.2
import Foundation
import PackageDescription

guard let arm = ProcessInfo.processInfo.environment["FLECK_ASR_ARM"] else {
  fatalError("Set FLECK_ASR_ARM explicitly")
}
let settings: [SwiftSetting]
let dependency: Package.Dependency
let source = "https://github.com/FluidInference/FluidAudio.git"
switch arm {
case "parakeet-v2":
  settings = [.define("PARAKEET_V2")]
  dependency = .package(url: source, revision: "19600a485baa4998812e4654b70d2bab8f2c9949")
case "transcribepsy2":
  settings = [.define("TRANSCRIBE_PSY2")]
  dependency = .package(url: source, revision: "7e73ea3099706a21cf06e478c4440d1e9cdd0830", traits: [])
case "cohere-nano":
  settings = [.define("COHERE_NANO")]
  dependency = .package(url: source, revision: "7e73ea3099706a21cf06e478c4440d1e9cdd0830", traits: [])
default:
  fatalError("Unknown FLECK_ASR_ARM")
}

let package = Package(
  name: "FleckASRComparison",
  platforms: [.macOS(.v14)],
  products: [.executable(name: "fleck-asr-comparison", targets: ["Batch"])],
  dependencies: [dependency],
  targets: [.executableTarget(
    name: "Batch",
    dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
    swiftSettings: settings
  )]
)
