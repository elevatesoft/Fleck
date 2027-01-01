import AppKit
import FleckCore
import Combine
import QuartzCore
import SwiftUI
import Testing

@testable import FleckApp

private func capsuleContext(
  _ status: DictationCapsuleStatus,
  sessionID: UUID = UUID(uuidString: "A4D2C8B4-7C8A-4A6B-B7CC-06C2B3F2C1D1")!,
  mode: DictationMode? = .smartCapture,
  stage: DictationPipelineStage? = .capture,
  cleanup: DictationCleanupOutcome? = nil,
  failureStage: DictationPipelineStage? = nil,
  failureKind: DictationCapsuleFailureKind? = nil
) -> DictationCapsuleContext {
  DictationCapsuleContext(
    status: status,
    sessionID: sessionID,
    trigger: .pointer,
    mode: mode,
    isHandsFree: true,
    pipelineStage: stage,
    cleanupOutcome: cleanup,
    failureStage: failureStage,
    failureKind: failureKind
  )
}

private final class LayoutProbeView: NSView {
  let probeIdentifier: String

  init(identifier: String) {
    self.probeIdentifier = identifier
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

private struct LayoutProbe: NSViewRepresentable {
  let identifier: String

  func makeNSView(context: Context) -> LayoutProbeView {
    LayoutProbeView(identifier: identifier)
  }

  func updateNSView(_ nsView: LayoutProbeView, context: Context) {}
}

@MainActor
private func descendants(of view: NSView) -> [NSView] {
  view.subviews + view.subviews.flatMap(descendants)
}

@MainActor
private func renderedActionButton(in host: NSView) -> NSView? {
  let performClick = #selector(NSButton.performClick(_:))
  return descendants(of: host).first { $0.responds(to: performClick) }
}

@MainActor
private func renderedView(with identifier: String, in host: NSView) -> NSView? {
  descendants(of: host).first { $0.identifier?.rawValue == identifier }
}

@MainActor
private func canonicalFleckMarkImage() -> NSImage? {
  let sourceRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let markDirectory = sourceRoot.appendingPathComponent("Assets", isDirectory: true)
  guard
    case .image(let image) = FleckMark.load(
      template: true,
      resourceURL: markDirectory,
      isPackagedApp: true
    )
  else {
    return nil
  }
  return image
}

@MainActor
private func brightPixelBounds<Content: View>(
  of content: Content,
  size: CGSize,
  threshold: CGFloat = 0.05
) throws -> CGRect? {
  let host = NSHostingView(rootView: content)
  host.frame = CGRect(origin: .zero, size: size)
  host.layoutSubtreeIfNeeded()
  return try brightPixelBounds(in: host, threshold: threshold)
}

@MainActor
private func brightPixelBounds(
  in host: NSView,
  threshold: CGFloat = 0.05
) throws -> CGRect? {
  let imageRep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
  host.cacheDisplay(in: host.bounds, to: imageRep)
  let scaleX = CGFloat(imageRep.pixelsWide) / host.bounds.width
  let scaleY = CGFloat(imageRep.pixelsHigh) / host.bounds.height
  var bounds: CGRect?
  for y in 0..<imageRep.pixelsHigh {
    for x in 0..<imageRep.pixelsWide {
      guard let color = imageRep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
        color.alphaComponent > 0,
        max(color.redComponent, color.greenComponent, color.blueComponent) > threshold
      else { continue }
      let pixel = CGRect(
        x: CGFloat(x) / scaleX,
        y: CGFloat(y) / scaleY,
        width: 1 / scaleX,
        height: 1 / scaleY
      )
      bounds = bounds?.union(pixel) ?? pixel
    }
  }
  return bounds
}

@MainActor
private func opaquePixelBounds(
  in host: NSView,
  alphaThreshold: CGFloat = 0.5
) throws -> CGRect? {
  let imageRep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
  host.cacheDisplay(in: host.bounds, to: imageRep)
  let scaleX = CGFloat(imageRep.pixelsWide) / host.bounds.width
  let scaleY = CGFloat(imageRep.pixelsHigh) / host.bounds.height
  var bounds: CGRect?
  for y in 0..<imageRep.pixelsHigh {
    for x in 0..<imageRep.pixelsWide {
      guard let color = imageRep.colorAt(x: x, y: y), color.alphaComponent > alphaThreshold else { continue }
      let pixel = CGRect(x: CGFloat(x) / scaleX, y: CGFloat(y) / scaleY, width: 1 / scaleX, height: 1 / scaleY)
      bounds = bounds?.union(pixel) ?? pixel
    }
  }
  return bounds
}

@MainActor
private func nativePixelBounds<Content: View>(
  of content: Content,
  size: CGSize,
  alphaThreshold: CGFloat = 0.05
) throws -> CGRect? {
  let host = NSHostingView(rootView: content)
  host.frame = CGRect(origin: .zero, size: size)
  host.layoutSubtreeIfNeeded()
  let imageRep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
  host.cacheDisplay(in: host.bounds, to: imageRep)
  let scaleX = CGFloat(imageRep.pixelsWide) / size.width
  let scaleY = CGFloat(imageRep.pixelsHigh) / size.height
  var bounds: CGRect?
  for y in 0..<imageRep.pixelsHigh {
    for x in 0..<imageRep.pixelsWide {
      guard let color = imageRep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
        color.alphaComponent > alphaThreshold
      else { continue }
      let pixel = CGRect(
        x: CGFloat(x) / scaleX,
        y: CGFloat(y) / scaleY,
        width: 1 / scaleX,
        height: 1 / scaleY
      )
      bounds = bounds?.union(pixel) ?? pixel
    }
  }
  return bounds
}

@MainActor
private func renderedPixels(with identifier: String, in host: NSView) throws -> Data {
  host.layoutSubtreeIfNeeded()
  let probe = try #require(renderedView(with: identifier, in: host))
  let rect = probe.convert(probe.bounds, to: host)
  let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: rect))
  host.cacheDisplay(in: rect, to: bitmap)
  return try #require(bitmap.representation(using: .png, properties: [:]))
}

@Test @MainActor func DictationAccessibilityKeepsActiveProgressTileAtCrispBaseSize() throws {
  let padding: CGFloat = 10
  let activeTile = 1
  let theme = FleckThemeSnapshot.resolve(
    colorTheme: .codex,
    mode: .dark,
    systemAppearance: .light,
    reduceTransparency: false,
    increasedContrast: false
  )
  let colors = FleckRailColors(theme: theme)
  let painted = try #require(
    try brightPixelBounds(
      of: FleckRailMark(
        layout: .rail(reversed: false),
        treatments: [.pending, .active, .pending, .pending],
        colors: colors
      )
      .padding(padding)
      .background(Color.black),
      size: CGSize(
        width: FleckRailMark.railFrameSize.width + padding * 2,
        height: FleckRailMark.railFrameSize.height + padding * 2
      ),
      threshold: 0.8
    )
  )
  let expected = FleckRailMark.railTileFrames[activeTile].offsetBy(
    dx: padding,
    dy: padding
  )
  #expect(painted.width <= expected.width + 0.5)
  #expect(painted.height <= expected.height + 0.5)
  #expect(abs(painted.midX - expected.midX) <= 0.5)
  #expect(abs(painted.midY - expected.midY) <= 0.5)
}

@Test @MainActor func DictationAccessibilityUsesApprovedStatusTiersAndCopy() {
  let expected: [(DictationCapsuleStatus, CGSize, String?)] = [
    (.idle, CGSize(width: 46, height: 24), nil),
    (.arming, CGSize(width: 104, height: 36), "Starting"),
    (.listening, CGSize(width: 176, height: 36), nil),
    (.finalizing, CGSize(width: 192, height: 36), "Finishing"),
    (.cleaning, CGSize(width: 192, height: 36), "Polishing"),
    (.routing, CGSize(width: 192, height: 36), "Organizing"),
    (.saving, CGSize(width: 192, height: 36), "Saving"),
    (.saved(destination: "Inbox"), CGSize(width: 46, height: 24), nil),
    (
      .savedWithoutCleanup(destination: "Inbox"),
      CGSize(width: 46, height: 24),
      nil
    ),
    (.noSpeech, CGSize(width: 192, height: 36), "No speech heard"),
    (.repairingModel, CGSize(width: 224, height: 36), "Repairing enhanced model"),
    (.failed("Microphone unavailable"), CGSize(width: 264, height: 36), "Couldn’t transcribe"),
    (.failed("save failed"), CGSize(width: 264, height: 36), "Couldn’t transcribe"),
  ]

  for (status, size, visibleText) in expected {
    #expect(DictationCapsuleController.size(for: status) == size)
    #expect(status.presentation.visibleText == visibleText)
    #expect(!status.presentation.voiceOverText.isEmpty)
  }
}

@Test func DictationAccessibilityKeepsResultWidthsAtTheirCeilings() {
  let destination = String(repeating: "A very long destination ", count: 20)
  let saved = DictationCapsulePresentation(
    status: .saved(destination: destination),
    action: .undo
  )
  let fallback = DictationCapsulePresentation(
    status: .savedWithoutCleanup(destination: destination),
    action: .copy
  )

  #expect(saved.measuredWidth <= saved.widthCeiling)
  #expect(fallback.measuredWidth <= fallback.widthCeiling)
  #expect(saved.visibleText == nil)
  #expect(fallback.visibleText == nil)

  for action in [DictationCapsuleAction.copy, .openHistory, .openDestination] {
    let failure = DictationCapsulePresentation(
      status: .failed("technical capture detail"),
      action: action
    )
    #expect(failure.measuredWidth <= failure.widthCeiling)
    if action == .openDestination {
      #expect(failure.measuredWidth == 264)
      #expect(failure.widthCeiling == 264)
    } else {
      #expect(failure.measuredWidth < DictationCapsuleController.failureSize.width)
    }
    #expect(failure.visibleText == "Couldn’t transcribe")
  }
  #expect(DictationCapsulePresentation.actionDividerSize == CGSize(width: 1, height: 16))
}

@Test @MainActor func DictationAccessibilityResultSizingUsesControllerFrameSource() {
  let visibleFrame = CGRect(x: 100, y: 200, width: 1_000, height: 800)
  let savedShort = DictationCapsulePresentation(
    status: .saved(destination: "Inbox"),
    action: .undo
  )
  let savedLong = DictationCapsulePresentation(
    status: .saved(destination: String(repeating: "Long destination ", count: 20)),
    action: .undo
  )
  let savedShortFrame = DictationCapsuleController.frame(
    for: .bottom,
    status: .saved(destination: "Inbox"),
    measuredWidth: savedShort.measuredWidth,
    in: visibleFrame
  )
  let savedLongFrame = DictationCapsuleController.frame(
    for: .bottom,
    status: .saved(destination: String(repeating: "Long destination ", count: 20)),
    measuredWidth: savedLong.measuredWidth,
    in: visibleFrame
  )
  #expect(savedShortFrame.width < DictationCapsuleController.savedSize.width)
  #expect(savedLongFrame.size == DictationCapsuleController.idleSize)

  let savedOriginalShort = DictationCapsulePresentation(
    status: .savedWithoutCleanup(destination: "Inbox"),
    action: .copy
  )
  let savedOriginalLong = DictationCapsulePresentation(
    status: .savedWithoutCleanup(destination: String(repeating: "Long destination ", count: 20)),
    action: .copy
  )
  let savedOriginalShortFrame = DictationCapsuleController.frame(
    for: .bottom,
    status: .savedWithoutCleanup(destination: "Inbox"),
    measuredWidth: savedOriginalShort.measuredWidth,
    in: visibleFrame
  )
  let savedOriginalLongFrame = DictationCapsuleController.frame(
    for: .bottom,
    status: .savedWithoutCleanup(destination: String(repeating: "Long destination ", count: 20)),
    measuredWidth: savedOriginalLong.measuredWidth,
    in: visibleFrame
  )
  #expect(savedOriginalShortFrame.width < DictationCapsuleController.savedWithoutCleanupSize.width)
  #expect(savedOriginalLongFrame.size == DictationCapsuleController.idleSize)

  for action in [DictationCapsuleAction.copy, .openHistory, .openDestination] {
    let failure = DictationCapsulePresentation(
      status: .failed("technical capture detail"),
      action: action
    )
    let failureFrame = DictationCapsuleController.frame(
      for: .bottom,
      status: .failed("technical capture detail"),
      measuredWidth: failure.measuredWidth,
      in: visibleFrame
    )
    if action == .openDestination {
      #expect(failure.measuredWidth == 264)
      #expect(failure.widthCeiling == 264)
    } else {
      #expect(failure.measuredWidth < DictationCapsuleController.failureSize.width)
    }
    #expect(failureFrame.width == failure.measuredWidth)
    #expect(failureFrame.height == DictationCapsuleController.failureSize.height)
  }

  let noSpeech = DictationCapsulePresentation(status: .noSpeech)
  let noSpeechFrame = DictationCapsuleController.frame(
    for: .bottom,
    status: .noSpeech,
    measuredWidth: noSpeech.measuredWidth,
    in: visibleFrame
  )
  #expect(noSpeech.measuredWidth < DictationCapsuleController.noSpeechSize.width)
  #expect(noSpeechFrame.width == noSpeech.measuredWidth)

  let fixedStatuses: [DictationCapsuleStatus] = [
    .idle, .arming, .listening, .finalizing, .cleaning, .routing, .saving, .repairingModel,
  ]
  for status in fixedStatuses {
    #expect(
      DictationCapsuleController.frame(
        for: .bottom,
        status: status,
        measuredWidth: 1,
        in: visibleFrame
      ).size == DictationCapsuleController.size(for: status)
    )
  }
}

@Test func DictationAccessibilityUsesAuthoritativePipelineTreatment() {
  let focusedSave = capsuleContext(
    .saving,
    mode: .focused,
    stage: .save
  )
  #expect(FleckRailStageTreatment.forContext(focusedSave) == [
    .complete, .complete, .skipped, .active,
  ])

  let fallbackSave = capsuleContext(
    .saving,
    mode: .smartCapture,
    stage: .save,
    cleanup: .usedRaw
  )
  #expect(FleckRailStageTreatment.forContext(fallbackSave) == [
    .complete, .fallback, .complete, .active,
  ])

  let failed = capsuleContext(
    .failed("save failed"),
    mode: .smartCapture,
    stage: .save,
    failureStage: .organize
  )
  #expect(FleckRailStageTreatment.forContext(failed) == [
    .complete, .complete, .failed, .pending,
  ])
}

@Test func DictationAccessibilityPreservesModeWhenFailureStageMatches() {
  let focused = capsuleContext(
    .failed("save failed"),
    sessionID: UUID(uuidString: "8B49C27B-3CBB-4BA6-9BF3-ADAA0371B7DE")!,
    mode: .focused,
    stage: .save,
    failureStage: .save
  )
  let smart = capsuleContext(
    .failed("save failed"),
    sessionID: UUID(uuidString: "C0A5FD5D-6C93-4CA7-9E1F-5B9D0D6E32DB")!,
    mode: .smartCapture,
    stage: .save,
    failureStage: .save
  )

  #expect(FleckRailStageTreatment.forContext(focused)[2] == .skipped)
  #expect(FleckRailStageTreatment.forContext(smart)[2] == .complete)
  #expect(focused.sessionID != smart.sessionID)
}

@Test func DictationAccessibilityUsesAuthoritativeStagesForMismatchedAndEarlyFailures() {
  let mismatched = capsuleContext(
    .saving,
    mode: .smartCapture,
    stage: .polish
  )
  #expect(FleckRailStageTreatment.forContext(mismatched) == [
    .complete, .active, .pending, .pending,
  ])

  let earlyFailure = capsuleContext(
    .failed("capture failed"),
    mode: .smartCapture,
    stage: .capture,
    failureStage: .capture
  )
  #expect(FleckRailStageTreatment.forContext(earlyFailure) == [
    .failed, .pending, .pending, .pending,
  ])

  let focusedOrganizeFailure = capsuleContext(
    .failed("organize failed"),
    mode: .focused,
    stage: .organize,
    failureStage: .organize
  )
  #expect(FleckRailStageTreatment.forContext(focusedOrganizeFailure) == [
    .complete, .complete, .failed, .pending,
  ])

  let polishFailureWithFallback = capsuleContext(
    .failed("polish failed"),
    mode: .smartCapture,
    stage: .polish,
    cleanup: .usedRaw,
    failureStage: .polish
  )
  #expect(FleckRailStageTreatment.forContext(polishFailureWithFallback) == [
    .complete, .failed, .pending, .pending,
  ])

  let failureWithoutProvenance = capsuleContext(
    .failed("unattributed failure"),
    mode: .focused,
    stage: .capture,
    cleanup: .usedRaw,
    failureStage: nil
  )
  #expect(FleckRailStageTreatment.forContext(failureWithoutProvenance) == [
    .pending, .pending, .pending, .pending,
  ])
}

@Test func DictationAccessibilityUsesFailureStageAndPreservesTechnicalDetail() {
  #expect(DictationCapsuleContext(status: .idle).failureKind == nil)

  let captureFailure = DictationCapsulePresentation(
    status: .failed("unrelated capture detail"),
    context: capsuleContext(
      .failed("unrelated capture detail"),
      stage: .capture,
      failureStage: .capture
    )
  )
  #expect(captureFailure.visibleText == "Couldn’t transcribe")
  #expect(captureFailure.voiceOverText.contains("unrelated capture detail"))

  let microphoneFailure = DictationCapsulePresentation(
    status: .failed("unrelated microphone detail"),
    context: capsuleContext(
      .failed("unrelated microphone detail"),
      stage: .capture,
      failureStage: .capture,
      failureKind: .microphoneAccess
    )
  )
  #expect(microphoneFailure.visibleText == "Microphone blocked")
  #expect(microphoneFailure.voiceOverText.contains("unrelated microphone detail"))

  let saveFailure = DictationCapsulePresentation(
    status: .failed("unrelated capture detail"),
    context: capsuleContext(
      .failed("unrelated capture detail"),
      stage: .save,
      failureStage: .save,
      failureKind: .save
    )
  )
  #expect(saveFailure.visibleText == "Couldn’t save")
  #expect(saveFailure.voiceOverText.contains("unrelated capture detail"))

  let modelRepairFailure = DictationCapsulePresentation(
    status: .failed("model repair detail"),
    context: capsuleContext(
      .failed("model repair detail"),
      stage: .capture,
      failureStage: .capture,
      failureKind: .modelRepair
    )
  )
  #expect(modelRepairFailure.visibleText == "Model repair failed")
  #expect(modelRepairFailure.voiceOverText.contains("model repair detail"))

  let unknownFailure = DictationCapsulePresentation(
    status: .failed("permission denied"),
    context: capsuleContext(
      .failed("permission denied"),
      stage: nil,
      failureStage: nil
    )
  )
  #expect(unknownFailure.visibleText == "Couldn’t transcribe")
  #expect(unknownFailure.voiceOverText.contains("permission denied"))
}

@Test @MainActor func DictationAccessibilityDrawsStableFourTileProgressRail() {
  #expect(FleckRailMark.frameSize == CGSize(width: 14, height: 14))
  #expect(FleckRailMark.tileIDs == [0, 1, 2, 3])
  #expect(FleckRailMark.tileFrames.count == 4)
  #expect(FleckRailMark.tileFrames.allSatisfy { $0.width == 6 && $0.height == 6 })
  #expect(FleckRailMark.tileFrames[1].minX - FleckRailMark.tileFrames[0].maxX == 2)
  #expect(FleckRailMark.tileFrames[2].minY - FleckRailMark.tileFrames[0].maxY == 2)
  #expect(FleckRailMark.innerHighlightThickness == 1)
}

@Test @MainActor func DictationAccessibilityKeepsPaintedProgressTilesInsideDeclaredFrame() throws {
  let padding: CGFloat = 10
  let frame = CGRect(
    x: padding,
    y: padding,
    width: FleckRailMark.railFrameSize.width,
    height: FleckRailMark.railFrameSize.height
  )
  let canvasSize = CGSize(
    width: frame.width + padding * 2,
    height: frame.height + padding * 2
  )

  for activeTile in FleckRailMark.tileIDs {
    let renderedBounds = try brightPixelBounds(
      of: FleckRailMark(
        color: .white,
        activeTile: activeTile,
        layout: .rail(reversed: false)
      )
      .padding(padding)
      .background(Color.black),
      size: canvasSize
    )
    let painted = try #require(renderedBounds)
    #expect(painted.minX >= frame.minX - 0.5)
    #expect(painted.maxX <= frame.maxX + 0.5)
    #expect(painted.minY >= frame.minY - 0.5)
    #expect(painted.maxY <= frame.maxY + 0.5)
    #expect(abs(painted.midX - frame.midX) <= 0.5)
    #expect(abs(painted.midY - frame.midY) <= 0.5)
  }
}

@Test @MainActor func DictationAccessibilityLoadsCanonicalTemplateMarkAtTinyRailSize() {
  let sourceRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let markDirectory = sourceRoot.appendingPathComponent("Assets", isDirectory: true)
  guard case .image(let image) = FleckMark.load(
    template: true,
    resourceURL: markDirectory,
    isPackagedApp: true
  ) else {
    Issue.record("Expected the canonical packaged Fleck mark")
    return
  }
  #expect(image.isTemplate)
  #expect(image.size == NSSize(width: 18, height: 18))
  #expect(FleckRailIdentityMark.frameSize == CGSize(width: 18, height: 18))
}

@Test @MainActor func DictationAccessibilityPreservesFleckTileIdentityAcrossLayouts() {
  #expect(FleckRailMark.tileOrder(reversed: false) == [0, 1, 2, 3])
  #expect(FleckRailMark.tileOrder(reversed: true) == [3, 2, 1, 0])
  #expect(FleckRailMark.layoutFrameSize(for: .mark) == CGSize(width: 14, height: 14))
  #expect(
    FleckRailMark.layoutFrameSize(for: .rail(reversed: false))
      == CGSize(width: 30, height: 14)
  )
  #expect(FleckRailContentOrder.markAndContent(for: .left) == [.mark, .statusText])
  #expect(FleckRailContentOrder.markAndContent(for: .right) == [.statusText, .mark])
  #expect(FleckRailContentOrder.listening(for: .left) == [.mark, .waveform, .actions])
  #expect(FleckRailContentOrder.listening(for: .right) == [.actions, .waveform, .mark])
  #expect(FleckRailContentOrder.terminal(for: .left, includesAction: true) == [
    .mark, .terminalGlyph, .statusText, .divider, .action,
  ])
  #expect(FleckRailContentOrder.terminal(for: .right, includesAction: true) == [
    .action, .divider, .statusText, .terminalGlyph, .mark,
  ])
  #expect(FleckRailContentOrder.terminal(for: .left, includesAction: false) == [
    .mark, .terminalGlyph, .statusText,
  ])
  #expect(FleckRailContentOrder.terminal(for: .right, includesAction: false) == [
    .statusText, .terminalGlyph, .mark,
  ])
}

@Test @MainActor func DictationAccessibilityPlacesMarkAtEachOuterDockEdge() {
  func placedFrames(
    for dock: DictationCapsuleDock
  ) -> (mark: CGRect, content: CGRect)? {
    let root = FleckRailLayout(
      order: FleckRailContentOrder.markAndContent(for: dock),
      spacing: 7
    ) {
      LayoutProbe(identifier: "mark")
        .frame(width: 14, height: 14)
      LayoutProbe(identifier: "content")
        .frame(width: 40, height: 20)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(.horizontal, 8)
    .frame(width: 100, height: 40)
    let hostingView = NSHostingView(rootView: root)
    hostingView.frame = CGRect(x: 0, y: 0, width: 100, height: 40)
    hostingView.layoutSubtreeIfNeeded()
    guard
      let mark = descendants(of: hostingView)
        .compactMap({ $0 as? LayoutProbeView })
        .first(where: { $0.probeIdentifier == "mark" }),
      let content = descendants(of: hostingView)
        .compactMap({ $0 as? LayoutProbeView })
        .first(where: { $0.probeIdentifier == "content" })
    else {
      return nil
    }
    return (
      mark: mark.convert(mark.bounds, to: hostingView),
      content: content.convert(content.bounds, to: hostingView)
    )
  }

  guard let left = placedFrames(for: .left), let right = placedFrames(for: .right) else {
    Issue.record("Expected both custom-layout probe views to be rendered")
    return
  }
  #expect(abs(left.mark.minX - 8) < 0.1)
  #expect(abs(right.mark.maxX - 92) < 0.1)
}

@Test @MainActor func DictationAccessibilityAnchorsIdentityAndListeningToRailEdges() throws {
  let sourceRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let markDirectory = sourceRoot.appendingPathComponent("Assets", isDirectory: true)
  let markLoader: @MainActor () -> NSImage? = {
    guard case .image(let image) = FleckMark.load(
      template: true,
      resourceURL: markDirectory,
      isPackagedApp: true
    ) else {
      return nil
    }
    return image
  }
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(
    panel: panel,
    theme: .resolve(colorTheme: .monochrome, mode: .dark, systemAppearance: .dark,
      reduceTransparency: true, increasedContrast: false),
    markLoader: markLoader
  )
  controller.setPanelVisibilitySuppressedForTesting(true)
  controller.setAccessibilityEnvironmentOverridesForTesting(reduceTransparency: true)
  defer { controller.dismiss() }

  func probeFrame(_ identifier: String, size: CGSize) -> CGRect? {
    panel.setFrame(CGRect(origin: .zero, size: size), display: false)
    panel.contentView?.frame = CGRect(origin: .zero, size: size)
    panel.contentView?.layoutSubtreeIfNeeded()
    guard let host = panel.contentView,
      let probe = renderedView(with: identifier, in: host)
    else {
      return nil
    }
    return probe.convert(probe.bounds, to: host)
  }

  var openFleckActions = 0
  controller.presentIdle(
    dock: .bottom,
    onOpenFleck: { openFleckActions += 1 },
    onDockChanged: { _ in }
  )
  let standbyGeometry = FleckPillGeometry.shell(expansion: 0)
  #expect(controller.fleckPillModel.frame.expansion == 0)
  #expect(standbyGeometry.width == 43.5)
  #expect(standbyGeometry.height == 9)
  let unshiftedColors = FleckRailColors(theme: .resolve(colorTheme: .capy, mode: .dark,
    systemAppearance: .dark, reduceTransparency: true, increasedContrast: false))
  let standbyPixels = try #require(
    try nativePixelBounds(
      of: FleckPillCanvas(frame: controller.fleckPillModel.frame, colors: unshiftedColors),
      size: DictationCapsuleController.livePillHostSize,
      alphaThreshold: 0.001
    )
  )
  #expect(abs(standbyPixels.midX - 90) < 1)
  #expect(abs(standbyPixels.width - standbyGeometry.width) < 1)
  #expect(abs(standbyPixels.height - standbyGeometry.height) < 2.5)
  #expect(FleckRailAccessibility.actions(for: controller.currentContext) == [.openFleck])
  panel.contentView?.menu?.performActionForItem(at: 0)
  #expect(openFleckActions == 1)

  let activeFrame = FleckPillArtworkFrame(
    expansion: 1,
    energy: 0,
    phase: 0,
    activationMix: 0,
    processingMix: 0,
    signalOpacity: 0,
    glint: 0,
    glintOpacity: 0
  )
  let activePixels = try #require(
    try nativePixelBounds(
      of: FleckPillCanvas(frame: activeFrame, colors: unshiftedColors),
      size: DictationCapsuleController.livePillHostSize,
      alphaThreshold: 0.001
    )
  )
  #expect(abs(activePixels.minX - 6) < 1.5)
  #expect(abs(activePixels.maxX - 174) < 1.5)
  let monoStandbyPixels = try #require(try nativePixelBounds(
    of: FleckPillCanvas(frame: controller.fleckPillModel.frame),
    size: DictationCapsuleController.livePillHostSize, alphaThreshold: 0.001
  ))
  #expect(abs(monoStandbyPixels.midX - 90) < 1)
  #expect(abs(monoStandbyPixels.width - 34) < 1)
  #expect(abs(monoStandbyPixels.maxY - DictationCapsuleController.livePillHostSize.height) < 1)
  let monoActivePixels = try #require(try nativePixelBounds(
    of: FleckPillCanvas(frame: activeFrame),
    size: DictationCapsuleController.livePillHostSize, alphaThreshold: 0.001
  ))
  #expect(abs(monoActivePixels.minX - 18) < 1.5)
  #expect(abs(monoActivePixels.maxX - 162) < 1.5)

  #expect(controller.fleckPillModel.state == .standby)
  #expect(controller.fleckPillModel.usesFixedHost)
  controller.render(.idle)
  let standbyHost = try #require(panel.contentView)
  standbyHost.layoutSubtreeIfNeeded()
  let standbyPainted = try #require(try opaquePixelBounds(in: standbyHost))
  #expect(controller.fleckPillModel.state == .standby)
  #expect(panel.frame.size == DictationCapsuleController.livePillHostSize)
  #expect(standbyHost.bounds.size == DictationCapsuleController.livePillHostSize)
  #expect(abs(standbyPainted.midX - standbyHost.bounds.midX) <= 2)
  #expect(standbyPainted.width < standbyHost.bounds.width / 2)
  #expect(standbyPainted.minY >= standbyHost.bounds.height - 14)
  #expect(standbyPainted.maxY >= standbyHost.bounds.height - 1)
  func standbyHit(atArtworkY y: CGFloat) -> NSView? {
    let local = NSPoint(x: standbyHost.bounds.midX,
      y: standbyHost.isFlipped ? standbyHost.bounds.minY + y : standbyHost.bounds.maxY - y)
    return standbyHost.hitTest(standbyHost.convert(local, to: standbyHost.superview))
  }
  #expect(standbyHit(atArtworkY: 30.25) == nil)
  let standbyReceiver = try #require(standbyHost.subviews.first)
  #expect(standbyHit(atArtworkY: 30.75) === standbyReceiver)

  let listening = DictationCapsuleContext(
    status: .listening,
    sessionID: UUID(uuidString: "B1D2B13B-6D48-4D13-8D90-81DE8E54C6AC")!,
    trigger: .hold,
    mode: .smartCapture,
    isHandsFree: false,
    pipelineStage: .capture
  )
  controller.render(listening)
  guard let bottomMark = probeFrame(
    "fleck-rail-mark",
    size: DictationCapsuleController.listeningSize
  ), let bottomWaveform = probeFrame(
    "fleck-rail-waveform",
    size: DictationCapsuleController.listeningSize
  ), let bottomActions = probeFrame(
    "fleck-rail-actions",
    size: DictationCapsuleController.listeningSize
  ) else {
    Issue.record("Expected the bottom listening probes")
    return
  }
  #expect(abs(bottomMark.minX - 8) < 0.1)
  #expect(abs(bottomMark.midY - 18) < 0.1)
  #expect(abs(bottomWaveform.midX - 88) < 0.1)
  #expect(abs(bottomActions.maxX - 168) < 0.1)
  #expect(probeFrame("fleck-rail-elapsed", size: DictationCapsuleController.listeningSize) == nil)
  #expect(bottomMark.maxX < bottomWaveform.minX)
  #expect(bottomWaveform.maxX < bottomActions.minX)

  controller.setDock(.left)
  controller.render(listening)
  guard let leftMark = probeFrame(
    "fleck-rail-mark",
    size: DictationCapsuleController.listeningSize
  ), let leftWaveform = probeFrame(
    "fleck-rail-waveform",
    size: DictationCapsuleController.listeningSize
  ), let leftActions = probeFrame(
    "fleck-rail-actions",
    size: DictationCapsuleController.listeningSize
  ) else {
    Issue.record("Expected the left listening probes")
    return
  }
  #expect(abs(leftMark.minX - 8) < 0.1)
  #expect(abs(leftMark.midY - 18) < 0.1)
  #expect(abs(leftWaveform.midX - 88) < 0.1)
  #expect(abs(leftActions.maxX - 168) < 0.1)
  #expect(probeFrame("fleck-rail-elapsed", size: DictationCapsuleController.listeningSize) == nil)
  #expect(leftMark.maxX < leftWaveform.minX)
  #expect(leftWaveform.maxX < leftActions.minX)

  controller.setDock(.right)
  controller.render(listening)
  guard let rightMark = probeFrame(
    "fleck-rail-mark",
    size: DictationCapsuleController.listeningSize
  ), let rightWaveform = probeFrame(
    "fleck-rail-waveform",
    size: DictationCapsuleController.listeningSize
  ), let rightActions = probeFrame(
    "fleck-rail-actions",
    size: DictationCapsuleController.listeningSize
  ) else {
    Issue.record("Expected the right listening probes")
    return
  }
  #expect(controller.currentDock == .bottom)
  #expect(abs(rightMark.minX - 8) < 0.1)
  #expect(abs(rightWaveform.midX - 88) < 0.1)
  #expect(abs(rightActions.maxX - 168) < 0.1)
  #expect(probeFrame("fleck-rail-elapsed", size: DictationCapsuleController.listeningSize) == nil)
  #expect(rightMark.maxX < rightWaveform.minX)
  #expect(rightWaveform.maxX < rightActions.minX)
}

@Test @MainActor func DictationAccessibilityMirrorsRenderedTerminalFramesAtDockEdges() {
  typealias TerminalFrames = (
    mark: CGRect,
    glyph: CGRect,
    text: CGRect,
    divider: CGRect,
    action: CGRect
  )

  func placedFrames(for dock: DictationCapsuleDock) -> TerminalFrames? {
    let root = FleckRailLayout(
      order: FleckRailContentOrder.markAndContent(for: dock),
      spacing: 7
    ) {
      LayoutProbe(identifier: "mark")
        .frame(width: 14, height: 14)
      FleckRailTerminalLayout(
        elements: [.terminalGlyph, .statusText, .divider, .action],
        order: FleckRailContentOrder.terminalCluster(
          for: dock,
          includesAction: true
        ),
        spacing: 7
      ) {
        LayoutProbe(identifier: "glyph")
          .frame(width: 14, height: 14)
        LayoutProbe(identifier: "text")
          .frame(width: 56, height: 20)
        LayoutProbe(identifier: "divider")
          .frame(width: 1, height: 16)
        LayoutProbe(identifier: "action")
          .frame(
            width: DictationCapsulePresentation.actionWidth(for: .copy),
            height: 20
          )
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(.horizontal, 8)
    .frame(width: 200, height: 40)

    let hostingView = NSHostingView(rootView: root)
    hostingView.frame = CGRect(x: 0, y: 0, width: 200, height: 40)
    hostingView.layoutSubtreeIfNeeded()

    func frame(for identifier: String) -> CGRect? {
      guard let probe = descendants(of: hostingView)
        .compactMap({ $0 as? LayoutProbeView })
        .first(where: { $0.probeIdentifier == identifier })
      else {
        return nil
      }
      return probe.convert(probe.bounds, to: hostingView)
    }

    guard
      let mark = frame(for: "mark"),
      let glyph = frame(for: "glyph"),
      let text = frame(for: "text"),
      let divider = frame(for: "divider"),
      let action = frame(for: "action")
    else {
      return nil
    }
    return (mark, glyph, text, divider, action)
  }

  guard let left = placedFrames(for: .left), let right = placedFrames(for: .right) else {
    Issue.record("Expected every terminal element to be rendered")
    return
  }

  #expect(abs(left.mark.minX - 8) < 0.1)
  #expect(left.mark.maxX < left.glyph.minX)
  #expect(left.glyph.maxX < left.text.minX)
  #expect(left.text.maxX < left.divider.minX)
  #expect(left.divider.maxX < left.action.minX)

  #expect(abs(right.mark.maxX - 192) < 0.1)
  #expect(right.action.minX < right.divider.minX)
  #expect(right.divider.minX < right.text.minX)
  #expect(right.text.minX < right.glyph.minX)
  #expect(right.glyph.minX < right.mark.minX)
}

@Test @MainActor func DictationAccessibilityCentersProcessingRailBeforeAndAfterLabelDelay() async {
  let sourceRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let markDirectory = sourceRoot.appendingPathComponent("Assets", isDirectory: true)
  let markLoader: @MainActor () -> NSImage? = {
    guard case .image(let image) = FleckMark.load(
      template: true,
      resourceURL: markDirectory,
      isPackagedApp: true
    ) else {
      return nil
    }
    return image
  }
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel, markLoader: markLoader)
  defer { controller.dismiss() }
  let context = DictationCapsuleContext(
    status: .cleaning,
    sessionID: UUID(uuidString: "905A0F05-0D5A-46D0-88AF-7CD49E1E0A9D")!,
    mode: .smartCapture,
    pipelineStage: .polish
  )
  controller.render(context)

  func frame(for identifier: String) -> CGRect? {
    panel.setFrame(
      CGRect(origin: .zero, size: DictationCapsuleController.activeSize),
      display: false
    )
    panel.contentView?.frame = CGRect(
      origin: .zero,
      size: DictationCapsuleController.activeSize
    )
    panel.contentView?.layoutSubtreeIfNeeded()
    guard let host = panel.contentView,
      let rendered = renderedView(with: identifier, in: host)
    else {
      return nil
    }
    return rendered.convert(rendered.bounds, to: host)
  }

  guard let hiddenMark = frame(for: "fleck-rail-mark") else {
    Issue.record("Expected the centered hidden processing rail")
    return
  }
  #expect(abs(hiddenMark.midX - DictationCapsuleController.activeSize.width / 2) < 0.1)
  #expect(frame(for: "fleck-rail-processing-text") == nil)

  var visibleMark: CGRect?
  var visibleText: CGRect?
  for _ in 0..<50 {
    for _ in 0..<5 { await Task.yield() }
    visibleMark = frame(for: "fleck-rail-mark")
    visibleText = frame(for: "fleck-rail-processing-text")
    if visibleMark != nil, visibleText != nil { break }
    try? await Task.sleep(for: .milliseconds(20))
  }
  guard let visibleMark, let visibleText else {
    Issue.record("Expected the visible processing label and rail")
    return
  }
  let cluster = visibleMark.union(visibleText)
  #expect(abs(cluster.midX - DictationCapsuleController.activeSize.width / 2) < 0.1)
  #expect(visibleMark.maxX < visibleText.minX)
}

@Test @MainActor func DictationAccessibilityFitsHandsFreeHoverActionsInTrailingZone() {
  let sourceRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let markDirectory = sourceRoot.appendingPathComponent("Assets", isDirectory: true)
  let markLoader: @MainActor () -> NSImage? = {
    guard case .image(let image) = FleckMark.load(
      template: true,
      resourceURL: markDirectory,
      isPackagedApp: true
    ) else {
      return nil
    }
    return image
  }
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel, markLoader: markLoader)
  defer { controller.dismiss() }
  controller.render(
    DictationCapsuleContext(
      status: .listening,
      sessionID: UUID(uuidString: "7D044D5B-5A32-46AA-A51F-BFAE2CFBF66C")!,
      trigger: .doubleTap,
      mode: .smartCapture,
      isHandsFree: true,
      pipelineStage: .capture
    )
  )
  controller.presentationModel.setListeningHover(true)
  let size = DictationCapsuleController.listeningSize
  panel.setFrame(CGRect(origin: .zero, size: size), display: false)
  panel.contentView?.frame = CGRect(origin: .zero, size: size)
  panel.contentView?.layoutSubtreeIfNeeded()
  guard let host = panel.contentView,
    let stop = renderedView(with: "fleck-rail-stop", in: host),
    let cancel = renderedView(with: "fleck-rail-cancel", in: host),
    let actions = renderedView(with: "fleck-rail-actions", in: host)
  else {
    Issue.record("Expected the hands-free hover action probes")
    return
  }
  let stopFrame = stop.convert(stop.bounds, to: host)
  let cancelFrame = cancel.convert(cancel.bounds, to: host)
  let actionsFrame = actions.convert(actions.bounds, to: host)
  #expect(stopFrame.size == CGSize(width: 28, height: 28))
  #expect(cancelFrame.size == CGSize(width: 28, height: 28))
  #expect(abs(stopFrame.minX - 110) < 0.1)
  #expect(abs(cancelFrame.maxX - 168) < 0.1)
  #expect(abs(actionsFrame.maxX - 168) < 0.1)
  #expect(renderedView(with: "fleck-rail-elapsed", in: host) == nil)
}

@Test func DictationAccessibilityKeepsPersistentProgressAndCanonicalMarkSubtrees() throws {
  let sourceRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let source = try String(
    contentsOf: sourceRoot.appendingPathComponent("Sources/FleckApp/DictationCapsule.swift"),
    encoding: .utf8
  )
  #expect(source.components(separatedBy: "FleckRailMark(").count - 1 == 1)
  #expect(source.components(separatedBy: "FleckRailIdentityMark(").count - 1 == 1)
  #expect(source.contains("FleckMark.load(template: true)"))
  #expect(source.contains("private var identityMark"))
  #expect(source.contains("private var progressMark"))
}

@Test func DictationAccessibilityFailedTileUsesColorAndShape() {
  #expect(FleckRailStageTreatment.failed.usesFailureColor)
  #expect(FleckRailStageTreatment.failed.usesDiagonal)
  #expect(!FleckRailStageTreatment.pending.usesFailureColor)
  #expect(!FleckRailStageTreatment.pending.usesDiagonal)
}

@Test @MainActor func DictationAccessibilityPersistentHostLeavesGestureRoutingToDescendants() throws {
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(
    panel: panel, monotonicNow: { 10 }, automaticallyAdvancesLivePill: false
  )
  defer { controller.dismiss() }
  var recoveredCaptures: [UUID] = []
  controller.setPanelVisibilitySuppressedForTesting(true)
  controller.configureInteraction(
    onPrimaryClick: {}, onStop: {}, onCancel: {}, onOpenFleck: {}, onOpenHistory: {},
    onOpenSettings: {}, onDismiss: {}, onRecovery: {}, onErrorRecovery: { [weak controller] token in
      if let captureID = controller?.errorPresentationModel.presentation(forActionToken: token)?.sessionID {
        recoveredCaptures.append(captureID)
      }
    }
  )
  controller.presentIdle(
    dock: .bottom,
    onOpenFleck: {},
    onDockChanged: { _ in }
  )
  let captureID = UUID()
  controller.render(
    .init(
      status: .failed("Synthetic save failure"),
      sessionID: captureID,
      failureStage: .save,
      failureKind: .save
    )
  )
  controller.fleckPillModel.tick(at: 11, displayedEnergy: 0)
  #expect(!controller.fleckPillModel.isVisible)
  let error = try #require(controller.errorPresentationModel.presentation)
  #expect(error.sessionID == captureID)
  #expect(error.kind == .save)
  #expect(error.actionTitle == "Copy")
  #expect(controller.currentChooser == nil)

  let host = try #require(panel.contentView)
  host.layoutSubtreeIfNeeded()
  let descendant = try #require(controller.recoveryActionReceiverForTesting)
  let hit = try #require(host.hitTest(
    host.convert(NSPoint(x: host.bounds.midX, y: host.bounds.midY), to: host.superview)
  ))
  #expect(hit !== host)
  #expect(hit === descendant || hit.isDescendant(of: descendant))
  #expect(host.hitTest(host.convert(
    NSPoint(x: host.bounds.minX + 1, y: host.bounds.midY), to: host.superview
  )) == nil)
  let actionButton = try #require(renderedView(with: "fleck-rail-recovery", in: host))
  let actionFrame = actionButton.convert(actionButton.bounds, to: host)
  let actionHit = try #require(host.hitTest(
    host.convert(NSPoint(x: actionFrame.midX, y: actionFrame.midY), to: host.superview)
  ))
  #expect(actionHit !== host)
  #expect(actionHit === descendant || actionHit.isDescendant(of: descendant))
  let menu = try #require(host.menu)
  let actionIndex = menu.indexOfItem(withTitle: "Copy")
  try #require(actionIndex >= 0)
  #expect(recoveredCaptures.isEmpty)
  menu.performActionForItem(at: actionIndex)
  #expect(recoveredCaptures == [captureID])
}

@Test @MainActor func DictationAccessibilityAdaptiveActionContentFitsHostedControllerFrames() throws
{
  let mark = try #require(canonicalFleckMarkImage())
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel, automaticallyAdvancesLivePill: false,
    markLoader: { mark })
  controller.setPanelVisibilitySuppressedForTesting(true)
  controller.setReduceMotionOverrideForTesting(true)
  let nativeFrameControl = NSPanel(contentRect: .zero, styleMask: panel.styleMask,
    backing: .buffered, defer: true)
  nativeFrameControl.isReleasedWhenClosed = false
  defer {
    nativeFrameControl.close()
    controller.dismiss()
  }

  controller.presentIdle(
    dock: .bottom,
    onOpenFleck: {},
    onDockChanged: { _ in }
  )

  func assertActionFits(
    context: DictationCapsuleContext,
    message: String,
    actionTitle: String
  ) throws -> CGFloat {
    controller.render(context)
    let error = try #require(controller.errorPresentationModel.presentation)
    let expectedLayout = FleckErrorLayout.paperV6(message: message, action: actionTitle)
    let screen = try #require(panel.screen ?? NSScreen.main ?? NSScreen.screens.first)
    let frame = DictationCapsuleController.errorSurfaceFrame(
      for: .bottom,
      in: screen.visibleFrame,
      layout: expectedLayout
    )
    nativeFrameControl.setFrame(frame, display: false)
    let host = try #require(panel.contentView)
    host.layoutSubtreeIfNeeded()
    let actionButton = try #require(renderedView(with: "fleck-rail-recovery", in: host))
    #expect(error.sessionID == context.sessionID)
    #expect(error.message == message)
    #expect(error.actionTitle == actionTitle)
    #expect(error.layout == expectedLayout)
    #expect(host.menu?.item(withTitle: actionTitle) != nil)
    #expect(controller.currentChooser == nil)
    let actionFrame = actionButton.convert(actionButton.bounds, to: host)
    #expect(panel.frame == nativeFrameControl.frame)
    #expect(host.bounds.size == panel.frame.size)
    #expect(panel.backingScaleFactor == nativeFrameControl.backingScaleFactor)
    #expect(host.convertToBacking(host.bounds).size
      == nativeFrameControl.convertToBacking(CGRect(origin: .zero, size: nativeFrameControl.frame.size)).size)
    #expect(actionFrame.width > 0)
    #expect(actionFrame.width <= expectedLayout.buttonWidth + 1 / panel.backingScaleFactor)
    #expect(abs(actionFrame.height - expectedLayout.buttonHeight) <= 1 / panel.backingScaleFactor)
    #expect(actionFrame.minX >= host.bounds.minX)
    #expect(actionFrame.maxX <= host.bounds.maxX)
    #expect(actionFrame.minY >= host.bounds.minY)
    #expect(actionFrame.maxY <= host.bounds.maxY)
    return host.bounds.width
  }

  let copyWidth = try assertActionFits(context: .init(
    status: .failed("Synthetic save failure"), sessionID: UUID(), failureStage: .save,
    failureKind: .save
  ), message: "Couldn’t save", actionTitle: "Copy")
  let retryWidth = try assertActionFits(context: .init(
    status: .failed("Synthetic transcription failure"), sessionID: UUID(), failureStage: .capture,
    failureKind: .transcription
  ), message: "Couldn’t transcribe", actionTitle: "Try again")
  #expect(retryWidth > copyWidth)
  controller.render(.saved(destination: String(repeating: "Long destination ", count: 20)),
    action: .undo)
  let host = try #require(panel.contentView)
  host.layoutSubtreeIfNeeded()
  #expect(controller.currentContext.status == .idle)
  #expect(controller.fleckPillModel.state == .standby)
  #expect(controller.errorPresentationModel.presentation == nil)
  #expect(controller.presentationModel.action == nil)
  #expect(controller.currentChooser == nil)
  #expect(panel.frame.size == DictationCapsuleController.livePillHostSize)
  #expect(host.bounds.size == panel.frame.size)
  #expect(renderedActionButton(in: host) == nil)
  #expect(renderedView(with: "fleck-rail-recovery", in: host) == nil)
  #expect(panel.contentView?.menu?.items.contains(where: { $0.title == "Undo" }) == false)
}

@Test @MainActor func DictationAccessibilityRecoveryActionsFitFailureFramesOnEveryDock() throws {
  let mark = try #require(canonicalFleckMarkImage())
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel, automaticallyAdvancesLivePill: false,
    markLoader: { mark })
  controller.setPanelVisibilitySuppressedForTesting(true)
  controller.setReduceMotionOverrideForTesting(true)
  let nativeFrameControl = NSPanel(contentRect: .zero, styleMask: panel.styleMask,
    backing: .buffered, defer: true)
  nativeFrameControl.isReleasedWhenClosed = false
  defer {
    nativeFrameControl.close()
    controller.dismiss()
  }

  controller.presentIdle(
    dock: .bottom,
    onOpenFleck: {},
    onDockChanged: { _ in }
  )

  let failureContext = DictationCapsuleContext(
    status: .failed("save detail"),
    sessionID: UUID(),
    trigger: .pointer,
    mode: .smartCapture,
    isHandsFree: true,
    pipelineStage: .save,
    failureStage: .save,
    failureKind: .save
  )
  let microphoneContext = DictationCapsuleContext(
    status: .failed("microphone detail"),
    sessionID: UUID(),
    failureStage: .capture,
    failureKind: .microphoneAccess
  )
  let cases: [(DictationCapsuleContext, FleckErrorKind, String, String)] = [
    (failureContext, .save, "Couldn’t save", "Copy"),
    (microphoneContext, .microphone, "Microphone blocked", "Settings"),
  ]

  for dock in [DictationCapsuleDock.bottom, .left, .right] {
    for (context, kind, message, actionTitle) in cases {
      controller.setDock(dock)
      controller.render(context)
      let presentation = DictationCapsulePresentation(
        status: context.status,
        context: context
      )
      let screen = try #require(panel.screen ?? NSScreen.main ?? NSScreen.screens.first)
      let frame = DictationCapsuleController.errorSurfaceFrame(
        for: .bottom,
        in: screen.visibleFrame,
        layout: .paperV6(message: message, action: actionTitle)
      )
      nativeFrameControl.setFrame(frame, display: false)
      let host = try #require(panel.contentView)
      host.layoutSubtreeIfNeeded()
      let error = try #require(controller.errorPresentationModel.presentation)
      #expect(controller.currentDock == .bottom)
      #expect(error.kind == kind)
      #expect(error.sessionID == context.sessionID)
      #expect(presentation.visibleText == message)
      #expect(error.message == message)
      #expect(error.actionTitle == actionTitle)
      #expect(host.menu?.item(withTitle: actionTitle) != nil)
      #expect(host.menu?.item(withTitle: "Dictation History") != nil)
      #expect(host.menu?.item(withTitle: "Open Destination") == nil)
      #expect(controller.errorPresentationModel.canBeginAction)
      #expect(panel.frame == nativeFrameControl.frame)
      #expect(host.bounds.size == panel.frame.size)
      #expect(panel.backingScaleFactor == nativeFrameControl.backingScaleFactor)
      #expect(host.convertToBacking(host.bounds).size
        == nativeFrameControl.convertToBacking(CGRect(origin: .zero, size: nativeFrameControl.frame.size)).size)
      for identifier in [
        "fleck-error-surface",
        "fleck-error-message",
        "fleck-rail-recovery",
        "fleck-error-action-label",
      ] {
        #expect(descendants(of: host).filter { $0.identifier?.rawValue == identifier }.count == 1)
        guard let rendered = renderedView(with: identifier, in: host) else {
          Issue.record("Expected rendered \(identifier) for \(actionTitle) at \(dock)")
          continue
        }
        let renderedFrame = rendered.convert(rendered.bounds, to: host)
        #expect(renderedFrame.width > 0)
        #expect(renderedFrame.height > 0)
        #expect(renderedFrame.minX >= host.bounds.minX)
        #expect(renderedFrame.maxX <= host.bounds.maxX)
        #expect(renderedFrame.minY >= host.bounds.minY)
        #expect(renderedFrame.maxY <= host.bounds.maxY)
      }
      #expect(presentation.measuredWidth < DictationCapsuleController.failureSize.width)
      #expect(error.layout.buttonWidth < 100)
      #expect(error.accessibilityHint == kind.accessibilityHint)
    }
  }
}

@Test @MainActor func DictationAccessibilityNoSpeechWithoutActionFitsHostedFrame() throws {
  let mark = try #require(canonicalFleckMarkImage())
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel, automaticallyAdvancesLivePill: false,
    markLoader: { mark })
  #expect(controller.recoveryActionReceiverForTesting == nil)
  controller.setPanelVisibilitySuppressedForTesting(true)
  controller.setReduceMotionOverrideForTesting(true)
  let nativeFrameControl = NSPanel(contentRect: .zero, styleMask: panel.styleMask,
    backing: .buffered, defer: true)
  nativeFrameControl.isReleasedWhenClosed = false
  defer {
    nativeFrameControl.close()
    controller.dismiss()
  }

  controller.render(.noSpeech, action: nil)
  let screen = try #require(panel.screen ?? NSScreen.main ?? NSScreen.screens.first)
  let logicalFrame = DictationCapsuleController.errorSurfaceFrame(for: .bottom,
    in: screen.visibleFrame, layout: .paperV6(message: "No speech heard", action: "Try again"))
  nativeFrameControl.setFrame(logicalFrame, display: false)
  #expect(panel.frame == nativeFrameControl.frame)
  #expect(panel.frame.width <= nativeFrameControl.frame.width)
  let error = try #require(controller.errorPresentationModel.presentation)
  #expect(controller.currentContext.status == .noSpeech)
  #expect(controller.presentationModel.action == nil)
  #expect(controller.currentChooser == nil)
  #expect(error.kind == .noSpeech)
  #expect(error.message == "No speech heard")
  #expect(error.actionTitle == "Try again")
  #expect(error.phase == .default)
  #expect(error.dismissal == 0)
  #expect(controller.errorPresentationModel.canBeginAction)

  let host = try #require(panel.contentView)
  host.layoutSubtreeIfNeeded()
  #expect(host.bounds.size == panel.frame.size)
  #expect(panel.backingScaleFactor == nativeFrameControl.backingScaleFactor)
  #expect(host.convertToBacking(host.bounds).size
    == nativeFrameControl.convertToBacking(CGRect(origin: .zero, size: nativeFrameControl.frame.size)).size)

  let identifiers = [
    "fleck-error-surface",
    "fleck-error-message",
    "fleck-rail-recovery",
    "fleck-error-action-label",
  ]
  for identifier in identifiers {
    #expect(descendants(of: host).filter { $0.identifier?.rawValue == identifier }.count == 1)
    guard let rendered = renderedView(with: identifier, in: host) else {
      Issue.record("Expected rendered no-speech view with identifier \(identifier)")
      continue
    }
    let frame = rendered.convert(rendered.bounds, to: host)
    #expect(frame.width > 0)
    #expect(frame.height > 0)
    #expect(frame.minX >= host.bounds.minX)
    #expect(frame.maxX <= host.bounds.maxX)
    #expect(frame.minY >= host.bounds.minY)
    #expect(frame.maxY <= host.bounds.maxY)
    #expect(rendered.hitTest(NSPoint(x: rendered.bounds.midX, y: rendered.bounds.midY)) == nil)
  }
  let recovery = try #require(renderedView(with: "fleck-rail-recovery", in: host))
  let actionReceiver = try #require(controller.recoveryActionReceiverForTesting)
  #expect(actionReceiver !== host)
  let recoveryCenter = recovery.convert(
    NSPoint(x: recovery.bounds.midX, y: recovery.bounds.midY), to: host
  )
  #expect(actionReceiver.convert(actionReceiver.bounds, to: host).contains(recoveryCenter))
  let actionHit = try #require(host.hitTest(host.convert(recoveryCenter, to: host.superview)))
  #expect(actionHit !== host)
  #expect(
    actionHit === actionReceiver
      || actionHit.isDescendant(of: actionReceiver)
  )
}

@Test func DictationAccessibilityResolvesContrastSafeFleckColorsForEveryPalette() {
  func expectPaletteDerivation(
    _ actual: FleckRailRGB,
    from selected: FleckRailRGB,
    minimum: Double,
    shell: FleckRailRGB
  ) {
    if FleckRailColors.contrastRatio(selected, against: shell) >= minimum {
      #expect(actual == selected)
      return
    }

    let outputChannels = [actual.red, actual.green, actual.blue]
    let selectedChannels = [selected.red, selected.green, selected.blue]
    let mixAmounts = zip(outputChannels, selectedChannels).compactMap { output, input in
      input < 1 ? (output - input) / (1 - input) : nil
    }
    let amount = mixAmounts.first ?? -1
    #expect(amount >= 0 && amount <= 1)
    #expect(mixAmounts.allSatisfy { abs($0 - amount) < 0.0001 })
    #expect(FleckRailColors.contrastRatio(actual, against: shell) >= minimum)
  }

  func secondaryTextCompositedContrasts(
    _ colors: FleckRailColors
  ) -> (secondaryText: Double, skippedOutline: Double, lowAlphaControl: Double) {
    let white = FleckRailRGB(red: 1, green: 1, blue: 1)
    let surface = colors.shell.mixed(
      with: white,
      amount: 1 - colors.effectiveShellOpacity
    )
    let outline = colors.secondaryText.mixed(with: surface, amount: 0.2)
    let lowAlphaControl = colors.secondaryText.mixed(with: surface, amount: 0.8)
    return (
      FleckRailColors.contrastRatio(colors.secondaryText, against: surface),
      FleckRailColors.contrastRatio(outline, against: surface),
      FleckRailColors.contrastRatio(lowAlphaControl, against: surface)
    )
  }

  for family in FleckColorTheme.allCases {
    for (mode, appearance) in [(AppTheme.light, FleckThemeAppearance.light), (.dark, .dark)] {
      let theme = FleckThemeSnapshot.resolve(
        colorTheme: family,
        mode: mode,
        systemAppearance: appearance,
        reduceTransparency: false,
        increasedContrast: false
      )
      let colors = FleckRailColors(theme: theme)

      #expect(theme.appearance == appearance)
      #expect(colors.accentHex == theme.palette[.accent])
      #expect(colors.shell.hex == FleckRailColors.shellHex)
      #expect(colors.effectiveShellOpacity == FleckRailColors.shellOpacity)
      #expect(FleckRailColors.contrastRatio(colors.primaryText, against: colors.shell) >= 4.5)
      let compositedContrasts = secondaryTextCompositedContrasts(colors)
      #expect(compositedContrasts.secondaryText >= 4.5)
      #expect(compositedContrasts.skippedOutline >= 3)
      #expect(compositedContrasts.lowAlphaControl < 3)
      #expect(FleckRailColors.contrastRatio(colors.displayCore, against: colors.shell) >= 3)
      #expect(FleckRailColors.contrastRatio(colors.displayLive, against: colors.shell) >= 3)
      #expect(FleckRailColors.contrastRatio(colors.success, against: colors.shell) >= 3)
      #expect(FleckRailColors.contrastRatio(colors.warning, against: colors.shell) >= 3)
      #expect(FleckRailColors.contrastRatio(colors.failure, against: colors.shell) >= 3)

      expectPaletteDerivation(
        colors.displayCore,
        from: FleckRailRGB(hex: theme.palette[.accent])!,
        minimum: 3.6,
        shell: colors.shell
      )
      expectPaletteDerivation(
        colors.displayLive,
        from: FleckRailRGB(hex: theme.palette[.focusRing])!,
        minimum: 3.6,
        shell: colors.shell
      )
      expectPaletteDerivation(
        colors.primaryText,
        from: FleckRailRGB(hex: theme.palette[.capsuleText])!,
        minimum: 5.2,
        shell: colors.shell
      )
      expectPaletteDerivation(
        colors.secondaryText,
        from: FleckRailRGB(hex: theme.palette[.caption])!,
        minimum: 5.2,
        shell: colors.shell
      )
      expectPaletteDerivation(
        colors.success,
        from: FleckRailRGB(hex: theme.palette[.success])!,
        minimum: 3.6,
        shell: colors.shell
      )
      expectPaletteDerivation(
        colors.warning,
        from: FleckRailRGB(hex: theme.palette[.warning])!,
        minimum: 3.6,
        shell: colors.shell
      )
      expectPaletteDerivation(
        colors.failure,
        from: FleckRailRGB(hex: theme.palette[.error])!,
        minimum: 3.6,
        shell: colors.shell
      )

      let opaqueTheme = FleckThemeSnapshot.resolve(
        colorTheme: family,
        mode: mode,
        systemAppearance: appearance,
        reduceTransparency: true,
        increasedContrast: false
      )
      let opaqueColors = FleckRailColors(theme: opaqueTheme)
      #expect(opaqueColors.reduceTransparency)
      #expect(opaqueColors.effectiveShellOpacity == 1)
      let opaqueCompositedContrasts = secondaryTextCompositedContrasts(opaqueColors)
      #expect(opaqueCompositedContrasts.secondaryText >= 4.5)
      #expect(opaqueCompositedContrasts.skippedOutline >= 3)
      #expect(opaqueCompositedContrasts.lowAlphaControl < 3)
    }
  }
}

@Test func DictationAccessibilityMapsIncreaseContrastWithoutColorDifferentiation() {
  #expect(FleckRailAccessibility.usesIncreasedContrast(.increased))
  #expect(!FleckRailAccessibility.usesIncreasedContrast(.standard))
}

@Test @MainActor func DictationAccessibilityUsesHorizontalDockGeometryWithTenPointInset() {
  let visibleFrame = CGRect(x: 100, y: 200, width: 1_000, height: 800)
  let expectedSize = CGSize(width: 192, height: 36)

  #expect(DictationCapsuleController.edgeInset == 10)
  let bottom = DictationCapsuleController.frame(
    for: .bottom,
    size: expectedSize,
    in: visibleFrame
  )
  let left = DictationCapsuleController.frame(
    for: .left,
    size: expectedSize,
    in: visibleFrame
  )
  let right = DictationCapsuleController.frame(
    for: .right,
    size: expectedSize,
    in: visibleFrame
  )

  #expect(bottom.size == expectedSize)
  #expect(left.size == expectedSize)
  #expect(right.size == expectedSize)
  #expect(bottom.minY == visibleFrame.minY + 10)
  #expect(left.minX == visibleFrame.minX + 10)
  #expect(right.maxX == visibleFrame.maxX - 10)
  #expect(left.midY == visibleFrame.midY)
  #expect(right.midY == visibleFrame.midY)
}

@Test func DictationAccessibilityReduceMotionUsesOpacityOnly() {
  #expect(DictationCapsuleTransition.forReduceMotion(true) == .opacity)
  #expect(DictationCapsuleTransition.forReduceMotion(false) == .scaleAndOpacity)
}

@Test @MainActor
func DictationAccessibilityReducedMotionKeepsNativePillStaticAndActionsAvailable() async throws {
  @MainActor final class Clock {
    var now: TimeInterval = 10
    var readCount = 0
    func sample() -> TimeInterval {
      readCount += 1
      return now
    }
  }
  let clock = Clock()
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(
    panel: panel,
    monotonicNow: { clock.sample() },
    automaticallyAdvancesLivePill: true,
    reduceMotionProvider: { true },
    markLoader: { nil }
  )
  defer { controller.dismiss() }
  var stopActions = 0
  var cancelActions = 0
  controller.configureInteraction(
    onPrimaryClick: {},
    onStop: { stopActions += 1 },
    onCancel: { cancelActions += 1 },
    onOpenFleck: {},
    onOpenHistory: {},
    onOpenSettings: {},
    onDismiss: {},
    onRecovery: {}
  )
  controller.presentIdle(dock: .bottom, onOpenFleck: {}, onDockChanged: { _ in })
  let host = try #require(panel.contentView)
  host.layoutSubtreeIfNeeded()
  #expect(host.bounds.size == DictationCapsuleController.livePillHostSize)
  #expect(controller.fleckPillModel.state == .standby)
  #expect(controller.fleckPillModel.frame.expansion == 0)

  func checkFixedPoseFade(from source: Double, to destination: Double) throws {
    let pill = controller.fleckPillModel
    let start = clock.now
    let duration = DictationCapsuleMotion.reduceMotionCrossfade
    #expect(pill.needsAnimation)
    #expect(host.layer?.animation(forKey: "transition") == nil)
    #expect(pill.frames.fade?.artwork?.expansion == source)

    clock.now = start + duration * 0.25
    pill.tick(at: clock.now, displayedEnergy: 0)
    let outgoing = try #require(pill.frames.fade)
    #expect(outgoing.artwork?.expansion == source)
    #expect(outgoing.opacity > 0 && outgoing.opacity < 1)

    clock.now = start + duration * 0.75
    pill.tick(at: clock.now, displayedEnergy: 0)
    let incoming = try #require(pill.frames.fade)
    #expect(incoming.artwork == nil)
    #expect(incoming.opacity > 0 && incoming.opacity < 1)
    #expect(pill.frame.expansion == destination)

    clock.now = start + duration * 1.1
    pill.tick(at: clock.now, displayedEnergy: 0)
    #expect(pill.frames.fade == nil)
    #expect(!pill.needsAnimation)
    #expect(panel.frame.size == DictationCapsuleController.livePillHostSize)
  }

  let sessionID = UUID()
  let captureContext = DictationCoordinatorContext(
    sessionID: sessionID,
    mode: .smartCapture,
    pipelineStage: .capture,
    cleanupOutcome: nil,
    failureStage: nil
  )
  controller.render(
    capsuleContext(.arming, sessionID: sessionID),
    coordinatorEvent: DictationCoordinatorEvent(
      phase: .arming,
      terminal: nil,
      context: captureContext
    )
  )
  #expect(controller.fleckPillModel.state == .arming)
  #expect(controller.fleckPillModel.frame.expansion == 1)
  #expect(controller.fleckPillModel.frame.signalOpacity == 0.32)
  try checkFixedPoseFade(from: 0, to: 1)
  #expect(panel.frame.size == DictationCapsuleController.livePillHostSize)
  #expect(panel.isVisible)
  #expect(controller.currentContext.status == .arming)
  #expect(controller.fleckPillModel.isVisible)
  #expect(DictationCapsuleMotion.shellDuration(
    from: .arming,
    to: .listening,
    reduceMotion: true
  ) == DictationCapsuleMotion.reduceMotionCrossfade)

  host.layer?.removeAnimation(forKey: "transition")
  controller.render(
    capsuleContext(.listening, sessionID: sessionID),
    coordinatorEvent: DictationCoordinatorEvent(
      phase: .listening(mode: .smartCapture, engine: .standard),
      terminal: nil,
      context: captureContext
    )
  )
  let listeningCrossfade = try #require(
    host.layer?.animation(forKey: "transition") as? CATransition
  )
  #expect(listeningCrossfade.type == .fade)
  #expect(listeningCrossfade.duration == DictationCapsuleMotion.reduceMotionCrossfade)
  #expect(controller.fleckPillModel.state == .listening)
  #expect(controller.fleckPillModel.frame.expansion == 1)
  #expect(controller.fleckPillModel.frame.activationMix == 0)
  #expect(!controller.fleckPillModel.needsAnimation)
  #expect(panel.frame.size == DictationCapsuleController.livePillHostSize)
  #expect(controller.presentationModel.voiceOverLabel == "Dictation listening")
  #expect(FleckRailAccessibility.actions(for: controller.currentContext) == [.stop, .cancel])

  controller.updateAudioLevel(0.5)
  #expect(controller.fleckPillModel.frame.energy > 0)
  #expect(controller.fleckPillModel.frame.phase == 0)
  #expect(controller.fleckPillModel.needsAnimation)
  controller.presentationModel.stopHandler()
  controller.presentationModel.cancelHandler()
  #expect(stopActions == 1)
  #expect(cancelActions == 1)
  let initialListeningEnergy = controller.fleckPillModel.frame.energy
  for _ in 0..<4 {
    clock.now += 0.075
    try await Task.sleep(for: .milliseconds(70))
  }
  #expect(controller.fleckPillModel.frame.energy > 0)
  #expect(controller.fleckPillModel.frame.energy < initialListeningEnergy)
  for _ in 0..<6 {
    clock.now += 0.075
    try await Task.sleep(for: .milliseconds(70))
  }
  #expect(controller.fleckPillModel.frame.energy == 0)
  #expect(controller.fleckPillModel.frame.phase == 0)
  #expect(controller.fleckPillModel.frame.expansion == 1)
  #expect(!controller.fleckPillModel.needsAnimation)

  host.layer?.removeAnimation(forKey: "transition")
  let polishContext = DictationCoordinatorContext(
    sessionID: sessionID,
    mode: .smartCapture,
    pipelineStage: .polish,
    cleanupOutcome: nil,
    failureStage: nil
  )
  controller.render(
    capsuleContext(.cleaning, sessionID: sessionID, stage: .polish),
    coordinatorEvent: DictationCoordinatorEvent(
      phase: .cleaning,
      terminal: nil,
      context: polishContext
    )
  )
  let processingCrossfade = try #require(
    host.layer?.animation(forKey: "transition") as? CATransition
  )
  #expect(processingCrossfade.type == .fade)
  #expect(processingCrossfade.duration == DictationCapsuleMotion.reduceMotionCrossfade)
  #expect(controller.fleckPillModel.state == .processing)
  #expect(controller.fleckPillModel.frame.expansion == 1)
  #expect(controller.fleckPillModel.frame.processingMix == 1)
  #expect(controller.fleckPillModel.frame.glint == 0)
  #expect(controller.fleckPillModel.frame.glintOpacity == 0)
  #expect(!controller.fleckPillModel.needsAnimation)
  #expect(panel.frame.size == DictationCapsuleController.livePillHostSize)
  for _ in 0..<10 { await Task.yield() }
  let settledClockReads = clock.readCount
  try await Task.sleep(for: .milliseconds(50))
  #expect(clock.readCount == settledClockReads)

  host.layer?.removeAnimation(forKey: "transition")
  controller.presentIdle(dock: .bottom, onOpenFleck: {}, onDockChanged: { _ in })
  #expect(controller.fleckPillModel.state == .standby)
  #expect(controller.fleckPillModel.frame.expansion == 0)
  try checkFixedPoseFade(from: 1, to: 0)
}

@Test func DictationAccessibilityUsesExactRestrainedMotionTimings() {
  #expect(DictationCapsuleMotion.acknowledgement == 0)
  #expect(DictationCapsuleMotion.colorAndOpacity == 0.09)
  #expect(DictationCapsuleMotion.tileMorph == 0.14)
  #expect(DictationCapsuleMotion.contentExit == 0.07)
  #expect(DictationCapsuleMotion.shellSettle == 0.12)
  #expect((0.10...0.12).contains(DictationCapsuleMotion.result))
  #expect(DictationCapsuleMotion.dockSnap == 0.18)
  #expect(
    DictationCapsuleMotion.transitionDuration(
      from: .idle,
      to: .arming,
      reduceMotion: false
    ) == DictationCapsuleMotion.acknowledgement
  )
  #expect(
    DictationCapsuleMotion.transitionDuration(
      from: .idle,
      to: .listening,
      reduceMotion: false
    ) == DictationCapsuleMotion.colorAndOpacity
  )
  #expect(
    DictationCapsuleMotion.transitionDuration(
      from: .listening,
      to: .cleaning,
      reduceMotion: false
    ) == DictationCapsuleMotion.tileMorph
  )
  #expect(
    DictationCapsuleMotion.transitionDuration(
      from: .cleaning,
      to: .saved(destination: "Inbox"),
      reduceMotion: false
    ) == DictationCapsuleMotion.result
  )
  #expect(
    DictationCapsuleMotion.transitionDuration(
      from: .saved(destination: "Inbox"),
      to: .idle,
      reduceMotion: false
    ) == DictationCapsuleMotion.contentExit
  )
  #expect(
    DictationCapsuleMotion.transitionDuration(
      from: .listening,
      to: .cleaning,
      reduceMotion: true
    ) == DictationCapsuleMotion.reduceMotionCrossfade
  )
  #expect(
    DictationCapsuleMotion.transitionDuration(
      from: .listening,
      to: .listening,
      reduceMotion: false,
      dockChange: true
    ) == DictationCapsuleMotion.dockSnap
  )
}

@Test func DictationAccessibilitySeparatesTerminalContentExitFromShellSettle() {
  #expect(
    DictationCapsuleMotion.contentDuration(
      from: .cleaning,
      to: .saved(destination: "Inbox"),
      reduceMotion: false
    ) == DictationCapsuleMotion.result
  )
  #expect(
    DictationCapsuleMotion.contentDuration(
      from: .saved(destination: "Inbox"),
      to: .idle,
      reduceMotion: false
    ) == DictationCapsuleMotion.contentExit
  )
  #expect(
    DictationCapsuleMotion.shellDuration(
      from: .saved(destination: "Inbox"),
      to: .idle,
      reduceMotion: false
    ) == DictationCapsuleMotion.shellSettle
  )
  #expect(
    DictationCapsuleMotion.contentDuration(
      from: .saved(destination: "Inbox"),
      to: .idle,
      reduceMotion: true
    ) == DictationCapsuleMotion.reduceMotionCrossfade
  )
  #expect(
    DictationCapsuleMotion.shellDuration(
      from: .saved(destination: "Inbox"),
      to: .idle,
      reduceMotion: true
    ) == DictationCapsuleMotion.reduceMotionCrossfade
  )
}

@Test(.timeLimit(.minutes(1))) @MainActor
func DictationAccessibilityKeepsProcessingLabelSlotFencedUntilTheDelay() async {
  let gate = AccessibilitySleepGate()
  let model = DictationCapsulePresentationModel(
    processingLabelSleeper: { _ in await gate.wait() }
  )
  model.update(
    context: DictationCapsuleContext(status: .cleaning),
    action: nil,
    onAction: {}
  )
  await gate.waitUntilWaiting()
  #expect(!model.showsProcessingLabel)
  #expect(DictationCapsuleMotion.processingLabelDelay == .milliseconds(450))
  let (labels, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
  let subscription = model.$showsProcessingLabel.sink { value in
    continuation.yield(value)
  }
  defer {
    subscription.cancel()
    continuation.finish()
  }
  await gate.resume()
  for await shown in labels {
    if shown { break }
  }
  #expect(model.showsProcessingLabel)
}

@Test @MainActor func DictationAccessibilityFencesProcessingLabelToCurrentGeneration() async {
  let gate = AccessibilitySleepGate()
  let session = UUID(uuidString: "E58D9D42-35BC-43A5-AB26-1C346DDFAF78")!
  let model = DictationCapsulePresentationModel(
    processingLabelSleeper: { _ in await gate.wait() }
  )
  model.update(
    context: DictationCapsuleContext(
      status: .cleaning,
      sessionID: session,
      mode: .smartCapture,
      pipelineStage: .polish
    ),
    action: nil,
    onAction: {}
  )
  await gate.waitUntilWaiting()
  #expect(!model.showsProcessingLabel)
  let oldGeneration = model.presentationGeneration

  model.update(
    context: DictationCapsuleContext(
      status: .saved(destination: "Inbox"),
      sessionID: session,
      mode: .smartCapture
    ),
    action: nil,
    onAction: {}
  )
  #expect(model.presentationGeneration > oldGeneration)
  await gate.resume()
  for _ in 0..<10 { await Task.yield() }

  #expect(!model.showsProcessingLabel)
  #expect(model.voiceOverLabel == "Fleck dictation ready")
}

@Test @MainActor func DictationAccessibilityCoalescesListeningAndTerminalAnnouncements() {
  let session = UUID(uuidString: "A90D9C4F-6B1E-4C34-8F33-4C88D18B1375")!
  var announcements: [String] = []
  let model = DictationCapsulePresentationModel(
    announcementHandler: { announcements.append($0) }
  )
  #expect(model.voiceOverLabel == "Fleck dictation ready")

  model.update(
    context: DictationCapsuleContext(
      status: .listening,
      sessionID: session,
      mode: .smartCapture,
      isHandsFree: true,
      pipelineStage: .capture
    ),
    action: nil,
    onAction: {}
  )
  #expect(model.voiceOverLabel == "Dictation listening")
  #expect(announcements == ["Dictation listening"])
  let listeningGeneration = model.presentationGeneration
  model.update(
    context: DictationCapsuleContext(
      status: .listening,
      sessionID: session,
      mode: .smartCapture,
      isHandsFree: true,
      pipelineStage: .capture
    ),
    action: nil,
    onAction: {}
  )
  #expect(model.voiceOverLabel == "Dictation listening")
  #expect(model.presentationGeneration > listeningGeneration)

  model.update(
    context: DictationCapsuleContext(
      status: .cleaning,
      sessionID: session,
      mode: .smartCapture,
      pipelineStage: .polish
    ),
    action: nil,
    onAction: {}
  )
  #expect(model.voiceOverLabel == "Dictation listening")
  model.update(
    context: DictationCapsuleContext(
      status: .saved(destination: "Inbox"),
      sessionID: session,
      mode: .smartCapture
    ),
    action: nil,
    onAction: {}
  )
  #expect(model.voiceOverLabel == "Fleck dictation ready")
  #expect(announcements == ["Dictation listening"])
}

@Test @MainActor func DictationAccessibilityPostsCoalescedAnnouncementsFromThePersistentPanel() {
  let firstSession = UUID(uuidString: "A90D9C4F-6B1E-4C34-8F33-4C88D18B1375")!
  let panel = DictationCapsulePanel()
  var postedElements: [ObjectIdentifier] = []
  var postedText: [String] = []
  let controller = DictationCapsuleController(
    panel: panel,
    announcementPoster: { window, text in
      postedElements.append(ObjectIdentifier(window))
      postedText.append(text)
    }
  )
  let listening = DictationCapsuleContext(
    status: .listening,
    sessionID: firstSession,
    mode: .smartCapture,
    isHandsFree: true,
    pipelineStage: .capture
  )
  controller.render(listening)
  controller.render(listening)
  controller.render(
    DictationCapsuleContext(
      status: .cleaning,
      sessionID: firstSession,
      mode: .smartCapture,
      pipelineStage: .polish
    )
  )
  controller.render(
    DictationCapsuleContext(
      status: .saved(destination: "Inbox"),
      sessionID: firstSession,
      mode: .smartCapture
    )
  )
  controller.render(
    DictationCapsuleContext(
      status: .saved(destination: "Inbox"),
      sessionID: firstSession,
      mode: .smartCapture
    )
  )
  controller.render(
    DictationCapsuleContext(
      status: .saved(destination: "Inbox"),
      sessionID: firstSession,
      mode: .smartCapture,
      pipelineStage: .save
    )
  )
  controller.render(
    DictationCapsuleContext(
      status: .saved(destination: "Archive"),
      sessionID: firstSession,
      mode: .smartCapture
    )
  )
  controller.render(.idle)
  controller.render(
    DictationCapsuleContext(
      status: .listening,
      sessionID: UUID(uuidString: "E58D9D42-35BC-43A5-AB26-1C346DDFAF78")!,
      mode: .smartCapture,
      isHandsFree: true,
      pipelineStage: .capture
    )
  )

  #expect(postedElements == Array(repeating: ObjectIdentifier(panel), count: 2))
  #expect(postedText == [
    "Dictation listening",
    "Dictation listening",
  ])
  controller.dismiss()
}

@Test @MainActor func DictationAccessibilityRejectsStaleWaveformLevelsAfterSessionChange() {
  let firstSession = UUID(uuidString: "A90D9C4F-6B1E-4C34-8F33-4C88D18B1375")!
  let secondSession = UUID(uuidString: "E58D9D42-35BC-43A5-AB26-1C346DDFAF78")!
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel)

  controller.render(
    DictationCapsuleContext(
      status: .listening,
      sessionID: firstSession,
      mode: .smartCapture,
      isHandsFree: true,
      pipelineStage: .capture
    )
  )
  let firstGeneration = controller.presentationModel.presentationGeneration
  controller.updateAudioLevel(0.20, presentationGeneration: firstGeneration)
  #expect(controller.waveformModel.energy > 0)

  controller.render(
    DictationCapsuleContext(
      status: .listening,
      sessionID: secondSession,
      mode: .smartCapture,
      isHandsFree: true,
      pipelineStage: .capture
    )
  )
  let secondGeneration = controller.presentationModel.presentationGeneration
  #expect(secondGeneration > firstGeneration)
  #expect(controller.waveformModel.energy == 0)

  controller.updateAudioLevel(0.20, presentationGeneration: firstGeneration)
  #expect(controller.waveformModel.energy == 0)
  controller.updateAudioLevel(0.20, presentationGeneration: secondGeneration)
  #expect(controller.waveformModel.energy > 0)
  controller.dismiss()
}

private actor AccessibilitySleepGate {
  private var waiting = false
  private var waiter: CheckedContinuation<Void, Never>?
  private var waitingObserver: CheckedContinuation<Void, Never>?

  func wait() async {
    waiting = true
    waitingObserver?.resume()
    waitingObserver = nil
    await withCheckedContinuation { continuation in
      waiter = continuation
    }
    waiting = false
  }

  func waitUntilWaiting() async {
    if waiting { return }
    await withCheckedContinuation { continuation in
      waitingObserver = continuation
    }
  }

  func resume() {
    waiter?.resume()
    waiter = nil
  }
}

@Test @MainActor func DictationAccessibilityPanelNeverActivatesTheApp() {
  let panel = DictationCapsulePanel()

  #expect(panel.styleMask.contains(.nonactivatingPanel))
  #expect(!panel.canBecomeKey)
  #expect(!panel.canBecomeMain)
  #expect(panel.level == .floating)
  #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
  #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
  #expect(panel.collectionBehavior.contains(.stationary))
}

@Test @MainActor func DictationAccessibilityKeepsOnePanelAndOneSwiftUIRoot() {
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel)
  var dockChanges: [DictationCapsuleDock] = []
  controller.presentIdle(
    dock: .bottom,
    onOpenFleck: {},
    onDockChanged: { dockChanges.append($0) }
  )

  let contentIdentity = ObjectIdentifier(panel.contentView!)
  controller.render(.arming)
  controller.render(.listening)
  controller.render(.cleaning)
  controller.render(.saving)
  controller.render(.saved(destination: "Inbox"), action: .undo)
  controller.setDock(.right)

  #expect(ObjectIdentifier(controller.panel) == ObjectIdentifier(panel))
  #expect(ObjectIdentifier(panel.contentView!) == contentIdentity)
  #expect(controller.currentDock == .bottom)
  #expect(dockChanges.isEmpty)
  controller.dismiss()
}

@Test @MainActor func DictationAccessibilityKeepsDockMenuOnThePersistentHost() {
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel)
  var dockChanges: [DictationCapsuleDock] = []
  controller.presentIdle(
    dock: .bottom,
    onOpenFleck: {},
    onDockChanged: { dockChanges.append($0) }
  )

  #expect(panel.contentView?.menu?.items.map(\.title) == [
    "Open Fleck",
    "Dictation History",
    "Dictation Settings",
    "Dock Bottom",
  ])
  panel.contentView?.menu?.performActionForItem(at: 3)
  #expect(controller.currentDock == .bottom)
  #expect(dockChanges == [.bottom])
  controller.render(.failed("Unavailable"), action: .copy)
  #expect(controller.panel === panel)
  #expect(!panel.canBecomeKey)
  #expect(!panel.canBecomeMain)
  controller.dismiss()
}

@Test @MainActor func DictationAccessibilityChooserRemainsCaptureBoundAndNonactivating() async throws {
  let firstCaptureID = UUID()
  let secondCaptureID = UUID()
  let noteID = UUID()
  let choice = DictationRoutingChoice(
    destination: .init(noteID: noteID, title: "Projects"), contextHint: "Roadmap"
  )
  let inbox = DictationDestination(noteID: UUID(), title: "Inbox")
  let records = [firstCaptureID, secondCaptureID].map { captureID in
    var record = DictationHistoryRecord(
      id: captureID, mode: .smartCapture, engine: .standard,
      startedAt: Date(timeIntervalSince1970: 1), completedAt: Date(timeIntervalSince1970: 2),
      rawTranscript: "Synthetic saved dictation", cleanupOutcome: .usedRaw,
      destination: inbox, insertionOutcome: .saved
    )
    record.requiresInboxReview = true
    return record
  }
  let history = DictationHistoryController(
    records: records, load: { records }, save: { _ in }, delete: { _ in }, clear: {}
  )
  var selections: [DictationCapsuleChooser] = []
  var notes: [UUID?] = []
  func view(_ chooser: DictationCapsuleChooser) -> DictationHistoryView {
    DictationHistoryView(history: history,
      notesChrome: NotesSolidChrome(theme: .initial, appearance: .solid), inboxChooser: chooser,
      onChooseInboxDestination: { presentedChooser, noteID in
        selections.append(presentedChooser)
        notes.append(noteID)
      }, onOpenDestination: { _ in })
  }
  let first = DictationCapsuleChooser(ambiguity: .init(captureID: firstCaptureID, choices: [choice]))
  let second = DictationCapsuleChooser(ambiguity: .init(captureID: secondCaptureID, choices: [choice]))
  let retry = DictationCapsuleChooser(
    ambiguity: .init(captureID: secondCaptureID, choices: [choice]),
    currentDestinationID: noteID, allowsKeepInInbox: false
  )
  let firstRecord = try #require(records.first)
  let secondRecord = try #require(records.last)
  #expect(DictationHistoryInboxReview.chooser(first, for: secondRecord) == nil)
  #expect(DictationHistoryInboxReview.chooser(second, for: firstRecord) == nil)

  let app = NSApplication.shared
  let enhancedUI = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
  let previousEnhancedUI = app.accessibilityAttributeValue(enhancedUI)
  app.accessibilitySetValue(true, forAttribute: enhancedUI)
  let host = NSHostingView(rootView: view(first))
  let window = NSWindow(
    contentRect: CGRect(x: 0, y: 0, width: 720, height: 510), styleMask: [.titled],
    backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  defer {
    window.close()
    app.accessibilitySetValue(previousEnhancedUI, forAttribute: enhancedUI)
  }
  window.contentView = host
  window.center()
  window.makeKeyAndOrderFront(nil)

  func settle() async throws {
    for _ in 0..<4 {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  func elements(_ value: String, attribute: String, in root: NSObject) -> [NSObject] {
    let getter = NSSelectorFromString(attribute)
    let children = NSSelectorFromString("accessibilityChildren")
    var seen: Set<ObjectIdentifier> = []
    func visit(_ element: NSObject) -> [NSObject] {
      guard seen.insert(ObjectIdentifier(element)).inserted else { return [] }
      let matches = element.responds(to: getter)
        && element.perform(getter)?.takeUnretainedValue() as? String == value
      let descendants = element.responds(to: children)
        ? element.perform(children)?.takeUnretainedValue() as? [Any] : nil
      let children = (descendants ?? []) + NSAccessibility.unignoredChildren(from: descendants ?? [])
      return (matches ? [element] : []) + children.compactMap { $0 as? NSObject }.flatMap(visit)
    }
    return visit(root)
  }

  func openDropdown() async throws -> NSWindow {
    try await settle()
    let mainWindow = app.mainWindow
    let buttons = elements(DictationHistoryInboxReview.chooseNoteIdentifier,
      attribute: "accessibilityIdentifier", in: host)
    #expect(buttons.count == 1)
    let button = try #require(buttons.first)
    #expect(button.value(forKey: "accessibilityRole") as? String == NSAccessibility.Role.button.rawValue)
    try #require(performSettingsAccessibilityPress(button))
    try await settle()
    let dropdown = try #require(window.childWindows?.first)
    #expect(dropdown.styleMask.contains(.nonactivatingPanel))
    #expect(!dropdown.canBecomeMain)
    #expect(app.mainWindow === mainWindow)
    return dropdown
  }

  func selectByKey(_ character: String, keyCode: UInt16, in dropdown: NSWindow) async throws {
    for (characters, code) in [(character, keyCode), ("\r", UInt16(36))] {
      let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: dropdown.windowNumber,
        context: nil, characters: characters, charactersIgnoringModifiers: characters,
        isARepeat: false, keyCode: code))
      dropdown.sendEvent(event)
      try await settle()
    }
    #expect(window.childWindows?.isEmpty != false)
  }

  try await selectByKey("p", keyCode: 35, in: openDropdown())
  try await selectByKey("k", keyCode: 40, in: openDropdown())
  #expect(selections == [first, first])
  #expect(notes == [noteID, nil])

  host.rootView = view(second)
  try await selectByKey("p", keyCode: 35, in: openDropdown())
  #expect(selections == [first, first, second])
  #expect(notes == [noteID, nil, noteID])

  host.rootView = view(retry)
  let dropdown = try await openDropdown()
  let dropdownContent = try #require(dropdown.contentView)
  #expect(elements("Keep in Inbox", attribute: "accessibilityLabel", in: dropdownContent).isEmpty)
  try await selectByKey("r", keyCode: 15, in: dropdown)
  #expect(selections == [first, first, second, retry])
  #expect(notes == [noteID, nil, noteID, noteID])
}

@Test @MainActor func DictationAccessibilityChooserSurvivesDockReinstallationWithUndo() throws {
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel, automaticallyAdvancesLivePill: false)
  controller.setPanelVisibilitySuppressedForTesting(true)
  defer { controller.dismiss() }
  let captureID = UUID()
  let noteID = UUID()
  let chooser = DictationCapsuleChooser(
    ambiguity: .init(
      captureID: captureID,
      choices: [
        .init(
          destination: .init(noteID: noteID, title: "Projects"),
          contextHint: "Roadmap"
        )
      ]
    )
  )
  var chosen: [DictationCapsuleChooser] = []
  var destinations: [UUID?] = []
  let items = DictationHistoryInboxReview.items(for: chooser) { snapshot, noteID in
    chosen.append(snapshot)
    destinations.append(noteID)
  }
  let destination = try #require(items.first)

  controller.render(
    DictationCapsuleContext(
      status: .routingFailure(status: "Needs attention", message: "Synthetic route failure"),
      sessionID: captureID
    ),
    action: .undo,
    chooser: chooser
  )
  let host = try #require(panel.contentView)
  controller.setDock(.left)

  #expect(panel.contentView === host)
  #expect(!panel.allowsActions)
  #expect(controller.currentContext == .init(status: .idle, sessionID: captureID))
  #expect(host.menu?.item(withTitle: "Undo") == nil)
  #expect(host.menu?.item(withTitle: chooser.menuTitle) == nil)
  #expect(!panel.canBecomeKey)
  #expect(!panel.canBecomeMain)
  destination.action()
  #expect(chosen == [chooser])
  #expect(destinations == [noteID])

  if #available(macOS 14.4, *) {
    let commandMenu = NSHostingMenu(rootView: DictationChooserItems(chooser: chooser) { snapshot, noteID in
      chosen.append(snapshot)
      destinations.append(noteID)
    })
    let note = try #require(chooser.choices.first)
    commandMenu.update()
    let item = commandMenu.indexOfItem(withTitle: note.menuTitle)
    let keep = commandMenu.indexOfItem(withTitle: chooser.keepInboxTitle)
    try #require(item >= 0 && keep > item)
    commandMenu.performActionForItem(at: item)
    commandMenu.performActionForItem(at: keep)
    #expect(chosen == [chooser, chooser, chooser])
    #expect(destinations == [noteID, noteID, nil])
  }
}

@Test func DictationAccessibilityRecoveryActionsHaveKeyboardAndVoiceOverLabels() {
  let actions: [(DictationCapsuleAction, String)] = [
    (.undo, "Undo"),
    (.copy, "Copy"),
    (.openHistory, "Open Dictation History"),
    (.openDestination, "Open Destination"),
  ]

  for (action, title) in actions {
    #expect(action.title == title)
    #expect(action.accessibilityLabel == title)
  }
}

@Test @MainActor func DictationAccessibilitySelectsTheNearestSupportedDock() {
  let visibleFrame = CGRect(x: 100, y: 200, width: 1_000, height: 800)

  #expect(DictationCapsuleController.nearestDock(
    to: CGPoint(x: visibleFrame.minX, y: visibleFrame.midY),
    in: visibleFrame
  ) == .bottom)
  #expect(DictationCapsuleController.nearestDock(
    to: CGPoint(x: visibleFrame.maxX, y: visibleFrame.midY),
    in: visibleFrame
  ) == .bottom)
  #expect(DictationCapsuleController.nearestDock(
    to: CGPoint(x: visibleFrame.midX, y: visibleFrame.minY),
    in: visibleFrame
  ) == .bottom)
}

@Test @MainActor func DictationAccessibilityPrefersKeyboardFocusDisplayOverPointerAndPrimary() {
  let selected = DictationCapsuleController.preferredDisplay(
    keyboardFocus: "keyboard",
    pointer: "pointer",
    primary: "primary"
  )

  #expect(selected == "keyboard")
  #expect(DictationCapsuleController.preferredDisplay(
    keyboardFocus: nil,
    pointer: "pointer",
    primary: "primary"
  ) == "pointer")
}

@Test func DictationAccessibilityPointerGestureCommitsOnlyBelowFourPoints() {
  var click = FleckRailPointerGesture()
  click.mouseDown(at: CGPoint(x: 10, y: 10), consumed: false)
  click.mouseDragged(to: CGPoint(x: 13, y: 12))
  #expect(click.mouseUp(at: CGPoint(x: 13, y: 12)) == .primaryClick)

  var threshold = FleckRailPointerGesture()
  threshold.mouseDown(at: CGPoint(x: 10, y: 10), consumed: false)
  threshold.mouseDragged(to: CGPoint(x: 14, y: 10))
  #expect(threshold.mouseUp(at: CGPoint(x: 14, y: 10)) == .drag)

  var consumed = FleckRailPointerGesture()
  consumed.mouseDown(at: CGPoint(x: 10, y: 10), consumed: true)
  consumed.mouseDragged(to: CGPoint(x: 30, y: 30))
  #expect(consumed.mouseUp(at: CGPoint(x: 30, y: 30)) == .none)
}

@Test @MainActor func DictationAccessibilityRuntimeMapsAuthoritativeContext() {
  let id = UUID(uuidString: "E871F2A0-5B1B-45BE-9D61-2B27E31C6324")!
  let ownership = DictationShortcutOwnership(
    session: DictationShortcutSession(id: id),
    trigger: .pointer,
    mode: .smartCapture,
    isHandsFree: true
  )
  let event = DictationCoordinatorEvent(
    phase: .failed("Unable to save dictation."),
    terminal: .failed("Unable to save dictation."),
    context: DictationCoordinatorContext(
      sessionID: id,
      mode: .smartCapture,
      pipelineStage: .save,
      cleanupOutcome: .cleaned,
      failureStage: .save
    )
  )

  let context = DictationRuntime.capsuleContext(for: event, ownership: ownership)
  #expect(context.status == .failed("Unable to save dictation."))
  #expect(context.sessionID == id)
  #expect(context.trigger == .pointer)
  #expect(context.mode == DictationMode.smartCapture)
  #expect(context.isHandsFree)
  #expect(context.pipelineStage == DictationPipelineStage.save)
  #expect(context.failureStage == DictationPipelineStage.save)
  #expect(context.failureKind == DictationCapsuleFailureKind.save)
}

@Test @MainActor func DictationAccessibilityMapsArmingNoSpeechAndMissingDestination() {
  let id = UUID(uuidString: "D5F9D8A0-6F3A-4FA0-BBB4-7A3E86F5031C")!
  let ownership = DictationShortcutOwnership(
    session: DictationShortcutSession(id: id),
    trigger: .pointer,
    mode: .smartCapture,
    isHandsFree: true
  )
  let arming = DictationRuntime.capsuleContext(
    for: .init(
      phase: .arming,
      terminal: nil,
      context: DictationCoordinatorContext(
        sessionID: id,
        mode: .smartCapture,
        pipelineStage: .capture,
        cleanupOutcome: nil,
        failureStage: nil
      )
    ),
    ownership: ownership
  )
  #expect(arming.status == .arming)
  #expect(arming.sessionID == id)
  #expect(arming.trigger == .pointer)
  #expect(arming.isHandsFree)

  let noSpeech = DictationRuntime.capsuleContext(
    for: .init(
      phase: .idle,
      terminal: .noSpeech,
      context: DictationCoordinatorContext(
        sessionID: id,
        mode: .smartCapture,
        pipelineStage: .capture,
        cleanupOutcome: nil,
        failureStage: nil
      )
    ),
    ownership: ownership
  )
  #expect(noSpeech.status == .noSpeech)
  #expect(noSpeech.status.presentation.visualMode == .warning)

  let missingDestination = DictationRuntime.capsuleContext(
    for: .init(
      phase: .idle,
      terminal: .saved(mode: .smartCapture, cleanup: .cleaned, destination: nil),
      context: DictationCoordinatorContext(
        sessionID: id,
        mode: .smartCapture,
        pipelineStage: .save,
        cleanupOutcome: .cleaned,
        failureStage: nil
      )
    ),
    ownership: ownership
  )
  #expect(missingDestination.status == .saved(destination: "your notes"))

  let fallback = DictationRuntime.capsuleContext(
    for: .init(
      phase: .idle,
      terminal: .saved(mode: .smartCapture, cleanup: .usedRaw, destination: nil),
      context: DictationCoordinatorContext(
        sessionID: id,
        mode: .smartCapture,
        pipelineStage: .save,
        cleanupOutcome: .usedRaw,
        cleanupFallbackProvenance: .serviceFallback,
        failureStage: nil
      )
    ),
    ownership: ownership
  )
  #expect(fallback.status == .savedWithoutCleanup(destination: "your notes"))
}

@Test @MainActor func DictationAccessibilityContextMenuKeepsDismissAndRecoveryAfterBaseItems() {
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel)
  controller.presentIdle(dock: .bottom, onOpenFleck: {}, onDockChanged: { _ in })
  controller.configureInteraction(
    onPrimaryClick: {},
    onStop: {},
    onCancel: {},
    onOpenFleck: {},
    onOpenHistory: {},
    onOpenSettings: {},
    onDismiss: {},
    onRecovery: {}
  )
  controller.render(.init(status: .failed("Unable to save dictation."),
    failureStage: .save, failureKind: .save))

  #expect(panel.contentView?.menu?.items.map(\.title) == [
    "Open Fleck",
    "Dictation History",
    "Dictation Settings",
    "Dock Bottom",
    "Dismiss",
    "Copy",
  ])
  controller.presentIdle(dock: .bottom, onOpenFleck: {}, onDockChanged: { _ in })
  #expect(panel.contentView?.menu?.items.map(\.title) == [
    "Open Fleck",
    "Dictation History",
    "Dictation Settings",
    "Dock Bottom",
  ])
  controller.dismiss()
}

@Test @MainActor func DictationAccessibilityIdleShellRoutesOnePrimaryClick() {
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel)
  var primaryClicks = 0
  controller.presentIdle(dock: .left, onOpenFleck: { primaryClicks += 1 }, onDockChanged: { _ in })
  controller.configureInteraction(
    onPrimaryClick: {},
    onStop: {},
    onCancel: {},
    onOpenFleck: { primaryClicks += 1 },
    onOpenHistory: {},
    onOpenSettings: {},
    onDismiss: {},
    onRecovery: {}
  )

  let host = panel.contentView!
  host.frame = CGRect(origin: .zero, size: DictationCapsuleController.livePillHostSize)
  host.layoutSubtreeIfNeeded()
  let eventHost = host.subviews.first!
  let point = NSPoint(x: host.bounds.midX, y: 4)
  let mouseDown = NSEvent.mouseEvent(
    with: .leftMouseDown,
    location: point,
    modifierFlags: [],
    timestamp: 0,
    windowNumber: 0,
    context: nil,
    eventNumber: 1,
    clickCount: 1,
    pressure: 0
  )!
  let mouseUp = NSEvent.mouseEvent(
    with: .leftMouseUp,
    location: point,
    modifierFlags: [],
    timestamp: 0,
    windowNumber: 0,
    context: nil,
    eventNumber: 2,
    clickCount: 1,
    pressure: 0
  )!
  eventHost.mouseDown(with: mouseDown)
  eventHost.mouseUp(with: mouseUp)
  #expect(primaryClicks == 1)
  controller.dismiss()
}

@Test @MainActor func DictationAccessibilityIdleDragTogglesIndicatorsOnlyAfterThreshold() async throws {
  let mark = try #require(canonicalFleckMarkImage())
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel, markLoader: { mark })
  controller.presentIdle(dock: .bottom, onOpenFleck: {}, onDockChanged: { _ in })

  let host = panel.contentView!
  host.frame = CGRect(origin: .zero, size: DictationCapsuleController.livePillHostSize)
  host.layoutSubtreeIfNeeded()
  let eventHost = host.subviews.first!
  let start = NSPoint(x: host.bounds.midX, y: host.bounds.midY)
  let down = NSEvent.mouseEvent(
    with: .leftMouseDown,
    location: start,
    modifierFlags: [],
    timestamp: 0,
    windowNumber: 0,
    context: nil,
    eventNumber: 3,
    clickCount: 1,
    pressure: 0
  )!
  let smallDrag = NSEvent.mouseEvent(
    with: .leftMouseDragged,
    location: NSPoint(x: start.x + 3, y: start.y),
    modifierFlags: [],
    timestamp: 0,
    windowNumber: 0,
    context: nil,
    eventNumber: 4,
    clickCount: 1,
    pressure: 0
  )!
  let thresholdDrag = NSEvent.mouseEvent(
    with: .leftMouseDragged,
    location: NSPoint(x: start.x + 4, y: start.y),
    modifierFlags: [],
    timestamp: 0,
    windowNumber: 0,
    context: nil,
    eventNumber: 5,
    clickCount: 1,
    pressure: 0
  )!
  let up = NSEvent.mouseEvent(
    with: .leftMouseUp,
    location: NSPoint(x: start.x + 4, y: start.y),
    modifierFlags: [],
    timestamp: 0,
    windowNumber: 0,
    context: nil,
    eventNumber: 6,
    clickCount: 1,
    pressure: 0
  )!

  eventHost.mouseDown(with: down)
  eventHost.mouseDragged(with: smallDrag)
  #expect(!controller.presentationModel.showsDockIndicators)
  #expect(renderedView(with: "fleck-dock-indicators", in: host) == nil)
  eventHost.mouseDragged(with: thresholdDrag)
  #expect(controller.presentationModel.showsDockIndicators)
  for _ in 0..<5 { await Task.yield() }
  host.layoutSubtreeIfNeeded()
  guard let indicators = renderedView(with: "fleck-dock-indicators", in: host) else {
    Issue.record("Expected rendered dock indicators after the drag threshold")
    controller.dismiss()
    return
  }
  #expect(indicators.bounds.width > 0)
  #expect(indicators.bounds.height > 0)
  #expect(indicators.hitTest(NSPoint(x: indicators.bounds.midX, y: indicators.bounds.midY)) == nil)
  eventHost.mouseUp(with: up)
  #expect(!controller.presentationModel.showsDockIndicators)
  for _ in 0..<5 { await Task.yield() }
  host.layoutSubtreeIfNeeded()
  #expect(renderedView(with: "fleck-dock-indicators", in: host) == nil)
  controller.dismiss()
}

@Test @MainActor func DictationAccessibilityIdleHitTestMatchesRoundedShell() {
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel)
  controller.presentIdle(dock: .left, onOpenFleck: {}, onDockChanged: { _ in })
  let host = panel.contentView!
  host.frame = CGRect(origin: .zero, size: DictationCapsuleController.livePillHostSize)
  host.layoutSubtreeIfNeeded()

  #expect(controller.currentDock == .bottom)
  #expect(host.hitTest(NSPoint(x: host.bounds.midX, y: 4)) != nil)
  #expect(host.hitTest(NSPoint(x: host.bounds.midX, y: host.bounds.midY)) == nil)
  #expect(host.hitTest(NSPoint(x: host.bounds.minX, y: host.bounds.minY)) == nil)
  #expect(host.hitTest(NSPoint(x: host.bounds.maxX + 1, y: host.bounds.midY)) == nil)
  controller.dismiss()
}

@Test @MainActor func DictationAccessibilityNativeStandbyHitRegionRoutesOpenFleck() throws {
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel, automaticallyAdvancesLivePill: false)
  defer { controller.dismiss() }
  var openActions = 0
  var primaryClicks = 0
  controller.configureInteraction(
    onPrimaryClick: { primaryClicks += 1 },
    onStop: {}, onCancel: {}, onOpenFleck: {}, onOpenHistory: {},
    onOpenSettings: {}, onDismiss: {}, onRecovery: {}
  )
  controller.presentIdle(
    dock: .bottom,
    onOpenFleck: { openActions += 1 },
    onDockChanged: { _ in }
  )
  let host = try #require(panel.contentView)
  host.layoutSubtreeIfNeeded()
  #expect(host.bounds.size == DictationCapsuleController.livePillHostSize)
  #expect(!host.isFlipped)
  for point in [NSPoint(x: 90, y: 20), NSPoint(x: 30, y: 4), NSPoint(x: 150, y: 4)] {
    #expect(host.hitTest(point) == nil)
  }
  let center = NSPoint(x: 90, y: 4)
  let target = try #require(host.hitTest(center))
  #expect(target === host.subviews.first)
  let location = host.convert(center, to: nil)
  for (index, type) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
    let event = try #require(NSEvent.mouseEvent(
      with: type, location: location, modifierFlags: [], timestamp: 0,
      windowNumber: panel.windowNumber, context: nil, eventNumber: index,
      clickCount: 1, pressure: 0
    ))
    if type == .leftMouseDown { target.mouseDown(with: event) }
    else { target.mouseUp(with: event) }
  }
  #expect(openActions == 1)
  #expect(primaryClicks == 0)
}

@Test @MainActor func DictationAccessibilityNativeActiveHitRegionIncludesOnlyVisibleControls() throws {
  let controller = DictationCapsuleController(
    monotonicNow: { 10 }, automaticallyAdvancesLivePill: false
  )
  controller.setReduceMotionOverrideForTesting(false)
  defer { controller.dismiss() }
  let context = capsuleContext(.listening)
  controller.render(context, coordinatorEvent: DictationCoordinatorEvent(
    phase: .listening(mode: .smartCapture, engine: .standard),
    terminal: nil,
    context: DictationCoordinatorContext(
      sessionID: context.sessionID!, mode: .smartCapture, pipelineStage: .capture,
      cleanupOutcome: nil, failureStage: nil
    )
  ))
  let host = try #require(controller.panel.contentView)
  host.layoutSubtreeIfNeeded()
  #expect(controller.fleckPillModel.frame.expansion == 0)
  #expect(host.hitTest(NSPoint(x: 90, y: 23)) == nil)
  controller.fleckPillModel.tick(at: 11, displayedEnergy: 0)
  host.layoutSubtreeIfNeeded()
  #expect(controller.fleckPillModel.frame.expansion == 1)
  #expect(host.hitTest(NSPoint(x: 90, y: 23)) != nil)
  #expect(host.bounds.size == DictationCapsuleController.livePillHostSize)
  for point in [NSPoint(x: 90, y: 33), NSPoint(x: 15, y: 12), NSPoint(x: 165, y: 12)] {
    #expect(host.hitTest(point) == nil)
  }
  #expect(host.hitTest(NSPoint(x: 90, y: 16)) != nil)
  let cancel = try #require(renderedView(with: "fleck-rail-cancel", in: host))
  let cancelFrame = cancel.convert(cancel.bounds, to: host)
  #expect(host.hitTest(NSPoint(x: cancelFrame.midX, y: cancelFrame.midY)) == nil)
  controller.presentationModel.setListeningHover(true)
  host.layoutSubtreeIfNeeded()
  for identifier in ["fleck-rail-stop", "fleck-rail-cancel"] {
    let probe = try #require(renderedView(with: identifier, in: host))
    let frame = probe.convert(probe.bounds, to: host)
    #expect(host.hitTest(NSPoint(x: frame.midX, y: frame.midY)) != nil)
  }
  #expect(host.hitTest(NSPoint(x: 90, y: 33)) == nil)
  controller.presentationModel.setListeningHover(false)
  host.layoutSubtreeIfNeeded()
  #expect(host.hitTest(NSPoint(x: cancelFrame.midX, y: cancelFrame.midY)) == nil)
}

@Test @MainActor func DictationAccessibilityLegacyTerminalImmediatelyHidesNativeListeningPill() async throws {
  var sampleCount = 0
  var now = 10.0
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(
    panel: panel,
    monotonicNow: {
      sampleCount += 1
      now += 0.016
      return now
    }
  )
  controller.setReduceMotionOverrideForTesting(false)
  defer { controller.dismiss() }
  controller.presentIdle(dock: .bottom, onOpenFleck: {}, onDockChanged: { _ in })

  let sessionID = UUID()
  let listening = capsuleContext(.listening, sessionID: sessionID)
  controller.render(
    listening,
    coordinatorEvent: DictationCoordinatorEvent(
      phase: .listening(mode: .smartCapture, engine: .standard),
      terminal: nil,
      context: DictationCoordinatorContext(
        sessionID: sessionID,
        mode: .smartCapture,
        pipelineStage: .capture,
        cleanupOutcome: nil,
        failureStage: nil
      )
    )
  )
  now += 0.5
  controller.fleckPillModel.tick(at: now, displayedEnergy: 0)
  controller.updateAudioLevel(0.2)
  #expect(controller.fleckPillModel.isVisible)
  #expect(controller.fleckPillModel.frame.expansion == 1)
  #expect(controller.fleckPillModel.needsAnimation)
  let listeningSamples = sampleCount
  for _ in 0..<20 where sampleCount == listeningSamples {
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(sampleCount > listeningSamples)

  let host = try #require(panel.contentView)
  for _ in 0..<5 { await Task.yield() }
  host.layoutSubtreeIfNeeded()
  #expect(renderedView(with: "fleck-pill-canvas", in: host) != nil)
  var recoveryActions = 0
  let saved = capsuleContext(.saved(destination: "Inbox"), sessionID: sessionID)
  controller.render(saved, action: .undo) { recoveryActions += 1 }
  #expect(controller.fleckPillModel.isVisible)
  #expect(!panel.hasShadow)
  #expect(!panel.allowsActions)
  #expect(controller.currentContext.status == .idle)
  #expect(controller.presentationModel.action == nil)
  #expect(FleckRailAccessibility.actions(for: saved) == [.dismiss])

  for _ in 0..<5 { await Task.yield() }
  host.layoutSubtreeIfNeeded()
  #expect(renderedView(with: "fleck-pill-canvas", in: host) != nil)
  #expect(renderedView(with: "fleck-rail-recovery", in: host) == nil)
  #expect(renderedView(with: "fleck-compact-saved-text", in: host) == nil)
  let expectedSize = DictationCapsuleController.livePillHostSize
  try await Task.sleep(for: .milliseconds(400))
  host.layoutSubtreeIfNeeded()
  #expect(abs(panel.frame.width - expectedSize.width) < 0.5)
  #expect(abs(panel.frame.height - expectedSize.height) < 0.5)
  #expect(abs(host.bounds.width - expectedSize.width) < 0.5)
  #expect(abs(host.bounds.height - expectedSize.height) < 0.5)
  for probe in descendants(of: host) where probe.identifier?.rawValue.hasPrefix("fleck-") == true {
    let frame = probe.convert(probe.bounds, to: host)
    if frame.width > 0, frame.height > 0 { #expect(host.bounds.contains(frame)) }
  }

  let menu = try #require(host.menu)
  #expect(!menu.items.contains(where: { $0.title == "Undo" }))
  #expect(recoveryActions == 0)
  now += 0.5
  let animationClock = ContinuousClock()
  let animationDeadline = animationClock.now.advanced(by: .seconds(2))
  while controller.fleckPillModel.needsAnimation, animationClock.now < animationDeadline {
    try await Task.sleep(for: .milliseconds(16))
  }
  try #require(!controller.fleckPillModel.needsAnimation)
  let terminalSamples = sampleCount
  try await Task.sleep(for: .milliseconds(100))
  #expect(sampleCount == terminalSamples)
}

@Test @MainActor func DictationAccessibilityEventlessArmingImmediatelyHidesNativeProcessingPill() async throws {
  var sampleCount = 0
  var now = 10.0
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(
    panel: panel,
    monotonicNow: {
      sampleCount += 1
      now += 0.016
      return now
    }
  )
  controller.setReduceMotionOverrideForTesting(false)
  defer { controller.dismiss() }
  controller.presentIdle(dock: .bottom, onOpenFleck: {}, onDockChanged: { _ in })

  let sessionID = UUID()
  let processing = capsuleContext(
    .cleaning,
    sessionID: sessionID,
    stage: .polish,
    cleanup: .pending
  )
  controller.render(
    processing,
    coordinatorEvent: DictationCoordinatorEvent(
      phase: .cleaning,
      terminal: nil,
      context: DictationCoordinatorContext(
        sessionID: sessionID,
        mode: .smartCapture,
        pipelineStage: .polish,
        cleanupOutcome: .pending,
        failureStage: nil
      )
    )
  )
  #expect(controller.fleckPillModel.state == .processing)
  now += 0.5
  controller.fleckPillModel.tick(at: now, displayedEnergy: 0)
  #expect(controller.fleckPillModel.frame.expansion == 1)
  #expect(controller.fleckPillModel.needsAnimation)
  #expect(controller.fleckPillModel.schedule.sweepStart != nil)

  let host = try #require(panel.contentView)
  for _ in 0..<5 { await Task.yield() }
  host.layoutSubtreeIfNeeded()
  #expect(renderedView(with: "fleck-pill-canvas", in: host) != nil)
  let arming = capsuleContext(.arming, sessionID: sessionID)
  controller.render(arming)
  #expect(controller.fleckPillModel.state == .hidden)
  #expect(!controller.fleckPillModel.needsAnimation)
  #expect(panel.hasShadow)
  #expect(!panel.allowsActions)
  #expect(controller.presentationModel.action == nil)
  #expect(FleckRailAccessibility.actions(for: arming).isEmpty)

  for _ in 0..<5 { await Task.yield() }
  host.layoutSubtreeIfNeeded()
  #expect(renderedView(with: "fleck-pill-canvas", in: host) == nil)
  try await Task.sleep(for: .milliseconds(400))
  host.layoutSubtreeIfNeeded()
  #expect(panel.frame.size == DictationCapsuleController.startingSize)
  #expect(host.bounds.size == DictationCapsuleController.startingSize)
  for probe in descendants(of: host) where probe.identifier?.rawValue.hasPrefix("fleck-") == true {
    let frame = probe.convert(probe.bounds, to: host)
    if frame.width > 0, frame.height > 0 { #expect(host.bounds.contains(frame)) }
  }
  let armingSamples = sampleCount
  try await Task.sleep(for: .milliseconds(100))
  #expect(sampleCount == armingSamples)
}

@Test @MainActor func DictationAccessibilityListeningHasNoElapsedCounterOrOneSecondWakeup() async throws {
  @MainActor final class Clock {
    var now: TimeInterval = 10
    var sampledTimes: [TimeInterval] = []
    func sample() -> TimeInterval {
      sampledTimes.append(now)
      return now
    }
  }
  let clock = Clock()
  let controller = DictationCapsuleController(
    monotonicNow: { clock.sample() },
    automaticallyAdvancesLivePill: false
  )
  defer { controller.dismiss() }
  let context = capsuleContext(.listening)
  controller.render(context, coordinatorEvent: DictationCoordinatorEvent(
    phase: .listening(mode: .smartCapture, engine: .standard),
    terminal: nil,
    context: DictationCoordinatorContext(
      sessionID: context.sessionID!, mode: .smartCapture, pipelineStage: .capture,
      cleanupOutcome: nil, failureStage: nil
    )
  ))
  clock.now = 10.1
  controller.updateAudioLevel(0.25)
  controller.fleckPillModel.tick(at: clock.now, displayedEnergy: Double(
    controller.waveformModel.displayedEnergy(monotonicNow: clock.now)
  ))
  #expect(controller.fleckPillModel.frame.energy > 0)
  clock.now = 11
  controller.fleckPillModel.tick(at: clock.now, displayedEnergy: Double(
    controller.waveformModel.displayedEnergy(monotonicNow: clock.now)
  ))
  #expect(controller.fleckPillModel.frame.energy == 0)
  #expect(!controller.fleckPillModel.needsAnimation)
  let settledFrame = controller.fleckPillModel.frame
  let settledGeneration = controller.fleckPillModel.renderGeneration
  let host = try #require(controller.panel.contentView)
  host.layoutSubtreeIfNeeded()
  #expect(renderedView(with: "fleck-rail-timer", in: host) == nil)
  #expect(renderedView(with: "fleck-rail-elapsed", in: host) == nil)
  #expect(renderedView(with: "fleck-rail-stop", in: host) != nil)
  #expect(renderedView(with: "fleck-rail-cancel", in: host) != nil)
  #expect(controller.currentContext.status == .listening)
  #expect(FleckRailAccessibility.actions(for: controller.currentContext) == [.stop, .cancel])
  #expect(controller.fleckPillModel.frame == settledFrame)
  #expect(controller.fleckPillModel.renderGeneration == settledGeneration)
  #expect(!controller.fleckPillModel.needsAnimation)

  clock.sampledTimes.removeAll()
  try await Task.sleep(for: .milliseconds(1200))
  #expect(clock.sampledTimes.isEmpty)
  #expect(controller.fleckPillModel.frame == settledFrame)
  #expect(controller.fleckPillModel.renderGeneration == settledGeneration)

  controller.dismiss()
  clock.sampledTimes.removeAll()
  try await Task.sleep(for: .milliseconds(1200))
  #expect(clock.sampledTimes.isEmpty)
  controller.presentIdle(dock: .bottom, onOpenFleck: {}, onDockChanged: { _ in })
  clock.sampledTimes.removeAll()
  try await Task.sleep(for: .milliseconds(1200))
  #expect(clock.sampledTimes.isEmpty)
}

@Test @MainActor func DictationAccessibilityNormalMotionZeroCallbacksQuiesceNativePillAnimation() async throws {
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(
    panel: panel,
    monotonicNow: { ProcessInfo.processInfo.systemUptime },
    automaticallyAdvancesLivePill: true,
    reduceMotionProvider: { false },
    markLoader: { nil }
  )
  defer { controller.dismiss() }
  controller.presentIdle(dock: .bottom, onOpenFleck: {}, onDockChanged: { _ in })
  let sessionID = UUID()
  controller.render(
    capsuleContext(.listening, sessionID: sessionID),
    coordinatorEvent: DictationCoordinatorEvent(
      phase: .listening(mode: .smartCapture, engine: .standard),
      terminal: nil,
      context: DictationCoordinatorContext(
        sessionID: sessionID,
        mode: .smartCapture,
        pipelineStage: .capture,
        cleanupOutcome: nil,
        failureStage: nil
      )
    )
  )
  controller.updateAudioLevel(0.20)
  let energyDeadline = ProcessInfo.processInfo.systemUptime + 0.3
  while controller.fleckPillModel.frame.energy == 0,
    ProcessInfo.processInfo.systemUptime < energyDeadline
  {
    try await Task.sleep(for: .milliseconds(5))
    await Task.yield()
  }
  #expect(controller.fleckPillModel.frame.energy > 0)
  #expect(panel.isVisible)
  #expect(controller.fleckPillModel.state == .listening)
  #expect(controller.fleckPillModel.needsAnimation)
  let phaseDeadline = ProcessInfo.processInfo.systemUptime + 0.3
  while controller.fleckPillModel.frame.phase == 0,
    ProcessInfo.processInfo.systemUptime < phaseDeadline
  {
    try await Task.sleep(for: .milliseconds(5))
    await Task.yield()
  }
  #expect(controller.fleckPillModel.frame.phase > 0)

  for _ in 0..<25 {
    controller.updateAudioLevel(0)
    try await Task.sleep(for: .milliseconds(20))
  }

  #expect(controller.waveformModel.energy == 0)
  #expect(controller.waveformModel.displayedEnergy(
    monotonicNow: ProcessInfo.processInfo.systemUptime
  ) == 0)
  #expect(controller.fleckPillModel.frame.energy == 0)
  #expect(!controller.fleckPillModel.needsAnimation)
  let settledFrame = controller.fleckPillModel.frame
  let settledGeneration = controller.fleckPillModel.renderGeneration
  try await Task.sleep(for: .milliseconds(120))
  #expect(controller.fleckPillModel.frame == settledFrame)
  #expect(controller.fleckPillModel.renderGeneration == settledGeneration)
}

@Test @MainActor func DictationAccessibilityHostedButtonsConsumeTheirExactRegions() {
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel)
  var primaryClicks = 0
  var stopActions = 0
  var cancelActions = 0
  var dismissActions = 0
  var recoveryActions = 0
  controller.presentIdle(dock: .bottom, onOpenFleck: {}, onDockChanged: { _ in })
  controller.configureInteraction(
    onPrimaryClick: { primaryClicks += 1 },
    onStop: { stopActions += 1 },
    onCancel: { cancelActions += 1 },
    onOpenFleck: {},
    onOpenHistory: {},
    onOpenSettings: {},
    onDismiss: { dismissActions += 1 },
    onRecovery: { recoveryActions += 1 }
  )

  let listening = DictationCapsuleContext(
    status: .listening,
    sessionID: UUID(),
    trigger: .pointer,
    mode: .smartCapture,
    isHandsFree: true,
    pipelineStage: .capture
  )
  controller.render(listening)
  guard let host = panel.contentView else {
    Issue.record("Expected the persistent listening host")
    return
  }
  host.frame = CGRect(origin: .zero, size: DictationCapsuleController.listeningSize)
  host.layoutSubtreeIfNeeded()
  guard let eventHost = host.subviews.first else {
    Issue.record("Expected the event host")
    return
  }

  func click(identifier: String, eventNumber: Int) {
    guard let probe = renderedView(with: identifier, in: host) else {
      Issue.record("Expected rendered action probe \(identifier)")
      return
    }
    let frame = probe.convert(probe.bounds, to: eventHost)
    let point = NSPoint(x: frame.midX, y: frame.midY)
    #expect(probe.hitTest(NSPoint(x: probe.bounds.midX, y: probe.bounds.midY)) == nil)
    let down = NSEvent.mouseEvent(
      with: .leftMouseDown,
      location: point,
      modifierFlags: [],
      timestamp: 0,
      windowNumber: panel.windowNumber,
      context: nil,
      eventNumber: eventNumber,
      clickCount: 1,
      pressure: 0
    )!
    let up = NSEvent.mouseEvent(
      with: .leftMouseUp,
      location: point,
      modifierFlags: [],
      timestamp: 0,
      windowNumber: panel.windowNumber,
      context: nil,
      eventNumber: eventNumber + 1,
      clickCount: 1,
      pressure: 0
    )!
    eventHost.mouseDown(with: down)
    eventHost.mouseUp(with: up)
  }

  click(identifier: "fleck-rail-stop", eventNumber: 98)
  #expect(primaryClicks == 1)
  #expect(stopActions == 0)
  primaryClicks = 0
  controller.presentationModel.setListeningHover(true)
  host.layoutSubtreeIfNeeded()
  click(identifier: "fleck-rail-stop", eventNumber: 100)
  #expect(stopActions == 1)
  #expect(cancelActions == 0)
  #expect(primaryClicks == 0)

  controller.render(listening)
  controller.presentationModel.setListeningHover(true)
  host.layoutSubtreeIfNeeded()
  click(identifier: "fleck-rail-cancel", eventNumber: 102)
  #expect(stopActions == 1)
  #expect(cancelActions == 1)
  #expect(primaryClicks == 0)

  controller.render(.saved(destination: "Inbox"), action: .undo) {
    recoveryActions += 1
  }
  host.frame = CGRect(origin: .zero, size: DictationCapsuleController.livePillHostSize)
  host.layoutSubtreeIfNeeded()
  let menu = host.menu
  let undo = menu?.items.firstIndex(where: { $0.title == "Undo" })
  #expect(undo == nil)
  if let undo { menu?.performActionForItem(at: undo) }
  #expect(controller.currentContext.status == .idle)
  #expect(recoveryActions == 0)
  #expect(dismissActions == 0)
  #expect(primaryClicks == 0)
  controller.dismiss()
}

@Test @MainActor func DictationAccessibilityActionsAreConditionalByContext() {
  let idle = DictationCapsuleContext(
    status: .idle
  )
  let handsFreeListening = DictationCapsuleContext(
    status: .listening,
    mode: .smartCapture,
    isHandsFree: true
  )
  let holdListening = DictationCapsuleContext(
    status: .listening,
    trigger: .hold,
    mode: .smartCapture,
    isHandsFree: false
  )
  let processing = DictationCapsuleContext(
    status: .cleaning,
    mode: .smartCapture
  )
  let repairing = DictationCapsuleContext(
    status: .repairingModel,
    mode: .smartCapture
  )
  let saved = DictationCapsuleContext(
    status: .saved(destination: "Inbox"),
    mode: .smartCapture
  )
  let noSpeech = DictationCapsuleContext(status: .noSpeech)
  let failed = DictationCapsuleContext(status: .failed("save failed"))

  #expect(FleckRailAccessibility.actions(for: idle) == [.openFleck])
  #expect(FleckRailAccessibility.actions(for: handsFreeListening) == [.stop, .cancel])
  #expect(FleckRailAccessibility.actions(for: holdListening).isEmpty)
  #expect(FleckRailAccessibility.actions(for: processing).isEmpty)
  #expect(FleckRailAccessibility.actions(for: repairing).isEmpty)
  #expect(FleckRailAccessibility.actions(for: saved) == [.dismiss])
  #expect(FleckRailAccessibility.actions(for: noSpeech) == [.dismiss])
  #expect(FleckRailAccessibility.actions(for: failed) == [.dismiss])
}

@Test @MainActor func DictationAccessibilityDragRightClickRestoresDockedFrame() {
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel)
  var primaryClicks = 0
  var stopActions = 0
  var cancelActions = 0
  controller.presentIdle(dock: .bottom, onOpenFleck: {}, onDockChanged: { _ in })
  controller.configureInteraction(
    onPrimaryClick: { primaryClicks += 1 },
    onStop: { stopActions += 1 },
    onCancel: { cancelActions += 1 },
    onOpenFleck: {},
    onOpenHistory: {},
    onOpenSettings: {},
    onDismiss: {},
    onRecovery: {}
  )

  guard let host = panel.contentView, let eventHost = host.subviews.first else {
    Issue.record("Expected the persistent event host")
    return
  }
  host.frame = CGRect(origin: .zero, size: DictationCapsuleController.idleSize)
  host.layoutSubtreeIfNeeded()
  let originalFrame = panel.frame
  let start = NSPoint(x: host.bounds.midX, y: host.bounds.midY)
  let down = NSEvent.mouseEvent(
    with: .leftMouseDown,
    location: start,
    modifierFlags: [],
    timestamp: 0,
    windowNumber: panel.windowNumber,
    context: nil,
    eventNumber: 200,
    clickCount: 1,
    pressure: 0
  )!
  let thresholdDrag = NSEvent.mouseEvent(
    with: .leftMouseDragged,
    location: NSPoint(x: start.x + 4, y: start.y),
    modifierFlags: [],
    timestamp: 0,
    windowNumber: panel.windowNumber,
    context: nil,
    eventNumber: 201,
    clickCount: 1,
    pressure: 0
  )!
  let drag = NSEvent.mouseEvent(
    with: .leftMouseDragged,
    location: NSPoint(x: start.x + 12, y: start.y),
    modifierFlags: [],
    timestamp: 0,
    windowNumber: panel.windowNumber,
    context: nil,
    eventNumber: 202,
    clickCount: 1,
    pressure: 0
  )!
  let rightDown = NSEvent.mouseEvent(
    with: .rightMouseDown,
    location: NSPoint(x: start.x + 12, y: start.y),
    modifierFlags: [],
    timestamp: 0,
    windowNumber: panel.windowNumber,
    context: nil,
    eventNumber: 203,
    clickCount: 1,
    pressure: 0
  )!

  eventHost.mouseDown(with: down)
  eventHost.mouseDragged(with: thresholdDrag)
  eventHost.mouseDragged(with: drag)
  #expect(controller.presentationModel.showsDockIndicators)
  #expect(panel.frame != originalFrame)
  let menu = eventHost.menu
  let parentMenu = host.menu
  eventHost.menu = nil
  host.menu = nil
  eventHost.rightMouseDown(with: rightDown)
  eventHost.menu = menu
  host.menu = parentMenu

  let lateUp = NSEvent.mouseEvent(
    with: .leftMouseUp,
    location: NSPoint(x: start.x + 12, y: start.y),
    modifierFlags: [],
    timestamp: 0,
    windowNumber: panel.windowNumber,
    context: nil,
    eventNumber: 204,
    clickCount: 1,
    pressure: 0
  )!
  eventHost.mouseUp(with: lateUp)

  #expect(panel.frame == originalFrame)
  #expect(controller.currentDock == .bottom)
  #expect(!controller.presentationModel.showsDockIndicators)
  host.layoutSubtreeIfNeeded()
  #expect(renderedView(with: "fleck-dock-indicators", in: host) == nil)
  #expect(primaryClicks == 0)
  #expect(stopActions == 0)
  #expect(cancelActions == 0)
  controller.dismiss()
}

@Test func DictationAccessibilityFailureKindAdapterKeepsConciseCopyPure() {
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: DictationFailure.permissionDenied.localizedDescription,
      failureStage: .capture,
      permissionDenial: .microphone
    ) == .microphoneAccess
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: DictationFailure.permissionDenied.localizedDescription,
      failureStage: .capture,
      permissionDenial: .speechRecognition
    ) == .speechRecognitionAccess
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: DictationFailure.permissionDenied.localizedDescription,
      failureStage: .capture
    ) == .generic
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: "Any persistence detail",
      failureStage: .save
    ) == .save
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: "Checksum mismatch",
      failureStage: nil,
      isModelRepair: true
    ) == .modelRepair
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: "A technical detail",
      failureStage: .capture
    ) == .transcription
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: DictationFailure.unavailable.localizedDescription,
      failureStage: .capture
    ) == .speechUnavailable
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: DictationFailure.interrupted.localizedDescription,
      failureStage: .capture
    ) == .interrupted
  )
}

@Test func DictationAccessibilityPersonalDictionaryExposesSearchRowsTransfersAndPreviewActions()
  throws
{
  let pageSource = try vocabularyPageSource()

  for label in [
    "Add a new vocabulary word or phrase",
    "Search vocabulary",
    "Clear vocabulary search",
    "Import or export",
    "Copy \\(entry.preferredForm)",
    "Edit \\(entry.preferredForm)",
    "Delete \\(entry.preferredForm)",
    "Approve \\(suggestion.preferredForm)",
    "Dismiss \\(suggestion.preferredForm)",
    "Confirm dictionary import",
    "Cancel dictionary import",
  ] {
    #expect(pageSource.contains("accessibilityLabel(\"\(label)\")"))
  }
  #expect(pageSource.contains("label: \"Edit and approve \\(suggestion.preferredForm)\""))
  #expect(pageSource.contains("\"Export Vocabulary Backup…\", help:"))
  #expect(pageSource.contains("\"Export Visible Entries as CSV…\", help:"))
  #expect(pageSource.contains("\"Import Vocabulary…\", help:"))
  #expect(pageSource.contains(".accessibilityAddTraits(selected ? .isSelected : [])"))
  #expect(pageSource.contains("value.append(entry.isEnabled ? \"Enabled\" : \"Disabled\")"))
  #expect(pageSource.contains("Button(entry.isEnabled ? \"Disable\" : \"Enable\")"))
  #expect(pageSource.contains(".accessibilityLabel(title)"))
  #expect(pageSource.contains(".accessibilityHint(help)"))
  #expect(pageSource.contains("accessibilityHint(\"Asks for confirmation before deleting this entry\")"))
  #expect(pageSource.contains("accessibilityHint(\"Searches saved words and corrections\")"))
  #expect(!pageSource.contains(".searchable("))
  #expect(pageSource.contains(".accessibilityValue("))
  #expect(pageSource.contains(".accessibilityHint("))
  #expect(pageSource.contains(".focusable()"))
  #expect(pageSource.contains(".keyboardShortcut(.defaultAction)"))
  #expect(pageSource.contains("accessibilityImportLabel"))
}

@Test func DictationAccessibilityImportPreviewExposesStatusAndErrorInsideTheSheet() throws {
  let previewSource = try personalDictionaryImportPreviewSource()

  #expect(previewSource.contains("if let errorMessage = viewModel.errorMessage"))
  #expect(previewSource.contains("else if let statusMessage = viewModel.statusMessage"))
  #expect(previewSource.contains("accessibilityLabel(\"Dictionary import error\")"))
  #expect(previewSource.contains("accessibilityLabel(\"Dictionary import status\")"))
}

@Test func DictationAccessibilitySuggestionEditExposesStatusAndErrorInsideTheEditor() throws {
  let pageSource = try vocabularyPageSource()
  let start = try #require(
    pageSource.range(of: "private func editor<Details: View, Leading: View>(")
  )
  let end = try #require(pageSource.range(
    of: "private func editorField(",
    range: start.upperBound..<pageSource.endIndex
  ))
  let editSource = pageSource[start.lowerBound..<end.lowerBound]

  #expect(pageSource.contains("messageName: \"Suggestion edit\""))
  #expect(pageSource.contains("messageName: \"Word edit\""))
  #expect(editSource.contains("viewModel.errorMessage ?? viewModel.statusMessage"))
  #expect(editSource.contains(
    "accessibilityLabel(\"\\(messageName) \\(viewModel.errorMessage == nil ? \"status\" : \"error\")\")"
  ))
  #expect(editSource.contains(".accessibilityValue(message)"))
}

@Test func DictationAccessibilityImportPreviewRendersConflictsOutsideTheChangeBranch() throws {
  let previewLines = try personalDictionaryImportPreviewSource().split(
    separator: "\n",
    omittingEmptySubsequences: false
  )
  let changesCondition = try #require(previewLines.first {
    $0.contains("if viewModel.importPreviewRows.isEmpty")
  })
  let conflictsLoop = try #require(previewLines.first {
    $0.contains("ForEach(viewModel.importConflictRows)")
  })

  #expect(
    changesCondition.prefix { $0 == " " }.count
      == conflictsLoop.prefix { $0 == " " }.count
  )
}

private func personalDictionaryImportPreviewSource() throws -> String {
  let pageSource = try vocabularyPageSource()
  let start = try #require(pageSource.range(
    of: "private struct PersonalDictionaryImportPreviewSheet"
  ))
  let end = try #require(pageSource.range(
    of: "private struct PersonalDictionaryTransferDocument",
    range: start.upperBound..<pageSource.endIndex
  ))
  return String(pageSource[start.lowerBound..<end.lowerBound])
}

private func vocabularyPageSource() throws -> String {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  return try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/VocabularySettingsPage.swift"),
    encoding: .utf8
  )
}



@Test @MainActor func DictationAccessibilitySavedInputsClearControlsAndReturnToStandby() throws {
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel, markLoader: { nil })
  defer { controller.dismiss() }
  controller.presentIdle(dock: .bottom, onOpenFleck: {}, onDockChanged: { _ in })

  let chooser = DictationCapsuleChooser(
    ambiguity: .init(
      captureID: UUID(),
      choices: [
        .init(
          destination: .init(noteID: UUID(), title: "Projects"),
          contextHint: "Synthetic roadmap"
        )
      ]
    )
  )
  let statuses: [DictationCapsuleStatus] = [
    .saved(destination: "Inbox"),
    .savedWithoutCleanup(destination: "Inbox"),
  ]

  for status in statuses {
    let context = DictationCapsuleContext(
      status: status,
      sessionID: UUID(),
      mode: .smartCapture,
      pipelineStage: .save
    )
    let presentation = DictationCapsulePresentation(
      status: status,
      action: .undo,
      chooser: chooser,
      context: context
    )
    controller.render(context, action: .undo, chooser: chooser)

    #expect(DictationCapsuleController.size(for: status) == DictationCapsuleController.idleSize)
    #expect(presentation.visibleText == nil)
    #expect(presentation.voiceOverText == "Fleck dictation ready")
    #expect(presentation.visualMode == .idle)
    #expect(controller.currentContext.status == .idle)
    #expect(controller.presentationModel.context == controller.currentContext)
    #expect(controller.presentationModel.action == nil)
    #expect(controller.presentationModel.chooser == nil)
    #expect(controller.currentChooser == nil)
    #expect(!panel.allowsActions)
    #expect(controller.fleckPillModel.state == .standby)
    #expect(FleckRailAccessibility.actions(for: controller.currentContext) == [.openFleck])
    #expect(renderedActionButton(in: try #require(panel.contentView)) == nil)
  }
}
