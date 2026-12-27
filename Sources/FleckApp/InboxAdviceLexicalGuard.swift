import Foundation

actor InboxAdviceLexicalGuard {
  enum Verdict: Sendable {
    case explicitIntent
    case insufficientSupport
    case competingNote
    case multipleTopics
    case supported
  }

  private let index = CachedNoteRoutingIndex()

  func evaluate(
    noteID: UUID,
    spoken: String,
    transcript: String,
    candidates: [DictationRoutingCandidate]
  ) async -> Verdict {
    guard candidates.count <= CachedNoteRoutingIndex.maximumNoteCount else {
      return .insufficientSupport
    }
    guard let spokenChunks = DictationFilingPlan.hostChunks(in: spoken),
      let chunks = DictationFilingPlan.hostChunks(in: transcript)
    else { return .multipleTopics }

    let spokenIntent = SpokenTopicRouting(spoken, candidates: candidates)
    guard case .absent = spokenIntent.parse(hostChunks: spokenChunks),
      spokenIntent.titleFramedDestination() == nil,
      case .none = TopicCorrectionDetector.directive(in: spoken, candidates: candidates, inboxID: nil)
    else { return .explicitIntent }
    if spoken != transcript {
      let cookedIntent = SpokenTopicRouting(transcript, candidates: candidates)
      guard case .absent = cookedIntent.parse(hostChunks: chunks),
        cookedIntent.titleFramedDestination() == nil,
        case .none = TopicCorrectionDetector.directive(in: transcript, candidates: candidates, inboxID: nil)
      else { return .explicitIntent }
    }

    let spans = TopicSegmenter.spans(chunks: spokenChunks, maximumSpans: 2)
    guard chunks.count == 1, spans.count == 1, let span = spans.first,
      span.evidenceText == span.text, span.correction == .none
    else { return .multipleTopics }

    let matches = await index.retrieve(transcript: spoken, candidates: candidates, limit: 2)
    guard let top = matches.first, top.candidate.destination.noteID == noteID,
      top.exactTermMatches >= CompetingNoteRoutingEvidence.minimumExactTerms
    else { return .insufficientSupport }
    guard !top.hasUnrepresentedTopicSwitch else { return .multipleTopics }
    if top.coverage?.hasUnsupportedContent != false,
      TopicSegmenter.additionalClause(in: spoken) != nil
    {
      return .multipleTopics
    }
    let title = Self.normalizedTitle(top.candidate.destination.title)
    guard !title.isEmpty, candidates.filter({ Self.normalizedTitle($0.destination.title) == title }).count == 1
    else { return .competingNote }
    if let runnerUp = matches.dropFirst().first,
      top.score * 4 < runnerUp.score * 5 || top.exactTermMatches < runnerUp.exactTermMatches
    {
      return .competingNote
    }
    if let peer = top.competingNoteEvidence,
      !peer.exactTitleQualifier,
      peer.exclusiveBodyTermCount < CompetingNoteRoutingEvidence.minimumExactTerms
    {
      return .competingNote
    }
    return .supported
  }

  private static func normalizedTitle(_ text: String) -> String {
    TopicSegmenter.words(in: text).map(\.lowered).joined(separator: " ")
  }
}
