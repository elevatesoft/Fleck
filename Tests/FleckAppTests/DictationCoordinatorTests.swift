@preconcurrency import AVFAudio
import AppKit
import Foundation
import FleckCore
import Testing

@testable import FleckApp

private func processingResult(
  _ text: String,
  measurements: DictationRuntimeMeasurements = .empty
) -> DictationProcessingResult {
  .init(
    rawTranscript: text,
    dictionaryBaseline: text,
    cleanedTranscript: text,
    insertedText: text,
    cleanupOutcome: .cleaned,
    measurements: measurements
  )
}

private func processingResult(
  _ result: DictationProcessingResult,
  pinnedTo context: LocalWritingCaptureContext?
) -> DictationProcessingResult {
  guard result.captureContext == nil, let context else { return result }
  return .init(
    rawTranscript: result.rawTranscript,
    dictionaryBaseline: result.dictionaryBaseline,
    cleanedTranscript: result.cleanedTranscript,
    insertedText: result.insertedText,
    cleanupOutcome: result.cleanupOutcome,
    measurements: result.measurements,
    captureContext: context,
    recognitionContextAcknowledgement: .unsupported(context),
    protectedDictionaryForms: result.protectedDictionaryForms,
    appliedDictionaryEntryIDs: result.appliedDictionaryEntryIDs,
    vocabularySwaps: result.vocabularySwaps,
    vocabularyUnavailable: result.vocabularyUnavailable
  )
}

private func coordinatorDictionaryContext(
  captureID: UUID,
  generation: UInt64,
  engine: DictationSpeechEngine = .standard
) throws -> LocalWritingCaptureContext {
  let entry = PersonalDictionaryEntry(
    preferredForm: "FleckApp",
    aliases: ["fleck app"]
  )
  let snapshot = PersonalDictionarySnapshotV2(revision: 21, entries: [entry])
  return try LocalWritingCaptureContext(
    captureID: captureID,
    generation: generation,
    localeIdentifier: "en-US",
    speechEngine: engine,
    snapshot: snapshot,
    compiledDictionary: CompiledPersonalDictionary.compile(snapshot)
  )
}

@MainActor
private final class DictionaryContextBox {
  var value: LocalWritingCaptureContext?
}

@Test @MainActor
func captureFirstAcceptedHoldRetainsSpeechReceivedBeforeThreshold() async throws {
  let threshold = Gate()
  let provisional = CompletionProbe()
  let processing = ProcessingProbe(
    result: processingResult("Captured from key-down")
  )
  let fixture = try Fixture(
    processing: processing,
    onFocusedProvisionalUpdate: { Task { await provisional.complete() } },
    holdSleeper: { _ in await threshold.wait() }
  )
  let press = ContinuousClock().now
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    physicalGesture: .init(pressedAt: press)
  ))
  for _ in 0..<100 where processing.beginCount == 0 { await Task.yield() }

  #expect(processing.beginCount == 1)
  #expect(fixture.coordinator.phase == .arming)
  await processing.emit(.init(
    generation: 1,
    stableText: "Captured ",
    provisionalTail: "from key-down"
  ))
  #expect(fixture.editor.provisionalTexts.isEmpty)

  await threshold.openGate()
  #expect(await waitForCompletion(provisional, timeout: .seconds(1)))
  let release = press.advanced(by: .milliseconds(200))
  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )

  #expect(fixture.editor.provisionalTexts == ["Captured from key-down"])
  #expect(fixture.editor.committedTexts == ["Captured from key-down"])
}

@Test @MainActor
func captureFirstShortTapDrainsSourceWithoutPublishing() async throws {
  let threshold = Gate()
  let drained = CompletionProbe()
  let processing = ProcessingProbe(
    result: processingResult("must not publish"),
    onSessionDrain: { Task { await drained.complete() } }
  )
  let fixture = try Fixture(
    processing: processing,
    holdSleeper: { _ in await threshold.wait() }
  )
  let press = ContinuousClock().now
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    physicalGesture: .init(pressedAt: press)
  ))
  for _ in 0..<100 where processing.beginCount == 0 { await Task.yield() }
  await processing.emit(.init(generation: 1, stableText: "", provisionalTail: "early"))

  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(
      pressedAt: press,
      releasedAt: press.advanced(by: .milliseconds(179))
    )
  )

  #expect(await waitForCompletion(drained, timeout: .seconds(1)))
  #expect(fixture.editor.provisionalTexts.isEmpty)
  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
  #expect(fixture.coordinator.phase == .idle)
}

@Test @MainActor
func captureFirstReleaseRacingThresholdHasOneOutcome() async throws {
  let threshold = Gate()
  let processing = ProcessingProbe(result: processingResult("Boundary"))
  let fixture = try Fixture(
    processing: processing,
    holdSleeper: { _ in await threshold.wait() }
  )
  let press = ContinuousClock().now
  let release = press.advanced(by: .milliseconds(180))
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    physicalGesture: .init(pressedAt: press)
  ))
  for _ in 0..<100 where processing.beginCount == 0 { await Task.yield() }

  async let thresholdRelease: Void = threshold.openGate()
  async let physicalRelease: Void = fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )
  _ = await (thresholdRelease, physicalRelease)

  #expect(processing.stopOrigins == [.physicalRelease(release)])
  #expect(fixture.editor.committedTexts == ["Boundary"])
  #expect(fixture.saver.savedTexts.isEmpty)
}

@Test @MainActor
func captureFirstShortReleaseWinsAfterThresholdTaskQueues() async throws {
  let threshold = Gate()
  let processing = ProcessingProbe(result: processingResult("must discard"))
  let fixture = try Fixture(
    processing: processing,
    holdSleeper: { _ in await threshold.wait() }
  )
  let press = ContinuousClock().now
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    physicalGesture: .init(pressedAt: press)
  ))
  for _ in 0..<100 where processing.beginCount == 0 { await Task.yield() }
  await threshold.openGate()
  #expect(await waitForListening(fixture.coordinator, timeout: .seconds(1)))

  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(
      pressedAt: press,
      releasedAt: press.advanced(by: .milliseconds(179))
    )
  )

  #expect(processing.sessionCancelCount == 1)
  #expect(processing.stopOrigins.isEmpty)
  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(fixture.coordinator.phase == .idle)
}

@Test @MainActor
func captureFirstEscapeDuringArmingDrainsSource() async throws {
  let threshold = Gate()
  let processing = ProcessingProbe(result: processingResult("late"))
  let fixture = try Fixture(
    processing: processing,
    holdSleeper: { _ in await threshold.wait() }
  )
  let session = try #require(fixture.coordinator.beginShortcut(editor: fixture.editor))
  for _ in 0..<100 where processing.beginCount == 0 { await Task.yield() }

  await fixture.coordinator.cancelShortcut(session)
  await processing.emit(.init(generation: 99, stableText: "", provisionalTail: "late"))

  #expect(processing.sessionCancelCount == 1)
  #expect(fixture.editor.provisionalTexts.isEmpty)
  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.coordinator.phase == .idle)
}

@Test @MainActor
func captureFirstCancelledGenerationPublishesNothingLate() async throws {
  let threshold = Gate()
  let processing = ProcessingProbe(result: processingResult("late result"))
  let fixture = try Fixture(
    processing: processing,
    holdSleeper: { _ in await threshold.wait() }
  )
  let session = try #require(fixture.coordinator.beginShortcut(editor: fixture.editor))
  for _ in 0..<100 where processing.beginCount == 0 { await Task.yield() }

  await fixture.coordinator.cancelShortcut(session)
  await processing.emit(.init(
    generation: 42,
    stableText: "",
    provisionalTail: "late generation"
  ))

  #expect(processing.publishedUpdates.isEmpty)
  #expect(fixture.editor.provisionalTexts.isEmpty)
  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.isEmpty)
}

@Test @MainActor
func captureFirstShortReleasePreservesPriorRecoveryAndChooser() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "Keep this recovery"
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let priorReceipt = try #require(fixture.coordinator.recoveryReceipt)
  let priorAmbiguity = try #require(fixture.coordinator.routingAmbiguity)
  let press = ContinuousClock().now
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: nil,
    physicalGesture: .init(pressedAt: press)
  ))

  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.recoveryReceipt == priorReceipt)
  #expect(fixture.coordinator.routingAmbiguity == priorAmbiguity)
  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(
      pressedAt: press,
      releasedAt: press.advanced(by: .milliseconds(179))
    )
  )

  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.recoveryReceipt == priorReceipt)
  #expect(fixture.coordinator.routingAmbiguity == priorAmbiguity)
}

@Test @MainActor
func captureFirstShortReleaseRestoresPriorPresentationAfterThresholdWins() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "Keep prior presentation"
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let priorReceipt = try #require(fixture.coordinator.recoveryReceipt)
  let priorAmbiguity = try #require(fixture.coordinator.routingAmbiguity)
  var recoverySeenAtTerminal: DictationRecoveryAction?
  fixture.coordinator.setEventObserver { event in
    if event.terminal != nil {
      recoverySeenAtTerminal = fixture.coordinator.recoveryAction
    }
  }
  let press = ContinuousClock().now
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: nil,
    physicalGesture: .init(pressedAt: press)
  ))
  await threshold.openGate()
  #expect(await waitForListening(fixture.coordinator, timeout: .seconds(1)))

  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(
      pressedAt: press,
      releasedAt: press.advanced(by: .milliseconds(179))
    )
  )

  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.recoveryReceipt == priorReceipt)
  #expect(fixture.coordinator.routingAmbiguity == priorAmbiguity)
  #expect(recoverySeenAtTerminal == .undo)
}

@Test @MainActor
func captureFirstSynchronousShortReceiptSuppressesProvisionalAndRestoresPresentation()
  async throws
{
  let threshold = Gate()
  let processing = ProcessingProbe(result: processingResult("Replacement"))
  let fixture = try Fixture(
    processing: processing,
    holdSleeper: { _ in await threshold.wait() }
  )
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let priorCaptureID = try #require(fixture.coordinator.recoveryReceipt?.captureID)
  let priorAmbiguity = try #require(fixture.coordinator.routingAmbiguity)
  let savedCount = fixture.saver.savedTexts.count
  let historyCount = try await fixture.history.list().count
  var terminalEvents: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { event in
    if event.terminal != nil { terminalEvents.append(event) }
  }
  let press = ContinuousClock().now
  let release = press.advanced(by: .milliseconds(179))
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    physicalGesture: .init(pressedAt: press)
  ))
  for _ in 0..<100 where processing.beginCount < 2 { await Task.yield() }
  await threshold.openGate()
  #expect(await waitForListening(fixture.coordinator, timeout: .seconds(1)))

  fixture.coordinator.recordPhysicalRelease(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )
  await processing.emit(.init(
    generation: 1,
    stableText: "Attempted ",
    provisionalTail: "publication"
  ))
  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )

  #expect(processing.publishedUpdates.count == 1)
  #expect(fixture.editor.provisionalTexts.isEmpty)
  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.count == savedCount)
  #expect(try await fixture.history.list().count == historyCount)
  #expect(terminalEvents.allSatisfy { event in
    if case .failed = event.phase { return false }
    return true
  })
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.recoveryReceipt?.captureID == priorCaptureID)
  #expect(fixture.coordinator.routingAmbiguity == priorAmbiguity)
}

@Test @MainActor
func captureFirstSynchronousShortReceiptSuppressesDelayedStartupFailure() async throws {
  let threshold = Gate()
  let startGate = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "Prior"
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let priorCaptureID = try #require(fixture.coordinator.recoveryReceipt?.captureID)
  let priorAmbiguity = try #require(fixture.coordinator.routingAmbiguity)
  let savedCount = fixture.saver.savedTexts.count
  let historyCount = try await fixture.history.list().count
  let releaseCount = fixture.standard.releaseCount
  fixture.standard.startGate = startGate
  fixture.standard.startError = TestError.failed
  var terminalEvents: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { event in
    if event.terminal != nil { terminalEvents.append(event) }
  }
  let press = ContinuousClock().now
  let release = press.advanced(by: .milliseconds(179))
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: nil,
    physicalGesture: .init(pressedAt: press)
  ))
  await startGate.waitUntilWaiting()
  await threshold.openGate()
  for _ in 0..<100 where fixture.coordinator.recoveryAction != nil { await Task.yield() }
  #expect(fixture.coordinator.recoveryAction == nil)

  fixture.coordinator.recordPhysicalRelease(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )
  await startGate.openGate()
  await fixture.coordinator.waitForShortcutTerminal(session)
  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )

  #expect(fixture.standard.releaseCount == releaseCount + 1)
  #expect(fixture.saver.savedTexts.count == savedCount)
  #expect(try await fixture.history.list().count == historyCount)
  #expect(terminalEvents.allSatisfy { event in
    if case .failed = event.phase { return false }
    return true
  })
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.recoveryReceipt?.captureID == priorCaptureID)
  #expect(fixture.coordinator.routingAmbiguity == priorAmbiguity)
}

@Test @MainActor
func captureFirstLongReleaseReceiptKeepsLivePartialAndExactStopOrigin() async throws {
  let threshold = Gate()
  let provisional = CompletionProbe()
  let processing = ProcessingProbe(result: processingResult("Held result"))
  let fixture = try Fixture(
    processing: processing,
    onFocusedProvisionalUpdate: { Task { await provisional.complete() } },
    holdSleeper: { _ in await threshold.wait() }
  )
  let press = ContinuousClock().now
  let release = press.advanced(by: .milliseconds(180))
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    physicalGesture: .init(pressedAt: press)
  ))
  for _ in 0..<100 where processing.beginCount == 0 { await Task.yield() }
  await threshold.openGate()
  #expect(await waitForListening(fixture.coordinator, timeout: .seconds(1)))

  fixture.coordinator.recordPhysicalRelease(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )
  fixture.coordinator.recordPhysicalRelease(
    session,
    physicalGesture: .init(
      pressedAt: press,
      releasedAt: press.advanced(by: .milliseconds(179))
    )
  )
  await processing.emit(.init(
    generation: 1,
    stableText: "Held ",
    provisionalTail: "partial"
  ))
  #expect(await waitForCompletion(provisional, timeout: .seconds(1)))
  #expect(fixture.editor.provisionalTexts == ["Held partial"])
  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )

  #expect(processing.stopOrigins == [.physicalRelease(release)])
  #expect(fixture.editor.committedTexts == ["Held result"])
}

@Test @MainActor
func captureFirstLongReleaseReceiptReservesOriginBeforeToolbarFinish() async throws {
  let clock = ManualDictationClock()
  let threshold = Gate()
  let provisional = CompletionProbe()
  let processing = ProcessingProbe(result: processingResult("Held result"))
  let fixture = try Fixture(
    processing: processing,
    onFocusedProvisionalUpdate: { Task { await provisional.complete() } },
    clock: clock.clock,
    holdSleeper: { _ in await threshold.wait() }
  )
  let flushGate = Gate()
  fixture.saver.flushGate = flushGate
  let press = clock.now
  let release = press.advanced(by: .milliseconds(180))
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    physicalGesture: .init(pressedAt: press)
  ))
  for _ in 0..<100 where processing.beginCount == 0 { await Task.yield() }
  await threshold.openGate()
  #expect(await waitForListening(fixture.coordinator, timeout: .seconds(1)))

  fixture.coordinator.recordPhysicalRelease(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )
  fixture.coordinator.recordPhysicalRelease(
    session,
    physicalGesture: .init(
      pressedAt: press,
      releasedAt: press.advanced(by: .milliseconds(250))
    )
  )
  await processing.emit(.init(
    generation: 1,
    stableText: "Held ",
    provisionalTail: "partial"
  ))
  #expect(await waitForCompletion(provisional, timeout: .seconds(1)))
  #expect(fixture.editor.provisionalTexts == ["Held partial"])

  clock.advance(by: .seconds(1))
  let toolbarFinish = Task { await fixture.coordinator.finish() }
  await flushGate.waitUntilWaiting()
  await fixture.coordinator.finishHandsFreeShortcut(
    session,
    stopOrigin: .handsFreeKeyPress(clock.now)
  )
  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(
      pressedAt: press,
      releasedAt: press.advanced(by: .milliseconds(250))
    )
  )
  await flushGate.openGate()
  await toolbarFinish.value

  #expect(processing.stopOrigins == [.physicalRelease(release)])
  #expect(processing.deadlineOrigins == [release])
  #expect(fixture.coordinator.latestRuntimeMeasurements.physicalReleaseAt == release)
  #expect(fixture.coordinator.latestRuntimeMeasurements.integrity == .valid)
  #expect(fixture.editor.committedTexts == ["Held result"])
  #expect(fixture.saver.flushCount == 1)
}

@Test @MainActor
func captureFirstEscapeDuringArmingPreservesPriorRecovery() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.finalText = "Keep this recovery"
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let priorReceipt = try #require(fixture.coordinator.recoveryReceipt)
  let session = try #require(fixture.coordinator.beginShortcut(editor: nil))

  #expect(fixture.coordinator.recoveryAction == .undo)
  await fixture.coordinator.cancelShortcut(session)

  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.recoveryReceipt == priorReceipt)
}

@Test @MainActor
func captureFirstDeferredStartupFailurePublishesWhenThresholdAccepts() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.finalText = "Keep this recovery"
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  #expect(fixture.coordinator.recoveryAction == .undo)
  fixture.standard.startError = TestError.failed
  var terminalEvents: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { event in
    if event.terminal != nil { terminalEvents.append(event) }
  }
  let priorStartCount = fixture.standard.startCount
  let session = try #require(fixture.coordinator.beginShortcut(editor: nil))
  for _ in 0..<100 where fixture.standard.startCount == priorStartCount { await Task.yield() }

  #expect(terminalEvents.isEmpty)
  #expect(fixture.coordinator.recoveryAction == .undo)
  await threshold.openGate()

  await fixture.coordinator.waitForShortcutTerminal(session)

  let publishedFailure = terminalEvents.contains { event in
    if case .failed = event.terminal { return true }
    return false
  }
  #expect(terminalEvents.count == 1)
  #expect(publishedFailure)
  #expect(fixture.coordinator.recoveryAction == nil)
}

@Test @MainActor
func captureFirstLongReceiptAcceptsDeferredStartupFailureExactlyOnce() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.startError = TestError.failed
  var terminalEvents: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { event in
    if event.terminal != nil { terminalEvents.append(event) }
  }
  let press = ContinuousClock().now
  let release = press.advanced(by: .milliseconds(180))
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    physicalGesture: .init(pressedAt: press)
  ))
  for _ in 0..<100 where fixture.standard.startCount == 0 { await Task.yield() }

  #expect(terminalEvents.isEmpty)
  fixture.coordinator.recordPhysicalRelease(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )
  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )
  await threshold.openGate()
  await fixture.coordinator.waitForShortcutTerminal(session)
  await Task.yield()

  let publishedFailure = terminalEvents.contains { event in
    if case .failed = event.terminal { return true }
    return false
  }
  #expect(terminalEvents.count == 1)
  #expect(publishedFailure)
  #expect(fixture.coordinator.latestRuntimeMeasurements.physicalReleaseAt == release)
  #expect(fixture.editor.provisionalTexts.isEmpty)
  #expect(fixture.editor.committedTexts.isEmpty)
}

@Test @MainActor
func captureFirstCancellationWinsQueuedDeferredStartupFailure() async throws {
  let threshold = Gate()
  let releaseGate = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.finalText = "Keep this recovery"
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let priorReceipt = try #require(fixture.coordinator.recoveryReceipt)
  fixture.standard.startError = TestError.failed
  fixture.standard.releaseGate = releaseGate
  var terminalEvents: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { event in
    if event.terminal != nil { terminalEvents.append(event) }
  }
  let priorStartCount = fixture.standard.startCount
  let press = ContinuousClock().now
  let release = press.advanced(by: .milliseconds(180))
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: nil,
    physicalGesture: .init(pressedAt: press)
  ))
  for _ in 0..<100 where fixture.standard.startCount == priorStartCount { await Task.yield() }

  fixture.coordinator.recordPhysicalRelease(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )
  await releaseGate.waitUntilWaiting()
  let cancelling = Task { await fixture.coordinator.cancelShortcut(session) }
  for _ in 0..<100
  where fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt == nil
  {
    await Task.yield()
  }
  #expect(fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt != nil)
  await releaseGate.openGate()
  await cancelling.value
  await fixture.coordinator.waitForShortcutTerminal(session)
  await threshold.openGate()
  await Task.yield()

  let cancelled = terminalEvents.contains { $0.terminal == .cancelled }
  let failed = terminalEvents.contains { event in
    if case .failed = event.terminal { return true }
    return false
  }
  #expect(terminalEvents.count == 1)
  #expect(cancelled)
  #expect(!failed)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.recoveryReceipt == priorReceipt)
}

@Test @MainActor
func captureFirstTimerAcceptanceKeepsToolbarFinishPendingUntilExactShortRelease() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.finalText = "Keep this recovery"
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let priorReceipt = try #require(fixture.coordinator.recoveryReceipt)
  let priorFinishCount = fixture.standard.finishCount
  let priorSavedCount = fixture.saver.savedTexts.count
  let priorHistoryCount = try await fixture.history.list().count
  fixture.standard.finalText = "Must not publish"
  let prematureFinishGate = Gate()
  fixture.standard.finishGate = prematureFinishGate
  var terminalEvents: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { event in
    if event.terminal != nil { terminalEvents.append(event) }
  }
  let priorStartCount = fixture.standard.startCount
  let press = ContinuousClock().now
  let release = press.advanced(by: .milliseconds(179))
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: nil,
    physicalGesture: .init(pressedAt: press)
  ))
  for _ in 0..<100 where fixture.standard.startCount == priorStartCount { await Task.yield() }

  await fixture.coordinator.finish()

  #expect(fixture.coordinator.phase == .arming)
  #expect(fixture.standard.finishCount == priorFinishCount)
  #expect(terminalEvents.isEmpty)
  #expect(fixture.coordinator.recoveryAction == .undo)
  await threshold.openGate()
  for _ in 0..<100 where fixture.coordinator.phase == .arming { await Task.yield() }
  for _ in 0..<100 where fixture.standard.finishCount == priorFinishCount { await Task.yield() }

  #expect(fixture.coordinator.phase == .arming)
  #expect(fixture.standard.finishCount == priorFinishCount)
  #expect(terminalEvents.isEmpty)
  let competingFinish = Task { await fixture.coordinator.finish() }
  for _ in 0..<100 where fixture.standard.finishCount == priorFinishCount { await Task.yield() }

  #expect(fixture.coordinator.phase == .arming)
  #expect(fixture.standard.finishCount == priorFinishCount)
  #expect(terminalEvents.isEmpty)
  fixture.coordinator.recordPhysicalRelease(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )
  await prematureFinishGate.openGate()
  await competingFinish.value
  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )
  await fixture.coordinator.waitForShortcutTerminal(session)
  await Task.yield()

  #expect(terminalEvents.map(\.terminal) == [.cancelled])
  #expect(fixture.standard.finishCount == priorFinishCount)
  #expect(fixture.saver.savedTexts.count == priorSavedCount)
  #expect(try await fixture.history.list().count == priorHistoryCount)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.recoveryReceipt == priorReceipt)
}

@Test @MainActor
func captureFirstAcceptedLongHoldHonorsPendingToolbarOriginOnce() async throws {
  let clock = ManualDictationClock()
  let threshold = Gate()
  let processing = ProcessingProbe(result: processingResult("Accepted result"))
  let fixture = try Fixture(
    processing: processing,
    clock: clock.clock,
    holdSleeper: { _ in await threshold.wait() }
  )
  var terminalEvents: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { event in
    if event.terminal != nil { terminalEvents.append(event) }
  }
  let press = clock.now
  let release = press.advanced(by: .milliseconds(180))
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    physicalGesture: .init(pressedAt: press)
  ))
  for _ in 0..<100 where processing.beginCount == 0 { await Task.yield() }
  clock.advance(by: .milliseconds(50))
  let toolbarAction = clock.now

  await fixture.coordinator.finish()

  #expect(fixture.coordinator.phase == .arming)
  #expect(processing.stopOrigins.isEmpty)
  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(terminalEvents.isEmpty)
  fixture.coordinator.recordPhysicalRelease(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )
  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )
  await threshold.openGate()
  await fixture.coordinator.waitForShortcutTerminal(session)
  await Task.yield()

  #expect(processing.stopOrigins == [.toolbarAction(toolbarAction)])
  #expect(processing.deadlineOrigins == [toolbarAction])
  #expect(fixture.editor.committedTexts == ["Accepted result"])
  #expect(terminalEvents.count == 1)
}

@Test @MainActor
func captureFirstPhysicalReleaseSurvivesSuspendedStartup() async throws {
  let threshold = Gate()
  let pinGate = Gate()
  let pinStarted = CompletionProbe()
  let processing = ProcessingProbe(result: processingResult("After startup"))
  let fixture = try Fixture(
    processing: processing,
    captureContextProvider: { captureID, generation, engine in
      await pinStarted.complete()
      await pinGate.wait()
      return try coordinatorDictionaryContext(
        captureID: captureID,
        generation: generation,
        engine: engine
      )
    },
    holdSleeper: { _ in await threshold.wait() }
  )
  let press = ContinuousClock().now
  let release = press.advanced(by: .milliseconds(250))
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    physicalGesture: .init(pressedAt: press)
  ))
  #expect(await waitForCompletion(pinStarted, timeout: .seconds(1)))

  let finishing = Task {
    await fixture.coordinator.endShortcut(
      session,
      physicalGesture: .init(pressedAt: press, releasedAt: release)
    )
  }
  await Task.yield()
  await pinGate.openGate()
  await finishing.value
  await fixture.coordinator.waitForShortcutTerminal(session)

  #expect(processing.stopOrigins == [.physicalRelease(release)])
  #expect(fixture.editor.committedTexts == ["After startup"])
}

@Test @MainActor
func captureFirstToolbarSamplesOriginAtActionReceipt() async throws {
  let clock = ManualDictationClock()
  let processing = ProcessingProbe(result: processingResult("Toolbar"))
  let fixture = try Fixture(processing: processing, clock: clock.clock)
  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  let actionInstant = clock.now

  await fixture.coordinator.finish()

  #expect(processing.stopOrigins == [.toolbarAction(actionInstant)])
}

@Test @MainActor
func captureFirstHandsFreeCoordinatorForwardsExactOrigin() async throws {
  let processing = ProcessingProbe(result: processingResult("Hands free"))
  let fixture = try Fixture(processing: processing)
  let session = try #require(fixture.coordinator.beginHandsFreeShortcut(editor: nil))
  for _ in 0..<100 where processing.beginCount == 0 { await Task.yield() }
  let instant = ContinuousClock().now
  let origin = DictationStopOrigin.handsFreeKeyPress(instant)

  await fixture.coordinator.finishHandsFreeShortcut(session, stopOrigin: origin)

  #expect(processing.stopOrigins == [origin])
  #expect(fixture.saver.savedTexts == ["Hands free"])
}

@Test @MainActor
func captureFirstFirstStopOriginWins() async throws {
  let clock = ManualDictationClock()
  let flushGate = Gate()
  let processing = ProcessingProbe(result: processingResult("First origin"))
  let fixture = try Fixture(processing: processing, clock: clock.clock)
  fixture.saver.flushGate = flushGate
  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  let first = clock.now

  let finishing = Task { await fixture.coordinator.finish() }
  await flushGate.waitUntilWaiting()
  clock.advance(by: .milliseconds(50))
  await fixture.coordinator.finish()
  await flushGate.openGate()
  await finishing.value

  #expect(processing.stopOrigins == [.toolbarAction(first)])
}

@Test @MainActor
func coordinatorMissingDictionaryContextConsumesNoAudioOrInsertion() async throws {
  let processing = ProcessingProbe(result: processingResult("must not insert"))
  let fixture = try Fixture(
    processing: processing,
    captureContextProvider: { _, _, _ in throw TestError.failed }
  )

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)

  #expect(processing.beginCount == 0)
  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(fixture.coordinator.phase != .listening(mode: .focused, engine: .standard))
}

@Test @MainActor
func coordinatorNilDictionaryProviderFailsBeforePrepareOrProcessing() async throws {
  let processing = ProcessingProbe(result: processingResult("must not insert"))
  let fixture = try Fixture(
    processing: processing,
    providesCaptureContext: false
  )

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)

  #expect(processing.prepareCount == 0)
  #expect(processing.beginCount == 0)
  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(fixture.coordinator.latestProcessingResult == nil)
  #expect(try await fixture.history.list().isEmpty)
}

@Test @MainActor
func coordinatorCancellationDuringDictionaryPinConsumesNoAudioOrInsertion() async throws {
  let gate = Gate()
  let processing = ProcessingProbe(result: processingResult("must not insert"))
  let fixture = try Fixture(
    processing: processing,
    captureContextProvider: { captureID, generation, engine in
      await gate.wait()
      return try coordinatorDictionaryContext(
        captureID: captureID,
        generation: generation,
        engine: engine
      )
    }
  )
  let start = Task {
    await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  }
  await gate.waitUntilWaiting()

  await fixture.coordinator.cancel()
  await gate.openGate()
  await start.value

  #expect(processing.beginCount == 0)
  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.isEmpty)
}

@Test @MainActor
func coordinatorMismatchedDictionaryCompletionInsertsNothing() async throws {
  let box = DictionaryContextBox()
  let processing = ProcessingProbe(result: processingResult("pending"))
  let fixture = try Fixture(
    processing: processing,
    captureContextProvider: { captureID, generation, engine in
      let context = try coordinatorDictionaryContext(
        captureID: captureID,
        generation: generation,
        engine: engine
      )
      box.value = context
      return context
    }
  )
  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  let pinned = try #require(box.value)
  let mismatch = try coordinatorDictionaryContext(
    captureID: pinned.captureID,
    generation: pinned.generation + 1,
    engine: pinned.speechEngine
  )
  processing.complete(with: .init(
    rawTranscript: "open fleck app",
    dictionaryBaseline: "open FleckApp",
    cleanedTranscript: "open FleckApp",
    insertedText: "open FleckApp",
    cleanupOutcome: .cleaned,
    measurements: .empty,
    captureContext: mismatch,
    recognitionContextAcknowledgement: .unsupported(mismatch),
    protectedDictionaryForms: ["FleckApp"],
    appliedDictionaryEntryIDs: mismatch.snapshot.entries.map(\.id)
  ))

  await fixture.coordinator.finish()

  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(fixture.coordinator.latestProcessingResult == nil)
  #expect(fixture.coordinator.latestRuntimeMeasurements.failure == .processingFailure)
}

@Test @MainActor
func coordinatorRejectedDictionaryCompletionInsertsNothing() async throws {
  let box = DictionaryContextBox()
  let processing = ProcessingProbe(result: processingResult("pending"))
  let fixture = try Fixture(
    processing: processing,
    captureContextProvider: { captureID, generation, engine in
      let context = try coordinatorDictionaryContext(
        captureID: captureID,
        generation: generation,
        engine: engine
      )
      box.value = context
      return context
    }
  )
  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  let pinned = try #require(box.value)
  processing.complete(with: .init(
    rawTranscript: "open fleck app",
    dictionaryBaseline: "open FleckApp",
    cleanedTranscript: "open FleckApp",
    insertedText: "open FleckApp",
    cleanupOutcome: .cleaned,
    measurements: .empty,
    captureContext: pinned,
    recognitionContextAcknowledgement: .rejected(pinned),
    protectedDictionaryForms: ["FleckApp"],
    appliedDictionaryEntryIDs: pinned.snapshot.entries.map(\.id)
  ))

  await fixture.coordinator.finish()

  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(fixture.coordinator.latestProcessingResult == nil)
  #expect(try await fixture.history.list().isEmpty)
  #expect(fixture.coordinator.latestRuntimeMeasurements.failure == .processingFailure)
}

@Test @MainActor
func coordinatorShortcutPinsDictionaryBeforeThresholdMutation() async throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("FleckShortcutDictionary-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let entry = PersonalDictionaryEntry(preferredForm: "FleckApp", aliases: ["fleck app"])
  try await store.upsert(entry)
  let threshold = Gate()
  let pinGate = Gate()
  let pinStarted = CompletionProbe()
  let processing = ProcessingProbe(result: processingResult("unused"))
  let fixture = try Fixture(
    processing: processing,
    captureContextProvider: { captureID, generation, engine in
      let published = try await store.publishedSnapshot()
      await pinStarted.complete()
      await pinGate.wait()
      return try LocalWritingCaptureContext(
        captureID: captureID,
        generation: generation,
        localeIdentifier: published.compiled.localeIdentifier,
        speechEngine: engine,
        publishedSnapshot: published
      )
    },
    holdSleeper: { _ in await threshold.wait() }
  )
  let session = try #require(fixture.coordinator.beginShortcut(editor: nil))

  #expect(await waitForCompletion(pinStarted, timeout: .seconds(1)))
  try await store.upsert(PersonalDictionaryEntry(
    id: entry.id,
    preferredForm: "Fleck",
    aliases: ["fleck app"]
  ))
  await pinGate.openGate()
  await threshold.openGate()
  #expect(await waitForListening(fixture.coordinator, timeout: .seconds(1)))

  let current = try #require(processing.configurations.first?.captureContext)
  #expect(current.snapshot.entries.map(\.preferredForm) == ["FleckApp"])
  await fixture.coordinator.cancelShortcut(session)
  await fixture.coordinator.waitForShortcutTerminal(session)

  await fixture.coordinator.start(mode: .smartCapture)
  let next = try #require(processing.configurations.last?.captureContext)
  #expect(next.snapshot.entries.map(\.preferredForm) == ["Fleck"])
  await fixture.coordinator.cancel()
}

@Test @MainActor
func coordinatorShortShortcutReleaseDrainsDictionaryPinWithoutStarting() async throws {
  let threshold = Gate()
  let pinGate = Gate()
  let pinStarted = CompletionProbe()
  let releaseCompleted = CompletionProbe()
  let processing = ProcessingProbe(result: processingResult("must not insert"))
  let fixture = try Fixture(
    processing: processing,
    captureContextProvider: { captureID, generation, engine in
      await pinStarted.complete()
      await pinGate.wait()
      return try coordinatorDictionaryContext(
        captureID: captureID,
        generation: generation,
        engine: engine
      )
    },
    holdSleeper: { _ in await threshold.wait() }
  )
  let session = try #require(fixture.coordinator.beginShortcut(editor: nil))
  #expect(await waitForCompletion(pinStarted, timeout: .seconds(1)))

  let release = Task {
    await fixture.coordinator.endShortcut(session)
    await releaseCompleted.complete()
  }
  try? await Task.sleep(for: .milliseconds(20))
  #expect(!(await releaseCompleted.isComplete))
  #expect(processing.beginCount == 0)

  await pinGate.openGate()
  await release.value
  await threshold.openGate()
  await Task.yield()

  #expect(processing.beginCount == 0)
  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.isEmpty)
}

@Test @MainActor
func enhancedPreferenceUsesProcessingAndReportsItsSelectedEngine() async throws {
  let processing = ProcessingProbe(
    result: .init(
      rawTranscript: "enhanced raw",
      dictionaryBaseline: "Enhanced raw",
      cleanedTranscript: "Enhanced raw.",
      insertedText: "Enhanced raw.",
      cleanupOutcome: .cleaned,
      measurements: .empty
    )
  )
  let fixture = try Fixture(
    processing: processing,
    preferred: .enhancedLocal
  )
  fixture.enhanced.finalText = "legacy raw"

  await fixture.coordinator.start(mode: .smartCapture)

  #expect(processing.beginCount == 1)
  #expect(fixture.provider.requestedKinds.isEmpty)
  #expect(fixture.coordinator.phase == .listening(
    mode: .smartCapture,
    engine: .enhancedLocal
  ))
  let configuration = try #require(processing.configurations.first)
  #expect(configuration.engine == .enhancedLocal)

  fixture.preferred = .standard
  await fixture.coordinator.finish()

  let record = try #require(await fixture.history.list().first)
  #expect(record.engine == .enhancedLocal)
  #expect(record.rawTranscript == "enhanced raw")
  #expect(fixture.saver.savedTexts == ["Enhanced raw."])
  #expect(fixture.cleaner.calls == 0)
}

@Test @MainActor
func processingPathPublishesProvisionalAndCommitsFinalResult() async throws {
  let consumed = ProvisionalUpdateProbe()
  let processing = ProcessingProbe(
    updates: [
      .init(generation: 1, stableText: "", provisionalTail: "send the report"),
      .init(
        generation: 2,
        stableText: "Send the report. ",
        provisionalTail: "today"
      )
    ],
    result: .init(
      rawTranscript: "send the report today",
      dictionaryBaseline: "Send the report today",
      cleanedTranscript: "Send the report today.",
      insertedText: "Send the report today.",
      cleanupOutcome: .cleaned,
      measurements: .empty
    )
  )
  let fixture = try Fixture(
    processing: processing,
    onFocusedProvisionalUpdate: { consumed.record() }
  )

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await processing.emitAll()
  await consumed.waitUntilCount(2)
  await fixture.coordinator.finish()

  #expect(fixture.editor.provisionalTexts == [
    "send the report", "Send the report. today"
  ])
  #expect(fixture.editor.committedTexts == ["Send the report today."])
  #expect(fixture.cleaner.calls == 0)
}

@Test @MainActor
func processingUsesExactDictionaryBaselineForRawFallback() async throws {
  let processing = ProcessingProbe(
    result: .init(
      rawTranscript: "send fleck app",
      dictionaryBaseline: "Send FleckApp",
      cleanedTranscript: nil,
      insertedText: "Send FleckApp",
      cleanupOutcome: .usedRaw,
      measurements: .empty
    )
  )
  let fixture = try Fixture(processing: processing)

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await fixture.coordinator.finish()

  let record = try #require(await fixture.history.list().first)
  #expect(fixture.editor.committedTexts == ["Send FleckApp"])
  #expect(processing.result.dictionaryBaseline == "Send FleckApp")
  #expect(record.rawTranscript == "send fleck app")
  #expect(record.cleanedTranscript == nil)
  #expect(record.cleanupOutcome == .usedRaw)
  #expect(fixture.cleaner.calls == 0)
}

@Test @MainActor
func physicalGestureReceiptUsesPhysicalReleaseAsProcessingDeadlineOrigin() async throws {
  let processing = ProcessingProbe(
    result: .init(
      rawTranscript: "deadline",
      dictionaryBaseline: "Deadline",
      cleanedTranscript: "Deadline.",
      insertedText: "Deadline.",
      cleanupOutcome: .cleaned,
      measurements: .empty
    )
  )
  let fixture = try Fixture(processing: processing)
  let press = ContinuousClock().now
  let release = press.advanced(by: .milliseconds(250))
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    physicalGesture: .init(pressedAt: press)
  ))
  for _ in 0..<100 where processing.beginCount == 0 { await Task.yield() }

  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: release)
  )

  #expect(processing.deadlineOrigins == [release])
  #expect(fixture.editor.committedTexts == ["Deadline."])
}

@Test @MainActor
func physicalGestureReceiptRecordsFocusedInsertionAndPersistence() async throws {
  let clock = ManualDictationClock()
  let processing = ProcessingProbe(result: processingResult("Focused receipt"))
  let fixture = try Fixture(processing: processing, clock: clock.clock)

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await fixture.coordinator.finish()

  let receipt = fixture.coordinator.latestRuntimeMeasurements
  #expect(receipt.insertionCommittedAt == clock.now)
  #expect(receipt.persistenceCompletedAt == clock.now)
  #expect(receipt.physicalPressAt == nil)
  #expect(receipt.physicalReleaseAt == nil)
  #expect(fixture.editor.committedTexts == ["Focused receipt"])
  #expect(fixture.saver.flushCount == 1)

  await fixture.coordinator.start(mode: .smartCapture)
  let nextReceipt = fixture.coordinator.latestRuntimeMeasurements
  #expect(receipt.outcome == .succeeded)
  #expect(nextReceipt.coordinatorEventReceivedAt == clock.now)
  #expect(nextReceipt.phasePublishedAt == clock.now)
  #expect(nextReceipt.audioReadyObservedAt == clock.now)
  #expect(nextReceipt.insertionCommittedAt == nil)
  #expect(nextReceipt.persistenceCompletedAt == nil)
  #expect(nextReceipt.outcome == nil)
  #expect(nextReceipt.failure == nil)
  await fixture.coordinator.cancel()
}

@Test @MainActor
func physicalGestureReceiptRecordsSmartRoutingInsertionAndPersistence() async throws {
  let clock = ManualDictationClock()
  let processing = ProcessingProbe(result: processingResult("Smart receipt"))
  let fixture = try Fixture(processing: processing, clock: clock.clock)

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let receipt = fixture.coordinator.latestRuntimeMeasurements
  #expect(receipt.routingRequestedAt == clock.now)
  #expect(receipt.routingDecisionAt == clock.now)
  #expect(receipt.insertionCommittedAt == clock.now)
  #expect(receipt.persistenceCompletedAt == clock.now)
  #expect(fixture.saver.savedTexts == ["Smart receipt"])
}

@Test @MainActor
func physicalGestureReceiptRecordsAmbiguousInboxDurabilityAndChooserPresentation()
  async throws
{
  let clock = ManualDictationClock()
  let processing = ProcessingProbe(result: processingResult("Ambiguous receipt"))
  let fixture = try Fixture(processing: processing, clock: clock.clock)
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let receipt = fixture.coordinator.latestRuntimeMeasurements
  #expect(receipt.insertionCommittedAt == clock.now)
  #expect(receipt.persistenceCompletedAt == clock.now)
  #expect(receipt.ambiguityPresentedAt == clock.now)
  #expect(fixture.coordinator.routingAmbiguity?.choices.count == 2)
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
}

@Test @MainActor
func physicalGestureReceiptRecordsExactAmbiguityMove() async throws {
  let clock = ManualDictationClock()
  let processing = ProcessingProbe(result: processingResult("Move receipt"))
  let fixture = try Fixture(processing: processing, clock: clock.clock)
  let project = DictationDestination(noteID: UUID(), title: "Project")
  fixture.saver.destinations.append(project)
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let captureID = try #require(fixture.coordinator.routingAmbiguity?.captureID)
  clock.advance(by: .milliseconds(1))
  let result = await fixture.coordinator.chooseDestination(
    captureID: captureID,
    noteID: project.noteID
  )

  #expect(result == .completed)
  #expect(fixture.coordinator.latestRuntimeMeasurements.ambiguityMovedAt == clock.now)
  #expect(fixture.saver.moveCount == 1)
  #expect(fixture.coordinator.recoveryReceipt?.noteID == project.noteID)
}

@Test @MainActor
func physicalGestureReceiptFreezesCancelledRouteAfterDrain() async throws {
  let clock = ManualDictationClock()
  let processing = ProcessingProbe(result: processingResult("Cancelled route"))
  let fixture = try Fixture(processing: processing, clock: clock.clock)
  let routeStarted = CompletionProbe()
  let cancellationObserved = CompletionProbe()
  let releaseWithoutCancellation = CompletionProbe()
  let drainGate = Gate()
  let routeDrained = CompletionProbe()
  fixture.router.cancellationProbe = .init(
    routeStarted: routeStarted,
    cancellationObserved: cancellationObserved,
    releaseWithoutCancellation: releaseWithoutCancellation,
    drainGate: drainGate,
    routeDrained: routeDrained
  )
  var diagnosticEvents: [String] = []
  fixture.coordinator.setDiagnosticObserver { observation in
    let drain = observation.diagnostics.stages["cancellation_drained"] ?? nil
    diagnosticEvents.append(drain == nil ? "terminal-diagnostic" : "drain-diagnostic")
  }
  fixture.coordinator.setEventObserver { event in
    if event.terminal != nil { diagnosticEvents.append("terminal-ui") }
  }

  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  while !(await routeStarted.isComplete) { await Task.yield() }
  clock.advance(by: .milliseconds(1))
  let cancelling = Task { await fixture.coordinator.cancel() }
  for _ in 0..<100 where !(await cancellationObserved.isComplete) { await Task.yield() }
  #expect(fixture.coordinator.latestRuntimeMeasurements.cancellationDrainedAt == nil)
  clock.advance(by: .milliseconds(1))
  await drainGate.openGate()
  await cancelling.value
  await finishing.value

  let terminal = fixture.coordinator.latestRuntimeMeasurements
  #expect(await routeDrained.isComplete)
  #expect(terminal.routingRequestedAt != nil)
  #expect(terminal.routingDecisionAt == nil)
  #expect(terminal.cancellationRequestedAt != nil)
  #expect(terminal.cancellationDrainedAt == clock.now)
  #expect(fixture.coordinator.phase == .idle)
  #expect(diagnosticEvents == ["terminal-diagnostic", "terminal-ui", "drain-diagnostic"])
}

@Test @MainActor
func physicalGestureReceiptLeavesFailedPersistenceAbsentForRecovery() async throws {
  let clock = ManualDictationClock()
  let processing = ProcessingProbe(result: processingResult("Persistence failure"))
  let fixture = try Fixture(processing: processing, clock: clock.clock)
  fixture.saver.flushError = TestError.failed

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await fixture.coordinator.finish()

  let receipt = fixture.coordinator.latestRuntimeMeasurements
  #expect(receipt.insertionCommittedAt == clock.now)
  #expect(receipt.persistenceCompletedAt == nil)
  #expect(fixture.coordinator.recoveryAction == .openHistory)
  #expect(fixture.coordinator.phase == .failed("Unable to save dictation."))
}

@Test @MainActor
func dictationDiagnosticsCoordinatorPublishesLifecycleAndKeepsLateAmbiguityMoveObservable() async throws {
  let clock = ManualDictationClock()
  let sourceMeasurements = DictationRuntimeMeasurements(
    processorStartedAt: clock.now,
    audioStartRequestedAt: clock.now,
    firstInputBufferAt: clock.now,
    modelLoadRequestedAt: clock.now,
    modelReadyAt: clock.now,
    loadDisposition: .warm
  )
  let processing = ProcessingProbe(
    result: processingResult("Observed lifecycle", measurements: sourceMeasurements)
  )
  let fixture = try Fixture(processing: processing, clock: clock.clock)
  let project = DictationDestination(noteID: UUID(), title: "Project")
  fixture.saver.destinations.append(project)
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
  ])
  var observations: [DictationDiagnosticObservation] = []
  fixture.coordinator.setDiagnosticObserver { observations.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let captureID = try #require(fixture.coordinator.routingAmbiguity?.captureID)

  let saved = fixture.coordinator.latestRuntimeMeasurements
  #expect(saved.coordinatorEventReceivedAt == clock.now)
  #expect(saved.phasePublishedAt == clock.now)
  #expect(saved.routingRequestedAt == clock.now)
  #expect(saved.routingDecisionAt == clock.now)
  #expect(saved.insertionCommittedAt == clock.now)
  #expect(saved.persistenceCompletedAt == clock.now)
  #expect(saved.outcome == .succeeded)
  #expect(saved.loadDisposition == .warm)
  let diagnostics = fixture.coordinator.latestRuntimeDiagnostics
  #expect(diagnostics.stages.keys.contains("asr_final"))
  #expect(diagnostics.stages["asr_final"]! == nil)
  #expect(observations.count == 1)
  #expect(observations[0].diagnostics.outcome == .succeeded)

  clock.advance(by: .milliseconds(1))
  #expect(await fixture.coordinator.chooseDestination(
    captureID: captureID,
    noteID: project.noteID
  ) == .completed)
  #expect(fixture.coordinator.latestRuntimeMeasurements.ambiguityMovedAt == clock.now)
  #expect(observations.count == 2)
  #expect(observations[1].captureID == observations[0].captureID)
  #expect(observations[1].revision == observations[0].revision + 1)
  #expect(observations[1].diagnostics.stages["ambiguity_moved"]! == 1)
}

@Test @MainActor
func dictationDiagnosticsCoordinatorPropagatesStartupFailureWithoutReturnedSession() async throws {
  let clock = ManualDictationClock()
  let startup = DictationRuntimeMeasurements(
    processorStartedAt: clock.now,
    sourceStartRequestedAt: clock.now,
    audioStartRequestedAt: clock.now,
    failure: .permissionDenied
  )
  let processing = ProcessingProbe(
    beginError: DictationFailure.permissionDenied,
    startupMeasurements: startup
  )
  let fixture = try Fixture(processing: processing, clock: clock.clock)
  var observations: [DictationDiagnosticObservation] = []
  fixture.coordinator.setDiagnosticObserver { observations.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)

  #expect(fixture.coordinator.latestRuntimeMeasurements.audioStartRequestedAt == clock.now)
  #expect(fixture.coordinator.latestRuntimeMeasurements.failure == .permissionDenied)
  #expect(fixture.coordinator.latestRuntimeMeasurements.outcome == .failed)
  #expect(fixture.coordinator.latestRuntimeDiagnostics.failure == .permissionDenied)
  #expect(fixture.coordinator.phase == .failed(DictationFailure.permissionDenied.localizedDescription))
  #expect(observations.count == 1)
  #expect(observations[0].diagnostics.outcome == .failed)
  #expect(observations[0].diagnostics.failure == .permissionDenied)
}

@Test @MainActor
func dictationDiagnosticObserverDoesNotRelabelOldCaptureAfterReentry() async throws {
  let processing = ProcessingProbe(result: processingResult("First capture"))
  let fixture = try Fixture(processing: processing)
  let project = DictationDestination(noteID: UUID(), title: "Project")
  fixture.saver.destinations.append(project)
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
  ])
  var observations: [DictationDiagnosticObservation] = []
  fixture.coordinator.setDiagnosticObserver { observations.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let oldCaptureID = try #require(fixture.coordinator.routingAmbiguity?.captureID)
  processing.complete(with: processingResult("Second capture"))
  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  #expect(await fixture.coordinator.chooseDestination(
    captureID: oldCaptureID,
    noteID: project.noteID
  ) != .completed)
  await fixture.coordinator.finish()

  #expect(observations.count == 2)
  #expect(observations[0].captureID == oldCaptureID)
  #expect(observations[1].captureID != oldCaptureID)
  #expect(observations[1].revision == 1)
}

@Test @MainActor
func dictationDiagnosticsRejectedFocusedReservationIsProcessingFailure() async throws {
  let fixture = try Fixture()
  fixture.editor.canBeginFocusedDictation = false

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)

  #expect(fixture.coordinator.phase == .failed("Unable to begin focused dictation."))
  #expect(fixture.coordinator.latestRuntimeMeasurements.outcome == .failed)
  #expect(fixture.coordinator.latestRuntimeMeasurements.failure == .processingFailure)
}

@Test @MainActor
func dictationDiagnosticsCoordinatorPersistenceFailureOverridesSuccessfulProcessing() async throws {
  let processing = ProcessingProbe(
    result: processingResult("Secret dictated body", measurements: .empty)
  )
  let fixture = try Fixture(processing: processing)
  fixture.saver.flushError = TestError.failed

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await fixture.coordinator.finish()

  let diagnostics = fixture.coordinator.latestRuntimeDiagnostics
  let encoded = String(decoding: try JSONEncoder().encode(diagnostics), as: UTF8.self)
  #expect(diagnostics.outcome == .failed)
  #expect(diagnostics.failure == .persistenceFailure)
  #expect(!encoded.contains("Secret dictated body"))
  #expect(!encoded.contains("Unable to save dictation"))
}

@Test @MainActor
func processingRawRecoveryKeepsRawInsertionAndHistoryFallback() async throws {
  let processing = ProcessingProbe(
    result: .init(
      rawTranscript: "send fleck app",
      dictionaryBaseline: nil,
      cleanedTranscript: nil,
      insertedText: "send fleck app",
      cleanupOutcome: .usedRaw,
      measurements: .empty
    )
  )
  let fixture = try Fixture(processing: processing)

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await fixture.coordinator.finish()

  let record = try #require(await fixture.history.list().first)
  #expect(fixture.editor.committedTexts == ["send fleck app"])
  #expect(processing.result.dictionaryBaseline == nil)
  #expect(record.rawTranscript == "send fleck app")
  #expect(record.cleanedTranscript == nil)
  #expect(record.cleanupOutcome == .usedRaw)
  #expect(fixture.cleaner.calls == 0)
}

@Test @MainActor
func cancellationRejectsLateProcessingUpdateAndResult() async throws {
  let processing = ProcessingProbe()
  let fixture = try Fixture(processing: processing)

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await fixture.coordinator.cancel()
  await processing.emit(.init(
    generation: 99, stableText: "", provisionalTail: "late"
  ))
  processing.complete(with: .init(
    rawTranscript: "late",
    dictionaryBaseline: "late",
    cleanedTranscript: "late.",
    insertedText: "late.",
    cleanupOutcome: .cleaned,
    measurements: .empty
  ))

  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(processing.publishedUpdates.isEmpty)
}

enum CancellationEvent: Equatable {
  case focusedEditorRollback
  case finishStarted
  case sessionCancel
  case sourceCancel
  case sourcePhysicalRelease
  case finishUnblocked
  case sessionDrain
  case coordinatorCancelReturned
}

@MainActor
final class CancellationOrderRecorder {
  private(set) var values: [CancellationEvent] = []

  func append(_ event: CancellationEvent) {
    values.append(event)
  }
}

@MainActor
final class ProvisionalUpdateProbe {
  private(set) var count = 0
  private var waiters: [(Int, CheckedContinuation<Void, Never>)] = []

  func record() {
    count += 1
    let ready = waiters.filter { $0.0 <= count }
    waiters.removeAll { $0.0 <= count }
    ready.forEach { $0.1.resume() }
  }

  func waitUntilCount(_ target: Int) async {
    guard count < target else { return }
    await withCheckedContinuation { continuation in
      waiters.append((target, continuation))
    }
  }
}

@Test @MainActor
func cancellationRollsBackFocusedEditorBeforeSessionAndSourceCancel()
  async throws
{
  let order = CancellationOrderRecorder()
  let processing = ProcessingProbe(
    onSessionCancel: { order.append(.sessionCancel) },
    onSourceCancel: { order.append(.sourceCancel) },
    onSourcePhysicalRelease: { order.append(.sourcePhysicalRelease) }
  )
  let fixture = try Fixture(
    processing: processing,
    onFocusedEditorRollback: { order.append(.focusedEditorRollback) }
  )

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await fixture.coordinator.cancel()

  #expect(order.values == [
    .focusedEditorRollback,
    .sessionCancel,
    .sourceCancel,
    .sourcePhysicalRelease
  ])
  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.isEmpty)
}

@Test @MainActor
func cancellingEnhancedCaptureDuringBlockedFinishRollsBackBeforeSessionCancelAndDrains()
  async throws
{
  let order = CancellationOrderRecorder()
  let processing = ProcessingProbe(
    finishBlocksUntilCancel: true,
    onFinishStarted: { order.append(.finishStarted) },
    onSessionCancel: { order.append(.sessionCancel) },
    onSourceCancel: { order.append(.sourceCancel) },
    onSourcePhysicalRelease: { order.append(.sourcePhysicalRelease) },
    onFinishUnblocked: { order.append(.finishUnblocked) },
    onSessionDrain: { order.append(.sessionDrain) }
  )
  let fixture = try Fixture(
    processing: processing,
    onFocusedEditorRollback: { order.append(.focusedEditorRollback) }
  )

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  let finishTask = Task { await fixture.coordinator.finish() }
  await processing.waitUntilFinishStarted()
  let cancelTask = Task {
    await fixture.coordinator.cancel()
    order.append(.coordinatorCancelReturned)
  }
  await cancelTask.value
  await finishTask.value

  #expect(order.values.firstIndex(of: .focusedEditorRollback)!
    < order.values.firstIndex(of: .sessionCancel)!)
  #expect(order.values.firstIndex(of: .sessionCancel)!
    < order.values.firstIndex(of: .sourceCancel)!)
  #expect(order.values.firstIndex(of: .sourceCancel)!
    < order.values.firstIndex(of: .finishUnblocked)!)
  #expect(order.values.firstIndex(of: .sessionDrain)!
    < order.values.firstIndex(of: .coordinatorCancelReturned)!)
  #expect(order.values.filter { $0 == .sourceCancel }.count == 1)
  #expect(order.values.filter { $0 == .sourcePhysicalRelease }.count == 1)
  #expect(fixture.editor.provisionalTexts.isEmpty)
  #expect(fixture.editor.committedTexts.isEmpty)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
  #expect(processing.publishedUpdates.isEmpty)
}

@Test @MainActor
func cancellingBlockedFinishWaitsForSessionDrainBeforePublishingAndStartingAgain()
  async throws
{
  let drainGate = Gate()
  let processing = ProcessingProbe(
    finishBlocksUntilCancel: true,
    drainGate: drainGate
  )
  let fixture = try Fixture(processing: processing)
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  let finishTask = Task { await fixture.coordinator.finish() }
  await processing.waitUntilFinishStarted()
  let cancelTask = Task { await fixture.coordinator.cancel() }
  await drainGate.waitUntilWaiting()

  #expect(events.allSatisfy { $0.terminal == nil })
  #expect(!fixture.coordinator.canConfigureShortcut)
  await fixture.coordinator.start(mode: .smartCapture)
  #expect(processing.beginCount == 1)
  #expect(fixture.coordinator.phase == .finalizing)

  await drainGate.openGate()
  await cancelTask.value
  await finishTask.value

  #expect(events.filter { $0.terminal == .cancelled }.count == 1)
  #expect(fixture.coordinator.phase == .idle)
  #expect(fixture.coordinator.canConfigureShortcut)
  await fixture.coordinator.start(mode: .smartCapture)
  #expect(processing.beginCount == 2)
  await fixture.coordinator.cancel()
}

@Test @MainActor
func absentProcessorPreservesLegacyCleanerPath() async throws {
  let fixture = try Fixture(processing: nil)
  fixture.standard.finalText = "Buy tea"
  fixture.cleaner.result = "Buy tea."

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(fixture.cleaner.calls == 1)
  #expect(fixture.saver.savedTexts == ["Buy tea."])
}

@Test @MainActor
func cancelDuringLegacySourceFinishDoesNotRollbackOrPublishTerminalState()
  async throws
{
  let fixture = try Fixture()
  let finishGate = Gate()
  fixture.standard.finishGate = finishGate
  fixture.standard.finalText = "Legacy finish"
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  let finishTask = Task { await fixture.coordinator.finish() }
  await finishGate.waitUntilWaiting()

  await fixture.coordinator.cancel()

  #expect(fixture.editor.cancelCount == 0)
  #expect(fixture.standard.cancelCount == 0)
  #expect(fixture.coordinator.phase == .finalizing)
  #expect(events.allSatisfy { $0.terminal == nil })

  await finishGate.openGate()
  await finishTask.value
  #expect(fixture.editor.committedTexts == ["Legacy finish"])
}

@Test @MainActor func coordinatorRequestsStandardByDefault() async throws {
  let fixture = try Fixture()

  await fixture.coordinator.start(mode: .smartCapture)

  #expect(fixture.provider.requestedKinds == [.standard])
  #expect(fixture.standard.startCount == 1)
  await fixture.coordinator.cancel()
}

@Test @MainActor func coordinatorForwardsOnlyActiveCaptureLevels() async throws {
  let fixture = try Fixture()
  var levels: [Float] = []
  fixture.coordinator.setLevelObserver { levels.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  fixture.standard.emitLevel(0.42)
  await fixture.coordinator.cancel()
  fixture.standard.emitLevel(0.9)

  #expect(levels == [0.42, 0])
}

@Test @MainActor
func captureFeedbackPublishesListeningBeforeDeliveringEarlyLevel() async throws {
  let fixture = try Fixture()
  let startGate = Gate()
  fixture.standard.startGate = startGate
  var observations: [String] = []
  fixture.coordinator.setEventObserver { event in
    if case .listening = event.phase { observations.append("listening") }
  }
  fixture.coordinator.setLevelObserver { level in
    observations.append("level:\(level)")
  }

  let start = Task { await fixture.coordinator.start(mode: .smartCapture) }
  await startGate.waitUntilWaiting()
  fixture.standard.emitLevel(0.4)

  #expect(observations == ["listening", "level:0.4"])
  #expect(fixture.coordinator.phase == .listening(mode: .smartCapture, engine: .standard))
  #expect(fixture.coordinator.latestRuntimeMeasurements.audioReadyObservedAt != nil)

  await startGate.openGate()
  await start.value
  #expect(observations == ["listening", "level:0.4"])
  await fixture.coordinator.cancel()
}

@Test @MainActor
func captureFeedbackReplaysLatestPreHoldLevelOnce() async throws {
  let threshold = Gate()
  let startGate = Gate()
  let startCompleted = Gate()
  let listening = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.startGate = startGate
  fixture.standard.startCompletionObserver = startCompleted
  var observations: [String] = []
  fixture.coordinator.setEventObserver { event in
    if case .listening = event.phase {
      observations.append("listening")
      Task { await listening.openGate() }
    }
  }
  fixture.coordinator.setLevelObserver { level in
    observations.append("level:\(level)")
  }

  let session = try #require(fixture.coordinator.beginShortcut(editor: nil))
  await threshold.waitUntilWaiting()
  await startGate.waitUntilWaiting()
  fixture.standard.emitLevel(0.2)
  fixture.standard.emitLevel(0.7)
  #expect(observations.isEmpty)

  await threshold.openGate()
  await listening.wait()

  #expect(observations == ["listening", "level:0.7"])
  await startGate.openGate()
  await startCompleted.wait()
  #expect(observations == ["listening", "level:0.7"])
  await fixture.coordinator.cancelShortcut(session)
  await fixture.coordinator.waitForShortcutTerminal(session)
  #expect(observations.filter { $0 == "listening" || $0 == "level:0.7" } == [
    "listening", "level:0.7",
  ])
}

@Test @MainActor
func captureFeedbackHoldThresholdWithoutEvidenceRemainsArming() async throws {
  let threshold = Gate()
  let holdAccepted = Gate()
  let startGate = Gate()
  let cancellationQuieted = Gate()
  let fixture = try Fixture(
    onFocusedProvisionalUpdate: { Task { await holdAccepted.openGate() } },
    holdSleeper: { _ in await threshold.wait() }
  )
  fixture.standard.startGate = startGate
  fixture.coordinator.setLevelObserver { level in
    if level == 0 { Task { await cancellationQuieted.openGate() } }
  }

  let session = try #require(fixture.coordinator.beginShortcut(editor: fixture.editor))
  await threshold.waitUntilWaiting()
  await startGate.waitUntilWaiting()
  await threshold.openGate()
  let provisionalPump = Task { @MainActor in
    while !Task.isCancelled {
      fixture.standard.emitProvisional("hold accepted")
      await Task.yield()
    }
  }
  await holdAccepted.wait()
  provisionalPump.cancel()
  await provisionalPump.value

  #expect(fixture.coordinator.phase == .arming)
  #expect(fixture.coordinator.latestRuntimeMeasurements.audioReadyObservedAt == nil)

  let cancellation = Task { await fixture.coordinator.cancelShortcut(session) }
  await cancellationQuieted.wait()
  await startGate.openGate()
  await cancellation.value
  await fixture.coordinator.waitForShortcutTerminal(session)
}

@Test @MainActor
func captureFeedbackZeroLevelEstablishesReadinessWithoutEnergy() async throws {
  let fixture = try Fixture()
  let startGate = Gate()
  fixture.standard.startGate = startGate
  var levels: [Float] = []
  fixture.coordinator.setLevelObserver { levels.append($0) }

  let start = Task { await fixture.coordinator.start(mode: .smartCapture) }
  await startGate.waitUntilWaiting()
  fixture.standard.emitLevel(0)

  #expect(fixture.coordinator.phase == .listening(mode: .smartCapture, engine: .standard))
  #expect(levels == [0])
  #expect(fixture.coordinator.latestRuntimeMeasurements.audioReadyObservedAt != nil)

  await startGate.openGate()
  await start.value
  await fixture.coordinator.cancel()
}

@Test @MainActor
func captureFeedbackRejectsNonfiniteAndClampsFiniteLevels() async throws {
  let fixture = try Fixture()
  let startGate = Gate()
  fixture.standard.startGate = startGate
  var levels: [Float] = []
  fixture.coordinator.setLevelObserver { levels.append($0) }

  let start = Task { await fixture.coordinator.start(mode: .smartCapture) }
  await startGate.waitUntilWaiting()
  fixture.standard.emitLevel(.nan)
  fixture.standard.emitLevel(.infinity)
  #expect(fixture.coordinator.phase == .arming)
  #expect(levels.isEmpty)
  #expect(fixture.coordinator.latestRuntimeMeasurements.audioReadyObservedAt == nil)

  fixture.standard.emitLevel(-0.5)
  fixture.standard.emitLevel(2)
  #expect(levels == [0, 1])
  #expect(fixture.coordinator.phase == .listening(mode: .smartCapture, engine: .standard))

  await startGate.openGate()
  await start.value
  await fixture.coordinator.cancel()
}

@Test @MainActor
func captureFeedbackSuccessfulStartWithoutLevelPublishesReadiness() async throws {
  let manualClock = ManualDictationClock()
  let fixture = try Fixture(clock: manualClock.clock)
  let observedAt = manualClock.now

  await fixture.coordinator.start(mode: .smartCapture)

  #expect(fixture.coordinator.phase == .listening(mode: .smartCapture, engine: .standard))
  #expect(fixture.coordinator.latestRuntimeMeasurements.audioReadyObservedAt == observedAt)
  await fixture.coordinator.cancel()
}

@Test @MainActor
func captureFeedbackCancellationQuietsImmediatelyAndRejectsLateLevels() async throws {
  let fixture = try Fixture()
  let startGate = Gate()
  fixture.standard.startGate = startGate
  var levels: [Float] = []
  fixture.coordinator.setLevelObserver { levels.append($0) }

  let start = Task { await fixture.coordinator.start(mode: .smartCapture) }
  await startGate.waitUntilWaiting()
  fixture.standard.emitLevel(0.5)
  await fixture.coordinator.cancel()

  #expect(levels == [0.5, 0])
  fixture.standard.emitLevel(0.9)
  #expect(levels == [0.5, 0])

  await startGate.openGate()
  await start.value
  #expect(fixture.coordinator.phase == .idle)
}

@Test @MainActor
func captureFeedbackPhysicalReleaseBeforeHoldCannotPublishListening() async throws {
  let threshold = Gate()
  let holdAccepted = Gate()
  let startCompleted = Gate()
  let fixture = try Fixture(
    onFocusedProvisionalUpdate: { Task { await holdAccepted.openGate() } },
    holdSleeper: { _ in await threshold.wait() }
  )
  fixture.standard.startCompletionObserver = startCompleted
  let press = ContinuousClock().now
  var phases: [DictationPhase] = []
  fixture.coordinator.setEventObserver { phases.append($0.phase) }
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    physicalGesture: .init(pressedAt: press)
  ))
  await threshold.waitUntilWaiting()
  await startCompleted.wait()
  fixture.standard.emitLevel(0.6)
  let release = DictationPhysicalGesture(
    pressedAt: press,
    releasedAt: press.advanced(by: .milliseconds(200))
  )
  fixture.coordinator.recordPhysicalRelease(session, physicalGesture: release)

  await threshold.openGate()
  let provisionalPump = Task { @MainActor in
    while !Task.isCancelled {
      fixture.standard.emitProvisional("hold accepted")
      await Task.yield()
    }
  }
  await holdAccepted.wait()
  provisionalPump.cancel()
  await provisionalPump.value

  #expect(fixture.coordinator.phase == .arming)
  #expect(!phases.contains { if case .listening = $0 { true } else { false } })
  await fixture.coordinator.cancelShortcut(session)
}

@Test @MainActor
func captureFeedbackFailureObserverCannotReenterWithLiveEnergy() async throws {
  let fixture = try Fixture()
  let terminal = Gate()
  var levels: [Float] = []
  fixture.coordinator.setLevelObserver { levels.append($0) }
  fixture.coordinator.setEventObserver { event in
    if case .failed = event.phase {
      fixture.standard.emitLevel(0.9)
    }
    if event.terminal != nil {
      Task { await terminal.openGate() }
    }
  }

  await fixture.coordinator.start(mode: .smartCapture)
  fixture.standard.emitLevel(0.4)
  fixture.standard.emitFailure(TestError.failed)
  await terminal.wait()

  #expect(levels == [0.4, 0])
}

@Test @MainActor
func captureFeedbackStaleCaptureCannotReadyANewCapture() async throws {
  let fixture = try Fixture()
  var levels: [Float] = []
  fixture.coordinator.setLevelObserver { levels.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.cancel()
  levels.removeAll()

  let startGate = Gate()
  fixture.standard.startGate = startGate
  let secondStart = Task { await fixture.coordinator.start(mode: .smartCapture) }
  await startGate.waitUntilWaiting()
  fixture.standard.emitLevel(fromCaptureAt: 0, value: 0.8)
  #expect(fixture.coordinator.phase == .arming)
  #expect(levels.isEmpty)

  fixture.standard.emitLevel(fromCaptureAt: 1, value: 0.3)
  #expect(fixture.coordinator.phase == .listening(mode: .smartCapture, engine: .standard))
  #expect(levels == [0.3])

  await startGate.openGate()
  await secondStart.value
  await fixture.coordinator.cancel()
}

@Test @MainActor
func captureFeedbackProcessingPathPublishesListeningBeforeSynchronousLevel() async throws {
  let processing = ProcessingProbe(synchronousLevel: 0.25)
  let fixture = try Fixture(processing: processing)
  var observations: [String] = []
  fixture.coordinator.setEventObserver { event in
    if case .listening = event.phase { observations.append("listening") }
  }
  fixture.coordinator.setLevelObserver { level in
    observations.append("level:\(level)")
  }

  await fixture.coordinator.start(mode: .smartCapture)

  #expect(observations == ["listening", "level:0.25"])
  await fixture.coordinator.cancel()
}

@Test @MainActor
func captureFeedbackProcessingPathReplaysPreHoldLevel() async throws {
  let threshold = Gate()
  let beginGate = Gate()
  let beginCompleted = Gate()
  let listening = Gate()
  let processing = ProcessingProbe(
    synchronousLevel: 0.35,
    beginGate: beginGate,
    beginCompletionObserver: beginCompleted
  )
  let fixture = try Fixture(
    processing: processing,
    holdSleeper: { _ in await threshold.wait() }
  )
  var observations: [String] = []
  fixture.coordinator.setEventObserver { event in
    if case .listening = event.phase {
      observations.append("listening")
      Task { await listening.openGate() }
    }
  }
  fixture.coordinator.setLevelObserver { level in
    observations.append("level:\(level)")
  }

  let session = try #require(fixture.coordinator.beginShortcut(editor: nil))
  await threshold.waitUntilWaiting()
  await beginGate.waitUntilWaiting()
  #expect(observations.isEmpty)

  await threshold.openGate()
  await listening.wait()

  #expect(observations == ["listening", "level:0.35"])
  await beginGate.openGate()
  await beginCompleted.wait()
  await fixture.coordinator.cancelShortcut(session)
  await fixture.coordinator.waitForShortcutTerminal(session)
}

@Test @MainActor
func captureFeedbackHeldStartupFailureCannotRegainListeningAtThreshold() async throws {
  let threshold = Gate()
  let startObserved = Gate()
  let terminal = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.startError = TestError.failed
  fixture.standard.onStart = { Task { await startObserved.openGate() } }
  var phases: [DictationPhase] = []
  fixture.coordinator.setEventObserver { event in
    phases.append(event.phase)
    if event.terminal != nil { Task { await terminal.openGate() } }
  }

  _ = try #require(fixture.coordinator.beginShortcut(editor: nil))
  await threshold.waitUntilWaiting()
  await startObserved.wait()
  await threshold.openGate()
  await terminal.wait()

  #expect(!phases.contains { if case .listening = $0 { true } else { false } })
  guard case .failed = fixture.coordinator.phase else {
    Issue.record("Expected deferred startup failure after hold acceptance")
    return
  }
}

@Test @MainActor
func processingPathForwardsOnlyActiveCaptureLevels() async throws {
  let processing = ProcessingProbe(synchronousLevel: 0.25)
  let fixture = try Fixture(processing: processing)
  var levels: [Float] = []
  fixture.coordinator.setLevelObserver { levels.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  processing.emitLevel(0.5)
  await fixture.coordinator.cancel()
  processing.emitLevel(0.9)

  #expect(levels == [0.25, 0.5, 0])
}

@Test @MainActor func failedStartResetsTheLevel() async throws {
  let fixture = try Fixture()
  fixture.standard.startError = TestError.failed
  var levels: [Float] = []
  fixture.coordinator.setLevelObserver { levels.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)

  #expect(levels == [0])
}

@Test @MainActor
func enhancedSpeechStartupLegacyPathHandlesLiveFailureWithoutAnotherKeyPress() async throws {
  let fixture = try Fixture(preferred: .enhancedLocal)
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  fixture.enhanced.emitFailure(TestError.failed)
  for _ in 0..<50 where !fixture.coordinator.canConfigureShortcut {
    await Task.yield()
  }

  let terminal = try #require(events.last { $0.terminal != nil })
  guard case .failed = terminal.terminal else {
    Issue.record("Expected terminal live-source failure")
    return
  }
  #expect(terminal.context?.failureStage == .capture)
  #expect(fixture.enhanced.cancelCount == 1)
  #expect(fixture.enhanced.releaseCount == 1)
}

@Test @MainActor
func dictationDiagnosticsLegacyLiveSourceFailureRetainsTypedEngineCategory() async throws {
  let fixture = try Fixture(preferred: .enhancedLocal)

  await fixture.coordinator.start(mode: .smartCapture)
  fixture.enhanced.measurements = DictationRuntimeMeasurements(failure: .bufferLimit)
  fixture.enhanced.emitFailure(TestError.failed)
  for _ in 0..<50 where !fixture.coordinator.canConfigureShortcut {
    await Task.yield()
  }

  #expect(fixture.coordinator.latestRuntimeDiagnostics.failure == .bufferLimit)
}

@Test @MainActor
func enhancedSpeechStartupSynchronousLegacyFailureStaysFailedUntilDrain() async throws {
  let drainGate = Gate()
  let fixture = try Fixture(preferred: .enhancedLocal)
  fixture.enhanced.releaseGate = drainGate
  fixture.enhanced.onStart = {
    fixture.enhanced.emitFailure(TestError.failed)
  }
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  await drainGate.waitUntilWaiting()

  guard case .failed = fixture.coordinator.phase else {
    Issue.record("Expected live source failure to remain visible during drain")
    await drainGate.openGate()
    return
  }
  #expect(events.contains { $0.terminal == nil && $0.context?.failureStage == .capture })
  #expect(!fixture.coordinator.canConfigureShortcut)

  await drainGate.openGate()
  for _ in 0..<50 where !fixture.coordinator.canConfigureShortcut {
    await Task.yield()
  }
  #expect(fixture.enhanced.cancelCount == 1)
  #expect(fixture.enhanced.releaseCount == 1)
}

@Test @MainActor func enhancedCaptureStaysBoundToItsSelectedEngine() async throws {
  let fixture = try Fixture(preferred: .enhancedLocal)
  fixture.enhanced.finalText = "Plan lunch"

  await fixture.coordinator.start(mode: .smartCapture)
  fixture.preferred = .standard
  await fixture.coordinator.finish()

  #expect(fixture.provider.requestedKinds == [.enhancedLocal])
  #expect(fixture.enhanced.startCount == 1)
  #expect(fixture.enhanced.finishCount == 1)
  #expect(fixture.standard.startCount == 0)
}

@Test @MainActor func failedStartNeverFailsOverMidCaptureAndChangesNextPreference() async throws {
  let fixture = try Fixture(preferred: .enhancedLocal)
  fixture.enhanced.startError = TestError.failed
  fixture.enhanced.onStart = { fixture.preferred = .standard }

  await fixture.coordinator.start(mode: .smartCapture)

  #expect(fixture.provider.requestedKinds == [.enhancedLocal])
  #expect(fixture.standard.startCount == 0)
  #expect(fixture.preferred == .standard)
  #expect(fixture.enhanced.releaseCount == 1)

  await fixture.coordinator.start(mode: .smartCapture)
  #expect(fixture.provider.requestedKinds == [.enhancedLocal, .standard])
  await fixture.coordinator.cancel()
}

@Test @MainActor func shortShortcutHoldDrainsCaptureStartedAtPress() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  let press = ContinuousClock().now

  let session = try #require(fixture.coordinator.beginShortcut(
    editor: nil,
    physicalGesture: .init(pressedAt: press)
  ))
  await threshold.waitUntilWaiting()
  for _ in 0..<100 where fixture.standard.startCount == 0 { await Task.yield() }
  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(
      pressedAt: press,
      releasedAt: press.advanced(by: .milliseconds(179))
    )
  )
  await threshold.openGate()
  await Task.yield()

  #expect(fixture.provider.requestedKinds == [.standard])
  #expect(fixture.standard.startCount == 1)
  #expect(fixture.standard.cancelCount == 1)
  #expect(fixture.standard.releaseCount == 1)
  #expect(fixture.editor.beginCount == 0)
}

@Test @MainActor func shortcutStartsAtThresholdWhileHeldAndReleaseFinalizes() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.finalText = "Held dictation"
  let press = ContinuousClock().now

  let session = try #require(fixture.coordinator.beginShortcut(
    editor: nil,
    physicalGesture: .init(pressedAt: press)
  ))
  #expect(fixture.coordinator.phase == .arming)
  await threshold.waitUntilWaiting()
  await threshold.openGate()
  #expect(await waitForListening(fixture.coordinator, timeout: .seconds(1)))

  #expect(fixture.standard.startCount == 1)
  #expect(fixture.coordinator.phase == .listening(mode: .smartCapture, engine: .standard))

  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(
      pressedAt: press,
      releasedAt: press.advanced(by: .milliseconds(200))
    )
  )

  #expect(fixture.standard.finishCount == 1)
  #expect(fixture.saver.savedTexts == ["Held dictation"])
}

@Test @MainActor func handsFreeShortcutStartsWithoutTheHoldThreshold() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.finalText = "Hands free"

  let session = try #require(fixture.coordinator.beginHandsFreeShortcut(
    editor: nil,
    destination: nil
  ))

  #expect(await waitForListening(fixture.coordinator, timeout: .seconds(1)))
  #expect(fixture.coordinator.phase == .listening(
    mode: .smartCapture,
    engine: .standard
  ))
  await fixture.coordinator.finishHandsFreeShortcut(
    session,
    stopOrigin: .handsFreeKeyPress(ContinuousClock().now)
  )
  await fixture.coordinator.waitForShortcutTerminal(session)
  #expect(fixture.saver.savedTexts == ["Hands free"])
}

@Test @MainActor func handsFreeShortcutFinishAndCancelRequireTheOwnedSession() async throws {
  let fixture = try Fixture()
  let session = try #require(fixture.coordinator.beginHandsFreeShortcut(
    editor: nil,
    destination: nil
  ))
  let foreignSession = DictationShortcutSession(id: UUID())

  #expect(await waitForListening(fixture.coordinator, timeout: .seconds(1)))
  await fixture.coordinator.finishHandsFreeShortcut(
    foreignSession,
    stopOrigin: .handsFreeKeyPress(ContinuousClock().now)
  )
  await fixture.coordinator.cancelShortcut(foreignSession)

  #expect(fixture.coordinator.phase == .listening(
    mode: .smartCapture,
    engine: .standard
  ))
  await fixture.coordinator.cancelShortcut(session)
  await fixture.coordinator.waitForShortcutTerminal(session)
  #expect(fixture.saver.savedTexts.isEmpty)
}

@Test @MainActor func handsFreeShortcutRejectsToolbarCapture() async throws {
  let fixture = try Fixture()
  await fixture.coordinator.start(mode: .smartCapture)

  let session = fixture.coordinator.beginHandsFreeShortcut(
    editor: nil,
    destination: nil
  )

  #expect(session == nil)
  #expect(fixture.coordinator.phase == .listening(
    mode: .smartCapture,
    engine: .standard
  ))
  await fixture.coordinator.cancel()
}

@Test @MainActor func handsFreeShortcutRejectsRecoveryInFlight() async throws {
  let gate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "First capture"
  fixture.saver.undoGate = gate

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let recovery = Task { await fixture.coordinator.performRecoveryAction() }
  await gate.waitUntilWaiting()

  let session = fixture.coordinator.beginHandsFreeShortcut(
    editor: nil,
    destination: nil
  )

  #expect(session == nil)
  await gate.openGate()
  #expect(await recovery.value == .completed)
}

@Test @MainActor func handsFreeShortcutRejectsAnArmedHold() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  let holdSession = try #require(fixture.coordinator.beginShortcut(editor: nil))
  await threshold.waitUntilWaiting()

  let handsFreeSession = fixture.coordinator.beginHandsFreeShortcut(
    editor: nil,
    destination: nil
  )

  #expect(handsFreeSession == nil)
  await fixture.coordinator.cancelShortcut(holdSession)
}

@Test @MainActor func handsFreeShortcutRejectsAnotherHandsFreeSession() async throws {
  let fixture = try Fixture()
  let session = try #require(fixture.coordinator.beginHandsFreeShortcut(
    editor: nil,
    destination: nil
  ))

  let secondSession = fixture.coordinator.beginHandsFreeShortcut(
    editor: nil,
    destination: nil
  )

  #expect(secondSession == nil)
  await fixture.coordinator.cancelShortcut(session)
}

@MainActor
private func waitForListening(
  _ coordinator: DictationCoordinator,
  timeout: Duration
) async -> Bool {
  let clock = ContinuousClock()
  let deadline = clock.now.advanced(by: timeout)
  while clock.now < deadline {
    if case .listening = coordinator.phase { return true }
    try? await Task.sleep(for: .milliseconds(10))
  }
  if case .listening = coordinator.phase { return true }
  return false
}

private func waitForCompletion(
  _ probe: CompletionProbe,
  timeout: Duration
) async -> Bool {
  let clock = ContinuousClock()
  let deadline = clock.now.advanced(by: timeout)
  while clock.now < deadline {
    if await probe.isComplete { return true }
    try? await Task.sleep(for: .milliseconds(10))
  }
  return await probe.isComplete
}

@Test @MainActor func externallyAllocatedHandsFreeSessionKeepsStableContextThroughTerminal()
  async throws
{
  let fixture = try Fixture()
  fixture.standard.finalText = "Hands free context"
  let session = DictationShortcutSession(id: UUID())
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  #expect(fixture.coordinator.beginHandsFreeShortcut(
    session: session,
    editor: nil,
    destination: nil
  ))
  #expect(await waitForListening(fixture.coordinator, timeout: .seconds(1)))
  await fixture.coordinator.finishHandsFreeShortcut(session)
  await fixture.coordinator.waitForShortcutTerminal(session)

  #expect(!events.isEmpty)
  #expect(events.allSatisfy {
    $0.context?.sessionID == session.id
      && $0.context?.mode == .smartCapture
  })
  #expect(events.last?.context?.sessionID == session.id)
}

@Test @MainActor func externallyAllocatedHoldSessionNormalizesModeBeforeArming()
  async throws
{
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.finalText = "Held context"
  let session = DictationShortcutSession(id: UUID())
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  #expect(fixture.coordinator.beginShortcut(
    session: session,
    editor: fixture.editor,
    destination: fixture.inbox
  ))
  #expect(events.first?.context?.sessionID == session.id)
  #expect(events.first?.context?.mode == .focused)
  await threshold.waitUntilWaiting()
  await threshold.openGate()
  #expect(await waitForListening(fixture.coordinator, timeout: .seconds(1)))
  await fixture.coordinator.endShortcut(session)
  await fixture.coordinator.waitForShortcutTerminal(session)

  #expect(events.allSatisfy {
    $0.context?.sessionID == session.id
      && $0.context?.mode == .focused
  })
}

@Test @MainActor func smartPipelinePublishesSavingContextBeforeSaveReceipt()
  async throws
{
  let saveGate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "Save boundary"
  fixture.saver.saveGate = saveGate
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  await saveGate.waitUntilWaiting()

  let saveIndex = try #require(events.firstIndex {
    $0.context?.pipelineStage == .save && $0.terminal == nil
  })
  #expect(events[saveIndex].phase == .routing)
  #expect(!events[..<saveIndex].contains {
    if case .saved = $0.terminal { return true }
    return false
  })

  await saveGate.openGate()
  await finishing.value
  #expect(events.last?.context?.pipelineStage == .save)
  #expect(events.last?.context?.failureStage == nil)
}

@Test @MainActor func focusedPipelinePublishesSavingContextBeforeFlushReceipt()
  async throws
{
  let flushGate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "Focused save boundary"
  fixture.saver.flushGate = flushGate
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  let finishing = Task { await fixture.coordinator.finish() }
  await flushGate.waitUntilWaiting()

  let saveIndex = try #require(events.firstIndex {
    $0.context?.pipelineStage == .save && $0.terminal == nil
  })
  #expect(events[saveIndex].phase == .cleaning)
  #expect(!events[..<saveIndex].contains {
    if case .saved = $0.terminal { return true }
    return false
  })

  await flushGate.openGate()
  await finishing.value
  #expect(events.last?.context?.pipelineStage == .save)
}

@Test @MainActor func cleanupFallbackContextSurvivesRoutingSavingAndTerminal()
  async throws
{
  let saveGate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "Raw fallback"
  fixture.cleaner.error = TestError.failed
  fixture.saver.saveGate = saveGate
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  await saveGate.waitUntilWaiting()

  #expect(events.contains {
    $0.phase == .routing
      && $0.context?.cleanupOutcome == .usedRaw
      && $0.context?.pipelineStage == .organize
  })
  #expect(events.contains {
    $0.context?.pipelineStage == .save
      && $0.context?.cleanupOutcome == .usedRaw
      && $0.terminal == nil
  })

  await saveGate.openGate()
  await finishing.value
  #expect(events.last?.context?.cleanupOutcome == .usedRaw)
  #expect(events.last?.terminal == .saved(
    mode: .smartCapture,
    cleanup: .usedRaw,
    destination: fixture.inbox
  ))
}

@Test @MainActor func terminalFailuresIdentifyCaptureOrSaveStageWithoutErrorParsing()
  async throws
{
  let providerFailure = try Fixture()
  providerFailure.provider.engines.removeValue(forKey: .standard)
  var providerEvents: [DictationCoordinatorEvent] = []
  providerFailure.coordinator.setEventObserver { providerEvents.append($0) }
  await providerFailure.coordinator.start(mode: .smartCapture)
  #expect(providerEvents.last?.context?.pipelineStage == .capture)
  #expect(providerEvents.last?.context?.failureStage == .capture)

  let startFailure = try Fixture()
  startFailure.standard.startError = TestError.failed
  var startEvents: [DictationCoordinatorEvent] = []
  startFailure.coordinator.setEventObserver { startEvents.append($0) }
  await startFailure.coordinator.start(mode: .smartCapture)
  #expect(startEvents.last?.context?.failureStage == .capture)

  let finishFailure = try Fixture()
  finishFailure.standard.finishError = TestError.failed
  var finishEvents: [DictationCoordinatorEvent] = []
  finishFailure.coordinator.setEventObserver { finishEvents.append($0) }
  await finishFailure.coordinator.start(mode: .smartCapture)
  await finishFailure.coordinator.finish()
  #expect(finishEvents.last?.context?.failureStage == .capture)

  let noSpeech = try Fixture()
  noSpeech.standard.finalText = nil
  var noSpeechEvents: [DictationCoordinatorEvent] = []
  noSpeech.coordinator.setEventObserver { noSpeechEvents.append($0) }
  await noSpeech.coordinator.start(mode: .smartCapture)
  await noSpeech.coordinator.finish()
  #expect(noSpeechEvents.last?.terminal == .noSpeech)
  #expect(noSpeechEvents.last?.context?.failureStage == .capture)

  let focusedSaveFailure = try Fixture()
  focusedSaveFailure.standard.finalText = "Commit it"
  focusedSaveFailure.saver.flushError = TestError.failed
  var focusedSaveEvents: [DictationCoordinatorEvent] = []
  focusedSaveFailure.coordinator.setEventObserver { focusedSaveEvents.append($0) }
  await focusedSaveFailure.coordinator.start(
    mode: .focused,
    editor: focusedSaveFailure.editor
  )
  await focusedSaveFailure.coordinator.finish()
  #expect(focusedSaveEvents.last?.context?.pipelineStage == .save)
  #expect(focusedSaveEvents.last?.context?.failureStage == .save)

  let smartSaveFailure = try Fixture()
  smartSaveFailure.standard.finalText = "Save it"
  smartSaveFailure.saver.saveError = TestError.failed
  var smartSaveEvents: [DictationCoordinatorEvent] = []
  smartSaveFailure.coordinator.setEventObserver { smartSaveEvents.append($0) }
  await smartSaveFailure.coordinator.start(mode: .smartCapture)
  await smartSaveFailure.coordinator.finish()
  #expect(smartSaveEvents.last?.context?.pipelineStage == .save)
  #expect(smartSaveEvents.last?.context?.failureStage == .save)
}

@Test @MainActor
func focusedAndSmartSaveFailuresCarryTypedRecoveryProvenance() async throws {
  let insertion = try Fixture(historyEnabled: false)
  insertion.standard.finalText = "Recover this insertion"
  insertion.editor.commitResult = false
  var insertionEvents: [DictationCoordinatorEvent] = []
  insertion.coordinator.setEventObserver { insertionEvents.append($0) }
  await insertion.coordinator.start(mode: .focused, editor: insertion.editor)
  await insertion.coordinator.finish()

  #expect(insertionEvents.last?.context?.failureProvenance == .insertion)
  let insertionCapsule = DictationRuntime.capsuleContext(
    for: try #require(insertionEvents.last)
  )
  #expect(insertionCapsule.failureProvenance == .insertion)
  #expect(insertionCapsule.failureKind == .save)
  #expect(FleckErrorKind.resolve(context: insertionCapsule, action: .copy) == .insertion)
  #expect(insertion.coordinator.recoveryAction == .copy)
  #expect(insertion.coordinator.copyableTranscript == "Recover this insertion")

  let persistence = try Fixture(historyEnabled: false)
  persistence.standard.finalText = "Recover this save"
  persistence.saver.flushError = TestError.failed
  var persistenceEvents: [DictationCoordinatorEvent] = []
  persistence.coordinator.setEventObserver { persistenceEvents.append($0) }
  await persistence.coordinator.start(mode: .focused, editor: persistence.editor)
  await persistence.coordinator.finish()

  #expect(persistenceEvents.last?.context?.failureProvenance == .persistence)
  let persistenceCapsule = DictationRuntime.capsuleContext(
    for: try #require(persistenceEvents.last)
  )
  #expect(persistenceCapsule.failureProvenance == .persistence)
  #expect(persistenceCapsule.failureKind == .save)
  #expect(FleckErrorKind.resolve(context: persistenceCapsule, action: .copy) == .save)
  #expect(
    DictationCapsulePresentation(
      status: persistenceCapsule.status,
      context: persistenceCapsule
    ).visibleText == "Couldn’t save"
  )
  #expect(persistence.coordinator.recoveryAction == .copy)
  #expect(persistence.coordinator.copyableTranscript == "Recover this save")

  let smartSave = try Fixture(historyEnabled: false)
  smartSave.standard.finalText = "Recover this smart save"
  smartSave.saver.saveError = TestError.failed
  var smartSaveEvents: [DictationCoordinatorEvent] = []
  smartSave.coordinator.setEventObserver { smartSaveEvents.append($0) }
  await smartSave.coordinator.start(mode: .smartCapture)
  await smartSave.coordinator.finish()

  #expect(smartSaveEvents.last?.context?.failureProvenance == .persistence)
  let smartSaveCapsule = DictationRuntime.capsuleContext(
    for: try #require(smartSaveEvents.last)
  )
  #expect(smartSaveCapsule.failureProvenance == .persistence)
  #expect(smartSaveCapsule.failureKind == .save)
  #expect(FleckErrorKind.resolve(context: smartSaveCapsule, action: .copy) == .save)
  #expect(
    DictationCapsulePresentation(
      status: smartSaveCapsule.status,
      context: smartSaveCapsule
    ).visibleText == "Couldn’t save"
  )
  #expect(smartSave.coordinator.recoveryAction == .copy)
  #expect(smartSave.coordinator.copyableTranscript == "Recover this smart save")
}

@Test @MainActor
func cleanedSmartCaptureKeepsUndoRecoveryAfterTerminalSuccess() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Quiet clean success"
  var recoveryAtTerminal: DictationRecoveryAction?
  fixture.coordinator.setEventObserver { event in
    if event.terminal != nil {
      recoveryAtTerminal = fixture.coordinator.recoveryAction
    }
  }

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(fixture.coordinator.phase == .saved(fixture.inbox))
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(recoveryAtTerminal == .undo)
}

@Test @MainActor func finishingHandsFreeDuringEngineStartupCancelsWithoutNoSpeech()
  async throws
{
  let startGate = Gate()
  let fixture = try Fixture()
  fixture.standard.startGate = startGate
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }
  let session = try #require(fixture.coordinator.beginHandsFreeShortcut(
    editor: nil,
    destination: nil
  ))
  #expect(await waitForListening(fixture.coordinator, timeout: .milliseconds(50)) == false)
  await fixture.coordinator.finishHandsFreeShortcut(session)
  await startGate.openGate()
  await fixture.coordinator.waitForShortcutTerminal(session)

  #expect(fixture.standard.finishCount == 0)
  #expect(events.last?.terminal == .cancelled)
  #expect(!events.contains { $0.terminal == .noSpeech })
  #expect(!events.contains { $0.terminal == .failed("No speech detected.") })
}

@Test @MainActor func finishingHandsFreeDuringProviderStartupCancelsWithoutNoSpeech()
  async throws
{
  let providerGate = Gate()
  let fixture = try Fixture()
  fixture.provider.gate = providerGate
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }
  let session = try #require(fixture.coordinator.beginHandsFreeShortcut(
    editor: nil,
    destination: nil
  ))
  await fixture.provider.waitUntilRequested()

  await fixture.coordinator.finishHandsFreeShortcut(session)
  await providerGate.openGate()
  await fixture.coordinator.waitForShortcutTerminal(session)

  #expect(fixture.standard.startCount == 0)
  #expect(fixture.standard.finishCount == 0)
  #expect(events.last?.terminal == .cancelled)
  #expect(!events.contains { $0.terminal == .noSpeech })
}

@Test @MainActor func heldShortcutPublishesEachPhaseExactlyOnceInOrder() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.finalText = "Held dictation"
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }
  let press = ContinuousClock().now

  let session = try #require(fixture.coordinator.beginShortcut(
    editor: nil,
    physicalGesture: .init(pressedAt: press)
  ))
  await threshold.waitUntilWaiting()
  await threshold.openGate()
  for _ in 0..<20 {
    if case .listening = fixture.coordinator.phase { break }
    await Task.yield()
  }
  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(
      pressedAt: press,
      releasedAt: press.advanced(by: .milliseconds(200))
    )
  )

  #expect(events.map(\.phase) == [
    .arming,
    .listening(mode: .smartCapture, engine: .standard),
    .finalizing,
    .cleaning,
    .routing,
    .routing,
    .saved(fixture.inbox),
  ])
  #expect(events.last?.terminal == .saved(
    mode: .smartCapture,
    cleanup: .cleaned,
    destination: fixture.inbox
  ))
  #expect(events.last?.context?.pipelineStage == .save)
}

@Test @MainActor func shortcutChoosesFocusedOnlyForActiveFleckEditor() async throws {
  let focusedThreshold = Gate()
  let focused = try Fixture(holdSleeper: { _ in await focusedThreshold.wait() })

  focused.coordinator.beginShortcut(editor: focused.editor)
  await focusedThreshold.waitUntilWaiting()
  await focusedThreshold.openGate()
  for _ in 0..<20 {
    if case .listening = focused.coordinator.phase { break }
    await Task.yield()
  }

  #expect(focused.coordinator.phase == .listening(mode: .focused, engine: .standard))
  #expect(focused.editor.beginCount == 1)
  await focused.coordinator.cancel()

  let smartThreshold = Gate()
  let smart = try Fixture(holdSleeper: { _ in await smartThreshold.wait() })
  smart.coordinator.beginShortcut(editor: nil)
  await smartThreshold.waitUntilWaiting()
  await smartThreshold.openGate()
  for _ in 0..<20 {
    if case .listening = smart.coordinator.phase { break }
    await Task.yield()
  }

  #expect(smart.coordinator.phase == .listening(mode: .smartCapture, engine: .standard))
  #expect(smart.editor.beginCount == 0)
  await smart.coordinator.cancel()
}

@Test @MainActor func ignoresSecondActivationWhileAlreadyActive() async throws {
  let fixture = try Fixture()

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)

  #expect(fixture.provider.requestedKinds == [.standard])
  #expect(fixture.editor.beginCount == 0)
  await fixture.coordinator.cancel()
}

@Test @MainActor func cancelRestoresFocusedEditorAndCreatesNoHistory() async throws {
  let fixture = try Fixture()

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  fixture.standard.emitProvisional("A draft")
  await fixture.coordinator.cancel()

  #expect(fixture.editor.provisionalTexts == ["A draft"])
  #expect(fixture.editor.cancelCount == 1)
  #expect(try await fixture.history.list().isEmpty)
  #expect(fixture.standard.cancelCount == 1)
  #expect(fixture.standard.releaseCount == 1)
}

@Test @MainActor func noSpeechDoesNotInsertOrCreateHistory() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = nil

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
  #expect(fixture.standard.releaseCount == 1)
}

@Test @MainActor
func processingBackedNoSpeechPublishesNoSpeechWithCaptureProvenance() async throws {
  let processing = ProcessingProbe(
    finishError: StreamingDictationProcessorError.noSpeech
  )
  let fixture = try Fixture(processing: processing)
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let terminal = try #require(events.last { $0.terminal != nil })
  #expect(terminal.phase == .failed("No speech detected."))
  #expect(terminal.terminal == .noSpeech)
  #expect(terminal.context?.pipelineStage == .capture)
  #expect(terminal.context?.failureStage == .capture)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
}

@Test @MainActor
func processingFinalizationFailurePublishesCaptureProvenance() async throws {
  let processing = ProcessingProbe(finishError: TestError.failed)
  let fixture = try Fixture(processing: processing)
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let terminal = try #require(events.last { $0.terminal != nil })
  #expect(terminal.context?.pipelineStage == .capture)
  #expect(terminal.context?.failureStage == .capture)
}

@Test @MainActor
func enhancedSpeechStartupPublishesLiveSourceFailureButRetainsCaptureUntilDrain() async throws {
  let drainGate = Gate()
  let processing = ProcessingProbe(drainGate: drainGate)
  let fixture = try Fixture(processing: processing)
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  await processing.emitFailure(TestError.failed)
  for _ in 0..<20 { await Task.yield() }

  guard case .failed = fixture.coordinator.phase else {
    Issue.record("Expected a prompt nonterminal source failure")
    await drainGate.openGate()
    await fixture.coordinator.cancel()
    return
  }
  #expect(events.last?.terminal == nil)
  #expect(!fixture.coordinator.canConfigureShortcut)
  #expect(processing.sessionCancelCount == 1)
  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  #expect(processing.beginCount == 1)

  await drainGate.openGate()
  await fixture.coordinator.waitForTerminal()

  let terminal = try #require(events.last { $0.terminal != nil })
  guard case .failed = terminal.terminal else {
    Issue.record("Expected terminal failure after drain")
    return
  }
  #expect(terminal.context?.failureStage == .capture)
  #expect(fixture.coordinator.canConfigureShortcut)
  #expect(fixture.coordinator.latestRuntimeMeasurements.failure == .sourceFailure)
}

@Test @MainActor
func enhancedSpeechStartupCancellationWinsCompetingLiveSourceFailure() async throws {
  let drainGate = Gate()
  let processing = ProcessingProbe(drainGate: drainGate)
  let fixture = try Fixture(processing: processing)
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  await processing.emitFailure(TestError.failed)
  for _ in 0..<50 where processing.sessionCancelCount == 0 { await Task.yield() }
  let cancellation = Task { @MainActor in await fixture.coordinator.cancel() }
  for _ in 0..<20 { await Task.yield() }
  await drainGate.openGate()
  await cancellation.value
  await fixture.coordinator.waitForTerminal()

  #expect(events.last?.terminal == .cancelled)
  #expect(events.last?.phase == .idle)
  #expect(fixture.coordinator.canConfigureShortcut)
  #expect(processing.sessionCancelCount == 1)
}

@Test @MainActor
func processingResultContextMismatchPublishesCaptureProvenance() async throws {
  let mismatchedContext = try coordinatorDictionaryContext(
    captureID: UUID(),
    generation: 99
  )
  let processing = ProcessingProbe(result: processingResult(
    processingResult("Mismatched context"),
    pinnedTo: mismatchedContext
  ))
  let fixture = try Fixture(processing: processing)
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let terminal = try #require(events.last { $0.terminal != nil })
  #expect(terminal.context?.pipelineStage == .capture)
  #expect(terminal.context?.failureStage == .capture)
  #expect(fixture.coordinator.latestRuntimeMeasurements.outcome == .failed)
  #expect(fixture.coordinator.latestRuntimeMeasurements.failure == .processingFailure)
}

@Test @MainActor func nonemptyFinalCreatesPendingHistoryBeforeCleanup() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Buy tea"
  fixture.cleaner.onClean = {
    let records = try await fixture.history.list()
    #expect(records.count == 1)
    #expect(records[0].rawTranscript == "Buy tea")
    #expect(records[0].cleanupOutcome == .pending)
    #expect(records[0].insertionOutcome == .pending)
    return "Buy tea."
  }

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let record = try #require(await fixture.history.list().first)
  #expect(record.cleanedTranscript == "Buy tea.")
  #expect(record.cleanupOutcome == .cleaned)
  #expect(record.insertionOutcome == .saved)
}

@Test @MainActor func cleanupFailureUsesRawTranscript() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Do not cancel 2 meetings"
  fixture.cleaner.error = TestError.failed

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(fixture.saver.savedTexts == ["Do not cancel 2 meetings"])
  let record = try #require(await fixture.history.list().first)
  #expect(record.cleanedTranscript == nil)
  #expect(record.cleanupOutcome == .usedRaw)
}

@Test @MainActor func coordinatorObserverPublishesEveryProcessingPhaseAndCleanedSmartOutcome()
  async throws
{
  let fixture = try Fixture()
  fixture.standard.finalText = "raw"
  fixture.cleaner.result = "Clean."
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(events.map(\.phase).contains(.arming))
  #expect(events.map(\.phase).contains(.listening(mode: .smartCapture, engine: .standard)))
  #expect(events.map(\.phase).contains(.finalizing))
  #expect(events.map(\.phase).contains(.cleaning))
  #expect(events.map(\.phase).contains(.routing))
  #expect(events.last?.phase == .saved(fixture.inbox))
  #expect(events.last?.terminal == .saved(
    mode: .smartCapture,
    cleanup: .cleaned,
    destination: fixture.inbox
  ))
  #expect(events.last?.context?.pipelineStage == .save)
}

@Test @MainActor func coordinatorObserverDistinguishesFocusedRawFallbackAndFailure() async throws {
  let focused = try Fixture()
  focused.standard.finalText = "raw"
  focused.cleaner.error = TestError.failed
  var focusedEvents: [DictationCoordinatorEvent] = []
  focused.coordinator.setEventObserver { focusedEvents.append($0) }

  await focused.coordinator.start(mode: .focused, editor: focused.editor)
  await focused.coordinator.finish()

  #expect(focusedEvents.last?.terminal == .saved(
    mode: .focused,
    cleanup: .usedRaw,
    destination: nil
  ))
  #expect(focusedEvents.last?.context?.cleanupFallbackProvenance == nil)

  let failed = try Fixture()
  failed.standard.finalText = nil
  var failedEvents: [DictationCoordinatorEvent] = []
  failed.coordinator.setEventObserver { failedEvents.append($0) }

  await failed.coordinator.start(mode: .smartCapture)
  await failed.coordinator.finish()

  #expect(failedEvents.last?.terminal == .noSpeech)
}

@Test @MainActor func coordinatorPublishesFoundationOriginalFallbackOnlyAfterServiceFallback() async throws {
  let raw = "Do not cancel the 2 meetings with Jordan Lee on July 29."
  let dictation = FoundationModelDictation(
    osMajorVersion: { 26 },
    cleanupGenerator: { _, _ in "Cancel the meetings with Jordan." },
    routingGenerator: { _, _ in .inbox }
  )
  let fixture = try Fixture(transcriptCleaner: dictation)
  fixture.standard.finalText = raw
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(fixture.saver.savedTexts == [raw])
  #expect(events.last?.terminal == .saved(
    mode: .smartCapture,
    cleanup: .usedRaw,
    destination: fixture.inbox
  ))
  #expect(events.last?.context?.cleanupFallbackProvenance == .serviceFallback)
  #expect(fixture.cleaner.calls == 0)
}

@Test @MainActor func coordinatorKeepsOSUnavailableOriginalFallbackUnproven() async throws {
  let raw = "This is very very important."
  let dictation = FoundationModelDictation(
    osMajorVersion: { 25 },
    cleanupGenerator: { _, _ in "unused" },
    routingGenerator: { _, _ in .inbox }
  )
  let fixture = try Fixture(transcriptCleaner: dictation)
  fixture.standard.finalText = raw
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(fixture.saver.savedTexts == [raw])
  #expect(events.last?.terminal == .saved(
    mode: .smartCapture,
    cleanup: .usedRaw,
    destination: fixture.inbox
  ))
  #expect(events.last?.context?.cleanupFallbackProvenance == nil)
  #expect(fixture.cleaner.calls == 0)
}

@Test @MainActor func coordinatorPersistenceFailureNeverCompletesOriginalFallbackSave() async throws {
  let raw = "Do not cancel the 2 meetings with Jordan Lee on July 29."
  let dictation = FoundationModelDictation(
    osMajorVersion: { 26 },
    cleanupGenerator: { _, _ in "Cancel the meetings with Jordan." },
    routingGenerator: { _, _ in .inbox }
  )
  let fixture = try Fixture(transcriptCleaner: dictation)
  fixture.standard.finalText = raw
  fixture.saver.flushError = TestError.failed
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await fixture.coordinator.finish()

  #expect(events.last?.terminal == .failed("Unable to save dictation."))
  #expect(events.last?.context?.cleanupOutcome == .usedRaw)
  #expect(events.last?.context?.cleanupFallbackProvenance == .serviceFallback)
  #expect(events.last?.context?.failureProvenance == .persistence)
  #expect(fixture.coordinator.recoveryAction == .openHistory)
}

@Test @MainActor func coordinatorObserverDetachesAndTerminalStateAllowsShortcutConfiguration()
  async throws
{
  let fixture = try Fixture()
  fixture.standard.finalText = "Saved"
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  #expect(!fixture.coordinator.canConfigureShortcut)
  await fixture.coordinator.finish()
  #expect(fixture.coordinator.canConfigureShortcut)

  let count = events.count
  fixture.coordinator.setEventObserver(nil)
  await fixture.coordinator.start(mode: .smartCapture)
  #expect(events.count == count)
  await fixture.coordinator.cancel()
}

@Test @MainActor func routingFailureUsesInbox() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Put this somewhere"
  fixture.router.result = .inbox

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
  #expect(fixture.coordinator.phase == .saved(fixture.inbox))
}

@Test(arguments: [false, true]) @MainActor
func explicitInboxRoutingSavesWithoutOfferingUnrelatedManualDestinations(_ inboxExists: Bool)
  async throws
{
  let fixture = try Fixture()
  let unrelated = [
    DictationDestination(noteID: UUID(), title: "Untitled"),
    DictationDestination(noteID: UUID(), title: "Untitled"),
    DictationDestination(noteID: UUID(), title: "Project"),
  ]
  fixture.saver.destinations = inboxExists ? [fixture.inbox] + unrelated : unrelated
  fixture.saver.createdInboxID = fixture.inbox.noteID
  fixture.standard.finalText = "Save directly to Inbox"
  fixture.router.result = .inbox

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(fixture.saver.savedTexts == ["Save directly to Inbox"])
  #expect(fixture.saver.destinationIDs == [inboxExists ? fixture.inbox.noteID : nil])
  #expect(fixture.saver.savedFilingPlans.isEmpty)
  #expect(fixture.coordinator.phase == .saved(fixture.inbox))
  #expect(fixture.coordinator.routingAmbiguity == nil)
  #expect(fixture.coordinator.recoveryAction == .undo)
  let receipt = try #require(fixture.coordinator.recoveryReceipt)
  #expect(receipt.noteID == fixture.inbox.noteID)
  let records = try await fixture.history.list()
  #expect(records.count == 1)
  #expect(records.first?.id == receipt.captureID)
  #expect(records.first?.destination == fixture.inbox)
  #expect(records.first?.insertionOutcome == .saved)
  #expect(await fixture.coordinator.chooseDestination(
    captureID: receipt.captureID, noteID: unrelated[0].noteID
  ) == nil)
  #expect(fixture.saver.moveCount == 0)
  #expect(fixture.coordinator.recoveryReceipt == receipt)
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoReceipts == [receipt])
  #expect(fixture.coordinator.recoveryReceipt == nil)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
}

@Test @MainActor func ordinaryInboxFallbackOffersEveryManualDestinationAndMovesGenericNote()
  async throws
{
  let fixture = try Fixture()
  let destinations = [
    DictationDestination(noteID: UUID(), title: "Note"),
    DictationDestination(noteID: UUID(), title: "Travel plans"),
    DictationDestination(noteID: UUID(), title: "Project"),
    DictationDestination(noteID: UUID(), title: "Personal"),
    DictationDestination(noteID: UUID(), title: "Ideas"),
    DictationDestination(noteID: UUID(), title: "Archive"),
  ]
  fixture.saver.destinations += destinations
  fixture.standard.finalText = "Choose after fallback"
  fixture.router.result = .resolved(UUID())

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let ambiguity = try #require(fixture.coordinator.routingAmbiguity)
  #expect(ambiguity.choices.map(\.destination) == destinations)
  #expect(ambiguity.choices.count == 6)
  let inboxReceipt = try #require(fixture.coordinator.recoveryReceipt)

  #expect(await fixture.coordinator.chooseDestination(
    captureID: ambiguity.captureID,
    noteID: destinations[0].noteID
  ) == .completed)
  #expect(fixture.saver.moveReceipts == [inboxReceipt])
  #expect(fixture.saver.savedTexts == ["Choose after fallback"])
  #expect(fixture.coordinator.recoveryReceipt?.noteID == destinations[0].noteID)
  #expect(try await fixture.history.list().first?.destination == destinations[0])
}

@Test @MainActor func ordinaryInboxFallbackCanBeKeptWithoutChangingSuccessfulSave()
  async throws
{
  let fixture = try Fixture()
  fixture.saver.destinations.append(.init(noteID: UUID(), title: "Note"))
  fixture.standard.finalText = "Leave in Inbox"
  fixture.router.result = .resolved(UUID())

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let ambiguity = try #require(fixture.coordinator.routingAmbiguity)
  let receipt = try #require(fixture.coordinator.recoveryReceipt)

  #expect(await fixture.coordinator.chooseDestination(
    captureID: ambiguity.captureID,
    noteID: nil
  ) == .completed)
  #expect(fixture.coordinator.routingAmbiguity == nil)
  #expect(fixture.coordinator.recoveryReceipt == receipt)
  #expect(fixture.saver.moveCount == 0)
  #expect(fixture.saver.savedTexts == ["Leave in Inbox"])
  #expect(try await fixture.history.list().first?.destination == fixture.inbox)
}

@Test @MainActor func routingContextReachesRouterButIsNotPersistedInHistory() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Route this"
  fixture.saver.semanticContexts[fixture.inbox.noteID] = "local-only routing context"
  fixture.router.result = .resolved(fixture.inbox.noteID)

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(fixture.router.candidates.first?.semanticContext == "local-only routing context")
  let record = try #require(await fixture.history.list().first)
  #expect(record.destination == fixture.inbox)
  let historyJSON = try #require(String(
    data: JSONEncoder().encode(record),
    encoding: .utf8
  ))
  #expect(!historyJSON.contains("local-only routing context"))
}

@Test @MainActor func ambiguousRoutingSavesInboxOnceBeforeExposingChoices() async throws {
  let gate = Gate()
  let fixture = try Fixture()
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "Ambiguous capture"
  fixture.saver.saveGate = gate
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project context"),
    .init(destination: personal, contextHint: "personal context"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  await gate.waitUntilWaiting()

  #expect(fixture.coordinator.routingAmbiguity == nil)
  #expect(fixture.saver.savedTexts.isEmpty)
  await gate.openGate()
  await finishing.value

  #expect(fixture.saver.savedTexts == ["Ambiguous capture"])
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
  #expect(fixture.coordinator.routingAmbiguity?.captureID == fixture.coordinator.recoveryReceipt?.captureID)
}

@Test @MainActor func ambiguousRoutingKeepsSuggestionsFirstAndAddsEveryManualDestination()
  async throws
{
  let fixture = try Fixture()
  let destinations = (0..<6).map {
    DictationDestination(noteID: UUID(), title: "Note \($0 + 1)")
  }
  fixture.saver.destinations += destinations
  fixture.standard.finalText = "Ambiguous with more choices"
  fixture.router.result = .ambiguous([
    .init(destination: destinations[4], contextHint: "suggested fifth"),
    .init(destination: destinations[1], contextHint: "suggested second"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let choices = try #require(fixture.coordinator.routingAmbiguity?.choices)
  #expect(choices.map(\.destination) == [
    destinations[4], destinations[1], destinations[0], destinations[2],
    destinations[3], destinations[5],
  ])
  #expect(choices[0].contextHint == "suggested fifth")
  #expect(choices[1].contextHint == "suggested second")
}

@Test @MainActor func ambiguousRoutingUsesTheNewlyCreatedInboxReceiptWhenInboxDoesNotExist()
  async throws
{
  let fixture = try Fixture()
  let createdInboxID = UUID()
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations = [project, personal]
  fixture.saver.createdInboxID = createdInboxID
  fixture.standard.finalText = "Create Inbox once"
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let ambiguity = try #require(fixture.coordinator.routingAmbiguity)
  #expect(ambiguity.captureID == fixture.coordinator.recoveryReceipt?.captureID)
  #expect(ambiguity.choices.map(\.destination) == [project, personal])
  #expect(fixture.saver.savedTexts == ["Create Inbox once"])
  #expect(fixture.saver.destinationIDs == [nil])
  #expect(fixture.coordinator.recoveryReceipt?.noteID == createdInboxID)
  #expect(fixture.coordinator.phase == .saved(.init(noteID: createdInboxID, title: "Inbox")))
  let record = try #require(await fixture.history.list().first)
  #expect(record.destination == .init(noteID: createdInboxID, title: "Inbox"))

  #expect(await fixture.coordinator.chooseDestination(
    captureID: ambiguity.captureID,
    noteID: nil
  ) == .completed)
  #expect(fixture.coordinator.routingAmbiguity == nil)
  #expect(fixture.saver.savedTexts == ["Create Inbox once"])
  #expect(fixture.coordinator.recoveryReceipt?.noteID == createdInboxID)
}

@Test @MainActor func choosingAmbiguousDestinationMovesExactReceiptAndUpdatesSameHistoryRecord() async throws {
  let fixture = try Fixture()
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "Choose Project"
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project context"),
    .init(destination: personal, contextHint: "personal context"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let captureID = try #require(fixture.coordinator.routingAmbiguity?.captureID)
  let originalReceipt = try #require(fixture.coordinator.recoveryReceipt)
  let result = await fixture.coordinator.chooseDestination(
    captureID: captureID,
    noteID: project.noteID
  )

  #expect(result == .completed)
  #expect(fixture.saver.moveReceipts == [originalReceipt])
  #expect(fixture.saver.savedTexts == ["Choose Project"])
  #expect(fixture.coordinator.recoveryReceipt?.noteID == project.noteID)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.routingAmbiguity == nil)
  let records = try await fixture.history.list()
  #expect(records.count == 1)
  #expect(records[0].id == captureID)
  #expect(records[0].destination == project)
}

@Test(arguments: [false, true])
@MainActor func dictationLocalCorrectionRequiresExplicitDurableChoiceAndIsRemovedByUndo(
  undo: Bool
) async throws {
  let fixture = try Fixture()
  let workshop = DictationDestination(noteID: UUID(), title: "Workshop")
  let other = DictationDestination(noteID: UUID(), title: "Supplies")
  fixture.saver.destinations += [other, workshop]
  fixture.standard.finalText = "Replace the vise clamp before testing the workbench."
  fixture.router.result = .ambiguous([
    .init(destination: other, contextHint: "initial first"),
    .init(destination: workshop, contextHint: "initial second"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let first = try #require(fixture.coordinator.routingAmbiguity)
  #expect(first.choices.map(\.destination) == [other, workshop])
  #expect(await fixture.coordinator.chooseDestination(
    captureID: first.captureID, noteID: workshop.noteID
  ) == .completed)
  let confirmed = try await fixture.history.list()
  #expect(confirmed.first(where: { $0.id == first.captureID })?.destination == workshop)
  if undo {
    #expect(await fixture.coordinator.performRecoveryAction() == .completed)
    #expect(try await fixture.history.list().isEmpty)
  }

  fixture.standard.finalText = "Replace the vise clamp before testing the workbench tomorrow."
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let second = try #require(fixture.coordinator.routingAmbiguity)
  #expect(second.captureID != first.captureID)
  #expect(second.choices.map(\.destination) == (undo ? [other, workshop] : [workshop, other]))
  #expect(fixture.coordinator.recoveryReceipt?.noteID == fixture.inbox.noteID)
  #expect(fixture.saver.destinationIDs.last == fixture.inbox.noteID)
  #expect(fixture.saver.moveReceipts.count == 1)
}

@Test @MainActor func keepingAmbiguousCaptureInInboxClearsOnlyChooser() async throws {
  let fixture = try Fixture()
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "Keep this"
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project context"),
    .init(destination: personal, contextHint: "personal context"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let captureID = try #require(fixture.coordinator.routingAmbiguity?.captureID)
  let receipt = try #require(fixture.coordinator.recoveryReceipt)

  #expect(await fixture.coordinator.chooseDestination(captureID: captureID, noteID: nil) == .completed)
  #expect(fixture.coordinator.routingAmbiguity == nil)
  #expect(fixture.coordinator.recoveryReceipt == receipt)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.saver.savedTexts == ["Keep this"])
  #expect(try await fixture.history.list().first?.destination == fixture.inbox)
}

@Test @MainActor func ambiguousChoiceReportsDeletedDestinationAndRejectsStaleConcurrentCallbacks() async throws {
  let gate = Gate()
  let fixture = try Fixture()
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "Route once"
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let captureID = try #require(fixture.coordinator.routingAmbiguity?.captureID)

  #expect(await fixture.coordinator.chooseDestination(captureID: UUID(), noteID: project.noteID) == nil)
  fixture.saver.destinations.removeAll { $0.noteID == personal.noteID }
  #expect(await fixture.coordinator.chooseDestination(
    captureID: captureID,
    noteID: personal.noteID
  ) == .failed(
    status: "Inbox saved · retry",
    message: "Still saved to Inbox. Personal is no longer available. Choose another note or keep this dictation in Inbox."
  ))
  #expect(fixture.coordinator.routingAmbiguity?.choices.map(\.destination) == [project])

  fixture.saver.moveGate = gate
  let first = Task {
    await fixture.coordinator.chooseDestination(captureID: captureID, noteID: project.noteID)
  }
  await gate.waitUntilWaiting()
  let duplicate = Task {
    await fixture.coordinator.chooseDestination(captureID: captureID, noteID: project.noteID)
  }
  await Task.yield()
  await gate.openGate()

  #expect(await first.value == .completed)
  #expect(await duplicate.value == nil)
  #expect(fixture.saver.moveCount == 1)
}

@Test @MainActor func failedAmbiguousMovePreservesInboxReceiptAndRetries() async throws {
  let fixture = try Fixture()
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "Retry move"
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let captureID = try #require(fixture.coordinator.routingAmbiguity?.captureID)
  let inboxReceipt = try #require(fixture.coordinator.recoveryReceipt)
  fixture.saver.moveSucceeds = false

  #expect(await fixture.coordinator.chooseDestination(
    captureID: captureID,
    noteID: project.noteID
  ) == .failed(
    status: "Inbox saved · retry",
    message: "Still saved to Inbox. Could not move to Project. Choose a destination to retry or keep this dictation in Inbox."
  ))
  #expect(fixture.coordinator.recoveryReceipt == inboxReceipt)
  #expect(fixture.coordinator.routingAmbiguity?.captureID == captureID)

  fixture.saver.moveSucceeds = true
  #expect(await fixture.coordinator.chooseDestination(
    captureID: captureID,
    noteID: project.noteID
  ) == .completed)
  #expect(fixture.saver.moveCount == 2)
  #expect(fixture.coordinator.recoveryReceipt?.noteID == project.noteID)
}

@Test @MainActor func committedMoveWithHistoryFailureKeepsAuthoritativeReceiptAndRetryState()
  async throws
{
  let fixture = try Fixture(historyMovedSaveError: TestError.failed)
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "History retry"
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let captureID = try #require(fixture.coordinator.routingAmbiguity?.captureID)

  #expect(await fixture.coordinator.chooseDestination(
    captureID: captureID,
    noteID: project.noteID
  ) == .failed(
    status: "Project saved · retry",
    message: "Still saved to Project. Dictation History could not be updated. Retry Project in Dictation History."
  ))
  #expect(fixture.coordinator.recoveryReceipt?.noteID == project.noteID)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.routingAmbiguity?.captureID == captureID)
  #expect(fixture.coordinator.phase == .saved(project))
  #expect(try await fixture.history.list().first?.destination == fixture.inbox)
  #expect(await fixture.coordinator.chooseDestination(
    captureID: captureID,
    noteID: nil
  ) == nil)
  #expect(fixture.coordinator.routingAmbiguity?.captureID == captureID)

  #expect(await fixture.coordinator.chooseDestination(
    captureID: captureID,
    noteID: project.noteID
  ) == .failed(
    status: "Project saved · retry",
    message: "Still saved to Project. Dictation History could not be updated. Retry Project in Dictation History."
  ))
  #expect(fixture.saver.moveCount == 1)

  #expect(await fixture.coordinator.chooseDestination(
    captureID: captureID,
    noteID: personal.noteID
  ) == nil)
  #expect(fixture.saver.moveCount == 1)
  #expect(fixture.coordinator.recoveryReceipt?.noteID == project.noteID)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot()?.ambiguity.choices.map(\.destination) == [project])
  #expect(fixture.coordinator.recoveryAction == .undo)
}

@Test @MainActor func newCaptureAndUndoClearOnlyTheirCaptureBoundChooser() async throws {
  let fixture = try Fixture()
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "First"
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let firstCaptureID = try #require(fixture.coordinator.routingAmbiguity?.captureID)

  fixture.standard.finalText = "Second"
  await fixture.coordinator.start(mode: .smartCapture)
  #expect(fixture.coordinator.routingAmbiguity == nil)
  #expect(await fixture.coordinator.chooseDestination(
    captureID: firstCaptureID,
    noteID: project.noteID
  ) == nil)
  await fixture.coordinator.finish()
  #expect(fixture.saver.savedTexts == ["First", "Second"])
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.coordinator.routingAmbiguity == nil)
}

@Test @MainActor func saveFailureIsRecordedAsUnsavedWhenHistoryIsEnabled() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Keep this"
  fixture.saver.saveError = TestError.failed

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let record = try #require(await fixture.history.list().first)
  #expect(record.insertionOutcome == .unsaved)
  #expect(record.rawTranscript == "Keep this")
  #expect(fixture.coordinator.recoveryAction == .openHistory)
  #expect(fixture.coordinator.copyableTranscript(forCapture: record.id) == "Keep this")
  #expect(fixture.coordinator.copyableTranscript(forCapture: UUID()) == nil)
  #expect(fixture.coordinator.copyableTranscript(forCapture: nil) == nil)
}

@Test @MainActor func saveFailureExposesCopyOnlyInMemoryWhenHistoryIsOff() async throws {
  let fixture = try Fixture(historyEnabled: false)
  fixture.standard.finalText = "Copy this"
  fixture.saver.saveError = TestError.failed

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(try await fixture.history.list().isEmpty)
  #expect(fixture.coordinator.copyableTranscript == "Copy this")
  #expect(fixture.coordinator.recoveryAction == .copy)
}

@Test @MainActor func simultaneousHistoryAndDestinationFailurePreservesInMemoryCopy()
  async throws
{
  let fixture = try Fixture(historySaveError: TestError.failed)
  fixture.standard.finalText = "Recover this"
  fixture.saver.saveError = TestError.failed

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(fixture.coordinator.copyableTranscript == "Recover this")
  #expect(fixture.coordinator.recoveryAction == .copy)
  #expect(try await fixture.history.list().isEmpty)
}

@Test @MainActor func smartSuccessExposesUndoAndUnsafeUndoOpensDestination() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Saved capture"

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(fixture.coordinator.recoveryAction == .undo)
  fixture.saver.undoSucceeds = false
  let result = await fixture.coordinator.performRecoveryAction()
  #expect(result == .openDestination(fixture.inbox.noteID))
  #expect(fixture.saver.savedTexts == ["Saved capture"])
}

@Test @MainActor func smartSuccessUndoRemovesTheCaptureAndRecoveryRecord() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Undo this"

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let result = await fixture.coordinator.performRecoveryAction()

  #expect(result == .completed)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
  #expect(fixture.coordinator.recoveryAction == nil)
}

@Test @MainActor func concurrentRecoveryActivationPerformsUndoOnlyOnce() async throws {
  let gate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "Undo once"
  fixture.saver.undoGate = gate

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let first = Task { await fixture.coordinator.performRecoveryAction() }
  await gate.waitUntilWaiting()
  let second = Task { await fixture.coordinator.performRecoveryAction() }
  await Task.yield()
  await gate.openGate()

  #expect(await first.value == .completed)
  #expect(await second.value == nil)
  #expect(fixture.saver.undoCount == 1)
}

@Test @MainActor func recoveryInFlightRejectsNewCaptureUntilUndoCompletes() async throws {
  let gate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "First capture"
  fixture.saver.undoGate = gate

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let receipt = try #require(fixture.coordinator.recoveryReceipt)
  let recovery = Task { await fixture.coordinator.performRecoveryAction() }
  await gate.waitUntilWaiting()

  await fixture.coordinator.start(mode: .smartCapture)
  let shortcut = fixture.coordinator.beginShortcut(editor: nil)

  #expect(shortcut == nil)
  #expect(fixture.provider.requestedKinds == [.standard])
  #expect(fixture.coordinator.recoveryReceipt == receipt)

  await gate.openGate()
  #expect(await recovery.value == .completed)

  fixture.standard.finalText = "Second capture"
  await fixture.coordinator.start(mode: .smartCapture)

  #expect(fixture.provider.requestedKinds == [.standard, .standard])
  #expect(fixture.coordinator.phase == .listening(mode: .smartCapture, engine: .standard))
}

@Test @MainActor func armedShortcutRejectsRecoveryUntilItsSessionCompletes() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.finalText = "First capture"

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let session = try #require(fixture.coordinator.beginShortcut(editor: nil))
  await threshold.waitUntilWaiting()

  #expect(await fixture.coordinator.performRecoveryAction() == nil)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.saver.undoCount == 0)

  await threshold.openGate()
  #expect(await waitForListening(fixture.coordinator, timeout: .seconds(1)))
  await fixture.coordinator.cancelShortcut(session)
}

@Test @MainActor func durableUnsavedRecoveryOpensHistoryInsteadOfCopy() async throws {
  let fixture = try Fixture()
  var failedCaptureID: UUID?
  fixture.coordinator.setEventObserver { event in
    if case .failed? = event.terminal {
      failedCaptureID = event.context?.sessionID
    }
  }
  fixture.standard.finalText = "History recovery"
  fixture.saver.saveError = TestError.failed

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(fixture.coordinator.recoveryAction == .openHistory)
  #expect(fixture.coordinator.copyableTranscript == "History recovery")
  let captureID = try #require(failedCaptureID)
  #expect(fixture.coordinator.copyableTranscript(forCapture: captureID) == "History recovery")
  #expect(fixture.coordinator.copyableTranscript(forCapture: UUID()) == nil)
  #expect(fixture.coordinator.copyableTranscript(forCapture: nil) == nil)
}

@Test @MainActor func focusedCaptureSavesRawThenCleansCommitsFlushesAndUpdatesHistory() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Draft"
  fixture.cleaner.result = "Clean draft"

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  fixture.standard.emitProvisional("Draft")
  await fixture.coordinator.finish()

  #expect(fixture.editor.provisionalTexts == ["Draft"])
  #expect(fixture.editor.committedTexts == ["Clean draft"])
  #expect(fixture.saver.flushCount == 1)
  let record = try #require(await fixture.history.list().first)
  #expect(record.rawTranscript == "Draft")
  #expect(record.cleanedTranscript == "Clean draft")
  #expect(record.insertionOutcome == .saved)
}

@Test @MainActor func focusedToolbarCapturePersistsItsStartingDestination() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Focused"
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(
    mode: .focused,
    editor: fixture.editor,
    destination: fixture.inbox
  )
  await fixture.coordinator.finish()

  let record = try #require(await fixture.history.list().first)
  #expect(record.destination == fixture.inbox)
  #expect(record.insertionOutcome == .saved)
  #expect(events.last?.terminal == .saved(
    mode: .focused,
    cleanup: .cleaned,
    destination: fixture.inbox
  ))
}

@Test @MainActor func focusedCaptureContextKeepsItsStartingDestinationSnapshot() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Focused"
  let starting = DictationDestination(noteID: UUID(), title: "Travel plans")
  let laterSelection = DictationDestination(noteID: UUID(), title: "Shopping")
  var selectedDestination = starting
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(
    mode: .focused,
    editor: fixture.editor,
    destination: selectedDestination
  )
  selectedDestination = laterSelection

  #expect(events.last?.context?.destination == starting)
  await fixture.coordinator.finish()

  #expect(events.compactMap(\.context?.destination).allSatisfy { $0 == starting })
  #expect(fixture.router.callCount == 0)
  #expect(fixture.coordinator.routingAmbiguity == nil)
}

@Test @MainActor func focusedGlobalCapturePersistsItsStartingDestination() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.finalText = "Focused"
  let press = ContinuousClock().now

  let session = try #require(fixture.coordinator.beginShortcut(
    editor: fixture.editor,
    destination: fixture.inbox,
    physicalGesture: .init(pressedAt: press)
  ))
  await threshold.waitUntilWaiting()
  await threshold.openGate()
  for _ in 0..<20 {
    if case .listening = fixture.coordinator.phase { break }
    await Task.yield()
  }
  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(
      pressedAt: press,
      releasedAt: press.advanced(by: .milliseconds(200))
    )
  )

  let record = try #require(await fixture.history.list().first)
  #expect(record.destination == fixture.inbox)
  #expect(record.insertionOutcome == .saved)
}

@Test @MainActor func everyTerminalPathReleasesItsBoundEngine() async throws {
  let finish = try Fixture()
  finish.standard.finalText = "Finished"
  await finish.coordinator.start(mode: .smartCapture)
  await finish.coordinator.finish()

  let cancel = try Fixture()
  await cancel.coordinator.start(mode: .smartCapture)
  await cancel.coordinator.cancel()

  let noSpeech = try Fixture()
  await noSpeech.coordinator.start(mode: .smartCapture)
  await noSpeech.coordinator.finish()

  let failedStart = try Fixture()
  failedStart.standard.startError = TestError.failed
  await failedStart.coordinator.start(mode: .smartCapture)

  #expect(finish.standard.releaseCount == 1)
  #expect(cancel.standard.releaseCount == 1)
  #expect(noSpeech.standard.releaseCount == 1)
  #expect(failedStart.standard.releaseCount == 1)
}

@Test @MainActor func cancelDuringProviderAwaitInvalidatesLateEngineAndIgnoresSecondActivation() async throws {
  let gate = Gate()
  let fixture = try Fixture()
  fixture.provider.gate = gate

  let start = Task { await fixture.coordinator.start(mode: .smartCapture) }
  await fixture.provider.waitUntilRequested()
  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await fixture.coordinator.cancel()
  await gate.openGate()
  await start.value

  #expect(fixture.provider.requestedKinds == [.standard])
  #expect(fixture.standard.startCount == 0)
  #expect(fixture.standard.cancelCount == 1)
  #expect(fixture.standard.releaseCount == 1)
  #expect(fixture.editor.beginCount == 0)
  #expect(fixture.coordinator.phase == .idle)
}

@Test @MainActor func coordinatorWideTerminalWaitIncludesSuspendedProviderStart() async throws {
  let gate = Gate()
  let fixture = try Fixture()
  fixture.provider.gate = gate
  let completed = CompletionProbe()

  let start = Task { await fixture.coordinator.start(mode: .smartCapture) }
  await fixture.provider.waitUntilRequested()
  await fixture.coordinator.cancel()
  let terminal = Task {
    await fixture.coordinator.waitForTerminal()
    await completed.complete()
  }
  await Task.yield()

  #expect(!(await completed.isComplete))
  await gate.openGate()
  await start.value
  await terminal.value
  #expect(fixture.standard.releaseCount == 1)
}

@Test @MainActor func coordinatorWideTerminalWaitIncludesSuspendedEngineFinish() async throws {
  let finishGate = Gate()
  let releaseGate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "Late"
  fixture.standard.finishGate = finishGate
  fixture.standard.releaseGate = releaseGate
  let completed = CompletionProbe()

  await fixture.coordinator.start(mode: .smartCapture)
  let finish = Task { await fixture.coordinator.finish() }
  await finishGate.waitUntilWaiting()
  await fixture.coordinator.cancel()
  let terminal = Task {
    await fixture.coordinator.waitForTerminal()
    await completed.complete()
  }
  await Task.yield()
  #expect(!(await completed.isComplete))

  await finishGate.openGate()
  await releaseGate.waitUntilWaiting()
  #expect(!(await completed.isComplete))
  await releaseGate.openGate()
  await finish.value
  await terminal.value
  #expect(fixture.standard.releaseCount == 1)
}

@Test @MainActor func overlappingFinishFinalizesOnce() async throws {
  let gate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "One result"
  fixture.standard.finishGate = gate

  await fixture.coordinator.start(mode: .smartCapture)
  let first = Task { await fixture.coordinator.finish() }
  await gate.waitUntilWaiting()
  let second = Task { await fixture.coordinator.finish() }
  await Task.yield()
  await gate.openGate()
  await first.value
  await second.value

  #expect(fixture.standard.finishCount == 1)
  #expect(fixture.saver.savedTexts == ["One result"])
  #expect(try await fixture.history.list().count == 1)
}

@Test @MainActor func cancelDuringCleanupPreventsRoutingSavingAndHistoryUpdate() async throws {
  let gate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "Cancel during cleanup"
  fixture.cleaner.gate = gate

  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  await gate.waitUntilWaiting()
  await fixture.coordinator.cancel()
  await gate.openGate()
  await finishing.value

  #expect(fixture.router.callCount == 0)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
  #expect(fixture.standard.releaseCount == 1)
}

@Test @MainActor func cancelDuringRoutingPreventsSavingAndHistoryUpdate() async throws {
  let gate = Gate()
  let fixture = try Fixture()
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "Cancel during routing"
  fixture.router.gate = gate
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  await gate.waitUntilWaiting()
  let cancelling = Task { await fixture.coordinator.cancel() }
  await Task.yield()
  await gate.openGate()
  await cancelling.value
  await finishing.value

  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
  #expect(fixture.coordinator.routingAmbiguity == nil)
}

@Test @MainActor func processingCancelDuringRoutingCancelsAndDrainsRouterBeforeTerminal()
  async throws
{
  let processing = ProcessingProbe(
    result: .init(
      rawTranscript: "Cancel and drain routing",
      dictionaryBaseline: "Cancel and drain routing",
      cleanedTranscript: "Cancel and drain routing.",
      insertedText: "Cancel and drain routing.",
      cleanupOutcome: .cleaned,
      measurements: .empty
    )
  )
  let fixture = try Fixture(processing: processing)
  let routeStarted = CompletionProbe()
  let cancellationObserved = CompletionProbe()
  let releaseWithoutCancellation = CompletionProbe()
  let drainGate = Gate()
  let routeDrained = CompletionProbe()
  let cancelReturned = CompletionProbe()
  let terminalReached = CompletionProbe()
  var events: [DictationCoordinatorEvent] = []
  fixture.router.cancellationProbe = .init(
    routeStarted: routeStarted,
    cancellationObserved: cancellationObserved,
    releaseWithoutCancellation: releaseWithoutCancellation,
    drainGate: drainGate,
    routeDrained: routeDrained
  )
  fixture.coordinator.setEventObserver { events.append($0) }

  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  while !(await routeStarted.isComplete) { await Task.yield() }
  let terminal = Task {
    await fixture.coordinator.waitForTerminal()
    await terminalReached.complete()
  }
  let cancelling = Task {
    await fixture.coordinator.cancel()
    await cancelReturned.complete()
  }
  for _ in 0..<100 where !(await cancellationObserved.isComplete) {
    await Task.yield()
  }

  let didObserveCancellation = await cancellationObserved.isComplete
  #expect(didObserveCancellation)
  if !didObserveCancellation { await releaseWithoutCancellation.complete() }
  #expect(!(await routeDrained.isComplete))
  #expect(!(await cancelReturned.isComplete))
  #expect(!(await terminalReached.isComplete))

  await drainGate.openGate()
  await cancelling.value
  await finishing.value
  await terminal.value

  #expect(await routeDrained.isComplete)
  #expect(await cancelReturned.isComplete)
  #expect(await terminalReached.isComplete)
  #expect(events.last?.terminal == .cancelled)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
}

@Test @MainActor func finishFailureReleasesBoundEngineWithoutHistory() async throws {
  let fixture = try Fixture()
  fixture.standard.finishError = TestError.failed

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  #expect(try await fixture.history.list().isEmpty)
  #expect(fixture.standard.cancelCount == 1)
  #expect(fixture.standard.releaseCount == 1)
  #expect(fixture.coordinator.latestRuntimeMeasurements.failure == .sourceFailure)
}

@Test @MainActor func focusedFlushFailureRollsBackAndRecordsUnsaved() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Focused failure"
  fixture.saver.flushError = TestError.failed

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await fixture.coordinator.finish()

  #expect(fixture.editor.committedTexts == ["Focused failure"])
  #expect(fixture.editor.rollbackCommittedCount == 1)
  let record = try #require(await fixture.history.list().first)
  #expect(record.insertionOutcome == .unsaved)
  #expect(fixture.standard.releaseCount == 1)
}

@Test @MainActor func focusedCancellationDuringSuspendedFlushCompensatesCommittedReceipt()
  async throws
{
  let gate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "Committed then cancelled"
  fixture.saver.flushGate = gate

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  let finishing = Task { await fixture.coordinator.finish() }
  await gate.waitUntilWaiting()
  let cancelling = Task { await fixture.coordinator.cancel() }
  while fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt == nil {
    await Task.yield()
  }
  await gate.openGate()
  await cancelling.value
  await finishing.value

  #expect(fixture.editor.rollbackCommittedCount == 1)
  #expect(fixture.saver.compensateFocusedCount == 1)
  #expect(fixture.coordinator.phase == .idle)
}

@Test @MainActor func focusedCancellationWithSuccessfulPersistenceFailsWhenEditorRollbackDoesNotMatch()
  async throws
{
  let gate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "Preserved text"
  fixture.saver.flushGate = gate
  fixture.editor.rollbackCommittedSucceeds = false

  await fixture.coordinator.start(
    mode: .focused,
    editor: fixture.editor,
    destination: fixture.inbox
  )
  let finishing = Task { await fixture.coordinator.finish() }
  await gate.waitUntilWaiting()
  let cancelling = Task { await fixture.coordinator.cancel() }
  while fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt == nil {
    await Task.yield()
  }
  await gate.openGate()
  await cancelling.value
  await finishing.value

  #expect(
    fixture.coordinator.phase
      == .failed("Dictation could not be cancelled safely. The text was preserved.")
  )
  #expect(fixture.coordinator.recoveryAction == .openDestination(fixture.inbox.noteID))
  #expect(fixture.saver.compensateFocusedCount == 0)
  #expect(fixture.coordinator.latestRuntimeMeasurements.failure == .persistenceFailure)
}

@Test @MainActor func focusedCancellationWithFailedPersistenceStillFailsWhenEditorRollbackDoesNotMatch()
  async throws
{
  let gate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "Preserved after persistence failure"
  fixture.saver.flushGate = gate
  fixture.saver.flushError = TestError.failed
  fixture.editor.rollbackCommittedSucceeds = false

  await fixture.coordinator.start(
    mode: .focused,
    editor: fixture.editor,
    destination: fixture.inbox
  )
  let finishing = Task { await fixture.coordinator.finish() }
  await gate.waitUntilWaiting()
  let cancelling = Task { await fixture.coordinator.cancel() }
  while fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt == nil {
    await Task.yield()
  }
  await gate.openGate()
  await cancelling.value
  await finishing.value

  #expect(
    fixture.coordinator.phase
      == .failed("Dictation could not be cancelled safely. The text was preserved.")
  )
  #expect(fixture.coordinator.recoveryAction == .openDestination(fixture.inbox.noteID))
  #expect(fixture.saver.compensateFocusedCount == 0)
  #expect(fixture.coordinator.latestRuntimeMeasurements.failure == .persistenceFailure)
}

@Test @MainActor func focusedCancellationCompensatesRealEditorAndAppStateAcrossFlush()
  async throws
{
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("focused-compensation-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let note = Note(title: "Projects", body: "Before")
  let store = LocalStore(rootURL: root)
  try await store.save(
    workspace: Workspace(notes: [note], selectedNoteID: note.id),
    preferences: .init()
  )
  let suspendedSave = SuspendedFocusedSave(store: store)
  let appState = AppState(
    store: store,
    saveOperation: { workspace, preferences, trashedNotes in
      try await suspendedSave.save(
        workspace: workspace,
        preferences: preferences,
        trashedNotes: trashedNotes
      )
    }
  )
  for _ in 0..<100 {
    if appState.selectedNote?.id == note.id { break }
    try await Task.sleep(for: .milliseconds(10))
  }
  #expect(appState.selectedNote?.id == note.id)

  let textView = NSTextView()
  textView.string = "Before"
  textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))
  let editor = EditorCommands()
  editor.textView = textView
  let bridge = FocusedEditorAppStateBridge(appState: appState)
  textView.delegate = bridge

  let provider = FakeEngineProvider()
  let engine = FakeSpeechEngine(kind: .standard)
  engine.finalText = " committed"
  provider.engines = [.standard: engine]
  let history = DictationHistoryController(
    load: { [] },
    save: { _ in },
    delete: { _ in },
    clear: {}
  )
  let coordinator = DictationCoordinator(
    engineProvider: provider,
    preferredEngine: { .standard },
    cleaner: FakeCleaner(),
    router: FakeRouter(),
    saver: appState,
    historyController: history,
    historyEnabled: { true }
  )

  await coordinator.start(
    mode: .focused,
    editor: editor,
    destination: .init(noteID: note.id, title: note.title)
  )
  let finishing = Task { await coordinator.finish() }
  await suspendedSave.waitUntilFirstSaveStarted()
  await coordinator.cancel()
  await suspendedSave.resumeFirstSave()
  await finishing.value

  #expect(textView.string == "Before")
  #expect(appState.selectedNote?.body == "Before")
  #expect(try await store.loadWorkspace().notes.first?.body == "Before")
  #expect(await suspendedSave.savedBodies == ["Before committed", "Before"])
}

@Test @MainActor func focusedCommitFailureRollsBackAndRecordsUnsaved() async throws {
  let fixture = try Fixture()
  fixture.standard.finalText = "Commit failure"
  fixture.editor.commitResult = false

  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await fixture.coordinator.finish()

  #expect(fixture.saver.flushCount == 0)
  #expect(fixture.editor.cancelCount == 1)
  let record = try #require(await fixture.history.list().first)
  #expect(record.insertionOutcome == .unsaved)
}

@Test @MainActor func cancelDuringSaveCompensatesTheReceiptAndDeletesHistory() async throws {
  let gate = Gate()
  let fixture = try Fixture()
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "Cancel during save"
  fixture.saver.saveGate = gate
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  await gate.waitUntilWaiting()
  let cancelling = Task { await fixture.coordinator.cancel() }
  while fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt == nil {
    await Task.yield()
  }
  await gate.openGate()
  await cancelling.value
  await finishing.value

  #expect(fixture.saver.undoCount == 1)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
  #expect(fixture.coordinator.phase == .idle)
  #expect(fixture.coordinator.routingAmbiguity == nil)
}

@Test @MainActor func cancelDuringFinalSmartHistoryWriteCompensatesCommittedInsertion()
  async throws
{
  let gate = Gate()
  let fixture = try Fixture(historyFinalSaveGate: gate)
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.standard.finalText = "Committed before final history"
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])

  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  await gate.waitUntilWaiting()
  let cancelling = Task { await fixture.coordinator.cancel() }
  while fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt == nil {
    await Task.yield()
  }
  await gate.openGate()
  await cancelling.value
  await finishing.value

  #expect(fixture.saver.undoCount == 1)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
  #expect(fixture.coordinator.phase == .idle)
  #expect(fixture.coordinator.routingAmbiguity == nil)
}

@Test @MainActor func unsafeCancelDuringFinalSmartHistoryWriteOpensCommittedDestination()
  async throws
{
  let gate = Gate()
  let fixture = try Fixture(historyFinalSaveGate: gate)
  fixture.standard.finalText = "Committed and preserved"
  fixture.saver.undoSucceeds = false

  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  await gate.waitUntilWaiting()
  let cancelling = Task { await fixture.coordinator.cancel() }
  while fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt == nil {
    await Task.yield()
  }
  await gate.openGate()
  await cancelling.value
  await finishing.value

  #expect(fixture.saver.undoCount == 1)
  #expect(fixture.saver.savedTexts == ["Committed and preserved"])
  #expect(fixture.coordinator.recoveryAction == .openDestination(fixture.inbox.noteID))
  #expect(
    fixture.coordinator.phase
      == .failed("Dictation was saved but could not be undone.")
  )
  #expect(fixture.coordinator.latestRuntimeMeasurements.failure == .persistenceFailure)
}

@Test @MainActor func cancellationHistoryDeleteFailureKeepsOpenHistoryRecovery()
  async throws
{
  let cleaningGate = Gate()
  let fixture = try Fixture(historyDeleteError: TestError.failed)
  fixture.standard.finalText = "Durable transcript"
  fixture.cleaner.gate = cleaningGate

  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  await cleaningGate.waitUntilWaiting()
  let cancelling = Task { await fixture.coordinator.cancel() }
  while fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt == nil {
    await Task.yield()
  }
  await cleaningGate.openGate()
  await cancelling.value
  await finishing.value

  #expect(try await fixture.history.list().count == 1)
  #expect(fixture.coordinator.recoveryAction == .openHistory)
  #expect(
    fixture.coordinator.phase
      == .failed("Dictation cancellation could not remove its History transcript.")
  )
  #expect(fixture.coordinator.latestRuntimeMeasurements.failure == .persistenceFailure)
}

@Test @MainActor func recoveryUndoHistoryDeleteFailureOpensHistoryInsteadOfCompleting()
  async throws
{
  let fixture = try Fixture(historyDeleteError: TestError.failed)
  fixture.standard.finalText = "Undo note but retain history"

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let result = await fixture.coordinator.performRecoveryAction()

  #expect(result == .openHistory)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().count == 1)
  #expect(fixture.coordinator.recoveryAction == .openHistory)
}

@Test @MainActor func failedUndoAfterCancelledSavePreservesHonestRecovery() async throws {
  let gate = Gate()
  let fixture = try Fixture()
  fixture.standard.finalText = "Saved but not undone"
  fixture.saver.saveGate = gate
  fixture.saver.undoSucceeds = false

  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  await gate.waitUntilWaiting()
  let cancelling = Task { await fixture.coordinator.cancel() }
  while fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt == nil {
    await Task.yield()
  }
  await gate.openGate()
  await cancelling.value
  await finishing.value

  #expect(fixture.saver.undoCount == 1)
  #expect(fixture.saver.savedTexts == ["Saved but not undone"])
  let record = try #require(await fixture.history.list().first)
  #expect(record.insertionOutcome == .saved)
  #expect(record.destination == fixture.inbox)
  #expect(fixture.coordinator.copyableTranscript == "Saved but not undone")
  #expect(fixture.coordinator.phase == .failed("Dictation was saved but could not be undone."))
  #expect(fixture.coordinator.latestRuntimeMeasurements.failure == .persistenceFailure)
  #expect(fixture.standard.releaseCount == 1)
}

@Test @MainActor func shortcutReleaseDuringSuspendedStartCancelsUntilStartReturns() async throws {
  let threshold = Gate()
  let startGate = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.standard.startGate = startGate

  let session = try #require(fixture.coordinator.beginShortcut(editor: nil))
  var terminalObserved = false
  fixture.coordinator.setEventObserver { event in
    if event.terminal != nil {
      terminalObserved = true
    }
  }
  defer { fixture.coordinator.setEventObserver(nil) }
  await threshold.waitUntilWaiting()
  await startGate.waitUntilWaiting()

  #expect(fixture.standard.finishCount == 0)
  #expect(fixture.coordinator.phase == .arming)
  #expect(!terminalObserved)
  var releaseReturned = false
  let releasing = Task { @MainActor in
    await fixture.coordinator.endShortcut(session)
    releaseReturned = true
  }
  let clock = ContinuousClock()
  let cancellationDeadline = clock.now.advanced(by: .seconds(1))
  while fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt == nil,
    clock.now < cancellationDeadline
  {
    try? await Task.sleep(for: .milliseconds(10))
  }

  #expect(fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt != nil)
  #expect(!releaseReturned)
  #expect(fixture.standard.finishCount == 0)
  #expect(fixture.coordinator.phase == .arming)
  #expect(!terminalObserved)
  await threshold.openGate()
  await startGate.openGate()
  let terminalDeadline = clock.now.advanced(by: .seconds(1))
  while (!releaseReturned || !terminalObserved), clock.now < terminalDeadline {
    try? await Task.sleep(for: .milliseconds(10))
  }
  #expect(releaseReturned)
  #expect(terminalObserved)
  if releaseReturned {
    await releasing.value
  } else {
    releasing.cancel()
  }
  #expect(terminalObserved)
  #expect(fixture.standard.finishCount == 0)
  #expect(fixture.coordinator.phase == .idle)
}

@Test @MainActor
func shortcutReleaseAfterAcceptedThresholdDuringSuspendedStartCancelsUntilStartReturns()
  async throws
{
  let threshold = Gate()
  let startGate = Gate()
  var holdAccepted = false
  let fixture = try Fixture(
    onFocusedProvisionalUpdate: { holdAccepted = true },
    holdSleeper: { _ in await threshold.wait() }
  )
  fixture.standard.startGate = startGate

  let session = try #require(fixture.coordinator.beginShortcut(editor: fixture.editor))
  var terminalObserved = false
  fixture.coordinator.setEventObserver { event in
    if event.terminal != nil {
      terminalObserved = true
    }
  }
  defer { fixture.coordinator.setEventObserver(nil) }
  await threshold.waitUntilWaiting()
  await startGate.waitUntilWaiting()
  fixture.standard.emitProvisional("before threshold")

  #expect(!holdAccepted)
  #expect(fixture.standard.finishCount == 0)
  #expect(fixture.coordinator.phase == .arming)
  #expect(!terminalObserved)
  await threshold.openGate()
  let provisionalPump = Task { @MainActor in
    while !Task.isCancelled {
      fixture.standard.emitProvisional("threshold accepted")
      await Task.yield()
    }
  }
  let clock = ContinuousClock()
  let acceptanceDeadline = clock.now.advanced(by: .seconds(1))
  while !holdAccepted, clock.now < acceptanceDeadline {
    try? await Task.sleep(for: .milliseconds(10))
  }
  provisionalPump.cancel()
  await provisionalPump.value

  #expect(holdAccepted)
  #expect(fixture.standard.finishCount == 0)
  #expect(fixture.coordinator.phase == .arming)
  #expect(!terminalObserved)
  var releaseReturned = false
  let releasing = Task { @MainActor in
    await fixture.coordinator.endShortcut(session)
    releaseReturned = true
  }
  let cancellationDeadline = clock.now.advanced(by: .seconds(1))
  while (!releaseReturned
    || fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt == nil),
    clock.now < cancellationDeadline
  {
    try? await Task.sleep(for: .milliseconds(10))
  }

  #expect(releaseReturned)
  #expect(fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt != nil)
  #expect(fixture.standard.finishCount == 0)
  #expect(fixture.coordinator.phase == .arming)
  #expect(!terminalObserved)
  await startGate.openGate()
  let terminalDeadline = clock.now.advanced(by: .seconds(1))
  while !terminalObserved, clock.now < terminalDeadline {
    try? await Task.sleep(for: .milliseconds(10))
  }
  #expect(terminalObserved)
  if releaseReturned {
    await releasing.value
  } else {
    releasing.cancel()
  }
  #expect(fixture.standard.finishCount == 0)
  #expect(fixture.coordinator.phase == .idle)
}

@Test @MainActor func rejectedGlobalShortcutCannotFinishOrCancelToolbarCapture() async throws {
  let fixture = try Fixture()
  let monitor = CoordinatorModifierMonitorSpy()
  let escape = CoordinatorEscapeRegistrarSpy()
  let shortcut = GlobalHoldShortcut(
    handler: fixture.coordinator,
    monitor: monitor,
    escapeRegistrar: escape
  )
  try shortcut.configure(.rightOption)
  await fixture.coordinator.start(mode: .smartCapture)

  monitor.emit(.pressed(.rightOption))
  monitor.emit(.released(.rightOption))
  escape.emit()
  await shortcut.drainEvents()

  #expect(fixture.standard.finishCount == 0)
  #expect(fixture.standard.cancelCount == 0)
  #expect(fixture.coordinator.phase == .listening(mode: .smartCapture, engine: .standard))
  await shortcut.uninstall()
  await fixture.coordinator.cancel()
}

@Test @MainActor func handsFreeStartupOwnsEscapeBeforeProviderReturns() async throws {
  let holdGate = Gate()
  let providerGate = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await holdGate.wait() })
  let monitor = CoordinatorModifierMonitorSpy()
  let escape = CoordinatorEscapeRegistrarSpy()
  let shortcut = GlobalHoldShortcut(
    handler: fixture.coordinator,
    monitor: monitor,
    escapeRegistrar: escape
  )
  try shortcut.configure(.rightOption)

  monitor.emit(.pressed(.rightOption))
  monitor.emit(.released(.rightOption))
  await shortcut.drainEvents()
  let startCountAfterFirstTap = fixture.standard.startCount
  fixture.provider.gate = providerGate
  monitor.emit(.pressed(.rightOption))
  await providerGate.waitUntilWaiting()

  #expect(escape.registerCount == 2)
  escape.emit()
  let drained = CompletionProbe()
  let drain = Task {
    await shortcut.drainEvents()
    await drained.complete()
  }
  #expect(await waitForCompletion(drained, timeout: .seconds(1)))

  await providerGate.openGate()
  await drain.value
  await shortcut.waitForTerminalObservation()
  #expect(fixture.coordinator.phase == .idle)
  #expect(fixture.standard.startCount == startCountAfterFirstTap)
  await holdGate.openGate()
  await shortcut.uninstall()
}

@Test @MainActor func handsFreeStartupMonitorLossFinishesAfterProviderReturns()
  async throws
{
  let holdGate = Gate()
  let providerGate = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await holdGate.wait() })
  let monitor = CoordinatorModifierMonitorSpy()
  let escape = CoordinatorEscapeRegistrarSpy()
  let shortcut = GlobalHoldShortcut(
    handler: fixture.coordinator,
    monitor: monitor,
    escapeRegistrar: escape
  )
  try shortcut.configure(.rightOption)

  monitor.emit(.pressed(.rightOption))
  monitor.emit(.released(.rightOption))
  await shortcut.drainEvents()
  let startCountAfterFirstTap = fixture.standard.startCount
  fixture.standard.finalText = "The yellow lamp is on."
  fixture.provider.gate = providerGate
  monitor.emit(.pressed(.rightOption))
  await providerGate.waitUntilWaiting()

  monitor.publish(.failed)
  let drained = CompletionProbe()
  let drain = Task {
    await shortcut.drainEvents()
    await drained.complete()
  }
  #expect(await waitForCompletion(drained, timeout: .seconds(1)))

  await providerGate.openGate()
  await drain.value
  await shortcut.waitForTerminalObservation()
  #expect(fixture.standard.startCount == startCountAfterFirstTap + 1)
  #expect(fixture.standard.finishCount == 1)
  #expect(fixture.saver.savedTexts == ["The yellow lamp is on."])
  await holdGate.openGate()
  await shortcut.uninstall()
}

@Test @MainActor func captureReservationSurvivesDelayedResourceRelease() async throws {
  let releaseGate = Gate()
  let fixture = try Fixture()
  fixture.standard.releaseGate = releaseGate

  await fixture.coordinator.start(mode: .smartCapture)
  let cancelling = Task { await fixture.coordinator.cancel() }
  await releaseGate.waitUntilWaiting()
  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)

  #expect(fixture.provider.requestedKinds == [.standard])
  #expect(fixture.coordinator.phase == .listening(mode: .smartCapture, engine: .standard))
  await releaseGate.openGate()
  await cancelling.value

  #expect(fixture.coordinator.phase == .idle)
  await fixture.coordinator.start(mode: .smartCapture)
  #expect(fixture.provider.requestedKinds == [.standard, .standard])
  await fixture.coordinator.cancel()
}

@Test @MainActor func cancelDuringSynchronousAppleSpeechStartPreventsListeningAndOverlap()
  async throws
{
  let observation = CoordinatorBlockingStartObservation()
  let session = CoordinatorBlockingAppleSpeechSession(observation: observation)
  let engine = AppleSpeechCapture(
    requestPermission: { .granted },
    makeSession: { session }
  )
  let fixture = try Fixture()
  fixture.provider.engines[.standard] = engine
  var events: [DictationCoordinatorEvent] = []
  fixture.coordinator.setEventObserver { events.append($0) }

  let start = Task { @MainActor in
    await fixture.coordinator.start(mode: .smartCapture)
  }
  let watchdog = Task.detached {
    guard observation.waitUntilStart(timeout: .now() + 1) else {
      observation.releaseStart()
      return false
    }
    let cancellation = Task {
      await fixture.coordinator.cancel()
      await fixture.coordinator.start(mode: .smartCapture)
      observation.recordCancellationAccepted()
    }
    observation.waitForCancellationWindow()
    observation.releaseStart()
    await cancellation.value
    return true
  }

  await start.value
  #expect(await watchdog.value)
  await fixture.coordinator.waitForTerminal()

  #expect(observation.cancellationWasAcceptedBeforeRelease)
  #expect(!events.contains { if case .listening = $0.phase { true } else { false } })
  #expect(await session.cancelCount == 1)
  #expect(await session.releaseCount == 1)
  #expect(fixture.provider.requestedKinds == [.standard])
  #expect(fixture.coordinator.phase == .idle)
}

#if CLEAN_DICTATION_ENHANCED_CANDIDATE
@Test @MainActor
func DictationEnhancedCandidateCompositionSharesAdaptiveInferenceAcrossCaptures()
  async throws
{
  let gib: UInt64 = 1_024 * 1_024 * 1_024
  let root = TestPaths.temporaryDirectory()
  defer { TestPaths.remove(root) }
  let repository = URL(fileURLWithPath: "/verified/parakeet")
  let inference = EnhancedInferenceSpy()
  let snapshotProbe = EnhancedResourceSnapshotProbe(
    reclaimableMemoryBytes: 12 * gib
  )
  let composition = DictationEnhancedCandidateComposition(
    applicationSupportURL: root,
    profile: DictationResourceProfile(
      installedMemoryBytes: 24 * gib,
      activeProcessorCount: 8
    ),
    inference: inference,
    snapshot: { snapshotProbe.value },
    verifiedLoadState: { .ready(repositoryURL: repository) }
  )
  defer { composition.stopResourceMonitoring() }

  let activationInference = composition.makeActivationInferenceForTesting()
  #expect(activationInference === composition.adaptiveInference)
  #expect(
    activationInference === composition.makeActivationInferenceForTesting()
  )

  func makeCapture() -> EnhancedSpeechCapture {
    composition.makeEnhancedCapture(
      permissions: grantedEnhancedPermissions(),
      makeAudio: { _ in EnhancedAudioSpy(samples: [0.25]) }
    )
  }

  let first = makeCapture()
  try await first.start(provisional: { _ in }, level: { _ in })
  _ = try await first.finish()

  let second = makeCapture()
  try await second.start(provisional: { _ in }, level: { _ in })
  _ = try await second.finish()

  #expect(inference.loadURLs == [repository])

  snapshotProbe.value = DictationResourceSnapshot(reclaimableMemoryBytes: gib)
  let lowMemoryCapture = makeCapture()
  try await lowMemoryCapture.start(provisional: { _ in }, level: { _ in })
  _ = try await lowMemoryCapture.finish()
  #expect(inference.releaseCount == 1)

  let afterRelease = makeCapture()
  try await afterRelease.start(provisional: { _ in }, level: { _ in })
  _ = try await afterRelease.finish()
  #expect(inference.loadURLs == [repository, repository])
}

@Test @MainActor func EnhancedSpeechRejectsAnUnverifiedModelWithoutStartingAudio() async {
  let inference = EnhancedInferenceSpy()
  let audio = EnhancedAudioSpy(samples: [0.25])
  var standardRecommendations = 0
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: { .unavailable },
    makeInference: { inference },
    makeAudio: { _ in audio },
    recommendStandard: { standardRecommendations += 1 }
  )

  await #expect(throws: DictationFailure.unavailable) {
    try await capture.start(provisional: { _ in }, level: { _ in })
  }

  #expect(inference.loadURLs.isEmpty)
  #expect(inference.releaseCount == 0)
  #expect(audio.startCount == 0)
  #expect(standardRecommendations == 1)
  #expect(!capture.hasActiveResources)
}

@Test @MainActor func EnhancedSpeechUsesMicrophoneOnlyPermissionAndSavedDeviceSelection()
  async throws
{
  let inference = EnhancedInferenceSpy()
  let audio = EnhancedAudioSpy(samples: [])
  var requestedEngine: DictationSpeechEngine?
  var selection: MicrophoneSelection?
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: {
      .ready(repositoryURL: URL(fileURLWithPath: "/verified/parakeet"))
    },
    requestPermission: { engine in
      requestedEngine = engine
      return .granted
    },
    microphoneUID: "usb-microphone",
    microphoneSelectionChanged: { selection = $0 },
    makeInference: { inference },
    makeAudio: { _ in audio }
  )

  try await capture.start(provisional: { _ in }, level: { _ in })

  #expect(requestedEngine == .enhancedLocal)
  #expect(audio.selectedMicrophoneUID == "usb-microphone")
  #expect(selection == .selected(uid: "usb-microphone"))
  await capture.cancel()
}

@Test @MainActor func EnhancedSpeechCapturesMemoryOnly16kMonoFloatSamplesAndReturnsFinalText() async throws {
  let repository = URL(fileURLWithPath: "/verified/parakeet-tdt-0.6b-v2-coreml")
  let inference = EnhancedInferenceSpy()
  inference.result = "  Meet at 3 PM.  "
  let audio = EnhancedAudioSpy(samples: [0.25, -0.5, 0.75], emittedLevel: 0.5)
  var configuration: EnhancedAudioConfiguration?
  var provisional: [String] = []
  var levels: [Float] = []
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: { .ready(repositoryURL: repository) },
    makeInference: { inference },
    makeAudio: {
      configuration = $0
      return audio
    }
  )

  try await capture.start(
    provisional: { provisional.append($0) },
    level: { levels.append($0) }
  )
  let result = try await capture.finish()

  #expect(configuration == .inference)
  #expect(inference.loadURLs == [repository])
  #expect(inference.transcribedSamples == [[0.25, -0.5, 0.75]])
  #expect(result == "Meet at 3 PM.")
  #expect(provisional.isEmpty)
  #expect(levels == [0.5])
  #expect(audio.releaseCount == 1)
  #expect(inference.releaseCount == 1)
  #expect(!capture.hasActiveResources)
  #expect(EnhancedSpeechCapture.isFluidAudioOffline)
}

@Test @MainActor func EnhancedSpeechTreatsWhitespaceOnlyInferenceAsNoSpeech() async throws {
  let inference = EnhancedInferenceSpy()
  inference.result = " \n "
  let audio = EnhancedAudioSpy(samples: [0.1])
  let capture = makeEnhancedCapture(inference: inference, audio: audio)

  try await capture.start(provisional: { _ in }, level: { _ in })

  #expect(try await capture.finish() == nil)
  #expect(audio.releaseCount == 1)
  #expect(inference.releaseCount == 1)
  #expect(!capture.hasActiveResources)
}

@Test @MainActor func EnhancedSpeechReleasesEverythingAfterInferenceFailure() async throws {
  let inference = EnhancedInferenceSpy()
  inference.transcriptionError = EnhancedTestFailure.failed
  let audio = EnhancedAudioSpy(samples: [0.1])
  let capture = makeEnhancedCapture(inference: inference, audio: audio)

  try await capture.start(provisional: { _ in }, level: { _ in })
  await #expect(throws: EnhancedTestFailure.failed) {
    try await capture.finish()
  }

  #expect(audio.releaseCount == 1)
  #expect(inference.releaseCount == 1)
  #expect(!capture.hasActiveResources)
}

@Test @MainActor
func EnhancedSpeechAudioStartFailureDoesNotDowngradeValidModelFiles() async throws {
  let runtime = try makeInstalledEnhancedRuntime()
  defer { runtime.fixture.cleanup() }
  await runtime.installer.refresh()
  await waitForInstalledPresentation(runtime.viewModel)

  let inference = EnhancedInferenceSpy()
  let audio = EnhancedAudioSpy(samples: [], startError: EnhancedTestFailure.failed)
  let capture = EnhancedSpeechCapture(
    modelManager: runtime.installer.manager,
    permissions: grantedEnhancedPermissions(),
    makeInference: { inference },
    makeAudio: { _ in audio }
  )

  await #expect(throws: EnhancedTestFailure.failed) {
    try await capture.start(provisional: { _ in }, level: { _ in })
  }
  await Task.yield()

  #expect(runtime.installer.manager.state == .ready)
  #expect(runtime.installer.snapshot.phase == .installed)
  #expect(runtime.viewModel.presentation.allowsEnhancedPreference)
  #expect(
    DictationRuntime.effectiveEngine(
      preference: .standard,
      presentation: runtime.viewModel.presentation
    ) == .enhancedLocal
  )
  #expect(audio.releaseCount == 1)
  #expect(inference.releaseCount == 1)
  #expect(!capture.hasActiveResources)

  await runtime.installer.refresh()
  await waitForInstalledPresentation(runtime.viewModel)
  #expect(runtime.installer.snapshot.phase == .installed)
  #expect(runtime.viewModel.presentation.allowsEnhancedPreference)
  #expect(
    DictationRuntime.effectiveEngine(
      preference: .standard,
      presentation: runtime.viewModel.presentation
    ) == .enhancedLocal
  )
}

@Test @MainActor
func EnhancedSpeechTranscriptionFailureKeepsTheInstalledRuntimeForTheNextCapture()
  async throws
{
  let runtime = try makeInstalledEnhancedRuntime()
  defer { runtime.fixture.cleanup() }
  await runtime.installer.refresh()
  await waitForInstalledPresentation(runtime.viewModel)

  let inference = EnhancedInferenceSpy()
  inference.transcriptionError = EnhancedTestFailure.failed
  let audio = EnhancedAudioSpy(samples: [0.1])
  let capture = EnhancedSpeechCapture(
    modelManager: runtime.installer.manager,
    permissions: grantedEnhancedPermissions(),
    makeInference: { inference },
    makeAudio: { _ in audio }
  )

  try await capture.start(provisional: { _ in }, level: { _ in })
  await #expect(throws: EnhancedTestFailure.failed) {
    try await capture.finish()
  }

  #expect(runtime.installer.manager.state == .ready)
  #expect(runtime.installer.snapshot.phase == .installed)
  #expect(runtime.viewModel.presentation.allowsEnhancedPreference)
  #expect(
    DictationRuntime.effectiveEngine(
      preference: .standard,
      presentation: runtime.viewModel.presentation
    ) == .enhancedLocal
  )
  #expect(audio.releaseCount == 1)
  #expect(inference.releaseCount == 1)
  #expect(!capture.hasActiveResources)
}

@Test @MainActor
func EnhancedSpeechCancellationDoesNotDowngradeTheInstalledRuntime() async throws {
  let runtime = try makeInstalledEnhancedRuntime()
  defer { runtime.fixture.cleanup() }
  await runtime.installer.refresh()
  await waitForInstalledPresentation(runtime.viewModel)

  let inference = EnhancedInferenceSpy()
  let audio = EnhancedAudioSpy(samples: [], startError: CancellationError())
  let capture = EnhancedSpeechCapture(
    modelManager: runtime.installer.manager,
    permissions: grantedEnhancedPermissions(),
    makeInference: { inference },
    makeAudio: { _ in audio }
  )

  await #expect(throws: CancellationError.self) {
    try await capture.start(provisional: { _ in }, level: { _ in })
  }
  await Task.yield()

  #expect(runtime.installer.manager.state == .ready)
  #expect(runtime.installer.snapshot.phase == .installed)
  #expect(runtime.viewModel.presentation.allowsEnhancedPreference)
  #expect(
    DictationRuntime.effectiveEngine(
      preference: .standard,
      presentation: runtime.viewModel.presentation
    ) == .enhancedLocal
  )
  #expect(audio.releaseCount == 1)
  #expect(inference.releaseCount == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func EnhancedSpeechMarksRepairAndReplaysAudioAfterLoadFailure() async throws {
  let inference = EnhancedInferenceSpy()
  let releaseGate = Gate()
  inference.onRelease = { await releaseGate.openGate() }
  inference.loadError = EnhancedTestFailure.failed
  let audio = EnhancedAudioSpy(samples: [0.25])
  var repairMessages: [String] = []
  var standardRecommendations = 0
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: {
      .ready(repositoryURL: URL(fileURLWithPath: "/verified/parakeet"))
    },
    makeInference: { inference },
    makeAudio: { _ in audio },
    markRepairRequired: { message, _ in repairMessages.append(message) },
    recommendStandard: { standardRecommendations += 1 },
    replayWithApple: { samples, _ in
      #expect(samples == [0.25])
      return "Apple transcript"
    }
  )

  var failures: [Error] = []
  try await capture.start(
    provisional: { _ in },
    level: { _ in },
    failure: { failures.append($0) }
  )
  #expect(try await capture.finish() == "Apple transcript")
  #expect(failures.isEmpty)
  #expect(repairMessages.count == 1)
  #expect(standardRecommendations == 0)
  #expect(audio.startCount == 1)
  #expect(audio.stopCount == 1)
  #expect(!capture.hasActiveResources)
  await releaseGate.wait()
  await capture.releaseResources()
  #expect(inference.releaseCount == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func EnhancedSpeechDoesNotDecodeWithARepositoryThatChangedDuringLoad() async throws {
  let repository = URL(fileURLWithPath: "/verified/parakeet")
  var state: EnhancedModelVerifiedLoadState = .ready(repositoryURL: repository)
  let inference = EnhancedInferenceSpy()
  let releaseGate = Gate()
  inference.onRelease = { await releaseGate.openGate() }
  inference.onLoad = {
    state = .ready(repositoryURL: URL(fileURLWithPath: "/verified/new-parakeet"))
  }
  let audio = EnhancedAudioSpy(samples: [0.25])
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: { state },
    makeInference: { inference },
    makeAudio: { _ in audio }
  )

  var failures: [Error] = []
  try await capture.start(
    provisional: { _ in },
    level: { _ in },
    failure: { failures.append($0) }
  )
  await #expect(throws: UntranscribedDictationRecording.self) {
    try await capture.finish()
  }
  #expect(failures.isEmpty)
  #expect(inference.transcribedSamples.isEmpty)
  #expect(audio.startCount == 1)
  #expect(audio.stopCount == 1)
  #expect(!capture.hasActiveResources)
  await releaseGate.wait()
  await capture.releaseResources()
  #expect(inference.releaseCount == 1)
}

@Test @MainActor func EnhancedSpeechRecommendsStandardAfterAudioConstructionFailure() async {
  let inference = EnhancedInferenceSpy()
  let repository = URL(fileURLWithPath: "/verified/parakeet")
  var repairedRepository: URL?
  var standardRecommendations = 0
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: {
      .ready(repositoryURL: repository)
    },
    makeInference: { inference },
    makeAudio: { _ in throw EnhancedTestFailure.failed },
    markRepairRequired: { _, failedRepository in
      repairedRepository = failedRepository
    },
    recommendStandard: { standardRecommendations += 1 }
  )

  await #expect(throws: EnhancedTestFailure.failed) {
    try await capture.start(provisional: { _ in }, level: { _ in })
  }

  #expect(repairedRepository == nil)
  #expect(standardRecommendations == 1)
  #expect(inference.releaseCount == 1)
  #expect(!capture.hasActiveResources)
}

@Test @MainActor func EnhancedSpeechRecommendsStandardAfterAudioStartFailure() async {
  let inference = EnhancedInferenceSpy()
  let audio = EnhancedAudioSpy(samples: [], startError: EnhancedTestFailure.failed)
  var standardRecommendations = 0
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: {
      .ready(repositoryURL: URL(fileURLWithPath: "/verified/parakeet"))
    },
    makeInference: { inference },
    makeAudio: { _ in audio },
    recommendStandard: { standardRecommendations += 1 }
  )

  await #expect(throws: EnhancedTestFailure.failed) {
    try await capture.start(provisional: { _ in }, level: { _ in })
  }

  #expect(standardRecommendations == 1)
  #expect(audio.cancelCount == 1)
  #expect(audio.releaseCount == 1)
  #expect(inference.releaseCount == 1)
  #expect(!capture.hasActiveResources)
}

@Test @MainActor func EnhancedSpeechDoesNotRecommendStandardAfterCancelledAudioStart() async {
  let inference = EnhancedInferenceSpy()
  let audio = EnhancedAudioSpy(samples: [], startError: CancellationError())
  var standardRecommendations = 0
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: {
      .ready(repositoryURL: URL(fileURLWithPath: "/verified/parakeet"))
    },
    makeInference: { inference },
    makeAudio: { _ in audio },
    recommendStandard: { standardRecommendations += 1 }
  )

  await #expect(throws: CancellationError.self) {
    try await capture.start(provisional: { _ in }, level: { _ in })
  }

  #expect(standardRecommendations == 0)
  #expect(audio.releaseCount == 1)
  #expect(inference.releaseCount == 1)
  #expect(!capture.hasActiveResources)
}

@Test @MainActor func EnhancedSpeechCancellationDropsSamplesAndReleasesEverything() async throws {
  let inference = EnhancedInferenceSpy()
  let audio = EnhancedAudioSpy(samples: [0.4, -0.2])
  let capture = makeEnhancedCapture(inference: inference, audio: audio)

  try await capture.start(provisional: { _ in }, level: { _ in })
  await capture.cancel()

  #expect(audio.cancelCount == 1)
  #expect(audio.releaseCount == 1)
  #expect(inference.cancelCount == 1)
  #expect(inference.transcribedSamples.isEmpty)
  #expect(inference.releaseCount == 1)
  #expect(!capture.hasActiveResources)
}

@Test @MainActor func EnhancedSpeechCancellationDuringLoadReleasesInferenceExactlyOnce() async {
  let loadGate = Gate()
  let lifetime = EnhancedLifetimeTracker()
  var inference: EnhancedInferenceSpy? = EnhancedInferenceSpy(lifetime: lifetime)
  inference?.loadGate = loadGate
  weak let weakInference = inference
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: {
      .ready(repositoryURL: URL(fileURLWithPath: "/verified/parakeet"))
    },
    makeInference: { [weak inference] in inference! },
    makeAudio: { _ in EnhancedAudioSpy(samples: []) }
  )
  let start = Task {
    try await capture.start(provisional: { _ in }, level: { _ in })
  }
  await loadGate.waitUntilWaiting()
  inference = nil

  await capture.cancel()
  try? await start.value

  #expect(lifetime.cancelCount == 1)
  #expect(lifetime.releaseCount == 1)
  #expect(lifetime.deinitCount == 1)
  #expect(weakInference == nil)
  #expect(!capture.hasActiveResources)
}

@Test @MainActor func EnhancedSpeechCancellationCleansResourcesReturnedByLateFluidLoad() async {
  let lifetime = EnhancedLifetimeTracker()
  var loadedResources: FluidEnhancedSpeechResourcesSpy? = .init(lifetime: lifetime)
  weak let weakLoadedResources = loadedResources
  let loader = LateFluidResourcesLoader(resources: loadedResources!)
  loadedResources = nil
  let inference = FluidEnhancedSpeechInference(loadResources: { _ in
    await loader.loadIgnoringCancellation()
  })
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: {
      .ready(repositoryURL: URL(fileURLWithPath: "/verified/parakeet"))
    },
    makeInference: { inference },
    makeAudio: { _ in EnhancedAudioSpy(samples: []) }
  )
  let start = Task {
    try await capture.start(provisional: { _ in }, level: { _ in })
  }
  await loader.waitUntilWaiting()

  await inference.cancel()
  let cancellation = Task {
    await capture.cancel()
  }
  await loader.release()
  await cancellation.value
  try? await start.value

  #expect(lifetime.cancelCount == 0)
  #expect(lifetime.releaseCount == 1)
  #expect(lifetime.deinitCount == 1)
  #expect(weakLoadedResources == nil)
  #expect(!inference.hasLoadedResources)
  #expect(!capture.hasActiveResources)
}

@Test @MainActor func EnhancedSpeechCancellationDuringTranscriptionHasNoStaleFinish() async throws {
  let transcriptionGate = Gate()
  let inferenceLifetime = EnhancedLifetimeTracker()
  let audioLifetime = EnhancedLifetimeTracker()
  var inference: EnhancedInferenceSpy? = EnhancedInferenceSpy(lifetime: inferenceLifetime)
  inference?.transcriptionGate = transcriptionGate
  inference?.ignoresCancellation = true
  var audio: EnhancedAudioSpy? = EnhancedAudioSpy(
    samples: [0.4],
    lifetime: audioLifetime
  )
  weak let weakInference = inference
  weak let weakAudio = audio
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: {
      .ready(repositoryURL: URL(fileURLWithPath: "/verified/parakeet"))
    },
    makeInference: { [weak inference] in inference! },
    makeAudio: { [weak audio] _ in audio! }
  )
  try await capture.start(provisional: { _ in }, level: { _ in })
  let finish = Task {
    try await capture.finish()
  }
  await transcriptionGate.waitUntilWaiting()
  inference = nil
  audio = nil

  await capture.cancel()
  await #expect(throws: CancellationError.self) {
    try await finish.value
  }

  #expect(inferenceLifetime.cancelCount == 1)
  #expect(inferenceLifetime.releaseCount == 1)
  #expect(inferenceLifetime.deinitCount == 1)
  #expect(audioLifetime.releaseCount == 1)
  #expect(audioLifetime.deinitCount == 1)
  #expect(weakInference == nil)
  #expect(weakAudio == nil)
  #expect(!capture.hasActiveResources)
}

@Test @MainActor func EnhancedSpeechReleaseResourcesIsTerminalAndIdempotent() async throws {
  let inference = EnhancedInferenceSpy()
  let audio = EnhancedAudioSpy(samples: [0.2])
  let capture = makeEnhancedCapture(inference: inference, audio: audio)

  try await capture.start(provisional: { _ in }, level: { _ in })
  await capture.releaseResources()
  await capture.releaseResources()

  #expect(audio.releaseCount == 1)
  #expect(inference.releaseCount == 1)
  #expect(!capture.hasActiveResources)
}

@Test func EnhancedSpeechAudioTapHandlerCanRunOffMainActor() async throws {
  let inputFormat = try #require(
    AVAudioFormat(
      commonFormat: .pcmFormatFloat32,
      sampleRate: 48_000,
      channels: 1,
      interleaved: false
    )
  )
  let outputFormat = try #require(
    AVAudioFormat(
      commonFormat: .pcmFormatFloat32,
      sampleRate: 16_000,
      channels: 1,
      interleaved: false
    )
  )
  let converter = try EnhancedAudioStreamConverter(
    inputFormat: inputFormat,
    outputFormat: outputFormat,
    level: { _ in }
  )
  let buffer = try enhancedAudioBuffer(
    format: inputFormat,
    frameCount: 2_400,
    value: 0.25
  )
  let handler = EnhancedSpeechAudioTapHandler.makeHandler(for: converter)

  await Task.detached {
    handler(buffer, AVAudioTime(hostTime: 0))
  }.value
  let samples = try converter.finishAndTakeSamples()

  #expect(samples.count == 800)
  #expect(abs((samples.last ?? 0) - 0.25) < 0.05)
}

@Test func EnhancedSpeechSequentialConversionDrainsTheFinalResamplerFrames() throws {
  let inputFormat = try #require(
    AVAudioFormat(
      commonFormat: .pcmFormatFloat32,
      sampleRate: 48_000,
      channels: 1,
      interleaved: false
    )
  )
  let outputFormat = try #require(
    AVAudioFormat(
      commonFormat: .pcmFormatFloat32,
      sampleRate: 16_000,
      channels: 1,
      interleaved: false
    )
  )
  let converter = try EnhancedAudioStreamConverter(
    inputFormat: inputFormat,
    outputFormat: outputFormat,
    level: { _ in }
  )

  try converter.append(enhancedAudioBuffer(
    format: inputFormat,
    frameCount: 2_400,
    value: 0.25
  ))
  try converter.append(enhancedAudioBuffer(
    format: inputFormat,
    frameCount: 2_400,
    value: 0.5
  ))
  let samples = try converter.finishAndTakeSamples()

  #expect(samples.count == 1_600)
  #expect(abs((samples.last ?? 0) - 0.5) < 0.05)
}

@MainActor
private func makeEnhancedCapture(
  inference: EnhancedInferenceSpy,
  audio: EnhancedAudioSpy
) -> EnhancedSpeechCapture {
  EnhancedSpeechCapture(
    verifiedLoadState: {
      .ready(repositoryURL: URL(fileURLWithPath: "/verified/parakeet"))
    },
    makeInference: { inference },
    makeAudio: { _ in audio }
  )
}

@MainActor
private struct InstalledEnhancedRuntime {
  let fixture: TestManagerFixture
  let installer: EnhancedModelManagerInstaller
  let viewModel: AdmittedModelSettingsViewModel
}

@MainActor
private func makeInstalledEnhancedRuntime() throws -> InstalledEnhancedRuntime {
  let descriptor = TestDescriptors.tinyAdmittedASR
  let fixture = try TestManagers.manager(
    descriptor: descriptor,
    artifactIdentity: TestArtifacts.identity(matching: descriptor),
    manifest: TestManifests.tiny,
    transport: ModelDownloadingProbe(bytes: TestFixtures.tinyBytes),
    refreshFixture: .ready
  )
  let installer = try EnhancedModelManagerInstaller(
    manager: fixture.manager,
    descriptor: descriptor,
    startup: {},
    calibrate: {}
  )
  return InstalledEnhancedRuntime(
    fixture: fixture,
    installer: installer,
    viewModel: AdmittedModelSettingsViewModel(installer: installer)
  )
}

@MainActor
private func grantedEnhancedPermissions() -> DictationPermissionController {
  DictationPermissionController(
    microphoneStatus: { .authorized },
    speechStatus: { .authorized },
    requestMicrophone: { true },
    requestSpeech: { true }
  )
}

@MainActor
private func waitForInstalledPresentation(
  _ viewModel: AdmittedModelSettingsViewModel
) async {
  for _ in 0..<100 {
    if viewModel.presentation.allowsEnhancedPreference { return }
    await Task.yield()
  }
}

@MainActor
private func waitForRepairPresentation(
  _ viewModel: AdmittedModelSettingsViewModel
) async {
  for _ in 0..<100 {
    if !viewModel.presentation.allowsEnhancedPreference { return }
    await Task.yield()
  }
}

private func isRepairRequired(_ state: EnhancedModelState) -> Bool {
  if case .repairRequired = state { return true }
  return false
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func warmTakeThatCannotBeParkedIsSavedOnceDespiteEarlierPendingWork(hasCheckpoint: Bool)
  async throws
{
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PendingDictationStore(
    rootURL: root,
    limits: PendingDictationLimits(maximumCount: 1, maximumBytes: 1_000, maximumAge: 60)
  )
  let first = UUID()
  try store.persist(id: first, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  let queue = PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { false }, publish: { _ in }
  )
  let fixture = try Fixture(preferred: .enhancedLocal)
  fixture.coordinator.setPendingDictationQueue(queue)
  let inference = EnhancedInferenceSpy()
  let samples: [Float] = [0.5, 0.75]
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: { .ready(repositoryURL: URL(fileURLWithPath: "/verified/parakeet")) },
    makeInference: { inference },
    makeAudio: { _ in EnhancedAudioSpy(samples: samples) },
    canReplayWithApple: { _, _ in false },
    defersColdRecording: true
  )
  let provider = fixture.provider
  provider.engines[.enhancedLocal] = capture
  var checkpointResults: [Bool] = []
  if hasCheckpoint {
    capture.checkpointColdRecording = { recording in
      guard let id = provider.captureIDs.last else { return false }
      let stored = await queue.checkpoint(recording, id: id, automaticallyFiles: true)
      checkpointResults.append(stored)
      return stored
    }
  }
  var backlogResults: [Bool] = []
  capture.shouldDeferRecording = {
    guard let id = provider.captureIDs.last else { return false }
    let waiting = await queue.hasEarlierReplayableAutomaticWork(excluding: id)
    backlogResults.append(waiting)
    return waiting
  }

  await fixture.coordinator.start(mode: .smartCapture)
  let second = try #require(provider.captureIDs.last)
  while capture.runtimeMeasurements.modelReadyAt == nil {
    try Task.checkCancellation()
    await Task.yield()
  }
  await fixture.coordinator.finish()

  #expect(backlogResults == [true])
  #expect(checkpointResults == (hasCheckpoint ? [false] : []))
  #expect(inference.transcribedSamples == [samples])
  #expect(fixture.saver.savedTexts == ["Transcript"])
  #expect(fixture.saver.savedCaptureIDs == [second])
  #expect(!queue.isCheckpointed(second))
  #expect(store.pending().map(\.id) == [first])
}
#endif

@Test(arguments: [false, true]) @MainActor
func aggregateFilingUsesOneSaveReceiptAndPreservesHistoryPreference(_ historyEnabled: Bool)
  async throws
{
  let fixture = try Fixture(historyEnabled: historyEnabled)
  let text = "Alpha task. Beta task."
  let plan = try coordinatorFilingPlan(fixture, text: text)
  fixture.standard.finalText = text
  fixture.router.result = .filing(plan)
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  #expect(fixture.saver.savedFilingPlans == [plan])
  #expect(fixture.saver.savedTexts == [text])
  #expect(fixture.coordinator.recoveryReceipt?.filing?.insertions.count == 2)
  #expect(fixture.coordinator.routingAmbiguity == nil)
  #expect(try await fixture.history.list().count == (historyEnabled ? 1 : 0))
}

@Test(arguments: [false, true]) @MainActor
func namedAndInboxPreservesPartialSplitWithoutReview(_ hasInbox: Bool) async throws {
  let fixture = try Fixture(offersInboxReview: false)
  let (plan, fleck, school) = try await preparePartialFiling(fixture, hasInbox: hasInbox)
  let inboxID = try #require(plan.reviewInboxID)

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let receipt = try #require(fixture.coordinator.recoveryReceipt)
  let records = try await fixture.history.list()
  let record = try #require(records.first)
  #expect(records.count == 1)
  #expect(record.id == receipt.captureID)
  #expect(record.requiresInboxReview == nil)
  #expect(record.destination?.noteID == inboxID)
  #expect(Set(record.filedDestinations?.map(\.noteID) ?? []) == [fleck.noteID, inboxID])
  #expect(fixture.saver.savedFilingPlans == [plan])
  #expect(fixture.saver.savedTexts.map { Array($0.utf8) } == [Array(plan.text.utf8)])
  #expect(fixture.coordinator.routingAmbiguity == nil)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() == nil)
  #expect(await fixture.coordinator.chooseDestination(
    captureID: receipt.captureID, noteID: school.noteID
  ) == nil)
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoReceipts == [receipt])
  #expect(fixture.saver.moveReceipts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
}

@Test(arguments: [false, true]) @MainActor
func namedAndInboxPreservesActualNamedAndSplitRules(_ split: Bool) async throws {
  let fixture = try Fixture(
    destinationRouter: TopicAwareDictationRouter(adjudicator: nil), offersInboxReview: false
  )
  let math = DictationDestination(noteID: UUID(), title: "Math Homework")
  let fleck = DictationDestination(noteID: UUID(), title: "Fleck Dev")
  fixture.saver.destinations += [math, fleck]
  fixture.saver.semanticContexts[math.noteID] =
    "Problem set due dates and worksheet deadlines for calculus class"
  fixture.saver.semanticContexts[fleck.noteID] =
    "Dictation router sends captures to inbox. Routing tests and release notes for the editor"
  let homework = "i need to finish problem set four for math homework"
  let software = " also the fleck dictation router sends everything to the inbox and add a test for that"
  let text = split ? homework + software : "finish problem set four for math homework it is due friday"
  fixture.standard.finalText = text

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let receipt = try #require(fixture.coordinator.recoveryReceipt)
  #expect(receipt.noteID == math.noteID)
  #expect(fixture.saver.savedTexts.map { Array($0.utf8) } == [Array(text.utf8)])
  if split {
    let plan = try #require(fixture.saver.savedFilingPlans.first)
    #expect(fixture.saver.savedFilingPlans.count == 1)
    #expect(plan.outputs.map(\.destinationID) == [math.noteID, fleck.noteID])
    #expect(plan.outputs.map { Array($0.text.utf8) } == [Array(homework.utf8), Array(software.utf8)])
  } else {
    #expect(fixture.saver.savedFilingPlans.isEmpty)
  }
  #expect(try await fixture.history.list().first?.requiresInboxReview == nil)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() == nil)
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoReceipts == [receipt])
}

@Test(arguments: [false, true]) @MainActor
func partialFilingReviewsTheInboxReceiptAndMovesOnlyItsReviewInsertion(_ hasInbox: Bool)
  async throws
{
  let advisor = InboxAdviceProbe(response: nil)
  let fixture = try Fixture(inboxAdvisor: advisor)
  let (plan, fleck, school) = try await preparePartialFiling(fixture, hasInbox: hasInbox)
  let inboxID = try #require(plan.reviewInboxID)
  #expect(plan.newInboxID == (hasInbox ? nil : inboxID))

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let chooser = try #require(fixture.coordinator.inboxDestinationMenuSnapshot())
  let receipt = try #require(fixture.coordinator.recoveryReceipt)
  let originalFiling = try #require(receipt.filing)
  #expect(fixture.saver.savedFilingPlans == [plan])
  #expect(chooser.inboxID == inboxID)
  #expect(receipt.noteID == inboxID)
  #expect(chooser.ambiguity.captureID == receipt.captureID)
  #expect(chooser.ambiguity.choices.map(\.destination) == [school, fleck])
  #expect(await advisor.transcripts.isEmpty)
  let initial = try #require(await fixture.history.list().first)
  #expect(initial.id == receipt.captureID)
  #expect(initial.destination?.noteID == inboxID)
  #expect(initial.requiresInboxReview == true)
  #expect(Set(initial.filedDestinations?.map(\.noteID) ?? []) == [fleck.noteID, inboxID])

  #expect(await fixture.coordinator.chooseDestination(
    captureID: receipt.captureID, noteID: school.noteID
  ) == .completed)
  let moved = try #require(fixture.coordinator.recoveryReceipt)
  let movedFiling = try #require(moved.filing)
  #expect(fixture.saver.moveReceipts == [receipt])
  #expect(moved.captureID == receipt.captureID)
  #expect(moved.noteID == school.noteID)
  #expect(movedFiling.insertions.first { $0.noteID == fleck.noteID }
    == originalFiling.insertions.first { $0.noteID == fleck.noteID })
  #expect(movedFiling.insertions.first { $0.noteID == school.noteID }?.digest
    == originalFiling.insertions.first { $0.noteID == inboxID }?.digest)

  let history = try await fixture.history.list()
  let corrected = try #require(history.first)
  #expect(history.count == 1)
  #expect(corrected.id == initial.id)
  #expect(corrected.rawTranscript == initial.rawTranscript)
  #expect(corrected.destination == school)
  #expect(corrected.requiresInboxReview == nil)
  #expect(Set(corrected.filedDestinations?.map(\.noteID) ?? []) == [fleck.noteID, school.noteID])
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() == nil)
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoReceipts == [moved])
  #expect(try await fixture.history.list().isEmpty)
}

@Test(arguments: [false, true]) @MainActor
func keepingPartialFilingInInboxPreservesTheAggregateUndo(_ historyEnabled: Bool) async throws {
  let fixture = try Fixture(historyEnabled: historyEnabled)
  let (plan, fleck, _) = try await preparePartialFiling(fixture)
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let receipt = try #require(fixture.coordinator.recoveryReceipt)
  #expect(receipt.noteID == plan.reviewInboxID)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() != nil)
  #expect(await fixture.coordinator.chooseDestination(
    captureID: receipt.captureID, noteID: nil
  ) == .completed)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() == nil)
  #expect(fixture.coordinator.recoveryReceipt == receipt)
  #expect(fixture.saver.moveReceipts.isEmpty)
  let history = try await fixture.history.list()
  if historyEnabled {
    let kept = try #require(history.first)
    #expect(kept.id == receipt.captureID)
    #expect(kept.requiresInboxReview == nil)
    #expect(Set(kept.filedDestinations?.map(\.noteID) ?? []) == [fleck.noteID, fixture.inbox.noteID])
  } else {
    #expect(history.isEmpty)
  }
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoReceipts == [receipt])
  #expect(try await fixture.history.list().isEmpty)
}

@Test @MainActor func partialFilingHistoryRetryDoesNotMoveTheReviewInsertionTwice() async throws {
  let fixture = try Fixture(historyMovedSaveError: TestError.failed)
  let (_, _, school) = try await preparePartialFiling(fixture)
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let original = try #require(fixture.coordinator.recoveryReceipt)
  let failure = DictationDestinationChoiceResult.failed(
    status: "School saved · retry",
    message: "Still saved to School. Dictation History could not be updated. Retry School in Dictation History."
  )
  #expect(await fixture.coordinator.chooseDestination(
    captureID: original.captureID, noteID: school.noteID
  ) == failure)
  let moved = try #require(fixture.coordinator.recoveryReceipt)
  #expect(moved.noteID == school.noteID)
  #expect(moved.filing?.insertions.count == 2)
  #expect(await fixture.coordinator.chooseDestination(
    captureID: original.captureID, noteID: school.noteID
  ) == failure)
  #expect(fixture.saver.moveReceipts == [original])
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoReceipts == [moved])
}

@Test @MainActor func partialFilingMakesACommittedMoveRetryableFromHistory() async throws {
  let fault = FirstMovedHistorySaveFault()
  let fixture = try Fixture(beforeHistorySave: { try await fault.check($0) })
  let (_, fleck, school) = try await preparePartialFiling(fixture)
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let inboxReceipt = try #require(fixture.coordinator.recoveryReceipt)
  let initial = try #require(await fixture.history.list().first)
  #expect(initial.requiresInboxReview == true)
  let attempt = await fixture.coordinator.chooseDestination(captureID: initial.id, noteID: school.noteID)
  guard case .failed = attempt else {
    Issue.record("Expected the note move to succeed and its first History write to fail")
    return
  }
  let moved = try #require(fixture.coordinator.recoveryReceipt)
  #expect(moved.noteID == school.noteID)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(try await fixture.history.list() == [initial])

  let retry = try #require(fixture.coordinator.inboxDestinationMenuSnapshot())
  #expect(retry.ambiguity.captureID == initial.id)
  #expect(retry.ambiguity.choices.map(\.destination) == [school])
  #expect(retry.currentDestinationID == school.noteID)
  #expect(retry.currentDestinationID != retry.inboxID)
  let destination = try #require(retry.ambiguity.choices.first?.destination)
  #expect(await fixture.coordinator.chooseDestination(captureID: initial.id, noteID: nil) == nil)
  #expect(await fixture.coordinator.chooseDestination(captureID: initial.id, noteID: fleck.noteID) == nil)
  #expect(fixture.saver.moveReceipts == [inboxReceipt])
  #expect(await fixture.coordinator.chooseDestination(
    captureID: retry.ambiguity.captureID, noteID: destination.noteID
  ) == .completed)
  #expect(fixture.saver.moveReceipts == [inboxReceipt])
  #expect(fixture.coordinator.recoveryReceipt == moved)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() == nil)

  let rows = try await fixture.history.list()
  #expect(rows.count == 1)
  let updated = try #require(rows.first)
  #expect(updated.id == initial.id)
  #expect(updated.destination == school)
  #expect(updated.requiresInboxReview == nil)
  #expect(Set(updated.filedDestinations?.map(\.noteID) ?? []) == [fleck.noteID, school.noteID])
  let visible = fixture.historyController.records
  #expect(visible.map(\.id) == [updated.id])
  #expect(visible.first?.destination == updated.destination)
  #expect(visible.first?.requiresInboxReview == updated.requiresInboxReview)
  #expect(visible.first?.filedDestinations == updated.filedDestinations)
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoReceipts == [moved])
  #expect(try await fixture.history.list().isEmpty)
}

private actor FirstMovedHistorySaveFault {
  private var armed = true

  func check(_ record: DictationHistoryRecord) throws {
    if armed, record.destination?.title == "School" {
      armed = false
      throw TestError.failed
    }
  }
}

@Test @MainActor func partialFilingLearnsOnlyTheReviewedThought() async throws {
  let fixture = try Fixture()
  let (plan, fleck, school) = try await preparePartialFiling(fixture)
  let reviewText = try #require(plan.reviewText)
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let receipt = try #require(fixture.coordinator.recoveryReceipt)
  #expect(await fixture.coordinator.chooseDestination(
    captureID: receipt.captureID, noteID: school.noteID
  ) == .completed)

  fixture.router.result = .ambiguous([
    .init(destination: fleck, contextHint: ""),
    .init(destination: school, contextHint: ""),
  ])
  fixture.standard.finalText = plan.text
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  #expect(fixture.coordinator.routingAmbiguity?.choices.map(\.destination) == [fleck, school])

  fixture.standard.finalText = reviewText
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  #expect(fixture.coordinator.routingAmbiguity?.choices.map(\.destination) == [school, fleck])
}

@Test(arguments: [false, true], [false, true]) @MainActor
func aggregateFilingCancellationCompensatesWholeReceiptOrPreservesRecovery(
  _ undoSucceeds: Bool, _ partial: Bool
) async throws {
  let fixture = try Fixture()
  let plan: DictationFilingPlan
  if partial {
    plan = try await preparePartialFiling(fixture, hasInbox: false).0
  } else {
    plan = try coordinatorFilingPlan(fixture, text: "Alpha task. Beta task.")
  }
  let text = plan.text
  let gate = Gate()
  fixture.standard.finalText = text
  fixture.router.result = .filing(plan)
  fixture.saver.saveGate = gate
  fixture.saver.undoSucceeds = undoSucceeds
  await fixture.coordinator.start(mode: .smartCapture)
  let finishing = Task { await fixture.coordinator.finish() }
  await gate.waitUntilWaiting()
  let cancelling = Task { await fixture.coordinator.cancel() }
  while fixture.coordinator.latestRuntimeMeasurements.cancellationRequestedAt == nil {
    await Task.yield()
  }
  await gate.openGate()
  await cancelling.value
  await finishing.value
  #expect(fixture.saver.undoCount == 1)
  #expect(fixture.saver.undoReceipts.first?.filing?.insertions.count == 2)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() == nil)
  if partial {
    #expect(fixture.saver.undoReceipts.first?.noteID == plan.reviewInboxID)
  }
  if undoSucceeds {
    #expect(fixture.saver.savedTexts.isEmpty)
    #expect(try await fixture.history.list().isEmpty)
    #expect(fixture.coordinator.phase == .idle)
  } else {
    #expect(fixture.saver.savedTexts == [text])
    #expect(fixture.coordinator.copyableTranscript == text)
    #expect(fixture.coordinator.recoveryReceipt?.filing?.insertions.count == 2)
    #expect(fixture.coordinator.phase == .failed("Dictation was saved but could not be undone."))
    if partial {
      #expect(try await fixture.history.list().first?.destination?.noteID == plan.reviewInboxID)
    }
  }
}

@Test @MainActor func explicitFocusedCaptureNeverUsesSemanticFilingPlan() async throws {
  let fixture = try Fixture()
  let text = "Alpha task. Beta task."
  fixture.router.result = .filing(try coordinatorFilingPlan(fixture, text: text))
  fixture.standard.finalText = text
  await fixture.coordinator.start(mode: .focused, editor: fixture.editor)
  await fixture.coordinator.finish()
  #expect(fixture.router.callCount == 0)
  #expect(fixture.saver.savedFilingPlans.isEmpty)
  #expect(fixture.editor.committedTexts == [text])
  #expect(fixture.saver.flushCount == 1)
}

@Test @MainActor func staleAggregatePlanFallsBackToWholeCaptureWithoutPartialFiling() async throws {
  let fixture = try Fixture()
  let text = "Alpha task. Beta task."
  let plan = try coordinatorFilingPlan(fixture, text: text)
  fixture.saver.semanticContexts[plan.outputs[1].destinationID] = "changed after routing snapshot"
  fixture.router.result = .filing(plan)
  fixture.standard.finalText = text
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  #expect(fixture.saver.savedFilingPlans.isEmpty)
  #expect(fixture.saver.savedTexts == [text])
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
}

@MainActor
private func preparePartialFiling(
  _ fixture: Fixture, hasInbox: Bool = true
) async throws -> (DictationFilingPlan, DictationDestination, DictationDestination) {
  let text = "For Fleck, fix recording and for botany, press leaves"
  let fleck = DictationDestination(noteID: UUID(), title: "Fleck")
  let school = DictationDestination(noteID: UUID(), title: "School")
  fixture.saver.destinations = (hasInbox ? [fixture.inbox] : []) + [school, fleck]
  fixture.saver.semanticContexts[fleck.noteID] = "Fix recording"
  let analysis = await TopicAwareDictationRouter().analyze(
    transcript: text,
    candidates: fixture.saver.activeDestinations(),
    inboxID: hasInbox ? fixture.inbox.noteID : nil
  )
  guard case .filing(let plan) = analysis.decision else {
    Issue.record("Expected partial filing for the recognized Fleck topic; got \(analysis)")
    throw TestError.failed
  }
  try #require(plan.reviewInboxID != nil)
  fixture.standard.finalText = text
  fixture.router.result = .filing(plan)
  return (plan, fleck, school)
}

@MainActor
private func coordinatorFilingPlan(_ fixture: Fixture, text: String) throws -> DictationFilingPlan {
  let destinations = [
    DictationDestination(noteID: UUID(), title: "Alpha"),
    DictationDestination(noteID: UUID(), title: "Beta"),
  ]
  fixture.saver.destinations += destinations
  let chunks = try #require(DictationFilingPlan.hostChunks(in: text))
  try #require(chunks.count == destinations.count)
  return try #require(DictationFilingPlan.make(
    text: text,
    fragments: zip(chunks, destinations).map {
      .init(text: $0.0, destinationID: $0.1.noteID)
    },
    candidates: fixture.saver.activeDestinations(), inboxID: fixture.inbox.noteID
  ))
}

@Test(arguments: [false, true]) @MainActor
func untranscribedRecordingIsRecoverableWithoutPersistingAudioOrAcceptingAnotherCapture(
  historyEnabled: Bool
) async throws {
  let processing = ProcessingProbe(
    finishError: UntranscribedDictationRecording(samples: [0.25, -0.5], sampleRate: 16_000)
  )
  let fixture = try Fixture(processing: processing, historyEnabled: historyEnabled)
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let recovery = try #require(fixture.historyController.temporaryRecoveryRecord)
  #expect(fixture.historyController.visibleRecords.map(\.id) == [recovery.id])
  #expect(fixture.historyController.records.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
  #expect(fixture.coordinator.recoveryAction == .openHistory)
  #expect(fixture.coordinator.beginShortcut(editor: nil) == nil)
  #expect(processing.beginCount == 1)

  #expect(await fixture.historyController.delete(recovery.id))
  #expect(fixture.historyController.visibleRecords.isEmpty)
  await fixture.coordinator.start(mode: .smartCapture)
  #expect(processing.beginCount == 2)
  await fixture.coordinator.cancel()
}

@MainActor
private final class Fixture {
  private let preference: PreferenceBox
  var preferred: DictationSpeechEngine {
    get { preference.value }
    set { preference.value = newValue }
  }
  let standard = FakeSpeechEngine(kind: .standard)
  let enhanced = FakeSpeechEngine(kind: .enhancedLocal)
  let provider: FakeEngineProvider
  let cleaner = FakeCleaner()
  let router = FakeRouter()
  let saver: FakeSaver
  let editor = FakeEditor()
  let history: DictationHistoryStore
  let historyController: DictationHistoryController
  let inbox = DictationDestination(noteID: UUID(), title: "Inbox")
  let coordinator: DictationCoordinator

  init(
    transcriptCleaner: (any TranscriptCleaning)? = nil,
    processing: (any DictationProcessing)? = nil,
    destinationRouter: (any DestinationRouting)? = nil,
    inboxAdvisor: (any DictationInboxAdvising)? = nil,
    offersInboxReview: Bool = true,
    captureContextProvider: (@MainActor (
      UUID, UInt64, DictationSpeechEngine
    ) async throws -> LocalWritingCaptureContext)? = nil,
    providesCaptureContext: Bool = true,
    onFocusedEditorRollback: (() -> Void)? = nil,
    onFocusedProvisionalUpdate: (() -> Void)? = nil,
    preferred: DictationSpeechEngine = .standard,
    historyEnabled: Bool = true,
    historySaveError: Error? = nil,
    historyMovedSaveError: Error? = nil,
    beforeHistorySave: (@Sendable (DictationHistoryRecord) async throws -> Void)? = nil,
    historyFinalSaveGate: Gate? = nil,
    historyDeleteError: Error? = nil,
    clock: DictationClock = .live,
    holdSleeper: @escaping @Sendable (Duration) async -> Void = { _ in }
  ) throws {
    preference = PreferenceBox(value: preferred)
    provider = FakeEngineProvider()
    saver = FakeSaver()
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    history = DictationHistoryStore(rootURL: root)
    historyController = DictationHistoryController(
      load: { [history] in try await history.list() },
      save: { [history] record in
        if record.insertionOutcome == .saved, let historyFinalSaveGate {
          await historyFinalSaveGate.wait()
        }
        if let historySaveError { throw historySaveError }
        if record.destination?.title != "Inbox", let historyMovedSaveError {
          throw historyMovedSaveError
        }
        try await beforeHistorySave?(record)
        try await history.save(record)
      },
      delete: { [history] id in
        if let historyDeleteError { throw historyDeleteError }
        try await history.delete(id: id)
      },
      clear: { [history] in try await history.clear() }
    )
    saver.destinations = [inbox]
    editor.onCancelFocusedDictation = onFocusedEditorRollback
    editor.onFocusedProvisionalUpdate = onFocusedProvisionalUpdate
    provider.engines = [.standard: standard, .enhancedLocal: enhanced]
    let effectiveCaptureContextProvider: (@MainActor (
      UUID, UInt64, DictationSpeechEngine
    ) async throws -> LocalWritingCaptureContext)?
    if let captureContextProvider {
      effectiveCaptureContextProvider = captureContextProvider
    } else if processing != nil, providesCaptureContext {
      effectiveCaptureContextProvider = { captureID, generation, engine in
        try coordinatorDictionaryContext(
          captureID: captureID,
          generation: generation,
          engine: engine
        )
      }
    } else {
      effectiveCaptureContextProvider = nil
    }
    coordinator = DictationCoordinator(
      engineProvider: provider,
      preferredEngine: { [preference] in preference.value },
      cleaner: transcriptCleaner ?? cleaner,
      router: destinationRouter ?? router,
      saver: saver,
      historyController: historyController,
      offersInboxReview: offersInboxReview,
      historyEnabled: { historyEnabled },
      processing: processing,
      captureContextProvider: effectiveCaptureContextProvider,
      inboxAdvisor: inboxAdvisor,
      clock: clock,
      holdSleeper: holdSleeper
    )
  }
}

@MainActor
private final class CoordinatorModifierMonitorSpy: ModifierKeyMonitoring {
  var transitionHandler: ((ModifierKeyTransition) -> Void)?
  var stateHandler: ((ModifierMonitorState) -> Void)?
  var accessGranted = true

  func start() throws {
    stateHandler?(.running)
  }

  func stop() {
    stateHandler?(.stopped)
  }

  func requestAccess() -> Bool {
    accessGranted
  }

  func emit(_ transition: ModifierKeyTransition) {
    transitionHandler?(transition)
  }

  func publish(_ state: ModifierMonitorState) {
    stateHandler?(state)
  }
}

@MainActor
private final class CoordinatorEscapeRegistrarSpy: EscapeHotKeyRegistering {
  var eventHandler: (() -> Void)?
  private(set) var registerCount = 0
  private(set) var unregisterCount = 0

  func register() throws {
    registerCount += 1
  }

  func unregister() {
    unregisterCount += 1
  }

  func emit() {
    eventHandler?()
  }
}

@MainActor
private final class FakeSpeechEngine: SpeechEngine {
  let kind: DictationSpeechEngine
  var measurements = DictationRuntimeMeasurements.empty
  var runtimeMeasurements: DictationRuntimeMeasurements { measurements }
  var startError: Error?
  var finishError: Error?
  var onStart: (() -> Void)?
  var finalText: String?
  var startGate: Gate?
  var finishGate: Gate?
  var releaseGate: Gate?
  var startCompletionObserver: Gate?
  private var provisional: (@MainActor (String) -> Void)?
  private var level: (@MainActor (Float) -> Void)?
  private var levelCallbacks: [@MainActor (Float) -> Void] = []
  private var failure: (@MainActor (Error) -> Void)?
  var startCount = 0
  var finishCount = 0
  var cancelCount = 0
  var releaseCount = 0

  init(kind: DictationSpeechEngine) { self.kind = kind }

  func start(provisional: @escaping @MainActor (String) -> Void, level: @escaping @MainActor (Float) -> Void) async throws {
    startCount += 1
    self.provisional = provisional
    self.level = level
    levelCallbacks.append(level)
    onStart?()
    if let startGate { await startGate.wait() }
    if let startError { throw startError }
    if let startCompletionObserver {
      Task { @MainActor in await startCompletionObserver.openGate() }
    }
  }

  func start(
    provisional: @escaping @MainActor (String) -> Void,
    level: @escaping @MainActor (Float) -> Void,
    failure: @escaping @MainActor (Error) -> Void
  ) async throws {
    self.failure = failure
    try await start(provisional: provisional, level: level)
  }

  func finish() async throws -> String? {
    finishCount += 1
    if let finishGate { await finishGate.wait() }
    if let finishError { throw finishError }
    return finalText
  }

  func cancel() async { cancelCount += 1 }
  func releaseResources() async {
    releaseCount += 1
    if let releaseGate { await releaseGate.wait() }
  }
  func emitProvisional(_ text: String) { provisional?(text) }
  func emitLevel(_ value: Float) { level?(value) }
  func emitLevel(fromCaptureAt index: Int, value: Float) {
    levelCallbacks[index](value)
  }
  func emitFailure(_ error: Error) { failure?(error) }
}

@MainActor
private final class FakeEngineProvider: SpeechEngineProviding {
  var engines: [DictationSpeechEngine: any SpeechEngine] = [:]
  var requestedKinds: [DictationSpeechEngine] = []
  var gate: Gate?
  private(set) var captureIDs: [UUID] = []
  private var requestWaiters: [CheckedContinuation<Void, Never>] = []

  func engineForCapture(
    preferred: DictationSpeechEngine, captureID: UUID?
  ) async throws -> any SpeechEngine {
    if let captureID { captureIDs.append(captureID) }
    return try await engineForCapture(preferred: preferred)
  }

  func engineForCapture(preferred: DictationSpeechEngine) async throws -> any SpeechEngine {
    requestedKinds.append(preferred)
    let waiters = requestWaiters
    requestWaiters = []
    waiters.forEach { $0.resume() }
    if let gate { await gate.wait() }
    guard let engine = engines[preferred] else { throw TestError.failed }
    return engine
  }

  func waitUntilRequested() async {
    guard requestedKinds.isEmpty else { return }
    await withCheckedContinuation { requestWaiters.append($0) }
  }
}

private final class CoordinatorBlockingStartObservation: @unchecked Sendable {
  private let condition = NSCondition()
  private let startGate = DispatchSemaphore(value: 0)
  private var didStart = false
  private var didReleaseStart = false
  private var _cancellationWasAcceptedBeforeRelease = false

  var cancellationWasAcceptedBeforeRelease: Bool {
    condition.withLock { _cancellationWasAcceptedBeforeRelease }
  }

  func blockStart() {
    condition.withLock {
      didStart = true
      condition.broadcast()
    }
    startGate.wait()
  }

  func waitUntilStart(timeout: DispatchTime) -> Bool {
    condition.lock()
    defer { condition.unlock() }
    while !didStart {
      _ = condition.wait(until: Date(timeIntervalSinceNow: 0.01))
      if DispatchTime.now() >= timeout { return false }
    }
    return true
  }

  func waitForCancellationWindow() {
    condition.lock()
    _ = condition.wait(until: Date(timeIntervalSinceNow: 0.1))
    condition.unlock()
  }

  func recordCancellationAccepted() {
    condition.withLock {
      _cancellationWasAcceptedBeforeRelease = !didReleaseStart
    }
  }

  func releaseStart() {
    let shouldSignal = condition.withLock {
      guard !didReleaseStart else { return false }
      didReleaseStart = true
      return true
    }
    if shouldSignal { startGate.signal() }
  }
}

private actor CoordinatorBlockingAppleSpeechSession: AppleSpeechSession {
  nonisolated let supportsOnDeviceRecognition = true
  private let observation: CoordinatorBlockingStartObservation
  private(set) var cancelCount = 0
  private(set) var releaseCount = 0

  init(observation: CoordinatorBlockingStartObservation) {
    self.observation = observation
  }

  func start(
    provisional _: (@MainActor @Sendable (String) -> Void)?,
    level _: (@MainActor @Sendable (Float) -> Void)?
  ) async throws {
    observation.blockStart()
  }

  func finish() async throws -> String? { "late result" }
  func cancel() async { cancelCount += 1 }
  func releaseResources() async { releaseCount += 1 }
}

@MainActor
final class ProcessingProbe: DictationProcessing {
  private let updates: [DictationTextUpdate]
  private(set) var result: DictationProcessingResult
  private let finishError: Error?
  private let finishBlocksUntilCancel: Bool
  private let synchronousLevel: Float?
  private let beginGate: Gate?
  private let beginCompletionObserver: Gate?
  private let drainGate: Gate?
  private let onFinishStarted: (() -> Void)?
  private let onSessionCancel: (() -> Void)?
  private let onSourceCancel: (() -> Void)?
  private let onSourcePhysicalRelease: (() -> Void)?
  private let onFinishUnblocked: (() -> Void)?
  private let onSessionDrain: (() -> Void)?
  private let beginError: Error?
  private let startupMeasurements: DictationRuntimeMeasurements
  private var session: ProcessingSessionProbe?
  private var captureContext: LocalWritingCaptureContext?
  private var levelCallback: (@MainActor @Sendable (Float) -> Void)?
  private var finishStarted = false
  private var finishWaiters: [CheckedContinuation<Void, Never>] = []

  private(set) var publishedUpdates: [DictationTextUpdate] = []
  private(set) var prepareCount = 0
  private(set) var beginCount = 0
  private(set) var configurations: [DictationProcessingConfiguration] = []
  private(set) var deadlineOrigins: [ContinuousClock.Instant] = []
  private(set) var stopOrigins: [DictationStopOrigin] = []
  private(set) var sessionCancelCount = 0

  init(
    updates: [DictationTextUpdate] = [],
    result: DictationProcessingResult = .init(
      rawTranscript: "",
      dictionaryBaseline: "",
      cleanedTranscript: nil,
      insertedText: "",
      cleanupOutcome: .usedRaw,
      measurements: .empty
    ),
    finishError: Error? = nil,
    finishBlocksUntilCancel: Bool = false,
    synchronousLevel: Float? = nil,
    beginGate: Gate? = nil,
    beginCompletionObserver: Gate? = nil,
    drainGate: Gate? = nil,
    onFinishStarted: (() -> Void)? = nil,
    onSessionCancel: (() -> Void)? = nil,
    onSourceCancel: (() -> Void)? = nil,
    onSourcePhysicalRelease: (() -> Void)? = nil,
    onFinishUnblocked: (() -> Void)? = nil,
    onSessionDrain: (() -> Void)? = nil,
    beginError: Error? = nil,
    startupMeasurements: DictationRuntimeMeasurements = .empty
  ) {
    self.updates = updates
    self.result = result
    self.finishError = finishError
    self.finishBlocksUntilCancel = finishBlocksUntilCancel
    self.synchronousLevel = synchronousLevel
    self.beginGate = beginGate
    self.beginCompletionObserver = beginCompletionObserver
    self.drainGate = drainGate
    self.onFinishStarted = onFinishStarted
    self.onSessionCancel = onSessionCancel
    self.onSourceCancel = onSourceCancel
    self.onSourcePhysicalRelease = onSourcePhysicalRelease
    self.onFinishUnblocked = onFinishUnblocked
    self.onSessionDrain = onSessionDrain
    self.beginError = beginError
    self.startupMeasurements = startupMeasurements
  }

  func prepare(for intent: DictationPreparationIntent) async {
    _ = intent
    prepareCount += 1
  }

  func begin(
    configuration: DictationProcessingConfiguration,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws -> any DictationProcessingSession {
    configurations.append(configuration)
    captureContext = configuration.captureContext
    levelCallback = level
    if let synchronousLevel { level(synchronousLevel) }
    beginCount += 1
    if let beginGate { await beginGate.wait() }
    if let beginError { throw beginError }
    if let beginCompletionObserver {
      Task { @MainActor in await beginCompletionObserver.openGate() }
    }
    let session = ProcessingSessionProbe(
      result: processingResult(result, pinnedTo: configuration.captureContext),
      finishError: finishError,
      finishBlocksUntilCancel: finishBlocksUntilCancel,
      drainGate: drainGate,
      onFinishStarted: { [weak self] in self?.markFinishStarted() },
      onSessionCancel: { [weak self] in
        self?.sessionCancelCount += 1
        self?.onSessionCancel?()
      },
      onSourceCancel: onSourceCancel,
      onSourcePhysicalRelease: onSourcePhysicalRelease,
      onFinishUnblocked: onFinishUnblocked,
      onSessionDrain: onSessionDrain,
      onStopOrigin: { [weak self] origin in
        self?.stopOrigins.append(origin)
        self?.deadlineOrigins.append(origin.instant)
      },
      onPublishedUpdate: { [weak self] update in
        self?.publishedUpdates.append(update)
      }
    )
    self.session = session
    return session
  }

  func handle(_ signal: DictationRuntimeSignal) async {
    _ = signal
  }

  func runtimeMeasurements(for captureID: UUID) -> DictationRuntimeMeasurements {
    configurations.last?.captureID == captureID ? startupMeasurements : .empty
  }

  func emit(_ update: DictationTextUpdate) async {
    session?.emit(update)
    await Task.yield()
  }

  func emitFailure(_ error: Error) async {
    session?.emitFailure(error)
    await Task.yield()
  }

  func emitAll() async {
    for update in updates {
      await emit(update)
    }
  }

  func emitLevel(_ value: Float) {
    levelCallback?(value)
  }

  func complete(with result: DictationProcessingResult) {
    self.result = result
    session?.setResult(processingResult(result, pinnedTo: captureContext))
  }

  func waitUntilFinishStarted() async {
    guard !finishStarted else { return }
    await withCheckedContinuation { continuation in
      finishWaiters.append(continuation)
    }
  }

  private func markFinishStarted() {
    finishStarted = true
    let waiters = finishWaiters
    finishWaiters.removeAll()
    waiters.forEach { $0.resume() }
    onFinishStarted?()
  }
}

@MainActor
private final class ProcessingSessionProbe: DictationProcessingSession {
  let updates: AsyncThrowingStream<DictationTextUpdate, Error>

  private let continuation: AsyncThrowingStream<DictationTextUpdate, Error>.Continuation
  private let finishError: Error?
  private let finishBlocksUntilCancel: Bool
  private let drainGate: Gate?
  private let onFinishStarted: () -> Void
  private let onSessionCancel: (() -> Void)?
  private let onSourceCancel: (() -> Void)?
  private let onSourcePhysicalRelease: (() -> Void)?
  private let onFinishUnblocked: (() -> Void)?
  private let onSessionDrain: (() -> Void)?
  private let onStopOrigin: (DictationStopOrigin) -> Void
  private let onPublishedUpdate: (DictationTextUpdate) -> Void
  private var result: DictationProcessingResult
  private var finishContinuation: CheckedContinuation<DictationProcessingResult, Never>?
  private var isCancelled = false

  var runtimeMeasurements: DictationRuntimeMeasurements { result.measurements }

  init(
    result: DictationProcessingResult,
    finishError: Error?,
    finishBlocksUntilCancel: Bool,
    drainGate: Gate?,
    onFinishStarted: @escaping () -> Void,
    onSessionCancel: (() -> Void)?,
    onSourceCancel: (() -> Void)?,
    onSourcePhysicalRelease: (() -> Void)?,
    onFinishUnblocked: (() -> Void)?,
    onSessionDrain: (() -> Void)?,
    onStopOrigin: @escaping (DictationStopOrigin) -> Void,
    onPublishedUpdate: @escaping (DictationTextUpdate) -> Void
  ) {
    self.finishError = finishError
    self.finishBlocksUntilCancel = finishBlocksUntilCancel
    self.drainGate = drainGate
    self.onFinishStarted = onFinishStarted
    self.onSessionCancel = onSessionCancel
    self.onSourceCancel = onSourceCancel
    self.onSourcePhysicalRelease = onSourcePhysicalRelease
    self.onFinishUnblocked = onFinishUnblocked
    self.onSessionDrain = onSessionDrain
    self.onStopOrigin = onStopOrigin
    self.onPublishedUpdate = onPublishedUpdate
    self.result = result
    var capturedContinuation: AsyncThrowingStream<DictationTextUpdate, Error>.Continuation!
    updates = AsyncThrowingStream { capturedContinuation = $0 }
    continuation = capturedContinuation
  }

  func finish(stopOrigin: DictationStopOrigin) async throws -> DictationProcessingResult {
    onStopOrigin(stopOrigin)
    onFinishStarted()
    if let finishError {
      continuation.finish()
      throw finishError
    }
    if finishBlocksUntilCancel, !isCancelled {
      return await withCheckedContinuation { continuation in
        finishContinuation = continuation
      }
    }
    continuation.finish()
    return result
  }

  func cancel() async {
    guard !isCancelled else { return }
    isCancelled = true
    onSessionCancel?()
    continuation.finish()
    onSourceCancel?()
    onSourcePhysicalRelease?()
    if let finishContinuation {
      self.finishContinuation = nil
      finishContinuation.resume(returning: result)
      onFinishUnblocked?()
    }
    await drainGate?.wait()
    if let onSessionDrain {
      await Task.yield()
      onSessionDrain()
    }
  }

  func emit(_ update: DictationTextUpdate) {
    if case .enqueued = continuation.yield(update) {
      onPublishedUpdate(update)
    }
  }

  func emitFailure(_ error: Error) {
    continuation.finish(throwing: error)
  }

  func setResult(_ result: DictationProcessingResult) {
    self.result = result
  }
}

private final class ManualDictationClock: @unchecked Sendable {
  private let lock = NSLock()
  private var instant = ContinuousClock().now

  var now: ContinuousClock.Instant {
    lock.withLock { instant }
  }

  var clock: DictationClock {
    DictationClock(now: { [weak self] in
      self?.now ?? ContinuousClock().now
    })
  }

  func advance(by duration: Duration) {
    lock.withLock {
      instant = instant.advanced(by: duration)
    }
  }
}

private final class FakeCleaner: TranscriptCleaning, @unchecked Sendable {
  var result: String?
  var error: Error?
  var onClean: (() async throws -> String)?
  var gate: Gate?
  private(set) var calls = 0

  func clean(_ rawTranscript: String) async throws -> String {
    calls += 1
    if let gate { await gate.wait() }
    if let onClean { return try await onClean() }
    if let error { throw error }
    return result ?? rawTranscript
  }
}

private final class FakeRouter: DestinationRouting, @unchecked Sendable {
  struct CancellationProbe {
    let routeStarted: CompletionProbe
    let cancellationObserved: CompletionProbe
    let releaseWithoutCancellation: CompletionProbe
    let drainGate: Gate
    let routeDrained: CompletionProbe
  }

  var result: DictationRoutingDecision = .inbox
  var gate: Gate?
  var cancellationProbe: CancellationProbe?
  private(set) var callCount = 0
  private(set) var candidates: [DictationRoutingCandidate] = []
  private(set) var transcripts: [String] = []

  func route(
    transcript: String,
    candidates: [DictationRoutingCandidate],
    inboxID: UUID?
  ) async -> DictationRoutingDecision {
    callCount += 1
    transcripts.append(transcript)
    self.candidates = candidates
    if let cancellationProbe {
      await cancellationProbe.routeStarted.complete()
      while !Task.isCancelled,
        !(await cancellationProbe.releaseWithoutCancellation.isComplete)
      {
        await Task.yield()
      }
      if Task.isCancelled { await cancellationProbe.cancellationObserved.complete() }
      await cancellationProbe.drainGate.wait()
      await cancellationProbe.routeDrained.complete()
    }
    if let gate { await gate.wait() }
    return result
  }
}

@MainActor
private final class FakeSaver: DictationSaving {
  var destinations: [DictationDestination] = []
  var semanticContexts: [UUID: String] = [:]
  var contentRevisions: [UUID: UInt64] = [:]
  var saveError: Error?
  var deniedDeferredCaptureID: UUID?
  var saveGate: Gate?
  var flushGate: Gate?
  var flushError: Error?
  var savedTexts: [String] = []
  var savedCaptureIDs: [UUID] = []
  var deferredCaptureIDs: [UUID] = []
  var savedFilingPlans: [DictationFilingPlan] = []
  var undoReceipts: [DictationInsertionReceipt] = []
  var destinationIDs: [UUID?] = []
  var flushCount = 0
  var undoCount = 0
  var compensateFocusedCount = 0
  var undoSucceeds = true
  var undoGate: Gate?
  var moveSucceeds = true
  var moveGate: Gate?
  var moveReceipts: [DictationInsertionReceipt] = []
  var moveCount = 0
  var moveObservesCancellation = false
  private(set) var moveCancellationObserved = false
  var createdInboxID: UUID?
  var replaceSucceeds = true
  var replaceGate: Gate?
  private(set) var replaceCalls: [(receipt: DictationInsertionReceipt, old: String, new: String)] = []

  func replaceSmartCapture(
    _ receipt: DictationInsertionReceipt,
    replacing oldText: String,
    with newText: String
  ) async -> DictationInsertionReceipt? {
    replaceCalls.append((receipt, oldText, newText))
    if let replaceGate { await replaceGate.wait() }
    guard replaceSucceeds, receipt.insertedSuffix.hasSuffix(oldText) else { return nil }
    if savedTexts.last == oldText { savedTexts[savedTexts.count - 1] = newText }
    return DictationInsertionReceipt(
      captureID: receipt.captureID,
      noteID: receipt.noteID,
      insertedSuffix: String(receipt.insertedSuffix.dropLast(oldText.count)) + newText
    )
  }

  func activeDestinations() -> [DictationRoutingCandidate] {
    destinations.map {
      DictationRoutingCandidate(
        destination: $0,
        semanticContext: semanticContexts[$0.noteID] ?? "",
        contentRevision: contentRevisions[$0.noteID] ?? 0
      )
    }
  }

  func saveSmartFiling(
    _ plan: DictationFilingPlan, captureID: UUID
  ) async throws -> DictationInsertionReceipt {
    if let saveGate { await saveGate.wait() }
    if let saveError { throw saveError }
    savedFilingPlans.append(plan)
    savedCaptureIDs.append(captureID)
    savedTexts.append(plan.text)
    if let newInboxID = plan.newInboxID {
      destinations.append(DictationDestination(noteID: newInboxID, title: "Inbox"))
    }
    let noteID = plan.reviewInboxID ?? plan.outputs[0].destinationID
    destinationIDs.append(noteID)
    return DictationInsertionReceipt(
      captureID: captureID, noteID: noteID, insertedSuffix: plan.reviewText ?? "",
      filing: DictationFilingCommit(
        captureID: captureID, inputDigest: DictationFilingLedger.digest(plan.text),
        insertions: plan.outputs.map {
          DictationFilingInsertion(
            noteID: $0.destinationID, noteRevision: $0.contentRevision + 1,
            location: 0, length: $0.text.utf16.count,
            digest: DictationFilingLedger.digest($0.text)
          )
        }
      )
    )
  }

  func saveSmartCapture(text: String, captureID: UUID, destinationID: UUID?) async throws -> DictationInsertionReceipt {
    if let saveGate { await saveGate.wait() }
    savedCaptureIDs.append(captureID)
    savedTexts.append(text)
    destinationIDs.append(destinationID)
    if let saveError { throw saveError }
    let noteID = destinationID ?? createdInboxID ?? UUID()
    return DictationInsertionReceipt(captureID: captureID, noteID: noteID, insertedSuffix: text)
  }

  func saveDeferredSmartCapture(
    text: String, captureID: UUID, destinationID: UUID?
  ) async throws -> DictationInsertionReceipt {
    deferredCaptureIDs.append(captureID)
    if captureID == deniedDeferredCaptureID { throw TestError.failed }
    return try await saveSmartCapture(text: text, captureID: captureID, destinationID: destinationID)
  }

  func undoSmartCapture(_ receipt: DictationInsertionReceipt) async -> Bool {
    undoCount += 1
    undoReceipts.append(receipt)
    if let undoGate { await undoGate.wait() }
    if undoSucceeds, !savedTexts.isEmpty { savedTexts.removeLast() }
    return undoSucceeds
  }

  func moveSmartCapture(
    _ receipt: DictationInsertionReceipt,
    to destinationID: UUID
  ) async -> DictationInsertionReceipt? {
    moveCount += 1
    moveReceipts.append(receipt)
    if let moveGate { await moveGate.wait() }
    if moveObservesCancellation { moveCancellationObserved = Task.isCancelled }
    guard moveSucceeds else { return nil }
    if !destinationIDs.isEmpty { destinationIDs[destinationIDs.count - 1] = destinationID }
    let filing = receipt.filing.map { original in
      DictationFilingCommit(
        captureID: original.captureID,
        inputDigest: original.inputDigest,
        insertions: original.insertions.map {
          guard $0.noteID == receipt.noteID else { return $0 }
          return DictationFilingInsertion(
            noteID: destinationID, noteRevision: $0.noteRevision, location: $0.location,
            length: $0.length, digest: $0.digest
          )
        }
      )
    }
    return DictationInsertionReceipt(
      captureID: receipt.captureID,
      noteID: destinationID,
      insertedSuffix: receipt.insertedSuffix,
      filing: filing
    )
  }
  func flushFocusedDictationSave(
    captureID: UUID
  ) async throws -> FocusedDictationPersistenceReceipt {
    flushCount += 1
    if let flushGate { await flushGate.wait() }
    if let flushError { throw flushError }
    return FocusedDictationPersistenceReceipt(captureID: captureID)
  }

  func compensateFocusedDictationSave(
    _ receipt: FocusedDictationPersistenceReceipt
  ) async -> Bool {
    compensateFocusedCount += 1
    return true
  }
}

@MainActor
private final class FakeEditor: FocusedDictationEditing {
  var canBeginFocusedDictation = true
  var beginCount = 0
  var provisionalTexts: [String] = []
  var committedTexts: [String] = []
  var cancelCount = 0
  var commitResult = true
  var rollbackCommittedCount = 0
  var rollbackCommittedSucceeds = true
  var onCancelFocusedDictation: (() -> Void)?
  var onFocusedProvisionalUpdate: (() -> Void)?

  func beginFocusedDictation() -> Bool {
    beginCount += 1
    return canBeginFocusedDictation
  }

  func updateFocusedDictation(provisionalText: String) {
    provisionalTexts.append(provisionalText)
    onFocusedProvisionalUpdate?()
  }
  func commitFocusedDictation(text: String) -> FocusedDictationCommitReceipt? {
    committedTexts.append(text)
    return commitResult ? FocusedDictationCommitReceipt() : nil
  }
  func cancelFocusedDictation() {
    cancelCount += 1
    onCancelFocusedDictation?()
  }
  func rollbackCommittedFocusedDictation(
    _ receipt: FocusedDictationCommitReceipt
  ) -> Bool {
    rollbackCommittedCount += 1
    return rollbackCommittedSucceeds
  }
  func finalizeCommittedFocusedDictation(
    _ receipt: FocusedDictationCommitReceipt
  ) {}
}

private enum TestError: Error { case failed }

@MainActor
private final class FocusedEditorAppStateBridge: NSObject, NSTextViewDelegate {
  private weak var appState: AppState?

  init(appState: AppState) {
    self.appState = appState
  }

  func textDidChange(_ notification: Notification) {
    guard let textView = notification.object as? NSTextView else { return }
    appState?.updateSelected(body: textView.string)
  }
}

private actor SuspendedFocusedSave {
  private let store: LocalStore
  private var saveCount = 0
  private var firstSaveStarted = false
  private var firstSaveStartedWaiter: CheckedContinuation<Void, Never>?
  private var firstSaveWaiter: CheckedContinuation<Void, Never>?
  private(set) var savedBodies: [String] = []

  init(store: LocalStore) {
    self.store = store
  }

  func save(
    workspace: Workspace,
    preferences: AppPreferences,
    trashedNotes: [Note]
  ) async throws {
    saveCount += 1
    if saveCount == 1 {
      firstSaveStarted = true
      firstSaveStartedWaiter?.resume()
      firstSaveStartedWaiter = nil
      await withCheckedContinuation { firstSaveWaiter = $0 }
    }
    savedBodies.append(workspace.notes.first?.body ?? "")
    try await store.save(
      workspace: workspace,
      preferences: preferences,
      trashedNotes: trashedNotes
    )
  }

  func waitUntilFirstSaveStarted() async {
    guard !firstSaveStarted else { return }
    await withCheckedContinuation { firstSaveStartedWaiter = $0 }
  }

  func resumeFirstSave() {
    firstSaveWaiter?.resume()
    firstSaveWaiter = nil
  }
}

#if CLEAN_DICTATION_ENHANCED_CANDIDATE
enum EnhancedTestFailure: Error {
  case failed
}

@MainActor
final class EnhancedInferenceSpy: EnhancedSpeechInferring {
  var result = "Transcript"
  var loadError: Error?
  var transcriptionError: Error?
  var loadGate: Gate?
  var transcriptionGate: Gate?
  var onLoad: (() -> Void)?
  var onRelease: (() async -> Void)?
  var ignoresCancellation = false
  private let lifetime: EnhancedLifetimeTracker?
  private var isCancelled = false
  private(set) var loadURLs: [URL] = []
  private(set) var transcribedSamples: [[Float]] = []
  private(set) var cancelCount = 0
  private(set) var releaseCount = 0

  init(lifetime: EnhancedLifetimeTracker? = nil) {
    self.lifetime = lifetime
  }

  func load(from repositoryURL: URL) async throws {
    loadURLs.append(repositoryURL)
    if let loadGate { await loadGate.wait() }
    if isCancelled { throw CancellationError() }
    if let loadError { throw loadError }
    onLoad?()
  }

  func transcribe(_ samples: [Float]) async throws -> String {
    transcribedSamples.append(samples)
    if let transcriptionGate { await transcriptionGate.wait() }
    if isCancelled, !ignoresCancellation { throw CancellationError() }
    if let transcriptionError { throw transcriptionError }
    return result
  }

  func cancel() async {
    cancelCount += 1
    lifetime?.recordCancel()
    isCancelled = true
    await loadGate?.openGate()
    await transcriptionGate?.openGate()
  }

  func releaseResources() async {
    releaseCount += 1
    lifetime?.recordRelease()
    await onRelease?()
  }

  deinit {
    lifetime?.recordDeinit()
  }
}

@MainActor
final class EnhancedAudioSpy: EnhancedAudioCapturing {
  let samples: [Float]
  let emittedLevel: Float?
  let startError: Error?
  private let lifetime: EnhancedLifetimeTracker?
  private(set) var startCount = 0
  private(set) var stopCount = 0
  private(set) var cancelCount = 0
  private(set) var releaseCount = 0
  private(set) var selectedMicrophoneUID: String?

  init(
    samples: [Float],
    emittedLevel: Float? = nil,
    startError: Error? = nil,
    lifetime: EnhancedLifetimeTracker? = nil
  ) {
    self.samples = samples
    self.emittedLevel = emittedLevel
    self.startError = startError
    self.lifetime = lifetime
  }

  func selectMicrophone(savedUID: String?) -> MicrophoneSelection {
    selectedMicrophoneUID = savedUID
    return savedUID.map { .selected(uid: $0) } ?? .automatic
  }

  func start(level: @escaping @MainActor (Float) -> Void) throws {
    startCount += 1
    if let startError { throw startError }
    if let emittedLevel { level(emittedLevel) }
  }

  func stopAndTakeSamples() -> [Float] {
    stopCount += 1
    return samples
  }

  func cancel() {
    cancelCount += 1
  }

  func releaseResources() {
    releaseCount += 1
    lifetime?.recordRelease()
  }

  deinit {
    lifetime?.recordDeinit()
  }
}

@MainActor
private final class FluidEnhancedSpeechResourcesSpy: FluidEnhancedSpeechResources {
  private let lifetime: EnhancedLifetimeTracker

  init(lifetime: EnhancedLifetimeTracker) {
    self.lifetime = lifetime
  }

  func prepare() async throws {}

  func transcribe(_: [Float]) async throws -> String {
    "Transcript"
  }

  func cleanup() async {
    lifetime.recordRelease()
  }

  deinit {
    lifetime.recordDeinit()
  }
}

private actor LateFluidResourcesLoader {
  private var resources: (any FluidEnhancedSpeechResources)?
  private var continuation: CheckedContinuation<Void, Never>?
  private var waitingObservers: [CheckedContinuation<Void, Never>] = []

  init(resources: any FluidEnhancedSpeechResources) {
    self.resources = resources
  }

  func loadIgnoringCancellation() async -> any FluidEnhancedSpeechResources {
    let observers = waitingObservers
    waitingObservers.removeAll()
    observers.forEach { $0.resume() }
    await withCheckedContinuation { continuation = $0 }
    let result = resources!
    resources = nil
    return result
  }

  func waitUntilWaiting() async {
    guard continuation == nil else { return }
    await withCheckedContinuation { waitingObservers.append($0) }
  }

  func release() {
    continuation?.resume()
    continuation = nil
  }
}

final class EnhancedLifetimeTracker: @unchecked Sendable {
  private let lock = NSLock()
  private var cancels = 0
  private var releases = 0
  private var deinits = 0

  var cancelCount: Int { lock.withLock { cancels } }
  var releaseCount: Int { lock.withLock { releases } }
  var deinitCount: Int { lock.withLock { deinits } }

  func recordCancel() {
    lock.withLock { cancels += 1 }
  }

  func recordRelease() {
    lock.withLock { releases += 1 }
  }

  func recordDeinit() {
    lock.withLock { deinits += 1 }
  }
}

private func enhancedAudioBuffer(
  format: AVAudioFormat,
  frameCount: AVAudioFrameCount,
  value: Float
) throws -> AVAudioPCMBuffer {
  let buffer = try #require(
    AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)
  )
  buffer.frameLength = frameCount
  let channel = try #require(buffer.floatChannelData?[0])
  for index in 0..<Int(frameCount) {
    channel[index] = value
  }
  return buffer
}
#endif

#if CLEAN_DICTATION_ENHANCED_CANDIDATE
@MainActor
private final class EnhancedResourceSnapshotProbe {
  var value: DictationResourceSnapshot

  init(reclaimableMemoryBytes: UInt64) {
    value = DictationResourceSnapshot(
      reclaimableMemoryBytes: reclaimableMemoryBytes
    )
  }
}
#endif

@MainActor
private final class PreferenceBox {
  var value: DictationSpeechEngine

  init(value: DictationSpeechEngine) { self.value = value }
}

actor Gate {
  private var isOpen = false
  private var waiters: [CheckedContinuation<Void, Never>] = []
  private var waitingObservers: [CheckedContinuation<Void, Never>] = []

  func wait() async {
    guard !isOpen else { return }
    let observers = waitingObservers
    waitingObservers = []
    observers.forEach { $0.resume() }
    await withCheckedContinuation { waiters.append($0) }
  }

  func waitUntilWaiting() async {
    guard waiters.isEmpty else { return }
    await withCheckedContinuation { waitingObservers.append($0) }
  }

  func openGate() {
    isOpen = true
    let pending = waiters
    waiters = []
    pending.forEach { $0.resume() }
  }
}

private actor CompletionProbe {
  private(set) var isComplete = false

  func complete() {
    isComplete = true
  }
}

private struct ReplayBaselineCleaner: IncrementalDictationCleaning {
  func clean(_ request: IncrementalCleanupRequest) async throws -> IncrementalCleanupDecision {
    .accepted(request.baseline)
  }
}

@Test @MainActor
func dictationReplayBadDictionaryTapAndAcceptedHoldRecoverToInbox() async throws {
  let text = "First word, don't change APP-42, last word."
  let tappedSource = StreamingSpeechSourceProbe(finalText: "Discard this tap")
  let heldSource = StreamingSpeechSourceProbe(finalText: text, synchronousProvisional: "First word")
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let folder = root.appendingPathComponent("PersonalDictionary", isDirectory: true)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let dictionary = folder.appendingPathComponent("dictionary-v1.json")
  let brokenDictionary = Data("not a dictionary".utf8)
  try brokenDictionary.write(to: dictionary)
  let store = PersonalDictionaryStore(rootURL: root)
  var sources = [tappedSource, heldSource]
  let processor = StreamingDictationProcessor(
    makeSource: { _ in sources.removeFirst() },
    dictionaryResolver: PersonalDictionaryTranscriptResolver(),
    cleaner: ReplayBaselineCleaner(),
    runtime: nil,
    dictionarySnapshot: { try await store.snapshotForCapture() }
  )
  let threshold = Gate()
  let fixture = try Fixture(
    processing: processor,
    providesCaptureContext: false,
    holdSleeper: { _ in await threshold.wait() }
  )
  fixture.router.result = .ambiguous([])

  let firstPress = ContinuousClock().now
  let tap = try #require(fixture.coordinator.beginShortcut(
    editor: nil,
    physicalGesture: .init(pressedAt: firstPress)
  ))
  let armDeadline = ContinuousClock().now.advanced(by: .seconds(1))
  while tappedSource.startCount == 0, ContinuousClock().now < armDeadline { await Task.yield() }
  try #require(tappedSource.startCount == 1)
  await fixture.coordinator.endShortcut(
    tap,
    physicalGesture: .init(pressedAt: firstPress, releasedAt: firstPress.advanced(by: .milliseconds(30)))
  )
  await fixture.coordinator.waitForShortcutTerminal(tap)
  #expect(tappedSource.finishCount == 0)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)

  let secondPress = ContinuousClock().now
  let held = try #require(fixture.coordinator.beginShortcut(
    editor: nil,
    physicalGesture: .init(pressedAt: secondPress)
  ))
  await threshold.openGate()
  try #require(await waitForListening(fixture.coordinator, timeout: .seconds(1)))
  await fixture.coordinator.endShortcut(
    held,
    physicalGesture: .init(pressedAt: secondPress, releasedAt: secondPress.advanced(by: .milliseconds(200)))
  )
  await fixture.coordinator.waitForShortcutTerminal(held)
  #expect(heldSource.finishCount == 1)
  #expect(fixture.saver.savedTexts == [text])
  let record = try #require(try await fixture.history.list().first)
  #expect(record.id == held.id)
  #expect(record.destination == fixture.inbox)
  #expect(record.requiresInboxReview == true)
  #expect(record.vocabularyUnavailable == true)
  #expect(try Data(contentsOf: dictionary) == brokenDictionary)
  #expect(fixture.coordinator.inboxDestinationReview?.ambiguity.captureID == held.id)
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(await fixture.coordinator.performRecoveryAction() == nil)
  #expect(fixture.saver.undoCount == 1)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
}

@Test @MainActor
func dictationReplayFinalizationTimeoutCannotSaveLateSpeech() async throws {
  let source = StreamingSpeechSourceProbe(
    finalText: "Too late",
    finishBlocksUntilRelease: true,
    synchronousProvisional: "Recover the opening words"
  )
  let processor = StreamingDictationProcessor(
    makeSource: { _ in source },
    dictionaryResolver: PersonalDictionaryTranscriptResolver(),
    cleaner: ReplayBaselineCleaner(),
    runtime: nil,
    dictionarySnapshot: { throw TestError.failed },
    budget: .init(insertion: .milliseconds(100), cleanup: .milliseconds(90),
      recognitionOverride: .milliseconds(100))
  )
  let fixture = try Fixture(processing: processor, providesCaptureContext: false)
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  #expect(fixture.coordinator.phase == .failed(
    "Transcription is incomplete. Copy the draft or dictate again; nothing was saved."
  ))
  #expect(await fixture.coordinator.performRecoveryAction() == .copy("Recover the opening words"))
  source.releaseFinish()
  let lateResultDeadline = ContinuousClock().now.advanced(by: .seconds(1))
  while !source.finishCompleted, ContinuousClock().now < lateResultDeadline { await Task.yield() }
  #expect(source.finishCompleted)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(fixture.router.callCount == 0)
  #expect(try await fixture.history.list().isEmpty)
}


@Test func dictationReplayTentativeAudioRequiresAnAcceptedHold() async {
  let accepted = DictationHoldAuthorization()
  let cancelled = DictationHoldAuthorization()
  let pending = Task { await accepted.waitForAcceptance() }
  let discarded = Task { await cancelled.waitForAcceptance() }
  #expect(accepted.isAudioOpen)
  cancelled.cancel()
  cancelled.accept()
  accepted.accept()
  accepted.stopAudio()
  #expect(await pending.value)
  #expect(await discarded.value == false)
  #expect(await accepted.waitForAudioStop())
  #expect(!accepted.isAudioOpen)
  #expect(!cancelled.isAudioOpen)
}


@MainActor
private final class ReplayIncompleteSource: StreamingSpeechSource {
  let recoverableTranscript: String? = "First confirmed words"

  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws {}

  func finish() async throws -> String? { throw StreamingDictationProcessorError.incompleteTranscript }
  func cancel() async {}
  func releaseResources() async {}
}

@Test @MainActor
func dictationReplayIncompleteDraftCanBeCopiedButNeverFiles() async throws {
  let processor = StreamingDictationProcessor(
    makeSource: { _ in ReplayIncompleteSource() },
    dictionaryResolver: PersonalDictionaryTranscriptResolver(),
    cleaner: ReplayBaselineCleaner(),
    runtime: nil,
    dictionarySnapshot: { throw TestError.failed }
  )
  let fixture = try Fixture(processing: processor, providesCaptureContext: false)
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  #expect(fixture.coordinator.recoveryAction == .copy)
  #expect(await fixture.coordinator.performRecoveryAction() == .copy("First confirmed words"))
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(fixture.router.callCount == 0)
  #expect(try await fixture.history.list().isEmpty)
}


@Test func dictationReplayRecognitionBudgetAccommodatesColdLoadAndLongBatch() {
  let budget = DictationProcessingBudget.production
  #expect(budget.recognitionTimeout(engine: .enhancedLocal, captureDuration: .seconds(1)) > .seconds(15))
  #expect(budget.recognitionTimeout(engine: .enhancedLocal, captureDuration: .seconds(600)) == .seconds(330))
  #expect(budget.recognitionTimeout(engine: .enhancedLocal, captureDuration: .seconds(5_000)) == .seconds(1_200))
  #expect(budget.recognitionTimeout(engine: .standard, captureDuration: .seconds(15)) > budget.insertion)
}


@MainActor
private final class ReplayRetrySpeech: StreamingSpeechSource {
  let audio: DictationAudioRetry
  var finishGate: Gate?
  var releaseRetry: Gate?
  var replayReady = true
  var attempts = 0
  private var retryOffered = false

  init(clock: DictationClock = .live) {
    audio = DictationAudioRetry(samples: [0.1, 0.2], clock: clock)
  }

  func takeRecognitionRetry() -> DictationRecognitionRetry? {
    guard !retryOffered else { return nil }
    retryOffered = true
    return DictationRecognitionRetry(audio: audio, isReady: { [self] in replayReady }) { [self] buffered in
      guard buffered.take() == [0.1, 0.2] else { return nil }
      attempts += 1
      await releaseRetry?.wait()
      return "Recovered audio text"
    }
  }

  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws {}

  func finish() async throws -> String? {
    await finishGate?.wait()
    throw StreamingDictationProcessorError.finalizationTimedOut
  }

  func cancel() async { await finishGate?.openGate() }
  func releaseResources() async {}
}

@Test @MainActor func dictationReplayOldCaptureCannotConsumeSingleUseAudioRetry() async throws {
  let source = ReplayRetrySpeech()
  source.finishGate = Gate()
  let processor = StreamingDictationProcessor(
    makeSource: { _ in source },
    dictionaryResolver: PersonalDictionaryTranscriptResolver(),
    cleaner: ReplayBaselineCleaner(), runtime: nil,
    dictionarySnapshot: { throw TestError.failed },
    budget: .init(insertion: .seconds(4), cleanup: .seconds(1), recognitionOverride: .milliseconds(350))
  )
  let fixture = try Fixture(processing: processor, providesCaptureContext: false)
  let session = try #require(fixture.coordinator.beginHandsFreeShortcut(editor: nil))
  try #require(await waitForListening(fixture.coordinator, timeout: .seconds(1)))
  await fixture.coordinator.finishHandsFreeShortcut(session)
  await fixture.coordinator.waitForShortcutTerminal(session)
  #expect(source.audio.isAvailable)
  #expect(await fixture.coordinator.retryRecognition(captureID: UUID()) == false)
  source.replayReady = false
  #expect(await fixture.coordinator.retryRecognition(captureID: session.id))
  #expect(source.audio.isAvailable)
  #expect(source.attempts == 0)
  #expect(fixture.coordinator.canConfigureShortcut)
  source.replayReady = true
  #expect(await fixture.coordinator.retryRecognition(captureID: session.id))
  #expect(await fixture.coordinator.retryRecognition(captureID: session.id) == false)
  #expect(source.attempts == 1)
  #expect(!source.audio.isAvailable)
  #expect(await fixture.coordinator.performRecoveryAction() == .copy("Recovered audio text"))
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
}

@Test(arguments: [true, false])
@MainActor func dictationReplayBusyAttemptStillHonorsCancellationAndExpiry(cancel: Bool) async throws {
  let clock = ManualDictationClock()
  let source = ReplayRetrySpeech(clock: clock.clock)
  source.replayReady = false
  let processor = StreamingDictationProcessor(
    makeSource: { _ in source },
    dictionaryResolver: PersonalDictionaryTranscriptResolver(),
    cleaner: ReplayBaselineCleaner(), runtime: nil,
    dictionarySnapshot: { throw TestError.failed }
  )
  let fixture = try Fixture(processing: processor, providesCaptureContext: false)
  let session = try #require(fixture.coordinator.beginHandsFreeShortcut(editor: nil))
  try #require(await waitForListening(fixture.coordinator, timeout: .seconds(1)))
  await fixture.coordinator.finishHandsFreeShortcut(session)
  await fixture.coordinator.waitForShortcutTerminal(session)
  #expect(await fixture.coordinator.retryRecognition(captureID: session.id))
  #expect(source.audio.isAvailable)

  if cancel {
    await fixture.coordinator.cancel()
  } else {
    clock.advance(by: .seconds(46))
  }
  source.replayReady = true
  #expect(await fixture.coordinator.retryRecognition(captureID: session.id) == false)
  #expect(!source.audio.isAvailable)
  #expect(source.attempts == 0)
  #expect(fixture.saver.savedTexts.isEmpty)
}

@Test @MainActor func dictationReplayCancelsRetryAndRejectsLateRecoveredText() async throws {
  let source = ReplayRetrySpeech()
  let retryGate = Gate()
  source.releaseRetry = retryGate
  let processor = StreamingDictationProcessor(
    makeSource: { _ in source },
    dictionaryResolver: PersonalDictionaryTranscriptResolver(),
    cleaner: ReplayBaselineCleaner(), runtime: nil,
    dictionarySnapshot: { throw TestError.failed }
  )
  let fixture = try Fixture(processing: processor, providesCaptureContext: false)
  let session = try #require(fixture.coordinator.beginHandsFreeShortcut(editor: nil))
  try #require(await waitForListening(fixture.coordinator, timeout: .seconds(1)))
  await fixture.coordinator.finishHandsFreeShortcut(session)
  await fixture.coordinator.waitForShortcutTerminal(session)
  let retry = Task { await fixture.coordinator.retryRecognition(captureID: session.id) }
  await retryGate.waitUntilWaiting()
  await fixture.coordinator.cancel()
  await retryGate.openGate()
  #expect(await retry.value)
  #expect(!source.audio.isAvailable)
  #expect(fixture.coordinator.copyableTranscript == nil)
  #expect(fixture.saver.savedTexts.isEmpty)
}

@Test @MainActor func dictationReplayDoesNotReadExpiredRetryAudio() {
  let clock = ManualDictationClock()
  let buffer = DictationAudioRetry(samples: [0.3], lifetime: .seconds(1), clock: clock.clock)
  #expect(buffer.isAvailable)
  clock.advance(by: .seconds(1))
  #expect(!buffer.isAvailable)
  #expect(buffer.take() == nil)
}

@Test @MainActor func dictationReplayLiveSourceFailureKeepsViableDraftForCopyOnly() async throws {
  let speech = StreamingSpeechSourceProbe(synchronousProvisional: "Speech before interruption")
  let processor = StreamingDictationProcessor(
    makeSource: { _ in speech },
    dictionaryResolver: PersonalDictionaryTranscriptResolver(),
    cleaner: ReplayBaselineCleaner(), runtime: nil,
    dictionarySnapshot: { throw TestError.failed }
  )
  let fixture = try Fixture(processing: processor, providesCaptureContext: false)
  await fixture.coordinator.start(mode: .smartCapture)
  speech.emitFailure(StreamingSpeechSourceProbeError.failed)
  await fixture.coordinator.waitForTerminal()
  #expect(await fixture.coordinator.performRecoveryAction() == .copy("Speech before interruption"))
  #expect(fixture.router.callCount == 0)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
}

private struct ReplaySlowSemanticRouter: DestinationRouting {
  let choice: DictationRoutingChoice

  func route(transcript: String, candidates: [DictationRoutingCandidate], inboxID: UUID?) async
    -> DictationRoutingDecision { .resolved(choice.destination.noteID) }

  func route(transcript: String, candidates: [DictationRoutingCandidate], inboxID: UUID?,
    onShortlist: @escaping @MainActor @Sendable ([DictationRoutingChoice]) -> Void
  ) async -> DictationRoutingDecision {
    await onShortlist([choice])
    try? await Task.sleep(for: .seconds(10))
    return .resolved(choice.destination.noteID)
  }
}

@Test @MainActor func dictationReplayTimedOutSemanticRoutePreservesComputedChoices() async throws {
  let note = DictationDestination(noteID: UUID(), title: "Homework")
  let router = ReplaySlowSemanticRouter(choice: .init(destination: note, contextHint: "Calculus"))
  let fixture = try Fixture(destinationRouter: router)
  fixture.saver.destinations.append(note)
  fixture.standard.finalText = "The whole capture goes to Inbox"
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
  #expect(fixture.saver.savedTexts == ["The whole capture goes to Inbox"])
  #expect(fixture.coordinator.routingAmbiguity?.choices.first?.destination == note)
}

private actor InboxAdviceProbe: DictationInboxAdvising {
  let gate = Gate()
  let response: UUID?
  private(set) var transcripts: [String] = []
  private(set) var shortlists: [[DictationInboxAdviceCandidate]] = []

  init(response: UUID?) { self.response = response }

  func suggest(
    transcript: String,
    candidates: [DictationInboxAdviceCandidate],
    deadline _: ContinuousClock.Instant
  ) async -> UUID? {
    transcripts.append(transcript)
    shortlists.append(candidates)
    await gate.wait()
    return response
  }
}

@Test(arguments: [false, true]) @MainActor
func namedAndInboxSavesAmbiguousTextOnceWithoutReviewOrAdvice(_ hasInbox: Bool) async throws {
  let first = DictationDestination(noteID: UUID(), title: "Projects")
  let second = DictationDestination(noteID: UUID(), title: "Homework")
  let advisor = InboxAdviceProbe(response: first.noteID)
  await advisor.gate.openGate()
  let fixture = try Fixture(inboxAdvisor: advisor, offersInboxReview: false)
  fixture.saver.destinations = (hasInbox ? [fixture.inbox] : []) + [first, second]
  fixture.saver.createdInboxID = hasInbox ? nil : fixture.inbox.noteID
  fixture.coordinator.automaticallyMovesInboxAdvice = true
  fixture.coordinator.automaticallyMovesImplicitInboxAdvice = true
  fixture.router.result = .ambiguous([
    .init(destination: first, contextHint: "Project deadline"),
    .init(destination: second, contextHint: "Homework deadline"),
  ])
  let text = "For Projects, keep the café deadline and the 🧭 note."
  fixture.standard.finalText = text

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  await fixture.coordinator.waitForTerminal()

  let receipt = try #require(fixture.coordinator.recoveryReceipt)
  let records = try await fixture.history.list()
  let record = try #require(records.first)
  #expect(records.count == 1)
  #expect(record.id == receipt.captureID)
  #expect(record.destination == fixture.inbox)
  #expect(record.requiresInboxReview == nil)
  #expect(fixture.saver.destinationIDs == [hasInbox ? fixture.inbox.noteID : nil])
  #expect(fixture.saver.savedTexts.map { Array($0.utf8) } == [Array(text.utf8)])
  #expect(Array(receipt.insertedSuffix.utf8) == Array(text.utf8))
  #expect(!fixture.coordinator.canProvideInboxAdvice)
  #expect(await advisor.transcripts.isEmpty)
  #expect(fixture.coordinator.routingAmbiguity == nil)
  #expect(fixture.coordinator.inboxDestinationReview == nil)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() == nil)
  #expect(await fixture.coordinator.chooseDestination(
    captureID: receipt.captureID, noteID: first.noteID
  ) == nil)
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoReceipts == [receipt])
  #expect(fixture.saver.moveReceipts.isEmpty)
  #expect(try await fixture.history.list().isEmpty)
}

@Test @MainActor func dictationInboxAdviceOnlyReordersANewSnapshotAfterDurableInboxSave() async throws {
  let first = DictationDestination(noteID: UUID(), title: "Projects")
  let second = DictationDestination(noteID: UUID(), title: "Homework")
  let unrelated = DictationDestination(noteID: UUID(), title: "Other notes")
  let probe = InboxAdviceProbe(response: second.noteID)
  let fixture = try Fixture(inboxAdvisor: probe)
  let observed = CompletionProbe()
  fixture.coordinator.setInboxAdviceObserver { Task { await observed.complete() } }
  fixture.router.result = .ambiguous([
    .init(destination: first, contextHint: ""),
    .init(destination: second, contextHint: "Synthetic calculus"),
  ])
  fixture.saver.destinations += [first, second, unrelated]
  fixture.standard.finalText = "Keep this synthetic capture intact."
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  #expect(fixture.saver.savedTexts == ["Keep this synthetic capture intact."])
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
  let savedReceipt = try #require(fixture.coordinator.recoveryReceipt)
  let openMenu = try #require(fixture.coordinator.inboxDestinationMenuSnapshot())
  #expect(openMenu.ambiguity.choices.first?.destination == first)

  await probe.gate.waitUntilWaiting()
  #expect(await probe.shortlists.map { $0.map(\.destination) } == [[first, second]])
  await probe.gate.openGate()
  #expect(await waitForCompletion(observed, timeout: .seconds(1)))
  #expect(openMenu.ambiguity.choices.first?.destination == first)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot()?.ambiguity.choices.first?.destination == second)
  #expect(fixture.coordinator.recoveryReceipt == savedReceipt)
  #expect(fixture.saver.moveCount == 0)
  #expect(try await fixture.history.list().first?.destination == fixture.inbox)

  fixture.saver.contentRevisions[second.noteID] = 1
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot()?.ambiguity.choices.first?.destination == first)
}

@Test @MainActor func dictationInboxAdviceBypassesDeterministicLocalMatch() async throws {
  let destination = DictationDestination(noteID: UUID(), title: "Projects")
  let probe = InboxAdviceProbe(response: destination.noteID)
  let fixture = try Fixture(inboxAdvisor: probe)
  fixture.router.result = .resolved(destination.noteID)
  fixture.saver.destinations.append(destination)
  fixture.standard.finalText = "Synthetic projects update."
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  #expect(fixture.saver.destinationIDs == [destination.noteID])
  #expect(await probe.transcripts.isEmpty)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() == nil)
}

@Test(arguments: [true, false])
@MainActor func dictationInboxAdviceDoesNotOutliveChoiceOrDeadline(expire: Bool) async throws {
  let first = DictationDestination(noteID: UUID(), title: "Projects")
  let second = DictationDestination(noteID: UUID(), title: "Homework")
  let probe = InboxAdviceProbe(response: second.noteID)
  let clock = ManualDictationClock()
  let fixture = try Fixture(inboxAdvisor: probe, clock: clock.clock)
  let observed = CompletionProbe()
  fixture.coordinator.setInboxAdviceObserver { Task { await observed.complete() } }
  fixture.router.result = .ambiguous([
    .init(destination: first, contextHint: ""),
    .init(destination: second, contextHint: ""),
  ])
  fixture.saver.destinations += [first, second]
  fixture.standard.finalText = "Keep the complete synthetic transcript."
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let captureID = try #require(fixture.coordinator.recoveryReceipt?.captureID)
  await probe.gate.waitUntilWaiting()
  if expire {
    clock.advance(by: .seconds(9))
  } else {
    _ = await fixture.coordinator.chooseDestination(captureID: captureID, noteID: nil)
  }
  await probe.gate.openGate()
  #expect(!(await waitForCompletion(observed, timeout: .milliseconds(100))))
  if expire {
    #expect(fixture.coordinator.inboxDestinationMenuSnapshot()?.ambiguity.choices.first?.destination == first)
  } else {
    #expect(fixture.coordinator.inboxDestinationMenuSnapshot() == nil)
  }
  #expect(fixture.saver.savedTexts == ["Keep the complete synthetic transcript."])
  #expect(fixture.saver.moveCount == 0)
}

@MainActor
private struct AutomaticInboxAdviceFixture {
  let fixture: Fixture
  let probe: InboxAdviceProbe
  let observed: CompletionProbe
  let prep: DictationDestination
  let study: DictationDestination
}

private let automaticAdviceSpoken =
  "For the BAT, I need to reserve a timed bench slot."

@MainActor
private func makeAutomaticInboxAdviceFixture(
  spoken: String = automaticAdviceSpoken,
  cleaned: String = automaticAdviceSpoken,
  advice: (UUID) -> UUID?,
  extraDestinations: Int = 1,
  holdSleeper: @escaping @Sendable (Duration) async -> Void = { _ in }
) throws -> AutomaticInboxAdviceFixture {
  let prep = DictationDestination(noteID: UUID(), title: "BAT Prep")
  let study = DictationDestination(noteID: UUID(), title: "BAT Study")
  let probe = InboxAdviceProbe(response: advice(study.noteID))
  let fixture = try Fixture(inboxAdvisor: probe, holdSleeper: holdSleeper)
  let observed = CompletionProbe()
  fixture.coordinator.setInboxAdviceObserver { Task { await observed.complete() } }
  fixture.coordinator.automaticallyMovesInboxAdvice = true
  fixture.saver.destinations += extraDestinations == 1 ? [prep, study] : [study]
  fixture.router.result = .ambiguous(
    extraDestinations == 1
      ? [
        .init(destination: prep, contextHint: ""),
        .init(destination: study, contextHint: "Synthetic calculus"),
      ]
      : [.init(destination: study, contextHint: "Synthetic calculus")]
  )
  fixture.standard.finalText = spoken
  fixture.cleaner.result = cleaned
  return AutomaticInboxAdviceFixture(
    fixture: fixture, probe: probe, observed: observed, prep: prep, study: study
  )
}

@Test @MainActor
func automaticInboxAdviceMoveSavesToInboxBeforeItMovesOnce() async throws {
  let prepared = try makeAutomaticInboxAdviceFixture(advice: { $0 })
  let fixture = prepared.fixture
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let savedReceipt = try #require(fixture.coordinator.recoveryReceipt)
  #expect(fixture.saver.savedTexts == [automaticAdviceSpoken])
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
  #expect(fixture.saver.moveCount == 0)
  let savedRows = try await fixture.history.list()
  #expect(savedRows.count == 1)
  let savedRow = try #require(savedRows.first)
  #expect(savedRow.destination?.noteID == fixture.inbox.noteID)
  #expect(savedRow.requiresInboxReview == true)

  await prepared.probe.gate.waitUntilWaiting()
  #expect(await prepared.probe.shortlists.map { $0.map(\.destination) } == [[prepared.prep, prepared.study]])
  await prepared.probe.gate.openGate()
  #expect(await waitForCompletion(prepared.observed, timeout: .seconds(1)))
  #expect(fixture.saver.moveReceipts == [savedReceipt])
  #expect(fixture.saver.destinationIDs == [prepared.study.noteID])
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() == nil)
  #expect(fixture.coordinator.recoveryReceipt?.noteID == prepared.study.noteID)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.phase == .saved(prepared.study))
  let movedRows = try await fixture.history.list()
  #expect(movedRows.count == 1)
  let movedRow = try #require(movedRows.first)
  #expect(movedRow.id == savedRow.id)
  #expect(movedRow.destination == prepared.study)
  #expect(movedRow.requiresInboxReview == nil)
  #expect(movedRow.rawTranscript == automaticAdviceSpoken)
  #expect(movedRow.cleanedTranscript == automaticAdviceSpoken)
}

@Test @MainActor
func automaticInboxAdviceMoveUndoReturnsTheCaptureToInboxWithItsCleanedText() async throws {
  let prepared = try makeAutomaticInboxAdviceFixture(advice: { $0 })
  let fixture = prepared.fixture
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let inboxReceipt = try #require(fixture.coordinator.recoveryReceipt)
  await prepared.probe.gate.waitUntilWaiting()
  await prepared.probe.gate.openGate()
  #expect(await waitForCompletion(prepared.observed, timeout: .seconds(1)))
  let movedReceipt = try #require(fixture.coordinator.recoveryReceipt)
  #expect(movedReceipt.noteID == prepared.study.noteID)

  #expect(await fixture.coordinator.performRecoveryAction() == nil)
  #expect(fixture.saver.undoReceipts.isEmpty)
  #expect(fixture.saver.savedTexts == [automaticAdviceSpoken])
  #expect(fixture.saver.moveReceipts == [inboxReceipt, movedReceipt])
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
  #expect(fixture.coordinator.recoveryReceipt?.noteID == fixture.inbox.noteID)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.phase == .saved(fixture.inbox))
  let restore = try #require(fixture.coordinator.inboxDestinationMenuSnapshot())
  #expect(restore.currentDestinationID == fixture.inbox.noteID)
  #expect(restore.ambiguity.choices.map(\.destination) == [prepared.prep, prepared.study])
  let rows = try await fixture.history.list()
  #expect(rows.count == 1)
  let restoredRow = try #require(rows.first)
  #expect(restoredRow.destination?.noteID == fixture.inbox.noteID)
  #expect(restoredRow.requiresInboxReview == true)
  #expect(restoredRow.cleanedTranscript == automaticAdviceSpoken)

  #expect(await fixture.coordinator.chooseDestination(
    captureID: restoredRow.id, noteID: prepared.study.noteID
  ) == .completed)
  #expect(fixture.coordinator.recoveryReceipt?.noteID == prepared.study.noteID)
}

@Test @MainActor
func automaticInboxAdviceMoveReversalFailureKeepsUndoWithoutDeletingTheCapture() async throws {
  let prepared = try makeAutomaticInboxAdviceFixture(advice: { $0 })
  let fixture = prepared.fixture
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  await prepared.probe.gate.waitUntilWaiting()
  await prepared.probe.gate.openGate()
  #expect(await waitForCompletion(prepared.observed, timeout: .seconds(1)))
  let movedReceipt = try #require(fixture.coordinator.recoveryReceipt)

  fixture.saver.moveSucceeds = false
  #expect(await fixture.coordinator.performRecoveryAction() == nil)
  #expect(fixture.saver.undoReceipts.isEmpty)
  #expect(fixture.saver.savedTexts == [automaticAdviceSpoken])
  #expect(fixture.coordinator.recoveryReceipt == movedReceipt)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(try await fixture.history.list().first?.destination == prepared.study)

  fixture.saver.moveSucceeds = true
  #expect(await fixture.coordinator.performRecoveryAction() == nil)
  #expect(fixture.saver.undoReceipts.isEmpty)
  #expect(fixture.coordinator.recoveryReceipt?.noteID == fixture.inbox.noteID)
  #expect(try await fixture.history.list().first?.destination?.noteID == fixture.inbox.noteID)
}

@Test @MainActor
func automaticInboxAdviceMoveHoldsUnsupportedAndSingleOptionAmbiguity() async throws {
  let noCue = try makeAutomaticInboxAdviceFixture(
    spoken: "The calculus proof is due Friday.",
    cleaned: "The calculus proof is due Friday.",
    advice: { $0 }
  )
  await noCue.fixture.coordinator.start(mode: .smartCapture)
  await noCue.fixture.coordinator.finish()
  await noCue.probe.gate.waitUntilWaiting()
  await noCue.probe.gate.openGate()
  #expect(await waitForCompletion(noCue.observed, timeout: .seconds(1)))
  #expect(noCue.fixture.saver.moveCount == 0)
  #expect(noCue.fixture.saver.destinationIDs == [noCue.fixture.inbox.noteID])
  #expect(
    noCue.fixture.coordinator.inboxDestinationMenuSnapshot()?.ambiguity.choices.first?.destination
      == noCue.study
  )

  let singleOption = try makeAutomaticInboxAdviceFixture(advice: { $0 }, extraDestinations: 0)
  await singleOption.fixture.coordinator.start(mode: .smartCapture)
  await singleOption.fixture.coordinator.finish()
  await singleOption.probe.gate.waitUntilWaiting()
  await singleOption.probe.gate.openGate()
  #expect(await waitForCompletion(singleOption.observed, timeout: .seconds(1)))
  #expect(singleOption.fixture.saver.moveCount == 0)
  #expect(singleOption.fixture.saver.destinationIDs == [singleOption.fixture.inbox.noteID])
  #expect(singleOption.fixture.coordinator.recoveryReceipt?.noteID == singleOption.fixture.inbox.noteID)
}

@Test(arguments: ["supported", "review-only", "near-tie", "second-topic", "unknown-clause", "stale-library"])
@MainActor
func implicitInboxAdviceNeedsIndependentUncontestedSingleTopicSupport(scenario: String) async throws {
  let spoken = scenario == "second-topic"
    ? "The calculus proof is due Friday. Renew the vehicle registration."
    : scenario == "unknown-clause"
      ? "The calculus proof is due Friday, and call the pediatrician."
      : "The calculus proof is due Friday."
  let prepared = try makeAutomaticInboxAdviceFixture(
    spoken: spoken, cleaned: spoken, advice: { $0 }
  )
  let fixture = prepared.fixture
  if scenario != "review-only" {
    fixture.coordinator.automaticallyMovesImplicitInboxAdvice = true
  }
  fixture.saver.semanticContexts[prepared.study.noteID] = "The calculus proof is due Friday."
  fixture.saver.semanticContexts[prepared.prep.noteID] = "BAT soldering diagrams"
  if scenario == "near-tie" {
    let sibling = DictationDestination(noteID: UUID(), title: "Calculus Homework")
    fixture.saver.destinations.append(sibling)
    fixture.saver.semanticContexts[sibling.noteID] = "The calculus proof is due Friday."
  }
  if scenario == "second-topic" {
    let vehicle = DictationDestination(noteID: UUID(), title: "Vehicle Registration")
    fixture.saver.destinations.append(vehicle)
    fixture.saver.semanticContexts[vehicle.noteID] = "Renew the vehicle registration."
  }
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
  #expect(fixture.saver.savedTexts == [spoken])
  await prepared.probe.gate.waitUntilWaiting()
  if scenario == "stale-library" {
    let added = DictationDestination(noteID: UUID(), title: "Calculus Homework")
    fixture.saver.destinations.append(added)
    fixture.saver.semanticContexts[added.noteID] = "The calculus proof is due Friday."
  }
  await prepared.probe.gate.openGate()
  #expect(await waitForCompletion(prepared.observed, timeout: .seconds(2)))
  if scenario == "supported" {
    #expect(fixture.saver.destinationIDs == [prepared.study.noteID])
    #expect(try await fixture.history.list().first?.destination == prepared.study)
    #expect(await fixture.coordinator.performRecoveryAction() == nil)
    #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
    #expect(fixture.saver.savedTexts == [spoken])
    #expect(try await fixture.history.list().first?.destination == fixture.inbox)
  } else {
    #expect(fixture.saver.moveCount == 0)
    #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
    #expect(fixture.coordinator.inboxDestinationMenuSnapshot()?.ambiguity.choices.first?.destination
      == prepared.study)
    if scenario == "review-only" {
      let row = try #require(try await fixture.history.list().first)
      #expect(row.destination == fixture.inbox)
      #expect(row.cleanedTranscript == spoken)
      #expect(row.requiresInboxReview == true)
    }
  }
}

@Test @MainActor
func automaticInboxAdviceMoveHoldsWhileTheReviewMenuIsOpen() async throws {
  let prepared = try makeAutomaticInboxAdviceFixture(advice: { $0 })
  let fixture = prepared.fixture
  fixture.coordinator.setInboxReviewPresented(true)
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  await prepared.probe.gate.waitUntilWaiting()
  await prepared.probe.gate.openGate()
  #expect(await waitForCompletion(prepared.observed, timeout: .seconds(1)))
  #expect(fixture.saver.moveCount == 0)
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
  #expect(try await fixture.history.list().first?.requiresInboxReview == true)
}

@Test @MainActor
func automaticInboxAdviceMoveDoesNotTeachLocalCorrections() async throws {
  let prepared = try makeAutomaticInboxAdviceFixture(advice: { $0 })
  let fixture = prepared.fixture
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  await prepared.probe.gate.waitUntilWaiting()
  await prepared.probe.gate.openGate()
  #expect(await waitForCompletion(prepared.observed, timeout: .seconds(1)))
  #expect(fixture.saver.moveCount == 1)

  fixture.coordinator.automaticallyMovesInboxAdvice = false
  fixture.router.result = .ambiguous([
    .init(destination: prepared.prep, contextHint: ""),
    .init(destination: prepared.study, contextHint: "Synthetic calculus"),
  ])
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  #expect(
    fixture.coordinator.routingAmbiguity?.choices.map(\.destination)
      == [prepared.prep, prepared.study]
  )
}

@Test @MainActor
func dictationReservationCancelsAnInFlightInboxAdviceMove() async throws {
  let holdGate = Gate()
  let prepared = try makeAutomaticInboxAdviceFixture(
    advice: { $0 },
    holdSleeper: { _ in await holdGate.wait() }
  )
  let fixture = prepared.fixture
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  await prepared.probe.gate.waitUntilWaiting()

  let session = try #require(fixture.coordinator.beginShortcut(editor: nil))
  await prepared.probe.gate.openGate()
  try await Task.sleep(for: .milliseconds(100))
  #expect(fixture.saver.moveCount == 0)
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
  #expect(try await fixture.history.list().first?.requiresInboxReview == true)
  #expect(fixture.coordinator.recoveryReceipt?.noteID == fixture.inbox.noteID)

  await fixture.coordinator.cancelShortcut(session)
  await fixture.coordinator.waitForShortcutTerminal(session)
  #expect(fixture.saver.moveCount == 0)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() != nil)
}

@Test @MainActor
func parkedReplayAdviceMoveSurvivesTheNextReplayTakingPresentation() async throws {
  let prep = DictationDestination(noteID: UUID(), title: "BAT Prep")
  let study = DictationDestination(noteID: UUID(), title: "BAT Study")
  let cleaned = "I need to reserve a timed bench slot for the BAT."
  let probe = InboxAdviceProbe(response: study.noteID)
  let cleaner = FakeNoteCleaner(.accepted(cleaned))
  let fixture = try Fixture(inboxAdvisor: probe)
  fixture.coordinator.setNoteCleaner(cleaner)
  fixture.coordinator.automaticallyMovesInboxAdvice = true
  let observed = CompletionProbe()
  fixture.coordinator.setInboxAdviceObserver { Task { await observed.complete() } }
  fixture.saver.destinations += [prep, study]
  fixture.router.result = .ambiguous([
    .init(destination: prep, contextHint: ""),
    .init(destination: study, contextHint: "Synthetic calculus"),
  ])
  fixture.enhanced.finalText = automaticAdviceSpoken

  let replay = await fixture.coordinator.replayPendingDictation(
    id: UUID(), audioDuration: .seconds(2)
  )
  guard case .finished(let replayOutcome) = replay else {
    Issue.record("The parked capture never finished replaying")
    return
  }
  #expect(replayOutcome == .saved(mode: .smartCapture, cleanup: .cleaned, destination: fixture.inbox))
  let inboxReceipt = try #require(fixture.coordinator.recoveryReceipt)
  #expect(fixture.saver.deferredCaptureIDs.count == 1)
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
  #expect(fixture.saver.moveCount == 0)
  let savedRow = try #require(try await fixture.history.list().first)
  #expect(savedRow.destination == fixture.inbox)
  #expect(savedRow.requiresInboxReview == true)

  await probe.gate.waitUntilWaiting()
  #expect(fixture.saver.replaceCalls.map(\.old) == [automaticAdviceSpoken])
  #expect(fixture.saver.replaceCalls.map(\.new) == [cleaned])

  let nextGate = Gate()
  fixture.enhanced.finishGate = nextGate
  fixture.enhanced.finalText = nil
  let nextReplay = Task { @MainActor in
    _ = await fixture.coordinator.replayPendingDictation(id: UUID(), audioDuration: .seconds(1))
  }
  try await Task.sleep(for: .milliseconds(100))
  await probe.gate.openGate()
  #expect(await waitForCompletion(observed, timeout: .seconds(2)))

  #expect(fixture.saver.moveReceipts.map(\.captureID) == [inboxReceipt.captureID])
  #expect(fixture.saver.moveReceipts.map(\.insertedSuffix) == [cleaned])
  #expect(fixture.saver.destinationIDs == [study.noteID])
  #expect(fixture.coordinator.recoveryReceipt?.noteID == study.noteID)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() == nil)
  let movedRow = try #require(try await fixture.history.list().first)
  #expect(movedRow.destination == study)
  #expect(movedRow.requiresInboxReview == nil)
  #expect(movedRow.cleanedTranscript == cleaned)

  await nextGate.openGate()
  await nextReplay.value
  #expect(try await fixture.history.list().count == 1)
  #expect(fixture.coordinator.recoveryReceipt?.noteID == study.noteID)

  #expect(await fixture.coordinator.performRecoveryAction() == nil)
  #expect(fixture.saver.undoReceipts.isEmpty)
  #expect(fixture.saver.moveReceipts.count == 2)
  #expect(fixture.coordinator.recoveryReceipt?.noteID == fixture.inbox.noteID)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.phase == .saved(fixture.inbox))
  let restoredRow = try #require(try await fixture.history.list().first)
  #expect(restoredRow.destination == fixture.inbox)
  #expect(restoredRow.requiresInboxReview == true)
  #expect(restoredRow.cleanedTranscript == cleaned)
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() != nil)
}

@Test(arguments: [false, true])
@MainActor
func inboxAdviceMoveNeedsASpokenCueThatTheVocabularySwapDidNotCreate(swapped: Bool) async throws {
  let prep = DictationDestination(noteID: UUID(), title: "BAT Prep")
  let study = DictationDestination(noteID: UUID(), title: "BAT Study")
  let probe = InboxAdviceProbe(response: study.noteID)
  let processing = ProcessingProbe(result: DictationProcessingResult(
    rawTranscript: "for the batty I need to reserve a timed bench slot",
    dictionaryBaseline: "for the batty I need to reserve a timed bench slot",
    cleanedTranscript: nil,
    insertedText: automaticAdviceSpoken,
    cleanupOutcome: .cleaned,
    measurements: .empty,
    vocabularySwaps: swapped
      ? [VocabularySwap(term: "BAT", spoken: "batty", occurrence: 0, termOccurrences: 1)]
      : []
  ))
  let fixture = try Fixture(processing: processing, inboxAdvisor: probe)
  fixture.coordinator.automaticallyMovesInboxAdvice = true
  let observed = CompletionProbe()
  fixture.coordinator.setInboxAdviceObserver { Task { await observed.complete() } }
  fixture.saver.destinations += [prep, study]
  fixture.router.result = .ambiguous([
    .init(destination: prep, contextHint: ""),
    .init(destination: study, contextHint: "Synthetic calculus"),
  ])

  await dictate(fixture)
  #expect(fixture.saver.savedTexts == [automaticAdviceSpoken])
  await probe.gate.waitUntilWaiting()
  await probe.gate.openGate()
  #expect(await waitForCompletion(observed, timeout: .seconds(2)))

  let expectedNoteID = swapped ? fixture.inbox.noteID : study.noteID
  #expect(fixture.saver.moveCount == (swapped ? 0 : 1))
  #expect(fixture.saver.destinationIDs == [expectedNoteID])
  #expect(fixture.coordinator.recoveryReceipt?.noteID == expectedNoteID)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(
    fixture.coordinator.inboxDestinationMenuSnapshot()?.ambiguity.choices.first?.destination
      == (swapped ? study : nil)
  )
  #expect(try await fixture.history.list().first?.requiresInboxReview == (swapped ? true : nil))
}

@Test @MainActor
func automaticInboxAdviceMoveWriteSurvivesAForegroundPress() async throws {
  let holdGate = Gate()
  let prepared = try makeAutomaticInboxAdviceFixture(
    advice: { $0 },
    holdSleeper: { _ in await holdGate.wait() }
  )
  let fixture = prepared.fixture
  let moveGate = Gate()
  fixture.saver.moveGate = moveGate
  fixture.saver.moveObservesCancellation = true
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  await prepared.probe.gate.waitUntilWaiting()
  await prepared.probe.gate.openGate()
  await moveGate.waitUntilWaiting()

  let press = ContinuousClock().now
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: nil, physicalGesture: .init(pressedAt: press)
  ))
  try await Task.sleep(for: .milliseconds(100))
  await moveGate.openGate()
  try await Task.sleep(for: .milliseconds(100))

  #expect(!fixture.saver.moveCancellationObserved)
  #expect(fixture.saver.moveReceipts.count == 1)
  #expect(fixture.saver.destinationIDs == [prepared.study.noteID])
  #expect(fixture.coordinator.recoveryReceipt?.noteID == prepared.study.noteID)
  #expect(fixture.coordinator.recoveryAction == .undo)

  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: press.advanced(by: .milliseconds(50)))
  )
  await fixture.coordinator.waitForShortcutTerminal(session)
  #expect(fixture.coordinator.recoveryReceipt?.noteID == prepared.study.noteID)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(await fixture.coordinator.performRecoveryAction() == nil)
  #expect(fixture.saver.undoReceipts.isEmpty)
  #expect(fixture.saver.moveReceipts.count == 2)
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
}

@Test @MainActor
func parkedReplayMovesWithAnImmediateAdvisorAndNoNoteClean() async throws {
  let prep = DictationDestination(noteID: UUID(), title: "BAT Prep")
  let study = DictationDestination(noteID: UUID(), title: "BAT Study")
  let probe = InboxAdviceProbe(response: study.noteID)
  await probe.gate.openGate()
  let fixture = try Fixture(inboxAdvisor: probe)
  fixture.coordinator.automaticallyMovesInboxAdvice = true
  let observed = CompletionProbe()
  fixture.coordinator.setInboxAdviceObserver { Task { await observed.complete() } }
  fixture.saver.destinations += [prep, study]
  fixture.router.result = .ambiguous([
    .init(destination: prep, contextHint: ""),
    .init(destination: study, contextHint: "Synthetic calculus"),
  ])
  fixture.enhanced.finalText = automaticAdviceSpoken

  let replay = await fixture.coordinator.replayPendingDictation(
    id: UUID(), audioDuration: .seconds(2)
  )
  guard case .finished = replay else {
    Issue.record("The parked capture never finished replaying")
    return
  }
  #expect(await waitForCompletion(observed, timeout: .seconds(2)))

  #expect(fixture.saver.moveReceipts.map(\.insertedSuffix) == [automaticAdviceSpoken])
  #expect(fixture.saver.destinationIDs == [study.noteID])
  #expect(fixture.coordinator.recoveryReceipt?.noteID == study.noteID)
  #expect(fixture.coordinator.recoveryAction == .undo)
  let movedRow = try #require(try await fixture.history.list().first)
  #expect(movedRow.destination == study)
  #expect(movedRow.requiresInboxReview == nil)
}

@Test @MainActor
func parkedReplayWaitsForTheMoveItWouldOtherwiseOverlap() async throws {
  let prep = DictationDestination(noteID: UUID(), title: "BAT Prep")
  let study = DictationDestination(noteID: UUID(), title: "BAT Study")
  let cleaned = "I need to reserve a timed bench slot for the BAT."
  let probe = InboxAdviceProbe(response: study.noteID)
  let cleaner = FakeNoteCleaner(.accepted(cleaned))
  let fixture = try Fixture(inboxAdvisor: probe)
  fixture.coordinator.setNoteCleaner(cleaner)
  fixture.coordinator.automaticallyMovesInboxAdvice = true
  let observed = CompletionProbe()
  fixture.coordinator.setInboxAdviceObserver { Task { await observed.complete() } }
  fixture.saver.destinations += [prep, study]
  fixture.router.result = .ambiguous([
    .init(destination: prep, contextHint: ""),
    .init(destination: study, contextHint: "Synthetic calculus"),
  ])
  fixture.enhanced.finalText = automaticAdviceSpoken

  let replay = await fixture.coordinator.replayPendingDictation(
    id: UUID(), audioDuration: .seconds(2)
  )
  guard case .finished(let replayOutcome) = replay else {
    Issue.record("The parked capture never finished replaying")
    return
  }
  #expect(replayOutcome == .saved(mode: .smartCapture, cleanup: .cleaned, destination: fixture.inbox))
  let inboxReceipt = try #require(fixture.coordinator.recoveryReceipt)
  await probe.gate.waitUntilWaiting()

  let moveGate = Gate()
  fixture.saver.moveGate = moveGate
  fixture.router.result = .inbox
  fixture.enhanced.finalText = "um call the dentist"
  await probe.gate.openGate()
  await moveGate.waitUntilWaiting()
  #expect(fixture.saver.moveCount == 1)

  let nextReplay = Task { @MainActor in
    _ = await fixture.coordinator.replayPendingDictation(id: UUID(), audioDuration: .seconds(1))
  }
  try await Task.sleep(for: .milliseconds(300))
  #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
  #expect(fixture.coordinator.recoveryReceipt?.noteID == fixture.inbox.noteID)

  await moveGate.openGate()
  #expect(await waitForCompletion(observed, timeout: .seconds(2)))
  await nextReplay.value

  #expect(fixture.saver.moveReceipts.count == 1)
  #expect(fixture.saver.moveReceipts.first?.insertedSuffix == cleaned)
  #expect(fixture.saver.destinationIDs.count == 2)
  #expect(fixture.saver.destinationIDs.last == fixture.inbox.noteID)
  let movedRow = try #require(
    try await fixture.history.list().first(where: { $0.id == inboxReceipt.captureID })
  )
  #expect(movedRow.destination == study)
  #expect(movedRow.requiresInboxReview == nil)
}

@Test @MainActor
func untranscribedRecordingIsPersistedAndQueuedInsteadOfFailing() async throws {
  let processing = ProcessingProbe(
    finishError: UntranscribedDictationRecording(samples: [0.25, -0.5], sampleRate: 16_000)
  )
  let fixture = try Fixture(processing: processing)
  let store = PendingDictationStore(rootURL: pendingCoordinatorRoot())
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { _ in false },
    canReplay: { false },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.coordinator.setPendingDictationQueue(queue)

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()

  let pending = try #require(store.pending().first)
  #expect(try store.samples(for: pending.id) == [0.25, -0.5])
  #expect(fixture.historyController.temporaryRecoveryRecord == nil)
  #expect(fixture.historyController.visibleRecords.map(\.id) == [pending.id])
  #expect(fixture.historyController.canExportRecording(pending.id))
  #expect(fixture.coordinator.phase == .idle)
  #expect(fixture.coordinator.recoveryAction == nil)
  #expect(try await fixture.history.list().isEmpty)

  await fixture.coordinator.start(mode: .smartCapture)
  #expect(processing.beginCount == 2)
  await fixture.coordinator.cancel()
  #expect(store.pending().map(\.id) == [pending.id])
}

@Test @MainActor
func parkedReplayWithTheRealRouterFilesASpokenCueToItsNoteWithoutReview() async throws {
  let root = pendingCoordinatorRoot()
  let id = UUID()
  try PendingDictationStore(rootURL: root).persist(
    id: id, samples: [0.25, -0.5], sampleRate: 16_000, capturedAt: Date()
  )
  let spoken = "For BAT I wanna start working upon more sanding and sealing"
  let processing = ProcessingProbe(result: processingResult(spoken))
  let fixture = try Fixture(processing: processing, destinationRouter: TopicAwareDictationRouter())
  let bat = DictationDestination(noteID: UUID(), title: "BAT")
  let school = DictationDestination(noteID: UUID(), title: "School")
  fixture.saver.destinations += [bat, school]
  fixture.saver.semanticContexts[bat.noteID] = "BAT\nwood filler\nfinish samples every Sunday\nsanding and sealing practice\n"
  fixture.saver.semanticContexts[school.noteID] = "School\nchemistry lab\nhistory essay\ncalculus study group\n"
  let store = PendingDictationStore(rootURL: root)
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { id in
      fixture.historyController.records.contains { $0.id == id && $0.insertionOutcome == .saved }
    },
    canReplay: { true },
    prepare: { await fixture.historyController.load() },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  let replayer = ConsumingPendingReplayer(queue: queue, coordinator: fixture.coordinator)
  queue.replayer = replayer
  await queue.refresh()
  await queue.drain()

  #expect(fixture.saver.savedTexts == ["I wanna start working upon more sanding and sealing"])
  #expect(fixture.saver.destinationIDs == [bat.noteID])
  let record = try #require(await fixture.history.list().first)
  #expect(record.destination == bat)
  #expect(record.requiresInboxReview == nil)
  #expect(fixture.coordinator.routingAmbiguity == nil)
}

@Test func routingDiagnosticsNameWhyADecisionFellBackWithoutLoggingContent() {
  let expired = DictationRoutingDiagnostics.summary(
    decision: nil, candidates: 4, hasInbox: true, elapsed: .milliseconds(7), failure: DictationDeadlineExceeded.expired
  )
  #expect(expired == "routing outcome=failed reason=deadline-expired candidates=4 inbox=true elapsed_ms=7")
  let cancelled = DictationRoutingDiagnostics.summary(
    decision: nil, candidates: 0, hasInbox: false, elapsed: .zero, failure: CancellationError()
  )
  #expect(cancelled.contains("reason=cancelled"))
  let ambiguous = DictationRoutingDiagnostics.summary(
    decision: .ambiguous([]), candidates: 4, hasInbox: true, elapsed: .milliseconds(270), failure: nil
  )
  #expect(ambiguous == "routing outcome=ambiguous choices=0 reason=- candidates=4 inbox=true elapsed_ms=270")
}

@Test @MainActor
func pendingDictationAfterRelaunchIsTranscribedAndFiledOnceThroughTheNormalPath() async throws {
  let root = pendingCoordinatorRoot()
  let id = UUID()
  try PendingDictationStore(rootURL: root).persist(
    id: id,
    samples: [0.25, -0.5],
    sampleRate: 16_000,
    capturedAt: Date()
  )
  let processing = ProcessingProbe(result: processingResult("Recovered thought"))
  let fixture = try Fixture(processing: processing)
  let store = PendingDictationStore(rootURL: root)
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { id in
      fixture.historyController.records.contains { $0.id == id && $0.insertionOutcome == .saved }
    },
    canReplay: { true },
    prepare: { await fixture.historyController.load() },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  let replayer = ConsumingPendingReplayer(queue: queue, coordinator: fixture.coordinator)
  queue.replayer = replayer
  await queue.refresh()
  #expect(fixture.historyController.pendingRecords.map(\.id) == [id])

  await queue.drain()

  #expect(replayer.consumedSamples == [[0.25, -0.5]])
  #expect(processing.beginCount == 1)
  #expect(processing.configurations.first?.engine == .enhancedLocal)
  #expect(fixture.saver.savedTexts == ["Recovered thought"])
  let record = try #require(await fixture.history.list().first)
  #expect(record.id == id)
  #expect(record.insertionOutcome == .saved)
  #expect(store.pending().isEmpty)
  #expect(fixture.historyController.pendingRecords.isEmpty)

  try store.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  await queue.drain()
  #expect(processing.beginCount == 1)
  #expect(fixture.saver.savedTexts == ["Recovered thought"])
  #expect(store.pending().isEmpty)
}

@Test @MainActor
func pendingDictationsReplayAndFileEvenWhileAnotherCapturesInboxReviewIsPending() async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let processing = ProcessingProbe(result: processingResult("Long multi topic capture"))
  let fixture = try Fixture(processing: processing)
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])
  let store = PendingDictationStore(rootURL: root)
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { id in
      fixture.historyController.records.contains { $0.id == id && $0.insertionOutcome == .saved }
    },
    canReplay: { true },
    prepare: { await fixture.historyController.load() },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  let replayer = ConsumingPendingReplayer(queue: queue, coordinator: fixture.coordinator)
  queue.replayer = replayer

  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let liveReview = try #require(fixture.coordinator.routingAmbiguity)
  let first = UUID()
  let second = UUID()
  let now = Date()
  try store.persist(id: first, samples: [0.25], sampleRate: 16_000, capturedAt: now)
  try store.persist(id: second, samples: [0.5], sampleRate: 16_000, capturedAt: now.addingTimeInterval(1))
  await queue.refresh()

  await queue.drain()

  #expect(replayer.consumedSamples == [[0.25], [0.5]])
  #expect(processing.beginCount == 3)
  #expect(fixture.saver.savedTexts.count == 3)
  #expect(store.pending().isEmpty)
  let saved = Set(try await fixture.history.list().filter { $0.insertionOutcome == .saved }.map(\.id))
  #expect(saved.isSuperset(of: [liveReview.captureID, first, second]))
  let onScreenReview = try #require(fixture.coordinator.routingAmbiguity)
  #expect(onScreenReview.captureID == liveReview.captureID)
  #expect(fixture.coordinator.recoveryReceipt?.captureID == liveReview.captureID)
  #expect(fixture.coordinator.recoveryAction == .undo)
}

@Test @MainActor
func pendingDictationShutdownKeepsReleasedSmartAudioReplayableAfterRelaunch() async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let processing = ProcessingProbe(finishBlocksUntilCancel: true)
  let fixture = try Fixture(processing: processing, historyEnabled: false)
  let store = PendingDictationStore(rootURL: root)
  let queue = PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { false }, publish: { _ in }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  await fixture.coordinator.start(mode: .smartCapture)
  let id = try #require(processing.configurations.first?.captureID)
  let finish = Task { await fixture.coordinator.finish() }
  await processing.waitUntilFinishStarted()
  let samples: [Float] = [0.25, -0.5]
  let didCheckpoint = await queue.checkpoint(
    .init(samples: samples, sampleRate: 16_000), id: id, automaticallyFiles: true
  )
  #expect(didCheckpoint)

  await fixture.coordinator.cancelForShutdown()
  await finish.value

  #expect(processing.sessionCancelCount == 1)
  #expect(fixture.coordinator.phase == .idle)
  #expect(fixture.saver.savedTexts.isEmpty)
  let reopened = PendingDictationStore(rootURL: root)
  #expect(reopened.pending().map(\.id) == [id])
  #expect(reopened.pending().first?.canReplay == true)
  #expect(try reopened.samples(for: id) == samples)

  let restarted = try Fixture(
    processing: ProcessingProbe(result: processingResult("Recovered after Quit")),
    historyEnabled: false
  )
  let restartedQueue = PendingDictationQueue(
    store: reopened, isFiled: { _ in false }, canReplay: { true }, publish: { _ in }
  )
  restarted.coordinator.setPendingDictationQueue(restartedQueue)
  let replayer = ConsumingPendingReplayer(queue: restartedQueue, coordinator: restarted.coordinator)
  restartedQueue.replayer = replayer
  await restartedQueue.drain()

  #expect(restarted.saver.deferredCaptureIDs == [id])
  #expect(restarted.saver.savedTexts == ["Recovered after Quit"])
  #expect(reopened.pending().isEmpty)
  #expect(try await restarted.history.list().isEmpty)
}

@Test @MainActor
func pendingDictationExplicitCancelRemainsExportOnlyEvenWhenShutdownOverlaps() async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let drain = Gate()
  let processing = ProcessingProbe(finishBlocksUntilCancel: true, drainGate: drain)
  let fixture = try Fixture(processing: processing)
  let store = PendingDictationStore(rootURL: root)
  let queue = PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { false }, publish: { _ in }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  await fixture.coordinator.start(mode: .smartCapture)
  let id = try #require(processing.configurations.first?.captureID)
  let finish = Task { await fixture.coordinator.finish() }
  await processing.waitUntilFinishStarted()
  let didCheckpoint = await queue.checkpoint(
    .init(samples: [0.25], sampleRate: 16_000), id: id, automaticallyFiles: true
  )
  #expect(didCheckpoint)

  let cancel = Task { await fixture.coordinator.cancel() }
  await drain.waitUntilWaiting()
  await fixture.coordinator.cancelForShutdown()
  await drain.openGate()
  await cancel.value
  await finish.value

  let reopened = PendingDictationStore(rootURL: root)
  #expect(reopened.pending().first?.exportReason == .cancelled)
  #expect(reopened.pending().first?.canReplay == false)
  #expect(try reopened.samples(for: id) == [0.25])
  #expect(fixture.saver.savedTexts.isEmpty)
}

@Test @MainActor
func pendingDictationShutdownDoesNotFinalizeAnUnreleasedRecording() async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let processing = ProcessingProbe()
  let fixture = try Fixture(processing: processing)
  let store = PendingDictationStore(rootURL: root)
  fixture.coordinator.setPendingDictationQueue(PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { false }, publish: { _ in }
  ))
  await fixture.coordinator.start(mode: .smartCapture)
  #expect(fixture.coordinator.phase == .listening(mode: .smartCapture, engine: .standard))

  await fixture.coordinator.cancelForShutdown()

  #expect(fixture.coordinator.phase == .idle)
  #expect(processing.stopOrigins.isEmpty)
  #expect(processing.sessionCancelCount == 1)
  #expect(store.pending().isEmpty)
}

@Test @MainActor
func pendingDictationCheckpointUsesDeferredFilingAndClearsAfterSuccessWithHistoryOff() async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PendingDictationStore(rootURL: root)
  let processing = ProcessingProbe(result: processingResult("Transcribed by Apple"))
  let fixture = try Fixture(processing: processing, historyEnabled: false)
  let queue = PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { false },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  await fixture.coordinator.start(mode: .smartCapture)
  let id = try #require(processing.configurations.first?.captureID)
  await queue.checkpoint(.init(samples: [0.25], sampleRate: 16_000), id: id, automaticallyFiles: true)
  #expect(store.pending().map(\.id) == [id])

  await fixture.coordinator.finish()

  #expect(fixture.saver.deferredCaptureIDs == [id])
  #expect(fixture.saver.savedTexts == ["Transcribed by Apple"])
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(store.pending().isEmpty)
  #expect(try await fixture.history.list().isEmpty)
}

private enum PendingDictationReviewHistory: CaseIterable {
  case disabled, writeFails, saved, secondFilingFails
}

@Test(arguments: PendingDictationReviewHistory.allCases)
@MainActor
private func pendingDictationQueueDrainsEveryParkedCaptureWhateverTheHistoryReviewState(
  _ history: PendingDictationReviewHistory
) async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PendingDictationStore(rootURL: root)
  let first = UUID()
  let second = UUID()
  let now = Date()
  try store.persist(id: first, samples: [0.25], sampleRate: 16_000, capturedAt: now)
  try store.persist(
    id: second, samples: [0.5], sampleRate: 16_000, capturedAt: now.addingTimeInterval(1)
  )
  let fixture = try Fixture(
    processing: ProcessingProbe(result: processingResult("Ambiguous recovered speech")),
    historyEnabled: history == .saved || history == .writeFails,
    historySaveError: history == .writeFails ? TestError.failed : nil
  )
  let project = DictationDestination(noteID: UUID(), title: "Project")
  fixture.saver.destinations.append(project)
  fixture.router.result = .ambiguous([.init(destination: project, contextHint: "")])
  if history == .secondFilingFails { fixture.saver.deniedDeferredCaptureID = second }
  let queue = PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { true },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  let replayer = ConsumingPendingReplayer(queue: queue, coordinator: fixture.coordinator)
  queue.replayer = replayer

  await queue.drain()

  if history == .saved {
    #expect(fixture.saver.deferredCaptureIDs == [first, second])
    #expect(store.pending().isEmpty)
    #expect(fixture.coordinator.inboxDestinationMenuSnapshot()?.ambiguity.captureID == first)
    let reviewed = fixture.historyController.records.filter { $0.requiresInboxReview == true }
    #expect(Set(reviewed.map(\.id)) == [first, second])
    #expect(fixture.saver.moveCount == 0)
  } else if history == .secondFilingFails {
    #expect(fixture.saver.deferredCaptureIDs == [first, second])
    #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID])
    #expect(store.pending().map(\.id) == [second])
    #expect(try store.samples(for: second) == [0.5])
    #expect(try await fixture.history.list().isEmpty)
    #expect(fixture.coordinator.recoveryAction == .undo)
    #expect(fixture.coordinator.recoveryReceipt?.captureID == first)
    #expect(await fixture.coordinator.performRecoveryAction() == .completed)
    #expect(fixture.saver.undoReceipts.map(\.captureID) == [first])
    #expect(fixture.saver.savedTexts.isEmpty)
    #expect(store.pending().map(\.id) == [second])
  } else {
    #expect(fixture.saver.deferredCaptureIDs == [first, second])
    #expect(fixture.saver.destinationIDs == [fixture.inbox.noteID, fixture.inbox.noteID])
    #expect(fixture.saver.moveCount == 0)
    #expect(store.pending().isEmpty)
    #expect(try await fixture.history.list().isEmpty)
    #expect(fixture.coordinator.recoveryAction == .undo)
    #expect(fixture.coordinator.recoveryReceipt?.captureID == first)
    #expect(await fixture.coordinator.performRecoveryAction() == .completed)
    #expect(fixture.saver.undoReceipts.map(\.captureID) == [first])
  }
}

@Test @MainActor
func pendingDictationFilingFailureKeepsTranscriptAndRecordingAccessibleInHistory() async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let id = UUID()
  let store = PendingDictationStore(rootURL: root)
  try store.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  let processing = ProcessingProbe(result: processingResult("Recovered but not filed"))
  let fixture = try Fixture(processing: processing)
  fixture.saver.saveError = CocoaError(.fileWriteUnknown)
  let queue = PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { true },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.historyController.configurePendingRecordings(
    recording: { await queue.recording(for: $0) },
    discard: { await queue.discard($0) },
    discardAll: { await queue.discardAll() }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  let replayer = ConsumingPendingReplayer(queue: queue, coordinator: fixture.coordinator)
  queue.replayer = replayer
  await queue.refresh()

  await queue.drain()

  let records = fixture.historyController.visibleRecords
  #expect(records.map(\.id) == [id])
  #expect(records.first?.rawTranscript == "Recovered but not filed")
  #expect(fixture.historyController.canExportRecording(id))
  #expect(try store.samples(for: id) == [0.25])
  #expect(await fixture.historyController.delete(id))
  #expect(fixture.historyController.visibleRecords.isEmpty)
  #expect(store.pending().isEmpty)
}

@Test(arguments: [false, true]) @MainActor
func pendingDictationReplayThatCannotFileDoesNotHoldTheNextOne(historyEnabled: Bool) async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PendingDictationStore(rootURL: root)
  let first = UUID()
  let second = UUID()
  let now = Date()
  try store.persist(id: first, samples: [0.25], sampleRate: 16_000, capturedAt: now)
  try store.persist(
    id: second, samples: [0.5], sampleRate: 16_000, capturedAt: now.addingTimeInterval(1)
  )
  let fixture = try Fixture(
    processing: ProcessingProbe(result: processingResult("Recovered speech")),
    historyEnabled: historyEnabled
  )
  fixture.saver.deniedDeferredCaptureID = first
  let queue = PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { true },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  let replayer = ConsumingPendingReplayer(queue: queue, coordinator: fixture.coordinator)
  queue.replayer = replayer

  await queue.drain()

  #expect(fixture.saver.deferredCaptureIDs == [first, first, first, second])
  #expect(store.pending().map(\.id) == [first])
  #expect(try store.samples(for: first) == [0.25])
}

@MainActor
private final class ConsumingPendingReplayer: PendingDictationReplaying {
  private let queue: PendingDictationQueue
  private let coordinator: DictationCoordinator
  private(set) var consumedSamples: [[Float]] = []

  init(queue: PendingDictationQueue, coordinator: DictationCoordinator) {
    self.queue = queue
    self.coordinator = coordinator
  }

  func replayPendingDictation(id: UUID, audioDuration: Duration) async -> PendingDictationReplayResult {
    if let samples = queue.takeReplaySamples() { consumedSamples.append(samples) }
    return await coordinator.replayPendingDictation(id: id, audioDuration: audioDuration)
  }
}

private func pendingCoordinatorRoot() -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
}


private final class FakeNoteCleaner: NoteCleaning, @unchecked Sendable {
  private let lock = NSLock()
  private var released: Bool
  private var storedRequests: [NoteCleanupRequest] = []
  private var storedCancelled = false
  private let cooperative: Bool
  var decision: NoteCleanupDecision
  var error: Error?

  init(_ decision: NoteCleanupDecision, held: Bool = false, cooperative: Bool = true) {
    self.decision = decision
    released = !held
    self.cooperative = cooperative
  }

  private var storedPrewarms = 0

  var prewarms: Int { lock.withLock { storedPrewarms } }
  func prewarm() { lock.withLock { storedPrewarms += 1 } }

  var requests: [NoteCleanupRequest] { lock.withLock { storedRequests } }

  func waitUntilRequested() async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while requests.isEmpty, ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  var wasCancelled: Bool { lock.withLock { storedCancelled } }
  func release() { lock.withLock { released = true } }

  func clean(_ request: NoteCleanupRequest) async throws -> NoteCleanupDecision {
    lock.withLock { storedRequests.append(request) }
    do {
      while !lock.withLock({ released }) {
        if cooperative { try Task.checkCancellation() }
        try? await Task.sleep(for: .milliseconds(5))
      }
      if cooperative { try Task.checkCancellation() }
    } catch {
      lock.withLock { storedCancelled = true }
      throw error
    }
    if let error { throw error }
    return decision
  }
}

@MainActor
private final class NoteCleanLog {
  private(set) var outcomes: [NoteCleanOutcome] = []

  init(_ coordinator: DictationCoordinator) {
    coordinator.setNoteCleanObserver { [weak self] in self?.outcomes.append($0) }
  }

  func wait(for count: Int = 1) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while outcomes.count < count, ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(10))
    }
    return outcomes.count >= count
  }
}

@MainActor
private func noteCleanFixture(
  _ cleaner: FakeNoteCleaner?,
  text: String = "um buy tea tomorrow",
  timeout: Duration = .seconds(8),
  inboxAdvisor: (any DictationInboxAdvising)? = nil
) throws -> (fixture: Fixture, log: NoteCleanLog) {
  let fixture = try Fixture(inboxAdvisor: inboxAdvisor)
  fixture.coordinator.setNoteCleaner(cleaner)
  fixture.coordinator.noteCleanTimeout = timeout
  fixture.standard.finalText = text
  return (fixture, NoteCleanLog(fixture.coordinator))
}

@MainActor
private func dictate(_ fixture: Fixture) async {
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
}

@Test @MainActor
func noteCleanSavesAndRoutesRawFirstThenReplacesInPlaceAndOneUndoRemovesIt() async throws {
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."), held: true)
  let (fixture, log) = try noteCleanFixture(cleaner)
  await dictate(fixture)

  let rawReceipt = try #require(fixture.coordinator.recoveryReceipt)
  #expect(fixture.saver.savedTexts == ["um buy tea tomorrow"])
  #expect(fixture.router.transcripts == ["um buy tea tomorrow"])
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.saver.replaceCalls.isEmpty)
  #expect(log.outcomes.isEmpty)

  cleaner.release()
  #expect(await log.wait())
  #expect(cleaner.requests == [.init(rawText: "um buy tea tomorrow", protectedForms: [])])
  #expect(log.outcomes.map(\.reason) == [.accepted])
  #expect(log.outcomes.first?.replaced == true)
  #expect(log.outcomes.first?.line.hasPrefix("Fleck note-clean outcome=replaced reason=accepted ms=") == true)
  #expect(fixture.saver.replaceCalls.count == 1)
  #expect(fixture.saver.replaceCalls[0].receipt == rawReceipt)
  #expect(fixture.saver.replaceCalls[0].old == "um buy tea tomorrow")
  #expect(fixture.saver.replaceCalls[0].new == "Buy tea tomorrow.")
  #expect(fixture.coordinator.recoveryReceipt?.insertedSuffix == "Buy tea tomorrow.")
  #expect(fixture.coordinator.recoveryAction == .undo)
  let cleaned = try #require(try await fixture.history.list().first)
  #expect(cleaned.rawTranscript == "um buy tea tomorrow")
  #expect(cleaned.cleanedTranscript == "Buy tea tomorrow.")
  #expect(cleaned.cleanupOutcome == .cleaned)

  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoCount == 1)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(fixture.saver.replaceCalls.count == 1)
  #expect(log.outcomes.count == 1)
  #expect(fixture.coordinator.recoveryAction == nil)
  #expect(try await fixture.history.list().isEmpty)
}

@Test(arguments: [
  (NoteCleanupDecision.rejected, NoteCleanOutcome.Reason.rejected),
  (NoteCleanupDecision.helperCold, NoteCleanOutcome.Reason.cold),
  (NoteCleanupDecision.accepted("um buy tea tomorrow"), NoteCleanOutcome.Reason.identical),
  (NoteCleanupDecision.accepted("  \n"), NoteCleanOutcome.Reason.rejected),
]) @MainActor
func noteCleanKeepsRawWithoutAnUndoEntryWhenNothingChanges(
  decision: NoteCleanupDecision, reason: NoteCleanOutcome.Reason
) async throws {
  let (fixture, log) = try noteCleanFixture(FakeNoteCleaner(decision))
  await dictate(fixture)
  #expect(await log.wait())
  #expect(log.outcomes.map(\.reason) == [reason])
  #expect(log.outcomes.first?.replaced == false)
  #expect(fixture.saver.replaceCalls.isEmpty)
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoCount == 1)
  #expect(fixture.saver.savedTexts.isEmpty)
}

@Test @MainActor
func noteCleanKeepsRawOnThrownErrorAndOnTheTimeoutBackstop() async throws {
  let failing = FakeNoteCleaner(.rejected)
  failing.error = TestError.failed
  let (errored, errorLog) = try noteCleanFixture(failing)
  await dictate(errored)
  #expect(await errorLog.wait())
  #expect(errorLog.outcomes.map(\.reason) == [.error])
  #expect(errored.saver.replaceCalls.isEmpty)

  let stuck = FakeNoteCleaner(.accepted("Buy tea."), held: true)
  let (slow, slowLog) = try noteCleanFixture(stuck, timeout: .milliseconds(60))
  await dictate(slow)
  #expect(await slowLog.wait())
  #expect(slowLog.outcomes.map(\.reason) == [.timeout])
  #expect(slowLog.outcomes.first?.replaced == false)
  #expect(stuck.wasCancelled)
  #expect(slow.saver.replaceCalls.isEmpty)
  #expect(slow.saver.savedTexts == ["um buy tea tomorrow"])
  #expect(slow.coordinator.recoveryAction == .undo)
}

@Test @MainActor
func noteCleanKeepsTheUsersEditWhenTheSpanChangedBeforeTheCleanedTextArrives() async throws {
  let (fixture, log) = try noteCleanFixture(FakeNoteCleaner(.accepted("Buy tea tomorrow.")))
  fixture.saver.replaceSucceeds = false
  await dictate(fixture)
  let receipt = try #require(fixture.coordinator.recoveryReceipt)
  #expect(await log.wait())
  #expect(log.outcomes.map(\.reason) == [.edited])
  #expect(log.outcomes.first?.replaced == false)
  #expect(fixture.saver.replaceCalls.count == 1)
  #expect(fixture.coordinator.recoveryReceipt == receipt)
  #expect(fixture.saver.savedTexts == ["um buy tea tomorrow"])
  #expect(try await fixture.history.list().first?.cleanedTranscript == "um buy tea tomorrow")
}

@Test @MainActor
func noteCleanWaitsForEachParkedReplayInOneDrainSoEveryCaptureIsCleaned() async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let processing = ProcessingProbe(result: processingResult("um buy tea tomorrow"))
  let fixture = try Fixture(processing: processing)
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."), held: true)
  fixture.coordinator.setNoteCleaner(cleaner)
  let log = NoteCleanLog(fixture.coordinator)
  let store = PendingDictationStore(rootURL: root)
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { id in
      fixture.historyController.records.contains { $0.id == id && $0.insertionOutcome == .saved }
    },
    canReplay: { true },
    prepare: { await fixture.historyController.load() },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  let replayer = ConsumingPendingReplayer(queue: queue, coordinator: fixture.coordinator)
  queue.replayer = replayer
  let first = UUID()
  let second = UUID()
  let now = Date()
  try store.persist(id: first, samples: [0.25], sampleRate: 16_000, capturedAt: now)
  try store.persist(id: second, samples: [0.5], sampleRate: 16_000, capturedAt: now.addingTimeInterval(1))
  await queue.refresh()

  let drain = Task { @MainActor in await queue.drain() }
  await cleaner.waitUntilRequested()
  try await Task.sleep(for: .milliseconds(150))
  #expect(processing.beginCount == 1)
  #expect(fixture.saver.savedTexts == ["um buy tea tomorrow"])
  #expect(log.outcomes.isEmpty)

  cleaner.release()
  await drain.value
  #expect(await log.wait(for: 2))
  #expect(replayer.consumedSamples == [[0.25], [0.5]])
  #expect(log.outcomes.map(\.reason) == [.accepted, .accepted])
  #expect(log.outcomes.map(\.captureID) == [first, second])
  #expect(fixture.saver.replaceCalls.map(\.receipt.captureID) == [first, second])
  #expect(fixture.saver.replaceCalls.map(\.new) == ["Buy tea tomorrow.", "Buy tea tomorrow."])
  #expect(store.pending().isEmpty)
}

@Test @MainActor
func noteCleanWarmsUpAtTheStartAndSeesWhatWasHeardAsWellAsTheRulesText() async throws {
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."))
  let (fixture, log) = try noteCleanFixture(cleaner)
  fixture.cleaner.result = "Um, buy tea tomorrow."
  await fixture.coordinator.start(mode: .smartCapture)
  #expect(cleaner.prewarms == 1)
  await fixture.coordinator.finish()
  #expect(await log.wait())
  #expect(cleaner.requests == [
    .init(rawText: "Um, buy tea tomorrow.", protectedForms: [], dictatedText: "um buy tea tomorrow")
  ])
  #expect(fixture.router.transcripts == ["Um, buy tea tomorrow."])
  let record = try #require(try await fixture.history.list().first)
  #expect(record.rawTranscript == "um buy tea tomorrow")
}

@Test @MainActor
func noteCleanDropsAPendingCleanWhenANewCaptureBeginsAndDiscardsTheLateResult() async throws {
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."), held: true)
  let (fixture, log) = try noteCleanFixture(cleaner)
  await dictate(fixture)
  #expect(log.outcomes.isEmpty)
  await cleaner.waitUntilRequested()

  await fixture.coordinator.start(mode: .smartCapture)
  #expect(await log.wait())
  #expect(log.outcomes.map(\.reason) == [.superseded])
  #expect(fixture.coordinator.recoveryReceipt == nil)
  cleaner.release()
  try await Task.sleep(for: .milliseconds(60))
  #expect(cleaner.wasCancelled)
  #expect(fixture.saver.replaceCalls.isEmpty)
  #expect(log.outcomes.count == 1)
  await fixture.coordinator.cancel()
}

@Test @MainActor
func noteCleanPressDuringADrainingHelperStartsTheNewCaptureAtOnce() async throws {
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."), held: true, cooperative: false)
  let (fixture, log) = try noteCleanFixture(cleaner)
  await dictate(fixture)
  await cleaner.waitUntilRequested()
  #expect(log.outcomes.isEmpty)

  await fixture.coordinator.start(mode: .smartCapture)
  #expect(fixture.coordinator.phase == .listening(mode: .smartCapture, engine: .standard))
  #expect(log.outcomes.map(\.reason) == [.superseded])
  #expect(fixture.coordinator.recoveryReceipt == nil)

  cleaner.release()
  try await Task.sleep(for: .milliseconds(60))
  #expect(fixture.saver.replaceCalls.isEmpty)
  #expect(log.outcomes.count == 1)
  await fixture.coordinator.cancel()
}

@Test @MainActor
func noteCleanUndoBeforeArrivalRemovesTheDictationAndDiscardsTheLateResult() async throws {
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."), held: true)
  let (fixture, log) = try noteCleanFixture(cleaner)
  await dictate(fixture)
  await cleaner.waitUntilRequested()
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoCount == 1)
  #expect(fixture.saver.savedTexts.isEmpty)
  #expect(log.outcomes.map(\.reason) == [.undone])
  cleaner.release()
  try await Task.sleep(for: .milliseconds(60))
  #expect(cleaner.wasCancelled)
  #expect(fixture.saver.replaceCalls.isEmpty)
  #expect(log.outcomes.count == 1)
  #expect(fixture.coordinator.recoveryReceipt == nil)
}

@Test @MainActor
func noteCleanShutdownDropsThePendingCleanAndKeepsTheSavedRaw() async throws {
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."), held: true)
  let (fixture, log) = try noteCleanFixture(cleaner)
  await dictate(fixture)
  await cleaner.waitUntilRequested()
  await fixture.coordinator.cancelForShutdown()
  #expect(log.outcomes.map(\.reason) == [.superseded])
  cleaner.release()
  try await Task.sleep(for: .milliseconds(60))
  #expect(fixture.saver.replaceCalls.isEmpty)
  #expect(fixture.saver.savedTexts == ["um buy tea tomorrow"])
}

@Test @MainActor
func noteCleanNeverRunsForAMultiNoteFilingPlan() async throws {
  let cleaner = FakeNoteCleaner(.accepted("Cleaned."))
  let (fixture, log) = try noteCleanFixture(cleaner)
  let (plan, _, _) = try await preparePartialFiling(fixture)
  await dictate(fixture)
  #expect(fixture.saver.savedFilingPlans == [plan])
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(log.outcomes.map(\.reason) == [.unsupported])
  #expect(cleaner.requests.isEmpty)
  #expect(fixture.saver.replaceCalls.isEmpty)
}

@Test @MainActor
func noteCleanRunsForAParkedReplayAndKeepsOneUndo() async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let id = UUID()
  let store = PendingDictationStore(rootURL: root)
  try store.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  let processing = ProcessingProbe(result: processingResult("um recovered thought"))
  let fixture = try Fixture(processing: processing)
  let cleaner = FakeNoteCleaner(.accepted("Recovered thought."))
  fixture.coordinator.setNoteCleaner(cleaner)
  let log = NoteCleanLog(fixture.coordinator)
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { id in
      fixture.historyController.records.contains { $0.id == id && $0.insertionOutcome == .saved }
    },
    canReplay: { true },
    prepare: { await fixture.historyController.load() },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  let replayer = ConsumingPendingReplayer(queue: queue, coordinator: fixture.coordinator)
  queue.replayer = replayer
  await queue.refresh()

  await queue.drain()
  #expect(await log.wait())

  #expect(log.outcomes.map(\.reason) == [.accepted])
  #expect(log.outcomes.first?.captureID == id)
  #expect(cleaner.requests.map(\.rawText) == ["um recovered thought"])
  #expect(fixture.saver.replaceCalls.count == 1)
  #expect(fixture.saver.replaceCalls[0].new == "Recovered thought.")
  #expect(fixture.coordinator.recoveryReceipt?.captureID == id)
  #expect(fixture.coordinator.recoveryAction == .undo)
  let record = try #require(await fixture.history.list().first { $0.id == id })
  #expect(record.cleanupOutcome == .cleaned)
  #expect(record.cleanedTranscript == "Recovered thought.")
}

@Test @MainActor
func noteCleanCleansAParkedReplayWithoutTakingOverTheReviewOnScreen() async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let processing = ProcessingProbe(result: processingResult("Long multi topic capture"))
  let fixture = try Fixture(processing: processing)
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])
  let store = PendingDictationStore(rootURL: root)
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { id in
      fixture.historyController.records.contains { $0.id == id && $0.insertionOutcome == .saved }
    },
    canReplay: { true },
    prepare: { await fixture.historyController.load() },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  let replayer = ConsumingPendingReplayer(queue: queue, coordinator: fixture.coordinator)
  queue.replayer = replayer
  await fixture.coordinator.start(mode: .smartCapture)
  await fixture.coordinator.finish()
  let liveReview = try #require(fixture.coordinator.routingAmbiguity)
  let liveReceipt = try #require(fixture.coordinator.recoveryReceipt)

  let cleaner = FakeNoteCleaner(.accepted("Long multi topic capture."))
  fixture.coordinator.setNoteCleaner(cleaner)
  let log = NoteCleanLog(fixture.coordinator)
  let parked = UUID()
  try store.persist(id: parked, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  await queue.refresh()

  await queue.drain()
  #expect(await log.wait())

  #expect(log.outcomes.map(\.reason) == [.accepted])
  #expect(log.outcomes.first?.captureID == parked)
  #expect(fixture.saver.replaceCalls.count == 1)
  #expect(fixture.saver.replaceCalls[0].receipt.captureID == parked)
  #expect(fixture.coordinator.routingAmbiguity?.captureID == liveReview.captureID)
  #expect(fixture.coordinator.recoveryReceipt == liveReceipt)
  let record = try #require(await fixture.history.list().first { $0.id == parked })
  #expect(record.cleanupOutcome == .cleaned)
}

@Test @MainActor
func noteCleanParkedReplayWaitsForTheLiveCaptureCleanInsteadOfCancellingIt() async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let processing = ProcessingProbe(result: processingResult("um buy tea tomorrow"))
  let fixture = try Fixture(processing: processing)
  let project = DictationDestination(noteID: UUID(), title: "Project")
  let personal = DictationDestination(noteID: UUID(), title: "Personal")
  fixture.saver.destinations += [project, personal]
  fixture.router.result = .ambiguous([
    .init(destination: project, contextHint: "project"),
    .init(destination: personal, contextHint: "personal"),
  ])
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."), held: true)
  fixture.coordinator.setNoteCleaner(cleaner)
  let log = NoteCleanLog(fixture.coordinator)
  let store = PendingDictationStore(rootURL: root)
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { id in
      fixture.historyController.records.contains { $0.id == id && $0.insertionOutcome == .saved }
    },
    canReplay: { true },
    prepare: { await fixture.historyController.load() },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  let replayer = ConsumingPendingReplayer(queue: queue, coordinator: fixture.coordinator)
  queue.replayer = replayer
  await dictate(fixture)
  await cleaner.waitUntilRequested()
  let liveReceipt = try #require(fixture.coordinator.recoveryReceipt)

  let parked = UUID()
  try store.persist(id: parked, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  await queue.refresh()
  let drain = Task { @MainActor in await queue.drain() }
  try await Task.sleep(for: .milliseconds(150))

  #expect(processing.beginCount == 1)
  #expect(log.outcomes.isEmpty)
  #expect(cleaner.requests.count == 1)
  #expect(cleaner.wasCancelled == false)
  #expect(fixture.coordinator.recoveryReceipt == liveReceipt)

  cleaner.release()
  await drain.value
  #expect(await log.wait(for: 2))
  #expect(processing.beginCount == 2)
  #expect(log.outcomes.first?.captureID == liveReceipt.captureID)
  #expect(log.outcomes.first?.reason == .accepted)
  #expect(log.outcomes.last?.captureID == parked)
  #expect(log.outcomes.map(\.reason) == [.accepted, .accepted])
  #expect(fixture.saver.replaceCalls.map(\.receipt.captureID) == [liveReceipt.captureID, parked])
  #expect(cleaner.requests.count == 2)
  #expect(cleaner.wasCancelled == false)
}

@MainActor
private func parkedReplayBehindALiveClean(
  _ fixture: Fixture, cleaner: FakeNoteCleaner, root: URL
) async throws -> (queue: PendingDictationQueue, store: PendingDictationStore, parked: UUID) {
  let store = PendingDictationStore(rootURL: root)
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { id in
      fixture.historyController.records.contains { $0.id == id && $0.insertionOutcome == .saved }
    },
    canReplay: { true },
    prepare: { await fixture.historyController.load() },
    publish: { fixture.historyController.setPendingDictations($0) }
  )
  fixture.coordinator.setPendingDictationQueue(queue)
  queue.replayer = ConsumingPendingReplayer(queue: queue, coordinator: fixture.coordinator)
  await dictate(fixture)
  await cleaner.waitUntilRequested()
  let parked = UUID()
  try store.persist(id: parked, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  await queue.refresh()
  return (queue, store, parked)
}

@Test @MainActor
func noteCleanParkedReplayWaitingBehindACleanDoesNotStartAfterShutdown() async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let processing = ProcessingProbe(result: processingResult("um buy tea tomorrow"))
  let fixture = try Fixture(processing: processing)
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."), held: true)
  fixture.coordinator.setNoteCleaner(cleaner)
  let (queue, store, parked) = try await parkedReplayBehindALiveClean(
    fixture, cleaner: cleaner, root: root
  )
  let drain = Task { @MainActor in await queue.drain() }
  try await Task.sleep(for: .milliseconds(150))
  #expect(processing.beginCount == 1)

  await fixture.coordinator.cancelForShutdown()
  await drain.value
  cleaner.release()

  #expect(processing.beginCount == 1)
  #expect(fixture.saver.savedTexts == ["um buy tea tomorrow"])
  #expect(store.pending().map(\.id) == [parked])
}

@Test @MainActor
func noteCleanParkedReplayWaitingBehindACleanYieldsToANewPressAndStaysQueued() async throws {
  let root = pendingCoordinatorRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let processing = ProcessingProbe(result: processingResult("um buy tea tomorrow"))
  let fixture = try Fixture(processing: processing)
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."), held: true)
  fixture.coordinator.setNoteCleaner(cleaner)
  let (queue, store, parked) = try await parkedReplayBehindALiveClean(
    fixture, cleaner: cleaner, root: root
  )
  let drain = Task { @MainActor in await queue.drain() }
  try await Task.sleep(for: .milliseconds(150))

  await fixture.coordinator.start(mode: .smartCapture)
  await drain.value
  #expect(processing.beginCount == 2)
  #expect(store.pending().map(\.id) == [parked])
  await fixture.coordinator.cancel()
  cleaner.release()
  #expect(store.pending().map(\.id) == [parked])
  #expect(processing.beginCount == 2)
}

@Test @MainActor
func noteCleanRequestCarriesTheDestinationTitleOnlyWhenTheCaptureFiledToThatNote() async throws {
  let destination = DictationDestination(noteID: UUID(), title: "Fleck")
  let cleaner = FakeNoteCleaner(.rejected)
  let (fixture, log) = try noteCleanFixture(cleaner, text: "um for Fleck I wanna label the controls")
  fixture.router.result = .resolved(destination.noteID)
  fixture.saver.destinations.append(destination)
  await dictate(fixture)
  #expect(await log.wait())
  #expect(cleaner.requests.first?.destinationTitle == "Fleck")

  let inboxCleaner = FakeNoteCleaner(.rejected)
  let (inboxFixture, inboxLog) = try noteCleanFixture(inboxCleaner, text: "um for Fleck I wanna label the controls")
  inboxFixture.router.result = .inbox
  inboxFixture.saver.destinations.append(destination)
  await dictate(inboxFixture)
  #expect(await inboxLog.wait())
  #expect(inboxCleaner.requests.first?.destinationTitle == nil)

  let other = DictationDestination(noteID: UUID(), title: "Fleck notes")
  let reviewCleaner = FakeNoteCleaner(.rejected)
  let (reviewFixture, reviewLog) = try noteCleanFixture(reviewCleaner, text: "um for Fleck I wanna label the controls")
  reviewFixture.router.result = .ambiguous([
    .init(destination: destination, contextHint: ""),
    .init(destination: other, contextHint: ""),
  ])
  reviewFixture.saver.destinations += [destination, other]
  await dictate(reviewFixture)
  #expect(await reviewLog.wait())
  #expect(reviewCleaner.requests.first?.destinationTitle == nil)
}

@Test @MainActor
func noteCleanIsInertWithoutACleaner() async throws {
  let (fixture, log) = try noteCleanFixture(nil)
  await dictate(fixture)
  try await Task.sleep(for: .milliseconds(30))
  #expect(log.outcomes.isEmpty)
  #expect(fixture.saver.replaceCalls.isEmpty)
  #expect(fixture.saver.savedTexts == ["um buy tea tomorrow"])
}

@Test(arguments: [
  NoteCleanupDecision.accepted("Garden cover the lettuce with paper."),
  .rejected, .helperCold, nil,
]) @MainActor
func filedCaptureWordingReplacesOnlyTheFiledSpanAndKeepsOneUndo(answer: NoteCleanupDecision?) async throws {
  let raw = "Garden cover the lettuce before lunch"
  let target = DictationDestination(noteID: UUID(), title: "Garden")
  let (fixture, log) = try noteCleanFixture(answer.map { FakeNoteCleaner($0) }, text: raw)
  fixture.saver.destinations.append(target)
  fixture.router.result = .resolved(target.noteID)

  await dictate(fixture)
  #expect(await log.wait())
  let replacement = try #require(fixture.saver.replaceCalls.first)
  #expect(replacement.receipt.noteID == target.noteID)
  #expect(replacement.old == raw)
  let expected = answer == .accepted("Garden cover the lettuce with paper.")
    ? "Cover the lettuce with paper." : "Cover the lettuce before lunch"
  #expect(replacement.new == expected)
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoCount == 1)
  #expect(fixture.saver.savedTexts.isEmpty)
}

@Test @MainActor
func filedCaptureWordingDoesNotRemoveATitleWhenRoutingStayedInInbox() async throws {
  let raw = "Garden cover the lettuce before lunch"
  let (fixture, log) = try noteCleanFixture(FakeNoteCleaner(.accepted(raw)), text: raw)
  fixture.saver.destinations.append(.init(noteID: UUID(), title: "Garden"))
  fixture.router.result = .inbox
  await dictate(fixture)
  #expect(await log.wait())
  #expect(fixture.saver.replaceCalls.isEmpty)
}

@Test @MainActor
func noteCleanSequencesInboxAdviceAfterTheCleanAndKeepsReviewOnTheReplacedReceipt() async throws {
  let first = DictationDestination(noteID: UUID(), title: "Projects")
  let second = DictationDestination(noteID: UUID(), title: "Homework")
  let probe = InboxAdviceProbe(response: second.noteID)
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."), held: true)
  let (fixture, log) = try noteCleanFixture(cleaner, inboxAdvisor: probe)
  fixture.router.result = .ambiguous([
    .init(destination: first, contextHint: ""),
    .init(destination: second, contextHint: ""),
  ])
  fixture.saver.destinations += [first, second]
  await dictate(fixture)
  try await Task.sleep(for: .milliseconds(60))
  #expect(await probe.transcripts.isEmpty)

  cleaner.release()
  #expect(await log.wait())
  await probe.gate.waitUntilWaiting()
  #expect(await probe.transcripts == ["um buy tea tomorrow"])
  await probe.gate.openGate()

  let replaced = try #require(fixture.coordinator.recoveryReceipt)
  #expect(replaced.insertedSuffix == "Buy tea tomorrow.")
  #expect(fixture.coordinator.inboxDestinationMenuSnapshot() != nil)
  #expect(await fixture.coordinator.chooseDestination(
    captureID: replaced.captureID, noteID: first.noteID
  ) == .completed)
  #expect(fixture.saver.moveReceipts == [replaced])
  let record = try #require(try await fixture.history.list().first)
  #expect(record.cleanedTranscript == "Buy tea tomorrow.")
  #expect(record.destination == first)
}

@Test @MainActor
func noteCleanSecondCaptureSupersedesTheFirstCleanAndReplacesOnlyItsOwnSpan() async throws {
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."), held: true)
  let (fixture, log) = try noteCleanFixture(cleaner)
  await dictate(fixture)
  await cleaner.waitUntilRequested()
  fixture.standard.finalText = "um call mum"
  cleaner.decision = .accepted("Call Mum.")
  await dictate(fixture)
  cleaner.release()
  #expect(await log.wait(for: 2))
  #expect(log.outcomes.map(\.reason) == [.superseded, .accepted])
  #expect(fixture.saver.replaceCalls.map(\.old) == ["um call mum"])
  #expect(fixture.saver.replaceCalls.map(\.new) == ["Call Mum."])
  #expect(fixture.saver.undoCount == 0)
}

@Test @MainActor
func noteCleanDestinationChosenBeforeArrivalSurvivesTheHistoryUpdate() async throws {
  let first = DictationDestination(noteID: UUID(), title: "Projects")
  let second = DictationDestination(noteID: UUID(), title: "Homework")
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."), held: true)
  let (fixture, log) = try noteCleanFixture(cleaner)
  fixture.router.result = .ambiguous([
    .init(destination: first, contextHint: ""),
    .init(destination: second, contextHint: ""),
  ])
  fixture.saver.destinations += [first, second]
  await dictate(fixture)
  let receipt = try #require(fixture.coordinator.recoveryReceipt)
  #expect(await fixture.coordinator.chooseDestination(
    captureID: receipt.captureID, noteID: first.noteID
  ) == .completed)
  let moved = try #require(fixture.coordinator.recoveryReceipt)
  #expect(moved.noteID == first.noteID)

  cleaner.release()
  #expect(await log.wait())
  #expect(log.outcomes.map(\.reason) == [.accepted])
  #expect(fixture.saver.replaceCalls.map(\.receipt) == [moved])
  let record = try #require(try await fixture.history.list().first)
  #expect(record.destination == first)
  #expect(record.requiresInboxReview == nil)
  #expect(record.cleanedTranscript == "Buy tea tomorrow.")

  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoCount == 1)
  #expect(try await fixture.history.list().isEmpty)
}

@Test @MainActor
func noteCleanLeavesTheCorrectionMemoryOnTheTextFilingSaw() async throws {
  let cleaner = FakeNoteCleaner(.accepted("Fix it first."))
  let (fixture, log) = try noteCleanFixture(
    cleaner, text: "Replace the vise clamp before testing the workbench.")
  let workshop = DictationDestination(noteID: UUID(), title: "Workshop")
  let other = DictationDestination(noteID: UUID(), title: "Supplies")
  fixture.saver.destinations += [other, workshop]
  fixture.router.result = .ambiguous([
    .init(destination: other, contextHint: ""), .init(destination: workshop, contextHint: ""),
  ])
  await dictate(fixture)
  #expect(await log.wait())
  #expect(log.outcomes.map(\.reason) == [.accepted])
  let first = try #require(fixture.coordinator.routingAmbiguity)
  #expect(await fixture.coordinator.chooseDestination(
    captureID: first.captureID, noteID: workshop.noteID
  ) == .completed)

  fixture.standard.finalText = "Replace the vise clamp before testing the workbench tomorrow."
  await dictate(fixture)
  let second = try #require(fixture.coordinator.routingAmbiguity)
  #expect(second.choices.map(\.destination) == [workshop, other])
}

@Test @MainActor
func noteCleanSwapInFlightRefusesUndoButNeverDropsANewCapture() async throws {
  let cleaner = FakeNoteCleaner(.accepted("Buy tea tomorrow."))
  let (fixture, log) = try noteCleanFixture(cleaner)
  let gate = Gate()
  fixture.saver.replaceGate = gate
  await dictate(fixture)
  await gate.waitUntilWaiting()
  #expect(fixture.saver.replaceCalls.count == 1)
  #expect(!fixture.coordinator.canConfigureShortcut)
  #expect(await fixture.coordinator.performRecoveryAction() == nil)
  #expect(fixture.saver.undoCount == 0)

  await fixture.coordinator.start(mode: .smartCapture)
  await gate.openGate()
  #expect(await log.wait())
  #expect(log.outcomes.map(\.reason) == [.accepted])
  #expect(log.outcomes.first?.replaced == true)
  #expect(fixture.coordinator.recoveryReceipt == nil)
  #expect(try await fixture.history.list().first?.cleanedTranscript == "Buy tea tomorrow.")
  await fixture.coordinator.cancel()
}

@Test @MainActor
func noteCleanShortTapDuringTheSwapRestoresTheReplacedReceiptAndOneUndoRemovesIt() async throws {
  let threshold = Gate()
  let fixture = try Fixture(holdSleeper: { _ in await threshold.wait() })
  fixture.coordinator.setNoteCleaner(FakeNoteCleaner(.accepted("Buy tea tomorrow.")))
  let log = NoteCleanLog(fixture.coordinator)
  fixture.standard.finalText = "um buy tea tomorrow"
  let replaceGate = Gate()
  fixture.saver.replaceGate = replaceGate
  await dictate(fixture)
  await replaceGate.waitUntilWaiting()

  let press = ContinuousClock().now
  let session = try #require(fixture.coordinator.beginShortcut(
    editor: nil, physicalGesture: .init(pressedAt: press)
  ))
  await replaceGate.openGate()
  #expect(await log.wait())
  #expect(log.outcomes.map(\.reason) == [.accepted])

  await fixture.coordinator.endShortcut(
    session,
    physicalGesture: .init(pressedAt: press, releasedAt: press.advanced(by: .milliseconds(50)))
  )
  #expect(fixture.coordinator.recoveryAction == .undo)
  #expect(fixture.coordinator.recoveryReceipt?.insertedSuffix == "Buy tea tomorrow.")
  #expect(await fixture.coordinator.performRecoveryAction() == .completed)
  #expect(fixture.saver.undoCount == 1)
  #expect(fixture.saver.replaceCalls.count == 1)
  #expect(fixture.coordinator.recoveryReceipt == nil)
}
