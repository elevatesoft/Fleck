import Foundation

/// Which saved words may replace what was heard: a frozen decision, a logistic score
/// over how each run reads and how the recognizer itself rates the saved word there. It was
/// fitted and frozen offline; change nothing here without a new measurement.
public enum VocabularyAudioPick {
  public struct Term: Equatable, Sendable {
    public let spelling: String
    /// What was heard each time the user corrected this word, oldest first.
    public let corrections: [String]

    public init(spelling: String, corrections: [String]) {
      self.spelling = spelling
      self.corrections = corrections
    }
  }

  /// One run of heard words and one saved word it could be.
  public struct Candidate: Equatable, Sendable {
    public let start: Int
    public let count: Int
    public let term: String
    public let similarityToTerm: Double
    public let similarityBest: Double
    public let isCorrection: Bool
    public let correctionCount: Int
    public let sameLetters: Bool
    public let ordinary: Bool
    public let capital: Bool
    public let afterDeterminer: Bool
    public let hasCorrections: Bool
    public let caseOnly: Bool
    public let termIsSeveralWords: Bool

    public var range: Range<Int> { start..<start + count }
  }

  /// What the recognizer says about writing the word instead of the run.
  public struct Evidence: Equatable, Sendable {
    /// log P(word | audio) - log P(run | audio), near the run.
    public let delta: Double
    /// The same difference for the recognizer's spelling habits alone, without audio.
    public let language: Double
    /// How many more recognizer tokens the word takes than the run.
    public let extraTokens: Int

    public init(delta: Double, language: Double, extraTokens: Int) {
      self.delta = delta
      self.language = language
      self.extraTokens = extraTokens
    }
  }

  public struct Swap: Equatable, Sendable {
    public let start: Int
    public let count: Int
    public let term: String

    public init(start: Int, count: Int, term: String) {
      self.start = start
      self.count = count
      self.term = term
    }
  }

  public static let punctuation = CharacterSet(charactersIn: ".,!?;:\"")
  private static let similarityFloor = 0.40
  private static let mostWords = 3
  private static let audioCap = 3.0
  private static let determiners: Set<String> = [
    "a", "an", "the", "this", "that", "these", "those", "my", "your", "his", "her", "its", "our",
    "their", "some", "any", "no", "every", "each", "another",
  ]
  private static let titles: Set<String> = ["dr", "mr", "mrs", "ms", "st", "prof"]
  private static let british = [
    ("our", "or"), ("ise", "ize"), ("yse", "yze"), ("tre", "ter"), ("ogue", "og"),
    ("lled", "led"), ("lling", "ling"),
  ]

  public static func terms(from entries: [PersonalDictionaryEntry]) -> [Term] {
    entries.filter { $0.isEnabled && $0.localeIdentifier == "en-US" }
      .map { Term(spelling: $0.preferredForm, corrections: Array($0.aliases.prefix(3))) }
      .sorted { $0.spelling < $1.spelling }
  }

  public static func bare(_ word: String) -> String {
    word.trimmingCharacters(in: punctuation)
  }

  /// The words of a transcript as the decision reads them. A double space leaves an empty word.
  public static func words(in text: String) -> [String] {
    text.components(separatedBy: " ").map(bare)
  }

  /// The spellings to ask a US English spell checker about, British ones also as American.
  public static func lookups(for word: String) -> [String] {
    let word = word.lowercased()
    return [word] + british.compactMap { from, to in
      word.contains(from) ? word.replacingOccurrences(of: from, with: to) : nil
    }
  }

  /// Unicode letters only (category L), not the marks Swift also calls alphabetic.
  private static func letters(_ text: String) -> [Unicode.Scalar] {
    text.lowercased().unicodeScalars.filter {
      switch $0.properties.generalCategory {
      case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
      default: false
      }
    }
  }

  /// The fitted model compares spellings code point by code point, not as Swift strings do.
  private static func exact(_ text: String) -> [UInt8] { Array(text.utf8) }

  private static func isFlag(_ word: String) -> Bool {
    letters(word).elementsEqual("flag".unicodeScalars)
  }

  /// A word made only of digits, which counts as ordinary.
  public static func isNumber(_ word: String) -> Bool {
    !word.isEmpty && word.unicodeScalars.allSatisfy {
      $0.properties.numericType == .digit || $0.properties.numericType == .decimal
    }
  }

  static func similarity(_ lhs: String, _ rhs: String) -> Double {
    let a = letters(lhs), b = letters(rhs)
    if a.isEmpty || b.isEmpty { return 0 }
    var row = Array(0...b.count)
    for i in 1...a.count {
      var previous = row[0]
      row[0] = i
      for j in 1...b.count {
        let old = row[j]
        row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
        previous = old
      }
    }
    return 1 - Double(row[b.count]) / Double(max(a.count, b.count))
  }

  private static func wordCount(of term: String) -> Int {
    term.replacingOccurrences(
      of: "(\\p{Ll})(?=\\p{Lu})", with: "$1 ", options: .regularExpression
    ).split(whereSeparator: \.isWhitespace).count
  }

  /// A correction counts only for one saved word, and never when it is or contains "flag".
  private static func usable(_ terms: [Term]) -> [[String]] {
    var owners: [[UInt8]: Set<[UInt8]>] = [:]
    for term in terms {
      for heard in term.corrections {
        owners[exact(heard.lowercased()), default: []].insert(exact(term.spelling))
      }
    }
    return terms.map { term in
      term.corrections.filter { heard in
        owners[exact(heard.lowercased())]?.count == 1 && exact(heard) != exact(term.spelling)
          && !heard.components(separatedBy: " ").contains(where: isFlag)
      }
    }
  }

  /// True where a word opens the transcript or follows a sentence's end. A title's period
  /// ends no sentence.
  private static func sentenceStarts(_ raw: [String]) -> [Bool] {
    var starts: [Bool] = []
    var opening = true
    for word in raw {
      starts.append(opening)
      if word.isEmpty { continue }
      let end = word.reversed().drop { $0 == "\"" }.first
      opening = (end == "." || end == "!" || end == "?")
        && !(word.hasSuffix(".") && titles.contains(bare(word).lowercased()))
    }
    return starts
  }

  /// The saved word already stands, correctly written, over some word of the run.
  private static func present(
    _ term: String, raw: [String], words: [String], run: Range<Int>
  ) -> Bool {
    let size = term.components(separatedBy: " ").count
    let core = self.words(in: term)
    let first = max(0, run.lowerBound - size + 1)
    let last = min(run.upperBound - 1, words.count - size)
    guard first <= last else { return false }
    return (first...last).contains { p in
      exact(words[p..<p + size].joined(separator: " ")) == exact(term)
        || (words[p..<p + size].map(exact) == core.map(exact)
          && raw[p..<p + size].joined(separator: " ").range(of: term, options: .literal) != nil)
    }
  }

  /// Every run that may be swapped. A run never contains "flag" or covers a word where the
  /// saved word already stands, and a lowercase run of ordinary words always stays as spoken.
  /// `ordinary` is asked about single lowercase words. Runs index `words(in: text)`.
  public static func candidates(
    text: String,
    terms: [Term],
    ordinary: (String) -> Bool
  ) -> [Candidate] {
    let raw = text.components(separatedBy: " ")
    let words = raw.map(bare)
    let opening = sentenceStarts(raw)
    let corrections = usable(terms)
    let plain = words.map { !$0.isEmpty && ordinary($0.lowercased()) }
    var result: [Candidate] = []
    for start in words.indices {
      for count in 1...mostWords where start + count <= words.count {
        let heard = words[start..<start + count]
        let span = heard.joined(separator: " ")
        let spelled = letters(span)
        if heard.contains("") || spelled.isEmpty { continue }
        if heard.contains(where: isFlag) { continue }
        let capital = (start..<start + count).contains {
          !opening[$0] && words[$0].unicodeScalars.first?.properties.isUppercase == true
        }
        let allOrdinary = plain[start..<start + count].allSatisfy { $0 }
        if allOrdinary && !capital { continue }
        let determiner = start > 0 && determiners.contains(words[start - 1].lowercased())
        let lower = span.lowercased()
        for (index, term) in terms.enumerated()
        where !term.spelling.isEmpty
          && !present(term.spelling, raw: raw, words: words, run: start..<start + count) {
          let known = corrections[index]
          let toTerm = similarity(span, term.spelling)
          let best = known.reduce(toTerm) { max($0, similarity(span, $1)) }
          if best < similarityFloor { continue }
          let matching = known.filter { exact($0.lowercased()) == exact(lower) }.count
          result.append(Candidate(
            start: start, count: count, term: term.spelling,
            similarityToTerm: toTerm, similarityBest: best,
            isCorrection: matching > 0, correctionCount: matching,
            sameLetters: spelled == letters(term.spelling), ordinary: allOrdinary,
            capital: capital, afterDeterminer: determiner, hasCorrections: !known.isEmpty,
            caseOnly: exact(lower) == exact(term.spelling.lowercased()),
            termIsSeveralWords: wordCount(of: term.spelling) > 1
          ))
        }
      }
    }
    return result
  }

  /// The runs the model judges, and those it leaves to beta.26's step: single words and runs
  /// right after a determiner. A longer run is in neither when it reads no more like the saved
  /// word than it does without its first or last word.
  public static func divide(
    _ candidates: [Candidate], words: [String]
  ) -> (judged: [Candidate], unjudged: [Candidate]) {
    let kept = candidates.filter { candidate in
      guard candidate.count > 1 else { return true }
      let run = words[candidate.range]
      return [run.dropFirst(), run.dropLast()].allSatisfy {
        similarity($0.joined(separator: " "), candidate.term) < candidate.similarityToTerm
      }
    }
    let left = { (candidate: Candidate) in candidate.count == 1 || candidate.afterDeterminer }
    return (kept.filter { !left($0) }, kept.filter(left))
  }

  /// The casings of a saved word the recognizer is asked about.
  public static func variants(of term: String) -> [String] {
    let split = term.replacingOccurrences(
      of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression
    )
    let sentence = String(split.prefix(1)) + split.dropFirst().lowercased()
    return Set([term, term.lowercased(), split, split.lowercased(), sentence]).sorted()
  }

  private static let mean: [Double] = [
    -25.157352670203995, -25.37119220717529, -6.502689554130109, 0.5050658858317009,
    0.5447067786223079, 0.023785010955360206, 0.036245083287136035, 0.01631424724796072,
    0.3181806182518941, 0.9506612813811673, 0.02103957128903672, 1.9751590507114385,
    0.12510229402602888, 0.6242971410469629, 0.006573216124178348, 0.759853224571685,
  ]
  private static let scale: [Double] = [
    7.855307505965006, 7.926567268780402, 11.047811645042225, 0.1650756298142943,
    0.1553326468135743, 0.1523797524860426, 0.2605324822060454, 0.12668206640173738,
    0.46577102095543577, 0.21657525854403942, 0.14351722810334736, 0.8084008553921489,
    2.5388215289919285, 0.48430485165459747, 0.08080947080577985, 0.42717344957946113,
  ]
  private static let weights: [Double] = [
    1.38591593092876, -0.4803315145286825, 0.04329564329717216, -0.010020506234624374,
    1.0726954693036241, 0.019688020298551365, 0.03431306393037527, 0.05805758861403977,
    -0.5944090074352426, -0.17849456563829724, -0.4332909657804585, 0.031817497113868755,
    0.18323061683430097, -0.1486686725363976, 0.0029261342890998417, -0.06063436987810348,
  ]
  private static let bias = -6.340590993047108

  /// The model's inputs in its own order.
  static func vector(_ candidate: Candidate, _ evidence: Evidence) -> [Double] {
    func flag(_ value: Bool) -> Double { value ? 1 : 0 }
    return [
      min(max(evidence.delta - 0.5 * evidence.language, -30), audioCap),
      min(max(evidence.delta, -30), audioCap),
      max(min(evidence.language, 15), -30),
      candidate.similarityToTerm,
      candidate.similarityBest,
      flag(candidate.isCorrection),
      Double(candidate.correctionCount),
      flag(candidate.sameLetters),
      flag(candidate.ordinary),
      flag(candidate.capital),
      flag(candidate.afterDeterminer),
      Double(candidate.count),
      Double(max(min(evidence.extraTokens, 6), -6)),
      flag(candidate.hasCorrections),
      flag(candidate.caseOnly),
      flag(candidate.termIsSeveralWords),
    ]
  }

  static func value(_ candidate: Candidate, _ evidence: Evidence) -> Double {
    let inputs = vector(candidate, evidence)
    var sum = 0.0
    for i in inputs.indices { sum += weights[i] * (inputs[i] - mean[i]) / scale[i] }
    return bias + sum
  }

  /// How far above its cut-off the candidate scores; a swap needs zero or more.
  public static func margin(_ candidate: Candidate, _ evidence: Evidence) -> Double {
    value(candidate, evidence) - (candidate.hasCorrections ? -1.2 : -1.0)
  }

  /// The most the margin can be whatever the audio says. Below zero, the audio need not be asked.
  public static func bestMargin(
    _ candidate: Candidate, language: Double, extraTokens: Int
  ) -> Double {
    margin(candidate, Evidence(
      delta: audioCap + 0.5 * language, language: language,
      extraTokens: extraTokens
    ))
  }

  /// Candidates grouped so that no two groups share a word, keeping the order given within
  /// and between groups by each group's first candidate. A group is decided as a whole, so
  /// stopping early never picks a runner-up.
  public static func groups(_ likeliestFirst: [Candidate]) -> [[Candidate]] {
    var group: [Int] = Array(likeliestFirst.indices)
    var end = 0, current = -1
    for i in likeliestFirst.indices.sorted(by: { likeliestFirst[$0].start < likeliestFirst[$1].start }) {
      if likeliestFirst[i].start >= end { current += 1 }
      group[i] = current
      end = max(end, likeliestFirst[i].range.upperBound)
    }
    var order: [Int] = []
    var members: [Int: [Candidate]] = [:]
    for i in likeliestFirst.indices {
      if members[group[i]] == nil { order.append(group[i]) }
      members[group[i], default: []].append(likeliestFirst[i])
    }
    return order.map { members[$0]! }
  }

  /// The words of the written text beta.26's step may write: groups left undecided, and the
  /// runs the check does not judge, outside its own swaps.
  public static func openWords(
    unfinished: [[Candidate]], unjudged: [Candidate], swaps: [Swap]
  ) -> [Range<Int>] {
    let taken = Set(swaps.flatMap { $0.start..<$0.start + $0.count })
    let undecided = unfinished.map { group in
      group.map(\.start).min()!..<group.map(\.range.upperBound).max()!
    }
    let left = Set(unjudged.flatMap(\.range)).subtracting(taken).sorted().map { $0..<$0 + 1 }
    return (undecided + left).map { range in
      let moved = shift(at: range.lowerBound, after: swaps)
      return range.lowerBound + moved..<range.upperBound + moved
    }
  }

  /// Highest margin first without overlaps; ties go to the later start, longer run, later word.
  public static func swaps(_ accepted: [(candidate: Candidate, margin: Double)]) -> [Swap] {
    let ranked = accepted.filter { $0.margin >= 0 }.sorted { a, b in
      let left = (a.margin, a.candidate.start, a.candidate.count)
      let right = (b.margin, b.candidate.start, b.candidate.count)
      if left != right { return left > right }
      return exact(b.candidate.term).lexicographicallyPrecedes(exact(a.candidate.term))
    }
    var used = Set<Int>()
    var result: [Swap] = []
    for (candidate, _) in ranked {
      guard used.isDisjoint(with: candidate.range) else { continue }
      used.formUnion(candidate.range)
      result.append(Swap(start: candidate.start, count: candidate.count, term: candidate.term))
    }
    return result.sorted { $0.start < $1.start }
  }

  /// How far the swaps before a word of the text move it.
  public static func shift(at word: Int, after swaps: [Swap]) -> Int {
    swaps.filter { $0.start < word }.reduce(0) {
      $0 + $1.term.components(separatedBy: " ").count - $1.count
    }
  }

  /// The possessive ending of the last replaced word to write after the saved word, or nothing.
  private static func ending(of heard: String, after term: String) -> String {
    func plain(_ text: String) -> String {
      text.replacingOccurrences(of: "\u{2019}", with: "'", options: .literal).lowercased()
    }
    let found = Array(plain(heard).unicodeScalars.suffix(2))
    let written = Array(plain(term).unicodeScalars.suffix(2))
    var kept = 0
    if found == ["'", "s"] {
      kept = written == ["'", "s"] ? 0 : 2
    } else if found == ["s", "'"] {
      kept = written == ["s", "'"] ? 0 : written.last == "s" ? 1 : 2
    }
    return String(String.UnicodeScalarView(heard.unicodeScalars.suffix(kept)))
  }

  /// The text with each swap written in, keeping the punctuation around the replaced words and
  /// every other character as it was. Swaps index `words(in:)`.
  public static func apply(_ swaps: [Swap], to text: String) -> String {
    var words = text.components(separatedBy: " ")
    for swap in swaps.sorted(by: { $0.start > $1.start }) {
      guard swap.start >= 0, swap.count > 0, swap.start + swap.count <= words.count else {
        continue
      }
      let last = swap.start + swap.count - 1
      var leading = String(words[swap.start].prefix {
        $0.unicodeScalars.allSatisfy({ scalar in punctuation.contains(scalar) })
      })
      var trailing = String(words[last].reversed().prefix {
        $0.unicodeScalars.allSatisfy({ scalar in punctuation.contains(scalar) })
      }.reversed())
      // Punctuation that belongs to the saved word is not written twice.
      if let mark = swap.term.first, mark.unicodeScalars.allSatisfy({ scalar in punctuation.contains(scalar) }),
        leading.last == mark { leading.removeLast() }
      if let mark = swap.term.last, mark.unicodeScalars.allSatisfy({ scalar in punctuation.contains(scalar) }),
        trailing.first == mark { trailing.removeFirst() }
      let owned = ending(of: bare(words[last]), after: swap.term)
      words.replaceSubrange(swap.start...last, with: [leading + swap.term + owned + trailing])
    }
    return words.joined(separator: " ")
  }
}
