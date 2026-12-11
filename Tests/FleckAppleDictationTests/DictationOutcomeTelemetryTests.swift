import AppKit
import FleckCore
import Testing
@testable import FleckApp

@MainActor
@Suite(.serialized)
struct DictationOutcomeTelemetryTests {
  @Test
  func insertedDictationRecordsOneInsertedOutcome() async throws {
    let probe = try AnalyticsProbe()
    defer { probe.tearDown() }
    let (commands, speech, editor) = makeEditor()
    let dictation = makeDictation(speech: speech, analytics: probe.analytics)

    #expect(await dictation.toggle(in: commands) == nil)
    #expect(dictation.phase == .listening)
    #expect(await dictation.toggle(in: commands) == nil)
    #expect(dictation.phase == .idle)
    #expect(editor.string == "synthetic")

    let events = try await probe.flushedEvents()
    #expect(events.contains(.dictationAttemptStarted(count: 1)))
    #expect(dictationOutcomes(in: events) == [.dictationOutcome(.inserted, count: 1)])
    #expect(events.contains(.feature(.dictationCompleted, count: 1)))
    #expect(
      events.contains { event in
        if case .performance(.dictationFinalization, let buckets) = event {
          return buckets.count == 1
        }
        return false
      }
    )
  }

  @Test
  func cancelledDictationRecordsOneCancelledOutcome() async throws {
    let probe = try AnalyticsProbe()
    defer { probe.tearDown() }
    let (commands, speech, editor) = makeEditor()
    let dictation = makeDictation(speech: speech, analytics: probe.analytics)

    #expect(await dictation.toggle(in: commands) == nil)
    #expect(dictation.phase == .listening)
    await dictation.cancel(for: commands)
    #expect(dictation.phase == .idle)
    #expect(editor.string.isEmpty)
    #expect(speech.finishes == 0)

    let events = try await probe.flushedEvents()
    #expect(events.contains(.dictationAttemptStarted(count: 1)))
    #expect(dictationOutcomes(in: events) == [.dictationOutcome(.cancelled, count: 1)])
    #expect(events.contains(.feature(.dictationAbandoned, count: 1)))
  }

  @Test
  func emptyTranscriptRecordsOneNoSpeechOutcome() async throws {
    let probe = try AnalyticsProbe()
    defer { probe.tearDown() }
    let (commands, speech, editor) = makeEditor()
    speech.finalText = nil
    let dictation = makeDictation(speech: speech, analytics: probe.analytics)

    #expect(await dictation.toggle(in: commands) == nil)
    #expect(await dictation.toggle(in: commands) != nil)
    #expect(dictation.phase == .idle)
    #expect(editor.string.isEmpty)

    let events = try await probe.flushedEvents()
    #expect(events.contains(.dictationAttemptStarted(count: 1)))
    #expect(dictationOutcomes(in: events) == [.dictationOutcome(.noSpeech, count: 1)])
    #expect(events.contains(.feature(.dictationNoSpeech, count: 1)))
  }

  @Test
  func failedStartRecordsOneCaptureFailureOutcome() async throws {
    let probe = try AnalyticsProbe()
    defer { probe.tearDown() }
    let (commands, speech, editor) = makeEditor()
    speech.startError = .unavailable
    let dictation = makeDictation(speech: speech, analytics: probe.analytics)

    #expect(await dictation.toggle(in: commands) != nil)
    #expect(dictation.phase == .idle)
    #expect(speech.starts == 1)
    #expect(editor.string.isEmpty)

    let events = try await probe.flushedEvents()
    #expect(events.contains(.dictationAttemptStarted(count: 1)))
    #expect(dictationOutcomes(in: events) == [.dictationOutcome(.captureFailed, count: 1)])
    #expect(events.contains(.dictationFailure(.capture, count: 1)))
  }

  @Test
  func rejectedCommitRecordsOneInsertionFailureOutcome() async throws {
    let probe = try AnalyticsProbe()
    defer { probe.tearDown() }
    let (commands, speech, editor) = makeEditor()
    let dictation = makeDictation(speech: speech, analytics: probe.analytics)

    #expect(await dictation.toggle(in: commands) == nil)
    commands.cancelFocusedDictation()
    #expect(await dictation.toggle(in: commands) != nil)
    #expect(dictation.phase == .idle)
    #expect(editor.string.isEmpty)

    let events = try await probe.flushedEvents()
    #expect(events.contains(.dictationAttemptStarted(count: 1)))
    #expect(dictationOutcomes(in: events) == [.dictationOutcome(.insertionFailed, count: 1)])
    #expect(events.contains(.dictationFailure(.save, count: 1)))
  }

  @Test
  func cancellingWhileFinishingStillRecordsOneCancelledOutcome() async throws {
    let probe = try AnalyticsProbe()
    defer { probe.tearDown() }
    let editor = NSTextView()
    let commands = EditorCommands()
    commands.textView = editor
    let speech = SuspendingSpeech()
    let dictation = makeDictation(speech: speech, analytics: probe.analytics)

    #expect(await dictation.toggle(in: commands) == nil)
    let stop = Task { await dictation.toggle(in: commands) }
    try await waitUntil { speech.finishStarted }
    await dictation.cancel(for: commands)
    speech.completeFinish(with: "late")
    #expect(await stop.value == nil)
    #expect(dictation.phase == .idle)

    let events = try await probe.flushedEvents()
    #expect(events.contains(.dictationAttemptStarted(count: 1)))
    #expect(dictationOutcomes(in: events) == [.dictationOutcome(.cancelled, count: 1)])
  }

  private func makeDictation(
    speech: any SpeechEngine, analytics: UsageAnalytics
  ) -> AppleToolbarDictation {
    AppleToolbarDictation(
      engine: speech, usageAnalytics: analytics, activeEditor: { _ in true }
    )
  }

  private func makeEditor() -> (EditorCommands, SyntheticSpeech, NSTextView) {
    let editor = NSTextView()
    editor.string = ""
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    let commands = EditorCommands()
    commands.textView = editor
    return (commands, SyntheticSpeech(), editor)
  }

  private func dictationOutcomes(in events: [UsageAnalytics.Event]) -> [UsageAnalytics.Event] {
    events.filter { event in
      if case .dictationOutcome = event { return true }
      return false
    }
  }

  private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<100 {
      if condition() { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(condition(), "The synthetic dictation did not reach its expected state")
  }
}

@MainActor
private final class AnalyticsProbe {
  let analytics: UsageAnalytics
  private let suite: String
  private let defaults: UserDefaults
  private let reports: AsyncStream<[UsageAnalytics.Event]>
  private let sink: AsyncStream<[UsageAnalytics.Event]>.Continuation

  init() throws {
    suite = "FleckDictationOutcomeTelemetry-\(UUID())"
    defaults = try #require(UserDefaults(suiteName: suite))
    let (reports, sink) = AsyncStream.makeStream(of: [UsageAnalytics.Event].self)
    self.reports = reports
    self.sink = sink
    analytics = UsageAnalytics(
      defaults: defaults,
      upload: { _, events in
        sink.yield(events)
      }
    )
    analytics.setEnabled(true)
  }

  func flushedEvents() async throws -> [UsageAnalytics.Event] {
    let upload = try #require(analytics.flush())
    await upload.value
    sink.finish()
    var iterator = reports.makeAsyncIterator()
    return try #require(await iterator.next())
  }

  func tearDown() {
    analytics.setEnabled(false)
    sink.finish()
    defaults.removePersistentDomain(forName: suite)
  }
}

@MainActor
private final class SyntheticSpeech: SpeechEngine {
  let kind: DictationSpeechEngine = .standard
  var startError: DictationFailure?
  var finalText: String? = "synthetic"
  private(set) var starts = 0
  private(set) var finishes = 0

  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws {
    starts += 1
    if let startError { throw startError }
  }

  func finish() async throws -> String? {
    finishes += 1
    return finalText
  }

  func cancel() async {}
  func releaseResources() async {}
}

@MainActor
private final class SuspendingSpeech: SpeechEngine {
  let kind: DictationSpeechEngine = .standard
  private(set) var finishStarted = false
  private var finishContinuation: CheckedContinuation<String?, Error>?

  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws {}

  func finish() async throws -> String? {
    finishStarted = true
    return try await withCheckedThrowingContinuation { continuation in
      finishContinuation = continuation
    }
  }

  func completeFinish(with text: String?) {
    finishContinuation?.resume(returning: text)
    finishContinuation = nil
  }

  func cancel() async {}
  func releaseResources() async {}
}
