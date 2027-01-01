import Foundation

struct SpokenTopicRouting {
  struct Thought: Sendable {
    let start: Int
    let destination: UUID?
    fileprivate let original: String
    fileprivate let corrected: String
    fileprivate let standalone: String

    func insertionText(for raw: String, startsOutput: Bool) -> String? {
      guard original.utf8.elementsEqual(raw.utf8) else { return nil }
      return startsOutput ? standalone : corrected
    }
  }

  enum Result {
    case absent
    case contested
    case thoughts([Thought])
  }

  private struct Cue {
    let start: Int
    let marker: Int
    let name: Int
    let end: Int?
    let body: Int?
  }

  private struct Title {
    let id: UUID
    let text: String
    let words: [String]
  }

  private static let fillers: Set<String> = [
    "uh", "um", "umm", "er", "ah", "so", "yeah", "okay", "ok", "well", "basically", "essentially", "like",
    "hey", "hi", "alright", "anyway",
  ]
  private static let transitions: Set<String> = ["and", "also", "then", "but", "now", "separately", "plus", "so"]
  private static let ordinals: Set<String> = [
    "first", "firstly", "next", "second", "secondly", "third", "thirdly", "lastly", "finally",
  ]
  private static let prepositions: Set<String> = ["for", "about", "regarding"]
  private static let subjects: Set<String> = [
    "i", "i'm", "i've", "i'll", "i'd", "we", "we're", "we've", "we'll", "we'd", "you", "they", "he", "she",
  ]
  private static let openers: Set<String> = [
    "i", "i'm", "i've", "i'll", "we", "we're", "we've", "we'll", "it", "it's", "there", "there's",
    "my", "our", "you", "they", "he", "she", "please", "let's", "need", "remember", "try", "saying", "that",
    "can", "could", "should", "would", "do", "record", "study", "the",
  ]
  private static let genericNames: Set<String> = [
    "the", "my", "our", "a", "an", "this", "that", "me", "you", "today", "tomorrow", "now",
    "note", "notes", "ideas", "list", "page", "project", "work", "side", "inbox",
  ]
  private static let dependentCueOpeners: Set<String> = [
    "reference", "context", "clarity", "comparison", "completeness", "consistency", "brevity",
    "safety", "convenience", "emphasis", "precision", "accuracy", "privacy", "security",
  ]
  private static let dependentReferences: Set<String> = [
    "it", "its", "itself", "they", "them", "their", "theirs", "themselves",
    "he", "him", "his", "she", "her", "hers", "this", "that", "these", "those",
    "both", "each", "either", "neither", "same", "former", "latter", "above", "aforementioned",
  ]
  private static let school = ["school", "schoolwork", "school work"]
  private static let computing = ["cs", "computer science"]
  private let source: NSString
  private let tokens: [TopicWord]
  private let candidates: [DictationRoutingCandidate]

  private var hasFalseStart: Bool {
    tokens.prefix(3).map(\.lowered) == ["i'm", "so", "for"]
  }

  init(_ text: String, candidates: [DictationRoutingCandidate]) {
    source = text as NSString
    tokens = TopicSegmenter.words(in: text)
    self.candidates = candidates
  }

  func parse(hostChunks: [String]) -> Result {
    guard let first = cue(at: 0) else { return leadingCommandWithUnresolvedCue(in: hostChunks) }
    if first.body == first.end, first.end != nil {
      switch TopicCorrectionDetector.directive(in: source as String, candidates: candidates, inboxID: nil) {
      case .none: break
      default: return leadingCommandWithUnresolvedCue(in: hostChunks)
      }
    }
    guard let (cues, subordinate) = cues(after: first) else { return .contested }
    if hasFalseStart, cues.count < 2 { return .contested }
    let titles = self.titles
    var thoughts: [Thought] = []
    for (index, cue) in cues.enumerated() {
      let end = index + 1 < cues.count ? cues[index + 1].start : tokens.count
      guard let thought = thought(cue, endingAt: end, titles: titles, subordinate: subordinate)
      else { return .contested }
      thoughts.append(thought)
    }
    return .thoughts(thoughts)
  }

  private func cues(after first: Cue) -> (cues: [Cue], subordinate: Set<Int>)? {
    var cues = [first]
    var subordinate: Set<Int> = []
    var cursor = first.body ?? first.name + 1
    while cursor < tokens.count {
      let before = gap(at: cursor)
      let word = tokens[cursor].lowered
      let separated = Self.transitions.contains(word) || before.contains(where: { ",.;!?—–\n\r".contains($0) })
      if separated || word == "on" || Self.prepositions.contains(word),
        let next = cue(at: cursor), separated || isRunOnTransition(next)
      {
        if !separated, let subject = subordinateSubject(of: next) {
          subordinate.insert(subject)
          cursor += 1
          continue
        }
        guard cues.count < DictationFilingPlan.maximumCutChunkCount else { return nil }
        cues.append(next)
        cursor = next.body ?? next.name + 1
      } else {
        cursor += 1
      }
    }
    return (cues, subordinate)
  }

  private var titles: [Title] {
    candidates.compactMap { candidate in
      let title = Self.normalized(candidate.destination.title)
      guard !title.isEmpty, title != "inbox" else { return nil }
      return Title(id: candidate.destination.noteID, text: title, words: title.split(separator: " ").map(String.init))
    }
  }

  func titleFramedDestination() -> UUID? {
    guard tokens.count >= 3, TopicCorrectionDetector.signal(in: tokens) == .none,
      !(source as String).contains(";"), TopicSegmenter.markerCutTokenIndexes(in: tokens).isEmpty,
      case .none = TopicCorrectionDetector.directive(in: source as String, candidates: candidates, inboxID: nil)
    else { return nil }
    let titles = self.titles
    guard !titles.isEmpty else { return nil }
    let leading = leadingTitle(titles)
    let trailing = trailingTitle(titles)
    switch (leading, trailing) {
    case (let id?, nil), (nil, let id?): return id
    case (let first?, let second?): return first == second ? first : nil
    default: return nil
    }
  }

  private func titleID(for phrase: String, in titles: [Title]) -> UUID? {
    let words = phrase.split(separator: " ")
    guard !Self.genericNames.contains(phrase), !Self.idiomOpeners.contains(String(words.first ?? "")) else { return nil }
    let spoken = Self.canonical(phrase)
    let exact = titles.filter { Self.canonical($0.text) == spoken }
    let match: UUID?
    if !exact.isEmpty {
      match = exact.count == 1 ? exact[0].id : nil
    } else {
      match = Self.closestTitle(to: phrase, in: titles)
    }
    guard let match else { return nil }
    let keys = phrase.split(separator: " ").map { Self.stemKeys(Self.canonical(String($0))) }
    let sibling = titles.contains { other in
      guard other.id != match else { return false }
      let otherKeys = other.words.map { Self.stemKeys(Self.canonical($0)) }
      return keys.allSatisfy { key in otherKeys.contains { !$0.isDisjoint(with: key) } }
    }
    return sibling ? nil : match
  }

  struct LeadingCueShortlist: Equatable, Sendable {
    let noteIDs: [UUID]
    let hasPayload: Bool
  }

  /// A bounded sibling/near-title shortlist for the one unresolved shape the rules
  /// can name without selecting: a single leading `for X` thought. It is review
  /// metadata only, so the caller keeps its own abstention and never files.
  func unresolvedForCueShortlist() -> LeadingCueShortlist? {
    guard !hasFalseStart, let first = cue(at: 0), first.marker < tokens.count,
      tokens[first.marker].lowered == "for", first.end == nil, first.body == nil,
      let cues = cues(after: first)?.cues, cues.count == 1,
      TopicCorrectionDetector.signal(in: tokens) == .none,
      TopicSegmenter.markerCutTokenIndexes(in: tokens).isEmpty,
      DictationFilingPlan.sentenceCuts(in: source as String).isEmpty,
      !Self.containsQuotation(source as String),
      !Self.mentionsNegation(tokens),
      !Self.hasUncuedRestart(tokens.map(\.lowered))
    else { return nil }
    let nameEnd = topicEnd(from: first.name, until: tokens.count)
    let name = phrase(first, nameEnd)
    let words = tokens[first.name..<nameEnd].map(\.lowered)
    if nameEnd < tokens.count {
      let payloadStart = tokens[nameEnd].start
      let payload = source.substring(with: NSRange(location: payloadStart, length: source.length - payloadStart))
      guard case .none = TopicCorrectionDetector.directive(in: payload, candidates: candidates, inboxID: nil)
      else { return nil }
    }
    guard !name.isEmpty, !words.isEmpty, !Self.genericNames.contains(name),
      !words.contains("or"), words != ["moving", "on"],
      !Self.isTemporalFragment(name),
      !Self.idiomOpeners.contains(words[0]),
      !words.contains(where: { Self.idiomWords.contains($0) })
    else { return nil }
    let titles = self.titles
    guard Self.extendedTitleSiblings(of: name, in: titles).isEmpty,
      separatedTitleEnds(first, until: tokens.count, titles: titles).ambiguous == nil
    else { return nil }
    let scored = titles.map { title in
      (title, Self.resemblance(of: name, to: title), Self.sharesStem(words, with: title))
    }
    let plausible = scored.filter { $0.1 > 0 || $0.2 }
    guard (2...4).contains(plausible.count),
      Set(plausible.map(\.0.text)).count == plausible.count
    else { return nil }
    let ranked = plausible.sorted { lhs, rhs in
      if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
      if lhs.0.text != rhs.0.text { return lhs.0.text < rhs.0.text }
      return lhs.0.id.uuidString < rhs.0.id.uuidString
    }
    return LeadingCueShortlist(noteIDs: ranked.map(\.0.id), hasPayload: nameEnd < tokens.count)
  }

  private static let negations: Set<String> = [
    "no", "not", "never", "without", "except", "nor", "nothing", "none", "neither", "dont", "doesnt",
    "didnt", "isnt", "arent", "wasnt", "werent", "cant", "cannot", "wont", "shouldnt", "wouldnt",
    "couldnt",
  ]

  private static func mentionsNegation(_ tokens: [TopicWord]) -> Bool {
    tokens.contains { token in
      let lowered = token.lowered.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
      return negations.contains(lowered)
    }
  }

  private static func sharesStem(_ words: [String], with title: Title) -> Bool {
    let spoken = words.map { stemKeys(canonical($0)) }
    guard !spoken.isEmpty else { return false }
    return title.words.contains { word in
      let key = canonical(word)
      guard key.count >= 2, !titleFunctionWords.contains(key), !weakTitleWords.contains(key) else { return false }
      let keys = stemKeys(key)
      return spoken.contains { !$0.isDisjoint(with: keys) }
    }
  }

  private static let greetingWords: Set<String> = ["hey", "hi", "hello", "dear", "yo"]

  private static let signOffWords: Set<String> = [
    "thanks", "thank", "you", "please", "cheers", "regards", "sincerely", "love", "best", "bye", "hi", "hello",
    "hey", "dear", "sorry", "ok", "okay", "yes", "no", "sir", "ma'am",
  ]

  private static let titleFunctionWords: Set<String> = [
    "the", "my", "our", "a", "an", "this", "that", "me", "you", "and", "of", "or", "to", "in", "on", "for", "now",
    "today", "tomorrow", "is", "it", "at", "up",
  ]

  private static func stemKeys(_ word: String) -> Set<String> {
    var keys: Set<String> = [word, stem(word)]
    if word.count > 3 {
      if ["ses", "xes", "zes", "ches", "shes"].contains(where: { word.hasSuffix($0) }) {
        keys.insert(String(word.dropLast(2)))
      }
      if word.hasSuffix("s") { keys.insert(String(word.dropLast())) }
    }
    return keys
  }

  private func restNamesAnotherNote(_ range: Range<Int>, matched: UUID, titles: [Title]) -> Bool {
    var spoken: Set<String> = []
    for token in tokens[range] { spoken.formUnion(Self.stemKeys(Self.canonical(token.lowered))) }
    if spoken.contains("inbox") { return true }
    for title in titles where title.id != matched {
      for word in title.words {
        let key = Self.canonical(word)
        if key.count >= 2, !Self.titleFunctionWords.contains(key), !Self.stemKeys(key).isDisjoint(with: spoken) {
          return true
        }
      }
    }
    return false
  }

  private func leadingTitle(_ titles: [Title]) -> UUID? {
    var start = 0
    while start < tokens.count, Self.fillers.contains(tokens[start].lowered) || ["the", "my"].contains(tokens[start].lowered) {
      start += 1
    }
    var found: (length: Int, id: UUID)?
    guard !tokens[0..<start].contains(where: { Self.greetingWords.contains($0.lowered) }) else { return nil }
    guard tokens.count - start - 1 >= 1 else { return nil }
    for length in 1...min(4, tokens.count - start - 1) {
      let end = start + length
      let phrase = tokens[start..<end].map(\.lowered).joined(separator: " ")
      guard let id = titleID(for: phrase, in: titles) else { continue }
      guard !(start + 1..<end).contains(where: { gap(at: $0).contains(where: { ",:—–".contains($0) }) }) else { continue }
      guard gap(at: end).contains(where: { ",:—–".contains($0) }) else { continue }
      if let previous = found, previous.id != id { return nil }
      found = (length, id)
    }
    guard let found, tokens.count - start - found.length >= 2,
      !["or", "and", "but", "then", "nor", "note"].contains(tokens[start + found.length].lowered),
      !restNamesAnotherNote((start + found.length)..<tokens.count, matched: found.id, titles: titles)
    else {
      return nil
    }
    return found.id
  }

  private func trailingTitle(_ titles: [Title]) -> UUID? {
    var found: (index: Int, id: UUID)?
    guard tokens.count - 3 >= 1 else { return nil }
    for length in 1...min(4, tokens.count - 3) {
      let index = tokens.count - length
      guard gap(at: index).contains(where: { ",:—–".contains($0) }) else { continue }
      guard !tokens[max(0, index - 3)..<index].contains(where: { Self.signOffWords.contains($0.lowered) }) else { continue }
      let phrase = tokens[index...].map(\.lowered).joined(separator: " ")
      guard let id = titleID(for: phrase, in: titles) else { continue }
      if let previous = found, previous.id != id { return nil }
      found = (index, id)
    }
    guard let found, !restNamesAnotherNote(0..<found.index, matched: found.id, titles: titles) else { return nil }
    return found.id
  }

  private func leadingCommandWithUnresolvedCue(in chunks: [String]) -> Result {
    guard let start = leadingCommandTransition(in: chunks),
      tokens[start].lowered == "separately", start + 1 < tokens.count,
      Self.prepositions.contains(tokens[start + 1].lowered),
      gap(at: start + 1).trimmingCharacters(in: .whitespacesAndNewlines) == ",",
      let next = cue(at: start), next.name == start + 2,
      !Self.genericNames.contains(tokens[next.name].lowered),
      !Self.dependentCueOpeners.contains(tokens[next.name].lowered)
    else { return .absent }
    let head = source.substring(to: tokens[start].separatorStart)
    let body = topicEnd(from: next.name, until: tokens.count)
    guard body < tokens.count,
      [",", ":"].contains(gap(at: body).trimmingCharacters(in: .whitespacesAndNewlines)),
      !Self.hasDependentReference(tokens[next.name...]),
      !Self.containsQuotation(head),
      TopicCorrectionDetector.signal(in: Array(tokens[..<start])) == .none,
      case .explicit(let target, let payload) = TopicCorrectionDetector.directive(
        in: head, candidates: candidates, inboxID: nil, leadingDelimitedCommandOnly: true
      ),
      TopicSegmenter.additionalClause(in: payload) == nil
    else { return .absent }

    let payloadWords = TopicSegmenter.words(in: payload).map(\.lowered)
    let nameStart = tokens[next.name].start
    let titles = self.titles
    guard !Self.hasUncuedRestart(payloadWords),
      titles.contains(where: { $0.id == target }),
      let unresolved = thought(next, endingAt: tokens.count, titles: titles, unresolvedCueOnly: true),
      TopicSegmenter.hasIndependentTopic(
        source.substring(from: nameStart), payloadStart: tokens[body].start - nameStart, after: payload
      )
    else { return .absent }
    let insertion = chunks.count == 1 ? String(head.dropLast()) + "." : head
    return .thoughts([
      Thought(start: 0, destination: target, original: head, corrected: insertion, standalone: insertion),
      unresolved,
    ])
  }

  private func leadingCommandTransition(in chunks: [String]) -> Int? {
    if chunks.count == 2, let terminal = chunks[0].last, ".!?".contains(terminal) {
      let cut = chunks[0].utf16.count
      return tokens.firstIndex { $0.separatorStart == cut }
    }
    guard chunks.count == 1 else { return nil }
    let markers = tokens.indices.filter { tokens[$0].lowered == "separately" }
    guard markers.count == 1, let start = markers.first, start > 0,
      gap(at: start).trimmingCharacters(in: .whitespacesAndNewlines) == ",",
      DictationFilingPlan.isSafeCut(tokens[start].separatorStart, in: chunks[0])
    else { return nil }
    return start
  }

  private static func hasDependentReference(_ tokens: ArraySlice<TopicWord>) -> Bool {
    tokens.contains { token in
      guard let apostrophe = token.lowered.firstIndex(of: "'") else {
        return dependentReferences.contains(token.lowered)
      }
      return dependentReferences.contains(String(token.lowered[..<apostrophe]))
    }
  }

  private func isRunOnTransition(_ cue: Cue) -> Bool {
    if cue.body != nil { return true }
    guard cue.name + 1 < tokens.count else { return false }
    let body = topicEnd(from: cue.name, until: tokens.count)
    return ["i", "i'm", "i've", "i'll", "we", "we're", "we've", "there's"].contains(tokens[body].lowered)
  }

  /// The subject of a short `before`, `after` or `because` clause that ends its sentence. It opens no new thought.
  private func subordinateSubject(of cue: Cue) -> Int? {
    guard cue.body == nil, cue.name + 1 < tokens.count else { return nil }
    let subject = topicEnd(from: cue.name, until: tokens.count)
    guard subject > cue.name + 1,
      ["i", "i'm", "i've", "i'll", "we", "we're", "we've"].contains(tokens[subject].lowered),
      ["before", "after", "because"].contains(tokens[subject - 1].lowered)
    else { return nil }
    var end = subject + 1
    while end < tokens.count, !gap(at: end).contains(where: { ".!?".contains($0) }) { end += 1 }
    // A verb and at most one more word; anything longer may be a clause of its own.
    let clause = (subject + 1)..<end
    guard (1...2).contains(clause.count),
      ((cue.name + 1)..<end).allSatisfy({ gap(at: $0).allSatisfy(\.isWhitespace) }),
      clause.dropFirst().allSatisfy({ index in
        let word = tokens[index].lowered
        return !TopicSegmenter.possibleActions.contains(word) && !Self.transitions.contains(word)
          && !Self.subjects.contains(word)
      })
    else { return nil }
    return subject
  }

  private func cue(at start: Int) -> Cue? {
    var index = start == 0 && hasFalseStart ? 2 : start
    while index < tokens.count,
      Self.fillers.contains(tokens[index].lowered) || Self.transitions.contains(tokens[index].lowered)
        || start == 0 && tokens[index].lowered == "hmm"
        || (Self.ordinals.contains(tokens[index].lowered) && index + 1 < tokens.count
          && Self.prepositions.contains(tokens[index + 1].lowered))
    { index += 1 }
    guard index < tokens.count else { return nil }
    let word = tokens[index].lowered
    if Self.prepositions.contains(word) {
      let marker = index
      index += 1
      while index < tokens.count,
        Self.fillers.contains(tokens[index].lowered) || [word, "my", "the"].contains(tokens[index].lowered)
      { index += 1 }
      guard index < tokens.count,
        word != "for" || !["example", "instance", "now", "that"].contains(tokens[index].lowered)
      else { return nil }
      if tokens[index].lowered.first?.isNumber == true, isQuantityPhrase(from: index) { return nil }
      return Cue(start: start, marker: marker, name: index, end: nil, body: nil)
    }
    if word == "on", index + 2 < tokens.count, ["my", "the"].contains(tokens[index + 1].lowered) {
      let name = index + 2
      if let side = (name..<min(tokens.count, name + 7)).first(where: { tokens[$0].lowered == "side" }),
        side > name
      {
        return Cue(start: start, marker: index, name: name, end: side, body: side + 1)
      }
    }
    for end in (index + 1)..<min(tokens.count, index + 7) {
      let separator = gap(at: end)
      if separator.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(":"),
        !tokens[end - 1].lowered.allSatisfy(\.isNumber)
      {
        return Cue(start: start, marker: index, name: index, end: end, body: end)
      }
      if !separator.allSatisfy(\.isWhitespace) { break }
    }
    return nil
  }

  private static let quantityWords: Set<String> = [
    "minute", "minutes", "min", "mins", "hour", "hours", "hr", "hrs", "second", "seconds",
    "day", "days", "week", "weeks", "month", "months", "year", "years", "night", "nights",
    "morning", "mornings", "evening", "evenings", "time", "times", "a", "an", "per", "every", "each",
    "daily", "weekly", "about", "around", "roughly", "approximately", "total", "at", "least", "most",
    "or", "to", "and", "so", "half",
  ]

  private static let dayParts: Set<String> = ["morning", "afternoon", "evening", "night", "yesterday"]

  static func isTemporalFragment(_ name: String) -> Bool {
    TopicSegmenter.deadlines.contains(name) || dayParts.contains(name)
  }

  private func isQuantityPhrase(from index: Int) -> Bool {
    var cursor = index
    while cursor < tokens.count {
      if cursor > index, gap(at: cursor).contains(where: { ".!?;\n\r".contains($0) }) { break }
      let word = tokens[cursor].lowered
      guard word.first?.isNumber == true || Self.quantityWords.contains(word) else { return false }
      cursor += 1
    }
    return true
  }

  private func thought(
    _ cue: Cue, endingAt end: Int, titles: [Title], unresolvedCueOnly: Bool = false, subordinate: Set<Int> = []
  ) -> Thought? {
    guard cue.name + 1 < end else { return nil }
    let isForCue = cue.end == nil && tokens[cue.marker].lowered == "for"
    let titleEnds = isForCue ? separatedTitleEnds(cue, until: end, titles: titles) : (named: nil, ambiguous: nil)
    let family = isForCue ? sharedFirstWordTitles(cue, titles: titles) : []
    let fullEnd = isForCue && titleEnds.named == nil && titleEnds.ambiguous == nil
      ? independentTitleEnd(cue, until: end, titles: family.isEmpty ? titles : family) : nil
    let nameEnd = cue.end ?? titleEnds.named ?? titleEnds.ambiguous ?? fullEnd ?? topicEnd(from: cue.name, until: end)
    let body = cue.body ?? nameEnd
    guard nameEnd > cue.name, body < end else { return nil }
    var name = phrase(cue, nameEnd)
    let start = cue.start == 0 ? 0 : tokens[cue.start].separatorStart
    let limit = end == tokens.count ? source.length : tokens[end].separatorStart
    let text = source.substring(with: NSRange(location: start, length: limit - start))
    let spokenWords = Array(tokens[body..<end])
    let spokenContent = spokenWords.map(\.lowered).filter { !Self.fillers.contains($0) }
    let restartWords = (body..<end).filter { !subordinate.contains($0) }.map { tokens[$0].lowered }
    let prefaced = cue.start == 0 && hasFalseStart
    if prefaced, !["i", "i'm", "i've", "i'll", "we", "we're", "we've"].contains(spokenContent.first ?? "") {
      return nil
    }
    guard !Self.containsQuotation(text),
      !Self.hasUncuedRestart(restartWords.filter { !Self.fillers.contains($0) }, raw: restartWords),
      TopicCorrectionDetector.signal(in: Array(tokens[cue.start..<end])) == .none,
      !["or", "and"].contains(spokenWords[0].lowered),
      !(["that", "saying"].contains(spokenWords[0].lowered) && spokenWords.count > 1
        && ["or", "and"].contains(spokenWords[1].lowered)),
      TopicSegmenter.markerCutTokenIndexes(in: Array(tokens[cue.name..<end])).isEmpty,
      DictationFilingPlan.sentenceCuts(in: text).isEmpty
    else { return nil }
    let names = Array(tokens[cue.name..<nameEnd]).map(\.lowered)
    guard !names.contains("or"), names != ["moving", "on"] else { return nil }
    var exactForTitles = isForCue ? Self.exactForTitles(matching: name, in: titles) : []
    if exactForTitles.isEmpty, !titles.contains(where: { $0.text == name }) {
      if names.count == 2, names[0] == names[1], name == names.joined(separator: " ") {
        name = names[0]
      } else if names.count > 1, let role = names.last, ["note", "list", "page", "prep"].contains(role),
        name.hasSuffix(" " + role) {
        name = String(name.dropLast(role.count + 1))
      }
      if isForCue { exactForTitles = Self.exactForTitles(matching: name, in: titles) }
    }
    var words = spokenWords
    let siblings = isForCue ? Self.extendedTitleSiblings(of: name, in: titles) : []
    var target: UUID?
    if !siblings.isEmpty, let qualifierLength = siblingQualifierLength(at: body, end: end) {
      if qualifierLength < words.count {
        let qualifier = words[1..<(qualifierLength - 1)].map(\.lowered)
        let matching = siblings.filter { $0.qualifier == qualifier }
        if matching.count == 1 {
          target = matching[0].noteID
          words.removeFirst(qualifierLength)
        }
      }
    } else if titleEnds.named == nil, titleEnds.ambiguous != nil {
      target = nil
    } else if !siblings.isEmpty, titleEnds.named == nil,
      gap(at: body).contains(where: { Self.siblingTitleSeparators.contains($0) }),
      siblings.contains(where: { $0.qualifier.first == words[0].lowered }) || !Self.opensPayload(words[0].lowered)
    {
      target = nil
    } else if !exactForTitles.isEmpty {
      let unresolvedStem = family.filter({ $0.words.count > 1 }).count > 1 && names.count == 1
        && !gap(at: body).contains { ",:.;!?—–\n\r".contains($0) }
      target = exactForTitles.count == 1 && !unresolvedStem ? exactForTitles[0].id : nil
    } else if siblings.isEmpty {
      let appQualifier = names.count == 2 && ["app", "application"].contains(names.last ?? "")
      let conflictingSuffix = isForCue && names.count > 1 && !appQualifier && titles.contains {
        $0.words.first == names.first && $0.words != names
      }
      if (family.isEmpty || appQualifier) && !conflictingSuffix {
        target = destination(
          for: name, body: words.map(\.lowered), titles: titles,
          blocksTemporalFragment: cue.start == 0 && cue.end == nil
            && nameEnd == cue.name + 1 && Self.isTemporalFragment(name)
        )
      }
    }
    let content = words.map(\.lowered).filter { !Self.fillers.contains($0) }
    guard !unresolvedCueOnly || target == nil else { return nil }
    let payload = source.substring(with: NSRange(location: words[0].start, length: limit - words[0].start))
    guard case .none = TopicCorrectionDetector.directive(in: payload, candidates: candidates, inboxID: nil) else {
      return nil
    }
    if let matched = target {
      let others = titles.filter { $0.id != matched }.map(\.words)
      if Self.isConversational(words) {
        for (offset, word) in content.enumerated().dropFirst() where TopicSegmenter.possibleActions.contains(word) {
          let prior = content[offset - 1]
          let subjectIndex = content[..<(offset - 1)].lastIndex { !["just", "also", "really", "still"].contains($0) }
          let wantsAfterSubject = ["wanna", "gotta"].contains(prior) && subjectIndex.map { Self.subjects.contains(content[$0]) } == true
          let question = isForCue && offset == 2 && ["can", "could", "should", "would"].contains(content[0])
            && Self.subjects.contains(prior)
          if !wantsAfterSubject, !question,
            !["to", "i", "we", "should", "can", "will", "could", "the", "a", "an", "next"].contains(prior)
          {
            target = nil
          }
        }
      } else if let remainder = TopicSegmenter.additionalClause(in: payload) {
        let tail = TopicSegmenter.words(in: remainder)
        if !(tail.count == words.count - 1 && tail.first?.lowered.hasSuffix("ing") == true),
          !TopicSegmenter.continuesOneTopic(payload, otherTitles: others)
        {
          target = nil
        }
      }
    }
    var corrected = text
    if name == "flex" || name == "flick", let target,
      let title = candidates.first(where: { $0.destination.noteID == target })?.destination.title {
      let parts = title.split(whereSeparator: \.isWhitespace)
      if !parts.contains(where: { $0.lowercased() == name }),
        let spelling = parts.first(where: { $0.lowercased() == "fleck" }) {
        for token in tokens[cue.name..<nameEnd].reversed() where token.lowered == name {
          let range = NSRange(location: token.start - start, length: token.end - token.start)
          corrected = (corrected as NSString).replacingCharacters(in: range, with: String(spelling))
        }
      }
    }
    var standalone = corrected
    if start > 0 || tokens[cue.start].lowered == "and" || (prefaced && target != nil) {
      let anchor = ((prefaced ? 2 : cue.start)..<cue.name).first {
        !Self.transitions.contains(tokens[$0].lowered) && !Self.fillers.contains(tokens[$0].lowered)
      } ?? cue.name
      let afterJoin = anchor > cue.start ? tokens[anchor - 1].end - start : 0
      let rest = (corrected as NSString).substring(from: afterJoin).drop { $0.isWhitespace || $0 == "," }
      if let first = rest.first, Self.prepositions.contains(tokens[anchor].lowered) || tokens[anchor].lowered == "on" {
        standalone = first.uppercased() + rest.dropFirst()
      } else {
        standalone = String(rest)
      }
    }
    return Thought(start: start, destination: target, original: text, corrected: corrected, standalone: standalone)
  }

  private static func hasUncuedRestart(_ words: [String], raw: [String]? = nil) -> Bool {
    let words = withoutHedges(words)
    let raw = raw.map { withoutHedges($0) }
    var subject: Int?
    var openingFrame: (subject: String, intent: String)?
    for (index, word) in words.enumerated() {
      if word == "no" { return true }
      if index > 0, transitions.contains(words[index - 1]) || ordinals.contains(words[index - 1]),
        subjects.contains(word) || ["need", "want", "have", "must", "let's", "remember"].contains(word)
      {
        guard let opening = openingFrame, opening.subject == word,
          index + 1 < words.count, ["just", "also", "really", "still"].contains(words[index + 1]),
          intentFrame(in: words, after: index) == opening.intent,
          let raw, restates(word, occurrence: words[...index].filter { $0 == word }.count, in: raw)
        else { return true }
        subject = index
        continue
      }
      if openingFrame == nil, subjects.contains(word), let intent = intentFrame(in: words, after: index) {
        openingFrame = (word, intent)
      }
      guard subjects.contains(word) else { continue }
      if index > 1, ["how", "what", "why", "when", "where", "that", "because", "which", "if", "whether"].contains(words[index - 1]),
        let opening = openingFrame, opening.subject == word,
        intentFrame(in: words, after: index) == opening.intent
      {
        subject = index
        continue
      }
      if let previous = subject {
        guard index - previous <= 3, words[index...].starts(with: words[previous..<index]) else { return true }
      }
      subject = index
    }
    return false
  }

  private static func restates(_ subject: String, occurrence: Int, in raw: [String]) -> Bool {
    let positions = raw.indices.filter { raw[$0] == subject }
    guard positions.count >= occurrence, occurrence > 0 else { return false }
    let position = positions[occurrence - 1]
    return raw[max(0, position - 3)..<position].contains { ["essentially", "basically"].contains($0) }
  }

  private static func withoutHedges(_ words: [String]) -> [String] {
    var result: [String] = []
    var index = 0
    while index < words.count {
      if words[index] == "i", index + 1 < words.count,
        ["guess", "think", "suppose", "believe", "mean", "figure"].contains(words[index + 1]),
        index + 2 < words.count, subjects.contains(words[index + 2])
      {
        index += 2
        continue
      }
      if words[index] == "you", index + 2 < words.count, ["could", "might"].contains(words[index + 1]),
        words[index + 2] == "say"
      {
        index += 3
        continue
      }
      result.append(words[index])
      index += 1
    }
    return result
  }

  private static func intentFrame(in words: [String], after index: Int) -> String? {
    var next = index + 1
    while next < words.count, ["just", "also", "really", "still", "kind", "of"].contains(words[next]) { next += 1 }
    guard next < words.count else { return nil }
    switch words[next] {
    case "wanna", "want": return "want"
    case "need", "gotta": return "need"
    default: return nil
    }
  }

  private static func isConversational(_ words: [TopicWord]) -> Bool {
    guard let first = words.first(where: { !fillers.contains($0.lowered) }) else { return false }
    return openers.contains(first.lowered) || TopicSegmenter.deadlines.contains(first.lowered)
  }

  private static func containsQuotation(_ text: String) -> Bool {
    for index in text.indices where "\"“”‘’'`".contains(text[index]) {
      let next = text.index(after: index)
      guard text[index] == "'" || text[index] == "’", index > text.startIndex, next < text.endIndex,
        text[text.index(before: index)].isLetter, text[next].isLetter else { return true }
    }
    return false
  }

  private func topicEnd(from start: Int, until end: Int) -> Int {
    for index in (start + 1)..<min(end, start + 8) {
      let word = tokens[index].lowered
      if gap(at: index).contains(where: { ",:—–.;!?".contains($0) }) { return index }
      if ["note", "list", "page"].contains(word), index + 1 < end { return index + 1 }
      if word == "the", index > start + 1 { continue }
      if Self.openers.contains(word) || Self.fillers.contains(word) || TopicSegmenter.clauseVerbs.contains(word)
        || TopicSegmenter.deadlines.contains(word) {
        if index + 1 < end, gap(at: index + 1).contains(where: { ",:".contains($0) }) { continue }
        return index
      }
    }
    return start + 1
  }

  private static let siblingTitleSeparators = "-–—:"

  enum SharedForOpening: Equatable {
    case absent
    case unresolved
    case named(UUID)
  }

  func sharedForOpening() -> SharedForOpening {
    guard let first = cue(at: 0), first.end == nil, tokens[first.marker].lowered == "for" else { return .absent }
    let titles = self.titles
    guard !sharedFirstWordTitles(first, titles: titles).isEmpty else { return .absent }
    guard let (cues, subordinate) = cues(after: first),
      let note = thought(first, endingAt: cues.dropFirst().first?.start ?? tokens.count,
                         titles: titles, subordinate: subordinate)?.destination
    else { return .unresolved }
    return .named(note)
  }

  func hasUndelimitedSharedStem() -> Bool {
    guard let first = cue(at: 0), first.end == nil, tokens[first.marker].lowered == "for",
      first.name + 1 < tokens.count, gap(at: first.name + 1).allSatisfy(\.isWhitespace)
    else { return false }
    let family = sharedFirstWordTitles(first, titles: titles)
    return family.filter({ $0.words.count > 1 }).count > 1
      && topicEnd(from: first.name, until: tokens.count) == first.name + 1
      && independentTitleEnd(first, until: tokens.count, titles: family) == nil
  }

  private func sharedFirstWordTitles(_ cue: Cue, titles: [Title]) -> [Title] {
    let first = tokens[cue.name].lowered
    let family = titles.filter { Self.forTitleKey($0.text).split(separator: " ").first.map(String.init) == first }
    return Set(family.map { Self.forTitleKey($0.text) }).count > 1 ? family : []
  }

  private func independentTitleEnd(_ cue: Cue, until end: Int, titles: [Title]) -> Int? {
    let limit = min(end, cue.name + 9)
    for cut in ((cue.name + 1)..<limit).reversed() {
      let gap = gap(at: cut)
      guard gap.allSatisfy(\.isWhitespace), cut > cue.name + 1,
        (cue.name + 1..<cut).allSatisfy({ gapBeforeTitleWordIsSoft(at: $0) })
      else { continue }
      let matches = Self.exactForTitles(matching: phrase(cue, cut), in: titles)
      guard matches.count == 1, let match = matches.first else { continue }
      let limit = end == tokens.count ? source.length : tokens[end].separatorStart
      let start = tokens[cut].start
      let payload = source.substring(with: NSRange(location: start, length: limit - start))
      if OpeningProof.isIndependentNamedPayload(payload, title: match.text) {
        let namesRole = ["note", "list", "page"].contains(tokens[cut].lowered)
          && topicEnd(from: cue.name, until: end) == cut + 1
        return namesRole ? nil : cut
      }
    }
    return nil
  }

  private func gapBeforeTitleWordIsSoft(at index: Int) -> Bool {
    gap(at: index).allSatisfy { $0.isWhitespace || Self.siblingTitleSeparators.contains($0) }
  }

  private static func opensPayload(_ word: String) -> Bool {
    openers.contains(word) || fillers.contains(word) || TopicSegmenter.clauseVerbs.contains(word)
      || TopicSegmenter.deadlines.contains(word)
  }

  private func separatedTitleEnds(
    _ cue: Cue, until end: Int, titles: [Title]
  ) -> (named: Int?, ambiguous: Int?) {
    let names = Set(titles.filter { $0.text.contains(where: { Self.siblingTitleSeparators.contains($0) }) }
      .map { Self.forTitleKey($0.text) })
    guard !names.isEmpty else { return (nil, nil) }
    var hasTitleSeparator = false
    var possibleParentEnd: Int?
    var match: Int?
    var ambiguous: Int?
    for cut in (cue.name + 1)..<min(end, cue.name + 8) {
      let boundary = gap(at: cut)
      let hasDelimiter = boundary.contains(where: { ",.;!?\n\r".contains($0) })
      let isSubject = Self.subjects.contains(tokens[cut].lowered)
      let hasSeparator = boundary.contains { Self.siblingTitleSeparators.contains($0) }
      let name = phrase(cue, cut)
      if cut > cue.name + 1,
        hasDelimiter || hasTitleSeparator || boundary.contains(where: { ":—–".contains($0) }),
        names.contains(Self.forTitleKey(name))
      {
        if let possibleParentEnd, !isSubject {
          ambiguous = possibleParentEnd
        } else if hasDelimiter || boundary.contains(where: { ":—–".contains($0) }) || isSubject {
          match = cut
        }
      }
      if hasDelimiter { break }
      if hasSeparator, possibleParentEnd == nil {
        let parent = name.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: Self.siblingTitleSeparators)))
        if !Self.exactForTitles(matching: parent, in: titles).isEmpty {
          possibleParentEnd = cut
        }
      }
      hasTitleSeparator = hasTitleSeparator || hasSeparator
    }
    return (match, ambiguous)
  }

  private static func forTitleKey(_ title: String) -> String {
    let decorated = withoutSiblingDecoration(title[...])
    let parts = decorated.split(omittingEmptySubsequences: false, whereSeparator: { siblingTitleSeparators.contains($0) })
      .map { withoutSiblingDecoration($0) }
    return parts.allSatisfy { !$0.isEmpty } ? parts.joined(separator: " ") : String(decorated)
  }

  private static func exactForTitles(matching name: String, in titles: [Title]) -> [Title] {
    let key = forTitleKey(name)
    guard !key.isEmpty, key != "inbox", name != "flex", name != "flick" else { return [] }
    let literal = titles.filter { $0.text == name }
    if !literal.isEmpty { return literal }
    let stripped = withoutSiblingDecoration(name[...])
    let exact = titles.filter { withoutSiblingDecoration($0.text[...]) == stripped }
    if !exact.isEmpty { return exact }
    return titles.filter { forTitleKey($0.text) == key }
  }

  private func destination(
    for name: String, body: [String], titles: [Title], blocksTemporalFragment: Bool
  ) -> UUID? {
    let exact = titles.filter { $0.text == name }
    let homophone = name == "flex" || name == "flick"
    if !exact.isEmpty && !homophone { return exact.count == 1 ? exact[0].id : nil }
    if exact.isEmpty, !Self.genericNames.contains(name) {
      let similar = titles.filter { Self.isSimilar(name, to: $0) }
      if !similar.isEmpty { return similar.count == 1 ? similar[0].id : nil }
    }
    guard !Self.genericNames.contains(name) else { return nil }
    var aliases = [name]
    if Self.school.contains(name) { aliases = Self.school }
    if Self.computing.contains(name) { aliases = Self.computing }
    if homophone { aliases.append("fleck") }
    let phrases = aliases.map { $0.split(separator: " ").map(String.init) }
    var matches = titles.filter { title in
      phrases.contains { words in
        return title.words.indices.contains { title.words[$0...].starts(with: words) }
      }
    }
    if matches.isEmpty, Self.school.contains(name),
      body.indices.contains(where: { body[$0...].starts(with: ["computer", "science"]) || body[$0] == "cs" })
    {
      matches = titles.filter { Self.computing.contains($0.text) }
    }
    if matches.isEmpty, !homophone { return Self.closestTitle(to: name, in: titles) }
    return matches.count == 1 && !blocksTemporalFragment ? matches[0].id : nil
  }

  private static func extendedTitleSiblings(
    of name: String, in titles: [Title]
  ) -> [(noteID: UUID, qualifier: [String])] {
    let name = withoutSiblingDecoration(name[...])
    guard !name.isEmpty, name != "inbox" else { return [] }
    let comparable = titles.map { (id: $0.id, text: withoutSiblingDecoration($0.text[...])) }
    guard comparable.contains(where: { $0.text == name }) else { return [] }
    return comparable.compactMap { title in
      guard title.text.hasPrefix(name),
        let separator = title.text.dropFirst(name.count).firstIndex(where: { siblingTitleSeparators.contains($0) }),
        withoutSiblingDecoration(title.text[..<separator]) == name
      else { return nil }
      let qualifier = TopicSegmenter.words(in: String(title.text[title.text.index(after: separator)...])).map(\.lowered)
      guard !qualifier.isEmpty else { return nil }
      return (title.id, qualifier)
    }
  }

  private static func withoutSiblingDecoration(_ title: Substring) -> Substring {
    func isDecoration(_ character: Character) -> Bool {
      if character.isWhitespace || "✦✧★☆•●◦".contains(character) { return true }
      let scalars = character.unicodeScalars
      return scalars.contains { $0.properties.isEmojiPresentation }
        || (scalars.contains { $0.value == 0xFE0F }
          && scalars.contains { !$0.isASCII && $0.properties.isEmoji })
    }
    guard let first = title.firstIndex(where: { !isDecoration($0) }),
      let last = title.lastIndex(where: { !isDecoration($0) })
    else { return title.prefix(0) }
    return title[first...last]
  }

  private static let siblingQualifierSuffixes: Set<String> = ["one", "side", "part", "version", "half"]

  private func siblingQualifierLength(at start: Int, end: Int) -> Int? {
    guard start + 2 < end, tokens[start].lowered == "the",
      gap(at: start).contains(where: { ",:—–".contains($0) })
    else { return nil }
    for index in (start + 2)..<min(end, start + 9)
    where Self.siblingQualifierSuffixes.contains(tokens[index].lowered) {
      if index + 1 == end { return end - start }
      let next = tokens[index + 1].lowered
      guard gap(at: index + 1).contains(where: { ",:—–".contains($0) })
        || Self.subjects.contains(next) || TopicSegmenter.clauseVerbs.contains(next)
      else { continue }
      return index + 1 - start
    }
    return nil
  }

  private static func canonical(_ text: some StringProtocol) -> String {
    String(text.lowercased().filter { $0.isLetter || $0.isNumber })
  }

  private static func isSimilar(_ name: String, to title: Title) -> Bool {
    let spoken = canonical(name)
    return spoken.count >= 3 && spoken == canonical(title.text)
  }

  private static let looseFloor = 0.6
  private static let looseMargin = 0.25
  private static let weakTitleWords: Set<String> = [
    "website", "site", "notes", "note", "list", "page", "project", "projects", "app", "ideas", "stuff",
    "things", "plan", "plans", "doc", "docs", "general", "misc", "personal", "the", "my", "and", "of",
  ]

  private static let idiomWords: Set<String> = [
    "reason", "reasons", "purpose", "purposes", "sake", "example", "instance", "now", "sure", "once",
    "record", "change", "while", "time", "times", "thing", "things", "moment", "most", "part", "parts",
    "long", "whole", "short", "second", "minute", "good", "fun", "free", "real", "later", "keeps", "starters",
    "sale",
  ]
  private static let idiomOpeners: Set<String> = ["a", "an", "one", "most", "some", "any", "every", "each", "no"]
  private static let looseArticles: Set<String> = ["the", "my", "our", "this", "that", "his", "her", "their", "your"]

  private static func stem(_ word: String) -> String {
    var stem = word
    if stem.hasSuffix("ies"), stem.count > 4 { return String(stem.dropLast(3)) + "y" }
    if stem.hasSuffix("s"), stem.count > 4 { stem.removeLast() }
    return stem
  }

  private static func wordSimilarity(_ written: String, _ heard: String) -> Double {
    if written == heard { return 1 }
    guard written.filter(\.isNumber) == heard.filter(\.isNumber) else { return 0 }
    if stem(written) == stem(heard) { return 0.95 }
    let pair = Set([written, heard])
    return pair == ["website", "site"] ? 0.7 : 0
  }

  private static func resemblance(of name: String, to title: Title) -> Double {
    let heard = name.split(separator: " ").map { canonical($0) }.filter { !$0.isEmpty }
    let written = title.words.map { canonical($0) }.filter { !$0.isEmpty }
    guard !heard.isEmpty, heard.count <= 5, !written.isEmpty else { return 0 }
    if idiomOpeners.contains(heard[0]) { return 0 }
    if heard.contains(where: { idiomWords.contains($0) }), heard.count > 1 || !written.contains(heard[0]) { return 0 }
    var joined = heard
    if heard.count > 1 { joined += zip(heard, heard.dropFirst()).map { $0 + $1 } }
    var total = 0.0
    var earned = 0.0
    var anchored = false
    for word in written {
      let weak = weakTitleWords.contains(word)
      let weight = Double(word.count) * (weak ? 0.3 : 1)
      let best = joined.map { wordSimilarity(word, $0) }.max() ?? 0
      total += weight
      earned += weight * best
      if !weak, best >= 0.7 { anchored = true }
    }
    guard anchored || written.allSatisfy({ weakTitleWords.contains($0) }), total > 0 else { return 0 }
    var heardTotal = 0.0
    var heardEarned = 0.0
    for (index, word) in heard.enumerated() where !looseArticles.contains(word) && !weakTitleWords.contains(word) {
      let weight = Double(word.count)
      var best = written.map { wordSimilarity($0, word) }.max() ?? 0
      let neighbours = [index > 0 ? heard[index - 1] + word : nil, index + 1 < heard.count ? word + heard[index + 1] : nil]
      for case let pair? in neighbours { best = max(best, written.map { wordSimilarity($0, pair) }.max() ?? 0) }
      heardTotal += weight
      heardEarned += weight * (best >= 0.7 ? 1 : 0)
    }
    let titleScore = earned / total
    return heardTotal == 0 || heardEarned < heardTotal ? 0 : titleScore
  }

  private static func closestTitle(to name: String, in titles: [Title]) -> UUID? {
    guard !genericNames.contains(name) else { return nil }
    let scored = titles.map { ($0, resemblance(of: name, to: $0)) }.sorted { $0.1 > $1.1 }
    guard let best = scored.first, best.1 >= looseFloor, canonical(best.0.text).count >= 5 else { return nil }
    let runnerUp = scored.dropFirst().first?.1 ?? 0
    return best.1 - runnerUp >= looseMargin ? best.0.id : nil
  }

  private func phrase(_ cue: Cue, _ end: Int) -> String {
    let location = cue.name == 0 ? 0 : cue.name == cue.start ? tokens[cue.start].separatorStart : tokens[cue.name - 1].end
    let limit = end < tokens.count ? tokens[end].start : source.length
    let raw = source.substring(with: NSRange(location: location, length: limit - location))
    return Self.normalized(TopicSegmenter.collapsingSpelledLetters(in: raw.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ",:—–")))))
  }

  private func gap(at index: Int) -> String {
    let start = tokens[index - 1].end
    return source.substring(with: NSRange(location: start, length: tokens[index].start - start))
  }

  private static func normalized(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
  }
}
