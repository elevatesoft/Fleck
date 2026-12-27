import Foundation
import FleckCore
import Testing

@testable import FleckApp

struct HybridTopicRoutingRetrieverTests {
  @Test func semanticExpansionFindsAParaphraseWithoutCreatingLexicalSupport() async throws {
    let target = note(1, "Utilities", body: "seal a leaky tap")
    let unrelated = note(2, "Ledger", body: "annual receipts")
    let retriever = HybridTopicRoutingRetriever(vectorLookup: { text in
      switch text {
      case "damp knob", "seal a leaky tap": [1, 0]
      default: [0.2, 1]
      }
    })

    let lexical = await retriever.rank(
      span: "damp knob", candidates: [target, unrelated], limit: 1, variant: .lexical
    )
    let hybrid = await retriever.rank(
      span: "damp knob", candidates: [unrelated, target], limit: 1, variant: .hybrid
    )

    #expect(lexical.candidates.isEmpty)
    let first = try #require(hybrid.candidates.first)
    #expect(first.noteID == target.destination.noteID)
    #expect(first.lexicalScore == 0)
    #expect(first.exactTermMatches == 0)
    #expect(first.cosineSimilarity == 1)
    #expect(first.anchors == .init())
    #expect(hybrid.searchedBeyondLexicalPool)
    #expect((hybrid.semanticMargin ?? 0) > 0)
    #expect((hybrid.rankingMargin ?? 0) > 0)
  }

  @Test func literalTitleHeadingIdentifierAndPinnedVocabularyAreSeparateFromNumericScores() async throws {
    let target = note(
      1, "Harbor Records", body: "Sable Finch is associated with OP-749.", heading: "Resource Handoff"
    )
    let other = note(2, "Harbor Records Archive", body: "Sable Finch OP-749X")
    let retriever = HybridTopicRoutingRetriever(vectorLookup: { _ in nil })
    let query = "Harbor Records: resource handoff details for Sable Finch OP-749"
    let lexical = await retriever.rank(span: query, candidates: [target, other], limit: 6, variant: .lexical)
    let hybrid = await retriever.rank(
      span: query,
      candidates: [target, other],
      limit: 6,
      variant: .hybrid,
      protectedForms: ["Sable Finch", "not spoken"]
    )

    let first = try #require(hybrid.candidates.first)
    #expect(first.noteID == target.destination.noteID)
    #expect(first.anchors.exactTitle)
    #expect(first.anchors.exactHeading)
    #expect(first.anchors.identifiers == ["OP-749"])
    #expect(first.anchors.vocabulary == ["Sable Finch"])
    #expect(first.cosineSimilarity == nil)
    let second = try #require(hybrid.candidates.dropFirst().first)
    #expect(!second.anchors.exactTitle)
    #expect(second.anchors.identifiers.isEmpty)
    #expect(second.anchors.vocabulary == ["Sable Finch"])
    for candidate in hybrid.candidates {
      let original = lexical.candidates.first { $0.noteID == candidate.noteID }
      #expect(candidate.lexicalScore == (original?.lexicalScore ?? 0))
      #expect(candidate.exactTermMatches == (original?.exactTermMatches ?? 0))
    }
  }

  @Test func punctuationFreeWordsDoNotManufactureAnExactIdentifierOrTitle() async throws {
    let target = note(1, "OP-749", body: "Queue item status.")
    let retriever = HybridTopicRoutingRetriever(vectorLookup: { _ in nil })

    let results = await retriever.rank(
      span: "OP 749 status", candidates: [target], limit: 6, variant: .hybrid
    )

    let row = try #require(results.candidates.first)
    #expect(!row.anchors.exactTitle)
    #expect(row.anchors.identifiers.isEmpty)
  }

  @Test func unavailableAndInvalidVectorsLeaveTheUnanchoredLexicalOrderingIntact() async {
    let candidates = [
      note(1, "Workshop", body: "We replaced the valve."),
      note(2, "Garden", body: "We checked the valve and hoses."),
    ]
    let retriever = HybridTopicRoutingRetriever(vectorLookup: { text in
      switch text {
      case "valve service": [1, 0]
      case "Workshop": [.infinity, 1]
      case "Garden": [1, 0, 0]
      default: nil
      }
    })
    let lexical = await retriever.rank(
      span: "valve service", candidates: candidates, limit: 6, variant: .lexical
    )
    let hybrid = await retriever.rank(
      span: "valve service", candidates: Array(candidates.reversed()), limit: 6, variant: .hybrid
    )

    #expect(!lexical.candidates.isEmpty)
    #expect(lexical.candidates.map(\.noteID) == hybrid.candidates.map(\.noteID))
    #expect(lexical.candidates.map(\.lexicalScore) == hybrid.candidates.map(\.lexicalScore))
    #expect(hybrid.candidates.allSatisfy { $0.cosineSimilarity == nil })
    #expect(hybrid.semanticMargin == nil)
  }

  @Test func largePoolsRerankOnlyExistingLexicalCandidates() async {
    let target = note(1, "Utilities", body: "seal a leaky tap")
    let lexicalHit = note(2, "Workshop", body: "damp knobs from storage")
    let others = (3...(HybridTopicRoutingRetriever.maximumPoolCount + 1)).map {
      note($0, "Ledger \($0)", body: "annual receipts")
    }
    let probe = VectorProbe { _ in [1, 0] }
    let retriever = HybridTopicRoutingRetriever(vectorLookup: { probe.vector($0) })

    let result = await retriever.rank(
      span: "damp knob",
      candidates: [target, lexicalHit] + others,
      limit: 100,
      variant: .hybrid
    )

    #expect(!result.searchedBeyondLexicalPool)
    #expect(result.candidates.contains { $0.noteID == lexicalHit.destination.noteID })
    #expect(!result.candidates.contains { $0.noteID == target.destination.noteID })
    #expect(!probe.calls.contains("seal a leaky tap"))
    #expect(result.candidates.count <= HybridTopicRoutingRetriever.maximumResultCount)
  }

  @Test func semanticTiesAreExplicitAndStableUnderInputPermutation() async {
    let first = note(1, "Utilities", body: "seal a leaky tap")
    let second = note(2, "Plumbing", body: "swap a washer")
    let retriever = HybridTopicRoutingRetriever(vectorLookup: { _ in [1, 0] })

    let forward = await retriever.rank(
      span: "damp knob", candidates: [first, second], limit: 1, variant: .hybrid
    )
    let reverse = await retriever.rank(
      span: "damp knob", candidates: [second, first], limit: 1, variant: .hybrid
    )

    #expect(forward == reverse)
    #expect(forward.candidates.map(\.noteID) == [first.destination.noteID])
    #expect(forward.semanticMargin == 0)
    #expect(forward.rankingMargin == 0)
  }

  @Test func vectorsAreReusedButInvalidatedOnRevisionChangeAndRemoval() async {
    let initial = note(1, "Utilities", body: "seal a leaky tap", revision: 1)
    let edited = note(1, "Utilities", body: "seal a leaky tap", revision: 2)
    let probe = VectorProbe { _ in [1, 0] }
    let retriever = HybridTopicRoutingRetriever(vectorLookup: { probe.vector($0) })
    func rank(_ candidates: [DictationRoutingCandidate]) async -> TopicRetrievalRanking {
      await retriever.rank(span: "damp knob", candidates: candidates, limit: 1, variant: .hybrid)
    }

    _ = await rank([initial])
    _ = await rank([initial])
    #expect(probe.calls.filter { $0 == "seal a leaky tap" }.count == 1)

    let latest = await rank([edited])
    #expect(latest.candidates.first?.contentRevision == 2)
    #expect(probe.calls.filter { $0 == "seal a leaky tap" }.count == 2)

    _ = await rank([])
    _ = await rank([edited])
    #expect(probe.calls.filter { $0 == "seal a leaky tap" }.count == 3)
    #expect(probe.calls.filter { $0 == "damp knob" }.count == 4)
  }

  @Test func expiredWorkReturnsTheLexicalRankingWithoutPartialSemanticBoosts() async {
    let clock = RetrievalClock()
    let probe = VectorProbe { _ in
      clock.expire()
      return [1, 0]
    }
    let retriever = HybridTopicRoutingRetriever(
      vectorLookup: { probe.vector($0) },
      now: { clock.now() }
    )
    let candidates = [note(1, "Workshop", body: "replace the valve")]
    let baseline = await retriever.rank(
      span: "valve service", candidates: candidates, limit: 6, variant: .lexical
    )

    let hybrid = await retriever.rank(
      span: "valve service", candidates: candidates, limit: 6, variant: .hybrid, deadline: clock.deadline
    )

    #expect(hybrid == baseline)
    #expect(probe.calls == ["valve service"])
  }

  private func note(
    _ ID: Int,
    _ title: String,
    body: String,
    heading: String? = nil,
    revision: UInt64 = 0
  ) -> DictationRoutingCandidate {
    .init(
      destination: .init(
        noteID: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", ID))!,
        title: title
      ),
      semanticContext: body,
      contentRevision: revision,
      headings: heading.map { [.init(id: $0, title: $0, level: 1, insertionUTF16Offset: 0)] } ?? []
    )
  }
}

private final class VectorProbe: @unchecked Sendable {
  private let lock = NSLock()
  private var storedCalls: [String] = []
  private let respond: @Sendable (String) -> [Double]?

  init(respond: @escaping @Sendable (String) -> [Double]?) {
    self.respond = respond
  }

  var calls: [String] { lock.withLock { storedCalls } }

  func vector(_ text: String) -> [Double]? {
    lock.withLock { storedCalls.append(text) }
    return respond(text)
  }
}

private final class RetrievalClock: @unchecked Sendable {
  private let lock = NSLock()
  private let start = ContinuousClock().now
  private var expired = false

  var deadline: ContinuousClock.Instant { start.advanced(by: .seconds(1)) }

  func now() -> ContinuousClock.Instant {
    lock.withLock { expired ? deadline : start }
  }

  func expire() {
    lock.withLock { expired = true }
  }
}
