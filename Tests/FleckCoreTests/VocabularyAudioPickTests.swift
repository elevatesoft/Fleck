import Foundation
import Testing
@testable import FleckCore

private let ordinaryWords: Set<String> = ["a", "open", "the", "flag", "now", "see", "today"]

private func candidates(
  _ text: String, _ terms: [VocabularyAudioPick.Term]
) -> [VocabularyAudioPick.Candidate] {
  VocabularyAudioPick.candidates(
    text: text, terms: terms,
    ordinary: { ordinaryWords.contains($0) })
}

private func term(_ spelling: String, _ corrections: String...) -> VocabularyAudioPick.Term {
  .init(spelling: spelling, corrections: corrections)
}

struct VocabularyAudioPickTests {
  @Test func aCorrectionSharedByTwoWordsCountsForNeither() {
    let found = candidates("Open Versal", [term("Vercel", "Versal"), term("Versa", "Versal")])
    #expect(!found.isEmpty)
    #expect(found.allSatisfy { !$0.isCorrection && !$0.hasCorrections })
  }

  @Test func aLowercaseRunOfOrdinaryWordsStaysAsSpoken() {
    #expect(candidates("see the flag now", [term("Fleck", "flag")]).isEmpty)
  }

  @Test func flagAndAWordAlreadySpelledAreNeverOffered() {
    let found = candidates("Open Flag Supabase", [term("Supabase")])
    #expect(found.allSatisfy { !$0.range.contains(1) && $0.range != 2..<3 })
  }

  @Test func theLikeliestRunsKeepTheirGroupTogether() {
    let found = candidates("Fleg now Versal", [term("Fleck"), term("Vercel", "Versal")])
    let groups = VocabularyAudioPick.groups(found.sorted { $0.similarityBest > $1.similarityBest })
    #expect(groups.flatMap { $0 }.count == found.count)
    let words = groups.map { Set($0.flatMap { Array($0.range) }) }
    #expect(words.reduce(0) { $0 + $1.count } == words.reduce(into: Set()) { $0.formUnion($1) }.count)
  }

  @Test func theHighestMarginWinsAnOverlapAndANegativeOneIsRefused() throws {
    let found = candidates("Ask Fleg", [term("Fleck"), term("Flex")])
    let fleck = try #require(found.first { $0.range == 1..<2 && $0.term == "Fleck" })
    let flex = try #require(found.first { $0.range == 1..<2 && $0.term == "Flex" })
    #expect(VocabularyAudioPick.swaps([(flex, 1), (fleck, 2)])
      == [.init(start: 1, count: 1, term: "Fleck")])
    #expect(VocabularyAudioPick.swaps([(flex, -0.1)]).isEmpty)
  }

  @Test func britishSpellingsAreAlsoLookedUp() {
    #expect(VocabularyAudioPick.lookups(for: "Colour") == ["colour", "color"])
  }

  @Test func writingASwapKeepsPunctuationAndSpacing() {
    let swaps = [VocabularyAudioPick.Swap(start: 2, count: 2, term: "Supabase")]
    #expect(VocabularyAudioPick.apply(swaps, to: "Open  \"super base\", today.")
      == "Open  \"Supabase\", today.")
  }

  @Test func onlyTheFirstThreeSpellingsOfAnEnabledWordAreUsed() {
    let entries = [PersonalDictionaryEntry(preferredForm: "Fleck", aliases: ["a1", "a2", "a3", "a4"])]
    #expect(VocabularyAudioPick.terms(from: entries).map(\.corrections) == [["a1", "a2", "a3"]])
  }

  @Test func runsAfterADeterminerStayOpenOutsideTheCheckSwaps() {
    let text = "ask the lira about lira"
    let found = VocabularyAudioPick.candidates(
      text: text, terms: [.init(spelling: "Lyra", corrections: [])]
    ) { ["ask", "the", "about"].contains($0.lowercased()) }
    let unjudged = found.filter(\.afterDeterminer)
    #expect(Set(unjudged.map(\.start)) == [2])
    let lira = VocabularyAudioPick.openWords(unfinished: [], unjudged: unjudged, swaps: [])
    #expect(lira.contains { $0.contains(2) })
    #expect(!lira.contains { $0.contains(1) })
    let moved = VocabularyAudioPick.openWords(
      unfinished: [], unjudged: unjudged,
      swaps: [.init(start: 0, count: 1, term: "Ask Me")]
    )
    #expect(moved.contains { $0.contains(3) })
    let taken = VocabularyAudioPick.openWords(
      unfinished: [], unjudged: unjudged,
      swaps: [.init(start: 1, count: 2, term: "Lyra Vale")]
    )
    #expect(!taken.contains { $0.contains(2) })
  }

  @Test func onlyLongerRunsAwayFromADeterminerAreJudged() {
    let text = "ask lira vail about trailmarc then the lira vail"
    let found = VocabularyAudioPick.candidates(
      text: text,
      terms: [
        .init(spelling: "Lyra Vale", corrections: []),
        .init(spelling: "Trailmark", corrections: []),
      ]
    ) { ["ask", "about", "then", "the"].contains($0.lowercased()) }
    let (judged, unjudged) = VocabularyAudioPick.divide(
      found, words: VocabularyAudioPick.words(in: text))
    #expect(judged.contains { $0.start == 1 && $0.count == 2 })
    #expect(judged.allSatisfy { $0.count > 1 && !$0.afterDeterminer })
    #expect(unjudged.contains { $0.start == 4 && $0.count == 1 })
    #expect(unjudged.contains { $0.start == 7 && $0.count == 2 })
    #expect(found.contains { $0.start == 0 && $0.count == 3 })
    #expect(!(judged + unjudged).contains { $0.start == 0 && $0.count == 3 })
  }
}
