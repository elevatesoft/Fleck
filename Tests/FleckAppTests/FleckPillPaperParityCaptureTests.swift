#if os(macOS) && DEBUG
  import AppKit
  import Foundation
  import FleckCore
  import Testing

  @testable import FleckApp

  @Test @MainActor func FleckPillPaperParityCapturesErrorAndRoutingStatesWhenRequested() throws {
    guard let path = ProcessInfo.processInfo.environment["FLECK_PAPER_PARITY_CAPTURE_DIR"] else { return }
    let directory = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let captureID = UUID()
    let chooser = DictationCapsuleChooser(ambiguity: .init(
      captureID: captureID,
      choices: [
        .init(destination: .init(noteID: UUID(), title: "Release checklist"), contextHint: "Synthetic"),
        .init(destination: .init(noteID: UUID(), title: "Build notes"), contextHint: "Synthetic"),
      ]
    ))
    let routing = DictationCapsuleContext(
      status: .routingFailure(status: "Destination unavailable", message: "Synthetic"),
      sessionID: captureID
    )
    let states: [(String, DictationCapsuleContext, DictationCapsuleAction?, DictationCapsuleChooser?)] = [
      ("microphone", .init(status: .failed("Microphone permission denied."), failureStage: .capture,
        failureKind: .microphoneAccess), nil, nil),
      ("no-speech", .init(status: .noSpeech), nil, nil),
      ("insertion", .init(status: .failed("Unable to insert dictated text."), sessionID: UUID(),
        failureStage: .save, failureProvenance: .insertion, failureKind: .save), .copy, nil),
      ("repairing", .init(status: .repairingModel), nil, nil),
      ("routing-choose-note", routing, nil, chooser),
      ("routing-keep-in-inbox", routing, nil, DictationCapsuleChooser(ambiguity: .init(captureID: captureID, choices: []))),
    ]
    for appearance in [FleckThemeAppearance.dark, .light] {
      for (name, context, action, stateChooser) in states {
        let controller = DictationCapsuleController(automaticallyAdvancesLivePill: false)
        controller.setPanelVisibilitySuppressedForTesting(true)
        controller.setReduceMotionOverrideForTesting(true)
        controller.setAccessibilityEnvironmentOverridesForTesting(reduceTransparency: true, increasedContrast: false)
        defer { controller.dismiss() }
        controller.updateTheme(.resolve(
          colorTheme: .monochrome, mode: .system, systemAppearance: appearance,
          reduceTransparency: true, increasedContrast: false
        ))
        controller.render(context, action: action, chooser: stateChooser, onChoice: { _, _ in })
        let host = try #require(controller.panel.contentView)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width), pixelsHigh: Int(host.bounds.height),
          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
          bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: rep)
        if appearance == .dark, name == "insertion" || name.hasPrefix("routing-") {
          try expectDarkCaptionAndRim(rep, isRouting: name.hasPrefix("routing-"))
        }
        let data = try #require(rep.representation(using: .png, properties: [:]))
        try data.write(to: directory.appendingPathComponent("\(appearance.rawValue)-\(name).png"))
      }
    }
  }

  @MainActor
  private func expectDarkCaptionAndRim(_ bitmap: NSBitmapImageRep, isRouting: Bool) throws {
    let layout = isRouting ? FleckErrorLayout.routing : .approved
    try #require(bitmap.pixelsWide == Int(layout.canvasWidth) && bitmap.pixelsHigh == Int(layout.canvasHeight))
    func rgbOverBlack(at x: Int, _ y: Int) -> [CGFloat] {
      guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return [0, 0, 0] }
      return [color.redComponent, color.greenComponent, color.blueComponent].map { $0 * color.alphaComponent * 255 }
    }
    let center = Int(layout.canvasWidth / 2)
    let rim = rgbOverBlack(at: center, Int(layout.topInset))
    for (value, paper) in zip(rim, [CGFloat(41), 41, 43]) {
      #expect(abs(value - paper) <= 3)
    }
    let capY = isRouting ? 34..<56 : 24..<47
    let capX = isRouting ? 100..<295 : 60..<228
    var inkMinX = capX.upperBound
    var inkMaxX = 0
    var inkMinY = capY.upperBound
    for y in capY {
      for x in capX where (rgbOverBlack(at: x, y).min() ?? 0) >= 115 {
        inkMinX = min(inkMinX, x)
        inkMaxX = max(inkMaxX, x)
        inkMinY = min(inkMinY, y)
      }
    }
    let width = inkMaxX - inkMinX + 1
    if isRouting {
      #expect((149...155).contains(width))
      let rim = [CGFloat(47), 47, 51]
      let edge = try #require((287..<319).first { x in
        zip(rgbOverBlack(at: x, Int(layout.contentCenterY)), rim).allSatisfy { abs($0 - $1) <= 3 }
      })
      #expect((294...298).contains(edge))
      #expect((9...13).contains(edge - inkMaxX - 1))
      #expect((37...40).contains(inkMinY))
    } else {
      #expect((122...128).contains(width))
      #expect((27...29).contains(inkMinY))
    }
  }

  @Test @MainActor func FleckPillDisplayLinkRequestsTheDisplayMaximumRate() {
    let range = FleckPillDisplayLinkDriver.frameRateRange(for: NSScreen.main, reduceMotion: false)
    let reportedRate = NSScreen.main?.maximumFramesPerSecond ?? 0
    let maximum = Float(reportedRate > 0 ? reportedRate : 60)
    #expect(range.maximum == maximum)
    #expect(range.preferred == maximum)
    #expect(range.minimum <= (range.preferred ?? 0))
    let reduced = FleckPillDisplayLinkDriver.frameRateRange(for: NSScreen.main, reduceMotion: true)
    #expect(reduced.preferred == 15)
  }

  @Test @MainActor func FleckPillRoutingFailureReturnsToStandbyEvenWithAChooser() throws {
    let controller = DictationCapsuleController(automaticallyAdvancesLivePill: false)
    controller.setPanelVisibilitySuppressedForTesting(true)
    controller.setReduceMotionOverrideForTesting(true)
    defer { controller.dismiss() }
    let captureID = UUID()
    let routing = DictationCapsuleContext(
      status: .routingFailure(status: "Destination unavailable", message: "Synthetic"),
      sessionID: captureID
    )
    controller.render(routing)
    #expect(controller.currentContext.status == .idle)
    #expect(controller.errorPresentationModel.presentation == nil)

    let keepOnly = DictationCapsuleChooser(ambiguity: .init(captureID: captureID, choices: []))
    controller.render(routing, chooser: keepOnly)
    #expect(controller.currentContext.status == .idle)
    #expect(controller.currentChooser == nil)
    #expect(keepOnly.menuTitle == keepOnly.keepInboxTitle)
    #expect(controller.errorPresentationModel.presentation == nil)
  }
#endif
