import Foundation
import NaturalLanguage

enum NoteCleanupRejection: String, Equatable, Sendable {
  case empty
  case longerThanRaw
  case droppedFact
  case inventedFact
  case negationChanged
  case tooManyNewWords
  case droppedContent
  case protectedFormChanged
}

struct NoteCleanupVerifier: Sendable {
  var maximumNewWordFraction = 0.15
  var minimumNewWordAllowance = 0
  var minimumContentCoverage = 0.8
  var ramblingNewWordFraction = 0.3
  var ramblingMaximumNewWords = 4
  var ramblingContentCoverage = 0.6
  var ramblingMinimumWords = 14
  var ramblingMinimumNoise = 3
  var strict = false
  var exactContent = false

  func verify(
    raw: String,
    cleaned: String,
    protectedForms: [String] = [],
    destinationTitle: String? = nil
  ) -> NoteCleanupRejection? {
    let cleaned = Self.expandingFrequencyAdverbs(in: cleaned, raw: raw)
    var verdict = verifyWords(raw: raw, cleaned: cleaned, protectedForms: protectedForms)
    if verdict != nil, let destinationTitle,
      let withoutCue = Self.removingDestinationCue(from: raw, title: destinationTitle)
    {
      verdict = verifyWords(raw: withoutCue, cleaned: cleaned, protectedForms: protectedForms)
    }
    if let verdict { return verdict }
    let spokenRaw = destinationTitle.flatMap { Self.removingDestinationCue(from: raw, title: $0) } ?? raw
    if !Self.spokenYearsSurvive(raw: spokenRaw, cleaned: cleaned) { return .droppedFact }
    if !Self.repeatedNamesSurvive(raw: spokenRaw, cleaned: cleaned) { return .droppedContent }
    if strict, let rejection = Self.strictRejection(raw: spokenRaw, cleaned: cleaned) { return rejection }
    if exactContent, !Self.everyContentWordSurvives(raw: spokenRaw, cleaned: cleaned) { return .droppedContent }
    return nil
  }

  static func spokenYearsSurvive(raw: String, cleaned: String) -> Bool {
    let input = tokens(raw).map(\.key)
    let output = tokens(cleaned).map(\.key)
    for index in input.indices {
      guard let head = Int(input[index]), head == 19 || head == 20, index + 1 < input.count,
        let second = Int(input[index + 1])
      else { continue }
      guard head == 20 ? (10...39).contains(second) : (50...99).contains(second) else { continue }
      var sequence = [input[index], input[index + 1]]
      var value = head * 100 + second
      if second >= 20, second % 10 == 0, index + 2 < input.count, let ones = Int(input[index + 2]), (1...9).contains(ones) {
        sequence.append(input[index + 2])
        value += ones
      }
      let keptSpoken = output.indices.contains { start in
        start + sequence.count <= output.count && Array(output[start..<(start + sequence.count)]) == sequence
      }
      if !keptSpoken, !output.contains(String(value)) { return false }
    }
    return true
  }

  static func repeatedNamesSurvive(raw: String, cleaned: String) -> Bool {
    let input = tokens(raw).map(\.key)
    let output = tokens(cleaned).map(\.key)
    guard input.count >= 3 else { return true }
    for index in 0..<(input.count - 2) where input[index + 1] == "and" && input[index] == input[index + 2] {
      let word = input[index]
      if functionWords.contains(word) || fillerWords.contains(word) || Int(word) != nil { continue }
      if output.filter({ $0 == word }).count < input.filter({ $0 == word }).count { return false }
    }
    return true
  }

  static let spokenEquivalents: [String: [String]] = [
    "upon": ["on"], "gonna": ["going", "to"], "wanna": ["want", "to"], "gotta": ["have", "to"],
    "kinda": ["kind", "of"], "sorta": ["sort", "of"],
  ]

  static func everyContentWordSurvives(raw: String, cleaned: String) -> Bool {
    let output = tokens(cleaned)
    let kept = Set(output.map(\.stem))
    let outputKeys = output.map(\.key)
    let input = tokens(removingLeadIns(from: raw))
    var exempt = Set<Int>()
    for marker in correctionMarkerPositions(in: input) where input[marker].key != "sorry" {
      var next = marker + 2
      while next < input.count, ["the", "on", "at", "to"].contains(input[next].key) { next += 1 }
      guard next < input.count, input[next].isFact else { continue }
      exempt.insert(marker)
      exempt.insert(marker + 1)
      for index in max(0, marker - 3)..<marker where input[index].isFact { exempt.insert(index) }
    }
    return input.indices.allSatisfy { index in
      let token = input[index]
      if exempt.contains(index) || kept.contains(token.stem) { return true }
      if ["kinda", "sorta"].contains(token.key) { return true }
      if token.key == "honest", index == 2, input[0].key == "to", input[1].key == "be" { return true }
      if let phrase = spokenEquivalents[token.key] {
        let next = input[(index + 1)...].first { !functionWords.contains($0.key) && !fillerWords.contains($0.key) }?.key
        let found = outputKeys.indices.contains { start in
          start + phrase.count <= outputKeys.count && Array(outputKeys[start..<(start + phrase.count)]) == phrase
            && (next == nil || outputKeys[(start + phrase.count)...].prefix(3).contains(next!))
        }
        if found { return true }
      }
      return (functionWords.contains(token.key) || fillerWords.contains(token.key)) && !limitingWords.contains(token.key)
    }
  }

  static let limitingWords: Set<String> = ["just", "only", "little", "bit", "few", "slightly"]

  static let approximationWords: Set<String> = ["about", "around", "roughly", "approximately", "almost", "nearly", "approx"]

  static func strictRejection(raw: String, cleaned: String) -> NoteCleanupRejection? {
    let spoken = raw.lowercased().replacingOccurrences(of: "’", with: "'")
    let written = cleaned.lowercased().replacingOccurrences(of: "’", with: "'")
    func matches(_ text: String, _ pattern: String) -> Int {
      guard let regex = Self.boundaryRegex(pattern) else { return 0 }
      return Self.countMatches(text, regex)
    }
    func has(_ text: String, _ pattern: String) -> Bool { matches(text, pattern) > 0 }
    let rawTokens = tokens(raw)
    let outTokens = tokens(cleaned)
    let collapsedRawTokens = collapsingStutters(rawTokens)
    // v18 floors on the raw string, kept ahead of the per-occurrence checks so
    // that v19 rejects at least everything v18 rejects (punctuation inside a
    // phrase still counts as a missing phrase).
    for (_, regex) in Self.aspectRegexes {
      guard let regex else { continue }
      if Self.countMatches(spoken, regex) > 0, Self.countMatches(written, regex) == 0 { return .droppedContent }
    }
    for (_, regex) in Self.v18HedgeRegexes {
      guard let regex else { continue }
      if Self.countMatches(spoken, regex) > 0, Self.countMatches(written, regex) == 0 { return .droppedContent }
    }
    let writtenKeys = outTokens.map(\.key).joined(separator: " ")
    for (_, regex) in Self.aspectRegexes {
      guard let regex else { continue }
      let collapsedRaw = collapsedRawTokens.map(\.key).joined(separator: " ")
      if Self.countMatches(collapsedRaw, regex) > Self.countMatches(writtenKeys, regex) { return .droppedContent }
    }
    for quantity in ["few", "little"] {
      let rawArticle = has(spoken, "a " + quantity)
      let rawBare = has(spoken, quantity)
      if rawBare, rawArticle != has(written, "a " + quantity), has(written, quantity) { return .droppedContent }
    }
    if !limitingWordsSurvive(
      raw: collapsingStutters(tokens(removingLeadIns(from: raw))), output: outTokens
    ) { return .droppedContent }
    if !numbersSurvive(raw: rawTokens, output: outTokens) { return .droppedContent }
    if !numericGroupingSurvives(raw: rawTokens, output: outTokens) { return .droppedContent }
    if !reportedClausesStayReports(raw: rawTokens, output: outTokens) { return .droppedContent }
    if !negationOccurrencesSurvive(raw: raw, cleaned: cleaned) { return .droppedContent }
    if !reasonClausesSurvive(raw: rawTokens, output: outTokens) { return .droppedContent }
    let questionOpener = "(?:^|[,.;!?:]\\s*|\\b(?:and|but|so|also|um|uh|okay|well)\\s+)((?:can|could|should|would|will|shall|do|does|did) (?:we|you|i|they|he|she|it|someone|anyone|there)|what if|how about|why not|why don't|(?:is|are) (?:it|we|there|this|that))\\b"
    if let pattern = try? NSRegularExpression(pattern: questionOpener) {
      let range = NSRange(spoken.startIndex..., in: spoken)
      for match in pattern.matches(in: spoken, range: range) {
        guard let pairRange = Range(match.range(at: 1), in: spoken) else { continue }
        if !written.contains("?"), !has(written, String(spoken[pairRange])) { return .droppedContent }
      }
    }
    if spoken.contains("?"), !written.contains("?") { return .droppedContent }
    if !approximationsSurvive(raw: rawTokens, output: outTokens) { return .droppedContent }
    if !hedgesSurvive(raw: collapsedRawTokens, output: outTokens) { return .droppedContent }
    if has(written, "no wait|wait no|scratch that") { return .droppedContent }
    let valueWord = "[a-z0-9]+(?:-[a-z0-9]+)?"
    if let pattern = try? NSRegularExpression(
      pattern: "(" + valueWord + "),?\\s+(?:no wait|wait no|no(?! one| longer| more| matter| problem)|sorry|i mean|scratch that),?\\s+(?:the |on |at |to )?(" + valueWord + ")"
    ) {
      let range = NSRange(spoken.startIndex..., in: spoken)
      let outKeys = Set(outTokens.map(\.key))
      for match in pattern.matches(in: spoken, range: range) {
        guard let firstRange = Range(match.range(at: 1), in: spoken), let secondRange = Range(match.range(at: 2), in: spoken) else { continue }
        let first = tokens(String(spoken[firstRange])).first
        let second = tokens(String(spoken[secondRange])).first
        guard let first, let second, first.isFact, second.isFact, first.key != second.key else { continue }
        if outKeys.contains(first.key), rawTokens.filter({ $0.key == first.key }).count == 1 { return .droppedFact }
      }
    }
    return nil
  }

  static let hedgeSynonymPairs: [[[String]]] = [
    [["kind", "of"], ["sort", "of"]],
    [["almost"], ["nearly"]],
    [["roughly"], ["approximately"]],
  ]

  static func hedgeSynonyms(_ phrase: [String]) -> [[String]] {
    hedgeSynonymPairs.first { $0.contains(phrase) } ?? []
  }

  static func hedgesSurvive(raw: [Token], output: [Token]) -> Bool {
    struct Occurrence {
      let phrase: [String]
      let start: Int
    }
    var matched = Set<String>()
    var matchedAt: [String: Int] = [:]
    var unmatched: [Occurrence] = []
    func key(_ phrase: [String], _ start: Int) -> String { phrase.joined(separator: " ") + "@" + String(start) }
    func follower(_ phrase: [String], _ start: Int, _ tokens: [Token]) -> String? {
      let first = start + phrase.count
      guard first < tokens.count else { return nil }
      return tokens[first...].first(where: isContentish)?.stem
    }
    func followers(_ phrase: [String], _ start: Int, _ tokens: [Token]) -> [String] {
      let first = start + phrase.count
      guard first < tokens.count else { return [] }
      return Array(tokens[first...].filter(isContentish).prefix(2).map(\.stem))
    }
    func context(_ phrase: [String], _ start: Int, _ tokens: [Token]) -> Set<String> {
      let low = max(0, start - 4), high = min(tokens.count - 1, start + phrase.count + 3)
      return Set(tokens[low...high].filter(isContentish).map(\.stem))
    }

    for phrase in hedgePhrases {
      let rawStarts = phraseStarts(phrase, in: raw)
      guard !rawStarts.isEmpty else { continue }
      let outputStarts = phraseStarts(phrase, in: output)
      var used = Set<Int>()
      for start in rawStarts {
        let nearby = context(phrase, start, raw)
        let match = outputStarts.first { candidate in
          guard !used.contains(candidate) else { return false }
          guard !nearby.isEmpty else { return true }
          return !context(phrase, candidate, output).isDisjoint(with: nearby)
        }
        if let match {
          used.insert(match)
          matched.insert(key(phrase, start))
          matchedAt[key(phrase, start)] = match
        } else {
          unmatched.append(Occurrence(phrase: phrase, start: start))
        }
      }
    }
    guard !unmatched.isEmpty else { return true }

    for occurrence in unmatched {
      let phrase = occurrence.phrase
      let start = occurrence.start
      guard let own = follower(phrase, start, raw), output.contains(where: { $0.stem == own }) else { return false }
      let rawStarts = phraseStarts(phrase, in: raw)
      // A kept hedge earlier in the same clause may cover a later coordinated one.
      let elided = rawStarts.contains { partner in
        guard partner < start, matched.contains(key(phrase, partner)), start - partner <= 8 else { return false }
        guard let other = follower(phrase, partner, raw) else { return false }
        let link = raw[(partner + phrase.count)..<start].map(\.key)
        let coordinatedByOr = link.contains("or")
        let coordinated = coordinatedByOr || link.contains("and")
          || (partner...start).contains { raw[$0].commaBefore }
        guard coordinated else { return false }
        guard coordinatedByOr || other != own else { return false }
        guard let at = matchedAt[key(phrase, partner)], follower(phrase, at, output) == other else { return false }
        return other != own || followers(phrase, at, output) == followers(phrase, partner, raw)
      }
      if elided { continue }
      // A near-synonym hedge that survives in the output may cover its twin.
      let synonyms = hedgeSynonyms(phrase)
      let folded = !synonyms.isEmpty && synonyms.contains { other in
        guard other != phrase else { return false }
        if startsHedge(other, at: start + phrase.count, in: raw),
          let at = matchedAt[key(other, start + phrase.count)],
          follower(other, at, output) == own
        {
          return true
        }
        guard start >= other.count, startsHedge(other, at: start - other.count, in: raw),
          let at = matchedAt[key(other, start - other.count)]
        else { return false }
        return follower(other, at, output) == own
      }
      if !folded { return false }
    }
    return true
  }

  static let limitingKeys: Set<String> = ["just", "only", "little", "bit", "slightly", "few"]

  static func boundaryRegex(_ pattern: String) -> NSRegularExpression? {
    try? NSRegularExpression(pattern: "(?<![\\w'-])(" + pattern + ")(?![\\w'-])")
  }

  static func countMatches(_ text: String, _ regex: NSRegularExpression) -> Int {
    regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
  }

  static let aspectPatterns = ["yet", "still", "anymore", "any more"]

  static let aspectRegexes: [(String, NSRegularExpression?)] = aspectPatterns.map { ($0, boundaryRegex($0)) }

  static let v18HedgePhrases: [[String]] = [
    ["maybe"], ["probably"], ["perhaps"], ["possibly"], ["might"], ["i", "think"], ["i", "guess"],
    ["not", "sure"], ["so", "far"], ["for", "the", "most", "part"], ["at", "least"], ["at", "most"],
    ["only"], ["unless"], ["except"], ["instead", "of"], ["rather", "than"], ["especially"], ["mostly"],
    ["mainly"], ["primarily"], ["particularly"],
  ]

  static let v18HedgeRegexes: [(String, NSRegularExpression?)] = v18HedgePhrases.map {
    ($0.joined(separator: " "), boundaryRegex($0.joined(separator: " ")))
  }

  static let hedgePhrases: [[String]] = [
    ["maybe"], ["probably"], ["perhaps"], ["possibly"], ["might"], ["i", "think"], ["i", "guess"],
    ["not", "sure"], ["so", "far"], ["for", "the", "most", "part"], ["at", "least"], ["at", "most"],
    ["only"], ["unless"], ["except"], ["instead", "of"], ["rather", "than"], ["especially"], ["mostly"],
    ["mainly"], ["primarily"], ["particularly"], ["kind", "of"], ["sort", "of"], ["roughly"],
    ["approximately"], ["almost"], ["nearly"],
  ]

  static func phraseStarts(_ phrase: [String], in tokens: [Token]) -> [Int] {
    guard !phrase.isEmpty, tokens.count >= phrase.count else { return [] }
    let keys = tokens.map(\.key)
    var result: [Int] = []
    for start in 0...(keys.count - phrase.count) where Array(keys[start..<(start + phrase.count)]) == phrase {
      result.append(start)
    }
    return result
  }

  static func startsHedge(_ phrase: [String], at start: Int, in tokens: [Token]) -> Bool {
    guard start >= 0, start + phrase.count <= tokens.count else { return false }
    return Array(tokens[start..<(start + phrase.count)].map(\.key)) == phrase
  }

  static func isSymbolToken(_ token: Token) -> Bool {
    token.key.count == 1 && token.key.first.map { symbols.contains($0) } == true
  }

  static func isContentish(_ token: Token) -> Bool {
    !functionWords.contains(token.key) && !fillerWords.contains(token.key)
      && !limitingKeys.contains(token.key) && !isSymbolToken(token)
  }

  static func modifierAnchorIndex(in tokens: [Token], at index: Int) -> Int? {
    for step in 1...3 where index + step < tokens.count {
      if isContentish(tokens[index + step]) { return index + step }
    }
    for step in 1...3 where index - step >= 0 {
      if isContentish(tokens[index - step]) { return index - step }
    }
    return nil
  }

  static func limitingWordsSurvive(raw: [Token], output: [Token]) -> Bool {
    let anchors = raw.indices.compactMap { index -> (Int, Int)? in
      guard limitingKeys.contains(raw[index].key) else { return nil }
      return modifierAnchorIndex(in: raw, at: index).map { (index, $0) }
    }
    guard !anchors.isEmpty else { return true }
    let outputLimits = output.indices.filter { limitingKeys.contains(output[$0].key) }
    guard outputLimits.count >= anchors.count else { return false }
    var used = Set<Int>()
    var deferred: [Int] = []
    for anchor in anchors {
      let anchorStem = raw[anchor.1].stem
      let outputAnchors = output.indices.filter { output[$0].stem == anchorStem }
      if outputAnchors.isEmpty {
        deferred.append(anchor.0)
        continue
      }
      guard let match = outputLimits.first(where: { candidate in
        !used.contains(candidate) && outputAnchors.contains { abs(candidate - $0) <= 3 }
      }) else { return false }
      used.insert(match)
    }
    for _ in deferred {
      guard let match = outputLimits.first(where: { !used.contains($0) }) else { return false }
      used.insert(match)
    }
    return true
  }

  static let numberWordValues: [String: Int] = [
    "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
    "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
    "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
    "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    "dozen": 12,
  ]

  static let numberMultipliers: [String: Int] = ["hundred": 100, "thousand": 1_000, "million": 1_000_000, "billion": 1_000_000_000]

  static let maximumNumericDigits = 12

  static func mergedDigits(_ keys: [String]) -> String {
    var pieces: [String] = []
    var index = 0
    while index < keys.count {
      if index + 1 < keys.count, let head = Int(keys[index]), keys[index].count >= 2,
        keys[index].count <= maximumNumericDigits, head % 10 == 0, keys[index + 1].count == 1,
        let ones = Int(keys[index + 1]), (1...9).contains(ones),
        !head.addingReportingOverflow(ones).overflow
      {
        pieces.append(String(head + ones))
        index += 2
      } else {
        pieces.append(keys[index])
        index += 1
      }
    }
    return pieces.joined()
  }

  static func addingOverflowSafe(_ base: Int, _ value: Int) -> Int? {
    let (sum, overflow) = base.addingReportingOverflow(value)
    return overflow ? nil : sum
  }

  static func multiplyingOverflowSafe(_ base: Int, _ factor: Int) -> Int? {
    let (product, overflow) = base.multipliedReportingOverflow(by: factor)
    return overflow ? nil : product
  }

  static func numericValue(_ keys: [String]) -> Int? {
    var total = 0
    var current = 0
    var sawNumber = false
    for key in keys {
      if let value = numberWordValues[key] {
        guard let sum = addingOverflowSafe(current, value) else { return nil }
        current = sum
        sawNumber = true
      } else if let multiplier = numberMultipliers[key] {
        guard let product = multiplyingOverflowSafe(max(current, 1), multiplier) else { return nil }
        guard let sum = addingOverflowSafe(total, product) else { return nil }
        total = sum
        current = 0
        sawNumber = true
      } else if key.allSatisfy(\.isNumber), key.count <= maximumNumericDigits, let digits = Int(key) {
        guard let sum = addingOverflowSafe(current, digits) else { return nil }
        current = sum
        sawNumber = true
      } else {
        return nil
      }
    }
    guard sawNumber else { return nil }
    return addingOverflowSafe(total, current)
  }

  static func numericGroupCandidates(_ keys: [String]) -> Set<String> {
    var candidates = Set<String>([keys.joined(), mergedDigits(keys)])
    if let value = numericValue(keys) { candidates.insert(String(value)) }
    candidates.insert(keys.map { ordinalDigits[$0] ?? $0 }.joined())
    candidates.insert(keys.map { ordinalDigits[$0].map { $0.filter(\.isNumber) } ?? $0 }.joined())
    return candidates
  }

  static let numericGapFillers: Set<String> = ["um", "uh", "erm", "uhm", "hmm", "er", "ah"]

  static func collapsingStutters(_ tokens: [Token]) -> [Token] {
    let signal = tokens.indices.filter { !numericGapFillers.contains(tokens[$0].key) }
    guard signal.count >= 2 else { return tokens }
    var remove = Set<Int>()
    var position = 0
    while position < signal.count {
      var matched = 0
      for length in 1...6 where position + 2 * length <= signal.count {
        let first = signal[position..<(position + length)].map { tokens[$0].key }
        let second = signal[(position + length)..<(position + 2 * length)].map { tokens[$0].key }
        guard first == second, !first.allSatisfy({ functionWords.contains($0) && $0.count <= 2 }) else { continue }
        guard !tokens[signal[position + length]].startsSentence else { break }
        matched = length
        break
      }
      guard matched > 0 else {
        position += 1
        continue
      }
      let unit = signal[position..<(position + matched)].map { tokens[$0].key }
      var copies = 2
      while position + (copies + 1) * matched <= signal.count,
        signal[(position + copies * matched)..<(position + (copies + 1) * matched)].map({ tokens[$0].key }) == unit,
        !tokens[signal[position + copies * matched]].startsSentence
      {
        copies += 1
      }
      let stop = signal[position + copies * matched - 1]
      for index in (signal[position + matched - 1] + 1)...stop { remove.insert(index) }
      position += copies * matched
    }
    guard !remove.isEmpty else { return tokens }
    return tokens.enumerated().filter { !remove.contains($0.offset) }.map(\.element)
  }

  static func collapsingNumberRepeats(_ tokens: [Token]) -> [Token] {
    var result: [Token] = []
    var index = 0
    while index < tokens.count {
      let token = tokens[index]
      guard token.isNumeric else {
        result.append(token)
        index += 1
        continue
      }
      var copies = 1
      var last = index
      var fillerSeen = false
      var probe = index + 1
      while probe < tokens.count {
        var scan = probe
        var sawFiller = false
        while scan < tokens.count, !tokens[scan].isNumeric,
          fillerWords.contains(tokens[scan].key) || disfluencies.contains(tokens[scan].key)
        {
          sawFiller = true
          scan += 1
        }
        guard scan < tokens.count, tokens[scan].isNumeric, tokens[scan].key == token.key else { break }
        copies += 1
        fillerSeen = fillerSeen || sawFiller
        last = scan
        probe = scan + 1
      }
      let beforeRun = result.last.map { !$0.isNumeric } ?? true
      let afterRun = last + 1 >= tokens.count || !tokens[last + 1].isNumeric
      result.append(token)
      index = copies >= 2 && (fillerSeen || (beforeRun && afterRun)) ? last + 1 : index + 1
    }
    return result
  }

  static let pronounOneDeterminers: Set<String> = [
    "the", "this", "that", "these", "those", "my", "your", "his", "her", "their", "its", "our",
    "which", "each", "every", "another", "some", "any", "no", "same", "only", "other", "next",
  ]

  static func numericStream(_ tokens: [Token]) -> [Token] {
    var result: [Token] = []
    for (index, token) in tokens.enumerated() where !numericGapFillers.contains(token.key) {
      if token.key == "1" {
        if index > 0, pronounOneDeterminers.contains(tokens[index - 1].key) { continue }
        if index + 1 < tokens.count {
          let next = tokens[index + 1].key
          let verbish = next.hasSuffix("ing") || next.hasSuffix("ed")
            || ["is", "was", "are", "were", "will", "can", "could", "would", "should", "does", "do", "did", "has", "have", "had", "that", "who", "which"].contains(next)
          if verbish { continue }
        }
      }
      result.append(token)
    }
    return result
  }

  static func numericGroups(_ tokens: [Token]) -> [[String]] {
    var groups: [[String]] = []
    var current: [String] = []
    func close() {
      if !current.isEmpty { groups.append(current) }
      current = []
    }
    for token in tokens {
      if isSymbolToken(token) { continue }
      if token.isNumeric {
        current.append(token.key)
      } else {
        close()
      }
    }
    close()
    return groups
  }

  static func numericGroupsWithSeparators(_ tokens: [Token]) -> [(keys: [String], commaBefore: Bool)] {
    var groups: [(keys: [String], commaBefore: Bool)] = []
    var current: [String] = []
    var commaBefore = false
    var previousWasWordNumber = false
    func close() {
      if !current.isEmpty { groups.append((current, commaBefore)) }
      current = []
    }
    for token in tokens {
      if isSymbolToken(token) { continue }
      if token.isNumeric {
        let commaSplit = token.commaBefore
          && (token.isWordNumber || previousWasWordNumber || token.spaceBefore)
        let hyphenSplit = token.hyphenBefore
          && (token.key.count >= 3 || (current.last?.count ?? 0) >= 3)
        let split = commaSplit || hyphenSplit
        if split { close() }
        if current.isEmpty { commaBefore = split }
        current.append(token.key)
        previousWasWordNumber = token.isWordNumber
      } else {
        close()
        previousWasWordNumber = false
      }
    }
    close()
    return groups
  }

  static func correctionMarkerTokenIndices(_ tokens: [Token]) -> [Int] {
    var positions = correctionMarkerPositions(in: tokens)
    for (index, token) in tokens.enumerated() {
      if token.key == "mean", index > 0, tokens[index - 1].key == "i" { positions.append(index) }
      if token.key == "actually" { positions.append(index) }
    }
    return positions.sorted()
  }

  static func droppingCorrectedNumbers(_ tokens: [Token]) -> [Token] {
    let markers = correctionMarkerTokenIndices(tokens)
    guard !markers.isEmpty else { return tokens }
    var dropped = Set<Int>()
    for marker in markers {
      var index = marker - 1
      while index >= 0, !tokens[index].isNumeric, marker - index <= 3 { index -= 1 }
      guard index >= 0, tokens[index].isNumeric, marker - index <= 3 else { continue }
      while index >= 0, tokens[index].isNumeric {
        dropped.insert(index)
        index -= 1
      }
    }
    guard !dropped.isEmpty else { return tokens }
    return tokens.enumerated().filter { !dropped.contains($0.offset) }.map(\.element)
  }

  static func numbersSurvive(raw: [Token], output: [Token]) -> Bool {
    let raw = droppingCorrectedNumbers(numericStream(collapsingNumberRepeats(raw)))
    let output = droppingCorrectedNumbers(numericStream(collapsingNumberRepeats(output)))
    let rawGroups = numericGroups(raw)
    guard !rawGroups.isEmpty else { return true }
    let outputCandidates = numericGroups(output).map(numericGroupCandidates)
    var used = Set<Int>()
    var index = 0
    while index < rawGroups.count {
      let single = numericGroupCandidates(rawGroups[index])
      if let match = outputCandidates.indices.first(where: {
        !used.contains($0) && !outputCandidates[$0].isDisjoint(with: single)
      }) {
        used.insert(match)
        index += 1
        continue
      }
      if index + 1 < rawGroups.count {
        let pair = numericGroupCandidates(rawGroups[index] + rawGroups[index + 1])
        if let match = outputCandidates.indices.first(where: {
          !used.contains($0) && !outputCandidates[$0].isDisjoint(with: pair)
        }) {
          used.insert(match)
          index += 2
          continue
        }
      }
      return false
    }
    return true
  }

  static func numericGroupingSurvives(raw: [Token], output: [Token]) -> Bool {
    let raw = droppingCorrectedNumbers(numericStream(collapsingNumberRepeats(raw)))
    let output = droppingCorrectedNumbers(numericStream(collapsingNumberRepeats(output)))
    let rawGroups = numericGroupsWithSeparators(raw)
    guard rawGroups.count > 1, rawGroups.dropFirst().contains(where: \.commaBefore) else { return true }
    return numericGroupsWithSeparators(output).count == rawGroups.count
  }

  static func approximationsSurvive(raw: [Token], output: [Token]) -> Bool {
    var pairs: [(approx: Int, number: Int)] = []
    for (index, token) in raw.enumerated() where approximationWords.contains(token.key) {
      guard index + 1 < raw.count, raw[index + 1].isNumeric else { continue }
      pairs.append((index, index + 1))
    }
    guard !pairs.isEmpty else { return true }
    let outputPairs = output.indices.compactMap { index -> (approx: Int, number: Int)? in
      guard approximationWords.contains(output[index].key), index + 1 < output.count,
        output[index + 1].isNumeric
      else { return nil }
      return (index, index + 1)
    }
    guard outputPairs.count >= pairs.count else { return false }
    var used = Set<Int>()
    for pair in pairs {
      let candidates = numericGroupCandidates([raw[pair.number].key])
      guard let match = outputPairs.indices.first(where: { candidate in
        !used.contains(candidate) && !numericGroupCandidates([output[outputPairs[candidate].number].key]).isDisjoint(with: candidates)
      }) else { return false }
      used.insert(match)
    }
    return true
  }

  static let finiteVerbBases: Set<String> = [
    "do", "have", "be", "get", "use", "take", "make", "give", "go", "come", "sell", "buy", "pay",
    "send", "call", "text", "email", "move", "fix", "build", "run", "open", "close", "start", "stop",
    "check", "ask", "tell", "show", "write", "read", "put", "set", "cut", "pick", "drop", "clean",
    "pack", "wash", "paint", "order", "book", "schedule", "confirm", "cancel", "postpone", "review",
    "submit", "file", "print", "scan", "deliver", "ship", "load", "install", "replace", "repair",
    "test", "measure", "count", "sign", "fill", "ring", "type", "reply", "forward", "note", "lock",
    "wait", "return", "arrive", "help", "decide", "realize", "remember", "forget", "bring", "keep",
    "add", "remove", "prepare", "need", "want",
  ]

  static let pastTenseVerbs: Set<String> = [
    "moved", "texted", "sent", "called", "finished", "fixed", "changed", "added", "removed", "dropped",
    "picked", "prepared", "cleaned", "packed", "washed", "painted", "ordered", "booked", "scheduled",
    "confirmed", "cancelled", "canceled", "postponed", "emailed", "messaged", "paid", "bought", "sold",
    "got", "made", "took", "gave", "told", "said", "asked", "met", "spoke", "wrote", "left", "kept",
    "found", "saw", "heard", "thought", "brought", "built", "broke", "began", "chose", "drove", "ate",
    "fell", "felt", "held", "led", "lost", "meant", "ran", "sat", "slept", "stood", "taught", "threw",
    "understood", "wore", "won", "read", "put", "set", "cut", "hit", "shut", "did", "had", "went",
    "came", "showed", "reminded", "invited", "visited", "updated", "reviewed", "submitted", "filed",
    "printed", "scanned", "delivered", "shipped", "loaded", "unloaded", "installed", "replaced",
    "repaired", "checked", "tested", "measured", "counted", "signed", "filled", "rang", "typed",
    "replied", "forwarded", "noted", "locked", "unlocked", "opened", "closed", "started", "stopped",
    "waited", "returned", "arrived", "helped", "decided", "realized", "remembered", "forgot", "noticed",
  ]

  static let irregularBases: [String: String] = [
    "sent": "send", "told": "tell", "said": "say", "made": "make", "took": "take", "gave": "give",
    "got": "get", "went": "go", "came": "come", "saw": "see", "found": "find", "left": "leave",
    "kept": "keep", "met": "meet", "paid": "pay", "bought": "buy", "sold": "sell", "wrote": "write",
    "thought": "think", "brought": "bring", "built": "build", "broke": "break", "began": "begin",
    "chose": "choose", "drove": "drive", "ate": "eat", "fell": "fall", "felt": "feel", "held": "hold",
    "heard": "hear", "led": "lead", "lost": "lose", "meant": "mean", "ran": "run", "sat": "sit",
    "slept": "sleep", "stood": "stand", "taught": "teach", "threw": "throw", "understood": "understand",
    "wore": "wear", "won": "win", "shut": "shut", "did": "do", "had": "have", "rang": "ring",
    "spoke": "speak", "forgot": "forget",
  ]

  static func baseForms(of past: String) -> Set<String> {
    if let base = irregularBases[past] { return [base] }
    var forms = Set<String>()
    if past.hasSuffix("ied"), past.count > 4 {
      forms.insert(String(past.dropLast(3)) + "y")
      forms.insert(String(past.dropLast(2)))
    }
    if past.hasSuffix("ed"), past.count > 3 {
      let stripped = String(past.dropLast(2))
      forms.insert(stripped)
      forms.insert(stripped + "e")
      if stripped.count > 2, let last = stripped.last, stripped.dropLast().last == last {
        forms.insert(String(stripped.dropLast()))
      }
      if stripped.count > 2, "aeiou".contains(stripped.suffix(2).first ?? " ") {
        forms.insert(String(stripped.dropLast()))
      }
    }
    forms.insert(past)
    return forms
  }

  static func reportedClausesStayReports(raw: [Token], output: [Token]) -> Bool {
    guard raw.count > 1 else { return true }
    let sentenceStarts = output.indices.filter { output[$0].startsSentence }
    guard !sentenceStarts.isEmpty else { return true }
    for index in raw.indices where raw[index].key == "i" || raw[index].key == "we" {
      var verbIndex: Int?
      var step = 1
      while index + step < raw.count, step <= 2 {
        let key = raw[index + step].key
        if pastTenseVerbs.contains(key) || finiteVerbBases.contains(key) { verbIndex = index + step; break }
        if functionWords.contains(key) || fillerWords.contains(key) || key == "just" || key == "only" { step += 1; continue }
        break
      }
      guard let verbIndex,
        let objectIndex = raw[(verbIndex + 1)...].firstIndex(where: isContentish),
        objectIndex <= verbIndex + 3
      else { continue }
      let objectStem = raw[objectIndex].stem
      let bases = baseForms(of: raw[verbIndex].key)
      let baseOnly = bases.subtracting([raw[verbIndex].key])
      guard !rawAlreadyCarriesVerb(raw, bases: baseOnly, objectStem: objectStem) else { continue }
      if pastTenseVerbs.contains(raw[verbIndex].key) {
        for outIndex in sentenceStarts where baseOnly.contains(output[outIndex].key) {
          let window = output.indices.filter { $0 > outIndex && $0 <= outIndex + 4 }
          if window.contains(where: { output[$0].stem == objectStem }) { return false }
        }
      } else {
        let infinitiveMarkers: Set<String> = ["to", "him", "her", "them", "us", "me", "it"]
        let finiteForms = bases.union([raw[verbIndex].key])
        for outIndex in output.indices where finiteForms.contains(output[outIndex].key) {
          guard outIndex > 0, infinitiveMarkers.contains(output[outIndex - 1].key) else { continue }
          if verbIndex > 0, raw[verbIndex - 1].key == "to" { continue }
          let window = output.indices.filter { $0 > outIndex && $0 <= outIndex + 4 }
          if window.contains(where: { output[$0].stem == objectStem }) { return false }
        }
      }
    }
    return true
  }

  static func rawAlreadyCarriesVerb(_ raw: [Token], bases: Set<String>, objectStem: String) -> Bool {
    for (index, token) in raw.enumerated() where bases.contains(token.key) {
      let window = raw.indices.filter { $0 > index && $0 <= index + 4 }
      if window.contains(where: { raw[$0].stem == objectStem }) { return true }
    }
    return false
  }

  static func negationKind(_ key: String) -> String {
    key == "not" || key.hasSuffix("n't") ? "not" : key
  }

  static func negationOccurrencesSurvive(raw: String, cleaned: String) -> Bool {
    let raw = tokens(removingIdioms(from: raw))
    let output = tokens(removingIdioms(from: cleaned))
    func signatures(_ tokens: [Token]) -> [String] {
      var result: [String] = []
      for (index, token) in tokens.enumerated() where isNegation(token.key) {
        let rest = tokens.indices.filter { $0 > index }
        let follower = rest.first { !functionWords.contains(tokens[$0].key) && !isNegation(tokens[$0].key) }
        let object = follower.flatMap { head in
          rest.first {
            !functionWords.contains(tokens[$0].key) && !fillerWords.contains(tokens[$0].key)
              && !isNegation(tokens[$0].key)
          }
        }
        result.append(
          negationKind(token.key) + "|" + (follower.map { tokens[$0].stem } ?? "")
            + "|" + (object.map { tokens[$0].stem } ?? "")
        )
      }
      return result.sorted()
    }
    return signatures(raw) == signatures(output)
  }

  static func reasonClausesSurvive(raw: [Token], output: [Token]) -> Bool {
    let kept = Set(output.map(\.stem))
    let keys = raw.map(\.key)
    for (index, key) in keys.enumerated() {
      if key == "for" || key == "in" {
        var next = index + 1
        guard next < keys.count, ["the", "a", "an", "my", "our", "his", "her", "their"].contains(keys[next]) else { continue }
        next += 1
        var steps = 0
        while next < keys.count, steps < 2,
          functionWords.contains(keys[next]) || fillerWords.contains(keys[next])
        {
          next += 1
          steps += 1
        }
        guard next < keys.count, isContentish(raw[next]), !["most", "least"].contains(keys[next]) else { continue }
        if !kept.contains(raw[next].stem) { return false }
      }
      if ["because", "since"].contains(key) {
        var found = 0
        var next = index + 1
        var checked = 0
        while next < keys.count, found < 2, checked < 5 {
          let token = raw[next]
          if token.isNumeric || isContentish(token) {
            if !kept.contains(token.stem) { return false }
            found += 1
          }
          next += 1
          checked += 1
        }
      }
      if key == "so", index + 1 < keys.count, keys[index + 1] == "that" {
        var found = 0
        var next = index + 2
        var checked = 0
        while next < keys.count, found < 2, checked < 5 {
          let token = raw[next]
          if token.isNumeric || isContentish(token) {
            if !kept.contains(token.stem) { return false }
            found += 1
          }
          next += 1
          checked += 1
        }
      }
    }
    return true
  }

  private static let frequencyAdverbs = [
    "daily": "every day", "nightly": "every night", "weekly": "every week", "monthly": "every month",
    "yearly": "every year",
  ]

  static func expandingFrequencyAdverbs(in cleaned: String, raw: String) -> String {
    let spoken = raw.lowercased()
    var result = cleaned
    for (adverb, phrase) in frequencyAdverbs where spoken.contains(phrase) {
      result = result.replacingOccurrences(
        of: "(?<![\\w'’-])" + adverb + "(?![\\w'’-])", with: phrase,
        options: [.caseInsensitive, .regularExpression]
      )
    }
    return result
  }

  private static let clauseOpeners: Set<String> = [
    "i", "i'm", "i've", "i'd", "i'll", "we", "we're", "we've", "we'd", "we'll", "let's", "do", "don't",
    "please", "need", "gotta", "should", "must", "remind", "make", "also",
  ]

  private static let timeWords: Set<String> = [
    "this", "week", "weekend", "weekday", "month", "year", "today", "tomorrow", "tonight", "yesterday", "now",
    "day", "daily", "weekly", "monthly", "yearly",
  ]

  static func removingDestinationCue(from raw: String, title: String) -> String? {
    func letters(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
    let target = letters(title)
    guard !target.isEmpty else { return nil }
    let words = raw.split(whereSeparator: \.isWhitespace).map(String.init)
    var index = 0
    while index < words.count, ["hey", "okay", "ok", "so", "um", "uh", "well", "and"].contains(letters(words[index])) {
      index += 1
    }
    guard index < words.count, ["for", "in"].contains(letters(words[index])) else { return nil }
    index += 1
    if index < words.count, ["the", "my"].contains(letters(words[index])) { index += 1 }
    var spoken = ""
    var spokenCount = 0
    while index < words.count, spoken.count < target.count {
      spoken += letters(words[index])
      spokenCount += 1
      index += 1
    }
    guard spoken == target else { return nil }
    let named = words[(index - spokenCount)..<index].map { letters($0) }
    guard !named.contains(where: { word in
      word.contains(where: \.isNumber) || months.contains(word) || weekdays.contains(word) || numberWords.contains(word)
        || unitWords.contains(word) || timeWords.contains(word)
    }) else { return nil }
    if index < words.count, ["note", "notes"].contains(letters(words[index])) { index += 1 }
    guard index < words.count else { return nil }
    var next = index
    while next < words.count - 1, ["um", "uh", "so", "okay"].contains(letters(words[next])) { next += 1 }
    let opensClause = words[index - 1].last.map { ",:;".contains($0) } == true
      || clauseOpeners.contains(
        words[next].lowercased().replacingOccurrences(of: "’", with: "'")
          .trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!?\"()"))
      )
    guard opensClause else { return nil }
    return words[index...].joined(separator: " ")
  }

  private func verifyWords(
    raw: String,
    cleaned: String,
    protectedForms: [String]
  ) -> NoteCleanupRejection? {
    let output = Self.tokens(cleaned)
    guard !output.isEmpty else { return .empty }
    let input = Self.tokens(raw, taggingNames: true)
    guard output.count <= input.count else { return .longerThanRaw }

    for form in protectedForms where !form.isEmpty {
      if raw.contains(form), !cleaned.contains(form) { return .protectedFormChanged }
    }

    if !Self.markdownControls(in: cleaned).isSubset(of: Self.markdownControls(in: raw)) {
      return .inventedFact
    }

    let inputKeys = Set(input.map(\.key))
    let inputFacts = input.filter(\.isFact)
    let inputFactKeys = Set(inputFacts.map(\.key))
    let outputFacts = output.indices.filter { index in
      let token = output[index]
      if inputFactKeys.contains(token.key) { return true }
      guard token.isFact else { return false }
      guard token.followsColon, !token.isNumeric, inputKeys.contains(token.key) else { return true }
      let next = output.index(after: index) < output.endIndex ? output[index + 1].key : nil
      return !input.indices.contains { input[$0].key == token.key && (input.index(after: $0) < input.endIndex ? input[$0 + 1].key : nil) == next }
    }.map { output[$0] }
    if !outputFacts.allSatisfy({ inputKeys.contains($0.key) }) { return .inventedFact }

    let markers = Self.correctionMarkerPositions(in: input)
    let outputKeys = Set(output.map(\.key))
    var allowedDrops = markers.count
    for (index, fact) in input.enumerated() where fact.isFact && !outputKeys.contains(fact.key) {
      guard allowedDrops > 0, markers.contains(where: { $0 > index }) else { return .droppedFact }
      allowedDrops -= 1
    }

    if !Self.factsKeepOrder(output: outputFacts.map(\.key), input: inputFacts.map(\.key)) {
      return .inventedFact
    }

    let inputNegations = Self.negationFollowers(Self.tokens(Self.removingIdioms(from: raw)))
    let outputNegations = Self.negationFollowers(Self.tokens(Self.removingIdioms(from: cleaned)))
    if inputNegations != outputNegations { return .negationChanged }
    let strippedRaw = Self.tokens(Self.removingIdioms(from: raw)).map(\.key)
    let strippedOut = Self.tokens(Self.removingIdioms(from: cleaned)).map(\.key)
    for tail in ["forget", "mind", "wait"] where strippedOut.filter({ $0 == tail }).count > strippedRaw.filter({ $0 == tail }).count {
      return .negationChanged
    }

    let coverageInput = Self.tokens(Self.removingLeadIns(from: raw), taggingNames: true)
    if !Self.verbsSurvive(in: raw, output: output) { return .droppedContent }
    if !Self.leakGuardsPass(raw: raw, cleaned: cleaned) { return .droppedContent }
    if !Self.labelTopicsSurvive(input: coverageInput, output: output) { return .droppedContent }
    let rambling = Self.isRambling(
      input, minimumWords: ramblingMinimumWords, minimumNoise: ramblingMinimumNoise
    )
    let coverage = Self.contentCoverage(input: coverageInput, output: output)
    if rambling {
      if coverage < ramblingContentCoverage { return .droppedContent }
    } else if coverage < minimumContentCoverage
      || !Self.tailSurvives(input: coverageInput, output: output)
    {
      return .droppedContent
    }

    let known = Set(input.map(\.stem))
    let content = output.filter { !Self.functionWords.contains($0.key) }
    let novel = content.filter { !known.contains($0.stem) }
    let allowance = max(
      minimumNewWordAllowance,
      Int((Double(content.count) * (rambling ? ramblingNewWordFraction : maximumNewWordFraction)).rounded(.down))
    )
    if novel.count > allowance || (rambling && novel.count > ramblingMaximumNewWords) {
      return .tooManyNewWords
    }
    let novelKeys = Set(novel.map(\.key))
    if !novelKeys.isDisjoint(with: Self.causalWords) { return .inventedFact }
    if !novelKeys.isDisjoint(with: Self.scalarWords) { return .inventedFact }
    let scalarInputKeys = Set(Self.tokens(Self.removingScalarIdioms(from: raw)).map(\.key))
    if Self.scalarWords.contains(where: { scalarInputKeys.contains($0) && !outputKeys.contains($0) && Self.keptScalars.contains($0) }) { return .droppedContent }
    if rambling {
      if !Self.novelNouns(in: cleaned, novel: novelKeys).isEmpty { return .tooManyNewWords }
      if !Self.conjunctHeadsSurvive(input: coverageInput, output: output) { return .droppedContent }
      if !Self.modifiersSurvive(in: Self.removingLeadIns(from: raw), output: output) { return .droppedContent }
    }
    return nil
  }

  struct Token {
    let key: String
    let stem: String
    let isFact: Bool
    let isNumeric: Bool
    var followsColon = false
    var commaBefore = false
    var startsSentence = false
    var isWordNumber = false
    var spaceBefore = false
    var hyphenBefore = false
  }

  static func tokens(_ text: String, taggingNames: Bool = false) -> [Token] {
    let text = normalizingMeridiems(text)
    let names = taggingNames ? nameWords(in: text) : []
    var result: [Token] = []
    var current = ""
    var previousEndedSentence = true
    var pendingColon = false
    var pendingComma = false
    var pendingBreak = false
    var pendingSpace = false
    var pendingHyphen = false

    func flush() {
      guard !current.isEmpty else { return }
      var key = current.lowercased()
      if key.count > 3, key.hasSuffix("'s") { key.removeLast(2) }
      let wordNumber = numberWords.contains(key) || ordinalDigits[key] != nil
      if let digits = cardinalDigits[key] { key = digits }
      if let digits = ordinalDigits[key], result.last.map({ months.contains($0.key) }) == true { key = digits }
      let hasDigit = key.contains { $0.isNumber }
      let capitalized = current.first?.isUppercase == true
      let allCapsWord = current.count > 1 && current.allSatisfy { $0.isUppercase || $0.isNumber }
      let isPronounForm = key == "i" || key.hasPrefix("i'")
      let isEntity = (capitalized && !previousEndedSentence && !isPronounForm)
        || allCapsWord || names.contains(key)
      let followsNumber = result.last.map { $0.isNumeric } ?? false
      let isNumeric = hasDigit || numberWords.contains(key)
      result.append(Token(
        key: key,
        stem: stem(key),
        isFact: isNumeric || isEntity || months.contains(key) || weekdays.contains(key)
          || frequencyWords.contains(key) || unitWords.contains(key)
          || (followsNumber && (meridiems.contains(key) || (!functionWords.contains(key) && !fillerWords.contains(key)))),
        isNumeric: isNumeric,
        followsColon: pendingColon && capitalized,
        commaBefore: pendingComma,
        startsSentence: previousEndedSentence || pendingColon || pendingBreak,
        isWordNumber: wordNumber,
        spaceBefore: pendingSpace,
        hyphenBefore: pendingHyphen
      ))
      current = ""
      previousEndedSentence = false
      pendingColon = false
      pendingComma = false
      pendingBreak = false
      pendingSpace = false
      pendingHyphen = false
    }

    for character in text {
      if character.isLetter || character.isNumber || character == "'" || character == "’" {
        current.append(character == "’" ? "'" : character)
      } else {
        flush()
        if symbols.contains(character) {
          result.append(Token(key: String(character), stem: String(character), isFact: true, isNumeric: true))
        }
        if ".!?".contains(character) { previousEndedSentence = true }
        if character == ";" { pendingBreak = true }
        if character == ":" { pendingColon = true }
        if character == "," { pendingComma = true }
        if character == "-" || character == "\u{2013}" || character == "\u{2014}" { pendingHyphen = true }
        if character.isWhitespace { pendingSpace = true }
      }
    }
    flush()
    markQualifiers(&result)
    if taggingNames { markContacts(&result) }
    return result
  }

  static func markQualifiers(_ tokens: inout [Token]) {
    for index in tokens.indices.dropLast() where tokens[index].key == "this" {
      let next = tokens[index + 1].key
      guard weekdays.contains(next) || months.contains(next)
        || ["morning", "afternoon", "evening", "night", "week", "month", "year", "weekend"].contains(next)
      else { continue }
      var token = tokens[index]
      token = Token(
        key: "this", stem: "this", isFact: true, isNumeric: false,
        commaBefore: token.commaBefore, startsSentence: token.startsSentence,
        isWordNumber: token.isWordNumber, spaceBefore: token.spaceBefore, hyphenBefore: token.hyphenBefore
      )
      tokens[index] = token
    }
  }

  static func markContacts(_ tokens: inout [Token]) {
    var index = 0
    while index < tokens.count {
      if contactVerbs.contains(tokens[index].key) {
        var next = index + 1
        while next < tokens.count,
          functionWords.contains(tokens[next].key) || fillerWords.contains(tokens[next].key)
        {
          next += 1
        }
        if next < tokens.count, !tokens[next].isFact {
          let token = tokens[next]
          tokens[next] = Token(
            key: token.key, stem: token.stem, isFact: true, isNumeric: false,
            commaBefore: token.commaBefore, startsSentence: token.startsSentence,
            isWordNumber: token.isWordNumber, spaceBefore: token.spaceBefore, hyphenBefore: token.hyphenBefore
          )
        }
      }
      index += 1
    }
  }

  static func normalizingMeridiems(_ text: String) -> String {
    text.replacingOccurrences(
      of: "\\b([ap])\\.\\s?m\\.?", with: "$1m", options: [.regularExpression, .caseInsensitive]
    )
    .replacingOccurrences(
      of: "\\bthe\\s+([a-z0-9]+)\\s+of\\s+(january|february|march|april|may|june|july|august|september|october|november|december)\\b",
      with: "$2 $1",
      options: [.regularExpression, .caseInsensitive]
    )
  }

  static let ordinalDigits: [String: String] = [
    "first": "1st", "second": "2nd", "third": "3rd", "fourth": "4th", "fifth": "5th",
    "sixth": "6th", "seventh": "7th", "eighth": "8th", "ninth": "9th", "tenth": "10th",
    "twentieth": "20th", "thirtieth": "30th",
  ]

  static func nameWords(in text: String) -> Set<String> {
    let tagger = NLTagger(tagSchemes: [.nameType])
    tagger.string = text
    var names = Set<String>()
    tagger.enumerateTags(
      in: text.startIndex..<text.endIndex,
      unit: .word,
      scheme: .nameType,
      options: [.omitWhitespace, .omitPunctuation, .joinNames]
    ) { tag, range in
      if tag == .personalName || tag == .placeName || tag == .organizationName {
        for word in text[range].split(whereSeparator: { !$0.isLetter && $0 != "'" }) {
          names.insert(word.lowercased())
        }
      }
      return true
    }
    return names
  }

  static func markdownControls(in text: String) -> Set<Character> {
    Set(text.filter { "*_#>[]`~|\\-+<=•".contains($0) })
  }

  static func isSubsequence(_ small: [String], of large: [String]) -> Bool {
    var index = large.startIndex
    for item in small {
      guard let found = large[index...].firstIndex(of: item) else { return false }
      index = large.index(after: found)
    }
    return true
  }

  static func factsKeepOrder(output: [String], input: [String]) -> Bool {
    if isSubsequence(output, of: input) { return true }
    let markers: Set<String> = ["every", "each"]
    guard input.filter({ markers.contains($0) }).count == 1,
      output.filter({ markers.contains($0) }).count == 1,
      let inputAt = input.firstIndex(where: { markers.contains($0) }),
      let outputAt = output.firstIndex(where: { markers.contains($0) }),
      inputAt + 1 < input.count, outputAt + 1 < output.count,
      input[inputAt...inputAt + 1] == output[outputAt...outputAt + 1]
    else { return false }
    var restInput = input
    restInput.removeSubrange(inputAt...inputAt + 1)
    var restOutput = output
    restOutput.removeSubrange(outputAt...outputAt + 1)
    guard isSubsequence(restOutput, of: restInput) else { return false }
    let before = Set(input[..<inputAt]), after = Set(input[(inputAt + 2)...])
    let crossed = output[..<outputAt].filter { after.contains($0) && !before.contains($0) }
      + output[(outputAt + 2)...].filter { before.contains($0) && !after.contains($0) }
    return !crossed.isEmpty && crossed.allSatisfy { numberWords.contains($0) || $0.allSatisfy(\.isNumber) || (unitWords.contains($0) && !["morning", "afternoon", "evening", "night", "noon", "midnight", "next", "last", "every", "other", "coming", "previous"].contains($0)) }
  }

  static func negationFollowers(_ tokens: [Token]) -> [String] {
    func isContent(_ token: Token) -> Bool {
      !functionWords.contains(token.key) && !fillerWords.contains(token.key) && !isNegation(token.key)
    }
    var result: [String] = []
    for (index, token) in tokens.enumerated() where isNegation(token.key) {
      let rest = tokens.indices.filter { $0 > index }
      let followerIndex = rest.first { !functionWords.contains(tokens[$0].key) && !isNegation(tokens[$0].key) }
      let objectIndex = followerIndex.flatMap { follower in
        rest.first { $0 > follower && isContent(tokens[$0]) }
      }
      let nextFact = rest.first { tokens[$0].isFact }.map { tokens[$0].key } ?? ""
      result.append(
        (followerIndex.map { tokens[$0].stem } ?? "") + "|"
          + (objectIndex.map { tokens[$0].stem } ?? "") + "|" + nextFact
      )
    }
    for token in tokens where polarityWords.contains(token.key) { result.append("@" + token.key) }
    return result.sorted()
  }

  static func isNegation(_ key: String) -> Bool {
    negations.contains(key) || key.hasSuffix("n't")
  }

  static func correctionMarkerPositions(in tokens: [Token]) -> [Int] {
    var positions: [Int] = []
    var index = 0
    while index < tokens.count {
      let key = tokens[index].key
      let next = index + 1 < tokens.count ? tokens[index + 1].key : ""
      if (key == "no" && next == "wait") || (key == "wait" && next == "no")
        || (key == "scratch" && next == "that") || key == "sorry" {
        let length = key == "sorry" ? 1 : 2
        if index + length < tokens.count { positions.append(index) }
        index += length
      } else {
        index += 1
      }
    }
    return positions
  }

  static func removingScalarIdioms(from text: String) -> String {
    var value = text
    for idiom in ["or something", "or whatever", "or anything", "or so", "for the most part"] {
      let pattern = "(?<![\\w'’-])" + NSRegularExpression.escapedPattern(for: idiom) + "(?![\\w'’-])"
      var search = value.startIndex
      while let r = value.range(of: pattern, options: [.caseInsensitive, .regularExpression], range: search..<value.endIndex) {
        let rest = value[r.upperBound...]
        let gap = rest.prefix { $0 == " " }
        let next = tokens(String(rest.dropFirst(gap.count).prefix { $0.isLetter || $0 == "'" || $0 == "’" })).first
        if let next, gap.count > 0, !functionWords.contains(next.key), !fillerWords.contains(next.key), !next.isFact {
          search = r.upperBound; continue
        }
        value.replaceSubrange(r, with: ""); search = value.startIndex
      }
    }
    return value
  }

  static func removingIdioms(from text: String) -> String {
    var value = text
    for idiom in ["no wait", "don't forget", "dont forget", "do not forget", "never mind"] {
      value = value.replacingOccurrences(of: "(?<![\\w'’-])" + NSRegularExpression.escapedPattern(for: idiom) + "(?![\\w'’-])", with: "", options: [.caseInsensitive, .regularExpression])
    }
    return value
  }

  static func leakGuardsPass(raw: String, cleaned: String) -> Bool {
    let lower = raw.lowercased()
    let out = cleaned.lowercased()
    if let label = lower.range(of: "^\\s*([a-z]+),\\s+(the|a|an|my|our|his|her|their|this|that)\\s+[^,.]*\\b(is|are|was|were)\\b", options: .regularExpression) {
      let first = lower[label].split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
      if !first.isEmpty, out.trimmingCharacters(in: .whitespaces).hasPrefix(first + " "), out.range(of: "\\b(is|are|was|were)\\b", options: .regularExpression) == nil { return false }
    }
    func has(_ text: String, _ pattern: String) -> Bool {
      text.range(of: "\\b(" + pattern + ")\\b", options: .regularExpression) != nil
    }
    for hedge in ["maybe", "probably", "perhaps", "possibly", "not sure"] where has(lower, hedge) && !has(out, hedge) {
      if has(lower, "no wait|scratch that|wait no") { break }
      return false
    }
    for (spoken, kept) in [("said", "said"), ("told", "told"), ("asked", "asked|ask|asks|asking")] where has(lower, spoken) && !has(out, kept) { return false }
    do {
      let intent = "need to|needs to|gotta|got to|wanna|want to|have to|has to|should|remind|forget to|let's|please|make sure|going to|gonna|i'll|i will|must|supposed to|try to|trying to|plan to|planning to"
      if !has(lower, intent) {
        let rawWords = Set(lower.split { !$0.isLetter && $0 != "'" }.map(String.init))
        let sentences = cleaned.split(whereSeparator: { ".!?".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        for sentence in sentences {
          guard let first = sentence.split(separator: " ").first.map(String.init), first.count >= 2, !rawWords.contains(first) else { continue }
          if first == "be" || rawWords.contains(where: { word in
            word != first && word.count > first.count && word.count <= first.count + 4 && (word.hasSuffix("ing") || word.hasSuffix("ed")) && word.hasPrefix(String(first.prefix(max(3, first.count - 1))))
          }) { return false }
        }
        if has(out, "be ready|be about") && !has(lower, "be ready|be about") { return false }
      }
    }
    return true
  }

  static func verbsSurvive(in raw: String, output: [Token]) -> Bool {
    let text = removingLeadIns(from: raw)
    let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
    tagger.string = text
    let kept = Set(output.map(\.stem))
    var markers: [String.Index] = []
    for m in ["no wait", "wait no", "scratch that", "sorry"] {
      var from = text.startIndex
      while let r = text.range(of: "\\b" + m + "\\b", options: [.caseInsensitive, .regularExpression], range: from..<text.endIndex) { markers.append(r.lowerBound); from = r.upperBound }
    }
    var words: [(word: String, isVerb: Bool, lemma: String, index: String.Index)] = []
    tagger.enumerateTags(
      in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
      options: [.omitWhitespace, .omitPunctuation]
    ) { tag, range in
      let word = text[range].lowercased()
      let lemma = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue.lowercased() ?? word
      words.append((word, tag == .verb && !word.hasPrefix("'"), lemma, range.lowerBound))
      return true
    }
    var verbs: [(String.Index, Bool)] = []
    for (position, entry) in words.enumerated() where entry.isVerb {
      if functionWords.contains(entry.word) || fillerWords.contains(entry.word)
        || incidentalVerbs.contains(entry.lemma) { continue }
      var survives = kept.contains(stem(entry.word)) || kept.contains(stem(entry.lemma))
      if survives, words.filter({ $0.isVerb && $0.lemma == entry.lemma }).count >= 2 {
        let object = words[(position + 1)...].first {
          !$0.isVerb && !functionWords.contains($0.word) && !fillerWords.contains($0.word)
            && !negations.contains($0.word)
        }
        if let object, !kept.contains(stem(cardinalDigits[object.word] ?? object.word)) { survives = false }
      }
      verbs.append((entry.index, survives))
    }
    var used = Set<String.Index>()
    for (k, verb) in verbs.enumerated() where !verb.1 {
      let nextVerb = k + 1 < verbs.count ? verbs[k + 1].0 : text.endIndex
      guard let m = markers.first(where: { $0 > verb.0 && $0 <= nextVerb && !used.contains($0) }) else { return false }
      used.insert(m)
    }
    return true
  }

  static let incidentalVerbs: Set<String> = [
    "be", "have", "get", "need", "want", "like", "say", "think", "know", "mean",
    "remind", "let", "should", "would", "could", "will", "forget", "stay",
  ]

  static let labelPhrases: [[String]] = [
    ["idea", "for"], ["notes", "from"], ["update", "on"], ["reminder", "about"], ["recommendation", "from"],
    ["question", "about"], ["thought", "about"], ["ideas", "for"], ["note", "about"], ["note", "on"],
    ["update", "about"], ["thoughts", "on"],
  ]

  static func labelTopicsSurvive(input: [Token], output: [Token]) -> Bool {
    let kept = Set(output.map(\.stem))
    let keys = input.map(\.key)
    for phrase in labelPhrases + [["for", "the"]] where keys.count > phrase.count {
      for start in 0...(keys.count - phrase.count) where Array(keys[start..<start + phrase.count]) == phrase {
        if phrase == ["for", "the"], start > 2 { continue }
        let topic = input[(start + phrase.count)...].first {
          !functionWords.contains($0.key) && !fillerWords.contains($0.key)
        }
        if let topic, !kept.contains(topic.stem) { return false }
      }
    }
    return true
  }

  static let causalWords: Set<String> = ["because", "since", "due", "cause", "so-that", "therefore"]
  static let scalarWords: Set<String> = ["early", "late", "earlier", "later", "more", "less", "fewer", "least", "most", "few", "many", "several", "couple", "all", "only", "increase", "decrease", "reduce", "raise", "lower", "higher", "old", "new", "beginning", "end", "start", "middle", "or", "mostly", "almost", "nearly", "partly"]
  static let keptScalars: Set<String> = ["only", "least", "most", "less", "fewer", "few", "couple", "several", "early", "late", "earlier", "later", "or", "end", "beginning", "middle", "mostly", "almost", "nearly", "partly"]
  static let abstractNouns: Set<String> = ["emphasis", "focus", "priority", "goal", "plan", "idea", "note", "notes", "time"]

  static func novelNouns(in text: String, novel: Set<String>) -> [String] {
    let tagger = NLTagger(tagSchemes: [.lexicalClass]); tagger.string = text
    var found: [String] = []
    var tagged: [(String, NLTag?)] = []
    tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) { tag, range in
      let w = text[range].lowercased()
      tagged.append((w, tag))
      return true
    }
    for (i, (w, tag)) in tagged.enumerated() where novel.contains(w) {
      let next = i + 1 < tagged.count ? tagged[i + 1].0 : ""
      if tag == .noun, !abstractNouns.contains(w) { found.append(w) }
      if tag == .adjective, !abstractNouns.contains(next) { found.append(w) }
      if tag == .adverb { found.append(w) }
    }
    return found
  }

  static func conjunctHeadsSurvive(input: [Token], output: [Token]) -> Bool {
    let kept = Set(output.map(\.stem))
    for (i, t) in input.enumerated() where ["and", "or", "if", "also", "plus"].contains(t.key) {
      guard let head = input[(i + 1)...].first(where: { !functionWords.contains($0.key) && !fillerWords.contains($0.key) && !incidentalVerbs.contains($0.key) && !["then", "i", "we're", "i'm"].contains($0.key) && !["and", "or"].contains($0.key) }) else { continue }
      if ["and", "or"].contains(input[(input.firstIndex(where: { $0.key == head.key && $0.stem == head.stem }) ?? 0)].key) { continue }
      if !kept.contains(head.stem) { return false }
    }
    return true
  }

  static func modifiersSurvive(in text: String, output: [Token]) -> Bool {
    let kept = Set(output.map(\.stem))
    let tagger = NLTagger(tagSchemes: [.lexicalClass]); tagger.string = text
    var tagged: [(String, NLTag?)] = []
    tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) { tag, range in
      tagged.append((text[range].lowercased(), tag)); return true
    }
    for (i, (w, tag)) in tagged.enumerated() where tag == .adjective && i + 1 < tagged.count {
      let (n, ntag) = tagged[i + 1]
      guard ntag == .noun || ntag == .adjective, kept.contains(stem(n)) else { continue }
      if fillerWords.contains(w) || functionWords.contains(w) || disfluencies.contains(w) { continue }
      if !kept.contains(stem(w)) { return false }
    }
    return true
  }

  static let disfluencies: Set<String> = [
    "um", "uh", "erm", "uhm", "hmm", "yeah", "basically", "essentially", "literally", "actually", "like",
  ]

  static func isRambling(_ input: [Token], minimumWords: Int, minimumNoise: Int) -> Bool {
    guard input.count >= minimumWords else { return false }
    var noise = 0
    for (index, token) in input.enumerated() {
      let next = index + 1 < input.count ? input[index + 1].key : ""
      if disfluencies.contains(token.key) { noise += 1 }
      else if (token.key == "kind" || token.key == "sort") && next == "of" { noise += 1 }
      else if (token.key == "you" && next == "know") || (token.key == "i" && next == "mean") { noise += 1 }
      else if index > 0, input[index - 1].key == token.key, !token.isFact { noise += 1 }
    }
    return noise >= minimumNoise
  }

  static func removingLeadIns(from text: String) -> String {
    var value = text
    for phrase in [
      "i just wanna", "i just want to", "i just need to", "i just gotta", "remind me to", "i need to", "i want to", "i wanna", "i gotta", "i have to", "i've got to",
      "we need to", "we should", "i should", "need to", "have to", "going to", "gonna",
      "remember to", "i feel like", "i guess", "i was wondering if", "i'm hoping to", "i'm planning to",
      "i'd love to", "i'm supposed to", "it seems like", "i realized", "i just realized", "we decided to",
      "i'm trying to", "make sure to", "let's",
    ] {
      value = value.replacingOccurrences(of: "(?<![\\w'’-])" + NSRegularExpression.escapedPattern(for: phrase) + "(?![\\w'’-])", with: "", options: [.caseInsensitive, .regularExpression])
    }
    return value
  }

  static func tailSurvives(input: [Token], output: [Token]) -> Bool {
    let spoken = input.filter { !functionWords.contains($0.key) && !fillerWords.contains($0.key) }
    let kept = Set(output.map(\.stem))
    return spoken.suffix(2).allSatisfy { kept.contains($0.stem) }
  }

  static func contentCoverage(input: [Token], output: [Token]) -> Double {
    let spoken = input.filter { !functionWords.contains($0.key) && !fillerWords.contains($0.key) }
    guard !spoken.isEmpty else { return 1 }
    let kept = Set(output.map(\.stem))
    let retained = spoken.filter { kept.contains($0.stem) }.count
    return Double(retained) / Double(spoken.count)
  }

  static func stem(_ word: String) -> String {
    var value = word
    for suffix in ["ing", "ed", "es", "s", "ly"] where value.count > suffix.count + 3 && value.hasSuffix(suffix) {
      value.removeLast(suffix.count)
      break
    }
    return value
  }

  static let negations: Set<String> = [
    "not", "no", "never", "dont", "don't", "doesnt", "doesn't", "cant", "can't", "cannot",
    "wont", "won't", "didnt", "didn't", "isnt", "isn't", "without", "nothing", "nobody",
    "nor", "none", "neither", "nowhere",
  ]

  static let months: Set<String> = [
    "january", "february", "march", "april", "may", "june", "july", "august",
    "september", "october", "november", "december",
  ]

  static let weekdays: Set<String> = [
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    "tomorrow", "today", "tonight",
  ]

  static let cardinalDigits: [String: String] = [
    "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6",
    "seven": "7", "eight": "8", "nine": "9", "ten": "10", "eleven": "11", "twelve": "12",
    "thirteen": "13", "fourteen": "14", "fifteen": "15", "sixteen": "16", "seventeen": "17",
    "eighteen": "18", "nineteen": "19", "twenty": "20", "thirty": "30", "forty": "40",
    "fifty": "50", "sixty": "60", "seventy": "70", "eighty": "80", "ninety": "90",
  ]

  static let numberWords: Set<String> = [
    "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
    "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
    "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
    "hundred", "thousand", "million", "billion", "dozen", "half", "quarter",
    "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
  ]

  static let frequencyWords: Set<String> = ["once", "twice", "daily", "weekly", "monthly", "yearly"]

  static let polarityWords: Set<String> = [
    "except", "unless", "stop", "skip", "instead", "cancel", "avoid", "without", "until", "before", "after",
  ]

  static let contactVerbs: Set<String> = [
    "call", "text", "email", "tell", "ask", "meet", "message", "ping", "remind", "visit", "invite",
  ]

  static let symbols: Set<Character> = ["$", "€", "£", "¥", "%"]

  static let unitWords: Set<String> = [
    "miles", "mile", "kilometers", "kilometres", "km", "kilograms", "kg", "pounds", "lbs", "dollars",
    "euros", "percent", "hours", "minutes", "seconds", "days", "weeks", "months", "years", "minus",
    "plus", "negative", "hundreds", "thousands", "millions", "gram", "grams", "g", "mg", "milligram",
    "milligrams", "ounce", "ounces", "oz", "cup", "cups", "tablespoon", "tablespoons", "teaspoon",
    "teaspoons", "tbsp", "tsp", "liter", "liters", "litre", "litres", "ml", "inch", "inches", "foot",
    "feet", "meter", "meters", "cents", "next", "last", "every", "other", "coming", "previous",
    "morning", "afternoon", "evening", "night", "noon", "midnight",
  ]

  static let meridiems: Set<String> = ["am", "pm"]

  static let fillerWords: Set<String> = [
    "um", "uh", "erm", "uhm", "hmm", "yeah", "okay", "ok", "oh", "so", "basically", "essentially",
    "actually", "literally", "honestly", "kind", "sort", "maybe", "probably", "perhaps", "think",
    "know", "mean", "wanna", "gotta", "quick", "wait", "no", "sure", "right", "well", "anyway",
    "stuff", "thing", "something", "someone", "apparently", "preferably", "especially", "again",
    "also", "even", "very", "pretty", "bit", "little", "much", "lot", "sometime", "everything",
    "that's", "it's", "yet", "such",
  ]

  static let functionWords: Set<String> = [
    "a", "an", "the", "and", "or", "but", "so", "to", "of", "in", "on", "at", "for", "with",
    "by", "from", "as", "is", "are", "was", "were", "be", "been", "it", "its", "this", "that",
    "these", "those", "i", "my", "me", "we", "our", "you", "your", "he", "she", "they", "them",
    "their", "will", "would", "should", "could", "can", "do", "does", "did", "have", "has", "had",
    "if", "then", "than", "also", "about", "up", "out", "into", "over", "just", "like", "really",
  ]
}
