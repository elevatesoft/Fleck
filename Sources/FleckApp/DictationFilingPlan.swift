import Foundation
import FleckCore

struct DictationFilingPlan: Equatable, Sendable {
  private struct Chunk: Equatable, Sendable {
    let text: String
    let location: Int
    let length: Int
  }

  struct Fragment: Equatable, Sendable {
    let text: String
    let destinationID: UUID
  }

  enum Intent: Sendable {
    case automatic
    case spokenTopics(reviewInboxID: UUID?, thoughts: [SpokenTopicRouting.Thought])
  }

  struct Boundary: Equatable, Sendable {
    let utf16Offset: Int
    let utf8Offset: Int
  }

  struct Output: Equatable, Sendable {
    let destinationID: UUID
    let contentRevision: UInt64
    let bodyDigest: String
    let heading: DictationRoutingHeading?
    let text: String
    let insertionText: String
  }

  private struct OutputKey: Hashable {
    let destinationID: UUID
    let headingID: String?
  }

  private struct Coverage: Equatable, Sendable {
    let chunkIndex: Int
    let outputIndex: Int
    let destinationID: UUID
    let headingID: String?
  }

  private struct CandidateSnapshot: Equatable, Sendable {
    let destinationID: UUID
    let contentRevision: UInt64
    let bodyDigest: String
    let headings: [DictationRoutingHeading]
  }

  private static let maximumInputBytes = 16 * 1024
  private static let maximumChunkCount = 8
  static let maximumCutChunkCount = 16
  private static func isNewline(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x0A...0x0D, 0x85, 0x2028, 0x2029: true
    default: false
    }
  }

  private static func isSentenceTerminal(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar {
    case ".", "!", "?", ";", "。", "！", "？", "；", "؟": true
    default: false
    }
  }
  private static let lowInformationWords: Set<String> = [
    "a", "an", "and", "are", "as", "at", "be", "by", "for", "from", "in", "into",
    "is", "it", "of", "on", "or", "the", "to", "with",
  ]

  let text: String
  let outputs: [Output]
  let extraCuts: [Int]
  private let coverage: [Coverage]
  private let candidates: [CandidateSnapshot]
  private let inboxID: UUID?
  private let spokenTitles: [UUID: String]?
  private var chunkLimit: Int { spokenTitles == nil ? Self.maximumChunkCount : Self.maximumCutChunkCount }
  let reviewInboxID: UUID?
  var newInboxID: UUID? { inboxID == nil ? reviewInboxID : nil }

  struct ChunkAssignment: Equatable, Sendable {
    let destinationID: UUID
    let headingID: String?
    let wordCount: Int
    let isInbox: Bool
  }

  var chunkAssignments: [ChunkAssignment] {
    guard let chunks = Self.hostChunks(in: text, extraCuts: extraCuts, limit: chunkLimit),
      chunks.count == coverage.count
    else { return [] }
    return zip(coverage, chunks).map { entry, chunk in
      ChunkAssignment(
        destinationID: entry.destinationID,
        headingID: entry.headingID,
        wordCount: chunk.split(whereSeparator: \.isWhitespace).count,
        isInbox: entry.destinationID == inboxID || entry.destinationID == reviewInboxID
      )
    }
  }
  var reviewText: String? {
    guard let reviewInboxID else { return nil }
    return outputs.first { $0.destinationID == reviewInboxID }?.text
  }

  init?(
    text: String,
    fragments: [Fragment],
    candidates: [DictationRoutingCandidate],
    inboxID: UUID? = nil,
    extraCuts: [Int] = [],
    intent: Intent = .automatic
  ) {
    let reviewID: UUID?
    let limit: Int
    switch intent {
    case .automatic:
      reviewID = nil
      limit = Self.maximumChunkCount
    case .spokenTopics(let id, let thoughts):
      guard thoughts.count == fragments.count else { return nil }
      reviewID = id
      limit = Self.maximumCutChunkCount
    }
    guard let chunks = Self.hostChunkRecords(in: text, extraCuts: extraCuts, limit: limit),
      chunks.count == fragments.count,
      let candidatesByID = Self.destinations(candidates, inboxID: inboxID, reviewID: reviewID)
    else { return nil }

    let destinationIDs = Set(fragments.map(\.destinationID))
    if let reviewID {
      guard destinationIDs.count > 1, destinationIDs.contains(reviewID) else { return nil }
    }

    var outputs: [Output] = []
    var outputIndexes: [OutputKey: Int] = [:]
    var coverage: [Coverage] = []
    var usedDestinationIDs: [UUID] = []

    for (index, pair) in zip(chunks, fragments).enumerated() {
      let (chunk, fragment) = pair
      guard Self.exactlyEqual(chunk.text, fragment.text),
        let candidate = candidatesByID[fragment.destinationID],
        candidate.destination.noteID != inboxID || candidate.destination.noteID == reviewID,
        Self.headingsAreValid(candidate.headings, body: candidate.semanticContext)
      else { return nil }

      let heading = fragment.destinationID == reviewID ? nil : Self.uniqueHeading(for: chunk.text, in: candidate.headings)
      let key = OutputKey(destinationID: fragment.destinationID, headingID: heading?.id)
      let insertionText: String
      switch intent {
      case .automatic: insertionText = chunk.text
      case .spokenTopics(_, let thoughts):
        let thought = thoughts[index]
        guard thought.start == chunk.location,
          (thought.destination ?? reviewID) == fragment.destinationID,
          let corrected = thought.insertionText(for: chunk.text, startsOutput: outputIndexes[key] == nil)
        else { return nil }
        insertionText = corrected
      }

      let outputIndex: Int
      if let existingIndex = outputIndexes[key] {
        let existing = outputs[existingIndex]
        outputs[existingIndex] = Output(
          destinationID: existing.destinationID,
          contentRevision: existing.contentRevision,
          bodyDigest: existing.bodyDigest,
          heading: existing.heading,
          text: existing.text + chunk.text,
          insertionText: existing.insertionText + insertionText
        )
        outputIndex = existingIndex
      } else {
        outputIndex = outputs.count
        outputIndexes[key] = outputIndex
        outputs.append(Output(
          destinationID: candidate.destination.noteID,
          contentRevision: candidate.contentRevision,
          bodyDigest: Self.digest(candidate.semanticContext),
          heading: heading,
          text: chunk.text,
          insertionText: insertionText
        ))
      }
      coverage.append(Coverage(
        chunkIndex: index,
        outputIndex: outputIndex,
        destinationID: fragment.destinationID,
        headingID: heading?.id
      ))
      if !usedDestinationIDs.contains(candidate.destination.noteID) {
        usedDestinationIDs.append(candidate.destination.noteID)
      }
    }

    if destinationIDs.count == 1, !coverage.contains(where: { $0.headingID != nil }),
      outputs.allSatisfy({ Self.exactlyEqual($0.text, $0.insertionText) }) {
      return nil
    }

    self.text = text
    self.outputs = outputs
    self.extraCuts = extraCuts
    self.coverage = coverage
    self.candidates = usedDestinationIDs.compactMap { destinationID in
      guard let candidate = candidatesByID[destinationID] else { return nil }
      return CandidateSnapshot(
        destinationID: destinationID,
        contentRevision: candidate.contentRevision,
        bodyDigest: Self.digest(candidate.semanticContext),
        headings: candidate.headings
      )
    }
    self.inboxID = inboxID
    self.reviewInboxID = reviewID
    if case .spokenTopics = intent {
      self.spokenTitles = candidatesByID.mapValues(\.destination.title)
    } else {
      self.spokenTitles = nil
    }
    guard isValid(against: candidates) else { return nil }
  }

  static func make(
    text: String,
    fragments: [Fragment],
    candidates: [DictationRoutingCandidate],
    inboxID: UUID? = nil,
    extraCuts: [Int] = [],
    intent: Intent = .automatic
  ) -> Self? {
    Self(
      text: text,
      fragments: fragments,
      candidates: candidates,
      inboxID: inboxID,
      extraCuts: extraCuts,
      intent: intent
    )
  }

  private static func destinations(
    _ candidates: [DictationRoutingCandidate], inboxID: UUID?, reviewID: UUID?
  ) -> [UUID: DictationRoutingCandidate]? {
    guard Set(candidates.map(\.destination.noteID)).count == candidates.count else { return nil }
    var byID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.destination.noteID, $0) })
    guard let reviewID else { return byID }
    let inboxes = candidates.filter { $0.destination.title.caseInsensitiveCompare("Inbox") == .orderedSame }
    if let inboxID {
      guard inboxID == reviewID, inboxes.count == 1, inboxes.first?.destination.noteID == inboxID else { return nil }
    } else {
      guard inboxes.isEmpty, byID[reviewID] == nil else { return nil }
      byID[reviewID] = DictationRoutingCandidate(
        destination: .init(noteID: reviewID, title: "Inbox"), semanticContext: ""
      )
    }
    return byID
  }

  var boundaries: [Boundary] {
    guard let chunks = Self.hostChunkRecords(in: text, extraCuts: extraCuts, limit: chunkLimit) else { return [] }
    return chunks.dropFirst().map {
      Boundary(
        utf16Offset: $0.location,
        utf8Offset: Self.utf8Offset(ofUTF16Offset: $0.location, in: text)
      )
    }
  }

  static func utf8Offset(ofUTF16Offset offset: Int, in text: String) -> Int {
    (text as NSString).substring(to: offset).utf8.count
  }

  static func isSafeCut(_ offset: Int, in text: String) -> Bool {
    guard offset > 0, offset < text.utf16.count else { return false }
    let position = text.utf16.index(text.utf16.startIndex, offsetBy: offset)
    guard let index = String.Index(position, within: text),
      !text[text.index(before: index)].isWhitespace, text[index].isWhitespace,
      let next = text[index...].first(where: { !$0.isWhitespace })
    else { return false }
    return next.isLetter || next.isNumber
  }

  private static func extraCutsAreAdmissible(_ cuts: [Int], in text: String, limit: Int) -> Bool {
    guard cuts.count < limit,
      zip(cuts, cuts.dropFirst()).allSatisfy({ $0 < $1 })
    else { return false }
    return cuts.allSatisfy { isSafeCut($0, in: text) }
  }

  func isValid(against candidates: [DictationRoutingCandidate]) -> Bool {
    guard let chunks = Self.hostChunkRecords(in: text, extraCuts: extraCuts, limit: chunkLimit),
      chunks.count == coverage.count,
      !outputs.isEmpty,
      let candidatesByID = Self.destinations(candidates, inboxID: inboxID, reviewID: reviewInboxID)
    else { return false }

    if let spokenTitles, candidatesByID.mapValues(\.destination.title) != spokenTitles { return false }
    var rebuiltOutputs = Array(repeating: "", count: outputs.count)
    var expectedLocation = 0
    for (index, pair) in zip(chunks, coverage).enumerated() {
      let (chunk, assignment) = pair
      guard assignment.chunkIndex == index,
        assignment.outputIndex >= 0,
        assignment.outputIndex < outputs.count,
        chunk.location == expectedLocation,
        chunk.length == chunk.text.utf16.count,
        outputs[assignment.outputIndex].destinationID == assignment.destinationID,
        outputs[assignment.outputIndex].heading?.id == assignment.headingID,
        Self.exactlyEqual(
          (text as NSString).substring(
            with: NSRange(location: chunk.location, length: chunk.length)
          ),
          chunk.text
        )
      else { return false }
      expectedLocation += chunk.length
      rebuiltOutputs[assignment.outputIndex] += chunk.text
    }
    guard expectedLocation == text.utf16.count,
      rebuiltOutputs.count == outputs.count,
      zip(rebuiltOutputs, outputs).allSatisfy({ Self.exactlyEqual($0.0, $0.1.text) })
    else { return false }

    for snapshot in self.candidates {
      guard let candidate = candidatesByID[snapshot.destinationID],
        candidate.destination.noteID != inboxID || candidate.destination.noteID == reviewInboxID,
        candidate.contentRevision == snapshot.contentRevision,
        Self.digest(candidate.semanticContext) == snapshot.bodyDigest,
        Self.headingsExactlyEqual(candidate.headings, snapshot.headings),
        Self.headingsAreValid(candidate.headings, body: candidate.semanticContext)
      else { return false }
    }

    for output in outputs {
      guard output.destinationID != inboxID || output.destinationID == reviewInboxID,
        let candidate = candidatesByID[output.destinationID],
        let snapshot = self.candidates.first(where: {
          $0.destinationID == output.destinationID
        }),
        output.contentRevision == candidate.contentRevision,
        output.contentRevision == snapshot.contentRevision,
        output.bodyDigest == Self.digest(candidate.semanticContext),
        output.bodyDigest == snapshot.bodyDigest,
        output.heading.map({ heading in
          candidate.headings.filter { Self.headingExactlyEqual($0, heading) }.count == 1
        }) ?? true
      else { return false }
    }
    return true
  }

  static func digest(_ text: String) -> String {
    DictationFilingLedger.digest(text)
  }

  static func headingID(location: Int, title: String, level: Int) -> String {
    "\(location):\(level):\(title)"
  }

  private static func exactlyEqual(_ lhs: String, _ rhs: String) -> Bool {
    lhs.utf8.elementsEqual(rhs.utf8)
  }

  private static func headingExactlyEqual(
    _ lhs: DictationRoutingHeading,
    _ rhs: DictationRoutingHeading
  ) -> Bool {
    exactlyEqual(lhs.id, rhs.id)
      && exactlyEqual(lhs.title, rhs.title)
      && lhs.level == rhs.level
      && lhs.insertionUTF16Offset == rhs.insertionUTF16Offset
  }

  private static func headingsExactlyEqual(
    _ lhs: [DictationRoutingHeading],
    _ rhs: [DictationRoutingHeading]
  ) -> Bool {
    lhs.count == rhs.count
      && zip(lhs, rhs).allSatisfy { headingExactlyEqual($0.0, $0.1) }
  }

  static func hostChunks(in text: String, extraCuts: [Int] = [], limit: Int = maximumChunkCount) -> [String]? {
    hostChunkRecords(in: text, extraCuts: extraCuts, limit: limit)?.map(\.text)
  }

  static func sentenceCuts(in text: String) -> [Int] {
    var cuts: [Int] = []
    var offset = 0
    var endOfContent = 0
    var startsSentence = false
    for character in text {
      if character.isWhitespace {
        if character.unicodeScalars.contains(where: isNewline) { startsSentence = true }
        offset += character.utf16.count
      } else {
        if startsSentence, endOfContent > 0, endOfContent < offset { cuts.append(endOfContent) }
        startsSentence = character.unicodeScalars.contains(where: isSentenceTerminal)
        offset += character.utf16.count
        endOfContent = offset
      }
    }
    return cuts
  }

  private static func hostChunkRecords(in text: String, extraCuts: [Int] = [], limit: Int) -> [Chunk]? {
    guard !text.isEmpty, text.utf8.count <= maximumInputBytes else { return nil }
    guard extraCuts.isEmpty || extraCutsAreAdmissible(extraCuts, in: text, limit: limit) else { return nil }

    var boundaries = [0] + sentenceCuts(in: text) + [text.utf16.count]
    if !extraCuts.isEmpty {
      boundaries = Set(boundaries + extraCuts).sorted()
    }
    let source = text as NSString
    let segmentCount = boundaries.count - 1
    guard !text.allSatisfy(\.isWhitespace) else { return nil }

    if !extraCuts.isEmpty, segmentCount > limit { return nil }
    let chunkCount = min(limit, segmentCount)
    let records = (0..<chunkCount).map { chunkIndex -> Chunk in
      let firstSegment = chunkIndex * segmentCount / chunkCount
      let afterLastSegment = (chunkIndex + 1) * segmentCount / chunkCount
      let start = boundaries[firstSegment]
      let range = NSRange(location: start, length: boundaries[afterLastSegment] - start)
      return Chunk(
        text: source.substring(with: range),
        location: start,
        length: range.length
      )
    }
    guard extraCuts.allSatisfy({ cut in records.contains { $0.location == cut } }) else {
      return nil
    }
    return records
  }

  private static func headingsAreValid(
    _ headings: [DictationRoutingHeading],
    body: String
  ) -> Bool {
    let ids = headings.map(\.id)
    guard Set(ids).count == ids.count else { return false }
    return headings.allSatisfy { heading in
      let location = headingLocation(from: heading.id)
      return !heading.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && (1...6).contains(heading.level)
        && location >= 0
        && location < body.utf16.count
        && isParagraphBoundary(location, in: body)
        && heading.insertionUTF16Offset >= 0
        && heading.insertionUTF16Offset >= location
        && heading.insertionUTF16Offset <= body.utf16.count
        && exactlyEqual(
          heading.id,
          headingID(location: location, title: heading.title, level: heading.level)
        )
        && headingMatches(heading, at: location, in: body)
        && isParagraphBoundary(heading.insertionUTF16Offset, in: body)
    }
  }

  private static func headingLocation(from id: String) -> Int {
    guard let separator = id.firstIndex(of: ":"),
      let location = Int(id[..<separator])
    else { return -1 }
    return location
  }

  private static func headingMatches(
    _ heading: DictationRoutingHeading,
    at location: Int,
    in body: String
  ) -> Bool {
    let source = body as NSString
    var lineStart = 0
    var lineEnd = 0
    var contentsEnd = 0
    source.getLineStart(
      &lineStart,
      end: &lineEnd,
      contentsEnd: &contentsEnd,
      for: NSRange(location: location, length: 0)
    )
    guard lineStart == location, lineEnd > lineStart else { return false }
    let line = source.substring(
      with: NSRange(location: lineStart, length: contentsEnd - lineStart)
    ).trimmingCharacters(in: .whitespaces)
    if exactlyEqual(line, heading.title) { return true }

    let characters = Array(line)
    var position = 0
    while position < characters.count, characters[position] == "#" { position += 1 }
    guard position == heading.level,
      position == characters.count || characters[position].isWhitespace
    else { return false }
    var title = String(characters[position...]).trimmingCharacters(in: .whitespaces)
    var closingMarkers = title.endIndex
    while closingMarkers > title.startIndex, title[title.index(before: closingMarkers)] == "#" {
      closingMarkers = title.index(before: closingMarkers)
    }
    if closingMarkers < title.endIndex,
      closingMarkers > title.startIndex,
      title[title.index(before: closingMarkers)].isWhitespace
    {
      title = String(title[..<title.index(before: closingMarkers)])
        .trimmingCharacters(in: .whitespaces)
    }
    return exactlyEqual(title, heading.title)
  }

  private static func isParagraphBoundary(_ offset: Int, in text: String) -> Bool {
    guard offset >= 0, offset <= text.utf16.count else { return false }
    var index = text.startIndex
    while true {
      guard index.utf16Offset(in: text) != offset else {
        if index == text.startIndex || index == text.endIndex { return true }
        let previous = text[text.index(before: index)]
        return previous.unicodeScalars.allSatisfy(isNewline)
          || text[index].unicodeScalars.allSatisfy(isNewline)
      }
      guard index < text.endIndex else { return false }
      index = text.index(after: index)
    }
  }

  private static func uniqueHeading(
    for text: String,
    in headings: [DictationRoutingHeading]
  ) -> DictationRoutingHeading? {
    let textWords = lexemes(in: text)
    guard !textWords.isEmpty, !headings.isEmpty else { return nil }
    let exactMatches = headings.filter { heading in
      let titleWords = lexemes(in: heading.title)
      return !titleWords.isEmpty && contains(titleWords, in: textWords)
    }
    if exactMatches.count == 1 { return exactMatches[0] }
    if exactMatches.count > 1 { return nil }

    let textTerms = Set(textWords.filter { !lowInformationWords.contains($0) })
    let scored = headings.compactMap { heading -> (DictationRoutingHeading, Double)? in
      let titleTerms = Set(lexemes(in: heading.title).filter { !lowInformationWords.contains($0) })
      let sharedTerms = textTerms.intersection(titleTerms).count
      guard sharedTerms >= 2,
        sharedTerms * 2 >= titleTerms.count
      else { return nil }
      return (heading, Double(sharedTerms) / Double(titleTerms.count))
    }
    guard let bestScore = scored.map(\.1).max() else { return nil }
    let best = scored.filter { abs($0.1 - bestScore) < 0.000_001 }
    return best.count == 1 ? best[0].0 : nil
  }

  private static func lexemes(in text: String) -> [String] {
    text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
  }

  private static func contains(_ phrase: [String], in words: [String]) -> Bool {
    guard phrase.count <= words.count else { return false }
    return (0...(words.count - phrase.count)).contains { start in
      words[start..<(start + phrase.count)].elementsEqual(phrase)
    }
  }
}
