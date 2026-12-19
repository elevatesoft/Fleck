import Foundation

public enum WorkspaceSearchMatchField: String, Equatable, Sendable {
  case title
  case body
}

public struct WorkspaceSearchMatch: Equatable, Sendable {
  public let field: WorkspaceSearchMatchField
  public let location: Int
  public let length: Int

  public init(field: WorkspaceSearchMatchField, location: Int, length: Int) {
    self.field = field
    self.location = location
    self.length = length
  }
}

public struct WorkspaceSearchResult: Equatable, Identifiable, Sendable {
  public let noteID: UUID
  public let displayTitle: String
  public let snippet: String
  public let match: WorkspaceSearchMatch
  public let score: Int

  public var id: UUID { noteID }

  public init(
    noteID: UUID,
    displayTitle: String,
    snippet: String,
    match: WorkspaceSearchMatch,
    score: Int
  ) {
    self.noteID = noteID
    self.displayTitle = displayTitle
    self.snippet = snippet
    self.match = match
    self.score = score
  }
}

extension WorkspaceSearchResult {
  public func bodyMatchRange(in body: String, query: String) -> NSRange? {
    guard match.field == .body,
      match.location != NSNotFound,
      match.location >= 0,
      match.length > 0
    else { return nil }
    let foldedQuery = WorkspaceSearchEngine.fold(
      query.trimmingCharacters(in: .whitespacesAndNewlines)
    )
    guard !foldedQuery.isEmpty,
      let resolved = WorkspaceSearchEngine.FoldedText(body)?.firstMatch(of: foldedQuery),
      resolved.location == match.location,
      resolved.length == match.length
    else { return nil }
    let range = NSRange(location: match.location, length: match.length)
    guard Range(range, in: body) != nil else { return nil }
    return range
  }
}

public struct WorkspaceSearchEngine: Sendable {
  public init() {}

  public func search(
    query: String,
    in notes: [Note],
    limit: Int = 50
  ) async -> [WorkspaceSearchResult] {
    guard limit > 0, !Task.isCancelled else { return [] }

    let foldedQuery = Self.fold(
      query.trimmingCharacters(in: .whitespacesAndNewlines)
    )
    guard !foldedQuery.isEmpty, !Task.isCancelled else { return [] }

    var matches: [RankedSearchResult] = []
    matches.reserveCapacity(min(limit, notes.count))

    for (index, note) in notes.enumerated() {
      if index.isMultiple(of: 64) {
        guard !Task.isCancelled else { return [] }
        await Task.yield()
        guard !Task.isCancelled else { return [] }
      }

      guard let match = Self.match(for: note, query: foldedQuery) else { continue }
      matches.append(
        RankedSearchResult(
          result: match,
          modifiedAt: note.modifiedAt,
          uuidString: note.id.uuidString,
          inputIndex: index
        )
      )
    }

    guard !Task.isCancelled else { return [] }
    matches.sort { lhs, rhs in
      if lhs.result.score != rhs.result.score {
        return lhs.result.score > rhs.result.score
      }
      if lhs.modifiedAt != rhs.modifiedAt {
        return lhs.modifiedAt > rhs.modifiedAt
      }
      if lhs.uuidString != rhs.uuidString {
        return lhs.uuidString < rhs.uuidString
      }
      return lhs.inputIndex < rhs.inputIndex
    }

    guard !Task.isCancelled else { return [] }
    return matches.prefix(limit).map(\.result)
  }

  private struct RankedSearchResult {
    let result: WorkspaceSearchResult
    let modifiedAt: Date
    let uuidString: String
    let inputIndex: Int
  }

  fileprivate struct OriginalMatch {
    let location: Int
    let length: Int
    let characterRange: Range<Int>
  }

  fileprivate struct FoldedText {
    let characters: [Character]
    let utf16Offsets: [Int]
    let folded: String
    let foldedStartOffsets: [Int]
    let foldedEndOffsets: [Int]

    init?(_ original: String, fastASCII: Bool = false, isCancelled: () -> Bool = { false }) {
      var originalCharacters: [Character] = []
      var originalOffsets = [0]
      var foldedValue: [UInt8] = []
      var foldedStarts = [0]
      var foldedEnds = [0]
      let estimatedLength = original.utf16.count
      originalCharacters.reserveCapacity(estimatedLength)
      originalOffsets.reserveCapacity(estimatedLength + 1)
      foldedValue.reserveCapacity(estimatedLength)
      foldedStarts.reserveCapacity(estimatedLength + 1)
      foldedEnds.reserveCapacity(estimatedLength + 1)

      for (index, character) in original.enumerated() {
        if index.isMultiple(of: 256), isCancelled() { return nil }
        let originalStart = originalOffsets[originalOffsets.count - 1]
        originalCharacters.append(character)

        if fastASCII, let byte = character.asciiValue, byte != 10 || character != "\r\n" {
          let originalEnd = originalStart + 1
          originalOffsets.append(originalEnd)
          foldedStarts[foldedStarts.count - 1] = originalStart
          foldedEnds[foldedEnds.count - 1] = originalStart
          foldedValue.append((65...90).contains(byte) ? byte + 32 : byte)
          foldedStarts.append(originalEnd)
          foldedEnds.append(originalEnd)
          continue
        }

        let source = String(character)
        let originalEnd = originalStart + source.utf16.count
        originalOffsets.append(originalEnd)
        let piece = WorkspaceSearchEngine.fold(source)
        let pieceLength = piece.utf16.count
        guard pieceLength > 0 else { continue }

        foldedStarts[foldedStarts.count - 1] = originalStart
        foldedEnds[foldedEnds.count - 1] = originalStart
        foldedValue.append(contentsOf: piece.utf8)

        for boundary in 1...pieceLength {
          if boundary == pieceLength {
            foldedStarts.append(originalEnd)
            foldedEnds.append(originalEnd)
          } else {
            foldedStarts.append(originalStart)
            foldedEnds.append(originalEnd)
          }
        }
      }

      characters = originalCharacters
      utf16Offsets = originalOffsets
      folded = String(decoding: foldedValue, as: UTF8.self)
      foldedStartOffsets = foldedStarts
      foldedEndOffsets = foldedEnds
    }

    func firstMatch(of foldedQuery: String) -> OriginalMatch? {
      guard let range = folded.range(of: foldedQuery) else { return nil }
      let foldedStart = range.lowerBound.utf16Offset(in: folded)
      let foldedEnd = range.upperBound.utf16Offset(in: folded)
      guard foldedStart < foldedEnd,
        foldedEnd < foldedStartOffsets.count,
        foldedEnd < foldedEndOffsets.count
      else { return nil }

      let originalStart = foldedStartOffsets[foldedStart]
      let originalEnd = foldedEndOffsets[foldedEnd]
      guard originalEnd > originalStart,
        let characterStart = utf16Offsets.firstIndex(of: originalStart),
        let characterEnd = utf16Offsets.firstIndex(of: originalEnd),
        characterStart < characterEnd
      else { return nil }

      return OriginalMatch(
        location: originalStart,
        length: originalEnd - originalStart,
        characterRange: characterStart..<characterEnd
      )
    }

    func snippet(for match: OriginalMatch) -> String {
      let range = Self.snippetRange(for: match.characterRange, count: characters.count)
      let content = characters[range].map(Self.singleLine).joined()
      return Self.ellipsize(content, range: range, count: characters.count)
    }

    static func snippetRange(for match: Range<Int>, count: Int) -> Range<Int> {
      let maximumLength = 120
      guard count > maximumLength else { return 0..<count }

      let windowLength = maximumLength - 2
      var start = max(0, match.lowerBound - windowLength / 2)
      start = min(start, count - windowLength)
      var end = start + windowLength

      if match.lowerBound < start {
        start = match.lowerBound
        end = min(count, start + windowLength)
      }
      if match.upperBound > end {
        end = min(count, match.upperBound)
        start = max(0, end - windowLength)
      }
      return start..<end
    }

    static func ellipsize(_ content: String, range: Range<Int>, count: Int) -> String {
      let leading = range.lowerBound > 0 ? "…" : ""
      let trailing = range.upperBound < count ? "…" : ""
      return leading + content + trailing
    }

    private static func singleLine(_ character: Character) -> String {
      character.isNewline ? " " : String(character)
    }
  }

  private static func match(
    for note: Note,
    query foldedQuery: String
  ) -> WorkspaceSearchResult? {
    let displayTitle = note.displayTitle
    guard let title = FoldedText(displayTitle) else { return nil }

    if let titleMatch = title.firstMatch(of: foldedQuery) {
      let score: Int
      if title.folded == foldedQuery {
        score = 4
      } else if title.folded.hasPrefix(foldedQuery) {
        score = 3
      } else {
        score = 2
      }

      let metadata = WorkspaceSearchMatch(
        field: .title,
        location: titleMatch.location,
        length: titleMatch.length
      )
      return WorkspaceSearchResult(
        noteID: note.id,
        displayTitle: displayTitle,
        snippet: title.snippet(for: titleMatch),
        match: metadata,
        score: score
      )
    }

    let originalBody = note.body
    if originalBody.unicodeScalars.allSatisfy(\.isASCII),
      Self.fold(originalBody).range(of: foldedQuery) == nil
    {
      return nil
    }

    guard let body = FoldedText(originalBody),
      let bodyMatch = body.firstMatch(of: foldedQuery)
    else { return nil }
    let metadata = WorkspaceSearchMatch(
      field: .body,
      location: bodyMatch.location,
      length: bodyMatch.length
    )
    return WorkspaceSearchResult(
      noteID: note.id,
      displayTitle: displayTitle,
      snippet: body.snippet(for: bodyMatch),
      match: metadata,
      score: 1
    )
  }

  fileprivate static func fold(_ value: String) -> String {
    value.folding(
      options: [.caseInsensitive, .diacriticInsensitive],
      locale: Locale(identifier: "en_US_POSIX")
    )
  }
}

package struct WorkspaceSearchInput: Equatable, Sendable {
  package let notes: [Note]

  package init(_ notes: [Note]) {
    self.notes = notes
  }

  package static func == (lhs: Self, rhs: Self) -> Bool {
    guard lhs.notes.count == rhs.notes.count else { return false }
    if lhs.notes.withUnsafeBufferPointer({ left in
      rhs.notes.withUnsafeBufferPointer { left.baseAddress == $0.baseAddress }
    }) { return true }
    return zip(lhs.notes, rhs.notes).allSatisfy { left, right in
      left.id == right.id && left.modifiedAt == right.modifiedAt
        && sameText(left.title, right.title) && sameText(left.body, right.body)
    }
  }

  package static func sameText(_ lhs: String, _ rhs: String) -> Bool {
    var lhs = lhs
    var rhs = rhs
    return lhs.withUTF8 { left in
      rhs.withUTF8 { right in
        guard left.count == right.count else { return false }
        guard let leftBytes = left.baseAddress, let rightBytes = right.baseAddress,
          leftBytes != rightBytes
        else { return true }
        return memcmp(leftBytes, rightBytes, left.count) == 0
      }
    }
  }
}

package actor WorkspaceSearchIndex {
  private typealias FoldedText = WorkspaceSearchEngine.FoldedText
  private typealias OriginalMatch = WorkspaceSearchEngine.OriginalMatch

  private struct IndexedUnicode {
    private struct Offset {
      let folded: Range<Int>
      let original: Range<Int>
      let character: Int
    }

    let original: String
    let folded: String
    private let characterCount: Int
    private let offsets: [Offset]?

    init?(_ original: String) {
      self.original = original
      var foldedBytes: [UInt8] = []
      foldedBytes.reserveCapacity(original.utf8.count)
      var offsets: [Offset]? = []
      var originalPosition = 0
      var foldedPosition = 0
      var characterCount = 0
      var skippedCharacter = false

      for (index, character) in original.enumerated() {
        if index.isMultiple(of: 256), Task.isCancelled { return nil }
        let originalLength: Int
        let foldedLength: Int
        if let byte = character.asciiValue, byte != 10 || character != "\r\n" {
          originalLength = 1
          foldedLength = 1
          foldedBytes.append((65...90).contains(byte) ? byte + 32 : byte)
        } else {
          let source = String(character)
          let piece = WorkspaceSearchEngine.fold(source)
          originalLength = source.utf16.count
          foldedLength = piece.utf16.count
          foldedBytes.append(contentsOf: piece.utf8)
        }

        if foldedLength > 0, let count = offsets?.count,
          skippedCharacter || originalLength != 1 || foldedLength != 1
        {
          if count < 128 {
            offsets?.append(Offset(
              folded: foldedPosition..<(foldedPosition + foldedLength),
              original: originalPosition..<(originalPosition + originalLength),
              character: index
            ))
          } else {
            offsets = nil
          }
        }
        skippedCharacter = foldedLength == 0
        foldedPosition += foldedLength
        originalPosition += originalLength
        characterCount += 1
      }
      guard !Task.isCancelled else { return nil }
      self.folded = String(decoding: foldedBytes, as: UTF8.self)
      self.offsets = offsets
      self.characterCount = characterCount
    }

    func firstMatch(of query: String) -> OriginalMatch? {
      guard let range = folded.range(of: query) else { return nil }
      guard let offsets else {
        return FoldedText(original, fastASCII: true, isCancelled: { Task.isCancelled })?
          .firstMatch(of: query)
      }
      let lower = range.lowerBound.utf16Offset(in: folded)
      let upper = range.upperBound.utf16Offset(in: folded)
      guard lower < upper else { return nil }
      let start = Self.originalBoundary(lower, endingMatch: false, offsets: offsets)
      let end = Self.originalBoundary(upper, endingMatch: true, offsets: offsets)
      guard start.position < end.position, start.character < end.character else { return nil }
      return OriginalMatch(
        location: start.position, length: end.position - start.position,
        characterRange: start.character..<end.character
      )
    }

    func snippet(for match: OriginalMatch) -> String {
      let range = FoldedText.snippetRange(for: match.characterRange, count: characterCount)
      let start = original.index(original.startIndex, offsetBy: range.lowerBound)
      let end = original.index(start, offsetBy: range.count)
      let content = original[start..<end].map { $0.isNewline ? " " : String($0) }.joined()
      return FoldedText.ellipsize(content, range: range, count: characterCount)
    }

    private static func originalBoundary(
      _ position: Int, endingMatch: Bool, offsets: [Offset]
    ) -> (position: Int, character: Int) {
      var lower = 0
      var upper = offsets.count
      while lower < upper {
        let middle = lower + (upper - lower) / 2
        if offsets[middle].folded.lowerBound <= position {
          lower = middle + 1
        } else {
          upper = middle
        }
      }
      guard lower > 0 else { return (position, position) }
      let offset = offsets[lower - 1]
      if position == offset.folded.lowerBound {
        return (offset.original.lowerBound, offset.character)
      }
      if position < offset.folded.upperBound {
        return endingMatch
          ? (offset.original.upperBound, offset.character + 1)
          : (offset.original.lowerBound, offset.character)
      }
      let unitsAfterOffset = position - offset.folded.upperBound
      return (offset.original.upperBound + unitsAfterOffset, offset.character + 1 + unitsAfterOffset)
    }
  }

  private enum IndexedText {
    case ascii(original: String, folded: String)
    case unicode(IndexedUnicode)

    init?(_ original: String) {
      var original = original
      if original.withUTF8({ $0.allSatisfy { $0 < 128 && $0 != 13 } }) {
        self = .ascii(original: original, folded: original.lowercased())
      } else if let text = IndexedUnicode(original) {
        self = .unicode(text)
      } else {
        return nil
      }
    }

    var folded: String {
      switch self {
      case .ascii(_, let folded): folded
      case .unicode(let text): text.folded
      }
    }

    func firstMatch(of query: String, asciiQuery: Bool) -> OriginalMatch? {
      switch self {
      case .ascii(_, let folded):
        return Self.asciiMatch(in: folded, query: query, asciiQuery: asciiQuery)
      case .unicode(let text):
        return text.firstMatch(of: query)
      }
    }

    private static func asciiMatch(in folded: String, query: String, asciiQuery: Bool) -> OriginalMatch? {
      #if canImport(Darwin)
        if asciiQuery {
          var folded = folded
          var query = query
          return folded.withUTF8 { source in
            query.withUTF8 { target in
              guard let base = source.baseAddress,
                !target.isEmpty,
                let match = memmem(base, source.count, target.baseAddress, target.count)
              else { return nil }
              let start = UnsafeRawPointer(base).distance(to: UnsafeRawPointer(match))
              return OriginalMatch(
                location: start, length: target.count, characterRange: start..<(start + target.count)
              )
            }
          }
        }
      #endif
      guard let range = folded.range(of: query, options: asciiQuery ? .literal : []) else { return nil }
      let start = range.lowerBound.utf16Offset(in: folded)
      let end = range.upperBound.utf16Offset(in: folded)
      guard start < end else { return nil }
      return OriginalMatch(location: start, length: end - start, characterRange: start..<end)
    }

    func snippet(for match: OriginalMatch) -> String {
      switch self {
      case .ascii(let original, _):
        let count = original.utf8.count
        let range = FoldedText.snippetRange(for: match.characterRange, count: count)
        var original = original
        let content = original.withUTF8 { bytes in
          String(decoding: bytes[range].map { (10...12).contains($0) ? 32 : $0 }, as: UTF8.self)
        }
        return FoldedText.ellipsize(content, range: range, count: count)
      case .unicode(let text):
        return text.snippet(for: match)
      }
    }
  }

  private struct Document {
    let rawTitle: String
    let rawBody: String
    let displayTitle: String
    let title: IndexedText
    let body: IndexedText
  }

  private struct Candidate {
    let noteID: UUID
    let modifiedAt: Date
    let inputIndex: Int
    let score: Int
    let displayTitle: String
    let text: IndexedText
    let range: OriginalMatch

    var result: WorkspaceSearchResult {
      WorkspaceSearchResult(
        noteID: noteID,
        displayTitle: displayTitle,
        snippet: text.snippet(for: range),
        match: WorkspaceSearchMatch(
          field: score == 1 ? .body : .title,
          location: range.location,
          length: range.length
        ),
        score: score
      )
    }
  }

  private var documents: [UUID: Document] = [:]

  package init() {}

  package func search(
    query: String,
    in notes: [Note],
    limit: Int = 50
  ) -> [WorkspaceSearchResult] {
    guard limit > 0, !Task.isCancelled else { return [] }
    let foldedQuery = WorkspaceSearchEngine.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
    let asciiQuery = foldedQuery.utf8.allSatisfy { $0 < 128 }
    var candidates: [Candidate] = []
    candidates.reserveCapacity(min(limit, notes.count))
    var presentIDs: Set<UUID> = []
    presentIDs.reserveCapacity(notes.count)

    for (index, note) in notes.enumerated() {
      guard !Task.isCancelled, let document = document(for: note) else { return [] }
      presentIDs.insert(note.id)
      guard !foldedQuery.isEmpty else { continue }

      let text: IndexedText
      let range: OriginalMatch
      let score: Int
      if let titleMatch = document.title.firstMatch(of: foldedQuery, asciiQuery: asciiQuery) {
        text = document.title
        range = titleMatch
        score = text.folded == foldedQuery ? 4 : text.folded.hasPrefix(foldedQuery) ? 3 : 2
      } else if let bodyMatch = document.body.firstMatch(of: foldedQuery, asciiQuery: asciiQuery) {
        text = document.body
        range = bodyMatch
        score = 1
      } else {
        continue
      }
      candidates.append(
        Candidate(
          noteID: note.id, modifiedAt: note.modifiedAt, inputIndex: index, score: score,
          displayTitle: document.displayTitle, text: text, range: range
        )
      )
    }
    if documents.count != presentIDs.count {
      documents = documents.filter { presentIDs.contains($0.key) }
    }
    guard !Task.isCancelled else { return [] }

    candidates.sort { lhs, rhs in
      if lhs.score != rhs.score { return lhs.score > rhs.score }
      if lhs.modifiedAt != rhs.modifiedAt { return lhs.modifiedAt > rhs.modifiedAt }
      if lhs.noteID != rhs.noteID { return lhs.noteID < rhs.noteID }
      return lhs.inputIndex < rhs.inputIndex
    }
    var results: [WorkspaceSearchResult] = []
    results.reserveCapacity(min(limit, candidates.count))
    for candidate in candidates.prefix(limit) {
      guard !Task.isCancelled else { return [] }
      results.append(candidate.result)
    }
    return results
  }

  private func document(for note: Note) -> Document? {
    let existing = documents[note.id]
    let sameBody = existing.map { WorkspaceSearchInput.sameText($0.rawBody, note.body) } ?? false
    let sameTitle = existing.map { WorkspaceSearchInput.sameText($0.rawTitle, note.title) } ?? false
    if sameTitle, sameBody { return existing }

    let displayTitle = note.displayTitle
    let title = existing.flatMap {
      WorkspaceSearchInput.sameText($0.displayTitle, displayTitle) ? $0.title : nil
    } ?? IndexedText(displayTitle)
    let body = (sameBody ? existing?.body : nil) ?? IndexedText(note.body)
    guard let title, let body else { return nil }
    let document = Document(
      rawTitle: note.title, rawBody: note.body, displayTitle: displayTitle, title: title, body: body
    )
    documents[note.id] = document
    return document
  }
}
