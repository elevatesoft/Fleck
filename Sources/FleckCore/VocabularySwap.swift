import Foundation

/// Records that a vocabulary term in resolved text replaced a different spoken word, so later stages
/// can reason about what was actually said.
public struct VocabularySwap: Equatable, Sendable {
  public let term: String
  public let spoken: String
  public let occurrence: Int
  public let termOccurrences: Int

  public init(term: String, spoken: String, occurrence: Int, termOccurrences: Int) {
    self.term = term
    self.spoken = spoken
    self.occurrence = occurrence
    self.termOccurrences = termOccurrences
  }

  /// Rebuilds the text with every swapped term restored to the word that was spoken. When later
  /// editing changed how often a term appears, every occurrence is restored so the result can
  /// only understate, never overstate, what was spoken exactly.
  public static func spokenText(of text: String, swaps: [VocabularySwap]) -> String {
    var edits: [(range: Range<String.Index>, spoken: String)] = []
    for (term, group) in Dictionary(grouping: swaps, by: \.term) {
      let found = standaloneOccurrences(of: term, in: text)
      if found.count == group[0].termOccurrences {
        for swap in group where swap.occurrence < found.count {
          edits.append((found[swap.occurrence], swap.spoken))
        }
      } else {
        for range in found { edits.append((range, group[0].spoken)) }
      }
    }
    var result = text
    for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
      result.replaceSubrange(edit.range, with: edit.spoken)
    }
    return result
  }

  static func provenance(
    of replacements: [(range: Range<String.Index>, term: String)], in text: String
  ) -> [VocabularySwap] {
    let ordered = replacements.sorted { $0.range.lowerBound < $1.range.lowerBound }
    var exact: [String: [Range<String.Index>]] = [:]
    var earlier: [String: Int] = [:]
    var swaps: [VocabularySwap] = []
    for replacement in ordered {
      let term = replacement.term
      let spans = exact[term] ?? standaloneOccurrences(of: term, in: text)
      exact[term] = spans
      swaps.append(
        VocabularySwap(
          term: term,
          spoken: String(text[replacement.range]),
          occurrence: spans.filter { $0.lowerBound < replacement.range.lowerBound }.count
            + earlier[term, default: 0],
          termOccurrences: spans.count + ordered.filter { $0.term == term }.count
        )
      )
      earlier[term, default: 0] += 1
    }
    return swaps
  }

  static func standaloneOccurrences(of term: String, in text: String) -> [Range<String.Index>] {
    guard !term.isEmpty else { return [] }
    func isWordCharacter(_ character: Character) -> Bool {
      character.isLetter || character.isNumber || character == "_"
    }
    var result: [Range<String.Index>] = []
    var searchStart = text.startIndex
    while let range = text.range(of: term, options: .literal, range: searchStart..<text.endIndex) {
      let leftIsBoundary = range.lowerBound == text.startIndex
        || !isWordCharacter(text[text.index(before: range.lowerBound)])
      let rightIsBoundary = range.upperBound == text.endIndex || !isWordCharacter(text[range.upperBound])
      if leftIsBoundary, rightIsBoundary { result.append(range) }
      searchStart = range.upperBound
    }
    return result
  }
}
