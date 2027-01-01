#if os(macOS)
import AppKit
import Foundation
import Testing

@testable import FleckApp

@Test func PillErrorRoutedStatesUseTheApprovedCopy() {
  let approvedPillErrors: [(FleckErrorKind, String, String?)] = [
    (.microphone, "Microphone blocked", "Settings"),
    (.speechRecognition, "Speech access blocked", "Settings"),
    (.speechUnavailable, "Speech unavailable", "Try again"),
    (.noSpeech, "No speech heard", "Try again"),
    (.transcription, "Couldn’t transcribe", "Try again"),
    (.interrupted, "Dictation interrupted", "Try again"),
    (.insertion, "Couldn’t insert text", "Copy text"),
    (.save, "Couldn’t save", "Copy"),
  ]
  for (kind, message, action) in approvedPillErrors {
    #expect(kind.message == message)
    #expect(kind.actionTitle == action)
    #expect(!kind.accessibilityHint.isEmpty)
  }
  #expect(
    Set(approvedPillErrors.map { $0.0 }) == Set([
      FleckErrorKind.microphone, .speechRecognition, .speechUnavailable, .noSpeech,
      .transcription, .interrupted, .insertion, .save,
    ])
  )
}

@Test func PillFailureClassificationSeparatesUnavailableFromPermissionDenial() {
  let denied = DictationFailure.permissionDenied.localizedDescription
  let unavailable = DictationFailure.unavailable.localizedDescription

  #expect(
    DictationCapsuleFailureKind.resolve(
      message: unavailable,
      failureStage: .capture
    ) == .speechUnavailable
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: denied,
      failureStage: .capture,
      permissionDenial: .microphone
    ) == .microphoneAccess
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: denied,
      failureStage: .capture,
      permissionDenial: .speechRecognition
    ) == .speechRecognitionAccess
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: denied,
      failureStage: .capture,
      permissionDenial: .ambiguous
    ) == .generic
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: denied,
      failureStage: .capture
    ) == .generic
  )
}

@Test func PillFailureClassificationUnderstandsAppleRuntimeUnavailableStrings() {
  let runtimeMessages = [
    "Siri and Dictation are disabled.",
    "Speech recognition is not available right now.",
    "The operation couldn’t be completed. (kAFAssistantErrorDomain error 1101.)",
    "Standard — Apple Speech is unavailable because on-device English recognition is not installed or supported.",
  ]
  for message in runtimeMessages {
    #expect(
      DictationCapsuleFailureKind.resolve(
        message: message,
        failureStage: .capture
      ) == .speechUnavailable,
      "\(message) should route to speech unavailable"
    )
  }
}

@Test func PillFailureClassificationKeepsUnrelatedFailuresOutOfPermission() {
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: "The recording timed out.",
      failureStage: .capture
    ) == .transcription
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: DictationFailure.interrupted.localizedDescription,
      failureStage: .capture
    ) == .interrupted
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: "The audio device is busy.",
      failureStage: .save
    ) == .save
  )
  #expect(
    DictationCapsuleFailureKind.resolve(
      message: "Anything else.",
      failureStage: nil,
      isModelRepair: true
    ) == .modelRepair
  )
}

@Test func PillErrorRoutingMapsEveryTypedFailureToItsVisibleState() {
  func context(
    _ kind: DictationCapsuleFailureKind,
    stage: DictationPipelineStage? = .capture,
    provenance: DictationFailureProvenance? = nil
  ) -> DictationCapsuleContext {
    DictationCapsuleContext(
      status: .failed("Synthetic failure."),
      failureStage: stage,
      failureProvenance: provenance,
      failureKind: kind
    )
  }

  #expect(FleckErrorKind.resolve(context: context(.microphoneAccess), action: nil) == .microphone)
  #expect(
    FleckErrorKind.resolve(context: context(.speechRecognitionAccess), action: nil)
      == .speechRecognition
  )
  #expect(
    FleckErrorKind.resolve(context: context(.speechUnavailable), action: nil) == .speechUnavailable
  )
  #expect(FleckErrorKind.resolve(context: context(.interrupted), action: nil) == .interrupted)
  #expect(FleckErrorKind.resolve(context: context(.transcription), action: nil) == .transcription)
  #expect(
    FleckErrorKind.resolve(
      context: context(.save, stage: .save, provenance: .insertion),
      action: .copy
    ) == .insertion
  )
  #expect(
    FleckErrorKind.resolve(
      context: context(.save, stage: .save, provenance: .persistence),
      action: .copy
    ) == .save
  )
  #expect(
    FleckErrorKind.resolve(
      context: context(.generic, stage: .save, provenance: .insertion),
      action: .copy
    ) == .insertion
  )
  #expect(FleckErrorKind.resolve(context: context(.generic, stage: .capture), action: nil) == .transcription)
  #expect(FleckErrorKind.resolve(context: context(.generic, stage: .organize), action: nil) == .save)
  #expect(FleckErrorKind.resolve(context: context(.modelRepair, stage: .polish), action: nil) == nil)
  #expect(
    FleckErrorKind.resolve(
      context: DictationCapsuleContext(status: .noSpeech),
      action: nil
    ) == .noSpeech
  )
}

@Test @MainActor
func PillErrorCopyClosesOnlyWhenTheCopySucceeds() async throws {
  var now: TimeInterval = 10
  let controller = DictationCapsuleController(panel: DictationCapsulePanel(), monotonicNow: { now })
  defer { controller.dismiss() }
  controller.setReduceMotionOverrideForTesting(true)
  let errorModel = controller.errorPresentationModel
  var completions: [FleckErrorShellTarget] = []
  errorModel.onTransitionComplete = { completions.append($0) }
  let captureID = UUID()

  controller.render(
    DictationCapsuleContext(
      status: .failed("Unable to save dictation."),
      sessionID: captureID,
      failureStage: .save,
      failureProvenance: .persistence,
      failureKind: .save
    ),
    action: .copy
  )

  let initial = try #require(errorModel.presentation)
  #expect(initial.kind == .save)
  #expect(initial.message == "Couldn’t save")
  #expect(initial.actionTitle == "Copy")

  let failedToken = try #require(errorModel.beginAction())
  #expect(!errorModel.canBeginAction)
  #expect(errorModel.presentation?.actionTitle == "Copy")
  #expect(!errorModel.finishCopy(failedToken, succeeded: false))

  let afterFailure = try #require(errorModel.presentation)
  #expect(afterFailure.actionTitle == "Copy")
  #expect(afterFailure.message == "Couldn’t save")
  #expect(errorModel.canBeginAction)
  #expect(completions.isEmpty)

  let succeededToken = try #require(errorModel.beginAction())
  #expect(errorModel.finishCopy(succeededToken, succeeded: true))

  let afterSuccess = try #require(errorModel.presentation)
  #expect(afterSuccess.target == .standby)
  #expect(errorModel.activePresentation == nil)
  #expect(errorModel.presentation(forActionToken: succeededToken) == nil)
  #expect(!errorModel.canBeginAction)
  #expect(completions.isEmpty)
  now += DictationCapsuleMotion.reduceMotionCrossfade + 0.01
  for _ in 0..<32 where completions.isEmpty {
    try await Task.sleep(for: .milliseconds(16))
  }
  #expect(errorModel.presentation?.dismissal == 1)
  #expect(completions == [.standby])
}

@Test @MainActor
func PillErrorTransientLabelsAreNotUsedWhileAnActionIsPending() throws {
  let controller = DictationCapsuleController(panel: DictationCapsulePanel())
  let errorModel = controller.errorPresentationModel
  controller.render(
    DictationCapsuleContext(
      status: .failed("The recording timed out."),
      sessionID: UUID(),
      failureStage: .capture,
      failureKind: .transcription
    ),
    action: nil
  )

  let presentation = try #require(errorModel.presentation)
  #expect(presentation.kind == .transcription)
  #expect(presentation.actionTitle == "Try again")
  let token = try #require(errorModel.beginAction())
  #expect(errorModel.presentation?.actionTitle == "Try again")
  #expect(!errorModel.canBeginAction)
  errorModel.finishTransientAction(token)
  #expect(errorModel.canBeginAction)
  controller.dismiss()
}

@Test func PillCopyRecoveryIsOfferedOnlyWhenATranscriptSurvives() {
  let text = DictationErrorRecoveryAvailability(
    recoveryAction: .copy,
    copyableTranscript: "Keep this transcript"
  )
  #expect(text.canCopyTranscript)
  #expect(text.showsVisibleError(.save))
  #expect(text.showsVisibleError(.insertion))

  let durable = DictationErrorRecoveryAvailability(
    recoveryAction: .openHistory,
    copyableTranscript: "A transcript kept in History"
  )
  #expect(durable.textForCopy == "A transcript kept in History")
  #expect(durable.showsVisibleError(.save))
  #expect(durable.showsVisibleError(.insertion))

  let previousUndo = DictationErrorRecoveryAvailability(
    recoveryAction: .undo,
    copyableTranscript: "A different, failed capture"
  )
  #expect(previousUndo.textForCopy == "A different, failed capture")
  #expect(previousUndo.showsVisibleError(.save, failureStage: .save))

  let missingText = DictationErrorRecoveryAvailability(
    recoveryAction: .copy,
    copyableTranscript: "  "
  )
  #expect(!missingText.canCopyTranscript)
  #expect(!missingText.showsVisibleError(.save))
  #expect(!missingText.showsVisibleError(.insertion))

  let retry = DictationErrorRecoveryAvailability(
    recoveryAction: nil,
    copyableTranscript: nil
  )
  #expect(retry.showsVisibleError(.transcription))
  #expect(retry.showsVisibleError(.speechUnavailable))
  #expect(!retry.showsVisibleError(nil))
}

@Test func PillNoErrorPresentationIsBuiltWhenNoCopyCanBeOffered() {
  let context = DictationCapsuleContext(
    status: .failed("The dictation could not be saved."),
    sessionID: UUID(),
    failureStage: .save,
    failureProvenance: .persistence,
    failureKind: .save
  )
  let kind = FleckErrorKind.resolve(context: context, action: nil)
  #expect(kind == .save)
  let recovery = DictationErrorRecoveryAvailability(
    recoveryAction: .openHistory,
    copyableTranscript: nil,
    hasRecordingInHistory: true
  )
  #expect(!recovery.showsVisibleError(kind))
  #expect(!recovery.showsVisibleError(.transcription, failureStage: .capture))
  let inherited = DictationErrorRecoveryAvailability(recoveryAction: .openHistory, copyableTranscript: nil)
  #expect(inherited.showsVisibleError(.transcription, failureStage: .capture))
}
#endif
