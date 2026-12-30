import CryptoKit
import FleckFiling
import Foundation
import os

/// The recognizer's own text of the capture being routed, which cleanup may have changed.
enum RecognizedCapture {
  @TaskLocal static var text: String?
  /// The recognizer's text with only accepted explicit typed aliases resolved, for title evidence.
  @TaskLocal static var trustedRoutingText: String?
  /// When routing the capture began, so a second look at the same capture gets no second wait.
  @TaskLocal static var started: ContinuousClock.Instant?
}

enum CaptureCheck: Equatable, Sendable {
  case keep, hold
  /// Held, and not for the judge to look at again.
  case veto
  /// `hold` and `veto` when a poor fit was the cause, the only hold a verified opening may check again.
  case holdPoorFit, vetoPoorFit
  /// The models are missing or have failed: file only a one-clause capture that names its note.
  case unusable
}

/// What the router needs from content filing once the shipping rules and the lead-in resolver are done.
protocol ContentFiling: Sendable {
  /// False once the models are missing or have failed. Loading still counts as usable.
  var isUsable: Bool { get }
  /// Whether the user undid a filing of this exact text.
  func isUndone(_ text: String) -> Bool
  /// Notes that must not receive a capture right now.
  func lockedNoteIDs() async -> Set<UUID>
  /// The instant after which one capture stops waiting for the engine.
  func deadline() -> ContinuousClock.Instant
  /// The note to file into, or nil to keep the capture in Inbox.
  func destination(
    for text: String, in candidates: [DictationRoutingCandidate], until deadline: ContinuousClock.Instant
  ) async -> UUID?
  /// Whether a capture about to be filed whole into `noteID` may be. Out of time means hold.
  func check(
    _ text: String, filing noteID: UUID, byRules: Bool, exactOpening: Bool, in candidates: [DictationRoutingCandidate],
    until deadline: ContinuousClock.Instant
  ) async -> CaptureCheck
  /// The check for a verified opening. `allowingPoorFit` has the engine look past a poor fit for a piece elsewhere.
  func check(
    _ text: String, filing noteID: UUID, byRules: Bool, exactOpening: Bool, allowingPoorFit: Bool,
    in candidates: [DictationRoutingCandidate], until deadline: ContinuousClock.Instant
  ) async -> CaptureCheck
  /// A second look at a capture about to stay in Inbox. A nil `held` is the scorer's own hold.
  func judge(
    _ text: String, held: FilingJudgeReason?, in candidates: [DictationRoutingCandidate],
    until deadline: ContinuousClock.Instant
  ) async -> UUID?
  /// Whether one clause of a capture plainly does not belong in `noteID`. True when out of time, which holds it.
  func hasStrayPiece(_ text: String, filing noteID: UUID, until deadline: ContinuousClock.Instant) async -> Bool
}

extension ContentFiling {
  func check(
    _ text: String, filing noteID: UUID, byRules: Bool, exactOpening: Bool, allowingPoorFit: Bool,
    in candidates: [DictationRoutingCandidate], until deadline: ContinuousClock.Instant
  ) async -> CaptureCheck {
    await check(text, filing: noteID, byRules: byRules, exactOpening: exactOpening, in: candidates, until: deadline)
  }
}

protocol FilingDeciding: Sendable {
  var state: FilingEngineState { get }
  func index(_ notes: [FilingNote])
  func decide(_ capture: String, history: [FilingFeedback]) async -> FilingDecision
  func secondTopicCheck(_ text: String, destination: String, byRules: Bool) async -> SecondTopicResult
  func secondTopicCheck(
    _ text: String, destination: String, byRules: Bool, allowingPoorFit: Bool
  ) async -> SecondTopicResult
  func judge(_ capture: String, held: FilingJudgeReason?) async -> String?
  func judgeMayReopen(_ text: String, destination: String, held: SecondTopicHold) async -> Bool
  func hasStrayPiece(_ text: String, destination: String) async -> Bool
}

extension FilingDeciding {
  func secondTopicCheck(
    _ text: String, destination: String, byRules: Bool, allowingPoorFit: Bool
  ) async -> SecondTopicResult {
    await secondTopicCheck(text, destination: destination, byRules: byRules)
  }
}

extension FilingEngine: FilingDeciding {}

/// Digests of captures whose filing was undone. The text itself is never stored.
struct UndoneFilings: @unchecked Sendable {
  private static let key = "contentFilingUndoneCaptureDigests"
  private static let limit = 500
  let defaults: UserDefaults

  private static func digest(_ text: String) -> String {
    SHA256.hash(data: Data(FilingText.normalized(text).utf8)).map { String(format: "%02x", $0) }.joined()
  }

  func contains(_ text: String) -> Bool {
    let digest = Self.digest(text)
    return defaults.stringArray(forKey: Self.key)?.contains { $0.hasSuffix(digest) } == true
  }

  /// One entry per undone capture, so lifting one capture's undo never lifts another's with the same words.
  func insert(_ text: String, captureID: UUID) {
    var entries = (defaults.stringArray(forKey: Self.key) ?? []).filter { !$0.hasPrefix(captureID.uuidString) }
    entries.append(captureID.uuidString + ":" + Self.digest(text))
    defaults.set(Array(entries.suffix(Self.limit)), forKey: Self.key)
  }
}

extension Notification.Name {
  static let fleckFilingModelsChanged = Notification.Name("FleckFilingModelsChanged")
}

extension AdmittedModelDescriptor {
  /// The filing models that are downloaded and removed with this model, when this build fetches them.
  @MainActor
  var filingCompanion: (download: Int64, installed: Int64)? {
    #if CLEAN_DICTATION_ENHANCED_CANDIDATE
      guard role == .asr, let recipe = FilingModelFetcher.shared?.store.recipe else { return nil }
      return (recipe.downloadBytes, recipe.installedBytes)
    #else
      return nil
    #endif
  }

  /// What the person downloads and keeps, the filing models included.
  @MainActor
  var presentedDownloadBytes: Int64 { downloadBytes + (filingCompanion?.download ?? 0) }

  @MainActor
  var presentedInstalledBytes: Int64 { installedBytes + (filingCompanion?.installed ?? 0) }
}

final class ContentFilingService: ContentFiling, Sendable {
  /// Where the models are: downloaded beside the voice model, or else carried inside the app. Without them
  /// only the rules and lead-in names file.
  @MainActor
  static var modelsDirectory: URL? {
    #if CLEAN_DICTATION_ENHANCED_CANDIDATE
      if let fetcher = FilingModelFetcher.shared { return fetcher.store.directory }
    #endif
    return bundledModels
  }

  static var bundledModels: URL? {
    Bundle.main.resourceURL?.appendingPathComponent("FilingModels", isDirectory: true)
  }

  /// Diagnostic markers only: never note titles, note text or captures.
  private static let log = Logger(subsystem: "com.harryjin.fleck", category: "content-filing")

  private let engine: (any FilingDeciding)?
  private let undone: UndoneFilings
  private let locked: @Sendable () async -> Set<UUID>
  private let limit: Duration
  private let debounce: Duration
  private let reportedUnusable = OSAllocatedUnfairLock(initialState: false)
  private let pendingIndex = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

  init(
    engine: (any FilingDeciding)?,
    undone: UndoneFilings = UndoneFilings(defaults: .standard),
    locked: @escaping @Sendable () async -> Set<UUID> = { [] },
    limit: Duration = .seconds(1),
    debounce: Duration = .seconds(2)
  ) {
    self.engine = engine
    self.undone = undone
    self.locked = locked
    self.limit = limit
    self.debounce = debounce
    if let engine {
      Task.detached(priority: .utility) { [weak self] in
        while engine.state == .loading { try? await Task.sleep(for: .milliseconds(100)) }
        if self?.isUsable == true { Self.log.notice("engine ready") }
      }
    }
  }

  var isUsable: Bool {
    switch engine?.state {
    case .loading?, .ready?: return true
    case .missing?, .failed?, nil:
      let first = reportedUnusable.withLock { reported in
        defer { reported = true }
        return !reported
      }
      if first { Self.log.notice("engine unavailable") }
      return false
    }
  }

  func deadline() -> ContinuousClock.Instant {
    (RecognizedCapture.started ?? ContinuousClock().now).advanced(by: limit)
  }

  func isUndone(_ text: String) -> Bool { undone.contains(text) }

  func recordUndo(of text: String, captureID: UUID) { undone.insert(text, captureID: captureID) }

  func lockedNoteIDs() async -> Set<UUID> { await locked() }

  /// Indexes the library ahead of the next capture, once saves have settled.
  func libraryChanged(_ candidates: @escaping @Sendable () async -> [DictationRoutingCandidate]) {
    guard let engine else { return }
    guard isUsable else { return }
    let debounce = debounce
    pendingIndex.withLock { task in
      task?.cancel()
      task = Task.detached(priority: .utility) {
        guard (try? await Task.sleep(for: debounce)) != nil else { return }
        let notes = Self.filingNotes(await candidates())
        guard !Task.isCancelled else { return }
        Self.log.notice("index start notes=\(notes.count, privacy: .public)")
        engine.index(notes)
        // The engine reports no completion, but a decision waits for the index it follows.
        #if CLEAN_DICTATION_ENHANCED_CANDIDATE
          let loaded = (engine as? ReloadableFilingEngine)?.current ?? engine
        #else
          let loaded = engine
        #endif
        if let ready = loaded as? FilingEngine, ready.state == .ready {
          _ = await ready.decide("", history: [])
          Self.log.notice("index end")
        }
      }
    }
  }

  func destination(for text: String, in candidates: [DictationRoutingCandidate]) async -> UUID? {
    await destination(for: text, in: candidates, until: deadline())
  }

  func destination(
    for text: String, in candidates: [DictationRoutingCandidate], until deadline: ContinuousClock.Instant
  ) async -> UUID? {
    guard let engine else { return nil }
    // Handing over the capture's own candidates keeps a just edited, deleted or locked note out of date nowhere.
    engine.index(Self.filingNotes(candidates))
    let decision = await Self.value(until: deadline, otherwise: .hold(.unavailable, lead: nil)) {
      // `decide` answers at once while the models load, so wait for them here.
      while engine.state == .loading {
        guard (try? await Task.sleep(for: .milliseconds(10))) != nil else { break }
      }
      return await engine.decide(text, history: [])
    }
    guard !Task.isCancelled, let id = decision.noteID.flatMap(UUID.init(uuidString:)),
      candidates.contains(where: { $0.destination.noteID == id })
    else { return nil }
    return id
  }

  func check(
    _ text: String, filing noteID: UUID, byRules: Bool, exactOpening: Bool, in candidates: [DictationRoutingCandidate],
    until deadline: ContinuousClock.Instant
  ) async -> CaptureCheck {
    await check(text, filing: noteID, byRules: byRules, exactOpening: exactOpening,
      allowingPoorFit: false, in: candidates, until: deadline)
  }

  func check(
    _ text: String, filing noteID: UUID, byRules: Bool, exactOpening: Bool, allowingPoorFit: Bool,
    in candidates: [DictationRoutingCandidate], until deadline: ContinuousClock.Instant
  ) async -> CaptureCheck {
    guard let engine, isUsable else { return .unusable }
    engine.index(Self.filingNotes(candidates))
    let result = await Self.value(until: deadline, otherwise: SecondTopicResult.notReady) {
      await engine.secondTopicCheck(
        text, destination: noteID.uuidString, byRules: byRules, allowingPoorFit: allowingPoorFit)
    }
    switch result {
    case .file: return .keep
    case .hold(.piecePoorFit) where exactOpening, .hold(.pieceElsewhere) where exactOpening:
      return .keep
    case .hold(let why):
      let reopen = await Self.value(until: deadline, otherwise: false) {
        await engine.judgeMayReopen(text, destination: noteID.uuidString, held: why)
      }
      if why == .piecePoorFit { return reopen ? .holdPoorFit : .vetoPoorFit }
      return reopen ? .hold : .veto
    case .notReady: return .veto
    case .unusable:
      _ = isUsable
      return .unusable
    }
  }

  func judge(
    _ text: String, held: FilingJudgeReason?, in candidates: [DictationRoutingCandidate],
    until deadline: ContinuousClock.Instant
  ) async -> UUID? {
    guard let engine, isUsable, ContinuousClock().now < deadline else { return nil }
    engine.index(Self.filingNotes(candidates))
    let id = await Self.value(until: deadline, otherwise: String?.none) {
      await engine.judge(text, held: held)
    }
    guard !Task.isCancelled, let id = id.flatMap(UUID.init(uuidString:)),
      candidates.contains(where: { $0.destination.noteID == id })
    else { return nil }
    return id
  }

  func hasStrayPiece(_ text: String, filing noteID: UUID, until deadline: ContinuousClock.Instant) async -> Bool {
    guard let engine, ContinuousClock().now < deadline else { return true }
    return await Self.value(until: deadline, otherwise: true) {
      await engine.hasStrayPiece(text, destination: noteID.uuidString)
    }
  }

  /// The operation's value, or `fallback` at the deadline or on cancellation. A late operation is cancelled
  /// and left to finish unheard, because a model call or an index in progress cannot be interrupted.
  private static func value<Value: Sendable>(
    until deadline: ContinuousClock.Instant, otherwise fallback: Value,
    _ operation: @escaping @Sendable () async -> Value
  ) async -> Value {
    let waiting = OSAllocatedUnfairLock<(continuation: CheckedContinuation<Value, Never>?, done: Bool)>(
      initialState: (nil, false))
    let tasks = OSAllocatedUnfairLock<[Task<Void, Never>]>(initialState: [])
    @Sendable func resume(_ value: Value) {
      let continuation = waiting.withLock { state in
        state.done = true
        defer { state.continuation = nil }
        return state.continuation
      }
      guard let continuation else { return }
      for task in tasks.withLock({ $0 }) { task.cancel() }
      continuation.resume(returning: value)
    }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Value, Never>) in
        let cancelled = waiting.withLock { state in
          if !state.done { state.continuation = continuation }
          return state.done
        }
        if cancelled {
          continuation.resume(returning: fallback)
          return
        }
        let timeout = Task.detached {
          try? await Task.sleep(until: deadline, clock: .continuous)
          resume(fallback)
        }
        let work = Task.detached(priority: .userInitiated) { resume(await operation()) }
        tasks.withLock { $0 = [timeout, work] }
      }
    } onCancel: {
      resume(fallback)
    }
  }

  static func filingNotes(_ candidates: [DictationRoutingCandidate]) -> [FilingNote] {
    candidates.filter { $0.destination.title.caseInsensitiveCompare("Inbox") != .orderedSame }.map {
      // Hashes only need to differ within one run, which is as long as the index lives.
      FilingNote(
        id: $0.destination.noteID.uuidString,
        revision: "\($0.destination.title.hashValue).\($0.semanticContext.hashValue)",
        title: $0.destination.title, body: $0.semanticContext
      )
    }
  }
}
