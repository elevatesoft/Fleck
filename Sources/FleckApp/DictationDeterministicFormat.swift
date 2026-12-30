import Foundation

enum DictationDeterministicFormat {
  static func format(
    _ text: String,
    protectedForms: [String],
    beginsSentence: Bool,
    endsSentence: Bool,
    mayFinishFillerEditWithPeriod: Bool = false
  ) -> String {
    let lexemes = CleanupLexeme.scan(text)
    guard isPlainProse(lexemes) else { return text }
    var parts = lexemes.map(\.original)
    let protectedWords = Set(protectedForms.flatMap { form in
      form.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    })

    capitalizeSentenceStarts(&parts, lexemes, beginsSentence, protectedWords)
    capitalizePronouns(&parts, lexemes, protectedWords)
    if endsSentence {
      addTerminalMark(&parts, lexemes, beginsSentence, mayFinishFillerEditWithPeriod, protectedWords)
    }
    return parts.joined()
  }

  static func isComplete(
    _ text: String,
    beginsSentence: Bool,
    endsSentence: Bool
  ) -> Bool {
    let lexemes = CleanupLexeme.scan(text)
    guard !lexemes.isEmpty else { return false }
    let content = lexemes.indices.filter { lexemes[$0].kind != .whitespace }
    guard let first = content.first, let last = content.last else { return false }

    if beginsSentence, lexemes[first].kind == .word, startsLowercase(lexemes[first]) {
      return false
    }
    if endsSentence, !endsWithTerminal(lexemes, last: last) { return false }

    var run = 0
    for index in lexemes.indices {
      let lexeme = lexemes[index]
      if lexeme.kind == .punctuation { run = 0 } else if lexeme.isLexical { run += 1 }
      if run > maximumUnpunctuatedRun { return false }
      guard lexeme.kind == .word else { continue }
      let word = normalized(lexeme.canonical)
      if fillerWords.contains(word) || FaithfulCleanupValidator.isEnglishHesitation(lexeme) {
        return false
      }
      if lexeme.original == "i" { return false }
      if lowercaseProperWords.contains(word), lexeme.original == word { return false }
      if let previous = previousContent(lexemes, before: index) {
        if lexemes[previous].kind == .word,
           normalized(lexemes[previous].canonical) == word,
           onlyWhitespace(lexemes, between: previous, and: index) { return false }
        if sentenceTerminals.contains(lexemes[previous].original),
           startsLowercase(lexeme),
           let beforeTerminal = previousContent(lexemes, before: previous),
           lexemes[beforeTerminal].kind == .word,
           lexemes[beforeTerminal].original.count >= 2,
           !abbreviations.contains(normalized(lexemes[beforeTerminal].canonical)) {
          return false
        }
      }
      if correctionMarkers.contains(word),
         let previous = previousContent(lexemes, before: index),
         let next = nextContent(lexemes, after: index),
         lexemes[previous].original == ",", lexemes[next].original == "," { return false }
      if word == "mean", let previous = previousContent(lexemes, before: index),
         normalized(lexemes[previous].canonical) == "i" { return false }
      if word == "scratch", let next = nextContent(lexemes, after: index),
         normalized(lexemes[next].canonical) == "that" { return false }
    }
    let ordinals = lexemes.filter { $0.kind == .word && ordinalWords.contains($0.canonical) }
    return ordinals.count < 2
  }

  private static let maximumUnpunctuatedRun = 30
  private static let sentenceTerminals: Set<String> = [".", "!", "?"]
  private static let terminalCharacters: Set<Character> = [".", "!", "?", "。", "！", "？", "…"]
  private static let closingCharacters: Set<Character> = [")", "\"", "”", "’", "'"]
  private static let allowedPunctuation: Set<Character> = [
    ".", ",", "?", "!", "'", "’", "\"", "“", "”", "‘", ":", ";", "-", "–", "—", "(", ")", "…"
  ]
  private static let fillerWords: Set<String> = ["um", "uh", "erm", "er", "ah", "hmm"]
  private static let correctionMarkers: Set<String> = ["actually", "no"]
  private static let ordinalWords: Set<String> = ["first", "second", "third", "fourth", "fifth"]
  private static let lowercaseProperWords: Set<String> = [
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    "january", "february", "april", "june", "july", "august", "september",
    "october", "november", "december"
  ]
  private static let abbreviations: Set<String> = [
    "mr", "mrs", "ms", "dr", "vs", "etc", "inc", "ltd", "jr", "sr", "st", "no",
    "fig", "approx", "dept", "est", "min", "max", "avg"
  ]
  private static let questionWords: Set<String> = [
    "what", "when", "where", "why", "who", "whom", "whose", "how", "which"
  ]
  private static let tagEndings: Set<String> = [
    "right", "okay", "ok", "yeah", "huh", "correct", "please", "thanks"
  ]
  private static let sentenceOpeners: Set<String> = [
    "a", "about", "after", "all", "also", "and", "any", "as", "at", "because", "before",
    "but", "by", "each", "essentially", "even", "every", "for", "from", "he", "hello", "here", "hey",
    "if", "in", "it", "its", "just", "let", "maybe", "my", "no", "not", "now", "of",
    "ok", "okay", "on", "one", "or", "our", "please", "remember", "remind", "right",
    "she", "so", "some", "thanks", "thank", "that", "the", "their", "then", "there",
    "these", "they", "this", "those", "to", "today", "tomorrow", "we", "well", "while",
    "with", "yes", "yesterday", "you", "your",
    "i'm", "i'll", "i've", "i'd", "it's", "that's", "there's", "here's", "we're",
    "we'll", "we've", "they're", "they'll", "you're", "you'll", "he's", "she's", "let's"
  ]
  private static let questionOpeners: Set<String> = [
    "what", "when", "where", "why", "who", "whom", "whose", "how", "which",
    "is", "are", "am", "was", "were", "do", "does", "did", "can", "could",
    "would", "should", "will", "shall", "have", "has", "had", "may", "might",
    "isn't", "aren't", "wasn't", "weren't", "don't", "doesn't", "didn't", "can't",
    "couldn't", "wouldn't", "shouldn't", "won't", "haven't", "hasn't"
  ]
  private static let beForms: Set<String> = [
    "is", "are", "am", "was", "were", "isn't", "aren't", "wasn't", "weren't"
  ]
  private static let questionSubjects: Set<String> = [
    "i", "you", "he", "she", "it", "we", "they", "there", "this", "that", "these", "those"
  ]
  private static let nounIntroducers: Set<String> = [
    "the", "a", "an", "my", "your", "his", "her", "our", "their", "this", "that", "these", "those"
  ]
  private static let whNounIntroducers: Set<String> = ["what", "which", "whose"]
  private static let whatNouns: Set<String> = [
    "time", "day", "date", "color", "colour", "size", "version", "kind", "type", "number"
  ]
  private static let questionAuxiliaries = questionOpeners.subtracting(questionWords)
    .subtracting(["may", "shall"])
  private static let whContractions: Set<String> = ["what's", "when's", "where's", "who's", "how's"]
  private static let pronounFollowers: Set<String> = [
    "am", "was", "will", "would", "have", "had", "can", "could", "should", "think", "need",
    "want", "guess", "hope", "mean", "know", "feel", "believe", "see", "just", "also",
    "really", "never", "always", "might", "must", "said", "told", "got", "do", "did",
    "don't", "didn't", "can't", "won't", "wasn't", "haven't", "love"
  ]
  private static let pronounContractions: Set<String> = ["i'm", "i'll", "i've", "i'd"]

  private static func isPlainProse(_ lexemes: [CleanupLexeme]) -> Bool {
    lexemes.indices.allSatisfy { index in
      let lexeme = lexemes[index]
      switch lexeme.kind {
      case .word, .number, .whitespace:
        return true
      case .punctuation:
        guard lexeme.original.count == 1, let character = lexeme.original.first else { return false }
        return allowedPunctuation.contains(character)
      case .code:
        return (lexeme.original == "e.g" || lexeme.original == "i.e")
          && index + 1 < lexemes.count && lexemes[index + 1].original == "."
      case .han, .url, .email, .path:
        return false
      }
    }
  }

  private static func normalized(_ value: String) -> String {
    value.replacingOccurrences(of: "’", with: "'")
  }

  private static func startsLowercase(_ lexeme: CleanupLexeme) -> Bool {
    lexeme.original.first?.isLowercase == true
  }

  private static func isAllLowercase(_ lexeme: CleanupLexeme) -> Bool {
    lexeme.original == lexeme.original.lowercased()
  }

  private static func capitalized(_ value: String) -> String {
    guard let first = value.first else { return value }
    return String(first).uppercased() + value.dropFirst()
  }

  private static func isProtected(_ lexeme: CleanupLexeme, _ protectedWords: Set<String>) -> Bool {
    protectedWords.contains(lexeme.original.lowercased())
  }

  private static func previousContent(_ lexemes: [CleanupLexeme], before index: Int) -> Int? {
    var cursor = index - 1
    while cursor >= 0 {
      if lexemes[cursor].kind != .whitespace { return cursor }
      cursor -= 1
    }
    return nil
  }

  private static func nextContent(_ lexemes: [CleanupLexeme], after index: Int) -> Int? {
    var cursor = index + 1
    while cursor < lexemes.count {
      if lexemes[cursor].kind != .whitespace { return cursor }
      cursor += 1
    }
    return nil
  }

  private static func onlyWhitespace(
    _ lexemes: [CleanupLexeme],
    between left: Int,
    and right: Int
  ) -> Bool {
    lexemes[(left + 1)..<right].allSatisfy { $0.kind == .whitespace }
  }

  private static func endsWithTerminal(_ lexemes: [CleanupLexeme], last: Int) -> Bool {
    var cursor = last
    while cursor >= 0 {
      guard lexemes[cursor].kind == .punctuation,
            let character = lexemes[cursor].original.first else { return false }
      if terminalCharacters.contains(character) { return true }
      guard closingCharacters.contains(character) else { return false }
      cursor -= 1
    }
    return false
  }

  static func isSentenceTerminal(_ index: Int, in lexemes: [CleanupLexeme]) -> Bool {
    guard index > 0, lexemes[index].kind == .punctuation,
          sentenceTerminals.contains(lexemes[index].original),
          lexemes[index - 1].isLexical else { return false }
    if lexemes[index].original != "." { return true }
    let previous = lexemes[index - 1]
    return previous.kind == .word && previous.original.count >= 2
      && !abbreviations.contains(normalized(previous.canonical))
  }

  static func trailingSentenceMayBeQuestion(_ text: String, beginsSentence: Bool) -> Bool? {
    let lexemes = CleanupLexeme.scan(text)
    let start = lexemes.indices.last(where: { isSentenceTerminal($0, in: lexemes) }).map { $0 + 1 }
    guard let start = start ?? (beginsSentence ? 0 : nil) else { return nil }
    return hasQuestionOpening(lexemes[start...])
  }

  private static func hasQuestionOpening(_ lexemes: ArraySlice<CleanupLexeme>) -> Bool {
    let words = lexemes.filter { $0.kind == .word }
      .drop(while: FaithfulCleanupValidator.isEnglishHesitation)
    guard let first = words.first else { return false }
    let opening = ["so", "and", "but", "well"].contains(first.canonical) ? words.dropFirst().first : first
    guard let opening else { return false }
    let form = normalized(opening.canonical)
    return questionOpeners.contains(form) || whContractions.contains(form)
  }

  private static func capitalizeSentenceStarts(
    _ parts: inout [String],
    _ lexemes: [CleanupLexeme],
    _ beginsSentence: Bool,
    _ protectedWords: Set<String>
  ) {
    var starts: [Int] = []
    if beginsSentence, let first = lexemes.firstIndex(where: { $0.kind != .whitespace }) {
      starts.append(first)
    }
    for index in lexemes.indices where sentenceTerminals.contains(lexemes[index].original) {
      guard lexemes[index].kind == .punctuation,
            index > 0,
            lexemes[index - 1].kind == .word,
            lexemes[index - 1].original.count >= 2,
            !abbreviations.contains(normalized(lexemes[index - 1].canonical)),
            index + 2 < lexemes.count,
            lexemes[index + 1].kind == .whitespace else { continue }
      starts.append(index + 2)
    }
    for start in starts {
      let lexeme = lexemes[start]
      guard lexeme.kind == .word,
            isAllLowercase(lexeme),
            sentenceOpeners.contains(normalized(lexeme.canonical)),
            !isProtected(lexeme, protectedWords) else { continue }
      parts[start] = capitalized(lexeme.original)
    }
  }

  private static func capitalizePronouns(
    _ parts: inout [String],
    _ lexemes: [CleanupLexeme],
    _ protectedWords: Set<String>
  ) {
    for index in lexemes.indices where lexemes[index].kind == .word {
      let lexeme = lexemes[index]
      guard !isProtected(lexeme, protectedWords) else { continue }
      if lexeme.original == "i" {
        guard let next = nextContent(lexemes, after: index),
              lexemes[next].kind == .word,
              onlyWhitespace(lexemes, between: index, and: next),
              pronounFollowers.contains(normalized(lexemes[next].canonical)) else { continue }
        parts[index] = "I"
      } else if pronounContractions.contains(normalized(lexeme.original)) {
        parts[index] = capitalized(lexeme.original)
      }
    }
  }

  private static func addTerminalMark(
    _ parts: inout [String],
    _ lexemes: [CleanupLexeme],
    _ beginsSentence: Bool,
    _ mayFinishFillerEditWithPeriod: Bool,
    _ protectedWords: Set<String>
  ) {
    guard let last = lexemes.lastIndex(where: { $0.kind != .whitespace }),
          lexemes[last].kind == .word || lexemes[last].kind == .number else { return }
    var sentenceStart = lexemes.startIndex
    for index in lexemes.indices where sentenceTerminals.contains(lexemes[index].original) {
      sentenceStart = index + 1
    }
    guard let first = (sentenceStart..<lexemes.count).first(where: { lexemes[$0].kind != .whitespace }),
          lexemes[first].kind == .word else { return }
    let hasKnownStart = sentenceStart == 0 ? beginsSentence
      : isSentenceTerminal(sentenceStart - 1, in: lexemes)
    if hasKnownStart, isClearQuestion(lexemes[first...last]),
       !lexemes[..<first].contains(where: { ["\"", "“", "‘", "'"].contains($0.original) }) {
      if isAllLowercase(lexemes[first]), !isProtected(lexemes[first], protectedWords) {
        parts[first] = capitalized(lexemes[first].original)
      }
      parts.insert("?", at: last + 1)
      return
    }
    guard hasKnownStart || mayFinishFillerEditWithPeriod,
          !hasQuestionOpening(lexemes[first...]),
          !lexemes[first...].contains(where: {
            $0.kind == .word && questionWords.contains(normalized($0.canonical))
          }) else { return }
    if !mayFinishFillerEditWithPeriod {
      guard lexemes[last].kind == .word,
            !tagEndings.contains(normalized(lexemes[last].canonical)),
            parts[first].first?.isUppercase == true,
            lexemes.lazy.filter({ $0.kind == .word }).prefix(3).count == 3 else { return }
    }
    parts.insert(".", at: last + 1)
  }

  private static func isClearQuestion(_ sentence: ArraySlice<CleanupLexeme>) -> Bool {
    guard sentence.allSatisfy({
      $0.kind == .word || $0.kind == .number
        || ($0.kind == .whitespace && !$0.original.contains(where: \.isNewline))
    }) else { return false }
    let words = sentence.filter(\.isLexical).map { normalized($0.canonical) }
    guard words.count >= 3, words.count <= maximumUnpunctuatedRun,
          let first = words.first,
          let last = words.last, !tagEndings.contains(last) || last == "please" else { return false }
    if whContractions.contains(first) {
      return nounIntroducers.contains(words[1]) && !words.dropFirst(2).contains(where: { beForms.contains($0) })
    }
    if questionAuxiliaries.contains(first) {
      return hasInvertedSubject(words, after: 0)
    }
    guard questionWords.contains(first) else { return false }
    if questionAuxiliaries.contains(words[1]) {
      if ["what", "which", "whose"].contains(first), beForms.contains(words[1]),
         words.dropFirst(3).contains(where: { beForms.contains($0) }) { return false }
      if hasInvertedSubject(words, after: 1, allowsBareSubject: true) { return true }
      return ["who", "what"].contains(first) && beForms.contains(words[1])
        && words.count == 3 && words[2].hasSuffix("ing") && words[2].count > 4
    }
    if whNounIntroducers.contains(first) {
      guard first != "what" || whatNouns.contains(words[1]),
            !questionSubjects.contains(words[1]),
            questionAuxiliaries.contains(words[2]) else { return false }
      return hasInvertedSubject(words, after: 2, allowsBareSubject: true)
    }
    guard first == "how" else { return false }
    if ["many", "much"].contains(words[1]), words.count >= 5,
       questionAuxiliaries.contains(words[3]) {
      return hasInvertedSubject(words, after: 3, allowsBareSubject: true)
    }
    return ["many", "much", "long", "far", "soon", "often", "old"].contains(words[1])
      && questionAuxiliaries.contains(words[2])
      && hasInvertedSubject(words, after: 2, allowsBareSubject: true)
  }

  private static func hasInvertedSubject(
    _ words: [String], after auxiliaryIndex: Int, allowsBareSubject: Bool = false
  ) -> Bool {
    let auxiliary = words[auxiliaryIndex]
    let subjectIndex = auxiliaryIndex + 1
    guard words.indices.contains(subjectIndex) else { return false }
    let subject = words[subjectIndex]
    let hasPredicate = words.indices.contains(subjectIndex + 1)
    if beForms.contains(auxiliary) {
      return (questionSubjects.contains(subject) && (hasPredicate || allowsBareSubject))
        || (nounIntroducers.contains(subject) && hasPredicate)
    }
    guard hasPredicate else { return false }
    if ["can", "do", "have"].contains(auxiliary) {
      return questionSubjects.contains(subject) && !["it", "this", "that", "these", "those"].contains(subject)
    }
    return questionSubjects.contains(subject)
      || (auxiliary != "will" && nounIntroducers.contains(subject)
          && words.indices.contains(subjectIndex + 2))
  }
}
