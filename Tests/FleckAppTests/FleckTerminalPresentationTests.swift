#if os(macOS)
import Foundation
import Testing

@testable import FleckApp

private enum FleckTerminalReferenceSupport {
  static let url: URL? = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/terminal-reference-v4.1.json")

  static func load() throws -> FleckTerminalReferenceFixture {
    let url = try #require(url)
    return try JSONDecoder().decode(
      FleckTerminalReferenceFixture.self,
      from: Data(contentsOf: url)
    )
  }

  static func expectClose(
    _ actual: Double,
    _ expected: Double,
    tolerance: Double = 0.000001,
    sourceLocation: SourceLocation = #_sourceLocation
  ) {
    #expect(abs(actual - expected) <= tolerance, "\(actual) differs from \(expected)", sourceLocation: sourceLocation)
  }

  static func expectPath(
    _ actual: String,
    _ expected: String,
    sourceLocation: SourceLocation = #_sourceLocation
  ) {
    let actualTokens = actual.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    let expectedTokens = expected.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    #expect(
      actualTokens.filter { $0.first?.isLetter == true }
        == expectedTokens.filter { $0.first?.isLetter == true },
      "Path command sequences differ",
      sourceLocation: sourceLocation
    )
    let actualNumbers = actualTokens.compactMap(Double.init)
    let expectedNumbers = expectedTokens.compactMap(Double.init)
    #expect(actualNumbers.count == expectedNumbers.count, "Path numeric token counts differ", sourceLocation: sourceLocation)
    for (index, pair) in zip(actualNumbers, expectedNumbers).enumerated() {
      #expect(
        abs(pair.0 - pair.1) <= 0.0001,
        "Path value \(index): \(pair.0) differs from \(pair.1)",
        sourceLocation: sourceLocation
      )
    }
  }

  static func kind(_ name: String) -> FleckErrorKind? {
    switch name {
    case "noSpeech": .noSpeech
    case "usedOriginal": .usedOriginal
    case "repairing": .repairing
    case "microphone": .microphone
    case "dictation": .dictation
    case "insertion": .insertion
    default: nil
    }
  }

  static func phase(_ name: String) -> FleckErrorButtonPhase? {
    switch name {
    case "default", "standby": .default
    case "hover": .hover
    case "pressed": .pressed
    case "pending": .pending
    case "copied": .copied
    case "copyFailed": .copyFailed
    default: nil
    }
  }

  /// Frozen v4.1 snapshot copy. These strings are historical reference data; the
  /// canonical error kinds supply their own copy at runtime.
  static let historicalV41Messages: [String: String] = [
    "noSpeech": "No speech heard",
    "usedOriginal": "Used original text",
    "repairing": "Repairing model",
    "microphone": "Microphone access needed",
    "dictation": "Dictation failed",
    "insertion": "Couldn’t insert text",
  ]

  /// Frozen v4.1 phase-labelled action copy. Paper v6 chips keep a fixed label,
  /// so these phase labels no longer exist in the production presentation.
  static func historicalV41PhaseAction(
    for phase: FleckErrorButtonPhase,
    kind: String
  ) -> String? {
    switch phase {
    case .pending: kind == "insertion" ? "Copying…" : "Opening…"
    case .copied: "Copied"
    case .copyFailed: "Try again"
    default: nil
    }
  }
}

private struct FleckTerminalReferenceFixture: Decodable {
  let version: String
  let frames: [Frame]
  let geometry: [Geometry]
  let shimmer: [Shimmer]

  struct Frame: Decodable {
    let kind: String
    let phase: String
    let layout: Layout
    let message: String
    let action: String?
    let contour: String
  }

  struct Layout: Decodable {
    let width: Double
    let height: Double
    let visibleWidth: Double
    let visibleHeight: Double
    let baseline: Double
    let k: Double
    let artWidth: Double
    let extra: Double
    let pad: Double
    let message: Message
    let button: Button

    struct Message: Decodable {
      let x: Double
      let y: Double
      let fontSize: Double
      let anchor: String
    }

    struct Button: Decodable {
      let x: Double
      let y: Double
      let width: Double
      let height: Double
      let fontSize: Double
      let visual: Visual

      struct Visual: Decodable {
        let x: Double
        let y: Double
        let width: Double
        let height: Double
      }
    }
  }

  struct Geometry: Decodable {
    let contour: String
    let width: Double
    let height: Double
    let baseline: Double
    let q: Double
  }

  struct Shimmer: Decodable {
    let seconds: Double
    let glint: Double
    let opacity: Double
  }
}

/// Historical fixture check: `terminal-reference-v4.1.json` is a frozen snapshot of
/// the pre-paper-v6 terminal boards. It asserts the legacy kinds and the frozen
/// snapshot copy as reference data, not a production presentation route.
@Test @MainActor
func FleckTerminalNativeFramesMatchPaperReadableBoards() throws {
  let fixture = try FleckTerminalReferenceSupport.load()
  #expect(fixture.version == "4.1")
  #expect(fixture.frames.count == 26)
  #expect(fixture.geometry.count == 7)
  #expect(fixture.shimmer.count == 6)
  #expect(Set(fixture.frames.map(\.kind)) == [
    "noSpeech", "usedOriginal", "repairing", "microphone", "dictation", "insertion",
  ])

  let layout = FleckErrorLayout.approved
  FleckTerminalReferenceSupport.expectClose(layout.canvasWidth, 404)
  FleckTerminalReferenceSupport.expectClose(layout.canvasHeight, 62)
  FleckTerminalReferenceSupport.expectClose(layout.visibleHeight, 54)
  FleckTerminalReferenceSupport.expectClose(layout.buttonWidth, 78)
  FleckTerminalReferenceSupport.expectClose(layout.buttonHeight, 26)
  FleckTerminalReferenceSupport.expectClose(FleckErrorGeometry.messageSize, 13)
  FleckTerminalReferenceSupport.expectClose(FleckErrorGeometry.actionSize, 12)
  for frame in fixture.frames {
    let kind = try #require(FleckTerminalReferenceSupport.kind(frame.kind))
    let phase = try #require(FleckTerminalReferenceSupport.phase(frame.phase))
    let presentation = FleckErrorPresentation(
      kind: kind,
      sessionID: nil,
      phase: phase,
      dismissal: frame.phase == "standby" ? 1 : 0,
      target: .standby,
      sourceFrame: nil,
      messageOverride: nil,
      actionToken: nil
    )

    // Frozen v4.1 snapshot copy, kept as reference data.
    let frozenMessage = phase == .copyFailed
      ? "Couldn’t copy text"
      : FleckTerminalReferenceSupport.historicalV41Messages[frame.kind]
    #expect(frame.message == frozenMessage)
    if let frozenAction = FleckTerminalReferenceSupport.historicalV41PhaseAction(
      for: phase, kind: frame.kind
    ) {
      #expect(frame.action == frozenAction)
    } else {
      #expect(frame.action == kind.actionTitle)
    }

    // Current canonical copy for the same kind.
    #expect(presentation.message == kind.message)
    switch kind {
    case .dictation:
      // The pre-paper-v6 shell still swaps in a pending label for this legacy kind.
      #expect(presentation.actionTitle == (phase == .pending ? "Opening…" : "Try again"))
    default:
      #expect(presentation.actionTitle == kind.actionTitle)
    }
    #expect(presentation.hasTrailingContent == (frame.action != nil || kind == .repairing))

    let placement = presentation.placement(in: layout)
    let messageWidth = FleckErrorGeometry.messageWidth(
      presentation.message,
      weight: presentation.messageUsesMediumWeight ? .medium : .regular
    )
    if let trailingWidth = presentation.trailingWidth(in: layout) {
      let trailingCenterX = try #require(placement.trailingCenterX)
      if kind == .insertion, phase != .copyFailed {
        FleckTerminalReferenceSupport.expectClose(placement.messageCenterX, 155)
        FleckTerminalReferenceSupport.expectClose(trailingCenterX, 269)
      } else {
        let messageLeft = placement.messageCenterX - messageWidth / 2
        let trailingRight = trailingCenterX + trailingWidth / 2
        FleckTerminalReferenceSupport.expectClose((messageLeft + trailingRight) / 2, layout.canvasWidth / 2)
        FleckTerminalReferenceSupport.expectClose(
          trailingCenterX - trailingWidth / 2 - (placement.messageCenterX + messageWidth / 2),
          layout.contentGap
        )
      }
    } else {
      FleckTerminalReferenceSupport.expectClose(placement.messageCenterX, layout.canvasWidth / 2)
      #expect(placement.trailingCenterX == nil)
    }
  }

  let rest = FleckErrorGeometry.shell(dismissal: 0, target: .standby)
  FleckTerminalReferenceSupport.expectClose(rest.height, layout.visibleHeight)
  FleckTerminalReferenceSupport.expectClose(rest.width, layout.visibleWidth)
  FleckTerminalReferenceSupport.expectClose(rest.baseline, layout.baseline)
  let target = FleckErrorShellTarget.standby
  let terminal = FleckErrorGeometry.shell(dismissal: 1, target: target)
  FleckTerminalReferenceSupport.expectClose(terminal.width, target.width)
  FleckTerminalReferenceSupport.expectClose(terminal.height, target.height)
  var previous = rest
  for sample in fixture.geometry.sorted(by: { $0.q < $1.q }) {
    let shell = FleckErrorGeometry.shell(dismissal: sample.q, target: target)
    #expect(shell.width <= previous.width)
    #expect(shell.height <= previous.height)
    #expect(shell.width >= terminal.width)
    #expect(shell.height >= terminal.height)
    #expect(shell.contour.commands.count == rest.contour.commands.count)
    #expect(shell.fill.commands.last == .close)
    FleckTerminalReferenceSupport.expectClose(shell.baseline, layout.baseline)
    previous = shell
  }
}

@Test
func FleckTerminalRepairShimmerMatchesFrozenV41Fixture() throws {
  let fixture = try FleckTerminalReferenceSupport.load()
  for sample in fixture.shimmer {
    let actual = FleckErrorRepairMotion.sample(at: sample.seconds, reduceMotion: false)
    FleckTerminalReferenceSupport.expectClose(actual.glint, sample.glint)
    FleckTerminalReferenceSupport.expectClose(actual.opacity, sample.opacity)
  }
  #expect(FleckErrorRepairMotion.cycleDuration == 1.1)
  #expect(FleckErrorRepairMotion.travelDuration == 0.86)
  #expect(FleckErrorRepairMotion.sample(at: 0, reduceMotion: true)
    == FleckErrorRepairSample(glint: 0.61, opacity: 1))
}
#endif
