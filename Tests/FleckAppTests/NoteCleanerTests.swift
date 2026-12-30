import Foundation
import Testing

@testable import FleckApp

@Suite struct NoteCleanerTests {
  private final class FakeSession: CleanupGenerationSession, @unchecked Sendable {
    private let text: String?
    private let delay: Duration
    private let lock = NSLock()
    private var cancelled = false

    init(text: String?, delay: Duration = .zero) {
      self.text = text
      self.delay = delay
    }

    func result() async throws -> GeneratedCleanupCandidate {
      let end = ContinuousClock.now.advanced(by: delay)
      while ContinuousClock.now < end {
        if lock.withLock({ cancelled }) { throw CancellationError() }
        try await Task.sleep(for: .milliseconds(5))
      }
      guard let text else { throw CleanupGenerationError.generationFailed }
      return GeneratedCleanupCandidate(cleaned: text)
    }

    func acknowledgement() async {}
    func requestCancellation() { lock.withLock { cancelled = true } }
    func forceTerminate() {}
  }

  private struct ThrowingGenerator: GemmaRouteGenerating {
    func startRoute(
      baseline: String,
      plainPrompt: String,
      deadline: ContinuousClock.Instant,
      maximumOutputTokens: Int
    ) throws -> any CleanupGenerationSession {
      throw CleanupGenerationError.generationFailed
    }
  }

  private final class BlockingSession: CleanupGenerationSession, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<GeneratedCleanupCandidate, Error>?
    private var cancelRequested = false

    var requestedCancellation: Bool { lock.withLock { cancelRequested } }

    func result() async throws -> GeneratedCleanupCandidate {
      try await withCheckedThrowingContinuation { continuation in
        lock.withLock { self.continuation = continuation }
      }
    }

    func acknowledgement() async {}

    func requestCancellation() {
      let pending = lock.withLock { () -> CheckedContinuation<GeneratedCleanupCandidate, Error>? in
        cancelRequested = true
        defer { continuation = nil }
        return continuation
      }
      pending?.resume(throwing: CancellationError())
    }

    func forceTerminate() {}
  }

  private struct BlockingGenerator: GemmaRouteGenerating {
    let session: BlockingSession
    func startRoute(
      baseline: String,
      plainPrompt: String,
      deadline: ContinuousClock.Instant,
      maximumOutputTokens: Int
    ) throws -> any CleanupGenerationSession { session }
  }

  private struct FakeGenerator: GemmaRouteGenerating {
    let text: String?
    var delay: Duration = .zero
    let prompts: PromptLog

    func startRoute(
      baseline: String,
      plainPrompt: String,
      deadline: ContinuousClock.Instant,
      maximumOutputTokens: Int
    ) throws -> any CleanupGenerationSession {
      prompts.append(plainPrompt)
      return FakeSession(text: text, delay: delay)
    }
  }

  private final class PromptLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ value: String) { lock.withLock { values.append(value) } }
    var all: [String] { lock.withLock { values } }
  }

  private let raw = "so um I need to like call Priya tomorrow about the the invoice and uh yeah that's basically it"

  private func cleaner(
    text: String?,
    delay: Duration = .zero,
    readiness: CleanupModelReadiness = .ready,
    startsColdHelper: Bool = false,
    log: PromptLog = PromptLog()
  ) -> NoteCleaner {
    NoteCleaner(
      generator: FakeGenerator(text: text, delay: delay, prompts: log),
      readiness: { readiness },
      startsColdHelper: startsColdHelper
    )
  }

  @Test func acceptsAFaithfulRewrite() async throws {
    let decision = try await cleaner(text: "Call Priya tomorrow about the invoice.")
      .clean(NoteCleanupRequest(rawText: raw, protectedForms: []))
    #expect(decision == .accepted("Call Priya tomorrow about the invoice."))
  }

  @Test func theDestinationTitleReachesThePromptAndLetsTheCueBeDropped() async throws {
    let log = PromptLog()
    let text = "For Orchard I want to start working upon a more compact seed cabinet."
    let decision = try await cleaner(text: "Start working on a more compact seed cabinet.", log: log)
      .clean(NoteCleanupRequest(rawText: text, protectedForms: [], destinationTitle: "Orchard"))
    #expect(decision == .accepted("Start working on a more compact seed cabinet."))
    let prompt = try #require(log.all.first)
    #expect(prompt.contains("This note is titled \"Orchard\"."))
    let without = try await cleaner(text: "Start working on a more compact seed cabinet.")
      .clean(NoteCleanupRequest(rawText: text, protectedForms: []))
    #expect(without == .rejected)
  }

  @Test func theDestinationRuleIsLeftOutWithoutATitleAndSanitizesOne() throws {
    let plain = try #require(NoteCleaner.prompt(passage: "x", protectedForms: []))
    #expect(!plain.contains("This note is titled"))
    let tricky = try #require(NoteCleaner.prompt(passage: "x", protectedForms: [], destinationTitle: "Evil\"\nTitle"))
    #expect(tricky.contains("This note is titled \"EvilTitle\"."))
    let tooLong = try #require(NoteCleaner.prompt(passage: "x", protectedForms: [], destinationTitle: String(repeating: "a", count: 41)))
    #expect(!tooLong.contains("This note is titled"))
  }

  @Test func theAppCompositionVerifiesStrictlyWithExactContent() {
    #expect(NoteCleaner.safestVerifier.strict)
    #expect(NoteCleaner.safestVerifier.exactContent)
  }

  @Test func rejectsADroppedDate() async throws {
    let decision = try await cleaner(text: "Call Priya about the invoice.")
      .clean(NoteCleanupRequest(rawText: raw, protectedForms: []))
    #expect(decision == .rejected)
  }

  @Test func aFailedGenerationIsRejected() async throws {
    let decision = try await cleaner(text: nil)
      .clean(NoteCleanupRequest(rawText: raw, protectedForms: []))
    #expect(decision == .rejected)
  }

  @Test func aColdHelperIsReportedUnlessStartingColdIsAllowed() async throws {
    let request = NoteCleanupRequest(rawText: raw, protectedForms: [])
    #expect(try await cleaner(text: "x", readiness: .cold).clean(request) == .helperCold)
    #expect(try await cleaner(text: "x", readiness: .unavailable, startsColdHelper: true).clean(request) == .helperCold)
    #expect(
      try await cleaner(text: "Call Priya tomorrow about the invoice.", readiness: .cold, startsColdHelper: true)
        .clean(request) == .accepted("Call Priya tomorrow about the invoice.")
    )
  }

  @Test func anOverlongSegmentIsLeftRaw() async throws {
    let long = Array(repeating: "word", count: 200).joined(separator: " ")
    let decision = try await cleaner(text: "x").clean(NoteCleanupRequest(rawText: long, protectedForms: []))
    #expect(decision == .rejected)
  }

  @Test func cancellationInFlightThrowsPromptly() async throws {
    let subject = cleaner(text: "Call Priya tomorrow about the invoice.", delay: .seconds(30))
    let started = ContinuousClock.now
    let task = Task { try await subject.clean(NoteCleanupRequest(rawText: raw, protectedForms: [])) }
    try await Task.sleep(for: .milliseconds(100))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(started.duration(to: .now) < .seconds(2))
  }

  @Test func aThrowingStartIsRejected() async throws {
    let subject = NoteCleaner(generator: ThrowingGenerator(), readiness: { .ready })
    #expect(try await subject.clean(NoteCleanupRequest(rawText: raw, protectedForms: [])) == .rejected)
  }

  @Test func cancellationReachesTheSessionMidFlight() async throws {
    let session = BlockingSession()
    let subject = NoteCleaner(generator: BlockingGenerator(session: session), readiness: { .ready })
    let task = Task { try await subject.clean(NoteCleanupRequest(rawText: raw, protectedForms: [])) }
    try await Task.sleep(for: .milliseconds(100))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(session.requestedCancellation)
  }

  @Test func theQuotedPassageIsEscapedAndVocabularyIsHinted() async throws {
    let log = PromptLog()
    _ = try await cleaner(text: "x", log: log).clean(
      NoteCleanupRequest(rawText: "say \"hi\"\nnow", protectedForms: ["Fleck", "bad\"form"])
    )
    let prompt = try #require(log.all.first)
    #expect(prompt.contains("Passage: \"say \\\"hi\\\"\\nnow\""))
    #expect(prompt.contains("Keep these spellings exactly: Fleck, badform."))
  }
}
