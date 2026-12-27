import FleckFiling
import Foundation

struct LeadInNameResolver {
  struct Note {
    let id: String
    let title: String
    let body: String
  }

  enum Reason: String {
    case cancel, rival, sibling, exact, sound, none, weak, unsupported, open
    case revised, hedged, trailing, place
    case notOpening = "not opening"
    case nameRunsOn = "name runs on"
    case secondNote = "second note"
    case twoTitles = "two titles"
    case twoCommands = "two commands"
    case command
  }

  private static let like = 0.6
  private static let margin = 0.03
  private static let openFloor = 0.8
  private static let pausedOpenFloor = 0.7

  private static let fillers: Set<String> = [
    "um", "uh", "so", "okay", "ok", "right", "hmm", "well", "like", "yeah", "alright", "oh", "and", "also",
    "anyway", "now", "just", "actually", "hey", "er",
  ]
  private static let pauseWords: Set<String> = [
    "i", "im", "ive", "ill", "we", "the", "a", "an", "add", "note", "put", "um", "uh", "so", "what", "there", "that",
    "this", "please", "can", "need", "remember", "remind", "just", "my", "our", "to", "set", "write", "make",
  ]
  private static let stopWords: Set<String> = Set("""
  a about after again against all already also am an and any are around as ask at back be been before
  being but by can check could day did do does done down each else even every few find first for from get go going
  good got had has have he her here him his how i if in into is it its just keep last later let like make me might more
  most my need new next not now of off on one only or other our out over please put really remember remind right said
  say see send she should so some still take tell than that the their them then there these they this those through time
  to today tomorrow too up us use want was we week well were what when where which who why will with would yeah yes
  you your um uh actually add note update don didn doesn ll ve re sure something thing stuff same much very bit
  """.split(whereSeparator: \.isWhitespace).map(String.init))

  private static func pattern(_ source: String, ignoringCase: Bool = false) -> NSRegularExpression {
    try! NSRegularExpression(pattern: source, options: ignoringCase ? [.caseInsensitive] : [])
  }

  private static let cue = pattern(#"\b(?:for|in|under|over in|into|regarding|on)\s+(?:the\s+|my\s+)?"#, ignoringCase: true)
  private static let clauseStart = pattern(#"[.!?,;:]\s+"#)
  private static let fillerWord = pattern(#"([A-Za-z']+)[,.]?\s+"#)
  private static let endsClause = pattern(#"[.!?,;:]\s*$"#)
  private static let placeCue = pattern(#"\b(?:in|under|into|on)\s+(?:the|my)\s+$"#, ignoringCase: true)
  private static let opening = pattern(
    #"(?:^|[.!?,;:]\s*)(?:(?:um|uh|so|okay|ok|right|hmm|well|like|yeah|alright|oh|and|also|anyway|now|just|actually|hey|er|honestly|listen)[,.]?\s+)*(?:(?:what i want|this one'?s|this is|quick one)\s+)?(?:for|in|under|over in|into|about|regarding|on)\s+(?:the\s+|my\s+)?$"#,
    ignoringCase: true
  )
  private static let cancelPhrase = pattern(
    #"\b(?:inbox|scratch that|never ?mind|wait no|not that|i meant|(?:don'?t|do not|never) (?:add|file|save|move|put|log)|not (?:for|in|under|to))\b"#,
    ignoringCase: true
  )

  private static let revision = pattern(
    #"\b(?:actually,? (?:make (?:that|it)|put (?:that|it|this)|no\b)|make that|no,? wait|or rather|example|separately)\b|[\u201c\u201d"]"#,
    ignoringCase: true
  )
  private static let hedge = pattern(
    #"\b(?:maybe|might|perhaps|possibly|probably|not sure|should (?:i|this|that|it))\b[^.!?]{0,30}\b(?:in|under|into|for|to)\b|\b(?:in|under|into)\b[^.!?]{0,40}\b(?:maybe|perhaps|i think|not sure)\b"#,
    ignoringCase: true
  )
  private static let command = pattern(
    #"\b(?i:put|add|write|note|file|save|log|move|stick|drop) (?i:(?:(?:it|this|that) )?(?:in|into|under|to))\b|(?:^|[.!?;]\s+)(?i:then |and |also )?(?:In|Under|in|under) [A-Z]"#
  )
  private static let statedPlace = pattern(
    #"\b(?:is|are|was|were|it's|left|found|saw|kept|stored|sitting|back)\s+(?:\w+\s+){0,4}(?:in|under|into|on)\s+(?:the\s+|my\s+)?$"#,
    ignoringCase: true
  )
  private static let qualifier = pattern(
    #"\W*(?:the|that)\s+(?:[\w'-]+\s+){0,2}(?:one|side|version|list|half)\b"#, ignoringCase: true
  )

  private static let openingOnly = pattern(
    #"^(?:(?:um|uh|so|okay|ok|right|hmm|well|like|yeah|alright|oh|and|also|anyway|now|just|actually|hey|er|honestly|listen)\b[,.]?\s*)*(?:(?:what i want|this one'?s|this is|quick one)\s+)?(?:(?:for|in|under|into|about|regarding|on)\s+)?(?:(?:the|my)\s+)?\z"#,
    ignoringCase: true
  )
  private static let clearEnd = pattern(#"\s*(?:$|[,.:;!?)\]"\u2010-\u2015\u2026\u201d-])"#)
  private static let followingWord = pattern(#"\s+([\p{L}\p{N}]+(?:['\u2019][\p{L}\p{N}]+)*)"#)
  private static let clearBreak = pattern(#"\s*(?:[,.:;!?]|$)"#)
  private static let joinedBreak = pattern(#"[-\u2010-\u2015,;:.]"#)

  private static let wordEdge =
    #"(?:(?<=[\p{L}\p{N}_])(?![\p{L}\p{N}_])|(?<![\p{L}\p{N}_])(?=[\p{L}\p{N}_]))"#

  private static func found(_ regex: NSRegularExpression, in text: String) -> Bool {
    regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
  }

  private static func matches(
    _ regex: NSRegularExpression, in text: String, anchored: Bool = false
  ) -> [(end: Int, group: String?)] {
    let ns = text as NSString
    return regex.matches(
      in: text, options: anchored ? [.anchored] : [], range: NSRange(location: 0, length: ns.length)
    ).map { match in
      let group = match.numberOfRanges > 1 ? ns.substring(with: match.range(at: 1)) : nil
      return (ns.substring(to: NSMaxRange(match.range)).unicodeScalars.count, group)
    }
  }

  private static func slice(_ scalars: [Unicode.Scalar], _ from: Int, _ to: Int? = nil) -> String {
    let lower = min(max(from, 0), scalars.count)
    let upper = min(max(to ?? scalars.count, lower), scalars.count)
    var view = String.UnicodeScalarView()
    view.append(contentsOf: scalars[lower..<upper])
    return String(view)
  }

  private static func straightened(_ text: String) -> String {
    text.replacingOccurrences(of: "’", with: "'", options: .literal)
  }

  private static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
      .decimalNumber, .letterNumber, .otherNumber:
      true
    default: false
    }
  }

  private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.isWhitespace || (0x1C...0x1F).contains(scalar.value)
  }

  private static func isNameScalar(_ scalar: Unicode.Scalar) -> Bool {
    isWordScalar(scalar) || scalar == "'" || scalar == "’" || (0x300...0x36F).contains(scalar.value)
  }

  private static func runs(_ text: String, where included: (Unicode.Scalar) -> Bool) -> [String] {
    var result: [String] = []
    var current = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      if included(scalar) {
        current.append(scalar)
      } else if !current.isEmpty {
        result.append(String(current))
        current = String.UnicodeScalarView()
      }
    }
    if !current.isEmpty { result.append(String(current)) }
    return result
  }

  static func tokens(_ text: String) -> [String] {
    var unquoted = String.UnicodeScalarView()
    for scalar in text.folding(options: .caseInsensitive, locale: nil).unicodeScalars
    where scalar != "'" && scalar != "’" {
      unquoted.append(scalar)
    }
    var folded = String.UnicodeScalarView()
    for scalar in String(unquoted).decomposedStringWithCompatibilityMapping.unicodeScalars
    where scalar.properties.canonicalCombiningClass == .notReordered {
      folded.append(scalar)
    }
    return runs(String(folded), where: isWordScalar)
  }

  private static func soundKey(_ words: [String]) -> [Unicode.Scalar] {
    var key = words.joined()
    for (from, to) in [("ph", "f"), ("ck", "k"), ("gh", ""), ("kn", "n"), ("wr", "r"), ("wh", "w"), ("qu", "kw"), ("x", "ks")] {
      key = key.replacingOccurrences(of: from, with: to, options: .literal)
    }
    var scalars = Array(key.unicodeScalars)
    for index in scalars.indices where scalars[index] == "c" && index + 1 < scalars.count
      && "eiy".unicodeScalars.contains(scalars[index + 1])
    {
      scalars[index] = "s"
    }
    let folded: [Unicode.Scalar: Unicode.Scalar] = ["c": "k", "q": "k", "d": "t", "b": "p", "v": "f", "z": "s", "g": "k"]
    scalars = scalars.map { folded[$0] ?? $0 }
    guard let first = scalars.first else { return [] }
    var result: [Unicode.Scalar] = ["aeiou".unicodeScalars.contains(first) ? "a" : first]
    result += scalars.dropFirst().filter { !"aeiouyhw".unicodeScalars.contains($0) }
    return result.reduce(into: []) { collapsed, scalar in
      if collapsed.last != scalar { collapsed.append(scalar) }
    }
  }

  private static func distance(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar]) -> Int {
    var row = Array(0...b.count)
    for (i, x) in a.enumerated() {
      var next = [i + 1]
      next.reserveCapacity(b.count + 1)
      for (j, y) in b.enumerated() {
        next.append(min(row[j + 1] + 1, next[j] + 1, row[j] + (x == y ? 0 : 1)))
      }
      row = next
    }
    return row[row.count - 1]
  }

  private static func resemblance(_ a: [String], _ b: [String]) -> Double {
    let spelledA = Array(a.joined().unicodeScalars)
    let spelledB = Array(b.joined().unicodeScalars)
    let keyA = soundKey(a)
    let keyB = soundKey(b)
    let sound = 1 - Double(distance(keyA, keyB)) / Double(max(keyA.count, keyB.count, 1))
    let spelling = 1 - Double(distance(spelledA, spelledB)) / Double(max(spelledA.count, spelledB.count, 1))
    return 0.6 * sound + 0.4 * spelling
  }

  static func terms(_ text: String) -> Set<String> {
    func stem(_ word: String) -> String {
      var word = word
      if word.hasSuffix("ies") && word.count > 4 { return String(word.dropLast(3)) + "y" }
      if word.hasSuffix("s") && word.count > 3 && !["ss", "is", "us"].contains(where: { word.hasSuffix($0) }) {
        word.removeLast()
      }
      if word.hasSuffix("ing") && word.count > 5 {
        word.removeLast(3)
      } else if word.hasSuffix("ed") && word.count > 4 {
        word.removeLast(2)
      }
      if word.hasSuffix("e") && word.count > 3 { word.removeLast() }
      return word
    }
    let words = runs(text.folding(options: .caseInsensitive, locale: nil)) {
      ("a"..."z").contains($0) || ("0"..."9").contains($0)
    }
    return Set(words.filter { $0.count > 1 && !stopWords.contains($0) }.map(stem))
  }

  private struct Span {
    let tokens: [String]
    let start: Int
    let end: Int
    let closed: Bool
    let bare: Bool
    let pause: Bool
  }

  private struct Capture {
    let notes: [Note]
    let text: [Unicode.Scalar]
    let positions: [(start: Int, bare: Bool)]
    var spanCache: [Int: [Span]] = [:]
    var documents: [Set<String>]?
    var frequency: [String: Int] = [:]
    var restCache: [Int: (words: Set<String>, scores: [Double], best: (note: Int, score: Double), next: Double)] = [:]

    init(notes: [Note], text rawText: String) {
      self.notes = notes
      let text = Array(rawText.unicodeScalars)
      self.text = text
      let head = slice(text, 0, 110)
      var positions = matches(cue, in: head).map { (start: $0.end, bare: false) }
      for end in [0] + matches(clauseStart, in: head).map(\.end) {
        var index = end
        while let word = matches(fillerWord, in: slice(text, index, index + 200), anchored: true).first,
          fillers.contains((word.group ?? "").lowercased())
        {
          index += word.end
        }
        positions.append((start: index, bare: true))
      }
      self.positions = positions
    }

    mutating func spans(size: Int) -> [Span] {
      if let cached = spanCache[size] { return cached }
      var result: [Span] = []
      for (start, bare) in positions {
        var ends: [Int] = []
        var index = start
        while ends.count < size + 2 && index < text.count {
          if !isNameScalar(text[index]) {
            index += 1
            continue
          }
          while index < text.count && isNameScalar(text[index]) { index += 1 }
          ends.append(index)
        }
        for count in max(1, size - 1)..<(size + 3) {
          if count > ends.count { break }
          let end = ends[count - 1]
          if text[start..<end].contains(where: { ",.!?;:".unicodeScalars.contains($0) }) { break }
          result.append(Span(
            tokens: tokens(slice(text, start, end)), start: start, end: end,
            closed: isClosed(at: end), bare: bare, pause: isPause(at: end)
          ))
        }
      }
      spanCache[size] = result
      return result
    }

    private func skippingSpaces(from index: Int) -> Int {
      var index = index
      while index < text.count && isSpace(text[index]) { index += 1 }
      return index
    }

    private func isClosed(at end: Int) -> Bool {
      let next = skippingSpaces(from: end)
      if next == text.count || ",:.-—".unicodeScalars.contains(text[next]) { return true }
      return next > end && next + 2 < text.count && text[next] == "o" && text[next + 1] == "r"
        && isSpace(text[next + 2])
    }

    private func isPause(at end: Int) -> Bool {
      var index = skippingSpaces(from: end)
      guard index > end else { return false }
      let first = index
      while index < text.count && isWordScalar(text[index]) { index += 1 }
      guard index > first else { return false }
      if index + 1 < text.count && (text[index] == "'" || text[index] == "’") && isWordScalar(text[index + 1]) {
        index += 1
        while index < text.count && isWordScalar(text[index]) { index += 1 }
      }
      return tokens(slice(text, first, index)).first.map { pauseWords.contains($0) } ?? false
    }

    func opens(at start: Int) -> Bool {
      let before = slice(text, 0, start)
      return tokens(before).allSatisfy { fillers.contains($0) } || found(endsClause, in: before)
    }

    func anchored(at start: Int, closed: Bool) -> Bool {
      closed || found(opening, in: straightened(slice(text, 0, start)))
    }

    mutating func support(_ note: Int, after end: Int) -> (hits: Int, lead: Double) {
      if documents == nil {
        let built = notes.map { terms($0.title + " " + $0.body) }
        for document in built {
          for word in document { frequency[word, default: 0] += 1 }
        }
        documents = built
      }
      let documents = documents ?? []
      if restCache[end] == nil {
        let words = terms(slice(text, end))
        let ordered = words.sorted()
        let scores = documents.map { document in
          ordered.filter { document.contains($0) }.reduce(0.0) { sum, word in sum + 1 / Double(frequency[word] ?? 1) }
        }
        var best = (note: -1, score: 0.0)
        var next = 0.0
        for (index, score) in scores.enumerated() {
          if score > best.score {
            next = best.score
            best = (index, score)
          } else if score > next {
            next = score
          }
        }
        restCache[end] = (words, scores, best, next)
      }
      let rest = restCache[end]!
      let lead = rest.scores[note] - (note == rest.best.note ? rest.next : rest.best.score)
      return (rest.words.intersection(documents[note]).count, abs(lead) < 1e-9 ? 0 : lead)
    }

    mutating func partialMatches(_ titles: [[String]]) -> [(note: Int, start: Int, end: Int)] {
      var result: [(note: Int, start: Int, end: Int)] = []
      for (index, title) in titles.enumerated() where title.count >= 2 {
        for length in stride(from: title.count - 1, to: 0, by: -1) {
          for offset in 0...(title.count - length) {
            let part = Array(title[offset..<(offset + length)])
            if terms(part.joined(separator: " ")).isEmpty { continue }
            if titles.indices.contains(where: { other in
              other != index && titles[other].count >= length
                && (0...(titles[other].count - length)).contains {
                  Array(titles[other][$0..<($0 + length)]) == part
                }
            }) { continue }
            for span in spans(size: length) {
              guard !span.bare, span.closed || span.pause, span.tokens == part,
                anchored(at: span.start, closed: span.closed)
              else { continue }
              let backing = support(index, after: span.end)
              guard backing.hits >= 2, backing.lead > 0 else { continue }
              let match = (note: index, start: span.start, end: span.end)
              if let position = result.firstIndex(where: { $0.note == index }) {
                result[position] = match
              } else {
                result.append(match)
              }
            }
          }
        }
      }
      return result
    }
  }

  private static func isSibling(
    _ note: Int, among titles: [[String]], in text: [Unicode.Scalar], start: Int, end: Int
  ) -> Bool {
    let mine = Set(titles[note])
    let family = titles.indices.filter { $0 != note }.map { Set(titles[$0]) }.filter { !mine.isDisjoint(with: $0) }
    if family.isEmpty { return false }
    let said = Set(tokens(slice(text, 0, start) + " " + slice(text, end)))
    if family.contains(where: { !$0.subtracting(mine).isDisjoint(with: said) }) { return true }
    let after = slice(text, end)
    return !matches(qualifier, in: after, anchored: true).isEmpty
  }

  private static func mentionsSecondNote(
    _ note: Int, among titles: [[String]], after rest: String
  ) -> Bool {
    let mine = Set(titles[note])
    let said = tokens(rest)
    let restTerms = terms(rest)
    for (other, words) in titles.enumerated() where other != note && !words.isEmpty {
      if !terms(words.filter { !mine.contains($0) }.joined(separator: " ")).isDisjoint(with: restTerms) { return true }
      for length in [words.count, words.count + 1] where said.count >= length {
        for start in 0...(said.count - length) {
          let part = Array(said[start..<(start + length)])
          if resemblance(part, words) >= 0.75 && !Set(part).isSubset(of: mine) { return true }
        }
      }
      if words.count == 1 && !mine.contains(words[0]) && said.contains(words[0]) { return true }
    }
    return false
  }

  private static func isUnsettled(
    _ note: Int, among titles: [[String]], in text: [Unicode.Scalar], start: Int, end: Int
  ) -> Bool {
    let mine = titles[note]
    let family = titles.indices.filter { $0 != note }.map { titles[$0] }.filter { !Set(mine).isDisjoint(with: $0) }
    if family.isEmpty { return false }
    if matches(clearBreak, in: slice(text, end), anchored: true).isEmpty { return true }
    let shorter = family.contains { $0.count < mine.count && Array(mine.prefix($0.count)) == $0 }
    return shorter && found(joinedBreak, in: slice(text, start, end))
  }

  private static func nameEnds(before rest: String) -> Bool {
    if !matches(clearEnd, in: rest, anchored: true).isEmpty { return true }
    guard let word = matches(followingWord, in: rest, anchored: true).first?.group else { return false }
    return tokens(word).first.map { pauseWords.contains($0) } ?? false
  }

  private static func judge(
    _ note: Int, among titles: [[String]], in text: [Unicode.Scalar], start: Int, end: Int
  ) -> Reason? {
    let before = slice(text, 0, start)
    let after = slice(text, end)
    if !found(openingOnly, in: straightened(before)) { return .notOpening }
    if !nameEnds(before: after) { return .nameRunsOn }
    if terms(after).isEmpty && !terms(before).isEmpty { return .trailing }
    if found(statedPlace, in: before) { return .place }
    if isSibling(note, among: titles, in: text, start: start, end: end) { return .sibling }
    if mentionsSecondNote(note, among: titles, after: after) { return .secondNote }
    if isUnsettled(note, among: titles, in: text, start: start, end: end) { return .sibling }
    return nil
  }

  /// Tells a "weak" answer with no close title from one with two close titles.
  static func competingNames(notes: [Note], text: String) -> Bool {
    var capture = Capture(notes: notes, text: text)
    return notes.contains { note in
      let title = tokens(note.title)
      return capture.spans(size: title.count).contains {
        $0.tokens != title && (!$0.bare || $0.closed) && resemblance($0.tokens, title) >= like
      }
    }
  }

  // leadin-2's own order, `in` before `in with`: not `OpeningCommand.forms`, which would change what files.
  private static let commandForms = "(?:" + OpeningCommand.verb
    + #" (?:this|that|it|these|those)(?: one)? (?:in|into|under|on|onto|to|with|in with)"#
    + #"|this(?: one)?(?:'s| is) for|this(?: one)? (?:goes|belongs) (?:in|into|under|on|with)|note (?:for|to))"#
  private static let openingCommand = pattern(
    #"^\W*"# + OpeningCommand.leadInFillers + commandForms + #" ((?:the|my) )?"#, ignoringCase: true
  )
  private static let laterCommand = pattern(#"\b"# + commandForms + #"\b"#, ignoringCase: true)

  static func resolve(notes: [Note], text: String) -> (id: String?, reason: Reason) {
    let first = resolveLeadIn(notes: notes, text: text)
    if first.id != nil || [.cancel, .revised, .hedged, .twoCommands].contains(first.reason) { return first }
    let plain = straightened(text)
    let ns = plain as NSString
    guard let opened = openingCommand.firstMatch(in: plain, range: NSRange(location: 0, length: ns.length))
    else { return first }
    let article = opened.range(at: 1).location == NSNotFound ? "" : ns.substring(with: opened.range(at: 1))
    let rest = slice(Array(text.unicodeScalars), ns.substring(to: NSMaxRange(opened.range)).unicodeScalars.count)
    if found(laterCommand, in: straightened(rest)) { return first }
    guard let id = resolveLeadIn(notes: notes, text: "For " + article + rest).id,
      let title = notes.first(where: { $0.id == id })?.title,
      tokens(rest).starts(with: tokens(title)),
      !SecondTopicCheck.isCorrection(text, filingTo: title)
    else { return first }
    return (id, .command)
  }

  private static func resolveLeadIn(notes: [Note], text rawText: String) -> (id: String?, reason: Reason) {
    let plain = straightened(rawText)
    if found(cancelPhrase, in: plain) { return (nil, .cancel) }
    if found(revision, in: plain) { return (nil, .revised) }
    if found(hedge, in: plain) { return (nil, .hedged) }
    if matches(command, in: plain).count > 1 { return (nil, .twoCommands) }
    guard !notes.isEmpty else { return (nil, .none) }
    var capture = Capture(notes: notes, text: rawText)
    let text = capture.text
    let titles = notes.map { tokens($0.title) }
    var exact: [(note: Int, start: Int, end: Int)] = []
    var fuzzy: [(note: Int, value: Double, start: Int, end: Int, closed: Bool)] = []
    for (index, title) in titles.enumerated() {
      if Task.isCancelled { return (nil, .none) }
      var bestExact: (start: Int, end: Int)?
      var bestFuzzy: (value: Double, start: Int, end: Int, closed: Bool) = (0, 0, 0, false)
      for span in capture.spans(size: title.count) {
        if span.tokens == title {
          if span.bare && !span.closed {
            guard span.pause, capture.opens(at: span.start), capture.support(index, after: span.end).hits >= 1
            else { continue }
          } else if !capture.anchored(at: span.start, closed: span.closed) {
            let backing = capture.support(index, after: span.end)
            guard span.pause, backing.hits >= 1, backing.lead >= 0 else { continue }
          }
          if title.count == 1, found(placeCue, in: slice(text, 0, span.start)),
            capture.support(index, after: span.end).hits < 1
          {
            continue
          }
          if bestExact.map({ span.end - span.start > $0.end - $0.start }) ?? true {
            bestExact = (span.start, span.end)
          }
        } else if !span.bare || span.closed
          || (span.pause && capture.opens(at: span.start) && capture.support(index, after: span.end).hits >= 2)
        {
          let value = resemblance(span.tokens, title)
          if value > bestFuzzy.value { bestFuzzy = (value, span.start, span.end, span.closed) }
        }
      }
      if let bestExact { exact.append((index, bestExact.start, bestExact.end)) }
      if bestFuzzy.value > 0 { fuzzy.append((index, bestFuzzy.value, bestFuzzy.start, bestFuzzy.end, bestFuzzy.closed)) }
    }

    for candidate in exact {
      if exact.contains(where: {
        $0.note != candidate.note && $0.start <= candidate.start && candidate.end <= $0.end
          && $0.end - $0.start > candidate.end - candidate.start
      }) {
        exact.removeAll { $0.note == candidate.note }
      }
    }
    if exact.isEmpty { exact = capture.partialMatches(titles) }
    if !exact.isEmpty {
      guard exact.count == 1, let match = exact.first else { return (nil, .twoTitles) }
      let near = slice(text, max(0, match.start - 40), match.end + 40).lowercased()
      let others = notes.indices.filter { $0 != match.note }
      if others.contains(where: { other in
        let title = NSRegularExpression.escapedPattern(for: notes[other].title.lowercased())
        return found(pattern(wordEdge + #"(?:and|or|maybe)\s+(?:the\s+|my\s+)?"# + title + wordEdge), in: near)
      }) {
        return (nil, .rival)
      }
      let mine = Set(titles[match.note])
      let said = Set(tokens(slice(text, 0, match.end + 60)))
      if others.contains(where: { other in
        let theirs = Set(titles[other])
        return mine.isStrictSubset(of: theirs) && theirs.subtracting(mine).isSubset(of: said)
      }) {
        return (nil, .sibling)
      }
      if let why = judge(match.note, among: titles, in: text, start: match.start, end: match.end) {
        return (nil, why)
      }
      return (notes[match.note].id, .exact)
    }

    let ranked = fuzzy.sorted { lhs, rhs in
      lhs.value != rhs.value ? lhs.value > rhs.value : notes[lhs.note].id > notes[rhs.note].id
    }
    guard let best = ranked.first else { return (nil, .none) }
    if best.value < like || (ranked.count > 1 && best.value - ranked[1].value < margin) { return (nil, .weak) }
    let backing = capture.support(best.note, after: best.end)
    if backing.hits < 1 || backing.lead < 0 { return (nil, .unsupported) }
    if !best.closed && best.value < openFloor
      && !(backing.hits >= 2 && backing.lead > 0 && best.value >= pausedOpenFloor)
    {
      return (nil, .open)
    }
    if let why = judge(best.note, among: titles, in: text, start: best.start, end: best.end) {
      return (nil, why)
    }
    return (notes[best.note].id, .sound)
  }
}
