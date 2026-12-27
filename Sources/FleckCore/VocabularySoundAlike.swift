import Foundation

enum VocabularySoundAlike {
  struct Replacement: Equatable {
    let range: Range<String.Index>
    let term: String
  }

  struct Result: Equatable {
    var replacements: [Replacement] = []
    var guardedWords: [String] = []
  }

  private static let leftCues: Set<String> = [
    "open", "launch", "quit", "restart", "in", "inside", "into", "from"
  ]
  private static let placeCues: Set<String> = ["at", "to", "near", "by", "toward", "through", "from", "in"]
  private static let companionCues: Set<String> = ["and", "or", "with", "uses", "using", "own", "versus"]
  private static let launchCues: Set<String> = ["launch", "demo", "migration", "rollout", "syncs"]
  private static let organizationCues: Set<String> = [
    "requested", "commissioned", "acquired", "sponsored", "announced", "submitted", "hired", "presented"
  ]
  private static let routingCues: Set<String> = ["for", "about", "regarding", "on"]
  private static let routingDeterminers: Set<String> = ["the", "my", "our"]
  private static let stylesheetCues: Set<String> = [
    "css", "flexbox", "stylesheet", "stylesheets"
  ]
  private static let rightNouns: Set<String> = [
    "app", "application", "users", "user", "notes", "note", "dictation", "editor", "settings",
    "build", "version", "release", "update", "window", "team", "project", "feature", "icon",
    "pill", "cleanup", "library", "docs", "website", "account", "beta", "bug", "issue"
  ]

  static func replacements(
    in text: String,
    terms: Set<String>,
    noteTitles: [String],
    blocked: [Range<String.Index>]
  ) -> Result {
    let eligible = terms.filter { term in
      (5...20).contains(term.count) && term.allSatisfy { $0.isASCII && $0.isLetter }
    }
    let keyed = eligible.sorted().map { (term: $0, lower: $0.lowercased(), key: soundKey($0)) }
    let ownForms = Set(terms.map { $0.lowercased() })
    let titleWords = Set(noteTitles.flatMap { title in
      title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { $0.lowercased() }
    })
    let tokens = wordTokens(in: text)
    var result = Result()
    var claimed = Set<Int>()
    for (offset, token) in tokens.enumerated() {
      let word = String(text[token.range])
      let lower = word.lowercased()
      guard word.count >= 4, word.count <= 24, !ownForms.contains(lower),
            keyed.contains(where: { $0.lower.first == lower.first })
      else { continue }
      let wordKey = soundKey(word)
      let matches = keyed.filter { candidate in
        candidate.lower.first == lower.first
          && abs(candidate.lower.count - lower.count) <= 2
          && withinOne(wordKey, candidate.key)
          && editDistance(lower, candidate.lower) <= 2
      }
      guard matches.count == 1, let match = matches.first else { continue }
      guard !blocked.contains(where: { $0.overlaps(token.range) }),
            isStandalone(token.range, in: text)
      else { continue }
      if isExistingPhrase(at: offset, in: text, tokens: tokens, forms: ownForms) { continue }
      if titleWords.contains(lower) {
        result.guardedWords.append(word)
        claimed.insert(offset)
        continue
      }
      let previous = offset > 0 && tokens[offset - 1].adjacent(to: token, in: text)
        ? String(text[tokens[offset - 1].range]).lowercased() : nil
      let beforePrevious = offset > 1 && tokens[offset - 2].adjacent(to: tokens[offset - 1], in: text)
        && tokens[offset - 1].adjacent(to: token, in: text)
        ? String(text[tokens[offset - 2].range]).lowercased() : nil
      let next = offset + 1 < tokens.count && token.adjacent(to: tokens[offset + 1], in: text)
        ? String(text[tokens[offset + 1].range]).lowercased() : nil
      let namesRoutingCue = previous.map({ routingCues.contains($0) }) == true
        || (previous.map({ routingDeterminers.contains($0) }) == true && beforePrevious.map({ routingCues.contains($0) }) == true)
      if namesRoutingCue, titleWords.contains(where: { isSoundAlikeOrEqual($0, of: match) }) {
        result.guardedWords.append(word)
        claimed.insert(offset)
        continue
      }
      let hasLeft = previous.map({ leftCues.contains($0) }) ?? false
      let hasRight = next.map({ rightNouns.contains($0) }) ?? false
      guard hasLeft || hasRight, isCapitalizedMidSentence(token.range, word: word, in: text) else {
        continue
      }
      if lower == "flex", match.lower == "fleck",
         namesStylesheet(at: offset, tokens: tokens, in: text) {
        result.guardedWords.append(word)
        claimed.insert(offset)
        continue
      }
      result.replacements.append(Replacement(range: token.range, term: match.term))
      claimed.insert(offset)
    }
    let spans = spanReplacements(
      in: text, tokens: tokens, claimed: claimed, terms: terms, ownForms: ownForms,
      titleWords: titleWords, blocked: blocked
    )
    result.replacements += spans.replacements
    result.guardedWords += spans.guardedWords
    result.replacements.sort { $0.range.lowerBound < $1.range.lowerBound }
    return result
  }

  private struct Token {
    let range: Range<String.Index>

    func adjacent(to other: Token, in text: String) -> Bool {
      text[range.upperBound..<other.range.lowerBound] == " "
    }
  }

  private static func isExistingPhrase(
    at index: Int, in text: String, tokens: [Token], forms: Set<String>
  ) -> Bool {
    for start in max(0, index - 2)...index {
      for end in index..<min(tokens.count, start + 3) where end > start {
        let range = tokens[start].range.lowerBound..<tokens[end].range.upperBound
        if forms.contains(text[range].lowercased()) { return true }
      }
    }
    return false
  }

  private struct Phrase {
    let term: String
    let components: [String]
    let letters: String
    let key: String
    let compound: Bool
    let structured: Bool
  }

  private struct Match {
    let tokens: Range<Int>
    let replacement: Replacement
    let requiresSupport: Bool
    let exactLetters: Bool
  }

  private static func spanReplacements(
    in text: String,
    tokens: [Token],
    claimed: Set<Int>,
    terms: Set<String>,
    ownForms: Set<String>,
    titleWords: Set<String>,
    blocked: [Range<String.Index>]
  ) -> Result {
    guard !tokens.isEmpty else { return Result() }
    let occupied = occupiedFragments(of: terms)
    let phrases = canonicalPhrases(from: terms, ownForms: ownForms, occupied: occupied)
    guard !phrases.isEmpty else { return Result() }
    let byLetters = Dictionary(grouping: phrases, by: \.letters)
    let byKey = Dictionary(grouping: phrases, by: \.key)
    let byFirst = Dictionary(grouping: phrases, by: { $0.components[0] })
    let byLast = Dictionary(grouping: phrases, by: { $0.components[$0.components.count - 1] })
    let words = tokens.map { text[$0.range].lowercased() }
    let named = tokens.map { token in
      let word = text[token.range]
      return word.contains(where: \.isUppercase) && word.contains(where: \.isLowercase)
    }
    var result = Result()
    var matches: [Match] = []
    var protected = Set<Int>()
    var evidence: [Int: String] = [:]
    for start in tokens.indices where !claimed.contains(start) {
      let previous = start > 0 && tokens[start - 1].adjacent(to: tokens[start], in: text)
        ? words[start - 1] : nil
      let beforePrevious = start > 1 && tokens[start - 2].adjacent(to: tokens[start - 1], in: text)
        ? words[start - 2] : nil
      let routing = previous.map { routingCues.contains($0) } == true
        || (previous.map { routingDeterminers.contains($0) } == true
          && beforePrevious.map { routingCues.contains($0) } == true)
      var letters = ""
      for end in start..<min(start + 3, tokens.count) {
        if claimed.contains(end) { break }
        if end > start + 1 && !tokens[start].adjacent(to: tokens[start + 1], in: text) { break }
        let initialHyphen = end == start + 1 && words[start].count == 1
          && text[tokens[start].range.upperBound..<tokens[end].range.lowerBound] == "-"
        if end > start && !initialHyphen && !tokens[end - 1].adjacent(to: tokens[end], in: text) { break }
        letters += words[end]
        if letters.utf8.count > 60 { break }
        let indices = start..<(end + 1)
        let hasName = indices.contains { named[$0] }
        let exact = byLetters[letters]
        guard hasName || exact != nil || byFirst[words[start]] != nil || ownForms.contains(letters) else { continue }
        let range = tokens[start].range.lowerBound..<tokens[end].range.upperBound
        guard isStandalone(range, in: text), !blocked.contains(where: { $0.overlaps(range) })
        else { continue }
        let observed = words[indices]
        let folded = observed.joined(separator: " ")
        if terms.contains(String(text[range])) {
          protected.formUnion(indices)
          if hasName && (indices.count > 1 || exact != nil) { evidence[start] = String(text[range]) }
          continue
        }
        guard letters.utf8.count >= 5, !occupied.contains(folded), !routing || exact != nil else { continue }
        let next = end + 1 < tokens.count && tokens[end].adjacent(to: tokens[end + 1], in: text)
          ? words[end + 1] : nil
        let product = previous.map { leftCues.contains($0) } == true
          || next.map { rightNouns.contains($0) } == true
        let launch = next.map { launchCues.contains($0) } == true
        let article = previous == "the" || previous == "a" || previous == "an"
        let candidates: [Phrase]
        if let exact {
          candidates = exact
        } else {
          guard !initialHyphen, letters.utf8.count >= 7, !ownForms.contains(folded) else { continue }
          guard hasName || (!article && previous.map({ companionCues.contains($0) }) == true) else { continue }
          let key = nameKey(letters)
          let options = (byKey[key] ?? []) + (byFirst[words[start]] ?? []) + (byLast[words[end]] ?? [])
          candidates = options.filter {
            phoneticMatch($0, observed: observed, letters: letters, key: key, namedStart: named[start])
          }
        }
        guard let phrase = candidates.first, candidates.allSatisfy({ $0.term == phrase.term }),
              !ownForms.contains(folded) || folded == phrase.term.lowercased()
        else { continue }
        let componentClaimed = indices.contains { titleWords.contains(words[$0]) }
          || phrase.components.contains { titleWords.contains($0) }
          || titleWords.contains(phrase.term.lowercased())
        if componentClaimed {
          result.guardedWords.append(String(text[range]))
          continue
        }
        let support: Bool
        if exact != nil {
          if indices.count > phrase.components.count,
             observed.contains(where: { $0.count < 3 && !phrase.components.contains($0) }) { continue }
          let acronymPrefix = phrase.compound && words[start].count >= 2
            && text[tokens[start].range].allSatisfy(\.isUppercase)
            && phrase.structured && phrase.term.prefix(words[start].count).count(where: \.isUppercase) >= 2
          let initial = phrase.compound && phrase.components.first == words[start]
            && words[start].count == 1 && (product || launch)
          if initialHyphen && !initial { continue }
          if !hasName && !acronymPrefix && !initial {
            guard !article, !phrase.structured, letters.utf8.count >= 8,
                  previous.map({ companionCues.contains($0) }) == true
            else { continue }
          }
          let onlyInitial = !indices.dropFirst().contains { named[$0] }
            && !isCapitalizedMidSentence(tokens[start].range, word: String(text[tokens[start].range]), in: text)
          let unmarkedSplit = phrase.compound && indices.count > 1 && !phrase.structured
          let uncuedWord = phrase.compound && indices.count == 1 && !product && !launch
            && !text[range].dropFirst().contains(where: \.isUppercase)
            && next.map { organizationCues.contains($0) } != true
          support = routing || uncuedWord || (!hasName && !acronymPrefix && !initial)
            || (unmarkedSplit && !product && !launch && (article || onlyInitial))
            || (!phrase.compound && onlyInitial && !product)
        } else if phrase.compound {
          guard hasName || (!article && letters.count >= 8 && previous.map({ companionCues.contains($0) }) == true)
          else { continue }
          support = true
        } else {
          guard hasName, product || letters.utf8.count >= 9 else { continue }
          let context = start == 0 || previous.map { placeCues.contains($0) } == true
            || (indices.count > phrase.components.count && named[start])
          support = !product && !context
        }
        let replacement = Replacement(range: range, term: phrase.term)
        matches.append(Match(tokens: indices, replacement: replacement, requiresSupport: support, exactLetters: exact != nil))
      }
    }
    var exactCount = [Int](repeating: 0, count: tokens.count)
    var totalCount = exactCount
    for match in matches {
      for index in match.tokens {
        totalCount[index] += 1
        if match.exactLetters { exactCount[index] += 1 }
      }
    }
    let winners = matches.filter { match in
      match.tokens.allSatisfy {
        !protected.contains($0) && (match.exactLetters ? exactCount[$0] : totalCount[$0]) == 1
      }
    }
    for winner in winners where !winner.requiresSupport {
      evidence[winner.tokens.lowerBound] = winner.replacement.term
    }
    for match in winners {
      let start = match.tokens.lowerBound
      if match.requiresSupport {
        let nearby = max(0, start - 16)..<min(tokens.count, start + 17)
        guard nearby.contains(where: { index in
          guard let term = evidence[index], term != match.replacement.term, index != start
          else { return false }
          let between = tokens[min(start, index)].range.upperBound..<tokens[max(start, index)].range.lowerBound
          return !text[between].indices.contains { i in
            let character = text[i]
            if character.isNewline || character == "!" || character == "?" { return true }
            return character == "." && !text[text.index(after: i)].isLetter
          }
        }) else { continue }
      }
      result.replacements.append(match.replacement)
    }
    return result
  }

  private static func phoneticMatch(
    _ phrase: Phrase, observed: ArraySlice<String>, letters: String, key: String, namedStart: Bool
  ) -> Bool {
    guard !phrase.structured, phrase.key.count >= 4,
          abs(phrase.letters.utf8.count - letters.utf8.count) <= 3,
          withinOne(phrase.key, key)
    else { return false }
    let anchored = observed.first == phrase.components.first || observed.last == phrase.components.last
    guard anchored || key == phrase.key else { return false }
    if observed.count == phrase.components.count {
      for (spoken, canonical) in zip(observed, phrase.components) where spoken != canonical {
        let heard = componentKey(spoken)
        let expected = componentKey(canonical)
        guard heard.first == expected.first else { return false }
        if editDistance(heard, expected) <= 1 { continue }
        if canonical.hasSuffix("s") && spoken == canonical + "es" { continue }
        guard canonical.count >= 7, nameKey(spoken) == nameKey(canonical),
              editDistance(spoken, canonical) <= 2 else { return false }
      }
    }
    if observed.count < phrase.components.count && anchored { return false }
    if observed.count > phrase.components.count {
      guard namedStart, !phrase.compound, observed.last == phrase.components.last,
            observed.dropLast().allSatisfy({ $0.count >= 2 })
      else { return false }
    }
    let limit = anchored && letters.utf8.count >= 12 ? 4 : min(3, (letters.utf8.count + 1) / 3)
    return editDistance(letters, phrase.letters) <= limit
  }

  private static func componentKey(_ letters: String) -> String {
    soundKey(letters.hasPrefix("wr") ? String(letters.dropFirst()) : letters)
  }

  private static func nameKey(_ letters: String) -> String {
    var key = ""
    for letter in componentKey(letters) {
      let sound: Character
      switch letter {
      case "a": if !key.isEmpty { continue }; sound = "a"
      case "g": sound = "k"
      case "d": sound = "t"
      case "v": sound = "f"
      case "b": sound = "p"
      case "z": sound = "s"
      default: sound = letter
      }
      if key.last != sound { key.append(sound) }
    }
    return key
  }

  private static func occupiedFragments(of terms: Set<String>) -> Set<String> {
    var occupied = Set<String>()
    for term in terms {
      let words = term.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
      guard words.count >= 3 else { continue }
      for start in 0..<words.count - 1 {
        occupied.insert(words[start...start + 1].joined(separator: " "))
        if words.count >= 4, start + 2 < words.count {
          occupied.insert(words[start...start + 2].joined(separator: " "))
        }
      }
    }
    return occupied
  }

  private static func canonicalPhrases(
    from terms: Set<String>, ownForms: Set<String>, occupied: Set<String>
  ) -> [Phrase] {
    var prefixes = Set<String>()
    var suffixes = Set<String>()
    for term in ownForms {
      let words = term.split(whereSeparator: \.isWhitespace)
      guard words.count > 1 else { continue }
      for size in 1..<min(3, words.count) {
        prefixes.insert(words.prefix(size).joined(separator: " "))
        suffixes.insert(words.suffix(size).joined(separator: " "))
      }
    }
    var phrases: [Phrase] = []
    for term in terms.sorted() {
      let words = term.split(whereSeparator: { $0.isWhitespace }).map(String.init)
      let recoversSpacing = words.count == 1
      let components = recoversSpacing ? spokenComponents(of: term) : words
      guard (2...3).contains(components.count),
            components.allSatisfy({ (1...20).contains($0.count) && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }),
            components.contains(where: { $0.contains(where: \.isUppercase) })
      else { continue }
      func unclaimed(_ canonical: [String]) -> Bool {
        let folded = canonical.joined(separator: " ")
        guard !occupied.contains(folded) else { return false }
        for size in 1..<canonical.count {
          guard !suffixes.contains(canonical.prefix(size).joined(separator: " ")),
                !prefixes.contains(canonical.suffix(size).joined(separator: " "))
          else { return false }
        }
        for start in canonical.indices {
          for end in (start + 1)...canonical.count {
            let fragment = canonical[start..<end].joined(separator: " ")
            guard fragment == folded || !ownForms.contains(fragment) else { return false }
          }
        }
        return true
      }
      guard unclaimed(components.map { $0.lowercased() }) else { continue }
      let canonical = components.map { $0.lowercased() }
      let letters = canonical.joined()
      let structured = !term.allSatisfy { $0.isLetter || $0.isWhitespace }
        || components.contains { $0.count > 1 && $0.allSatisfy(\.isUppercase) }
      phrases.append(Phrase(
        term: term, components: canonical, letters: letters, key: nameKey(letters),
        compound: recoversSpacing, structured: structured
      ))
    }
    return phrases
  }

  private static func spokenComponents(of term: String) -> [String] {
    guard (6...32).contains(term.utf8.count) else { return [] }
    let parts = term.split(separator: "-", omittingEmptySubsequences: false)
    if parts.count == 2, parts[0].allSatisfy(\.isLetter), parts[1].allSatisfy(\.isNumber) {
      return parts.map(String.init)
    }
    let domain = term.split(separator: ".", omittingEmptySubsequences: false)
    if domain.count == 2, (2...6).contains(domain[1].count), domain.allSatisfy({ $0.allSatisfy(\.isLetter) }) {
      return [String(domain[0]), "dot", String(domain[1])]
    }
    guard term.allSatisfy({ $0.isASCII && $0.isLetter }) else { return [] }
    let letters = Array(term)
    var components: [String] = []
    var start = 0
    for i in 1..<letters.count where letters[i].isUppercase {
      if letters[i - 1].isLowercase || (i + 1 < letters.count && letters[i + 1].isLowercase) {
        components.append(String(letters[start..<i]))
        start = i
      }
    }
    components.append(String(letters[start...]))
    return components
  }

  private static func namesStylesheet(
    at index: Int, tokens: [Token], in text: String
  ) -> Bool {
    var lower = index
    var upper = index
    while lower > 0, index - lower < 12,
          tokens[lower - 1].adjacent(to: tokens[lower], in: text) {
      lower -= 1
    }
    while upper + 1 < tokens.count, upper - index < 12,
          tokens[upper].adjacent(to: tokens[upper + 1], in: text) {
      upper += 1
    }
    for candidate in lower...upper where candidate != index {
      let word = text[tokens[candidate].range].lowercased()
      if stylesheetCues.contains(word) { return true }
      guard word == "style", candidate < upper,
            tokens[candidate].adjacent(to: tokens[candidate + 1], in: text)
      else { continue }
      let sheet = text[tokens[candidate + 1].range].lowercased()
      if sheet == "sheet" || sheet == "sheets" { return true }
    }
    return false
  }

  private static func isSoundAlikeOrEqual(
    _ word: String, of term: (term: String, lower: String, key: String)
  ) -> Bool {
    word == term.lower
      || (word.first == term.lower.first && withinOne(soundKey(word), term.key)
        && editDistance(word, term.lower) <= 2)
  }

  private static func wordTokens(in text: String) -> [Token] {
    var tokens: [Token] = []
    var start: String.Index?
    var index = text.startIndex
    while index < text.endIndex {
      let character = text[index]
      if character.isLetter || character.isNumber || character == "_" {
        if start == nil { start = index }
      } else if let begin = start {
        tokens.append(Token(range: begin..<index))
        start = nil
      }
      index = text.index(after: index)
    }
    if let begin = start { tokens.append(Token(range: begin..<text.endIndex)) }
    return tokens.filter { token in
      let word = text[token.range]
      return word.allSatisfy { $0.isASCII && $0.isLetter }
        || word.allSatisfy { $0.isASCII && $0.isNumber }
    }
  }

  private static func isStandalone(_ range: Range<String.Index>, in text: String) -> Bool {
    let left = text[..<range.lowerBound].reversed().prefix { !$0.isWhitespace }
    let right = text[range.upperBound...].prefix { !$0.isWhitespace }
    return left.allSatisfy { "([{\"“‘".contains($0) }
      && right.allSatisfy { ")]}\"”,.!?;:。！？".contains($0) }
  }

  private static func isCapitalizedMidSentence(
    _ range: Range<String.Index>, word: String, in text: String
  ) -> Bool {
    guard word.first?.isUppercase == true, word.dropFirst().allSatisfy(\.isLowercase) else { return false }
    var index = range.lowerBound
    while index > text.startIndex {
      index = text.index(before: index)
      let character = text[index]
      if character == " " || "\"“‘([{".contains(character) { continue }
      return !character.isNewline && !".!?。！？".contains(character)
    }
    return false
  }

  static func soundKey(_ word: String) -> String {
    let letters = Array(word.lowercased())
    var key: [Character] = []
    func append(_ character: Character) {
      if key.last != character { key.append(character) }
    }
    var index = 0
    while index < letters.count {
      let current = letters[index]
      let next = index + 1 < letters.count ? letters[index + 1] : nil
      if current == "p", next == "h" { append("f"); index += 2; continue }
      if current == "c", next == "k" { append("k"); index += 2; continue }
      switch current {
      case "x": append("k"); append("s")
      case "q": append("k")
      case "c": append(next == "e" || next == "i" || next == "y" ? "s" : "k")
      case "a", "e", "i", "o", "u", "y": append("a")
      default: append(current)
      }
      index += 1
    }
    if letters.last == "e", key.count > 2, key.last == "a" { key.removeLast() }
    return String(key)
  }

  private static func withinOne(_ left: String, _ right: String) -> Bool {
    let a = Array(left), b = Array(right)
    guard a.count >= 3, b.count >= 3, abs(a.count - b.count) <= 1 else { return false }
    if a == b { return true }
    var i = 0
    while i < a.count, i < b.count, a[i] == b[i] { i += 1 }
    if a.count == b.count { return a[(i + 1)...] == b[(i + 1)...] }
    return a.count > b.count ? a[(i + 1)...] == b[i...] : a[i...] == b[(i + 1)...]
  }

  private static func editDistance(_ left: String, _ right: String) -> Int {
    let a = Array(left), b = Array(right)
    var previous = Array(0...b.count)
    for (i, x) in a.enumerated() {
      var current = [i + 1]
      for (j, y) in b.enumerated() {
        current.append(min(previous[j + 1] + 1, current[j] + 1, previous[j] + (x == y ? 0 : 1)))
      }
      previous = current
    }
    return previous[b.count]
  }
}
