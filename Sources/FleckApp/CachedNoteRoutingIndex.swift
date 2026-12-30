import Foundation
import NaturalLanguage

struct CompetingNoteRoutingEvidence: Equatable, Sendable {
  static let minimumExactTerms = 2

  let exactTitleQualifier: Bool
  let exclusiveBodyTermCount: Int
}

struct CachedNoteRoutingMatch: Equatable, Sendable {
  let candidate: DictationRoutingCandidate
  let excerpt: String
  let score: Int
  let exactTermMatches: Int
  var competingNoteEvidence: CompetingNoteRoutingEvidence? = nil
  var hasUnrepresentedTopicSwitch = false
  var coverage: TopicLexicalCoverage?
}

struct TopicLexicalCoverage: Equatable, Sendable {
  let hasUnsupportedContent: Bool
  let proposal: TopicBoundaryProposal?
}

struct CachedNoteRoutingResourceUsage: Equatable, Sendable {
  let noteCount: Int
  let passageCount: Int
  let excerptUTF8Count: Int
  let exactPostingCount: Int
  let trigramPostingCount: Int
  let completenessScanUTF8Count: Int
}

actor CachedNoteRoutingIndex {
  static let maximumNoteCount = 256
  static let maximumPassagesPerNote = 8
  static let maximumPassageCount = maximumNoteCount * maximumPassagesPerNote
  static let maximumExcerptUTF8Count = maximumPassageCount * maximumExcerptUTF8PerPassage
  static let maximumExactPostingCount =
    maximumNoteCount * maximumTitleTermCount
      + maximumPassageCount * maximumPassageTermCount
  static let maximumTrigramPostingCount =
    maximumNoteCount * maximumTitleTrigramCount
      + maximumPassageCount * maximumPassageTrigramCount
  static let maximumCompletenessScanUTF8PerCandidate = 32 * 1_024
  static let maximumCompletenessScanUTF8Count = 128 * 1_024

  private static let maximumExcerptUTF8PerPassage = 2_048
  private static let maximumTitleUTF8Count = 2_048
  private static let maximumTitleTermCount = 32
  private static let maximumPassageTermCount = 96
  private static let maximumTitleTrigramCount = 256
  private static let maximumPassageTrigramCount = 512

  private struct PassageID: Hashable {
    let noteID: UUID
    let ordinal: Int
  }

  private struct Passage {
    let excerpt: String
    let terms: Set<String>
    let trigrams: Set<String>
  }

  private struct Note {
    let noteID: UUID
    let destinationTitle: String
    let destinationTitleWasTruncated: Bool
    let contentRevision: UInt64
    let titleTerms: Set<String>
    let titleTrigrams: Set<String>
    let passageIDs: [PassageID]
    let requiresCompletenessGuard: Bool
  }

  private struct ScoredPassage {
    let match: CachedNoteRoutingMatch
    let ordinal: Int
    let exactTerms: Set<String>
  }

  private struct QueryTerm {
    let term: String
    let word: String
    let start: Int
    let end: Int
    let followsConjunction: Bool
    let startsAction: Bool
    let startsDetail: Bool
  }

  private struct BoundedFeatureSet {
    let values: Set<String>
    let wasTruncated: Bool
  }

  private enum CompletenessScanResult: Equatable {
    case noEvidence
    case evidence
    case exhausted
  }

  private var notes: [UUID: Note] = [:]
  private var passages: [PassageID: Passage] = [:]
  private var exactPostings: [String: Set<PassageID>] = [:]
  private var trigramPostings: [String: Set<PassageID>] = [:]
  private var lastCompletenessScanUTF8Count = 0
  private let language = NLLanguageRecognizer()
  private let lexicalTagger = NLTagger(tagSchemes: [.lexicalClass])

  func retrieve(
    transcript: String,
    candidates: [DictationRoutingCandidate],
    limit: Int = 6
  ) -> [CachedNoteRoutingMatch] {
    lastCompletenessScanUTF8Count = 0
    guard !Task.isCancelled, limit > 0 else { return [] }
    let lexemes = CleanupLexeme.scan(transcript)
    let querySequence = Self.meaningfulTermSequence(in: lexemes)
    let hasUnindexedPayload = lexemes.contains { $0.isLexical && $0.kind != .word && $0.kind != .number }
    let queryTerms = Set(querySequence.map(\.term))
    guard !queryTerms.isEmpty else { return [] }

    let candidateIDs = candidates.map(\.destination.noteID)
    guard Set(candidateIDs).count == candidates.count else { return [] }
    let boundedCandidates = candidates
      .sorted { $0.destination.noteID.uuidString < $1.destination.noteID.uuidString }
      .prefix(Self.maximumNoteCount)
    let candidatesByID = Dictionary(uniqueKeysWithValues: boundedCandidates.map {
      ($0.destination.noteID, $0)
    })

    guard synchronize(Array(boundedCandidates)), !Task.isCancelled else { return [] }

    let queryTrigrams = Self.trigrams(for: queryTerms)
    var matchingPassages = Set<PassageID>()
    for term in queryTerms {
      matchingPassages.formUnion(exactPostings[term] ?? [])
    }
    for trigram in queryTrigrams {
      matchingPassages.formUnion(trigramPostings[trigram] ?? [])
    }
    guard !matchingPassages.isEmpty else { return [] }

    var bestByNote: [UUID: ScoredPassage] = [:]
    for passageID in matchingPassages {
      guard !Task.isCancelled else { return [] }
      guard let candidate = candidatesByID[passageID.noteID],
            let note = notes[passageID.noteID],
            let passage = passages[passageID] else {
        continue
      }
      let titleExact = queryTerms.intersection(note.titleTerms)
      let bodyExact = queryTerms.intersection(passage.terms).subtracting(titleExact)
      let exactTerms = titleExact.union(bodyExact)
      var score = 0
      for term in titleExact {
        score += 120 * rarity(of: term, in: exactPostings)
      }
      for term in bodyExact {
        score += 80 * rarity(of: term, in: exactPostings)
      }
      for trigram in queryTrigrams.intersection(note.titleTrigrams.union(passage.trigrams)) {
        score += rarity(of: trigram, in: trigramPostings)
      }
      guard score > 0 else { continue }

      let scored = ScoredPassage(
        match: CachedNoteRoutingMatch(
          candidate: candidate,
          excerpt: passage.excerpt,
          score: score,
          exactTermMatches: exactTerms.count
        ),
        ordinal: passageID.ordinal,
        exactTerms: exactTerms
      )
      if let current = bestByNote[passageID.noteID] {
        if Self.precedes(scored, current) { bestByNote[passageID.noteID] = scored }
      } else {
        bestByNote[passageID.noteID] = scored
      }
    }

    guard !Task.isCancelled else { return [] }
    guard !bestByNote.isEmpty else { return [] }
    var remainingCompletenessScanUTF8Count = Self.maximumCompletenessScanUTF8Count
    for candidate in candidates {
      guard !Task.isCancelled else { return [] }
      if let note = notes[candidate.destination.noteID], !note.requiresCompletenessGuard {
        continue
      }
      let scanResult = scanForUnindexedQueryEvidence(
        in: candidate,
        queryTerms: queryTerms,
        queryTrigrams: queryTrigrams,
        remainingGlobalUTF8Count: &remainingCompletenessScanUTF8Count
      )
      if scanResult != .noEvidence {
        return []
      }
    }
    guard !Task.isCancelled else { return [] }
    let topicSwitch = unrepresentedTopicSwitch(
      querySequence: querySequence, bestByNote: bestByNote, transcript: transcript
    )
    let words = TopicSegmenter.words(in: transcript)
    let tags = hasUnindexedPayload ? nil : englishTags(in: transcript, words: words)
    return bestByNote.values
      .sorted { lhs, rhs in
        if lhs.match.score != rhs.match.score { return lhs.match.score > rhs.match.score }
        if lhs.match.exactTermMatches != rhs.match.exactTermMatches {
          return lhs.match.exactTermMatches > rhs.match.exactTermMatches
        }
        let lhsTitle = Self.normalizedWhitespace(lhs.match.candidate.destination.title).lowercased()
        let rhsTitle = Self.normalizedWhitespace(rhs.match.candidate.destination.title).lowercased()
        if lhsTitle != rhsTitle { return lhsTitle < rhsTitle }
        return lhs.match.candidate.destination.noteID.uuidString.lowercased()
          < rhs.match.candidate.destination.noteID.uuidString.lowercased()
      }
      .prefix(limit)
      .map { result in
        var match = result.match
        let noteID = match.candidate.destination.noteID
        if let note = notes[noteID],
          let passage = passages[PassageID(noteID: noteID, ordinal: result.ordinal)]
        {
          match.competingNoteEvidence = competingNoteEvidence(
            for: note, passage: passage, exactTerms: result.exactTerms,
            queryTerms: queryTerms, bestByNote: bestByNote
          )
        }
        match.hasUnrepresentedTopicSwitch = topicSwitch.detected
        let covered = tags.map {
          hasContentAuthority(querySequence, tags: $0, result: result, words: words, transcript: transcript)
        } ?? false
        match.coverage = TopicLexicalCoverage(
          hasUnsupportedContent: !covered,
          proposal: topicSwitch.proposal
        )
        return match
      }
  }

  private func competingNoteEvidence(
    for note: Note, passage: Passage, exactTerms: Set<String>,
    queryTerms: Set<String>, bestByNote: [UUID: ScoredPassage]
  ) -> CompetingNoteRoutingEvidence? {
    let matchedTitleTerms = note.titleTerms.intersection(queryTerms)
    let peers = notes.values.filter {
      guard $0.noteID != note.noteID else { return false }
      if !$0.titleTerms.isDisjoint(with: matchedTitleTerms) { return true }
      guard let alternative = bestByNote[$0.noteID] else { return false }
      return exactTerms.intersection(alternative.exactTerms).count
        >= CompetingNoteRoutingEvidence.minimumExactTerms
    }
    guard !peers.isEmpty else { return nil }
    guard !peers.contains(where: \.requiresCompletenessGuard) else {
      return CompetingNoteRoutingEvidence(exactTitleQualifier: false, exclusiveBodyTermCount: 0)
    }
    let peerIDs = Set(peers.map(\.noteID))
    let bodyTerms = queryTerms.intersection(passage.terms).subtracting(note.titleTerms)
    func isExclusive(_ term: String) -> Bool {
      !(exactPostings[term] ?? []).contains { peerIDs.contains($0.noteID) }
    }
    return CompetingNoteRoutingEvidence(
      exactTitleQualifier: matchedTitleTerms.contains(where: isExclusive),
      exclusiveBodyTermCount: bodyTerms.filter(isExclusive).count
    )
  }

  private func unrepresentedTopicSwitch(
    querySequence: [QueryTerm], bestByNote: [UUID: ScoredPassage], transcript: String
  ) -> (detected: Bool, proposal: TopicBoundaryProposal?) {
    let minimum = CompetingNoteRoutingEvidence.minimumExactTerms
    let distinctMatches = bestByNote.filter { $0.value.exactTerms.count >= minimum }
    guard distinctMatches.count >= 2 else { return (false, nil) }
    var exclusives: [String: UUID] = [:]
    for term in Set(querySequence.map(\.term)) {
      let candidateIDs = Set((exactPostings[term] ?? []).compactMap { posting in
        distinctMatches[posting.noteID] != nil ? posting.noteID : nil
      })
      if candidateIDs.count == 1, let id = candidateIDs.first,
        distinctMatches[id]?.exactTerms.contains(term) == true
      {
        exclusives[term] = id
      }
    }
    var owner: UUID?
    var terms = Set<String>()
    var firstSupported: UUID?
    var runStart = 0
    for (index, token) in querySequence.enumerated() {
      guard let id = exclusives[token.term] else { continue }
      if id != owner {
        terms.removeAll(keepingCapacity: true)
        owner = id
        runStart = index
      }
      terms.insert(token.term)
      if terms.count >= minimum {
        if let firstSupported, firstSupported != id {
          let previous = querySequence[runStart - 1]
          let next = querySequence[runStart]
          guard exclusives[previous.term] == firstSupported,
            next.startsAction
          else { return (true, nil) }
          let gap = (transcript as NSString).substring(
            with: NSRange(location: previous.end, length: next.start - previous.end)
          ).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
          guard gap.isEmpty || gap == "and" || gap == "please" else { return (true, nil) }
          return (true, TopicBoundaryProposal(cut: previous.end, left: firstSupported, right: id))
        }
        firstSupported = id
      }
    }
    return (false, nil)
  }

  func resourceUsage() -> CachedNoteRoutingResourceUsage {
    CachedNoteRoutingResourceUsage(
      noteCount: notes.count,
      passageCount: passages.count,
      excerptUTF8Count: passages.values.reduce(0) { $0 + $1.excerpt.utf8.count },
      exactPostingCount: exactPostings.values.reduce(0) { $0 + $1.count },
      trigramPostingCount: trigramPostings.values.reduce(0) { $0 + $1.count },
      completenessScanUTF8Count: lastCompletenessScanUTF8Count
    )
  }

  private func synchronize(_ candidates: [DictationRoutingCandidate]) -> Bool {
    let currentIDs = Set(candidates.map(\.destination.noteID))
    var replacements: [(note: Note, passages: [Passage])] = []
    let tagger = NLTagger(tagSchemes: [.lemma])
    for candidate in candidates {
      guard !Task.isCancelled else { return false }
      let cached = notes[candidate.destination.noteID]
      let boundedTitle = Self.boundedText(
        candidate.destination.title,
        maximumUTF8Count: Self.maximumTitleUTF8Count
      )
      let titleWasTruncated = boundedTitle != candidate.destination.title
      guard cached?.contentRevision != candidate.contentRevision
              || cached?.destinationTitle != boundedTitle
              || cached?.destinationTitleWasTruncated != titleWasTruncated else {
        continue
      }
      guard let prepared = Self.prepare(candidate, using: tagger) else { return false }
      replacements.append(prepared)
    }
    guard !Task.isCancelled else { return false }

    let replacementIDs = Set(replacements.map(\.note.noteID))
    let removedIDs = Set(notes.keys).subtracting(currentIDs).union(replacementIDs)
    for noteID in removedIDs { remove(noteID) }
    for replacement in replacements { insert(replacement.note, passages: replacement.passages) }
    return !Task.isCancelled
  }

  private static func prepare(
    _ candidate: DictationRoutingCandidate,
    using tagger: NLTagger
  ) -> (note: Note, passages: [Passage])? {
    guard !Task.isCancelled else { return nil }
    let noteID = candidate.destination.noteID
    let boundedTitle = Self.boundedText(
      candidate.destination.title,
      maximumUTF8Count: Self.maximumTitleUTF8Count
    )
    let titleWasTruncated = boundedTitle != candidate.destination.title
    let normalizedTitle = Self.normalizedWhitespace(boundedTitle)
    let boundedTitleTerms = Self.boundedMeaningfulTerms(
      in: normalizedTitle,
      limit: Self.maximumTitleTermCount,
      using: tagger
    )
    let titleTerms = boundedTitleTerms.values
    let boundedTitleTrigrams = Self.boundedTrigrams(
      for: titleTerms,
      limit: Self.maximumTitleTrigramCount
    )
    let titleTrigrams = boundedTitleTrigrams.values
    guard let preparedBody = Self.bodyPassages(candidate.semanticContext, using: tagger) else {
      return nil
    }
    let bodyPassages = preparedBody.passages
    let passageIDs = bodyPassages.indices.map { PassageID(noteID: noteID, ordinal: $0) }
    let note = Note(
      noteID: noteID,
      destinationTitle: boundedTitle,
      destinationTitleWasTruncated: titleWasTruncated,
      contentRevision: candidate.contentRevision,
      titleTerms: titleTerms,
      titleTrigrams: titleTrigrams,
      passageIDs: passageIDs,
      requiresCompletenessGuard: titleWasTruncated
        || boundedTitleTerms.wasTruncated
        || boundedTitleTrigrams.wasTruncated
        || preparedBody.requiresCompletenessGuard
    )
    return (note, bodyPassages)
  }

  private func insert(_ note: Note, passages bodyPassages: [Passage]) {
    let noteID = note.noteID
    notes[noteID] = note

    for (passageID, passage) in zip(note.passageIDs, bodyPassages) {
      passages[passageID] = passage
      let indexedTitleTerms = passageID.ordinal == 0 ? note.titleTerms : []
      let indexedTitleTrigrams = passageID.ordinal == 0 ? note.titleTrigrams : []
      for term in indexedTitleTerms.union(passage.terms) {
        exactPostings[term, default: []].insert(passageID)
      }
      for trigram in indexedTitleTrigrams.union(passage.trigrams) {
        trigramPostings[trigram, default: []].insert(passageID)
      }
    }
  }

  private func remove(_ noteID: UUID) {
    guard let note = notes.removeValue(forKey: noteID) else { return }
    for passageID in note.passageIDs {
      guard let passage = passages.removeValue(forKey: passageID) else { continue }
      let indexedTitleTerms = passageID.ordinal == 0 ? note.titleTerms : []
      let indexedTitleTrigrams = passageID.ordinal == 0 ? note.titleTrigrams : []
      for term in indexedTitleTerms.union(passage.terms) {
        exactPostings[term]?.remove(passageID)
        if exactPostings[term]?.isEmpty == true { exactPostings[term] = nil }
      }
      for trigram in indexedTitleTrigrams.union(passage.trigrams) {
        trigramPostings[trigram]?.remove(passageID)
        if trigramPostings[trigram]?.isEmpty == true { trigramPostings[trigram] = nil }
      }
    }
  }

  private func rarity(
    of feature: String,
    in postings: [String: Set<PassageID>]
  ) -> Int {
    let documentFrequency = Set(postings[feature, default: []].map(\.noteID)).count
    return max(1, notes.count - documentFrequency + 1)
  }

  private func scanForUnindexedQueryEvidence(
    in candidate: DictationRoutingCandidate,
    queryTerms: Set<String>,
    queryTrigrams: Set<String>,
    remainingGlobalUTF8Count: inout Int
  ) -> CompletenessScanResult {
    var unindexedTerms = queryTerms
    var unindexedTrigrams = queryTrigrams
    if let note = notes[candidate.destination.noteID] {
      unindexedTerms.subtract(note.titleTerms)
      unindexedTrigrams.subtract(note.titleTrigrams)
      for passageID in note.passageIDs {
        guard let passage = passages[passageID] else { continue }
        unindexedTerms.subtract(passage.terms)
        unindexedTrigrams.subtract(passage.trigrams)
      }
    }
    guard !unindexedTerms.isEmpty || !unindexedTrigrams.isEmpty else { return .noEvidence }

    var remainingCandidateUTF8Count = Self.maximumCompletenessScanUTF8PerCandidate
    let titleResult = scanQueryEvidence(
      in: candidate.destination.title,
      queryTerms: unindexedTerms,
      queryTrigrams: unindexedTrigrams,
      remainingCandidateUTF8Count: &remainingCandidateUTF8Count,
      remainingGlobalUTF8Count: &remainingGlobalUTF8Count
    )
    guard titleResult == .noEvidence else { return titleResult }
    return scanQueryEvidence(
      in: candidate.semanticContext,
      queryTerms: unindexedTerms,
      queryTrigrams: unindexedTrigrams,
      remainingCandidateUTF8Count: &remainingCandidateUTF8Count,
      remainingGlobalUTF8Count: &remainingGlobalUTF8Count
    )
  }

  private func scanQueryEvidence(
    in input: String,
    queryTerms: Set<String>,
    queryTrigrams: Set<String>,
    remainingCandidateUTF8Count: inout Int,
    remainingGlobalUTF8Count: inout Int
  ) -> CompletenessScanResult {
    guard !Task.isCancelled else { return .exhausted }
    let allowedUTF8Count = min(remainingCandidateUTF8Count, remainingGlobalUTF8Count)
    let bounded = Self.boundedScanText(input, maximumUTF8Count: allowedUTF8Count)
    remainingCandidateUTF8Count -= bounded.utf8Count
    remainingGlobalUTF8Count -= bounded.utf8Count
    lastCompletenessScanUTF8Count += bounded.utf8Count
    guard !bounded.wasTruncated, !Task.isCancelled else { return .exhausted }
    return Self.containsQueryEvidence(
      in: bounded.text,
      queryTerms: queryTerms,
      queryTrigrams: queryTrigrams
    ) ? .evidence : .noEvidence
  }

  private static func precedes(_ lhs: ScoredPassage, _ rhs: ScoredPassage) -> Bool {
    if lhs.match.score != rhs.match.score { return lhs.match.score > rhs.match.score }
    if lhs.match.exactTermMatches != rhs.match.exactTermMatches {
      return lhs.match.exactTermMatches > rhs.match.exactTermMatches
    }
    return lhs.ordinal < rhs.ordinal
  }

  private static func bodyPassages(
    _ body: String,
    using tagger: NLTagger
  ) -> (passages: [Passage], requiresCompletenessGuard: Bool)? {
    guard !Task.isCancelled else { return nil }
    let words = body.split(whereSeparator: \Character.isWhitespace)
    guard !words.isEmpty else {
      return ([Passage(excerpt: "", terms: [], trigrams: [])], false)
    }

    let passageStarts: [Int]
    let naturalPassageCount = 1 + max(0, words.count - 96 + 71) / 72
    if naturalPassageCount <= maximumPassagesPerNote {
      passageStarts = (0..<naturalPassageCount).map { $0 * 72 }
    } else {
      let lastStart = words.count - 96
      passageStarts = (0..<maximumPassagesPerNote).map { ordinal in
        ordinal * lastStart / (maximumPassagesPerNote - 1)
      }
    }

    var result: [Passage] = []
    result.reserveCapacity(passageStarts.count)
    var requiresCompletenessGuard = naturalPassageCount > maximumPassagesPerNote
    for start in passageStarts {
      guard !Task.isCancelled else { return nil }
      let end = min(start + 96, words.count)
      let excerptResult = boundedExcerpt(words[start..<end])
      let excerpt = excerptResult.text
      let boundedTerms = boundedMeaningfulTerms(
        in: excerpt,
        limit: maximumPassageTermCount,
        using: tagger
      )
      let terms = boundedTerms.values
      let boundedPassageTrigrams = boundedTrigrams(
        for: terms,
        limit: maximumPassageTrigramCount
      )
      let passageTrigrams = boundedPassageTrigrams.values
      result.append(Passage(
        excerpt: excerpt,
        terms: terms,
        trigrams: passageTrigrams
      ))
      requiresCompletenessGuard = requiresCompletenessGuard
        || excerptResult.wasTruncated
        || boundedTerms.wasTruncated
        || boundedPassageTrigrams.wasTruncated
    }
    return (result, requiresCompletenessGuard)
  }

  private func englishTags(in text: String, words: [TopicWord]) -> [Int: NLTag]? {
    guard !Task.isCancelled, !text.contains(where: { $0.isLetter && !$0.isASCII }) else { return nil }
    defer {
      language.reset()
      lexicalTagger.string = nil
    }
    language.processString(text)
    guard language.dominantLanguage == .english,
      (language.languageHypotheses(withMaximum: 2)[.english] ?? 0) > 0.5
    else { return nil }
    let separators = words.indices.filter { Self.conjunctions.contains(words[$0].lowered) }
    if !separators.isEmpty {
      var start = 0
      var checked: Set<String> = []
      let source = text as NSString
      for end in separators + [words.count] {
        defer { start = end + 1 }
        guard end - start >= 2 else { continue }
        let location = words[start].start
        let clause = source.substring(with: NSRange(location: location, length: words[end - 1].end - location))
        guard checked.insert(clause).inserted else { continue }
        guard !Task.isCancelled, checked.count <= 24 else { return nil }
        language.reset()
        language.processString(clause)
        guard language.dominantLanguage == .english else { return nil }
      }
    }
    lexicalTagger.string = text
    let range = text.startIndex..<text.endIndex
    lexicalTagger.setLanguage(.english, range: range)
    var tags: [Int: NLTag] = [:]
    lexicalTagger.enumerateTags(in: range, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) {
      tag, tokenRange in
      if let tag { tags[tokenRange.lowerBound.utf16Offset(in: text)] = tag }
      return !Task.isCancelled
    }
    return !Task.isCancelled && !tags.isEmpty ? tags : nil
  }

  private func hasContentAuthority(
    _ sequence: [QueryTerm], tags: [Int: NLTag], result: ScoredPassage, words: [TopicWord], transcript: String
  ) -> Bool {
    let id = result.match.candidate.destination.noteID
    guard let note = notes[id], !result.exactTerms.isEmpty else { return false }
    let title = TopicSegmenter.words(in: note.destinationTitle).map(\.lowered)
    let startsWithTitle = !title.isEmpty && words.prefix(title.count).map(\.lowered) == title
    let titleEnd = startsWithTitle ? words[title.count - 1].end : 0
    let needsTo = words.prefix(3).map(\.lowered) == ["i", "need", "to"]
    func hasNamedDestinationSuffix() -> Bool {
      guard title.count >= 2, words.dropLast(title.count).last?.lowered == "in",
        let first = words.suffix(title.count).first, let last = words.last else { return false }
      let suffix = (transcript as NSString).substring(
        with: NSRange(location: first.start, length: last.end - first.start)
      )
      return Self.normalizedWhitespace(suffix).lowercased() == Self.normalizedWhitespace(note.destinationTitle).lowercased()
    }
    var clause: [QueryTerm] = []
    var inDetail = false
    var atStart = true
    var opener: QueryTerm?
    var noteTerms: [QueryTerm]?

    func hasSpecificHead(_ core: [QueryTerm], final: Bool) -> Bool {
      guard let head = core.lastIndex(where: {
        $0.start != opener?.start && tags[$0.start] == .noun && result.exactTerms.contains($0.term)
          && !TopicSegmenter.deadlines.contains($0.term)
      }) else { return false }
      if let opener, result.exactTerms.contains(opener.term) {
        if noteTerms == nil {
          noteTerms = Self.meaningfulTermSequence(in: CleanupLexeme.scan(result.match.excerpt))
        }
        let terms = noteTerms ?? []
        let starts = terms.indices.filter { terms[$0].term == opener.term }
        let spoken = Set(core.map(\.term))
        if !starts.isEmpty && !starts.contains(where: { start in
          let object = terms[(start + 1)...].prefix {
            !$0.followsConjunction && !$0.startsDetail && !TopicSegmenter.deadlines.contains($0.word)
          }
          return object.allSatisfy { spoken.contains($0.term) }
        }) { return false }
      }
      if core[head...].allSatisfy({ term in
        exactPostings[term.term]?.allSatisfy { $0.noteID == id } == true
      }) { return true }
      return final && hasNamedDestinationSuffix() && note.titleTerms.contains(where: { term in
        exactPostings[term]?.allSatisfy { $0.noteID == id } == true
      })
    }

    for (index, token) in sequence.enumerated() {
      guard let tag = tags[token.start], tag != .otherWord else { return false }
      if token.end <= titleEnd { continue }
      if needsTo && index == 0 && token.word == "need" { continue }
      let beginsClause = token.followsConjunction
        || (token.startsAction && tag == .verb && index + 1 < sequence.count && clause.count >= 2)
      if beginsClause && !atStart {
        guard hasSpecificHead(clause, final: false) else { return false }
        clause.removeAll(keepingCapacity: true)
        inDetail = false
        atStart = true
        opener = nil
      }
      let lead = atStart
      atStart = false
      if token.startsDetail { inDetail = true }
      if TopicSegmenter.deadlines.contains(token.word) {
        inDetail = true
        continue
      }
      if (tag == .number && Self.isNumber(token.word)) || token.word == "everything" || token.word == "because" {
        continue
      }
      if lead && index + 1 < sequence.count && !sequence[index + 1].followsConjunction {
        opener = token
      }
      if lead && token.startsAction { continue }
      guard result.exactTerms.contains(token.term) else {
        if lead, startsWithTitle, index > 0, sequence[index - 1].end <= titleEnd,
          index + 2 < sequence.count,
          sequence[(index + 1)...(index + 2)].allSatisfy({
            !$0.startsDetail && !$0.followsConjunction && result.exactTerms.contains($0.term)
          }), Self.isImperative(token.word) { continue }
        return false
      }
      if !inDetail { clause.append(token) }
    }
    return hasSpecificHead(clause, final: true)
  }

  private static func isNumber(_ word: String) -> Bool {
    let parser = NumberFormatter()
    parser.locale = Locale(identifier: "en_US")
    parser.numberStyle = .spellOut
    guard let number = parser.number(from: word) else { return false }
    return parser.string(from: number) == word
  }

  private static func isImperative(_ word: String) -> Bool {
    let tagger = NLTagger(tagSchemes: [.lexicalClass])
    tagger.string = word
    tagger.setLanguage(.english, range: word.startIndex..<word.endIndex)
    return tagger.tag(at: word.startIndex, unit: .word, scheme: .lexicalClass).0 == .verb
  }

  private static let conjunctions: Set<String> = ["and", "but", "or"]

  private static func meaningfulTermSequence(in lexemes: [CleanupLexeme]) -> [QueryTerm] {
    let tagger = NLTagger(tagSchemes: [.lemma])
    var offset = 0
    var conjunction = false
    var sequence: [QueryTerm] = []
    var detail = false
    for lexeme in lexemes {
      let start = offset
      offset += lexeme.original.utf16.count
      guard lexeme.kind == .word else { continue }
      if conjunctions.contains(lexeme.canonical) { conjunction = true }
      if ["at", "by", "for", "in", "on", "with", "near", "before", "after", "next", "until"].contains(lexeme.canonical) {
        detail = true
      }
      guard let term = meaningfulTerm(lexeme, using: tagger) else { continue }
      sequence.append(QueryTerm(
        term: term, word: lexeme.canonical, start: start, end: offset, followsConjunction: conjunction,
        startsAction: TopicSegmenter.clauseVerbs.contains(lexeme.canonical),
        startsDetail: detail
      ))
      conjunction = false
      detail = false
    }
    return sequence
  }

  private static func meaningfulTerm(_ lexeme: CleanupLexeme, using tagger: NLTagger) -> String? {
    guard lexeme.kind == .word else { return nil }
    let term = englishLemma(for: lexeme.canonical, using: tagger)
    return term.count > 1 && !ignoredTerms.contains(term) ? term : nil
  }

  private static func boundedMeaningfulTerms(
    in input: String,
    limit: Int
  ) -> BoundedFeatureSet {
    boundedMeaningfulTerms(
      in: input,
      limit: limit,
      using: NLTagger(tagSchemes: [.lemma])
    )
  }

  private static func boundedMeaningfulTerms(
    in input: String,
    limit: Int,
    using tagger: NLTagger
  ) -> BoundedFeatureSet {
    var result = Set<String>()
    for lexeme in CleanupLexeme.scan(input) {
      guard let term = meaningfulTerm(lexeme, using: tagger), !result.contains(term) else { continue }
      guard result.count < limit else { return BoundedFeatureSet(values: result, wasTruncated: true) }
      result.insert(term)
    }
    return BoundedFeatureSet(values: result, wasTruncated: false)
  }

  private static func trigrams(for terms: Set<String>) -> Set<String> {
    boundedTrigrams(for: terms, limit: .max).values
  }

  private static func boundedTrigrams(
    for terms: Set<String>,
    limit: Int
  ) -> BoundedFeatureSet {
    var result = Set<String>()
    for term in terms.sorted() {
      let bytes = Array(term.utf8)
      guard bytes.count >= 4, bytes.allSatisfy({ (97...122).contains($0) }) else { continue }
      for index in 0...(bytes.count - 3) {
        let trigram = String(decoding: bytes[index..<(index + 3)], as: UTF8.self)
        guard !result.contains(trigram) else { continue }
        guard result.count < limit else {
          return BoundedFeatureSet(values: result, wasTruncated: true)
        }
        result.insert(trigram)
      }
    }
    return BoundedFeatureSet(values: result, wasTruncated: false)
  }

  private static func containsQueryEvidence(
    in input: String,
    queryTerms: Set<String>,
    queryTrigrams: Set<String>
  ) -> Bool {
    guard !Task.isCancelled else { return false }
    let tagger = NLTagger(tagSchemes: [.lemma])
    for lexeme in CleanupLexeme.scan(input) {
      guard !Task.isCancelled else { return false }
      guard let term = meaningfulTerm(lexeme, using: tagger) else { continue }
      if queryTerms.contains(term) { return true }

      let bytes = Array(term.utf8)
      guard bytes.count >= 4, bytes.allSatisfy({ (97...122).contains($0) }) else {
        continue
      }
      for index in 0...(bytes.count - 3) {
        let trigram = String(decoding: bytes[index..<(index + 3)], as: UTF8.self)
        if queryTrigrams.contains(trigram) { return true }
      }
    }
    return false
  }

  private static func englishLemma(
    for canonicalTerm: String,
    using tagger: NLTagger
  ) -> String {
    guard !canonicalTerm.isEmpty,
          canonicalTerm.utf8.allSatisfy({ (97...122).contains($0) }) else {
      return canonicalTerm
    }

    tagger.string = canonicalTerm
    let range = canonicalTerm.startIndex..<canonicalTerm.endIndex
    tagger.setLanguage(.english, range: range)
    let (tag, tokenRange) = tagger.tag(
      at: canonicalTerm.startIndex,
      unit: .word,
      scheme: .lemma
    )
    guard tokenRange == range, let lemma = tag?.rawValue.lowercased(),
          !lemma.isEmpty, lemma.utf8.allSatisfy({ (97...122).contains($0) }) else {
      return canonicalTerm
    }
    return lemma
  }

  private static func boundedScanText(
    _ input: String,
    maximumUTF8Count: Int
  ) -> (text: String, utf8Count: Int, wasTruncated: Bool) {
    var result = ""
    var byteCount = 0
    for character in input {
      guard !Task.isCancelled else { return (result, byteCount, true) }
      let characterByteCount = character.utf8.count
      guard byteCount + characterByteCount <= maximumUTF8Count else {
        return (result, byteCount, true)
      }
      result.append(character)
      byteCount += characterByteCount
    }
    return (result, byteCount, false)
  }

  private static func boundedExcerpt(
    _ words: ArraySlice<Substring>
  ) -> (text: String, wasTruncated: Bool) {
    var result = ""
    var byteCount = 0
    for word in words {
      if !result.isEmpty {
        guard byteCount < maximumExcerptUTF8PerPassage else { return (result, true) }
        result.append(" ")
        byteCount += 1
      }
      for character in word {
        let characterByteCount = character.utf8.count
        guard byteCount + characterByteCount <= maximumExcerptUTF8PerPassage else {
          return (result, true)
        }
        result.append(character)
        byteCount += characterByteCount
      }
    }
    return (result, false)
  }

  private static func boundedText(
    _ input: String,
    maximumUTF8Count: Int
  ) -> String {
    var result = ""
    var byteCount = 0
    for character in input {
      let characterByteCount = character.utf8.count
      guard byteCount + characterByteCount <= maximumUTF8Count else { break }
      result.append(character)
      byteCount += characterByteCount
    }
    return result
  }

  private static func normalizedWhitespace(_ input: String) -> String {
    input.split(whereSeparator: \Character.isWhitespace).joined(separator: " ")
  }

  private static let ignoredTerms: Set<String> = [
    "a", "an", "and", "are", "as", "at", "be", "but", "by", "can", "do", "for",
    "from", "had", "has", "have", "he", "her", "his", "i", "if", "in", "is", "it",
    "its", "like", "me", "my", "of", "on", "or", "our", "please", "she", "so", "that",
    "the", "their", "them", "they", "this", "to", "uh", "um", "we", "were", "what",
    "when", "where", "which", "who", "will", "with", "you", "your",
  ]
}
