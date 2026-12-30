import Foundation

enum SpeechRestartCleanup {
  private static let starts: Set<String> = [
    "i", "we", "you", "he", "she", "they", "it", "the", "a", "an", "my", "our", "to", "for", "and"
  ]
  private static let literalMarkers: Set<String> = [
    "word", "term", "token", "say", "said", "spell", "write", "typed", "replace", "meant", "named",
    "called", "pronounced", "substitute", "actually", "sorry", "not", "no", "correction", "scratch"
  ]

  private static let fillers: Set<String> = ["um", "uh", "erm"]
  private static let subjects: Set<String> = ["i", "we", "you", "he", "she", "they", "it"]
  private static let restartVerbs: Set<String> = ["have", "has", "am", "need", "want", "can", "could"]
  private static let restartTails: Set<String> = ["to", "be", "going"]
  private static let restartPrepositions: Set<String> = ["to", "for", "and", "in", "on", "of", "with", "at", "from"]
  private static let restartDeterminers: Set<String> = ["the", "a", "an", "my", "our", "your", "his", "her", "their"]

  private static func isDeletableRepeat(_ words: ArraySlice<String>) -> Bool {
    let phrase = Array(words)
    switch phrase.count {
    case 1:
      return starts.contains(phrase[0])
    case 2 where restartPrepositions.contains(phrase[0]):
      return restartDeterminers.contains(phrase[1])
    default:
      return phrase.count >= 2 && subjects.contains(phrase[0]) && restartVerbs.contains(phrase[1])
        && phrase.dropFirst(2).allSatisfy({ restartTails.contains($0) })
    }
  }

  static func isRestartOnlyEdit(_ original: [String], _ edited: [String]) -> Bool {
    var memo: [Int: Bool] = [:]
    func reachable(_ i: Int, _ j: Int) -> Bool {
      if i == original.count { return j == edited.count }
      let key = i * (edited.count + 1) + j
      if let known = memo[key] { return known }
      var result = false
      if j < edited.count, original[i] == edited[j], reachable(i + 1, j + 1) { result = true }
      if !result, fillers.contains(original[i]) || (i == 1 && original[i] == "so" && fillers.contains(original[0])),
         reachable(i + 1, j) { result = true }
      if !result {
        for width in 1...4 where i - width >= 0 && i + width <= original.count
          && original[(i - width)..<i].elementsEqual(original[i..<(i + width)])
          && isDeletableRepeat(original[i..<(i + width)]) {
          if reachable(i + width, j) { result = true; break }
        }
      }
      memo[key] = result
      return result
    }
    return reachable(0, 0)
  }

  static func clean(_ text: String, protectedForms: [String], beginsSentence: Bool) -> String {
    let restarted = rewrite(text, protectedForms: protectedForms, beginsSentence: beginsSentence)
    guard restarted != text else { return text }
    let canonical = { (value: String) in
      CleanupLexeme.scan(value).filter(\.isLexical).map(\.canonical)
    }
    return isRestartOnlyEdit(canonical(text), canonical(restarted)) ? restarted : text
  }

  private static func rewrite(_ text: String, protectedForms: [String], beginsSentence: Bool) -> String {
    let tokens = CleanupLexeme.scan(text)
    guard !tokens.contains(where: { ["`", "\"", "“", "”", "‘", "’", "'"].contains($0.original) }),
          !text.contains("`") else { return text }
    let protected = CleanupProtectedSpan.extract(from: text, protectedForms: protectedForms)
    let words = tokens.indices.filter { tokens[$0].isLexical }
    let values = words.map { tokens[$0].canonical }
    guard words.count > 1 else { return text }
    func gap(_ index: Int) -> String {
      tokens[(words[index - 1] + 1)..<words[index]].map(\.original).joined()
    }
    func canDelete(_ range: Range<Int>, filler: Bool = false) -> Bool {
      !protected.contains { span in
        if span.category == .recipient, span.lexemeRange.count == 1,
           filler || ["i", "we", "they"].contains(tokens[span.lexemeRange.lowerBound].canonical) {
          return false
        }
        return range.overlaps(span.lexemeRange)
      }
    }
    var omitted = Set<Int>()
    for i in words.indices {
      let start = words[i]
      let word = tokens[start]
      if ["um", "uh", "erm"].contains(values[i]), word.kind == .word,
         word.original == values[i] || (i == 0 && beginsSentence && ["Um", "Uh", "Erm"].contains(word.original)),
         i + 1 < words.count,
         i == 0 ? start == 0 && beginsSentence : gap(i) == " " || (gap(i) == ", " && gap(i + 1) == ", "),
         [" ", ", "].contains(gap(i + 1)),
         !literalMarkers.contains(values[i + 1]), i == 0 || !literalMarkers.contains(values[i - 1]) {
        var next = i + 1
        if i == 0, values[next] == "so", next + 1 < words.count,
           [" ", ", "].contains(gap(next + 1)),
           starts.contains(values[next + 1]) || ["essentially", "basically", "please"].contains(values[next + 1]) {
          next += 1
        }
        let first = i > 0 && gap(i) == ", " && values[i - 1] == "to" ? start - 2 : start
        if canDelete(first..<words[next], filler: true) {
          omitted.formUnion(first..<words[next])
          if first < start { omitted.remove(start - 1) }
        }
      }
      guard starts.contains(values[i]), word.kind == .word,
            i == 0 || !literalMarkers.contains(values[i - 1]) else { continue }
      for width in 1...4 where i + 2 * width <= words.count {
        let second = i + width
        let end = second + width
        guard values[i..<second].elementsEqual(values[second..<end]),
              isDeletableRepeat(values[second..<end]),
              (i..<end).allSatisfy({ tokens[words[$0]].kind == .word }),
              ((i + 1)..<end).allSatisfy({ gap($0) == " " || ($0 == second && gap($0) == ", ") }),
              canDelete(start..<(words[end - 1] + 1)) else { continue }
        omitted.formUnion((words[second - 1] + 1)...words[end - 1])
        break
      }
    }
    return tokens.indices.filter { !omitted.contains($0) }.map { tokens[$0].original }.joined()
  }
}
