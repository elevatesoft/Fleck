#if os(macOS)
import AppKit
import FleckCore
import SwiftUI
import Testing

@testable import FleckApp

private let captureDirectory = ProcessInfo.processInfo.environment["FLECK_PILL_PAPER_CAPTURE_DIR"]

@Test(.enabled(if: captureDirectory != nil, "Set FLECK_PILL_PAPER_CAPTURE_DIR"))
@MainActor
func FleckPillPaperErrorsCaptureOneAndTwoX() throws {
  let directory = URL(fileURLWithPath: try #require(captureDirectory))
    .appendingPathComponent("pill-errors", isDirectory: true)
  try #require(!FileManager.default.fileExists(atPath: directory.path))
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  let names = [
    "microphone-blocked", "speech-access-blocked", "speech-unavailable", "couldnt-transcribe",
    "no-speech-heard", "dictation-interrupted", "couldnt-insert-text", "couldnt-save",
  ]
  let standby = FleckPillArtworkFrame(
    expansion: 0, energy: 0, phase: 0, activationMix: 0,
    processingMix: 0, signalOpacity: 0, glint: 0, glintOpacity: 0
  )
  var count = 0
  for theme in FleckColorTheme.allCases {
    for appearance in [FleckThemeAppearance.light, .dark] {
      let colors = FleckRailColors(theme: .resolve(
        colorTheme: theme, mode: appearance == .light ? .light : .dark,
        systemAppearance: appearance, reduceTransparency: false, increasedContrast: false
      ))
      for (kind, name) in zip(FleckErrorKind.paperCases, names) {
        let action = try #require(kind.actionTitle)
        let presentation = FleckErrorPresentation(
          kind: kind, sessionID: nil, phase: .default, dismissal: 0, target: .standby,
          sourceFrame: nil, messageOverride: nil, actionToken: nil
        )
        let layout = presentation.layout
        #expect(layout.usesPaperV6)
        let view = ZStack {
          FleckErrorCanvas(
            presentation: presentation, frame: standby, sourceFrame: nil,
            increaseContrast: false, reduceTransparency: false, colors: colors
          )
          FleckPaperErrorRow(
            message: kind.message, layout: layout, ink: colors.paperErrorInk,
            light: colors.errorShellIsLight
          ) {
            Button(action) {}
              .buttonStyle(FleckPaperErrorChipStyle(ink: colors.paperErrorInk, light: colors.errorShellIsLight))
          }
        }
        .frame(width: layout.canvasWidth, height: layout.canvasHeight)
        for scale in [1, 2] {
          let renderer = ImageRenderer(content: view)
          renderer.scale = CGFloat(scale)
          let image = try #require(renderer.cgImage)
          #expect(image.height == 56 * scale)
          #expect(abs(Double(image.width) - layout.canvasWidth * Double(scale)) <= 1)
          let bitmap = NSBitmapImageRep(cgImage: image)
          #expect(bitmap.hasAlpha)
          let png = try #require(bitmap.representation(using: .png, properties: [:]))
          try png.write(to: directory.appendingPathComponent(
            "\(theme.rawValue)-\(appearance.rawValue)-\(name)@\(scale)x.png"
          ))
          count += 1
        }
      }
    }
  }
  #expect(count == 256)
}
#endif
