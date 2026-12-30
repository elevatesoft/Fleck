// swift-tools-version: 6.0

import PackageDescription
import Foundation

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let infoPlistPath = packageRoot
    .appendingPathComponent("Sources/FleckApp/Info.plist").path
let enhancedCandidateEnabled =
    ProcessInfo.processInfo.environment["FLECK_ENHANCED_CANDIDATE"] == "1"
let appleDictationOnly =
    ProcessInfo.processInfo.environment["FLECK_APPLE_DICTATION_ONLY"] == "1"
precondition(!appleDictationOnly || !enhancedCandidateEnabled,
    "Apple-only dictation cannot be combined with the enhanced candidate")
let sparkleEnabled =
    ProcessInfo.processInfo.environment["FLECK_BUILD_WITHOUT_SPARKLE"] != "1"

var packageDependencies: [Package.Dependency] = [
    .package(
        url: "https://github.com/modelcontextprotocol/swift-sdk.git",
        revision: "a0ae212ebf6eab5f754c3129608bc5557637e605"
    ),
]
packageDependencies.append(.package(path: "Packages/FleckFiling"))
packageDependencies.append(.package(path: "Packages/FleckNext"))
var appDependencies: [Target.Dependency] = [
    .product(name: "FleckFiling", package: "FleckFiling"),
    .product(name: "FleckNext", package: "FleckNext"),
    "FleckCore",
    "FleckAgentProtocol",
    "CFleckEventHTTP",
]
var appExcludes = [
    "Info.plist",
    "Resources",
    "EnhancedModelManager.swift",
    "EnhancedSpeechCapture.swift",
]
var appResources: [Resource] = []
var coreSwiftSettings: [SwiftSetting] = []
var appSwiftSettings: [SwiftSetting] = []
var appTestSwiftSettings: [SwiftSetting] = []

if appleDictationOnly {
    appSwiftSettings.append(.define("FLECK_APPLE_DICTATION_ONLY"))
}

if sparkleEnabled {
    packageDependencies.append(
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.0")
    )
    appDependencies.append(.product(name: "Sparkle", package: "sparkle"))
}

if enhancedCandidateEnabled {
    packageDependencies.append(
        .package(url: "https://github.com/apple/swift-system.git", exact: "1.7.5")
    )
    packageDependencies.append(
        .package(url: "https://github.com/apple/swift-log.git", exact: "1.14.0")
    )
    packageDependencies.append(.package(path: "Packages/FleckCleanup"))
    appDependencies.append(.product(name: "FleckCleanup", package: "FleckCleanup"))
    packageDependencies.append(
        .package(path: "Packages/FleckEnhancedCandidateDependencies")
    )
    appDependencies.append(
        .product(
            name: "FleckEnhancedCandidateDependencies",
            package: "FleckEnhancedCandidateDependencies"
        )
    )
    appExcludes = [
        "Info.plist",
        "Resources/FleckChangelog.json",
        "Resources/FleckChangelogMedia",
    ]
    appResources.append(.process("Resources"))
    let requested = SwiftSetting.define(
        "CLEAN_DICTATION_ENHANCED_CANDIDATE_REQUESTED"
    )
    coreSwiftSettings.append(requested)
    appSwiftSettings.append(requested)
    appTestSwiftSettings.append(requested)
    let candidate = SwiftSetting.define("CLEAN_DICTATION_ENHANCED_CANDIDATE")
    coreSwiftSettings.append(candidate)
    appSwiftSettings.append(candidate)
    appTestSwiftSettings.append(candidate)
}

let editorTestTargets: [Target] = appleDictationOnly
    ? [.testTarget(name: "FleckAppleDictationTests", dependencies: ["FleckApp", "FleckCore"])]
    : [
        .testTarget(
            name: "FleckAppTests",
            dependencies: [
                "FleckApp",
                "FleckAgentBridge",
                "CFleckEventHTTPTestSupport",
                "FleckMCPFixtureSupport",
            ],
            swiftSettings: appTestSwiftSettings
        ),
        .testTarget(
            name: "FleckPerformanceTests",
            dependencies: ["FleckApp", "FleckCore"],
            swiftSettings: appTestSwiftSettings
        ),
    ]

let package = Package(
    name: "Fleck",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "FleckCore", targets: ["FleckCore"]),
        .library(
            name: "FleckAgentProtocol",
            targets: ["FleckAgentProtocol"]
        ),
        .library(
            name: "FleckModelEvaluation",
            targets: ["FleckModelEvaluation"]
        ),
        .executable(name: "Fleck", targets: ["FleckApp"]),
        .executable(name: "fleck-agent", targets: ["FleckAgentBridge"]),
        .executable(
            name: "fleck-model-eval",
            targets: ["FleckModelEvaluator"]
        ),
        .executable(name: "fleck-capture-lab", targets: ["FleckCaptureLab"]),
    ],
    dependencies: packageDependencies,
    targets: [
        .target(
            name: "FleckCore",
            swiftSettings: coreSwiftSettings
        ),
        .target(
            name: "FleckAgentProtocol",
            dependencies: ["FleckCore"]
        ),
        .target(
            name: "CFleckEventHTTP",
            path: "Sources/CFleckEventHTTP",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("curl"),
                .linkedFramework("CFNetwork"),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        .target(
            name: "FleckModelEvaluation",
            dependencies: ["FleckCore"]
        ),
        .executableTarget(
            name: "FleckModelEvaluator",
            dependencies: ["FleckModelEvaluation"]
        ),
        .executableTarget(
            name: "FleckApp",
            dependencies: appDependencies,
            exclude: appExcludes,
            resources: appResources,
            swiftSettings: appSwiftSettings,
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", infoPlistPath,
                ])
            ]
        ),
        .executableTarget(
            name: "FleckAgentBridge",
            dependencies: [
                "FleckCore",
                "FleckAgentProtocol",
                .product(name: "MCP", package: "swift-sdk"),
            ]
        ),
        .executableTarget(
            name: "FleckCaptureLab",
            dependencies: ["FleckCore"]
        ),
        .target(
            name: "FleckMCPFixtureSupport",
            path: "Tests/FleckMCPFixtureSupport"
        ),
        .testTarget(
            name: "FleckCoreTests",
            dependencies: ["FleckCore", "FleckMCPFixtureSupport"]
        ),
        .testTarget(
            name: "FleckAgentProtocolTests",
            dependencies: ["FleckAgentProtocol", "FleckCore"]
        ),
        .testTarget(
            name: "FleckModelEvaluationTests",
            dependencies: ["FleckModelEvaluation"]
        ),
        .target(
            name: "CFleckEventHTTPTestSupport",
            path: "Tests/CFleckEventHTTPTestSupport",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("../../Sources/CFleckEventHTTP/include"),
            ],
            linkerSettings: [
                .linkedLibrary("curl"),
            ]
        ),
        .testTarget(
            name: "FleckAgentBridgeTests",
            dependencies: ["FleckAgentBridge"]
        ),
        .testTarget(
            name: "FleckCaptureLabTests",
            dependencies: ["FleckCaptureLab", "FleckCore"]
        ),
    ] + editorTestTargets,
    cLanguageStandard: .c11
)
