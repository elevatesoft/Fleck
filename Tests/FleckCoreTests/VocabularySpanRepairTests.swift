import Foundation
import Testing

@testable import FleckCore

private func spanProfile(_ forms: [String] = []) throws -> CompiledPersonalDictionary {
  try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(entries: forms.map {
      PersonalDictionaryEntry(
        id: UUID(), preferredForm: $0, aliases: [], localeIdentifier: "en-US",
        isPriority: false, isEnabled: true, origin: .manual, usage: .init()
      )
    })
  )
}

private func spanResolve(
  _ text: String, _ forms: [String] = [], titles: [String]? = []
) throws -> PersonalDictionaryResolution {
  PersonalDictionaryResolver.resolve(text, compiled: try spanProfile(forms), noteTitles: titles)
}

private let spokenPhrase = "We opened the Nova Synk app yesterday."

@Test func phoneticSpansRepairOnlyWithProductContext() throws {
  let result = try spanResolve(spokenPhrase, ["Nova Sync"])
  #expect(result.baseline == "We opened the Nova Sync app yesterday.")
  #expect(result.replacements == 1)
  #expect(result.vocabularySwaps == [
    VocabularySwap(term: "Nova Sync", spoken: "Nova Synk", occurrence: 0, termOccurrences: 1)
  ])
  #expect(result.protectedForms.contains("Nova Sync"))
  #expect(VocabularySwap.spokenText(of: result.baseline, swaps: result.vocabularySwaps) == spokenPhrase)
}

@Test func casingOnlySpansRepairUnderTheNameAnchorWithoutContext() throws {
  let result = try spanResolve("We shipped the Nova sync yesterday.", ["Nova Sync"])
  #expect(result.baseline == "We shipped the Nova Sync yesterday.")
  #expect(result.replacements == 1)
  #expect(result.vocabularySwaps == [
    VocabularySwap(term: "Nova Sync", spoken: "Nova sync", occurrence: 0, termOccurrences: 1)
  ])
}

@Test func camelCaseTermsRecoverExactSpacingOnly() throws {
  let result = try spanResolve("Please open the Nova Sync app now.", ["NovaSync"])
  #expect(result.baseline == "Please open the NovaSync app now.")
  #expect(result.replacements == 1)
  #expect(result.vocabularySwaps == [
    VocabularySwap(term: "NovaSync", spoken: "Nova Sync", occurrence: 0, termOccurrences: 1)
  ])
  let split = try spanResolve("Please open the No va Sync app now.", ["NovaSync"])
  #expect(split.baseline == "Please open the No va Sync app now.")
  #expect(split.replacements == 0)
}

@Test(arguments: [
  ("We opened the nova synk app yesterday.", ["Nova Sync"]),
  ("We opened the Nova Synk yesterday.", ["Nova Sync"]),
  ("We opened the Nova Synk app yesterday.", ["NovaSync"]),
  ("We moved the North Wind build.", ["Nova Sync"]),
  ("We opened the Nova Sync app yesterday.", ["Nova Sync"]),
  ("We shipped NovaSync today.", ["NovaSync"]),
  ("The nova sync plan shipped.", ["Nova Sync"]),
  ("We renamed the Nova Synk pro notes.", ["Nova Sync"]),
])
func ordinaryNamesAndWordsAreNeverRepairedAsSpans(_ example: (String, [String])) throws {
  let result = try spanResolve(example.0, example.1)
  #expect(result.baseline == example.0)
  #expect(result.replacements == 0)
}

@Test(arguments: [
  ("Open `/opt/example/Nova Synk/app` now.", ["Nova Sync"]),
  ("Open /usr/local/Nova Synk/settings now.", ["Nova Sync"]),
  ("We opened Nova Synk's window late.", ["Nova Sync"]),
  ("We renamed project_Nova_Synk today.", ["Nova Sync"]),
  ("We opened the Nova_Synk app today.", ["Nova Sync"]),
])
func codePathsAndPossessivesAreNeverRepairedAsSpans(_ example: (String, [String])) throws {
  let result = try spanResolve(example.0, example.1)
  #expect(result.baseline == example.0)
  #expect(result.replacements == 0)
}

@Test func ambiguousSpanCandidatesAndNestedTermsAreLeftAlone() throws {
  let ambiguous = try spanResolve("We opened the Nova Sink app.", ["Nova Sync", "Nova Sinc"])
  #expect(ambiguous.baseline == "We opened the Nova Sink app.")
  #expect(ambiguous.replacements == 0)
  let nested = try spanResolve("We opened the Nova Synk app.", ["Nova Sync", "Nova Sync Pro"])
  #expect(nested.baseline == "We opened the Nova Synk app.")
  #expect(nested.replacements == 0)
  let fragment = try spanResolve("We opened the Nova Synk app.", ["Nova", "Nova Sync"])
  #expect(fragment.baseline == "We opened the Nova Synk app.")
  #expect(fragment.replacements == 0)
}

@Test func aLaterProperNameComponentCanAnchorTheSpan() throws {
  let result = try spanResolve("The ivory Row beta starts on Thursday.", ["Ivory Row"])
  #expect(result.baseline == "The Ivory Row beta starts on Thursday.")
  #expect(result.replacements == 1)
  let fuzzyFirst = try spanResolve("The Ivore Row beta starts on Thursday.", ["Ivory Row"])
  #expect(fuzzyFirst.baseline == "The Ivory Row beta starts on Thursday.")
}

@Test func aFragmentOfALongerOwnSpellingIsNeverPartiallyRewritten() throws {
  let text = "We opened the Sable Harber Team app."
  let result = try spanResolve(text, ["Sable Harbor Team", "Sable Harber Team Notes"])
  #expect(result.baseline == text)
  #expect(result.replacements == 0)
}

@Test func noteTitlesAndExactFormsGuardTheSpanRepair() throws {
  let titled = try spanResolve(
    "We shipped the Nova sinck build.", ["Nova Sync"], titles: ["Nova Sync"])
  #expect(titled.baseline == "We shipped the Nova sinck build.")
  #expect(titled.replacements == 0)
  #expect(!titled.protectedForms.isEmpty)
  let routed = try spanResolve(
    "For Nova Synk I want a plan.", ["Nova Sync"], titles: ["Nova Sync"])
  #expect(routed.baseline == "For Nova Synk I want a plan.")
  #expect(routed.replacements == 0)
  let exact = try spanResolve("We shipped the Nova Sync build.", ["Nova Sync"])
  #expect(exact.baseline == "We shipped the Nova Sync build.")
  #expect(exact.replacements == 0)
  let exactCamel = try spanResolve("We shipped NovaSync today.", ["NovaSync"])
  #expect(exactCamel.baseline == "We shipped NovaSync today.")
  #expect(exactCamel.replacements == 0)
}

@Test func spanSwapsRecordProvenanceAndRestoreTheSpokenText() throws {
  let raw = "We opened the Nova Synk app and the Nova Synk window."
  let result = try spanResolve(raw, ["Nova Sync"])
  #expect(result.baseline == "We opened the Nova Sync app and the Nova Sync window.")
  #expect(result.vocabularySwaps == [
    VocabularySwap(term: "Nova Sync", spoken: "Nova Synk", occurrence: 0, termOccurrences: 2),
    VocabularySwap(term: "Nova Sync", spoken: "Nova Synk", occurrence: 1, termOccurrences: 2),
  ])
  #expect(VocabularySwap.spokenText(of: result.baseline, swaps: result.vocabularySwaps) == raw)
}

@Test func spanRepairStaysOffWithoutNoteTitles() throws {
  #expect(try spanResolve(spokenPhrase, ["Nova Sync"], titles: nil).baseline == spokenPhrase)
}

@Test func canonicalPhraseEdgesCannotCreateOverlappingRoutingSwaps() throws {
  let raw = "Open New Staje Plan app. The Stag Plan app opened."
  let result = try spanResolve(raw, ["New Stage", "Stage Plan"])
  #expect(result.baseline == raw)
  #expect(result.vocabularySwaps.isEmpty)
}

@Test(arguments: [
  ("We opened the Nova Sync Pro app.", ["NovaSync", "Sync Pro"]),
  ("We opened the Nova Sync app.", ["NovaSync", "Sync"]),
  ("We opened the Nova Sync app.", ["NovaSync", "nova sync"]),
])
func joinedTermsCannotConsumeAnExistingSpelling(_ example: (String, [String])) throws {
  let result = try spanResolve(example.0, example.1)
  #expect(result.baseline == example.0)
  #expect(result.vocabularySwaps.isEmpty)
}

@Test func singleTokenRepairSurvivesBesideSpanCandidates() throws {
  let result = try spanResolve("Open Flick and start dictating.", ["Flick Studio"])
  #expect(result.baseline == "Open Fleck and start dictating.")
  #expect(result.replacements == 1)
  #expect(result.vocabularySwaps == [
    VocabularySwap(term: "Fleck", spoken: "Flick", occurrence: 0, termOccurrences: 1)
  ])
}
