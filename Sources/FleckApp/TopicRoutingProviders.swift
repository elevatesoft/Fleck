import Foundation

struct CachedIndexTopicEvidence: TopicRoutingEvidenceProviding {
  private let index: CachedNoteRoutingIndex

  init(index: CachedNoteRoutingIndex = CachedNoteRoutingIndex()) {
    self.index = index
  }

  func evidence(
    for span: String,
    candidates: [DictationRoutingCandidate],
    limit: Int
  ) async -> [TopicRoutingEvidence] {
    await matches(for: span, candidates: candidates, limit: limit).map {
      TopicRoutingEvidence(
        noteID: $0.candidate.destination.noteID,
        contentRevision: $0.candidate.contentRevision,
        score: $0.score,
        exactTermMatches: $0.exactTermMatches,
        excerpt: $0.excerpt,
        competingNoteEvidence: $0.competingNoteEvidence,
        hasUnrepresentedTopicSwitch: $0.hasUnrepresentedTopicSwitch,
        coverage: $0.coverage
      )
    }
  }

  func matches(
    for span: String,
    candidates: [DictationRoutingCandidate],
    limit: Int
  ) async -> [CachedNoteRoutingMatch] {
    await index.retrieve(transcript: span, candidates: candidates, limit: limit)
  }
}

extension TopicAwareDictationRouter {
  init(
    gemmaGenerator: any GemmaRouteGenerating,
    index: CachedNoteRoutingIndex = CachedNoteRoutingIndex(),
    clock: CleanupClock = .live,
    budget: Duration = .seconds(3)
  ) {
    self.init(
      evidence: CachedIndexTopicEvidence(index: index),
      adjudicator: GemmaTopicRoutingAdjudicator(
        generator: gemmaGenerator,
        clock: clock,
        budget: budget
      )
    )
  }
}

struct GemmaTopicRoutingAdjudicator: TopicRoutingAdjudicating {
  private let generator: any GemmaRouteGenerating
  private let clock: CleanupClock
  private let budget: Duration

  init(
    generator: any GemmaRouteGenerating,
    clock: CleanupClock = .live,
    budget: Duration = .seconds(3)
  ) {
    self.generator = generator
    self.clock = clock
    self.budget = budget
  }

  func adjudicate(_ request: TopicRoutingAdjudicationRequest) async -> String? {
    guard !Task.isCancelled else { return nil }
    let session: any CleanupGenerationSession
    do {
      session = try generator.startRoute(
        baseline: request.transcript,
        plainPrompt: request.prompt,
        deadline: clock.now().advanced(by: budget),
        maximumOutputTokens: request.maximumOutputTokens
      )
    } catch {
      return nil
    }
    return await withTaskCancellationHandler {
      let output: String?
      do {
        output = try await session.result().cleaned
      } catch {
        output = nil
      }
      await session.acknowledgement()
      guard !Task.isCancelled else { return nil }
      return output
    } onCancel: {
      session.requestCancellation()
      session.forceTerminate()
    }
  }
}
