import Foundation

/// Finds words the user replaced in dictated text and decides which are worth offering as
/// Vocabulary corrections. Everything is in memory except dismissed pairs and weak-pair counts.
public struct VocabularyEditSuggestion: Equatable, Sendable {
  public let heard: String
  public let meant: String
  public let noteID: UUID
  public let captureID: UUID
  /// Where `meant` stands in the note body that was checked, in UTF-16 units.
  public let range: NSRange
  public let heardIsOrdinaryWord: Bool
  public let existingEntryID: UUID?
}

/// One spelling of one entry, folded as the dictionary matches it.
public struct VocabularyLearnedSpelling: Codable, Hashable, Sendable {
  public let entryID: UUID
  public let alias: String

  public init(entryID: UUID, alias: String) {
    self.entryID = entryID
    self.alias = PersonalDictionaryText.normalized(alias)
  }
}

public struct VocabularyEditLearningState: Codable, Equatable, Sendable {
  public var dismissed: Set<String> = []
  /// Captures in which a weak pair was seen.
  public var sightings: [String: [UUID]] = [:]
  /// Spellings added by accepting a suggestion.
  public var learned: Set<VocabularyLearnedSpelling> = []
  public var typed: Set<VocabularyLearnedSpelling> = []

  public init() {}

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    dismissed = try values.decodeIfPresent(Set<String>.self, forKey: .dismissed) ?? []
    sightings = try values.decodeIfPresent([String: [UUID]].self, forKey: .sightings) ?? [:]
    learned = try values.decodeIfPresent(
      Set<VocabularyLearnedSpelling>.self, forKey: .learned
    ) ?? []
    typed = try values.decodeIfPresent(
      Set<VocabularyLearnedSpelling>.self, forKey: .typed
    ) ?? []
  }

  public static func key(heard: String, meant: String) -> String {
    heard.lowercased() + "\u{1F}" + meant.lowercased()
  }
}

public enum VocabularyEditDetector {
  public enum Strength: Equatable, Sendable { case strong, weak }

  public struct Candidate: Equatable, Sendable {
    public let heard: String
    public let meant: String
    public let range: NSRange
    public let strength: Strength
    public let heardIsOrdinaryWord: Bool
    public let existingEntryID: UUID?
  }

  private static let maximumWords = 3
  private static let maximumNoteWords = 20_000
  /// The diff's working memory grows with the square of this.
  private static let maximumChangedWords = 1_500
  private static let calendarWords: Set<String> = [
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january",
    "february", "march", "april", "may", "june", "july", "august", "september", "october",
    "november", "december", "today", "tomorrow", "yesterday", "tonight"
  ]

  /// `baseline` is the note body right after dictation was inserted at the `dictated` ranges;
  /// `edited` is the body after the user's own edits.
  public static func candidates(
    baseline: String,
    dictated: [NSRange],
    edited: String,
    entries: [PersonalDictionaryEntry],
    isKnownWord: (String) -> Bool
  ) -> [Candidate] {
    let old = words(in: baseline)
    let new = words(in: edited)
    guard old.count <= maximumNoteWords, new.count <= maximumNoteWords else { return [] }
    let inside = IndexSet(old.indices.filter { index in
      dictated.contains {
        old[index].range.location >= $0.location && NSMaxRange(old[index].range) <= NSMaxRange($0)
      }
    })
    guard !inside.isEmpty else { return [] }
    guard let hunks = hunks(old.map(\.core), new.map(\.core)) else { return [] }
    let changed = hunks.reduce(0) { $0 + inside.count(in: $1.old) }
    guard changed <= max(maximumWords, inside.count * 2 / 5) else { return [] }

    return hunks.compactMap { changedHunk in
      let hunk = wholeName(changedHunk, old: old, new: new, inside: inside)
      guard (1...maximumWords).contains(hunk.old.count), (1...maximumWords).contains(hunk.new.count),
        inside.contains(integersIn: hunk.old),
        let heardPhrase = phrase(old, hunk.old, in: baseline),
        let meantPhrase = phrase(new, hunk.new, in: edited),
        let (heard, meant) = withoutPossessives(heardPhrase, meantPhrase),
        let verdict = judge(
          heard: heard.text, meant: meant.text,
          meantStartsSentence: new[hunk.new.lowerBound].startsSentence,
          entries: entries, isKnownWord: isKnownWord
        )
      else { return nil }
      return Candidate(
        heard: heard.text, meant: meant.text, range: meant.range, strength: verdict.strength,
        heardIsOrdinaryWord: CompiledPersonalDictionary.isOrdinary(
          PersonalDictionaryText.normalized(heard.text), isOrdinaryWord: OrdinaryWords.system
        ),
        existingEntryID: verdict.entryID
      )
    }
  }

  /// Fixing one word of a capitalized name ("Devraj Menan") teaches the whole name, so the
  /// correction cannot fire on the single word elsewhere.
  private static func wholeName(
    _ hunk: (old: Range<Int>, new: Range<Int>), old: [Word], new: [Word], inside: IndexSet
  ) -> (old: Range<Int>, new: Range<Int>) {
    func isName(_ words: [Word], _ range: Range<Int>) -> Bool {
      !range.isEmpty && words[range].allSatisfy { $0.core.first?.isUppercase == true }
    }
    guard hunk.old.count == 1, hunk.new.count == 1, isName(old, hunk.old), isName(new, hunk.new)
    else { return hunk }
    let before = hunk.old.lowerBound - 1
    let newBefore = hunk.new.lowerBound - 1
    if before >= 0, newBefore >= 0, inside.contains(before), old[before].core == new[newBefore].core,
      old[before].core.count > 1, old[before].core.first?.isUppercase == true,
      !old[before].startsSentence, !old[before].endsClause {
      return (before..<hunk.old.upperBound, newBefore..<hunk.new.upperBound)
    }
    let after = hunk.old.upperBound
    let newAfter = hunk.new.upperBound
    if after < old.count, newAfter < new.count, inside.contains(after),
      old[after].core == new[newAfter].core, old[after].core.count > 1,
      old[after].core.first?.isUppercase == true, !old[hunk.old.lowerBound].endsClause {
      return (hunk.old.lowerBound..<(after + 1), hunk.new.lowerBound..<(newAfter + 1))
    }
    return hunk
  }

  /// "Versal's" fixed to "Vercel's" teaches "Vercel". A possessive on one side only is a
  /// grammar edit.
  private static func withoutPossessives(
    _ heard: (text: String, range: NSRange), _ meant: (text: String, range: NSRange)
  ) -> ((text: String, range: NSRange), (text: String, range: NSRange))? {
    func possessive(_ text: String) -> Bool {
      let lower = text.lowercased()
      return lower.hasSuffix("'s") || lower.hasSuffix("’s")
    }
    guard possessive(heard.text) == possessive(meant.text) else { return nil }
    guard possessive(meant.text) else { return (heard, meant) }
    func trimmed(_ phrase: (text: String, range: NSRange)) -> (text: String, range: NSRange) {
      (String(phrase.text.dropLast(2)),
       NSRange(location: phrase.range.location, length: phrase.range.length - 2))
    }
    return (trimmed(heard), trimmed(meant))
  }

  private static func judge(
    heard: String, meant: String, meantStartsSentence: Bool,
    entries: [PersonalDictionaryEntry], isKnownWord: (String) -> Bool
  ) -> (strength: Strength, entryID: UUID?)? {
    let heardLower = heard.lowercased()
    let meantLower = meant.lowercased()
    let heardLetters = heardLower.filter(\.isLetter)
    let meantLetters = meantLower.filter(\.isLetter)
    let heardExact = heard.filter { $0.isLetter || $0.isNumber }
    let meantExact = meant.filter { $0.isLetter || $0.isNumber }
    // A changed number is a different thing, and punctuation alone is not a mishearing.
    guard heard.filter(\.isNumber) == meant.filter(\.isNumber),
      heardExact != meantExact
        || heard.split(separator: " ").count != meant.split(separator: " ").count,
      heardLetters.count >= 2, meantLetters.count >= 3,
      !(heard + meant).contains(where: { "/@\\`<>{}[]=".contains($0) })
    else { return nil }
    let heardWords = words(in: heard).map(\.core)
    let meantWords = words(in: meant).map(\.core)
    guard !(heardWords + meantWords).contains(where: {
      calendarWords.contains($0.lowercased()) && heardLower != meantLower
    }) else { return nil }

    let entry = entries.first { $0.preferredForm.lowercased() == meantLower }
    if let entry, !entry.isEnabled { return nil }
    // Replacing one of the user's own terms, or a phrase another entry already corrects,
    // is a change of content or a collision.
    guard !entries.contains(where: { other in
      other.id != entry?.id
        && (other.preferredForm.lowercased() == heardLower
          || other.aliases.contains { $0.lowercased() == heardLower })
    }), entry?.aliases.contains(where: { $0.lowercased() == heardLower }) != true
    else { return nil }

    let unknownMeant = meantWords.contains { !isKnownWord($0) }
    let unknownHeard = heardWords.contains { !isKnownWord($0) }
    let capitalized = meant.contains(where: \.isUppercase)
    let distinctCapital = meantWords.contains { $0.dropFirst().contains(where: \.isUppercase) }
      || (!meantStartsSentence && meant.first?.isUppercase == true)

    if heardLower == meantLower || heardLetters == meantLetters {
      // Casing or spacing only.
      let internalCapital = meantWords.contains { $0.dropFirst().contains(where: \.isUppercase) }
      let titledPhrase = meantWords.count > 1 && unknownMeant
        && meantWords.allSatisfy { $0.first?.isUppercase == true }
      // "not" to "NOT" is emphasis.
      let emphasis = entry == nil && !unknownMeant && meant == meant.uppercased()
      guard !emphasis, distinctCapital, internalCapital || titledPhrase || entry != nil
      else { return nil }
      if heard == meant { return nil }
      return (.strong, entry?.id)
    }
    guard !isInflection(heardLetters, meantLetters), soundsAlike(heardLetters, meantLetters)
    else { return nil }

    if entry != nil { return (.strong, entry?.id) }
    // An ordinary lowercase word becoming an unlisted one ("changes", "Changelog") is as
    // likely a rewording, so it has to happen twice.
    let ordinaryHeard = !unknownHeard && heard.first?.isLowercase == true
    if unknownMeant, capitalized { return (ordinaryHeard ? .weak : .strong, nil) }
    if unknownHeard, distinctCapital { return (.strong, nil) }
    if distinctCapital, heard.first?.isLowercase == true { return (.weak, nil) }
    return nil
  }

  private static func isInflection(_ a: String, _ b: String) -> Bool {
    let (short, long) = a.count <= b.count ? (a, b) : (b, a)
    return long.hasPrefix(short)
      && ["s", "es", "d", "ed", "ing", "r", "er", "ly"].contains(String(long.dropFirst(short.count)))
  }

  static func soundsAlike(_ a: String, _ b: String) -> Bool {
    let left = Array(soundKey(a))
    let right = Array(soundKey(b))
    let longest = max(left.count, right.count)
    guard longest > 0, left.first == right.first else { return false }
    if longest <= 2 { return left == right }
    return Double(distance(left, right)) / Double(longest) <= 0.4
  }

  /// A coarse consonant skeleton: speech recognizers usually keep it when they miss a name.
  static func soundKey(_ letters: String) -> String {
    var text = letters.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US"))
    for (from, to) in [("ph", "f"), ("bh", "f"), ("ck", "k"), ("sh", "s"), ("ch", "k"),
                       ("th", "t"), ("gh", ""), ("ce", "se"), ("ci", "si"), ("cy", "sy")] {
      text = text.replacingOccurrences(of: from, with: to)
    }
    var key = ""
    for (offset, character) in text.enumerated() {
      let sound: Character?
      switch character {
      case "a", "e", "i", "o", "u", "y": sound = offset == 0 ? "a" : nil
      case "h", "w": sound = nil
      case "b", "p": sound = "p"
      case "f", "v": sound = "f"
      case "c", "k", "q", "g", "x": sound = "k"
      case "d", "t": sound = "t"
      case "s", "z", "j": sound = "s"
      default: sound = character
      }
      if let sound, key.last != sound { key.append(sound) }
    }
    return key
  }

  private static func distance(_ a: [Character], _ b: [Character]) -> Int {
    guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
    var row = Array(0...b.count)
    for i in 1...a.count {
      var diagonal = row[0]
      row[0] = i
      for j in 1...b.count {
        let above = row[j]
        row[j] = min(above + 1, row[j - 1] + 1, diagonal + (a[i - 1] == b[j - 1] ? 0 : 1))
        diagonal = above
      }
    }
    return row[b.count]
  }

  private struct Word {
    let core: String
    let range: NSRange
    let startsSentence: Bool
    let endsClause: Bool
  }

  /// Words without surrounding punctuation or Markdown markers.
  private static func words(in text: String) -> [Word] {
    var result: [Word] = []
    var startsSentence = true
    var index = text.startIndex
    var offset = 0
    while index < text.endIndex {
      if text[index].isWhitespace {
        if text[index].isNewline { startsSentence = true }
        offset += text[index].utf16.count
        index = text.index(after: index)
        continue
      }
      var end = index
      while end < text.endIndex, !text[end].isWhitespace { end = text.index(after: end) }
      let token = text[index..<end]
      let start = token.firstIndex(where: { $0.isLetter || $0.isNumber })
      if let start, let finalCharacter = token.lastIndex(where: { $0.isLetter || $0.isNumber }) {
        let core = token[start...finalCharacter]
        let tail = token[token.index(after: finalCharacter)...]
        result.append(Word(
          core: String(core),
          range: NSRange(
            location: offset + token[..<start].utf16.count, length: core.utf16.count
          ),
          startsSentence: startsSentence,
          endsClause: tail.contains { ".,;:!?".contains($0) }
        ))
        startsSentence = tail.contains { ".!?".contains($0) }
      }
      offset += token.utf16.count
      index = end
    }
    return result
  }

  private static func phrase(
    _ words: [Word], _ indices: Range<Int>, in text: String
  ) -> (text: String, range: NSRange)? {
    guard !indices.dropLast().contains(where: { words[$0].endsClause }) else { return nil }
    let start = words[indices.lowerBound].range.location
    let range = NSRange(
      location: start, length: NSMaxRange(words[indices.upperBound - 1].range) - start
    )
    guard let swiftRange = Range(range, in: text),
      !text[swiftRange].contains(where: \.isNewline)
    else { return nil }
    return (String(text[swiftRange]), range)
  }

  /// Nil when too much changed to be a correction.
  private static func hunks(
    _ old: [String], _ new: [String]
  ) -> [(old: Range<Int>, new: Range<Int>)]? {
    var prefix = 0
    while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
    var suffix = 0
    while suffix < old.count - prefix, suffix < new.count - prefix,
      old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
      suffix += 1
    }
    let oldWindow = old[prefix..<(old.count - suffix)]
    let newWindow = new[prefix..<(new.count - suffix)]
    guard oldWindow.count + newWindow.count <= maximumChangedWords else { return nil }
    var removed = Set<Int>()
    var inserted = Set<Int>()
    for change in Array(newWindow).difference(from: Array(oldWindow)) {
      switch change {
      case .remove(let offset, _, _): removed.insert(prefix + offset)
      case .insert(let offset, _, _): inserted.insert(prefix + offset)
      }
    }
    var result: [(old: Range<Int>, new: Range<Int>)] = []
    var i = 0
    var j = 0
    while i < old.count || j < new.count {
      let startI = i
      let startJ = j
      while removed.contains(i) || inserted.contains(j) {
        if removed.contains(i) { i += 1 } else { j += 1 }
      }
      if i == startI && j == startJ {
        i += 1
        j += 1
      } else {
        result.append((startI..<i, startJ..<j))
      }
    }
    return result
  }
}

/// The interface the app calls. It holds recent dictations and computes suggestions off the
/// main thread. Nothing changes the dictionary until `accept`.
public actor VocabularyEditLearner {
  private struct Watch {
    let captureID: UUID
    let noteID: UUID
    let baseline: String
    let dictated: [NSRange]
  }

  public struct Acceptance: Equatable, Sendable {
    public let entryID: UUID
    public let alias: String
    public let createdEntry: Bool
    /// False when the entry already had this correction, so undo must leave it alone.
    public let addedAlias: Bool
  }

  private static let maximumWatches = 8
  private static let maximumStored = 500
  private let store: PersonalDictionaryStore
  private let stateURL: URL
  private let isKnownWord: @Sendable (String) -> Bool
  private var watches: [Watch] = []
  private var loaded: VocabularyEditLearningState?

  public init(
    store: PersonalDictionaryStore, isKnownWord: @escaping @Sendable (String) -> Bool
  ) {
    self.store = store
    stateURL = Self.stateFileURL(store)
    self.isKnownWord = isKnownWord
  }

  /// The macOS word list, proper names included: a name the list knows is not a mishearing.
  public static func systemWordList(
    url: URL = URL(fileURLWithPath: "/usr/share/dict/words")
  ) -> @Sendable (String) -> Bool {
    OrdinaryWords.list(url: url, includingProperNames: true)
  }

  public func watch(captureID: UUID, noteID: UUID, body: String, dictated: [NSRange]) {
    watches.removeAll { $0.noteID == noteID }
    watches.append(Watch(captureID: captureID, noteID: noteID, baseline: body, dictated: dictated))
    if watches.count > Self.maximumWatches { watches.removeFirst() }
  }

  /// Call when something other than the user's own editing changed the note.
  public func drop(noteID: UUID) {
    watches.removeAll { $0.noteID == noteID }
  }

  /// The suggestions that stand for this note now. An earlier one that is absent is withdrawn.
  public func suggestions(noteID: UUID, body: String) async -> [VocabularyEditSuggestion] {
    guard let watch = watches.first(where: { $0.noteID == noteID }),
      let entries = try? await store.snapshot().entries
    else { return [] }
    let candidates = VocabularyEditDetector.candidates(
      baseline: watch.baseline, dictated: watch.dictated, edited: body, entries: entries,
      isKnownWord: isKnownWord
    )
    guard !candidates.isEmpty else { return [] }
    var state = state()
    let previous = state
    let result = candidates.compactMap { candidate -> VocabularyEditSuggestion? in
      let key = VocabularyEditLearningState.key(heard: candidate.heard, meant: candidate.meant)
      guard !state.dismissed.contains(key) else { return nil }
      if candidate.strength == .weak {
        var seen = state.sightings[key] ?? []
        if !seen.contains(watch.captureID),
          state.sightings[key] != nil || state.sightings.count < Self.maximumStored {
          seen.append(watch.captureID)
          state.sightings[key] = Array(seen.suffix(2))
        }
        guard seen.count >= 2 else { return nil }
      }
      return VocabularyEditSuggestion(
        heard: candidate.heard, meant: candidate.meant, noteID: noteID,
        captureID: watch.captureID, range: candidate.range,
        heardIsOrdinaryWord: candidate.heardIsOrdinaryWord,
        existingEntryID: candidate.existingEntryID
      )
    }
    if state != previous { save(state) }
    return result
  }

  public func accept(_ suggestion: VocabularyEditSuggestion) async throws -> Acceptance {
    try await add(suggestion)
  }

  private func add(_ suggestion: VocabularyEditSuggestion) async throws -> Acceptance {
    let entries = try await store.snapshot().entries
    if var entry = entries.first(where: {
      $0.preferredForm.lowercased() == suggestion.meant.lowercased()
    }) {
      let added = !entry.aliases.contains {
        $0.lowercased() == suggestion.heard.lowercased()
      }
      if added {
        entry.aliases.append(suggestion.heard)
        try rememberLearned(entryID: entry.id, alias: suggestion.heard)
        try await store.upsert(entry)
      }
      return Acceptance(
        entryID: entry.id, alias: suggestion.heard, createdEntry: false, addedAlias: added
      )
    }
    let entry = PersonalDictionaryEntry(
      preferredForm: suggestion.meant, aliases: [suggestion.heard], origin: .suggested
    )
    try rememberLearned(entryID: entry.id, alias: suggestion.heard)
    try await store.upsert(entry)
    return Acceptance(
      entryID: entry.id, alias: suggestion.heard, createdEntry: true, addedAlias: true
    )
  }

  public func undo(_ acceptance: Acceptance) async throws {
    guard acceptance.addedAlias, var entry = try await store.snapshot().entries.first(where: {
      $0.id == acceptance.entryID
    }) else { return }
    entry.aliases.removeAll { $0 == acceptance.alias }
    if acceptance.createdEntry, entry.aliases.isEmpty {
      try await store.delete(id: entry.id)
    } else {
      try await store.upsert(entry)
    }
    var state = state()
    state.learned.remove(.init(entryID: acceptance.entryID, alias: acceptance.alias))
    save(state)
  }

  public func dismiss(_ suggestion: VocabularyEditSuggestion) {
    var state = state()
    let key = VocabularyEditLearningState.key(heard: suggestion.heard, meant: suggestion.meant)
    state.sightings[key] = nil
    state.dismissed.insert(key)
    save(state)
  }

  public func dismissedCount() -> Int { state().dismissed.count }

  public func learnedSpellings() -> Set<VocabularyLearnedSpelling> {
    state().learned
  }

  public func replacementPolicy() -> VocabularyEditLearningState {
    state()
  }

  public static func replacementPolicy(store: PersonalDictionaryStore) -> VocabularyEditLearningState {
    readState(at: stateFileURL(store))
  }

  public func recordAliasChanges(
    typed: Set<String>, removed: Set<String>, entryID: UUID, origin: PersonalDictionaryOrigin
  ) throws {
    let typedSpellings = Set(typed.map { VocabularyLearnedSpelling(entryID: entryID, alias: $0) })
    let removedSpellings = Set(removed.map { VocabularyLearnedSpelling(entryID: entryID, alias: $0) })
    let previous = state()
    var updated = previous
    updated.learned.subtract(typedSpellings)
    updated.learned.subtract(removedSpellings)
    updated.typed.subtract(removedSpellings)
    if origin == .suggested { updated.typed.formUnion(typedSpellings) }
    if updated != previous { try persist(updated) }
  }

  private func rememberLearned(entryID: UUID, alias: String) throws {
    let spelling = VocabularyLearnedSpelling(entryID: entryID, alias: alias)
    var updated = state()
    updated.typed.remove(spelling)
    updated.learned.insert(spelling)
    try persist(updated)
  }

  public func clearDismissed() {
    var state = state()
    state.dismissed = []
    save(state)
  }

  private func state() -> VocabularyEditLearningState {
    if let loaded { return loaded }
    let state = Self.readState(at: stateURL)
    loaded = state
    return state
  }

  private static func stateFileURL(_ store: PersonalDictionaryStore) -> URL {
    store.fileURL.deletingLastPathComponent().appendingPathComponent("vocabulary-learning.json")
  }

  private static func readState(at url: URL) -> VocabularyEditLearningState {
    (try? Data(contentsOf: url)).flatMap {
      try? JSONDecoder().decode(VocabularyEditLearningState.self, from: $0)
    } ?? VocabularyEditLearningState()
  }

  private func save(_ state: VocabularyEditLearningState) {
    try? persist(state)
  }

  private func persist(_ state: VocabularyEditLearningState) throws {
    try FileManager.default.createDirectory(
      at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o600], ofItemAtPath: stateURL.path)
    loaded = state
  }
}
