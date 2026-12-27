import Foundation
import NaturalLanguage

enum TopicRetrievalVariant: Sendable {
  case lexical
  case hybrid
}

struct TopicRetrievalAnchors: Equatable, Sendable {
  var exactTitle = false
  var exactHeading = false
  var identifiers: [String] = []
  var vocabulary: [String] = []

  fileprivate var priority: Int {
    if exactTitle { return 3 }
    if !identifiers.isEmpty { return 2 }
    return exactHeading || !vocabulary.isEmpty ? 1 : 0
  }
}

struct TopicRetrievalCandidate: Equatable, Sendable {
  let noteID: UUID
  let contentRevision: UInt64
  let excerpt: String
  let lexicalScore: Int
  let exactTermMatches: Int
  let anchors: TopicRetrievalAnchors
  let cosineSimilarity: Double?
  let rankScore: Double
}

struct TopicRetrievalRanking: Equatable, Sendable {
  let candidates: [TopicRetrievalCandidate]
  let lexicalMargin: Int?
  let semanticMargin: Double?
  let rankingMargin: Double?
  let searchedBeyondLexicalPool: Bool
}

actor HybridTopicRoutingRetriever {
  typealias VectorLookup = @Sendable (String) -> [Double]?

  static let live = HybridTopicRoutingRetriever()
  static let maximumPoolCount = 12
  static let maximumResultCount = 6
  static let maximumCachedNotes = 32
  private static let maximumVectorDimensions = 2_048
  private static let maximumQueryBytes = 768
  private static let maximumFragmentBytes = 384
  private static let lexicalScoreHalfSupport = 256.0
  private static let tokenConnectors = "-_/.:#@+"

  private struct NoteSample: Equatable {
    let revision: UInt64
    let fragments: [String]
  }

  private struct CachedSample {
    let sample: NoteSample
    let vectors: [[Double]?]
  }

  private struct PreparedNote {
    let candidate: DictationRoutingCandidate
    let lexical: CachedNoteRoutingMatch?
    let sample: NoteSample
    let anchors: TopicRetrievalAnchors
    let defaultExcerpt: String
  }

  private let lexical: CachedIndexTopicEvidence
  private let vectorLookup: VectorLookup?
  private let now: @Sendable () -> ContinuousClock.Instant
  private var appleEmbedding: NLEmbedding?
  private var checkedAppleEmbedding = false
  private var cache: [UUID: CachedSample] = [:]
  private var recency: [UUID] = []

  init(
    index: CachedNoteRoutingIndex = CachedNoteRoutingIndex(),
    vectorLookup: VectorLookup? = nil,
    now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock().now }
  ) {
    lexical = CachedIndexTopicEvidence(index: index)
    self.vectorLookup = vectorLookup
    self.now = now
  }

  func rank(
    span: String,
    candidates: [DictationRoutingCandidate],
    limit: Int,
    variant: TopicRetrievalVariant,
    protectedForms: [String] = [],
    deadline: ContinuousClock.Instant? = nil
  ) async -> TopicRetrievalRanking {
    let limit = min(limit, Self.maximumResultCount)
    let empty = TopicRetrievalRanking(
      candidates: [], lexicalMargin: nil, semanticMargin: nil,
      rankingMargin: nil, searchedBeyondLexicalPool: false
    )
    guard limit > 0, canContinue(before: deadline),
          !span.isEmpty, span.utf8.prefix(Self.maximumQueryBytes + 1).count <= Self.maximumQueryBytes else {
      return empty
    }
    var byID: [UUID: DictationRoutingCandidate] = [:]
    for candidate in candidates {
      guard byID.updateValue(candidate, forKey: candidate.destination.noteID) == nil else {
        return empty
      }
    }
    let matches = await lexical.matches(for: span, candidates: candidates, limit: Self.maximumPoolCount)
    guard !Task.isCancelled else { return empty }
    let lexicalRows = matches.map(Self.lexicalRow)
    let lexicalMargin = matches.count >= 2 ? matches[0].score - matches[1].score : nil
    let lexicalRanking = Self.ranking(
      lexicalRows, limit: limit, lexicalMargin: lexicalMargin, semanticScores: [], expanded: false
    )
    guard case .hybrid = variant, canContinue(before: deadline) else { return lexicalRanking }

    pruneCache(using: byID)
    let queryTokens = Self.phraseTokens(span)
    guard !queryTokens.isEmpty else { return lexicalRanking }
    let queryIdentifiers = Self.identifiers(in: span)
    let vocabulary = Array(Set(protectedForms.prefix(16).filter {
      !$0.isEmpty && $0.utf8.prefix(129).count <= 128 && Self.containsPhrase($0, in: queryTokens)
    })).sorted()
    let eligibleExpansion = candidates.count <= Self.maximumPoolCount
    let pool = eligibleExpansion
      ? candidates.sorted { $0.destination.noteID.uuidString < $1.destination.noteID.uuidString }
      : matches.map(\.candidate)
    guard !pool.isEmpty else { return lexicalRanking }
    let lexicalByID = Dictionary(uniqueKeysWithValues: matches.map {
      ($0.candidate.destination.noteID, $0)
    })
    let prepared = pool.map {
      Self.prepare(
        $0,
        lexical: lexicalByID[$0.destination.noteID],
        queryTokens: queryTokens,
        queryIdentifiers: queryIdentifiers,
        vocabulary: vocabulary
      )
    }
    guard canContinue(before: deadline) else { return Task.isCancelled ? empty : lexicalRanking }

    let appleMightBeAvailable = !checkedAppleEmbedding || appleEmbedding != nil
    let canEmbed = vectorLookup != nil
      || (appleMightBeAvailable && NLLanguageRecognizer.dominantLanguage(for: span) == .english)
    let queryVector = canEmbed ? normalizedVector(for: span) : nil
    var semanticScores: [Double] = []
    var rows: [TopicRetrievalCandidate] = []
    for note in prepared {
      guard canContinue(before: deadline) else { return Task.isCancelled ? empty : lexicalRanking }
      let result: (cosine: Double, fragment: String)?
      if let queryVector {
        guard let vectors = vectors(for: note, deadline: deadline) else {
          return Task.isCancelled ? empty : lexicalRanking
        }
        result = zip(vectors, note.sample.fragments).compactMap { vector, fragment -> (cosine: Double, fragment: String)? in
          guard let vector, vector.count == queryVector.count else { return nil }
          let cosine = zip(queryVector, vector).reduce(0.0) { $0 + $1.0 * $1.1 }
          return (cosine: max(-1, min(1, cosine)), fragment: fragment)
        }.max { $0.cosine < $1.cosine }
      } else {
        result = nil
      }
      if let result { semanticScores.append(result.cosine) }

      let lexicalScore = note.lexical?.score ?? 0
      guard lexicalScore > 0 || note.anchors.priority > 0 || (result?.cosine ?? 0) > 0 else { continue }
      let lexicalSupport = Double(lexicalScore) / (Double(lexicalScore) + Self.lexicalScoreHalfSupport)
      let semanticSupport = max(0, result?.cosine ?? 0)
      rows.append(TopicRetrievalCandidate(
        noteID: note.candidate.destination.noteID,
        contentRevision: note.candidate.contentRevision,
        excerpt: note.lexical?.excerpt.nonempty ?? result?.fragment ?? note.defaultExcerpt,
        lexicalScore: lexicalScore,
        exactTermMatches: note.lexical?.exactTermMatches ?? 0,
        anchors: note.anchors,
        cosineSimilarity: result?.cosine,
        rankScore: Double(note.anchors.priority) * 3 + lexicalSupport + semanticSupport
      ))
    }
    guard canContinue(before: deadline) else { return Task.isCancelled ? empty : lexicalRanking }
    let lexicalPosition = Dictionary(uniqueKeysWithValues: matches.enumerated().map {
      ($0.element.candidate.destination.noteID, $0.offset)
    })
    rows.sort {
      if $0.rankScore != $1.rankScore { return $0.rankScore > $1.rankScore }
      let firstPosition = lexicalPosition[$0.noteID] ?? Int.max
      let secondPosition = lexicalPosition[$1.noteID] ?? Int.max
      if firstPosition != secondPosition { return firstPosition < secondPosition }
      return $0.noteID.uuidString < $1.noteID.uuidString
    }
    return Self.ranking(
      rows,
      limit: limit,
      lexicalMargin: lexicalMargin,
      semanticScores: semanticScores,
      expanded: eligibleExpansion && pool.count > matches.count
    )
  }

  private static func lexicalRow(_ match: CachedNoteRoutingMatch) -> TopicRetrievalCandidate {
    TopicRetrievalCandidate(
      noteID: match.candidate.destination.noteID,
      contentRevision: match.candidate.contentRevision,
      excerpt: match.excerpt,
      lexicalScore: match.score,
      exactTermMatches: match.exactTermMatches,
      anchors: .init(),
      cosineSimilarity: nil,
      rankScore: Double(match.score)
    )
  }

  private static func ranking(
    _ rows: [TopicRetrievalCandidate],
    limit: Int,
    lexicalMargin: Int?,
    semanticScores: [Double],
    expanded: Bool
  ) -> TopicRetrievalRanking {
    let cosineScores = semanticScores.sorted(by: >)
    return TopicRetrievalRanking(
      candidates: Array(rows.prefix(limit)),
      lexicalMargin: lexicalMargin,
      semanticMargin: cosineScores.count >= 2 ? cosineScores[0] - cosineScores[1] : nil,
      rankingMargin: rows.count >= 2 ? rows[0].rankScore - rows[1].rankScore : nil,
      searchedBeyondLexicalPool: expanded
    )
  }

  private func canContinue(before deadline: ContinuousClock.Instant?) -> Bool {
    !Task.isCancelled && (deadline.map { now() < $0 } ?? true)
  }

  private func pruneCache(using candidates: [UUID: DictationRoutingCandidate]) {
    for id in recency where cache[id]?.sample.revision != candidates[id]?.contentRevision {
      cache[id] = nil
    }
    recency.removeAll { cache[$0] == nil }
  }

  private func vectors(
    for note: PreparedNote,
    deadline: ContinuousClock.Instant?
  ) -> [[Double]?]? {
    let id = note.candidate.destination.noteID
    let vectors: [[Double]?]
    if let current = cache[id], current.sample == note.sample {
      vectors = current.vectors
    } else {
      var computed: [[Double]?] = []
      for fragment in note.sample.fragments {
        guard canContinue(before: deadline) else { return nil }
        computed.append(normalizedVector(for: fragment))
      }
      guard canContinue(before: deadline) else { return nil }
      vectors = computed
      cache[id] = CachedSample(sample: note.sample, vectors: vectors)
    }
    recency.removeAll { $0 == id }
    recency.append(id)
    if recency.count > Self.maximumCachedNotes {
      cache.removeValue(forKey: recency.removeFirst())
    }
    return vectors
  }

  private func normalizedVector(for text: String) -> [Double]? {
    let input: [Double]?
    if let vectorLookup {
      input = vectorLookup(text)
    } else {
      if !checkedAppleEmbedding {
        checkedAppleEmbedding = true
        appleEmbedding = NLEmbedding.sentenceEmbedding(for: .english)
      }
      input = appleEmbedding?.vector(for: text)
    }
    guard let input, !input.isEmpty, input.count <= Self.maximumVectorDimensions else { return nil }
    let magnitude = sqrt(input.reduce(0) { $0 + $1 * $1 })
    guard magnitude.isFinite, magnitude > 0 else { return nil }
    return input.map { $0 / magnitude }
  }

  private static func prepare(
    _ candidate: DictationRoutingCandidate,
    lexical: CachedNoteRoutingMatch?,
    queryTokens: [String],
    queryIdentifiers: Set<String>,
    vocabulary: [String]
  ) -> PreparedNote {
    let title = candidate.destination.title
    let titleSample = bounded(title, bytes: maximumFragmentBytes)
    let headings = candidate.headings.prefix(4).compactMap {
      bounded($0.title, bytes: 96).nonempty
    }
    let hierarchy = bounded(([titleSample] + headings).joined(separator: "\n"), bytes: maximumFragmentBytes)
    let body = bounded(candidate.semanticContext, bytes: 2 * maximumFragmentBytes)
    let firstPassage = bounded(body, bytes: maximumFragmentBytes)
    let secondPassage = bounded(
      String(body.dropFirst(firstPassage.count)).trimmingCharacters(in: .whitespacesAndNewlines),
      bytes: maximumFragmentBytes
    )
    let lexicalPassage = bounded(lexical?.excerpt ?? "", bytes: maximumFragmentBytes)
    let samples = [hierarchy, firstPassage, lexicalPassage.nonempty ?? secondPassage]
    var seen = Set<String>()
    let fragments = samples.compactMap { $0.nonempty }.filter { seen.insert($0).inserted }
    let textEvidence = [titleSample, firstPassage, secondPassage, lexicalPassage] + headings
    let noteIDs = textEvidence.reduce(into: Set<String>()) { $0.formUnion(identifiers(in: $1)) }
    let noteTokens = textEvidence.map(phraseTokens)
    let anchors = TopicRetrievalAnchors(
      exactTitle: title.utf8.prefix(maximumFragmentBytes + 1).count <= maximumFragmentBytes
        && containsPhrase(title, in: queryTokens),
      exactHeading: candidate.headings.prefix(4).contains {
        $0.title.utf8.prefix(97).count <= 96 && containsPhrase($0.title, in: queryTokens)
      },
      identifiers: queryIdentifiers.intersection(noteIDs).sorted(),
      vocabulary: vocabulary.filter { form in noteTokens.contains { containsPhrase(form, in: $0) } }
    )
    return PreparedNote(
      candidate: candidate,
      lexical: lexical,
      sample: NoteSample(revision: candidate.contentRevision, fragments: fragments),
      anchors: anchors,
      defaultExcerpt: firstPassage.nonempty ?? hierarchy
    )
  }

  private static func bounded(_ input: String, bytes: Int) -> String {
    let prefix = input.utf8.prefix(bytes + 1)
    if prefix.count <= bytes { return input }
    let partial = String(decoding: prefix.prefix(bytes), as: UTF8.self)
    guard let boundary = partial.lastIndex(where: \.isWhitespace) else { return "" }
    return String(partial[..<boundary])
  }

  private static func phraseTokens(_ input: String) -> [String] {
    literalTokens(input.lowercased())
  }

  private static func containsPhrase(_ phrase: String, in text: [String]) -> Bool {
    let tokens = phraseTokens(phrase)
    guard !tokens.isEmpty, tokens.count <= text.count else { return false }
    return (0...(text.count - tokens.count)).contains {
      text[$0..<($0 + tokens.count)].elementsEqual(tokens)
    }
  }

  private static func identifiers(in input: String) -> Set<String> {
    Set(literalTokens(input).filter { token in
      token.contains(where: \.isLetter)
        && token.contains(where: { $0.isNumber || tokenConnectors.contains($0) })
    })
  }

  private static func literalTokens(_ input: String) -> [String] {
    input.split {
      !$0.isLetter && !$0.isNumber && !tokenConnectors.contains($0)
    }.compactMap { token in
      let core = token.reversed().drop(while: { ".:".contains($0) }).reversed()
      return core.contains(where: { $0.isLetter || $0.isNumber }) ? String(core) : nil
    }
  }
}

private extension String {
  var nonempty: String? { isEmpty ? nil : self }
}
