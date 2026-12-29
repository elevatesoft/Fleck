import Foundation
import FleckCore

struct FocusedDictationCommitReceipt: Equatable, Hashable, Sendable {
  let id: UUID
  /// Undo would bring the replaced words back, which is not the user correcting Fleck.
  let replacedSelection: Bool

  init(id: UUID = UUID(), replacedSelection: Bool = false) {
    self.id = id
    self.replacedSelection = replacedSelection
  }
}

struct FocusedDictationPersistenceReceipt: Equatable, Sendable {
  let captureID: UUID
}

@MainActor
protocol SpeechEngine: AnyObject {
  var kind: DictationSpeechEngine { get }
  var runtimeMeasurements: DictationRuntimeMeasurements { get }

  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws
  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void,
    failure: @escaping @MainActor @Sendable (Error) -> Void
  ) async throws
  func finish() async throws -> String?
  func finish(stopOrigin: DictationStopOrigin) async throws -> String?
  func cancel() async
  func releaseResources() async
}

extension SpeechEngine {
  var runtimeMeasurements: DictationRuntimeMeasurements { .empty }

  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void,
    failure _: @escaping @MainActor @Sendable (Error) -> Void
  ) async throws {
    try await start(provisional: provisional, level: level)
  }

  func finish(stopOrigin: DictationStopOrigin) async throws -> String? {
    _ = stopOrigin
    return try await finish()
  }
}

@MainActor
protocol SpeechEngineProviding: AnyObject {
  func engineForCapture(preferred: DictationSpeechEngine) async throws -> any SpeechEngine
  func engineForCapture(
    preferred: DictationSpeechEngine,
    captureID: UUID?
  ) async throws -> any SpeechEngine
}

extension SpeechEngineProviding {
  @MainActor
  func engineForCapture(
    preferred: DictationSpeechEngine,
    captureID _: UUID?
  ) async throws -> any SpeechEngine {
    try await engineForCapture(preferred: preferred)
  }
}

protocol TranscriptCleaning: Sendable {
  func clean(_ rawTranscript: String) async throws -> String
}

struct NoteCleanupRequest: Sendable, Equatable {
  /// The rules' cleaned text, already saved in the note.
  let rawText: String
  let protectedForms: [String]
  var destinationTitle: String?
  /// What was heard, with Vocabulary applied, before any cleanup.
  let dictatedText: String

  init(
    rawText: String, protectedForms: [String], destinationTitle: String? = nil, dictatedText: String? = nil
  ) {
    self.rawText = rawText
    self.protectedForms = protectedForms
    self.destinationTitle = destinationTitle
    self.dictatedText = dictatedText ?? rawText
  }
}

enum NoteCleanupDecision: Sendable, Equatable {
  case accepted(String)
  case rejected
  case helperCold
}

protocol NoteCleaning: Sendable {
  /// A dictation that may need cleaning has started.
  func prewarm()
  func clean(_ request: NoteCleanupRequest) async throws -> NoteCleanupDecision
}

extension NoteCleaning {
  func prewarm() {}
}

struct NoteCleanOutcome: Sendable, Equatable {
  enum Reason: String, Sendable {
    case accepted, rejected, timeout, cold, error, edited, undone, superseded, unsupported, identical, focused
  }

  let captureID: UUID
  let replaced: Bool
  let reason: Reason
  let milliseconds: Int

  var line: String {
    "Fleck note-clean outcome=\(replaced ? "replaced" : "kept-raw") reason=\(reason.rawValue) ms=\(milliseconds)"
  }
}

@MainActor
protocol DictationProcessing: AnyObject {
  var preparesDictionaryDuringCapture: Bool { get }
  func prepare(for intent: DictationPreparationIntent) async
  func begin(
    configuration: DictationProcessingConfiguration,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws -> any DictationProcessingSession
  func begin(
    configuration: DictationProcessingConfiguration,
    level: @escaping @MainActor @Sendable (Float) -> Void,
    startAuthorized: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> any DictationProcessingSession
  func handle(_ signal: DictationRuntimeSignal) async
  func runtimeMeasurements(for captureID: UUID) -> DictationRuntimeMeasurements
}

extension DictationProcessing {
  var preparesDictionaryDuringCapture: Bool { false }

  func runtimeMeasurements(for captureID: UUID) -> DictationRuntimeMeasurements {
    _ = captureID
    return .empty
  }

  func begin(
    configuration: DictationProcessingConfiguration,
    level: @escaping @MainActor @Sendable (Float) -> Void,
    startAuthorized: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> any DictationProcessingSession {
    guard startAuthorized() else { throw CancellationError() }
    return try await begin(configuration: configuration, level: level)
  }
}

@MainActor
protocol DictationProcessingSession: AnyObject {
  func takeRecognitionRetry() -> DictationRecognitionRetry?
  var recoverableTranscript: String? { get }
  var updates: AsyncThrowingStream<DictationTextUpdate, Error> { get }
  var runtimeMeasurements: DictationRuntimeMeasurements { get }
  func finish(stopOrigin: DictationStopOrigin) async throws -> DictationProcessingResult
  // All callers await one source-unblocking/finalization/cleanup cancellation
  // task before terminal cancellation returns.
  func cancel() async
}

extension DictationProcessingSession {
  func takeRecognitionRetry() -> DictationRecognitionRetry? { nil }
  var recoverableTranscript: String? { nil }
  var runtimeMeasurements: DictationRuntimeMeasurements { .empty }
}

protocol TranscriptDictionaryResolving: Sendable {
  func resolve(_ rawTranscript: String) async throws -> PersonalDictionaryResolution
  func resolve(
    _ rawTranscript: String,
    context: LocalWritingCaptureContext
  ) async throws -> PersonalDictionaryResolution
}

extension TranscriptDictionaryResolving {
  func resolve(
    _ rawTranscript: String,
    context: LocalWritingCaptureContext
  ) async throws -> PersonalDictionaryResolution {
    _ = context
    return try await resolve(rawTranscript)
  }
}

struct DictationRoutingHeading: Equatable, Sendable {
  let id: String
  let title: String
  let level: Int
  let insertionUTF16Offset: Int
}

struct DictationRoutingCandidate: Equatable, Sendable {
  let destination: DictationDestination
  let semanticContext: String
  let contentRevision: UInt64
  let presentationContext: String?
  let headings: [DictationRoutingHeading]

  init(
    destination: DictationDestination,
    semanticContext: String,
    contentRevision: UInt64 = 0,
    presentationContext: String? = nil,
    headings: [DictationRoutingHeading] = []
  ) {
    self.destination = destination
    self.semanticContext = semanticContext
    self.contentRevision = contentRevision
    self.presentationContext = presentationContext
    self.headings = headings
  }
}

struct DictationRoutingChoice: Equatable, Sendable {
  let destination: DictationDestination
  let contextHint: String

  static func boundedContextHint(from excerpt: String) -> String {
    let normalized = excerpt.split(whereSeparator: \Character.isWhitespace).joined(separator: " ")
    return String(normalized.prefix(160))
  }
}

enum DictationRoutingDecision: Equatable, Sendable {
  case resolved(UUID)
  case ambiguous([DictationRoutingChoice])
  case inbox
  case filing(DictationFilingPlan)
}

struct DictationRoutingAmbiguity: Equatable, Sendable {
  let captureID: UUID
  let choices: [DictationRoutingChoice]
}

struct DictationInboxAdviceCandidate: Equatable, Sendable {
  let destination: DictationDestination
  let contentRevision: UInt64
  let contextHint: String
}

protocol DictationInboxAdvising: Sendable {
  func suggest(
    transcript: String,
    candidates: [DictationInboxAdviceCandidate],
    deadline: ContinuousClock.Instant
  ) async -> UUID?
}

@MainActor
protocol StreamingSpeechSource: AnyObject {
  func takeRecognitionRetry() -> DictationRecognitionRetry?
  var recoverableTranscript: String? { get }
  var runtimeMeasurements: DictationRuntimeMeasurements { get }
  var fallbackRecognitionDuration: Duration { get }
  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws
  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void,
    failure: @escaping @MainActor @Sendable (Error) -> Void
  ) async throws
  func finish() async throws -> String?
  func prepareToFinish() async throws -> Duration
  func finish(stopOrigin: DictationStopOrigin) async throws -> String?
  func cancel() async
  func releaseResources() async
}

extension StreamingSpeechSource {
  func takeRecognitionRetry() -> DictationRecognitionRetry? { nil }
  var recoverableTranscript: String? { nil }
  var runtimeMeasurements: DictationRuntimeMeasurements { .empty }
  var fallbackRecognitionDuration: Duration { .zero }
  func prepareToFinish() async throws -> Duration { .zero }

  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void,
    failure _: @escaping @MainActor @Sendable (Error) -> Void
  ) async throws {
    try await start(provisional: provisional, level: level)
  }

  func finish(stopOrigin: DictationStopOrigin) async throws -> String? {
    _ = stopOrigin
    return try await finish()
  }
}

protocol DestinationRouting: Sendable {
  func route(
    transcript: String,
    candidates: [DictationRoutingCandidate],
    inboxID: UUID?
  ) async -> DictationRoutingDecision
  func route(
    transcript: String,
    candidates: [DictationRoutingCandidate],
    inboxID: UUID?,
    onShortlist: @escaping @MainActor @Sendable ([DictationRoutingChoice]) -> Void
  ) async -> DictationRoutingDecision
}

extension DestinationRouting {
  func route(
    transcript: String,
    candidates: [DictationRoutingCandidate],
    inboxID: UUID?,
    onShortlist: @escaping @MainActor @Sendable ([DictationRoutingChoice]) -> Void
  ) async -> DictationRoutingDecision {
    await route(transcript: transcript, candidates: candidates, inboxID: inboxID)
  }
}

@MainActor
protocol FocusedDictationEditing: AnyObject {
  var canBeginFocusedDictation: Bool { get }
  func beginFocusedDictation() -> Bool
  func updateFocusedDictation(provisionalText: String)
  func commitFocusedDictation(text: String) -> FocusedDictationCommitReceipt?
  func cancelFocusedDictation()
  func rollbackCommittedFocusedDictation(_ receipt: FocusedDictationCommitReceipt) -> Bool
  func finalizeCommittedFocusedDictation(_ receipt: FocusedDictationCommitReceipt)
}

extension DictationSaving {
  var focusedDictationNoteID: UUID? { nil }
  func forgetLearning(noteID: UUID?) {}
  func learnFromFocusedDictation(captureID: UUID, noteID: UUID?, text: String) {}
}

@MainActor
protocol DictationSaving: AnyObject {
  var focusedDictationNoteID: UUID? { get }
  func forgetLearning(noteID: UUID?)
  func learnFromFocusedDictation(captureID: UUID, noteID: UUID?, text: String)
  func activeDestinations() -> [DictationRoutingCandidate]
  func saveSmartFiling(
    _ plan: DictationFilingPlan,
    captureID: UUID
  ) async throws -> DictationInsertionReceipt
  func saveSmartCapture(
    text: String,
    captureID: UUID,
    destinationID: UUID?
  ) async throws -> DictationInsertionReceipt
  func saveDeferredSmartCapture(
    text: String,
    captureID: UUID,
    destinationID: UUID?
  ) async throws -> DictationInsertionReceipt
  func moveSmartCapture(
    _ receipt: DictationInsertionReceipt,
    to destinationID: UUID
  ) async -> DictationInsertionReceipt?
  func undoSmartCapture(_ receipt: DictationInsertionReceipt) async -> Bool
  func replaceSmartCapture(
    _ receipt: DictationInsertionReceipt,
    replacing oldText: String,
    with newText: String
  ) async -> DictationInsertionReceipt?
  func flushFocusedDictationSave(
    captureID: UUID
  ) async throws -> FocusedDictationPersistenceReceipt
  func compensateFocusedDictationSave(
    _ receipt: FocusedDictationPersistenceReceipt
  ) async -> Bool
}

extension DictationSaving {
  func saveDeferredSmartCapture(
    text: String,
    captureID: UUID,
    destinationID: UUID?
  ) async throws -> DictationInsertionReceipt {
    throw DictationFilingSaveError.unsupported
  }

  func saveSmartFiling(
    _ plan: DictationFilingPlan,
    captureID: UUID
  ) async throws -> DictationInsertionReceipt {
    throw DictationFilingSaveError.unsupported
  }

  func moveSmartCapture(
    _ receipt: DictationInsertionReceipt,
    to destinationID: UUID
  ) async -> DictationInsertionReceipt? {
    nil
  }

  func replaceSmartCapture(
    _ receipt: DictationInsertionReceipt,
    replacing oldText: String,
    with newText: String
  ) async -> DictationInsertionReceipt? {
    nil
  }
}

enum DictationFilingSaveError: Error {
  case unsupported
  case invalidPlan
  case conflictingCapture
  case superseded
}
