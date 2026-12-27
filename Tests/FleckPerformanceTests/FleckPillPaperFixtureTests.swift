#if os(macOS)
import AppKit
import CryptoKit
import FleckCore
import Foundation
import SwiftUI
import Testing

@testable import FleckApp

/// Frozen Paper frames as the current JSX yields them:
/// `(expansion, energy, phase, activationMix, processingMix, signalOpacity, glint, glintOpacity)`.
private let paperStates: [(name: String, values: [Double])] = [
  ("standby", [0, 0, 0, 0, 0, 0, 0, 0]),
  ("opening", [0.5, 0, 0, 0, 0, 0.16, 0, 0]),
  ("arming", [1, 0, 0, 0, 0, 0.32, 0, 0]),
  ("listening", [1, 1, 0, 0, 0, 1, 0, 0]),
  ("listening-quiet", [1, 0, 0, 0, 0, 1, 0, 0]),
  ("processing", [1, 0, 0, 0, 1, 1, 89.0 / 201, 1]),
  ("handoff", [1, 0, 0, 0, 0.5, 1, 0, 0]),
  ("closing", [0.5, 0, 0, 0, 1, 0.5, 0, 0]),
]

private func paperFrame(_ index: Int) -> FleckPillArtworkFrame {
  let v = paperStates[index].values
  return FleckPillArtworkFrame(
    expansion: v[0], energy: v[1], phase: v[2], activationMix: v[3],
    processingMix: v[4], signalOpacity: v[5], glint: v[6], glintOpacity: v[7])
}

private struct PaperVariant {
  let name: String
  let theme: FleckColorTheme
  let appearance: FleckThemeAppearance
  var reduceTransparency = false
  var increasedContrast = false

  var colors: FleckRailColors {
    FleckRailColors(
      theme: FleckThemeSnapshot.resolve(
        colorTheme: theme, mode: appearance == .light ? .light : .dark,
        systemAppearance: appearance, reduceTransparency: reduceTransparency,
        increasedContrast: increasedContrast))
  }
}

/// Fleck Monochrome Light/Dark x Reduce Transparency x Increase Contrast, then
/// every other theme Light/Dark plain.
private let paperVariants: [PaperVariant] = {
  let monochrome = [FleckThemeAppearance.light, .dark].flatMap { appearance in
    [(false, false), (false, true), (true, false), (true, true)].map { flags in
      PaperVariant(
        name: "monochrome-\(appearance.rawValue)-rt\(flags.0 ? 1 : 0)-ic\(flags.1 ? 1 : 0)",
        theme: .monochrome, appearance: appearance,
        reduceTransparency: flags.0, increasedContrast: flags.1)
    }
  }
  let themes = FleckColorTheme.allCases.filter { $0 != .monochrome }.flatMap { theme in
    [FleckThemeAppearance.light, .dark].map {
      PaperVariant(name: "\(theme.rawValue)-\($0.rawValue)-rt0-ic0", theme: theme, appearance: $0)
    }
  }
  return monochrome + themes
}()

private let paperScales = [1, 2]
/// Index 4 is `monochrome-dark-rt0-ic0`: the light/dark pairs lead the matrix.
@MainActor private let paperColors = paperVariants[4].colors
private let paperCanvas = (
  width: Int(FleckPillGeometry.canvasSize.width),
  height: Int(FleckPillGeometry.canvasSize.height)
)

private func paperFileName(_ variant: PaperVariant, _ index: Int, _ scale: Int) -> String {
  "\(variant.name)-\(paperStates[index].name)@\(scale)x.png"
}

@MainActor
private func paperRender(_ index: Int, colors: FleckRailColors, scale: Int) -> CGImage? {
  let layers = FleckPillCanvasLayers(halo: !colors.reduceTransparency && !colors.increasedContrast)
  let renderer = ImageRenderer(content: FleckPillCanvas(frame: paperFrame(index), layers: layers, colors: colors))
  renderer.scale = CGFloat(scale)
  renderer.proposedSize = ProposedViewSize(
    width: FleckPillGeometry.canvasSize.width, height: FleckPillGeometry.canvasSize.height
  )
  renderer.isOpaque = false
  renderer.colorMode = .nonLinear
  return renderer.cgImage
}

private func paperAlpha(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat {
  bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)?.alphaComponent ?? 1
}

private func paperOpaqueSamples(_ bitmap: NSBitmapImageRep) -> Int {
  var opaque = 0
  for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
    for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) where paperAlpha(bitmap, x, y) > 0.004 {
      opaque += 1
    }
  }
  return opaque
}

private let paperCaptureDirectory = ProcessInfo.processInfo
  .environment["FLECK_PILL_PAPER_CAPTURE_DIR"].map(URL.init(fileURLWithPath:))

@Test(
  .timeLimit(.minutes(5)),
  .enabled(if: paperCaptureDirectory != nil, "Set FLECK_PILL_PAPER_CAPTURE_DIR")
)
@MainActor
func FleckPillPaperFixtureMatrixCapturesOneAndTwoX() throws {
  let output = try #require(paperCaptureDirectory)
    .appendingPathComponent("pill-paper", isDirectory: true)
  try #require(
    !FileManager.default.fileExists(atPath: output.path),
    "Refusing to overwrite an existing Paper fixture folder"
  )
  try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

  var files: [String: String] = [:]
  var monochrome = 0
  for variant in paperVariants {
    let colors = variant.colors
    for scale in paperScales {
      for index in paperStates.indices {
        let name = paperFileName(variant, index, scale)
        let image = try #require(paperRender(index, colors: colors, scale: scale), "\(name)")
        let bitmap = NSBitmapImageRep(cgImage: image)
        let data = try #require(bitmap.representation(using: .png, properties: [:]), "\(name)")
        #expect(image.width == paperCanvas.width * scale && image.height == paperCanvas.height * scale)
        #expect(bitmap.hasAlpha, "\(name) must carry alpha")
        let edges = [(0, 0), (image.width - 1, 0), (0, image.height - 1), (image.width - 1, image.height - 1)]
        #expect(
          edges.allSatisfy { paperAlpha(bitmap, $0.0, $0.1) < 0.004 },
          "\(name) background must stay clear"
        )
        if scale == 2, index == 3, paperOpaqueSamples(bitmap) == 0 {
          Issue.record("\(name) rendered no pill pixels")
        }
        try data.write(to: output.appendingPathComponent(name), options: .atomic)
        files[name] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if variant.theme == .monochrome { monochrome += 1 }
      }
    }
  }
  #expect(monochrome == 128, "Fleck Monochrome must produce 128 PNGs")
  #expect(files.count - monochrome == 224, "Other themes must produce 224 PNGs")

  let manifest = try JSONSerialization.data(
    withJSONObject: [
      "canvas": [paperCanvas.width, paperCanvas.height], "scales": paperScales, "files": files,
    ], options: [.prettyPrinted, .sortedKeys])
  try manifest.write(to: output.appendingPathComponent("pill-paper-fixtures.json"), options: .atomic)
  let written = try FileManager.default.contentsOfDirectory(atPath: output.path).sorted()
  #expect(written == (Array(files.keys) + ["pill-paper-fixtures.json"]).sorted())
  print("FLECK_PILL_PAPER_CAPTURE \(output.path) files=\(files.count)")
}

private enum PillPerf {
  static let optIn = ProcessInfo.processInfo.environment["FLECK_PERF_RUN"] == "1"
  #if DEBUG
  static let configuration = "debug"
  #else
  static let configuration = "release"
  #endif
  static let releaseOptIn = (optIn && configuration == "release")

  static let samples = 500
  static let warmups = 8
  static let tickBatch = 32
  static let rendererScale = 2
  /// The runner derives configuration and build system and supplies the Swift version.
  static func metadata() throws -> [String: Any] {
    let environment = ProcessInfo.processInfo.environment
    let buildSystem = environment["FLECK_PERF_BUILD_SYSTEM"] ?? ""
    let swiftVersion = environment["FLECK_PERF_SWIFT_VERSION"] ?? ""
    guard environment["FLECK_PERF_RUN"] == "1",
      environment["FLECK_PERF_CONFIGURATION"] == configuration,
      ["default", "native", "swiftbuild", "xcode"].contains(buildSystem),
      !swiftVersion.isEmpty
    else { throw PillPerfError.invalidRunEnvironment }
    return [
      "configuration": configuration,
      "buildSystem": buildSystem,
      "swiftVersion": swiftVersion,
      "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
    ]
  }

  /// Nearest rank over the sorted samples.
  static func percentile(_ sorted: [Int64], _ fraction: Double) -> Int64 {
    guard !sorted.isEmpty else { return 0 }
    let rank = Int((fraction * Double(sorted.count)).rounded(.up))
    return sorted[min(max(rank, 1), sorted.count) - 1]
  }

  static func emit(
    _ caseID: String, _ samples: [Int64], perSample: Int, _ metadata: [String: Any],
    fields: [String: Any] = [:]
  ) {
    let sorted = samples.sorted()
    var record: [String: Any] = [
      "schemaVersion": 1, "caseID": caseID, "warmups": warmups,
      "measuredOperations": samples.count * perSample, "rawSamplesNanoseconds": samples,
      "p50Nanoseconds": percentile(sorted, 0.5), "p95Nanoseconds": percentile(sorted, 0.95),
      "p99Nanoseconds": percentile(sorted, 0.99),
      "limitation": "Synchronous CPU only; not compositor or window-server frame cadence.",
    ]
    record.merge(metadata) { _, new in new }
    record.merge(fields) { _, new in new }
    guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
    else { Issue.record("Could not encode the pill performance record"); return }
    print("FLECK_PILL_PERF_RESULT \(String(decoding: data, as: UTF8.self))")
  }
}

private enum PillPerfError: Error {
  case invalidRunEnvironment
}

/// One fixed 120 Hz listening tick per call, driven by a fixed energy sequence.
@MainActor
private final class PillTicker {
  private static let sessionID = UUID(uuidString: "B1B2C3D4-E5F6-4788-99AA-BBCCDDEEFF00")!
  let model = FleckPillLivePresentationModel()
  private var step = 0

  static func energy(_ step: Int) -> Double { 0.5 + 0.5 * sin(2 * .pi * Double(step % 24) / 24) }

  init() {
    model.presentArming(sessionID: Self.sessionID, at: 0, reduceMotion: false)
    model.presentListening(
      sessionID: Self.sessionID, at: 0.30, displayedEnergy: Self.energy(0), reduceMotion: false
    )
  }

  func tickBatch() {
    for _ in 0..<PillPerf.tickBatch {
      model.tick(
        at: 0.30 + Double(step) / 120, displayedEnergy: Self.energy(step), reduceMotion: false
      )
      step += 1
    }
  }
}

@MainActor
private func pillMeasure(_ work: @MainActor () -> Void, perSample: Int) -> [Int64] {
  let clock = ContinuousClock()
  var samples: [Int64] = []
  for _ in 0..<PillPerf.samples {
    let start = clock.now
    work()
    let parts = start.duration(to: clock.now).components
    samples.append((parts.seconds * 1_000_000_000 + parts.attoseconds / 1_000_000_000) / Int64(perSample))
  }
  return samples
}

@Test(.timeLimit(.minutes(15)), .enabled(if: PillPerf.releaseOptIn, "Release opt-in only"))
@MainActor
func FleckPillLiveModelTickMicrobenchmark() throws {
  let metadata = try PillPerf.metadata()
  let ticker = PillTicker()
  #expect(ticker.model.state == .listening && ticker.model.isVisible)
  for _ in 0..<PillPerf.warmups { ticker.tickBatch() }

  let samples = pillMeasure(ticker.tickBatch, perSample: PillPerf.tickBatch)
  #expect(ticker.model.state == .listening && ticker.model.frame.energy > 0.01)

  PillPerf.emit(
    "pill.model.tick.listening", samples, perSample: PillPerf.tickBatch, metadata,
    fields: ["publishesFrames": true]
  )
}

/// Production canvas raster cost at 2x: synchronous in-process raster work, not
/// compositor or window-server frame cadence.
@Test(.timeLimit(.minutes(15)), .enabled(if: PillPerf.releaseOptIn, "Release opt-in only"))
@MainActor
func FleckPillCanvasRasterCostAtTwoXMicrobenchmark() throws {
  let metadata = try PillPerf.metadata()
  let scale = PillPerf.rendererScale

  let probe = try #require(paperRender(3, colors: paperColors, scale: scale))
  #expect(probe.width == paperCanvas.width * scale)
  #expect(paperOpaqueSamples(NSBitmapImageRep(cgImage: probe)) > 0)
  for _ in 0..<PillPerf.warmups {
    for index in paperStates.indices { _ = paperRender(index, colors: paperColors, scale: scale) }
  }

  var renderedImages = 0
  let samples = pillMeasure(
    {
      for index in paperStates.indices where paperRender(index, colors: paperColors, scale: scale) != nil {
        renderedImages += 1
      }
    },
    perSample: paperStates.count
  )
  #expect(renderedImages == PillPerf.samples * paperStates.count)
  PillPerf.emit(
    "pill.canvas.raster2x.eight_states", samples, perSample: paperStates.count, metadata,
    fields: [
      "variant": paperVariants[4].name, "rendererScale": scale,
      "states": paperStates.map(\.name),
    ]
  )
}
#endif
