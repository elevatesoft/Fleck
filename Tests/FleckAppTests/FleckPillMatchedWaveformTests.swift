#if os(macOS) && DEBUG
import AppKit
import FleckCore
import SwiftUI
import Testing

@testable import FleckApp

@Test @MainActor func FleckPillMatchedWaveformWritesOffscreenFramesWhenRequested() throws {
  guard let path = ProcessInfo.processInfo.environment["FLECK_MATCHED_PILL_CAPTURE_DIRECTORY"] else {
    return
  }
  let directory = URL(fileURLWithPath: path, isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  let theme = FleckThemeSnapshot.resolve(
    colorTheme: .capy, mode: .dark, systemAppearance: .dark,
    reduceTransparency: false, increasedContrast: false
  )
  let colors = FleckRailColors(theme: theme, usesLiquidGlass: false)
  let samples = [("quiet", 0.0, false), ("active", 0.5, false), ("processing", 0, true)]
  let passes = [("shell", false, false), ("core", true, false), ("production", true, true)]
  for (name, energy, processing) in samples {
    let frame = FleckPillArtworkFrame(
      expansion: 1, energy: energy, phase: 0, activationMix: 0,
      processingMix: processing ? 1 : 0, signalOpacity: 1,
      glint: processing ? 0.5 : 0, glintOpacity: processing ? 1 : 0
    )
    for (pass, signal, halo) in passes {
      let layers = FleckPillCanvasLayers(rim: true, signal: signal, halo: halo)
      let renderer = ImageRenderer(content: ZStack {
        Color.black
        FleckPillCanvas(frame: frame, layers: layers, colors: colors)
      }.frame(width: 180, height: 39).environment(\.colorScheme, .dark))
      renderer.proposedSize = ProposedViewSize(width: 180, height: 39)
      renderer.scale = 2
      renderer.isOpaque = true
      renderer.colorMode = .nonLinear
      let image = try #require(renderer.cgImage)
      #expect(image.width == 360 && image.height == 78)
      let bitmap = NSBitmapImageRep(cgImage: image)
      let png = try #require(bitmap.representation(using: .png, properties: [:]))
      try png.write(to: directory.appendingPathComponent("\(name)-\(pass)-2x.png"), options: .withoutOverwriting)
    }
  }
}
#endif
