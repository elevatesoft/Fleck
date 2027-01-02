#if os(macOS)
  import AppKit
  import Foundation
  import FleckCore
  import Testing

  @testable import FleckApp

  private enum FleckErrorReferenceSupport {
    static let url: URL? = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Fixtures/error-v3-reference.json")

    static func load() throws -> Reference {
      let url = try #require(url)
      return try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url))
    }

    static func expectClose(
      _ actual: Double,
      _ expected: Double,
      tolerance: Double = 0.000001,
      sourceLocation: SourceLocation = #_sourceLocation
    ) {
      #expect(abs(actual - expected) <= tolerance, "\(actual) differs from \(expected)", sourceLocation: sourceLocation)
    }

    static func paperTextWidth(
      _ text: String,
      font: NSFont,
      tracking: Double
    ) -> Double {
      Double(NSAttributedString(
        string: text, attributes: [.font: font, .kern: tracking]
      ).size().width)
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
  }

  @MainActor
  private final class FleckErrorTestClock {
    var now = 0.0
  }

  private struct Reference: Decodable {
    let errors: [String: ErrorSurface]
    let style: Style
    let layouts: [String: Layout]
    let shellFrames: [ShellFrame]
    let buttonFeedback: [String: Feedback]

    struct ErrorSurface: Decodable {
      let message: String
      let action: String
    }

    struct Style: Decodable {
      let messageBaselineShift: Double
      let actionBaselineShift: Double
      let messageSize: Double
      let actionSize: Double
      let messageColor: String
      let actionColor: String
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

    struct ShellFrame: Decodable {
      let target: String
      let dismissal: Double
      let contour: String
      let width: Double
      let height: Double
      let baseline: Double
    }

    struct Feedback: Decodable {
      let fill: [Double]
      let rim: [Double]
      let reflection: Double
      let scale: Double
      let color: String
    }
  }

  @Test @MainActor
  func FleckErrorNativeGeometryMatchesPaperReadableBoard() {
    let layout = FleckErrorLayout.approved
    FleckErrorReferenceSupport.expectClose(layout.canvasWidth, 404)
    FleckErrorReferenceSupport.expectClose(layout.canvasHeight, 62)
    FleckErrorReferenceSupport.expectClose(layout.visibleWidth, 406.446)
    FleckErrorReferenceSupport.expectClose(layout.visibleHeight, 54)
    FleckErrorReferenceSupport.expectClose(layout.baseline, 61.5)
    FleckErrorReferenceSupport.expectClose(layout.topInset, 7.5)
    FleckErrorReferenceSupport.expectClose(layout.contentGap, 14)
    FleckErrorReferenceSupport.expectClose(layout.buttonWidth, 78)
    FleckErrorReferenceSupport.expectClose(layout.buttonHeight, 26)
    FleckErrorReferenceSupport.expectClose(layout.buttonFaceWidth, 78)
    FleckErrorReferenceSupport.expectClose(layout.buttonFaceHeight, 26)
    FleckErrorReferenceSupport.expectClose(layout.chooserWidth, 116)
    FleckErrorReferenceSupport.expectClose(layout.chooserHeight, 28)
    FleckErrorReferenceSupport.expectClose(layout.buttonY + layout.buttonHeight / 2, layout.messageTextCenterY)
    FleckErrorReferenceSupport.expectClose(layout.actionLabelCenterY, layout.buttonFaceHeight / 2)
    FleckErrorReferenceSupport.expectClose(FleckErrorGeometry.messageSize, 13)
    FleckErrorReferenceSupport.expectClose(FleckErrorGeometry.actionSize, 12)

    let shell = FleckErrorGeometry.shell(dismissal: 0, target: .standby)
    FleckErrorReferenceSupport.expectClose(shell.width, layout.visibleWidth)
    FleckErrorReferenceSupport.expectClose(shell.height, layout.visibleHeight)
    FleckErrorReferenceSupport.expectClose(shell.baseline, layout.baseline)
    var points: [FleckPillPoint] = []
    for command in shell.contour.commands {
      switch command {
      case .move(let point), .line(let point): points.append(point)
      case .cubic(_, _, let end): points.append(end)
      case .close: break
      }
    }
    FleckErrorReferenceSupport.expectClose(points.first?.x ?? 0, -1.223)
    FleckErrorReferenceSupport.expectClose(points.last?.x ?? 0, layout.canvasWidth + 1.223)
    FleckErrorReferenceSupport.expectClose(points[2].y, layout.topInset)
    FleckErrorReferenceSupport.expectClose(points[2].x, 128.263)
    FleckErrorReferenceSupport.expectClose(points[3].x, layout.canvasWidth - 128.263)
    FleckErrorReferenceSupport.expectClose(points.map(\.y).min() ?? 0, layout.topInset)
  }

  @Test @MainActor
  func FleckErrorButtonFeedbackMatchesPaperReadableBoard() throws {
    func channels(_ hex: UInt32) -> [Double] {
      [Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255]
    }
    let paper: [FleckErrorButtonPhase: (fill: UInt32, rim: UInt32, scale: Double, color: String)] = [
      .default: (0x141416, 0x242426, 1, "#ced0d1"),
      .copyFailed: (0x141416, 0x242426, 1, "#ced0d1"),
      .hover: (0x19191C, 0x313134, 1, "#ededee"),
      .focus: (0x19191C, 0x313134, 1, "#ededee"),
      .pressed: (0x1D1D20, 0x38383C, 76.0 / 78, "#e4e5e7"),
      .pending: (0x141416, 0x242426, 1, "#b6b7b9"),
      .copied: (0x171719, 0x2D2D30, 1, "#d8dadb"),
    ]
    for phase in FleckErrorButtonPhase.allCases {
      let expected = try #require(paper[phase])
      let actual = FleckErrorGeometry.buttonFeedback(for: phase)
      #expect(actual.fill == channels(expected.fill))
      #expect(actual.rim == channels(expected.rim))
      FleckErrorReferenceSupport.expectClose(actual.reflection, 0)
      FleckErrorReferenceSupport.expectClose(actual.scale, expected.scale)
      #expect(actual.colorHex.lowercased() == expected.color)
    }
    FleckErrorReferenceSupport.expectClose(FleckErrorGeometry.pressDuration, 0.07)
    #expect(FleckErrorActionStyle.pressAnimationDuration(reduceMotion: false) == 0.07)
    #expect(FleckErrorActionStyle.pressAnimationDuration(reduceMotion: true) == nil)
    FleckErrorReferenceSupport.expectClose(FleckErrorGeometry.buttonFillRimDuration, 0.09)
    FleckErrorReferenceSupport.expectClose(FleckErrorGeometry.buttonColorReflectionDuration, 0.11)
    FleckErrorReferenceSupport.expectClose(FleckErrorGeometry.labelFadeDuration, 0.12)
    for duration in [
      FleckErrorGeometry.pressDuration,
      FleckErrorGeometry.buttonFillRimDuration,
      FleckErrorGeometry.buttonColorReflectionDuration,
      FleckErrorGeometry.labelFadeDuration,
    ] {
      #expect(FleckErrorActionStyle.animationDuration(duration, reduceMotion: false) == duration)
      #expect(FleckErrorActionStyle.animationDuration(duration, reduceMotion: true) == nil)
    }
    FleckErrorReferenceSupport.expectClose(FleckErrorGeometry.copiedHoldDuration, 0.7)
    FleckErrorReferenceSupport.expectClose(FleckErrorGeometry.dismissalDuration, 0.33)
    FleckErrorReferenceSupport.expectClose(FleckErrorGeometry.retryMorphDuration, 0.32)
    FleckErrorReferenceSupport.expectClose(FleckErrorGeometry.contentExitDuration, 0.11)
  }

  @Test
  func FleckErrorButtonFeedbackInterpolatesFrozenEndpoints() {
    let start = FleckErrorGeometry.buttonFeedback(for: .copyFailed)
    let end = FleckErrorGeometry.buttonFeedback(for: .hover)
    let halfway = FleckErrorGeometry.interpolatedButtonFeedback(
      from: .copyFailed,
      to: .hover,
      progress: 0.5
    )

    #expect(FleckErrorGeometry.interpolatedButtonFeedback(
      from: .copyFailed,
      to: .hover,
      progress: 0
    ) == start)
    #expect(FleckErrorGeometry.interpolatedButtonFeedback(
      from: .copyFailed,
      to: .hover,
      progress: 1
    ) == end)
    for (actual, expected) in zip(halfway.fill, [22.5 / 255, 22.5 / 255, 25.0 / 255]) {
      FleckErrorReferenceSupport.expectClose(actual, expected)
    }
    for (actual, expected) in zip(halfway.rim, [42.5 / 255, 42.5 / 255, 45.0 / 255]) {
      FleckErrorReferenceSupport.expectClose(actual, expected)
    }
    FleckErrorReferenceSupport.expectClose(halfway.reflection, 0)
    FleckErrorReferenceSupport.expectClose(halfway.scale, 1)
    FleckErrorReferenceSupport.expectClose(halfway.color.red, 221.5 / 255)
    FleckErrorReferenceSupport.expectClose(halfway.color.green, 222.5 / 255)
    FleckErrorReferenceSupport.expectClose(halfway.color.blue, 223.5 / 255)
    #expect(halfway.colorHex == "#dedfe0")
  }

  @Test func FleckErrorSurfaceFramesKeepTheirVisibleShellOnTheDock() {
    let visible = CGRect(x: 12, y: 40, width: 1_440, height: 900)
    let layout = FleckErrorLayout.approved
    let bottom = DictationCapsuleController.errorSurfaceFrame(for: .bottom, in: visible)
    let normalPill = DictationCapsuleController.livePillFrame(in: visible)
    FleckErrorReferenceSupport.expectClose(bottom.minY, normalPill.minY)
    FleckErrorReferenceSupport.expectClose(bottom.midX, visible.midX)

    let left = DictationCapsuleController.errorSurfaceFrame(for: .left, in: visible)
    FleckErrorReferenceSupport.expectClose(
      left.minX + layout.artworkPadding,
      visible.minX + DictationCapsuleController.edgeInset
    )
    FleckErrorReferenceSupport.expectClose(
      left.minY + layout.visibleHeight / 2,
      visible.midY
    )

    let right = DictationCapsuleController.errorSurfaceFrame(for: .right, in: visible)
    FleckErrorReferenceSupport.expectClose(
      right.minX + layout.canvasWidth - layout.artworkPadding,
      visible.maxX - DictationCapsuleController.edgeInset
    )
    FleckErrorReferenceSupport.expectClose(
      right.minY + layout.visibleHeight / 2,
      visible.midY
    )
  }

  @Test func FleckErrorActionsPreserveFailureSemantics() throws {
    let fixture = try FleckErrorReferenceSupport.load()

    #expect(FleckErrorKind.microphone.actionTitle == "Settings")
    #expect(FleckErrorKind.speechRecognition.actionTitle == "Settings")
    #expect(FleckErrorKind.speechUnavailable.actionTitle == "Try again")
    #expect(FleckErrorKind.noSpeech.actionTitle == "Try again")
    #expect(FleckErrorKind.transcription.actionTitle == "Try again")
    #expect(FleckErrorKind.interrupted.actionTitle == "Try again")
    #expect(FleckErrorKind.insertion.actionTitle == "Copy text")
    #expect(FleckErrorKind.save.actionTitle == "Copy")
    let insertionReference = try #require(fixture.errors["insertion"])
    #expect(FleckErrorKind.insertion.message == insertionReference.message)
    #expect(FleckErrorKind.insertion.actionTitle == insertionReference.action)

    let microphone = DictationCapsuleContext(
      status: .failed("Permission is denied."),
      failureStage: .capture,
      failureKind: .microphoneAccess
    )
    #expect(FleckErrorKind.resolve(context: microphone, action: nil) == .microphone)
    #expect(FleckErrorKind.resolve(context: microphone, action: nil)?.message == "Microphone blocked")

    let unavailable = DictationCapsuleContext(
      status: .failed("On-device speech recognition is unavailable."),
      failureStage: .capture,
      failureKind: .speechUnavailable
    )
    let unavailableKind = FleckErrorKind.resolve(context: unavailable, action: nil)
    #expect(unavailableKind == .speechUnavailable)
    #expect(unavailableKind?.message == "Speech unavailable")
    #expect(unavailableKind?.actionTitle == "Try again")

    let capture = DictationCapsuleContext(status: .failed("Audio capture ended."), failureStage: .capture)
    #expect(FleckErrorKind.resolve(context: capture, action: nil) == .transcription)
    #expect(FleckErrorKind.resolve(context: capture, action: .copy)?.message == "Couldn’t transcribe")
    #expect(FleckErrorKind.resolve(
      context: DictationCapsuleContext(status: .noSpeech),
      action: nil
    )?.message == "No speech heard")
    #expect(FleckErrorKind.resolve(
      context: DictationCapsuleContext(
        status: .failed("Dictation was interrupted."),
        failureStage: .capture,
        failureKind: .interrupted
      ),
      action: nil
    )?.message == "Dictation interrupted")

    let insertion = DictationCapsuleContext(
      status: .failed("Unable to save dictation."),
      failureStage: .save,
      failureProvenance: .insertion,
      failureKind: .save
    )
    #expect(FleckErrorKind.resolve(context: insertion, action: .copy) == .insertion)
    #expect(FleckErrorKind.resolve(context: insertion, action: .copy)?.message == "Couldn’t insert text")
    #expect(FleckErrorKind.resolve(context: insertion, action: .openHistory) == .insertion)
    #expect(FleckErrorKind.resolve(context: insertion, action: nil) == .insertion)

    let persistence = DictationCapsuleContext(
      status: .failed("Unable to save dictation."),
      failureStage: .save,
      failureProvenance: .persistence,
      failureKind: .save
    )
    let save = FleckErrorKind.resolve(context: persistence, action: .copy)
    #expect(save == .save)
    #expect(save?.message == "Couldn’t save")
    #expect(save?.actionTitle == "Copy")

    let routing = DictationCapsuleContext(
      status: .failed("A routing result is not an insertion failure."),
      failureStage: .organize,
      failureKind: .generic
    )
    #expect(FleckErrorKind.resolve(context: routing, action: .copy)?.message == "Couldn’t save")
    let speechRecognitionContext = DictationCapsuleContext(
      status: .failed("Speech Recognition access is unavailable."),
      failureStage: .capture,
      failureKind: .speechRecognitionAccess
    )
    let speechRecognition = FleckErrorKind.resolve(context: speechRecognitionContext, action: nil)
    #expect(speechRecognition == .speechRecognition)
    #expect(speechRecognition?.message == "Speech access blocked")
    #expect(speechRecognition?.actionTitle == "Settings")
    let modelRepair = DictationCapsuleContext(
      status: .failed("The model could not be repaired."),
      failureStage: .polish,
      failureKind: .modelRepair
    )
    #expect(FleckErrorKind.resolve(context: modelRepair, action: nil) == nil)

    let routingFailure = DictationCapsuleContext(
      status: .routingFailure(status: "Needs attention", message: "Routing failed.")
    )
    #expect(FleckErrorKind.resolve(context: routingFailure, action: .copy) == nil)
    #expect(FleckErrorKind.resolve(context: routingFailure, action: .openDestination) == nil)
    #expect(FleckErrorKind.resolve(context: routingFailure, action: nil) == nil)

    #expect(FleckErrorKind.resolve(
      context: DictationCapsuleContext(status: .repairingModel),
      action: nil
    ) == nil)

    let usedOriginalFallback = DictationCapsuleContext(
      status: .savedWithoutCleanup(destination: "Inbox"),
      cleanupOutcome: .usedRaw,
      cleanupFallbackProvenance: .serviceFallback
    )
    #expect(FleckErrorKind.resolve(context: usedOriginalFallback, action: .copy) == nil)
  }

  @Test @MainActor func FleckErrorSaveRecoveryRequiresTypedFailureProvenance() {
    let saving = DictationCapsuleContext(
      status: .failed("Unable to save dictation."),
      failureStage: .save,
      failureKind: .save
    )
    #expect(FleckErrorKind.resolve(context: saving, action: .copy) == .save)

    let persistence = DictationCapsuleContext(
      status: .failed("Unable to save dictation."),
      failureStage: .save,
      failureProvenance: .persistence,
      failureKind: .save
    )
    #expect(FleckErrorKind.resolve(context: persistence, action: .copy) == .save)

    let panel = DictationCapsulePanel()
    let controller = DictationCapsuleController(panel: panel)
    controller.render(persistence, action: .copy)
    #expect(controller.errorPresentationModel.presentation?.message == "Couldn’t save")
    #expect(controller.errorPresentationModel.presentation?.actionTitle == "Copy")
    #expect(controller.presentationModel.action == .copy)
    controller.render(persistence, action: .openHistory)
    #expect(controller.errorPresentationModel.presentation?.message == "Couldn’t save")
    #expect(controller.errorPresentationModel.presentation?.actionTitle == "Copy")
    #expect(controller.presentationModel.action == .openHistory)
    controller.dismiss()

    let insertion = DictationCapsuleContext(
      status: .failed("Unable to insert dictated text."),
      failureStage: .save,
      failureProvenance: .insertion,
      failureKind: .save
    )
    let error = FleckErrorKind.resolve(context: insertion, action: .copy)
    #expect(error?.message == "Couldn’t insert text")
    #expect(error?.actionTitle == "Copy text")
    #expect(error?.accessibilityHint.contains("does not retry insertion") == true)
    #expect(
      FleckErrorKind.save.accessibilityHint.contains("does not retry saving") == true
    )
  }

  @Test @MainActor
  func FleckErrorPersistenceRecoveryUsesFixedTerminalSurface() {
    let persistence = DictationCapsuleContext(
      status: .failed("Unable to save dictation."),
      failureStage: .save,
      failureProvenance: .persistence,
      failureKind: .save
    )
    let controller = DictationCapsuleController(panel: DictationCapsulePanel())
    controller.render(persistence, action: .openHistory)

    #expect(controller.errorPresentationModel.presentation?.message == "Couldn’t save")
    #expect(controller.errorPresentationModel.presentation?.actionTitle == "Copy")
    #expect(controller.presentationModel.action == .openHistory)
    controller.dismiss()
  }

  @Test @MainActor
  func FleckErrorTerminalStatesUseFixedShellCopyAndRealActions() {
    let noSpeech = DictationCapsuleContext(status: .noSpeech)
    let transcription = DictationCapsuleContext(
      status: .failed("The recording timed out."),
      failureStage: .capture,
      failureKind: .transcription
    )
    let interrupted = DictationCapsuleContext(
      status: .failed("Dictation was interrupted."),
      failureStage: .capture,
      failureKind: .interrupted
    )
    let cases: [(
      DictationCapsuleContext,
      DictationCapsuleAction?,
      String,
      String?
    )] = [
      (noSpeech, nil, "No speech heard", "Try again"),
      (transcription, nil, "Couldn’t transcribe", "Try again"),
      (interrupted, nil, "Dictation interrupted", "Try again"),
    ]

    for (context, action, message, actionTitle) in cases {
      let controller = DictationCapsuleController(panel: DictationCapsulePanel())
      controller.render(context, action: action)

      #expect(controller.errorPresentationModel.presentation?.message == message)
      #expect(controller.errorPresentationModel.presentation?.actionTitle == actionTitle)
      #expect(controller.presentationModel.action == action)
      controller.dismiss()
    }

    let modelRepairFailure = DictationCapsuleContext(
      status: .failed("The model could not be repaired."),
      failureStage: .polish,
      failureKind: .modelRepair
    )
    #expect(FleckErrorKind.resolve(context: modelRepairFailure, action: .openHistory) == nil)
  }

  @Test @MainActor
  func FleckErrorFallbackRequiresAnExplicitUsableOriginalOutcome() {
    for cleanupOutcome: DictationCleanupOutcome? in [nil, .pending, .cleaned, .usedRaw] {
      let controller = DictationCapsuleController(panel: DictationCapsulePanel())
      controller.render(DictationCapsuleContext(
        status: .savedWithoutCleanup(destination: "Inbox"),
        cleanupOutcome: cleanupOutcome
      ))

      #expect(controller.errorPresentationModel.presentation == nil)
      controller.dismiss()
    }
  }

  @Test @MainActor
  func FleckErrorFallbackRequiresExplicitServiceFallbackProvenance() {
    let controller = DictationCapsuleController(panel: DictationCapsulePanel())
    controller.render(DictationCapsuleContext(
      status: .savedWithoutCleanup(destination: "Inbox"),
      cleanupOutcome: .usedRaw,
      cleanupFallbackProvenance: .serviceFallback
    ))

    #expect(controller.currentContext.status == .idle)
    #expect(controller.errorPresentationModel.presentation == nil)
    #expect(controller.panel.frame.size != DictationCapsuleController.errorSurfaceSize)
    controller.dismiss()
  }

  @Test @MainActor
  func FleckErrorFallbackKeepsVisibleRoutingChooserInRegularShell() throws {
    let captureID = UUID()
    let chooser = DictationCapsuleChooser(
      ambiguity: .init(
        captureID: captureID,
        choices: [
          .init(
            destination: .init(noteID: UUID(), title: "Projects"),
            contextHint: "Synthetic roadmap"
          ),
          .init(
            destination: .init(noteID: UUID(), title: "Personal"),
            contextHint: "Synthetic plans"
          ),
        ]
      )
    )
    let controller = DictationCapsuleController(panel: DictationCapsulePanel())
    controller.render(
      DictationCapsuleContext(
        status: .savedWithoutCleanup(destination: "Inbox"),
        sessionID: captureID,
        cleanupOutcome: .usedRaw,
        cleanupFallbackProvenance: .serviceFallback
      ),
      action: .undo,
      chooser: chooser
    )

    #expect(controller.errorPresentationModel.presentation == nil)
    #expect(controller.currentChooser == nil)
    #expect(controller.presentationModel.chooser == nil)
    #expect(!controller.panel.allowsActions)
    #expect(controller.currentContext.status == .idle)
    #expect(controller.panel.frame.size != DictationCapsuleController.errorSurfaceSize)
    let host = try #require(controller.panel.contentView)
    host.layoutSubtreeIfNeeded()
    let identifiers = fleckErrorDescendants(of: host).compactMap { $0.identifier?.rawValue }
    #expect(!identifiers.contains("fleck-rail-chooser"))
    #expect(!identifiers.contains("fleck-error-surface"))
    controller.dismiss()
  }

  @Test @MainActor
  func FleckErrorRoutingFailureClosesToIdleWithoutPillChooser() throws {
    let captureID = UUID()
    let chooser = DictationCapsuleChooser(
      ambiguity: .init(
        captureID: captureID,
        choices: []
      ),
      allowsKeepInInbox: false
    )
    let controller = DictationCapsuleController(panel: DictationCapsulePanel())
    controller.render(
      DictationCapsuleContext(
        status: .routingFailure(status: "Needs attention", message: "The destination did not save."),
        sessionID: captureID
      ),
      action: .openDestination,
      chooser: chooser
    )

    #expect(controller.errorPresentationModel.presentation == nil)
    #expect(!chooser.displaysMenu)
    #expect(controller.currentChooser == nil)
    #expect(controller.presentationModel.chooser == nil)
    #expect(controller.currentContext.sessionID == captureID)
    #expect(controller.currentContext.status == .idle)
    #expect(controller.presentationModel.action == nil)
    #expect(!controller.panel.allowsActions)
    #expect(controller.panel.frame.size != DictationCapsuleController.errorSurfaceSize)
    let host = try #require(controller.panel.contentView)
    host.layoutSubtreeIfNeeded()
    #expect(fleckErrorDescendants(of: host).allSatisfy {
      $0.identifier?.rawValue != "fleck-rail-chooser"
        && $0.identifier?.rawValue != "fleck-error-surface"
    })
    controller.dismiss()
  }

  @Test @MainActor
  func FleckErrorRepairAndRoutingFailuresCloseToIdle() {
    let captureID = UUID()
    let statuses: [DictationCapsuleStatus] = [
      .repairingModel,
      .routingFailure(status: "Needs attention", message: "The destination did not save."),
    ]
    for status in statuses {
      let context = DictationCapsuleContext(status: status, sessionID: captureID)
      #expect(FleckErrorKind.resolve(context: context, action: nil) == nil)
      #expect(FleckErrorKind.resolve(context: context, action: .openHistory) == nil)
      let controller = DictationCapsuleController(panel: DictationCapsulePanel())
      controller.render(context, action: .openHistory)
      #expect(controller.errorPresentationModel.presentation == nil)
      #expect(controller.currentContext.status == .idle)
      #expect(controller.currentContext.sessionID == captureID)
      #expect(controller.presentationModel.action == nil)
      #expect(!controller.panel.allowsActions)
      controller.dismiss()
    }
  }

  @Test @MainActor
  func FleckPillDoesNotExposeUndoOrRoutingChooser() {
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
    let controller = DictationCapsuleController(panel: DictationCapsulePanel())
    controller.render(
      .init(status: .saved(destination: "Inbox")),
      action: .undo,
      chooser: chooser
    )

    #expect(controller.currentContext.status == .idle)
    #expect(controller.presentationModel.action == nil)
    #expect(controller.currentChooser == nil)
    #expect(!controller.panel.allowsActions)
    #expect(controller.panel.frame.size == DictationCapsuleController.livePillHostSize)
    controller.dismiss()
  }

  @Test @MainActor
  func quietSavedRecoveryPreservesRouteSnapshotWithoutPillControls() throws {
    let captureID = UUID()
    let chooser = DictationCapsuleChooser(
      ambiguity: .init(
        captureID: captureID,
        choices: [
          .init(
            destination: .init(noteID: UUID(), title: "Projects"),
            contextHint: "Synthetic roadmap"
          )
        ]
      )
    )
    let context = DictationCapsuleContext(status: .idle, sessionID: captureID)
    let panel = DictationCapsulePanel()
    let controller = DictationCapsuleController(panel: panel)
    let presentation = DictationCapsulePresentation(
      status: .idle,
      action: .undo,
      chooser: chooser,
      context: context
    )
    let expectedSize = DictationCapsuleController.size(
      for: .idle,
      measuredWidth: presentation.measuredWidth,
      widthCeiling: presentation.widthCeiling
    )

    controller.render(context, action: .undo, chooser: chooser)

    #expect(controller.currentContext.status == .idle)
    #expect(presentation.visibleText == nil)
    #expect(presentation.widthCeiling == DictationCapsuleController.idleSize.width)
    #expect(expectedSize == DictationCapsuleController.idleSize)
    #expect(panel.frame.size == DictationCapsuleController.livePillHostSize)
    #expect(controller.currentContext == context)
    #expect(controller.currentChooser == nil)
    #expect(controller.presentationModel.chooser == nil)
    #expect(controller.presentationModel.action == nil)
    #expect(!controller.panel.allowsActions)
    #expect(controller.errorPresentationModel.presentation == nil)

    panel.orderOut(nil)
    let host = try #require(panel.contentView)
    host.layoutSubtreeIfNeeded()
    #expect(fleckErrorDescendants(of: host).allSatisfy {
      $0.identifier?.rawValue != "fleck-rail-recovery"
        && $0.identifier?.rawValue != "fleck-rail-chooser"
    })
    controller.dismiss()
  }

  @Test @MainActor
  func FleckErrorTerminalGeometryPreservesTheFixedShellAndCentersContent() throws {
    let layout = try #require(FleckErrorKind.microphone.paperLayout)
    #expect(layout.usesPaperV6)
    FleckErrorReferenceSupport.expectClose(layout.canvasHeight, 56)
    FleckErrorReferenceSupport.expectClose(layout.visibleHeight, 42)
    FleckErrorReferenceSupport.expectClose(layout.baseline, 56)
    FleckErrorReferenceSupport.expectClose(layout.topInset, 14)
    FleckErrorReferenceSupport.expectClose(
      layout.buttonY + layout.buttonHeight / 2,
      layout.messageTextCenterY
    )

    let shell = FleckErrorGeometry.shell(dismissal: 0, target: .standby, layout: layout)
    FleckErrorReferenceSupport.expectClose(shell.width, layout.visibleWidth)
    FleckErrorReferenceSupport.expectClose(shell.height, layout.visibleHeight)
    FleckErrorReferenceSupport.expectClose(shell.baseline, layout.baseline)
    var points: [FleckPillPoint] = []
    for command in shell.contour.commands {
      switch command {
      case .move(let point), .line(let point): points.append(point)
      case .cubic(_, _, let end): points.append(end)
      case .close: break
      }
    }
    FleckErrorReferenceSupport.expectClose(points.first?.x ?? 0, 6)
    FleckErrorReferenceSupport.expectClose(points.first?.y ?? 0, layout.baseline)
    FleckErrorReferenceSupport.expectClose(points.last?.x ?? 0, layout.canvasWidth - 6)
    let shoulderTops = points.filter { abs($0.y - layout.topInset) <= 0.000001 }
    #expect(shoulderTops.count == 2)
    FleckErrorReferenceSupport.expectClose(shoulderTops.first?.x ?? 0, 93.41)
    FleckErrorReferenceSupport.expectClose(shoulderTops.last?.x ?? 0, layout.canvasWidth - 93.41)

    let microphone = FleckErrorPresentationModel(monotonicNow: { 1 })
    microphone.reconcile(
      context: DictationCapsuleContext(
        status: .failed("Permission is denied."),
        failureStage: .capture,
        failureKind: .microphoneAccess
      ),
      action: nil,
      entryFrame: nil,
      animated: false,
      reduceMotion: false
    )
    let microphonePresentation = try #require(microphone.presentation)
    #expect(microphonePresentation.layout == layout)
    let messageWidth = FleckErrorReferenceSupport.paperTextWidth(
      microphonePresentation.message,
      font: FleckErrorGeometry.paperMessageFont,
      tracking: -0.14
    )
    let placement = layout.placement(
      messageWidth: messageWidth,
      trailingWidth: layout.buttonWidth
    )
    let trailingCenterX = try #require(placement.trailingCenterX)
    let messageLeft = placement.messageCenterX - messageWidth / 2
    let buttonRight = trailingCenterX + layout.buttonWidth / 2
    FleckErrorReferenceSupport.expectClose(
      (messageLeft + buttonRight) / 2,
      layout.canvasWidth / 2
    )
    FleckErrorReferenceSupport.expectClose(
      trailingCenterX - layout.buttonWidth / 2 - (messageLeft + messageWidth),
      layout.contentGap
    )

    let singleLine = layout.placement(messageWidth: messageWidth, trailingWidth: nil)
    FleckErrorReferenceSupport.expectClose(
      singleLine.messageCenterX,
      layout.canvasWidth / 2
    )
    #expect(singleLine.trailingCenterX == nil)
  }

  @Test @MainActor
  func FleckErrorPaperLayoutsMeasureTheirOwnMessageAndChip() throws {
    #expect(FleckErrorKind.paperCases.count == 8)
    let expectedPaperCases: Set<FleckErrorKind> = [
      .microphone, .speechRecognition, .speechUnavailable, .transcription,
      .noSpeech, .interrupted, .insertion, .save,
    ]
    #expect(Set(FleckErrorKind.paperCases) == expectedPaperCases)

    for kind in FleckErrorKind.paperCases {
      let layout = try #require(kind.paperLayout)
      let action = try #require(kind.actionTitle)
      #expect(layout.usesPaperV6)
      #expect(!layout.isRouting)
      let darkMessageWidth = FleckErrorReferenceSupport.paperTextWidth(
        kind.message,
        font: FleckErrorGeometry.paperMessageFont,
        tracking: -0.14
      )
      let lightMessageWidth = FleckErrorReferenceSupport.paperTextWidth(
        kind.message,
        font: FleckErrorGeometry.paperLightMessageFont,
        tracking: -0.14
      )
      let darkChipWidth = FleckErrorReferenceSupport.paperTextWidth(
        action,
        font: FleckErrorGeometry.paperActionFont,
        tracking: -0.13
      ) + 24.5
      let lightChipWidth = FleckErrorReferenceSupport.paperTextWidth(
        action,
        font: FleckErrorGeometry.paperLightActionFont,
        tracking: -0.13
      ) + 24
      FleckErrorReferenceSupport.expectClose(
        layout.canvasWidth,
        219 + max(darkMessageWidth, lightMessageWidth) + 12 + max(darkChipWidth, lightChipWidth)
      )
      FleckErrorReferenceSupport.expectClose(layout.buttonWidth, max(darkChipWidth, lightChipWidth))
      FleckErrorReferenceSupport.expectClose(layout.canvasHeight, 56)
      FleckErrorReferenceSupport.expectClose(layout.visibleWidth, layout.canvasWidth - 12)
      FleckErrorReferenceSupport.expectClose(layout.visibleHeight, 42)
      FleckErrorReferenceSupport.expectClose(layout.baseline, 56)
      FleckErrorReferenceSupport.expectClose(layout.topInset, 14)
      FleckErrorReferenceSupport.expectClose(layout.contentGap, 12)
      FleckErrorReferenceSupport.expectClose(layout.contentCenterY, 37)
      FleckErrorReferenceSupport.expectClose(layout.buttonY + layout.buttonHeight / 2, 37)
      FleckErrorReferenceSupport.expectClose(layout.buttonHeight, 24)

      let presentation = FleckErrorPresentation(
        kind: kind,
        sessionID: nil,
        phase: .default,
        dismissal: 0,
        target: .standby,
        sourceFrame: nil,
        messageOverride: nil,
        actionToken: nil
      )
      #expect(presentation.layout == layout)
      #expect(presentation.message == kind.message)
      #expect(presentation.actionTitle == kind.actionTitle)
    }

    let widths = Set(FleckErrorKind.paperCases.compactMap { $0.paperLayout?.canvasWidth })
    #expect(widths.count > 1)
  }

  @Test
  func FleckErrorRepairSignalMatchesFrozenShimmerAndReduceMotion() {
    for (seconds, glint, opacity) in [
      (0.0, 0.0, 0.0),
      (0.2, 0.23255814, 1.0),
      (0.5246, 0.61, 1.0),
      (0.8, 0.930232558, 0.790123457),
      (0.9, 1.0, 0.0),
      (1.1, 0.0, 0.0),
    ] {
      let sample = FleckErrorRepairMotion.sample(at: seconds, reduceMotion: false)
      FleckErrorReferenceSupport.expectClose(sample.glint, glint)
      FleckErrorReferenceSupport.expectClose(sample.opacity, opacity)
    }

    #expect(FleckErrorRepairMotion.sample(at: 0, reduceMotion: true)
      == FleckErrorRepairSample(glint: 0.61, opacity: 1))

    let transform = FleckErrorGeometry.repairProgressTransform()
    let layout = FleckErrorLayout.approved
    FleckErrorReferenceSupport.expectClose(Double(transform.a), 0.75)
    FleckErrorReferenceSupport.expectClose(Double(transform.d), 0.75)
    FleckErrorReferenceSupport.expectClose(
      Double(transform.tx + CGFloat(112 * 0.75)),
      layout.buttonX + layout.buttonWidth / 2
    )
    FleckErrorReferenceSupport.expectClose(
      Double(transform.ty + CGFloat(26.4 * 0.75)),
      layout.messageTextCenterY
    )
  }

  @Test func FleckErrorPendingLabelsNameTheirActualRecovery() {
    for kind in FleckErrorKind.paperCases {
      let presentation = FleckErrorPresentation(
        kind: kind,
        sessionID: nil,
        phase: .pending,
        dismissal: 0,
        target: .standby,
        sourceFrame: nil,
        messageOverride: nil,
        actionToken: 1
      )
      #expect(presentation.actionTitle == kind.actionTitle)
    }
    let legacyDictation = FleckErrorPresentation(
      kind: .dictation,
      sessionID: nil,
      phase: .pending,
      dismissal: 0,
      target: .standby,
      sourceFrame: nil,
      messageOverride: nil,
      actionToken: 1
    )
    #expect(legacyDictation.actionTitle == "Opening…")
    #expect(!FleckErrorKind.paperCases.contains(.dictation))
  }

  @Test @MainActor func FleckErrorPresentationInvalidatesActionsWhenSessionChanges() {
    let model = FleckErrorPresentationModel(monotonicNow: { 0 })
    let firstSession = UUID()
    model.reconcile(
      context: DictationCapsuleContext(
        status: .failed("Capture failed."),
        sessionID: firstSession,
        failureStage: .capture
      ),
      action: nil,
      entryFrame: nil,
      animated: false,
      reduceMotion: false
    )
    #expect(model.presentation?.kind == .transcription)
    let token = model.beginAction()
    #expect(model.presentation?.actionToken == token)
    #expect(!model.canBeginAction)

    let nextSession = UUID()
    model.reconcile(
      context: DictationCapsuleContext(
        status: .arming,
        sessionID: nextSession,
        pipelineStage: .capture
      ),
      action: nil,
      entryFrame: nil,
      animated: false,
      reduceMotion: true
    )
    #expect(model.presentation?.target == .activating)
    #expect(model.presentation?.sessionID == nextSession)
    #expect(model.presentation?.actionToken == nil)
    model.clear()
    #expect(model.presentation == nil)
  }

  @Test @MainActor func FleckErrorCopyFailureAndSuccessKeepTheirDistinctOutcomes() throws {
    let model = FleckErrorPresentationModel(monotonicNow: { 0 })
    let sessionID = UUID()
    let context = DictationCapsuleContext(
      status: .failed("Unable to insert dictated text."),
      sessionID: sessionID,
      failureStage: .save,
      failureProvenance: .insertion,
      failureKind: .save
    )
    model.reconcile(
      context: context,
      action: .copy,
      entryFrame: nil,
      animated: false,
      reduceMotion: false
    )
    #expect(model.presentation?.kind == .insertion)

    let failedToken = try #require(model.beginAction())
    model.finishCopy(failedToken, succeeded: false)
    #expect(model.presentation?.phase == .default)
    #expect(model.presentation?.message == "Couldn’t insert text")
    #expect(model.presentation?.actionTitle == "Copy text")
    #expect(model.canBeginAction)
    #expect(model.presentation?.actionToken == nil)

    let copiedToken = try #require(model.beginAction())
    #expect(!model.canBeginAction)
    model.finishCopy(copiedToken, succeeded: true)
    #expect(model.presentation?.target == .standby)
    #expect(!model.canBeginAction)
    #expect(model.presentation(forActionToken: copiedToken) == nil)
    #expect(model.presentation?.actionTitle == "Copy text")

    let nextSession = UUID()
    model.reconcile(
      context: DictationCapsuleContext(status: .arming, sessionID: nextSession),
      action: nil,
      entryFrame: nil,
      animated: false,
      reduceMotion: true
    )
    #expect(model.presentation?.target == .activating)
    #expect(model.presentation?.actionToken == nil)
  }

  @Test @MainActor
  func FleckErrorSaveCopyAcknowledgesBothPasteboardOutcomes() throws {
    let model = FleckErrorPresentationModel(monotonicNow: { 0 })
    let context = DictationCapsuleContext(
      status: .failed("Unable to save dictation."),
      sessionID: UUID(),
      failureStage: .save,
      failureProvenance: .persistence,
      failureKind: .save
    )
    model.reconcile(
      context: context,
      action: .copy,
      entryFrame: nil,
      animated: false,
      reduceMotion: false
    )
    #expect(model.presentation?.kind == .save)
    #expect(model.presentation?.actionTitle == "Copy")

    let failedToken = try #require(model.beginAction())
    #expect(model.presentation?.actionTitle == "Copy")
    model.finishCopy(failedToken, succeeded: false)
    #expect(model.presentation?.phase == .default)
    #expect(model.presentation?.message == "Couldn’t save")
    #expect(model.presentation?.actionTitle == "Copy")
    #expect(model.canBeginAction)

    let copiedToken = try #require(model.beginAction())
    model.finishCopy(copiedToken, succeeded: true)
    #expect(model.presentation?.target == .standby)
    model.clear()
    #expect(model.presentation == nil)
  }

  @Test @MainActor
  func FleckErrorCopyWritesToAnIsolatedPasteboard() {
    let pasteboard = NSPasteboard(name: .init("FleckCopyTest-\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    #expect(pasteboard.setString("previous", forType: .string))

    #expect(DictationRuntime.writeCopyText("copied text", to: pasteboard))
    #expect(pasteboard.string(forType: .string) == "copied text")
  }

  @Test @MainActor
  func FleckErrorDockChangeKeepsShadowSuppressedWhileErrorIsVisible() {
    let panel = DictationCapsulePanel()
    let controller = DictationCapsuleController(panel: panel)
    defer { controller.dismiss() }
    controller.render(DictationCapsuleContext(
      status: .failed("Capture failed."),
      sessionID: UUID(),
      failureStage: .capture
    ))
    panel.orderOut(nil)

    #expect(controller.errorPresentationModel.presentation != nil)
    #expect(!panel.hasShadow)
    controller.setDock(.left)
    #expect(controller.errorPresentationModel.presentation != nil)
    #expect(!panel.hasShadow)
  }

  @Test
  func FleckErrorMovingReflectionsFollowBrowserDismissalProgress() {
    let layout = FleckErrorLayout.approved
    for dismissal in [0.0, 0.5, 1.0] {
      let shell = FleckErrorGeometry.shell(dismissal: dismissal, target: .standby)
      let transform = FleckErrorGeometry.reflectionTransform(for: shell, layout: layout)
      let scaleX = shell.width / layout.visibleWidth
      let scaleY = shell.height / layout.visibleHeight
      let translateX = layout.artworkWidth / 2 * (1 - scaleX)
      let translateY = 40 * (1 - scaleY)

      FleckErrorReferenceSupport.expectClose(
        FleckErrorGeometry.reflectionOpacity(dismissal: dismissal),
        1 - dismissal
      )
      FleckErrorReferenceSupport.expectClose(transform.a, layout.scale * scaleX)
      FleckErrorReferenceSupport.expectClose(transform.d, layout.scale * layout.verticalFactor * scaleY)
      FleckErrorReferenceSupport.expectClose(
        transform.tx,
        layout.artworkPadding + layout.scale * translateX
      )
      FleckErrorReferenceSupport.expectClose(
        transform.ty,
        layout.topInset + layout.scale * layout.verticalFactor * translateY
      )
    }
  }

  @Test @MainActor func FleckErrorPresentationRejectsAStaleCopyCompletion() throws {
    let model = FleckErrorPresentationModel(monotonicNow: { 0 })
    func context(_ sessionID: UUID) -> DictationCapsuleContext {
      DictationCapsuleContext(
        status: .failed("Unable to insert dictated text."),
        sessionID: sessionID,
        failureStage: .save,
        failureProvenance: .insertion,
        failureKind: .save
      )
    }

    model.reconcile(
      context: context(UUID()),
      action: .copy,
      entryFrame: nil,
      animated: false,
      reduceMotion: false
    )
    let staleToken = try #require(model.beginAction())
    let nextSession = UUID()
    model.reconcile(
      context: context(nextSession),
      action: .copy,
      entryFrame: nil,
      animated: false,
      reduceMotion: false
    )
    let currentToken = try #require(model.beginAction())
    model.finishCopy(staleToken, succeeded: true)

    #expect(model.presentation(forActionToken: staleToken) == nil)
    #expect(model.presentation(forActionToken: currentToken) != nil)
    #expect(model.presentation?.sessionID == nextSession)
    #expect(!model.canBeginAction)
    #expect(model.presentation?.actionToken == currentToken)
    #expect(model.presentation?.message == "Couldn’t insert text")
  }

  @Test @MainActor
  func FleckErrorTimeoutMorphsToStandbyAndRetargetsWithoutReopeningActions() async throws {
    let clock = FleckErrorTestClock()
    let model = FleckErrorPresentationModel(monotonicNow: { clock.now })
    defer { model.clear() }
    model.reconcile(
      context: .init(status: .failed("Capture failed."), sessionID: UUID(), failureStage: .capture),
      action: nil, entryFrame: nil, animated: false, reduceMotion: false
    )
    model.returnToIdle(animated: true)
    #expect(model.presentation?.target == .standby)
    #expect(!model.canBeginAction)
    clock.now = FleckErrorGeometry.dismissalDuration / 2
    for _ in 0..<8 {
      if model.presentation?.dismissal != 0 { break }
      try await Task.sleep(for: .milliseconds(16))
    }
    let progress = try #require(model.presentation?.dismissal)
    #expect(abs(progress - 0.5) < 1e-6)
    model.reconcile(
      context: .init(status: .arming, sessionID: UUID(), pipelineStage: .capture),
      action: nil, entryFrame: nil, animated: true, reduceMotion: false
    )
    #expect(model.presentation?.target == .activating)
    #expect(model.presentation?.dismissal == progress)
    #expect(!model.canBeginAction)
    model.returnToIdle(animated: false)
    #expect(model.presentation == nil)
  }

  @Test @MainActor
  func FleckErrorCollapseSurvivesIdleRenderAndInterruptionsKeepItsProgress() async throws {
    let clock = FleckErrorTestClock()
    let model = FleckErrorPresentationModel(monotonicNow: { clock.now })
    defer { model.clear() }
    func failed(_ sessionID: UUID) -> DictationCapsuleContext {
      .init(status: .failed("Capture failed."), sessionID: sessionID, failureStage: .capture)
    }
    func reconcile(_ context: DictationCapsuleContext) {
      model.reconcile(
        context: context, action: nil, entryFrame: nil, animated: true, reduceMotion: false
      )
    }
    func advanceHalfway() async throws -> Double {
      clock.now += FleckPillLivePresentationModel.closeDuration / 2
      for _ in 0..<8 {
        if model.presentation?.dismissal != 0 { break }
        try await Task.sleep(for: .milliseconds(16))
      }
      return try #require(model.presentation?.dismissal)
    }

    reconcile(failed(UUID()))
    reconcile(.init(status: .idle))
    let progress = try await advanceHalfway()
    #expect(abs(progress - 0.5) < 1e-6)
    reconcile(.init(status: .idle))
    #expect(model.presentation?.dismissal == progress)
    #expect(!model.canBeginAction)

    let replacement = UUID()
    reconcile(failed(replacement))
    #expect(model.presentation?.sessionID == replacement)
    #expect(model.presentation?.dismissal == progress)
    #expect(model.presentation?.sourceFrame == nil)

    model.clear()
    reconcile(failed(UUID()))
    model.returnToIdle(animated: true)
    _ = try await advanceHalfway()
    let before = try #require(model.presentation)
    reconcile(.init(status: .arming, sessionID: UUID(), pipelineStage: .capture))
    let after = try #require(model.presentation)
    #expect(after.target == .activating)
    #expect(after.dismissal == before.dismissal)
    #expect(abs(after.shell.width - before.shell.width) < 1e-6)
    #expect(abs(after.shell.height - before.shell.height) < 1e-6)
    #expect(after.contentOpacity == before.contentOpacity)
    #expect(!model.canBeginAction)

    let pillFrame = FleckPillArtworkFrame(
      expansion: 0.3, energy: 0, phase: 0, activationMix: 0,
      processingMix: 0, signalOpacity: 0.1, glint: 0, glintOpacity: 0
    )
    model.reconcile(
      context: .init(status: .noSpeech, sessionID: UUID(), failureStage: .capture),
      action: nil, entryFrame: pillFrame, animated: true, reduceMotion: false
    )
    let failedRetry = try #require(model.presentation)
    #expect(failedRetry.kind == .noSpeech)
    #expect(failedRetry.sourceFrame == pillFrame)
    #expect(abs(failedRetry.shell.width - after.shell.width) < 1e-6)
    #expect(failedRetry.contentOpacity == 0)
  }

  @Test(arguments: [false, true], [false, true]) @MainActor
  func FleckErrorCrossKindReplacementStartsFromTheFrozenContour(
    wideFirst: Bool, sameTurn: Bool
  ) async throws {
    let clock = FleckErrorTestClock()
    let model = FleckErrorPresentationModel(monotonicNow: { clock.now })
    var settledCount = 0
    model.onReplacementSettled = { settledCount += 1 }
    defer { model.clear() }
    func reconcile(_ status: DictationCapsuleStatus) {
      model.reconcile(
        context: .init(status: status, sessionID: UUID(), failureStage: .capture),
        action: nil, entryFrame: nil, animated: true, reduceMotion: false
      )
    }
    func anchoredPoints(_ presentation: FleckErrorPresentation) -> [Double] {
      presentation.shell.contour.commands.flatMap { command -> [FleckPillPoint] in
        switch command {
        case .move(let point), .line(let point): [point]
        case .cubic(let first, let second, let end): [first, second, end]
        case .close: []
        }
      }.flatMap {
        [$0.x - presentation.layout.canvasWidth / 2, $0.y - presentation.layout.baseline]
      }
    }
    func wait(until condition: () -> Bool) async throws {
      for _ in 0..<32 where !condition() {
        try await Task.sleep(for: .milliseconds(16))
      }
      #expect(condition())
    }

    let statuses: [DictationCapsuleStatus] = [.noSpeech, .failed("Capture failed.")]
    reconcile(statuses[0])
    let firstWidth = try #require(model.presentation).layout.canvasWidth
    reconcile(statuses[1])
    let secondWidth = try #require(model.presentation).layout.canvasWidth
    try #require(firstWidth != secondWidth)
    let narrowIndex = firstWidth < secondWidth ? 0 : 1
    let old = statuses[wideFirst ? 1 - narrowIndex : narrowIndex]
    let new = statuses[wideFirst ? narrowIndex : 1 - narrowIndex]

    model.clear()
    reconcile(old)
    model.returnToIdle(animated: true)
    if !sameTurn {
      clock.now += FleckPillLivePresentationModel.closeDuration / 2
      try await wait { (model.presentation?.dismissal ?? 0) > 0 }
    }
    let before = try #require(model.presentation)
    reconcile(new)
    let after = try #require(model.presentation)
    #expect((before.dismissal == 0) == sameTurn)
    #expect(after.dismissal == before.dismissal)
    #expect(after.kind != before.kind)
    #expect(after.contentOpacity == 0)
    #expect(abs(after.shell.width - before.shell.width) < 1e-6)
    #expect(abs(after.shell.height - before.shell.height) < 1e-6)
    let oldPoints = anchoredPoints(before)
    let newPoints = anchoredPoints(after)
    #expect(oldPoints.count == newPoints.count)
    #expect(zip(oldPoints, newPoints).allSatisfy { abs($0 - $1) < 1e-6 })
    let containingCanvas = CGSize(
      width: max(before.layout.canvasWidth, after.layout.canvasWidth),
      height: max(before.layout.canvasHeight, after.layout.canvasHeight)
    )
    #expect(after.canvasSize == containingCanvas)

    clock.now += 0.12
    try await wait { (model.presentation?.origin?.progress ?? 0) > 0 }
    let midway = try #require(model.presentation)
    #expect(abs(midway.shell.width - (before.shell.width + after.layout.visibleWidth) / 2) < 1e-6)
    #expect(abs(midway.dismissal - before.dismissal / 2) < 1e-6)

    clock.now += 0.13
    try await wait { model.presentation?.origin == nil }
    let settled = try #require(model.presentation)
    #expect(settled.dismissal == 0)
    #expect(settled.canvasSize == settled.layout.canvasSize)
    #expect(settled.shell.width == settled.layout.visibleWidth)
    #expect(settled.shell.height == settled.layout.visibleHeight)
    #expect(settledCount == 1)
  }

  @Test @MainActor
  func FleckErrorReducedMotionReplacesAndCollapsesWithoutInterpolation() async throws {
    let clock = FleckErrorTestClock()
    let model = FleckErrorPresentationModel(monotonicNow: { clock.now })
    defer { model.clear() }
    var completions: [FleckErrorShellTarget] = []
    model.onTransitionComplete = { completions.append($0) }
    let standby = FleckPillArtworkFrame(
      expansion: 0, energy: 0, phase: 0, activationMix: 0,
      processingMix: 0, signalOpacity: 0, glint: 0, glintOpacity: 0
    )
    func reconcile(_ status: DictationCapsuleStatus) {
      model.reconcile(
        context: .init(status: status, sessionID: UUID(), failureStage: .capture),
        action: nil, entryFrame: standby, animated: true, reduceMotion: true
      )
    }
    func advance(_ time: Double, until condition: () -> Bool) async throws {
      clock.now = time
      for _ in 0..<32 where !condition() {
        try await Task.sleep(for: .milliseconds(16))
      }
      try #require(condition())
    }

    reconcile(.noSpeech)
    let opening = try #require(model.presentation)
    #expect(opening.fadeOnly)
    #expect(opening.reducedSample.showsDestination)
    #expect(opening.contentOpacity == 0)
    #expect(model.canBeginAction)
    try await advance(0.075) { model.presentation?.reducedSample.showsDestination == false }
    let entering = try #require(model.presentation)
    #expect(entering.shell == opening.shell)
    #expect(entering.contentOpacity > 0 && entering.contentOpacity < 1)
    try await advance(0.11) { model.presentation?.dismissal == 0 }
    reconcile(.idle)
    #expect(model.presentation?.dismissal == 0)
    #expect(model.activePresentation == nil)
    #expect(!model.canBeginAction)
    try await advance(0.135) { (model.presentation?.dismissal ?? 0) > 0 }
    let closing = try #require(model.presentation)
    #expect(closing.shell == opening.shell)
    #expect(closing.contentOpacity > 0 && closing.contentOpacity < 1)

    reconcile(.arming)
    let retry = try #require(model.presentation)
    #expect(retry.target == .activating)
    #expect(retry.shell.contour == closing.shell.contour)
    #expect(retry.contentOpacity == closing.contentOpacity)
    try await advance(0.24) { completions == [.activating] }
    #expect(completions == [.activating])

    model.clear()
    reconcile(.noSpeech)
    try await advance(0.35) { model.presentation?.dismissal == 0 }
    reconcile(.idle)
    try await advance(0.375) { (model.presentation?.dismissal ?? 0) > 0 }
    reconcile(.failed("Synthetic capture failure"))
    let replacement = try #require(model.presentation)
    #expect(replacement.dismissal == 0)
    #expect(replacement.origin == nil)
    #expect(replacement.canvasSize == replacement.layout.canvasSize)
    #expect(!model.isTransitioning)
  }

  @Test @MainActor
  func FleckErrorReducedMotionCrossfadesDirectAndInterruptedReplacements() throws {
    let panel = DictationCapsulePanel()
    let controller = DictationCapsuleController(
      panel: panel,
      monotonicNow: { 10 },
      automaticallyAdvancesLivePill: false,
      reduceMotionProvider: { true },
      markLoader: { nil }
    )
    defer { controller.dismiss() }
    let error = controller.errorPresentationModel
    let host = try #require(panel.contentView)

    func captureFailure(_ sessionID: UUID) -> DictationCapsuleContext {
      .init(status: .failed("Synthetic capture failure"), sessionID: sessionID, failureStage: .capture)
    }

    func checkReplacementFade(kind: FleckErrorKind, action: String) throws {
      let transition = try #require(host.layer?.animation(forKey: "transition") as? CATransition)
      #expect(transition.type == .fade)
      #expect(transition.duration == DictationCapsuleMotion.reduceMotionCrossfade)
      #expect(error.presentation?.kind == kind)
      #expect(error.presentation?.dismissal == 0)
      #expect(!error.isTransitioning)
      #expect(error.activePresentation?.actionTitle == action)
      #expect(error.canBeginAction)
    }

    let captureID = UUID()
    controller.render(captureFailure(captureID))
    host.layer?.removeAnimation(forKey: "transition")
    controller.render(
      .init(status: .failed("Synthetic save failure"), sessionID: captureID, failureStage: .save),
      action: .copy
    )
    try checkReplacementFade(kind: .save, action: "Copy")

    controller.render(captureFailure(captureID))
    let retryToken = try #require(error.beginAction())
    let retryID = UUID()
    controller.render(
      .init(status: .arming, sessionID: retryID, pipelineStage: .capture),
      coordinatorEvent: .init(
        phase: .arming,
        terminal: nil,
        context: .init(
          sessionID: retryID, mode: .smartCapture, pipelineStage: .capture,
          cleanupOutcome: nil, failureStage: nil
        )
      )
    )
    #expect(error.isTransitioning)
    #expect(error.activePresentation == nil)
    #expect(host.layer?.animation(forKey: "transition") == nil)
    controller.render(captureFailure(retryID))
    try checkReplacementFade(kind: .transcription, action: "Try again")
    #expect(error.presentation(forActionToken: retryToken) == nil)
  }

  @Test(arguments: [false, true]) @MainActor
  func FleckErrorInterruptedEntryKeepsVisibleArtwork(reduceMotion: Bool) async throws {
    let clock = FleckErrorTestClock()
    let model = FleckErrorPresentationModel(monotonicNow: { clock.now })
    defer { model.clear() }
    let live = FleckPillArtworkFrame(
      expansion: 1, energy: 0.3, phase: 0.4, activationMix: 0,
      processingMix: 0, signalOpacity: 1, glint: 0, glintOpacity: 0
    )
    model.reconcile(
      context: .init(status: .noSpeech), action: nil, entryFrame: live,
      animated: true, reduceMotion: reduceMotion
    )
    clock.now += reduceMotion ? 0.025 : 0.065
    for _ in 0..<32 where model.presentation?.dismissal == 1 {
      try await Task.sleep(for: .milliseconds(16))
    }
    let entering = try #require(model.presentation)
    try #require(entering.dismissal < 1)

    model.returnToIdle(animated: true, liveExpansion: live.expansion)
    let closing = try #require(model.presentation)
    #expect(model.activePresentation == nil)
    if reduceMotion {
      #expect(entering.reducedSample.showsDestination)
      #expect(closing.reducedOutgoingFrame == live)
      #expect(closing.reducedSample.opacity == entering.reducedSample.opacity)
      clock.now += 0.075
      for _ in 0..<32 where model.presentation?.reducedOutgoingFrame != nil {
        try await Task.sleep(for: .milliseconds(16))
      }
      #expect(model.presentation?.reducedOutgoingFrame == nil)
      #expect(model.presentation?.reducedSample.showsDestination == true)
    } else {
      let retainedSignal = try #require(closing.retainedSignalFrame)
      #expect(retainedSignal.phase == live.phase)
      #expect(retainedSignal.signalOpacity == live.signalOpacity * entering.signalOpacity)
      #expect(abs(closing.shell.width - entering.shell.width) < 1e-6)
      #expect(abs(closing.shell.height - entering.shell.height) < 1e-6)
      #expect(closing.signalOpacity == 0)
      clock.now += FleckErrorGeometry.dismissalDuration / 2
      for _ in 0..<32 where model.presentation?.retainedSignalFrame?.signalOpacity == retainedSignal.signalOpacity {
        try await Task.sleep(for: .milliseconds(16))
      }
      let fading = try #require(model.presentation?.retainedSignalFrame)
      #expect(fading.signalOpacity > 0 && fading.signalOpacity < retainedSignal.signalOpacity)
    }
  }

  @Test @MainActor
  func FleckSameErrorKeepsItsTextOpacityWhenRetryFailsDuringEntry() async throws {
    let clock = FleckErrorTestClock()
    let model = FleckErrorPresentationModel(monotonicNow: { clock.now })
    defer { model.clear() }
    let live = FleckPillArtworkFrame(
      expansion: 1, energy: 0.3, phase: 0.4, activationMix: 0,
      processingMix: 0, signalOpacity: 1, glint: 0, glintOpacity: 0
    )
    model.reconcile(
      context: .init(status: .noSpeech, sessionID: UUID()), action: nil, entryFrame: live,
      animated: true, reduceMotion: false
    )
    clock.now += 0.185
    for _ in 0..<32 where (model.presentation?.contentOpacity ?? 0) <= 0.5 {
      try await Task.sleep(for: .milliseconds(16))
    }
    let entering = try #require(model.presentation)
    let oldToken = try #require(model.beginAction())
    let retry = UUID()
    model.reconcile(
      context: .init(status: .arming, sessionID: retry), action: nil, entryFrame: nil,
      animated: true, reduceMotion: false
    )
    clock.now += 0.02
    for _ in 0..<32 where model.presentation?.dismissal == entering.dismissal {
      try await Task.sleep(for: .milliseconds(16))
    }
    let beforeFailure = try #require(model.presentation)
    try #require(beforeFailure.contentOpacity > 0.5)
    model.reconcile(
      context: .init(status: .noSpeech, sessionID: retry), action: nil, entryFrame: nil,
      animated: true, reduceMotion: false
    )
    let failed = try #require(model.presentation)
    #expect(failed.message == beforeFailure.message)
    #expect(failed.contentOpacity == beforeFailure.contentOpacity)
    #expect(model.canBeginAction)
    #expect(model.presentation(forActionToken: oldToken) == nil)
  }

  @Test(arguments: [false, true]) @MainActor
  func FleckInterruptedRetryKeepsBothVisibleWaves(fails: Bool) async throws {
    let clock = FleckErrorTestClock()
    let model = FleckErrorPresentationModel(monotonicNow: { clock.now })
    defer { model.clear() }
    let live = FleckPillArtworkFrame(
      expansion: 1, energy: 0.3, phase: 0.4, activationMix: 0,
      processingMix: 0, signalOpacity: 1, glint: 0, glintOpacity: 0
    )
    model.reconcile(
      context: .init(status: .noSpeech, sessionID: UUID()), action: nil, entryFrame: live,
      animated: true, reduceMotion: false
    )
    clock.now += 0.065
    for _ in 0..<32 where model.presentation?.dismissal == 1 {
      try await Task.sleep(for: .milliseconds(16))
    }
    let retry = UUID()
    model.reconcile(
      context: .init(status: .arming, sessionID: retry), action: nil, entryFrame: nil,
      animated: true, reduceMotion: false
    )
    clock.now += 0.25
    for _ in 0..<32 where (model.presentation?.signalOpacity ?? 0) < 0.5 {
      try await Task.sleep(for: .milliseconds(16))
    }
    let before = try #require(model.presentation)
    let retained = try #require(before.retainedSignalFrame)
    try #require(before.signalOpacity >= 0.5)
    if fails {
      model.reconcile(
        context: .init(status: .noSpeech, sessionID: retry), action: nil, entryFrame: live,
        animated: true, reduceMotion: false
      )
    } else {
      model.returnToIdle(animated: true, liveExpansion: live.expansion)
    }
    let after = try #require(model.presentation)
    #expect(after.signalOpacity == before.signalOpacity)
    #expect(after.retainedSignalFrame == retained)
    #expect(model.canBeginAction == fails)
  }

  @Test(arguments: FleckErrorKind.paperCases) @MainActor
  func FleckErrorContentFadesInsideTheSameMorphingShell(kind: FleckErrorKind) {
    let frame = FleckPillArtworkFrame(
      expansion: 0.35, energy: 0.3, phase: 0, activationMix: 0,
      processingMix: 0, signalOpacity: 0.6, glint: 0, glintOpacity: 0
    )
    var presentation = FleckErrorPresentation(
      kind: kind, sessionID: nil, phase: .default, dismissal: 1, target: .activating,
      sourceFrame: frame, messageOverride: nil, actionToken: nil
    )
    let source = FleckPillGeometry.shell(expansion: frame.expansion)
    #expect(presentation.shell.width == source.width)
    #expect(presentation.shell.height == source.height)
    #expect(presentation.contentOpacity == 0)
    #expect(presentation.signalOpacity == 1)

    presentation.dismissal = 0.24
    #expect(presentation.shell.width > source.width)
    #expect(presentation.shell.width < presentation.layout.visibleWidth)
    #expect(presentation.contentOpacity > 0 && presentation.contentOpacity < 1)
    #expect(presentation.signalOpacity > 0 && presentation.signalOpacity < 1)

    presentation.dismissal = 0
    #expect(presentation.contentOpacity == 1)
    #expect(presentation.signalOpacity == 0)
    #expect(presentation.shell.width == presentation.layout.visibleWidth)

    presentation.target = .standby
    presentation.sourceFrame = nil
    presentation.dismissal = 0.24
    #expect(presentation.shell.width < presentation.layout.visibleWidth)
    #expect(presentation.shell.width > FleckErrorShellTarget.standby.width)
    #expect(presentation.contentOpacity > 0 && presentation.contentOpacity < 1)
    presentation.dismissal = 1
    #expect(presentation.shell.width == FleckErrorShellTarget.standby.width)
    #expect(presentation.contentOpacity == 0)
  }

  @Test @MainActor
  func FleckErrorRetryMorphRetargetsAcrossReadinessEvents() async throws {
    let clock = FleckErrorTestClock()
    var completedTargets: [FleckErrorShellTarget] = []
    let model = FleckErrorPresentationModel(monotonicNow: { clock.now })
    model.onTransitionComplete = { completedTargets.append($0) }
    model.reconcile(
      context: DictationCapsuleContext(
        status: .failed("Capture failed."),
        sessionID: UUID(),
        failureStage: .capture
      ),
      action: nil,
      entryFrame: nil,
      animated: false,
      reduceMotion: false
    )

    let firstRetrySession = UUID()
    func context(_ status: DictationCapsuleStatus, sessionID: UUID) -> DictationCapsuleContext {
      DictationCapsuleContext(status: status, sessionID: sessionID, pipelineStage: .capture)
    }
    model.reconcile(
      context: context(.arming, sessionID: firstRetrySession),
      action: nil,
      entryFrame: nil,
      animated: true,
      reduceMotion: false
    )
    clock.now = 0.1
    for _ in 0..<8 {
      guard model.presentation?.dismissal == 0 else { break }
      try await Task.sleep(for: .milliseconds(16))
    }
    let firstProgress = try #require(model.presentation?.dismissal)
    #expect(firstProgress > 0)
    #expect(firstProgress < 1)
    #expect(abs(firstProgress - FleckPillGeometry.smooth(0.1 / 0.32)) < 0.05)

    model.reconcile(
      context: context(.arming, sessionID: firstRetrySession),
      action: nil,
      entryFrame: nil,
      animated: true,
      reduceMotion: false
    )
    #expect(model.presentation?.sessionID == firstRetrySession)
    #expect(model.presentation?.dismissal == firstProgress)

    model.reconcile(
      context: context(.listening, sessionID: firstRetrySession),
      action: nil,
      entryFrame: nil,
      animated: true,
      reduceMotion: false
    )
    #expect(model.presentation?.sessionID == firstRetrySession)
    #expect(model.presentation?.target == .activating)

    let interruptedRetrySession = UUID()
    let beforeRetarget = try #require(model.presentation?.dismissal)
    model.reconcile(
      context: context(.arming, sessionID: interruptedRetrySession),
      action: nil,
      entryFrame: nil,
      animated: true,
      reduceMotion: false
    )
    #expect(model.presentation?.sessionID == interruptedRetrySession)
    #expect(model.presentation?.target == .activating)
    #expect(model.presentation?.dismissal == beforeRetarget)

    model.reconcile(
      context: context(.arming, sessionID: interruptedRetrySession),
      action: nil,
      entryFrame: nil,
      animated: true,
      reduceMotion: false
    )
    #expect(model.presentation?.dismissal == beforeRetarget)
    model.reconcile(
      context: context(.listening, sessionID: interruptedRetrySession),
      action: nil,
      entryFrame: nil,
      animated: true,
      reduceMotion: false
    )
    #expect(model.presentation?.sessionID == interruptedRetrySession)

    clock.now = 0.5
    for _ in 0..<8 {
      guard model.presentation?.dismissal != 1 else { break }
      try await Task.sleep(for: .milliseconds(16))
    }
    #expect(model.presentation?.dismissal == 1)
    #expect(completedTargets == [.activating])
  }

  @Test @MainActor
  func FleckErrorRetryMorphStartsAfterExpandedErrorEntry() async throws {
    let clock = FleckErrorTestClock()
    var completedTargets: [FleckErrorShellTarget] = []
    let model = FleckErrorPresentationModel(monotonicNow: { clock.now })
    model.onTransitionComplete = { completedTargets.append($0) }
    let entryFrame = FleckPillArtworkFrame(
      expansion: 1,
      energy: 0,
      phase: 0,
      activationMix: 0,
      processingMix: 0,
      signalOpacity: 0,
      glint: 0,
      glintOpacity: 0
    )
    model.reconcile(
      context: DictationCapsuleContext(
        status: .failed("Capture failed."),
        sessionID: UUID(),
        failureStage: .capture
      ),
      action: nil,
      entryFrame: entryFrame,
      animated: true,
      reduceMotion: false
    )
    #expect(model.presentation?.target == .activating)
    #expect(model.presentation?.sourceFrame == entryFrame)

    clock.now = FleckErrorGeometry.dismissalDuration
    for _ in 0..<8 {
      guard model.presentation?.dismissal != 0 else { break }
      try await Task.sleep(for: .milliseconds(16))
    }
    #expect(model.presentation?.dismissal == 0)

    _ = try #require(model.beginAction())
    let retrySessionID = UUID()
    func context(_ status: DictationCapsuleStatus) -> DictationCapsuleContext {
      DictationCapsuleContext(status: status, sessionID: retrySessionID, pipelineStage: .capture)
    }
    model.reconcile(
      context: context(.arming),
      action: nil,
      entryFrame: nil,
      animated: true,
      reduceMotion: false
    )
    #expect(model.presentation?.phase == .default)
    #expect(model.presentation?.actionToken == nil)
    #expect(model.presentation?.sourceFrame == nil)

    clock.now = FleckErrorGeometry.dismissalDuration + 0.1
    for _ in 0..<8 {
      guard (model.presentation?.dismissal ?? 0) == 0 else { break }
      try await Task.sleep(for: .milliseconds(16))
    }
    let firstProgress = try #require(model.presentation?.dismissal)
    #expect(firstProgress > 0)
    #expect(firstProgress < 1)
    #expect(abs(firstProgress - FleckPillGeometry.smooth(
      0.1 / FleckErrorGeometry.retryMorphDuration
    )) < 0.05)

    model.reconcile(
      context: context(.arming),
      action: nil,
      entryFrame: nil,
      animated: true,
      reduceMotion: false
    )
    model.reconcile(
      context: context(.listening),
      action: nil,
      entryFrame: nil,
      animated: true,
      reduceMotion: false
    )
    #expect(model.presentation?.dismissal == firstProgress)

    clock.now = FleckErrorGeometry.dismissalDuration + 0.5
    for _ in 0..<8 {
      guard model.presentation?.dismissal != 1 else { break }
      try await Task.sleep(for: .milliseconds(16))
    }
    #expect(model.presentation?.dismissal == 1)
    #expect(completedTargets == [.activating])
  }

  @Test @MainActor
  func FleckErrorRetrySameKindFailureDuringExitKeepsReplacementActionable() async throws {
    @MainActor final class Clock {
      var now = 0.0
    }
    let clock = Clock()
    let panel = DictationCapsulePanel()
    let controller = DictationCapsuleController(
      panel: panel,
      monotonicNow: { clock.now },
      automaticallyAdvancesLivePill: false,
      reduceMotionProvider: { false },
      markLoader: { nil }
    )
    defer { controller.dismiss() }
    var completedTargets: [FleckErrorShellTarget] = []
    let onTransitionComplete = controller.errorPresentationModel.onTransitionComplete
    controller.errorPresentationModel.onTransitionComplete = { target in
      completedTargets.append(target)
      onTransitionComplete(target)
    }
    func capsuleContext(
      _ status: DictationCapsuleStatus,
      sessionID: UUID,
      failureStage: DictationPipelineStage? = nil
    ) -> DictationCapsuleContext {
      DictationCapsuleContext(
        status: status,
        sessionID: sessionID,
        mode: .smartCapture,
        pipelineStage: .capture,
        failureStage: failureStage
      )
    }
    func coordinatorContext(
      _ sessionID: UUID,
      failureStage: DictationPipelineStage? = nil
    ) -> DictationCoordinatorContext {
      DictationCoordinatorContext(
        sessionID: sessionID,
        mode: .smartCapture,
        pipelineStage: .capture,
        cleanupOutcome: nil,
        failureStage: failureStage
      )
    }

    let firstSessionID = UUID()
    controller.render(
      capsuleContext(
        .failed("Capture failed."),
        sessionID: firstSessionID,
        failureStage: .capture
      ),
      coordinatorEvent: DictationCoordinatorEvent(
        phase: .failed("Capture failed."),
        terminal: .failed("Capture failed."),
        context: coordinatorContext(firstSessionID, failureStage: .capture)
      )
    )
    #expect(controller.errorPresentationModel.presentation?.kind == .transcription)
    #expect(controller.errorPresentationModel.presentation?.sessionID == firstSessionID)
    #expect(controller.errorPresentationModel.presentation?.dismissal == 0)
    #expect(panel.isVisible)

    let retryToken = try #require(controller.errorPresentationModel.beginAction())
    #expect(controller.errorPresentationModel.presentation(forActionToken: retryToken) != nil)
    let retrySessionID = UUID()
    controller.render(
      capsuleContext(.arming, sessionID: retrySessionID),
      coordinatorEvent: DictationCoordinatorEvent(
        phase: .arming,
        terminal: nil,
        context: coordinatorContext(retrySessionID)
      )
    )
    #expect(controller.errorPresentationModel.presentation?.sessionID == retrySessionID)
    #expect(controller.errorPresentationModel.presentation?.target == .activating)
    #expect(controller.errorPresentationModel.presentation?.actionToken == nil)

    clock.now = 0.1
    for _ in 0..<8 {
      guard controller.errorPresentationModel.presentation?.dismissal == 0 else { break }
      try await Task.sleep(for: .milliseconds(16))
    }
    let exitProgress = try #require(controller.errorPresentationModel.presentation?.dismissal)
    #expect(exitProgress > 0)
    #expect(exitProgress < 1)

    controller.render(
      capsuleContext(
        .failed("Capture failed again."),
        sessionID: retrySessionID,
        failureStage: .capture
      ),
      coordinatorEvent: DictationCoordinatorEvent(
        phase: .failed("Capture failed again."),
        terminal: .failed("Capture failed again."),
        context: coordinatorContext(retrySessionID, failureStage: .capture)
      )
    )
    #expect(controller.errorPresentationModel.presentation?.kind == .transcription)
    #expect(controller.errorPresentationModel.presentation?.sessionID == retrySessionID)
    #expect(controller.errorPresentationModel.presentation?.target == .standby)
    #expect(controller.errorPresentationModel.presentation?.phase == .default)
    #expect(controller.errorPresentationModel.presentation?.dismissal == 0)
    #expect(controller.errorPresentationModel.presentation?.actionTitle == "Try again")

    clock.now = FleckErrorGeometry.retryMorphDuration + 0.1
    try await Task.sleep(for: .milliseconds(128))
    let replacement = try #require(controller.errorPresentationModel.presentation)
    #expect(replacement.sessionID == retrySessionID)
    #expect(replacement.kind == .transcription)
    #expect(replacement.contentOpacity == 1)
    #expect(replacement.actionTitle == "Try again")
    #expect(panel.isVisible)
    #expect(completedTargets.isEmpty)
    let replacementAction = try #require(controller.errorPresentationModel.beginAction())
    #expect(
      controller.errorPresentationModel.presentation(forActionToken: replacementAction)?.sessionID
        == retrySessionID
    )
  }

  @MainActor
  private func fleckErrorDescendants(of view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap(fleckErrorDescendants)
  }

  @Test @MainActor
  func FleckErrorRecoveryProbeIsBoundedAndDoesNotConsumeShellClicks() throws {
    let panel = DictationCapsulePanel()
    let controller = DictationCapsuleController(panel: panel)
    var recoveryTokens: [UInt64] = []
    controller.configureInteraction(
      onPrimaryClick: {}, onStop: {}, onCancel: {}, onOpenFleck: {},
      onOpenHistory: {}, onOpenSettings: {}, onDismiss: {}, onRecovery: {},
      onErrorRecovery: { recoveryTokens.append($0) }
    )
    let context = DictationCapsuleContext(
      status: .failed("Unable to insert dictated text."),
      sessionID: UUID(),
      failureStage: .save,
      failureProvenance: .insertion,
      failureKind: .save
    )
    controller.render(context, action: .copy)
    let layout = try #require(FleckErrorKind.insertion.paperLayout)
    let copyAttempt = try #require(controller.errorPresentationModel.beginAction())
    controller.errorPresentationModel.finishCopy(copyAttempt, succeeded: false)
    #expect(controller.errorPresentationModel.presentation?.phase == .default)
    #expect(controller.errorPresentationModel.canBeginAction)
    panel.orderOut(nil)
    let host = try #require(panel.contentView)
    host.layoutSubtreeIfNeeded()
    guard let probe = fleckErrorDescendants(of: host).first(where: {
      $0.identifier?.rawValue == "fleck-rail-recovery"
    }) else {
      Issue.record("Expected the recovery interaction probe")
      return
    }
    let probeFrame = probe.convert(probe.bounds, to: host)
    FleckErrorReferenceSupport.expectClose(Double(probeFrame.width), layout.buttonWidth, tolerance: 1)
    FleckErrorReferenceSupport.expectClose(Double(probeFrame.height), layout.buttonHeight, tolerance: 1)

    func hitTestHost(_ point: NSPoint) -> NSView? {
      host.hitTest(host.convert(point, to: host.superview))
    }
    let buttonCenter = NSPoint(x: probeFrame.midX, y: probeFrame.midY)
    let buttonTarget = try #require(hitTestHost(buttonCenter))
    #expect(buttonTarget === host.subviews.first)

    let shellOutsideButton = NSPoint(x: probeFrame.minX - 1, y: probeFrame.midY)
    #expect(hitTestHost(shellOutsideButton) != nil)
    #expect(hitTestHost(NSPoint(x: 1, y: host.bounds.midY)) == nil)

    func events(at hostPoint: NSPoint, eventNumber: Int) throws -> (NSView, NSEvent, NSEvent) {
      let target = try #require(hitTestHost(hostPoint))
      let localPoint = target.convert(hostPoint, from: host)
      let windowPoint = target.convert(localPoint, to: nil)
      let down = try #require(NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: windowPoint,
        modifierFlags: [],
        timestamp: 0,
        windowNumber: panel.windowNumber,
        context: nil,
        eventNumber: eventNumber,
        clickCount: 1,
        pressure: 0
      ))
      let up = try #require(NSEvent.mouseEvent(
        with: .leftMouseUp,
        location: windowPoint,
        modifierFlags: [],
        timestamp: 0,
        windowNumber: panel.windowNumber,
        context: nil,
        eventNumber: eventNumber + 1,
        clickCount: 1,
        pressure: 0
      ))
      return (target, down, up)
    }
    func click(at hostPoint: NSPoint, eventNumber: Int) throws {
      let (target, down, up) = try events(at: hostPoint, eventNumber: eventNumber)
      target.mouseDown(with: down)
      target.mouseUp(with: up)
    }
    try click(at: shellOutsideButton, eventNumber: 120)
    #expect(recoveryTokens.isEmpty)
    let (target, down, _) = try events(at: buttonCenter, eventNumber: 122)
    let (_, _, releaseOutside) = try events(at: shellOutsideButton, eventNumber: 124)
    target.mouseDown(with: down)
    #expect(controller.errorPresentationModel.isActionPressed)
    #expect(controller.errorPresentationModel.presentation?.phase == .default)
    target.mouseUp(with: releaseOutside)
    #expect(!controller.errorPresentationModel.isActionPressed)
    #expect(controller.errorPresentationModel.presentation?.phase == .default)
    #expect(recoveryTokens.isEmpty)

    let (retryTarget, retryDown, retryUp) = try events(at: buttonCenter, eventNumber: 126)
    retryTarget.mouseDown(with: retryDown)
    #expect(controller.errorPresentationModel.isActionPressed)
    retryTarget.mouseUp(with: retryUp)
    #expect(!controller.errorPresentationModel.isActionPressed)
    #expect(recoveryTokens.count == 1)
    #expect(recoveryTokens.first != nil)
    controller.dismiss()
  }
#endif
