import Foundation
import Testing

@testable import FleckCore

private func profile(_ forms: [String] = []) throws -> CompiledPersonalDictionary {
  try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(entries: forms.map {
      PersonalDictionaryEntry(
        id: UUID(), preferredForm: $0, aliases: [], localeIdentifier: "en-US",
        isPriority: false, isEnabled: true, origin: .manual, usage: .init()
      )
    })
  )
}

private func resolve(_ text: String, _ forms: [String] = [], titles: [String]? = []) throws -> PersonalDictionaryResolution {
  PersonalDictionaryResolver.resolve(text, compiled: try profile(forms), noteTitles: titles)
}

@Test(arguments: [
  ("Could we print larger key labels for Flex users?",
   "Could we print larger key labels for Fleck users?"),
  ("Open Flick and start dictating.", "Open Fleck and start dictating."),
  ("We shipped the new Flex app yesterday.", "We shipped the new Fleck app yesterday."),
  ("Notes in Flack are saved.", "Notes in Fleck are saved."),
])
func builtInFleckSoundAlikesAreSwappedOnlyWithProductContext(_ pair: (String, String)) throws {
  let result = try resolve(pair.0)
  #expect(result.baseline == pair.1)
  #expect(result.replacements == 1)
  #expect(result.protectedForms.contains("Fleck"))
}

@Test(arguments: [
  ("Open Helios and check the app.", "Open Heliox and check the app.", "Heliox"),
  ("We moved the docs for Kubernetis users.", "We moved the docs for Kubernetes users.", "Kubernetes"),
  ("Launch Strip and review the settings.", "Launch Stripe and review the settings.", "Stripe"),
])
func userVocabularyTermsGetTheSameGate(_ example: (String, String, String)) throws {
  let result = try resolve(example.0, [example.2])
  #expect(result.baseline == example.1)
  #expect(result.replacements == 1)
}

@Test(arguments: [
  "I flex my arm every day.",
  "Mr. Flick said hello to the team.",
  "Ask Flick about the app.",
  "Dr. Flack in the office.",
  "That was a flick of the wrist.",
  "A flake of snow fell on the app.",
  "Use Flex layout in the stylesheet.",
  "We need flex time for the team.",
  "the flex app is great",
  "Flex users love it.",
  "Flex 2 users are fine.",
  "Run `flex` on the lexer.",
  "Open /usr/local/flex users file.",
  "We sold 5 flex users_tokens.",
  "In flex and bison, lexers are common.",
  "For Fleck I need to account for flex time.",
  "Fleck is great today. I wrote for flex users.",
  "For Flex I want brighter icons and for School I have a group lab.",
  "For School I want to open flex settings for the CSS layout.",
  "Please open flex settings and update the flex app build.",
  "We use flick notes in the flack app.",
])
func ordinaryWordsNamesNumbersAndCodeAreNeverRewritten(_ text: String) throws {
  let result = try resolve(text)
  #expect(result.baseline == text)
  #expect(result.replacements == 0)
}

@Test(arguments: [
  ("Open the liner app today.", ["Linear"]),
  ("I took a motion to the board.", ["Notion"]),
  ("Strip the label from the page.", ["Stripe"]),
  ("Notes on Linear algebra are due.", ["Linear"]),
  ("The slack in the rope is gone.", ["Slack"]),
  ("We hiked in Helen and Heliox country.", ["Heliox"]),
  ("The kubectl users guide is open.", ["Kubernetes"]),
  ("Tell Helios about the app.", ["Heliox"]),
])
func userVocabularyDoesNotRewriteOrdinaryLookalikesWithoutContext(_ example: (String, [String])) throws {
  let result = try resolve(example.0, example.1)
  #expect(result.baseline == example.0)
  #expect(result.replacements == 0)
}

@Test(arguments: [
  ("For Flex I want to make notes.", ["Flex"]),
  ("For Flex Schedule I want a plan.", ["Flex Schedule"]),
  ("Open Flick and start the app.", ["Flick Studio", "Plans"]),
  ("Open Flex app today.", ["My flex app notes"]),
])
func noteTitleWordsGuardTheSwapAndKeepTheSpelling(_ example: (String, [String])) throws {
  let result = try resolve(example.0, titles: example.1)
  #expect(result.baseline == example.0)
  #expect(result.replacements == 0)
  #expect(!result.protectedForms.isEmpty)
}

@Test(arguments: [
  ("For Flex I want brighter icons and for School I have a group lab.", ["Fleck", "Fleck Ideas", "School"], []),
  ("For Flex users I want brighter icons.", ["Fleck"], []),
  ("About Flex users I have a question.", ["Fleck Ideas"], []),
  ("For the Flex app I want a plan.", ["Fleck"], []),
  ("For Flick I want brighter icons.", ["Flack", "Fleck"], ["Flack"]),
  ("Open Flick and start dictating.", ["Plans"], ["Flack"]),
])
func routingCueNamesAndAmbiguousTermsAreLeftForRouting(_ example: (String, [String], [String])) throws {
  let result = try resolve(example.0, example.2, titles: example.1)
  #expect(result.baseline == example.0)
  #expect(result.replacements == 0)
}

@Test func swapIsOffUnlessNoteTitlesAreSupplied() throws {
  let text = "Could we print a key map for Flex users?"
  #expect(try resolve(text, titles: nil).baseline == text)
  #expect(try resolve(text, titles: []).baseline == "Could we print a key map for Fleck users?")
  #expect(try resolve(text, titles: ["School", "Plans"]).baseline == "Could we print a key map for Fleck users?")
  #expect(try resolve(text, titles: ["School", "Fleck"]).baseline == text)
}

@Test func existingDictionaryGuardsHoldWithTheSwapEnabled() throws {
  for text in [
    "Her notion of time surprised us.", "We can go now.", "I kept a draft for Monday.",
    "They called it a long shot.", "We should open AI tools carefully.",
    "Inspect the `draft` before lunch.", "We put it in the toolkit.",
    "Read /tmp/project_helios/config.", "Check project_helios-v2 and module.swiftui.",
  ] {
    let vocabulary = ["SwiftUI", "Xcode", "HeliosKit", "Notion", "Go", "OpenAI", "ToolKit"]
    let swapped = try resolve(text, vocabulary)
    let frozen = PersonalDictionaryResolver.resolve(text, compiled: try profile(vocabulary))
    #expect(swapped.baseline == frozen.baseline)
    #expect(swapped.replacements == frozen.replacements)
  }
}

@Test func exactBuiltInSpellingIsProtected() throws {
  let result = try resolve("Essentially for Fleck I want brighter icons.")
  #expect(result.baseline == "Essentially for Fleck I want brighter icons.")
  #expect(result.protectedForms == ["Fleck"])
}

@Test func soundAlikePassIsCheap() throws {
  let letters = Array("abcdefghijklmnopqrstuvwxyz")
  let terms = Set((0..<60).map { "Product\(letters[$0 / 26])\(letters[$0 % 26])Name" })
  let text = Array(repeating: "Open the settings window and review the dictation cleanup notes today.", count: 40)
    .joined(separator: " ")
  let clock = ContinuousClock()
  for (label, sample) in [("480-word", text), ("40-word", String(text.prefix(280)))] {
    let begin = clock.now
    for _ in 0..<200 {
      _ = VocabularySoundAlike.replacements(in: sample, terms: terms, noteTitles: ["School", "Plans"], blocked: [])
    }
    let elapsed = begin.duration(to: clock.now) / 200
    print("sound-alike pass only, \(label), \(terms.count) terms: \(elapsed)")
    #expect(elapsed < .milliseconds(50))
  }
}

@Test func swapsAreRecordedAndTheSpokenTextIsRecovered() throws {
  let raw = "Fleck is great. Open Flick and start. Notes in Flack are saved."
  let result = try resolve(raw)
  #expect(result.baseline == "Fleck is great. Open Fleck and start. Notes in Fleck are saved.")
  #expect(result.vocabularySwaps == [
    VocabularySwap(term: "Fleck", spoken: "Flick", occurrence: 1, termOccurrences: 3),
    VocabularySwap(term: "Fleck", spoken: "Flack", occurrence: 2, termOccurrences: 3),
  ])
  #expect(VocabularySwap.spokenText(of: result.baseline, swaps: result.vocabularySwaps) == raw)
}

@Test func spokenExactTermsAreNotTreatedAsSwaps() throws {
  let raw = "File this in Fleck now. Open Flex app today."
  let result = try resolve(raw)
  #expect(result.vocabularySwaps.map(\.spoken) == ["Flex"])
  #expect(VocabularySwap.spokenText(of: result.baseline, swaps: result.vocabularySwaps) == raw)
}

@Test func swapsAreEmptyWhenNothingWasSwapped() throws {
  let raw = "Open Fleck and start dictating."
  let result = try resolve(raw)
  #expect(result.vocabularySwaps.isEmpty)
  #expect(VocabularySwap.spokenText(of: raw, swaps: []) == raw)
}

@Test func swapsFromUserVocabularyAreRecorded() throws {
  let result = try resolve("Launch Strip and review the settings.", ["Stripe"])
  #expect(result.vocabularySwaps == [
    VocabularySwap(term: "Stripe", spoken: "Strip", occurrence: 0, termOccurrences: 1)
  ])
}

@Test func spokenTextRestoresEveryOccurrenceWhenLaterEditingChangedTheCount() {
  let swaps = [
    VocabularySwap(term: "Fleck", spoken: "Flex", occurrence: 1, termOccurrences: 3),
  ]
  #expect(
    VocabularySwap.spokenText(of: "In Fleck. Fleck users.", swaps: swaps) == "In Flex. Flex users.")
  #expect(VocabularySwap.spokenText(of: "No term here.", swaps: swaps) == "No term here.")
}

@Test(arguments: [
  "We installed the Flex app on the test phone to check the style sheet.",
  "We check the CSS then we open the Flex app.",
  "Open Flex and update the stylesheet.",
  "We installed the Flex settings for the flexbox demo.",
])
func stylesheetClausesKeepTheOrdinaryFlexSpelling(_ text: String) throws {
  let result = try resolve(text)
  #expect(result.baseline == text)
  #expect(result.replacements == 0)
  #expect(result.protectedForms.contains("Flex"))
}

@Test(arguments: [
  ("We updated the stylesheet, then we installed the Flex app.",
   "We updated the stylesheet, then we installed the Fleck app."),
  ("Check the CSS. We installed the Flex app.", "Check the CSS. We installed the Fleck app."),
])
func stylesheetMentionsInOtherClausesDoNotBlockTheSwap(_ pair: (String, String)) throws {
  let result = try resolve(pair.0)
  #expect(result.baseline == pair.1)
  #expect(result.replacements == 1)
}

@Test(arguments: [
  ("Use the stylesheet a b c d e f g h i j k Flex app.",
   "Use the stylesheet a b c d e f g h i j k Flex app."),
  ("Use the stylesheet a b c d e f g h i j k l Flex app.",
   "Use the stylesheet a b c d e f g h i j k l Fleck app."),
])
func stylesheetEvidenceOnlyReachesTwelveTokens(_ pair: (String, String)) throws {
  let result = try resolve(pair.0)
  #expect(result.baseline == pair.1)
}

@Test(arguments: [
  ("We moved the docs for Kubernetis users beside the stylesheet.", ["Kubernetes"],
   "We moved the docs for Kubernetes users beside the stylesheet."),
  ("Open Helios and check the flexbox app.", ["Heliox"],
   "Open Heliox and check the flexbox app."),
])
func stylesheetEvidenceOnlyGuardsTheFlexSpelling(_ example: (String, [String], String)) throws {
  let result = try resolve(example.0, example.1)
  #expect(result.baseline == example.2)
  #expect(result.replacements == 1)
}

@Test(arguments: [
  "Add the class flex to the stylesheet layout.",
  "Open `flex` in the stylesheet window.",
  "Use <div class=\"flex\"> with the stylesheet above.",
])
func stylesheetEvidenceLeavesCodeAndMarkupAlone(_ text: String) throws {
  let result = try resolve(text)
  #expect(result.baseline == text)
  #expect(result.replacements == 0)
}

@Test func stylesheetGuardKeepsTheTitleProtection() throws {
  let raw = "We installed the Flex app on the test phone to check the style sheet."
  let result = try resolve(raw, titles: ["Flex Notes"])
  #expect(result.baseline == raw)
  #expect(result.replacements == 0)
  #expect(!result.protectedForms.isEmpty)
}

@Test func guardedStylesheetFlexIsNotRecordedAsASwap() throws {
  let raw = "We installed the Flex app on the test phone to check the style sheet."
  let result = try resolve(raw)
  #expect(result.vocabularySwaps.isEmpty)
  #expect(VocabularySwap.spokenText(of: result.baseline, swaps: []) == raw)
}
