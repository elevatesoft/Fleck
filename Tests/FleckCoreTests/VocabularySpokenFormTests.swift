import Foundation
import Testing

@testable import FleckCore

private func resolveSpoken(
  _ raw: String, _ terms: [String], titles: [String] = []
) throws -> PersonalDictionaryResolution {
  let snapshot = PersonalDictionarySnapshotV2(
    revision: 1, entries: terms.map { PersonalDictionaryEntry(preferredForm: $0) }
  )
  let compiled = try CompiledPersonalDictionary.compile(snapshot)
  return PersonalDictionaryResolver.resolve(raw, compiled: compiled, noteTitles: titles)
}

@Test(arguments: [
  ("The Orchard IQ dashboard is ready.", "OrchardIQ", "The OrchardIQ dashboard is ready."),
  ("Move the files to iOS Bridge now.", "iOSBridge", "Move the files to iOSBridge now."),
  ("We invited GreenfieldDB yesterday.", "GreenFieldDB", "We invited GreenFieldDB yesterday."),
  ("Please open the Aurora 8 app.", "Aurora-8", "Please open the Aurora-8 app."),
  ("We moved the staging site to Metric dot IO.", "Metric.io", "We moved the staging site to Metric.io."),
])
func spokenNamesRetainThePreferredCaseAndSeparators(_ sample: (String, String, String)) throws {
  let (raw, term, expected) = sample
  let result = try resolveSpoken(raw, [term])
  #expect(result.baseline == expected)
  #expect(result.protectedForms.contains(term))
  #expect(result.replacements == 1)
  #expect(VocabularySwap.spokenText(of: result.baseline, swaps: result.vocabularySwaps) == raw)
}

@Test(arguments: [
  ("We reviewed the Orchard IQ dashboard.", ["OrchardIQ", "Orchard IQ"], []),
  ("We reviewed the Orchard IQ dashboard.", ["OrchardIQ", "IQ Dashboard"], []),
  ("We reviewed the Orchard IQ dashboard.", ["OrchardIQ"], ["Orchard IQ"]),
  ("Open `Orchard IQ` for details.", ["OrchardIQ"], []),
  ("Go to /tmp/Orchard IQ/output.", ["OrchardIQ"], []),
  ("Check Orchard IQ's logo.", ["OrchardIQ"], []),
  ("Check the Orchard. IQ scores are next.", ["OrchardIQ"], []),
  ("I need space to type good notes today.", ["GoodNotes"], []),
  ("We crossed the blue ridge on foot.", ["BlueRidge"], []),
  ("I will check the metric dot in this chart.", ["Metric.io"], []),
  ("The Aurora 89 app is obsolete.", ["Aurora-8"], []),
])
func spokenNamesRespectBoundariesAndOtherClaims(_ sample: (String, [String], [String])) throws {
  let result = try resolveSpoken(sample.0, sample.1, titles: sample.2)
  #expect(result.baseline == sample.0)
  #expect(result.replacements == 0)
  #expect(result.vocabularySwaps.isEmpty)
}

@Test(arguments: [
  ("Book two nights at Braydon Terrace.", "Brayden Terrace", "Book two nights at Brayden Terrace."),
  ("Renshaw Crossing closes tomorrow.", "Wrenshaw Crossing", "Wrenshaw Crossing closes tomorrow."),
  ("Misty Brook Partners sent a quote.", "Mistybrook Partners", "Mistybrook Partners sent a quote."),
  ("Can we use Clear Stone AI there?", "ClearstoneAI", "Can we use ClearstoneAI there?"),
  ("Stoneworks requested a quote.", "StoneWorks", "StoneWorks requested a quote."),
])
func namesSurviveSpeechWordBoundariesWithoutProductCues(_ sample: (String, String, String)) throws {
  let result = try resolveSpoken(sample.0, [sample.1])
  #expect(result.baseline == sample.2)
  #expect(result.protectedForms == [sample.1])
  #expect(VocabularySwap.spokenText(of: result.baseline, swaps: result.vocabularySwaps) == sample.0)
}

@Test func distinctRegisteredNamesCanSupportAnUncasedCompound() throws {
  let raw = "I compared Cedar Loft and signal dock today."
  let result = try resolveSpoken(raw, ["Cedar Loft", "SignalDock"])
  #expect(result.baseline == "I compared Cedar Loft and SignalDock today.")
  #expect(result.protectedForms == ["Cedar Loft", "SignalDock"])
  #expect(VocabularySwap.spokenText(of: result.baseline, swaps: result.vocabularySwaps) == raw)
}

@Test(arguments: [
  ("The Chapel Bell rang again.", ["ChapelBell"]),
  ("The chapel bell rang twice.", ["ChapelBell"]),
  ("The copper vein runs through the mountain.", ["CopperVane"]),
  ("I compared Cedar Loft with the draft.", ["Cedar Loft", "DraftBook"]),
  ("We walked down Braydon Terrace.", ["Brayden Terrace", "Braydon Terrace"]),
  ("Take the train to Branden Terrace.", ["Brandon Terrace", "Brandin Terrace"]),
  ("We reviewed the vendor purchase orders.", ["VendorPortal"]),
  ("Jewel Light Labs is next.", ["JewelLight", "Light Labs"]),
])
func nameRecoveryDoesNotInventAProductOrOverrideAnotherName(_ sample: (String, [String])) throws {
  let result = try resolveSpoken(sample.0, sample.1)
  #expect(result.baseline == sample.0)
  #expect(result.vocabularySwaps.isEmpty)
}

@Test(arguments: [
  ("Meet them at Ardent Point on Friday.", ["Ardent Point"]),
  ("Monterey Lea called earlier.", ["Monterey Lea"]),
  ("We reached Monterey.", ["Monterey Lea"]),
  ("I met Sable Harber yesterday.", ["Sable Harbor"]),
  ("Tell Amber Kitt the update is ready.", ["Amber Kite"]),
  ("Meet Cedar Loft near the iron fence.", ["Cedar Loft", "IronFen"]),
  ("Please open AI tools beside Cedar Loft.", ["OpenAI", "Cedar Loft"]),
  ("Look at Cedar Loft. I visited signal dock.", ["Cedar Loft", "SignalDock"]),
  ("We crossed the blue ridge near Cedar Loft.", ["BlueRidge", "Cedar Loft"]),
  ("Talk to Adam Drift about billing.", ["Adam Drift", "Adam Drifts"]),
  ("We should go to Cedar Loft.", ["Cedar Lofts", "Cedar Loft"]),
  ("We met an Arbor Lane representative.", ["Arbor Lane", "Ann Arbor Lane"]),
])
func recoveredNamesNeverConsumeContextOrCompleteFragments(_ sample: (String, [String])) throws {
  let result = try resolveSpoken(sample.0, sample.1)
  #expect(result.baseline == sample.0)
  #expect(result.vocabularySwaps.isEmpty)
}

@Test func adjacentPrepositionIsNotPartOfAName() throws {
  let raw = "The trip to Ravenshaw Park was short."
  let result = try resolveSpoken(raw, ["Ravenshow Park"])
  #expect(result.baseline == "The trip to Ravenshow Park was short.")
  #expect(result.vocabularySwaps.map(\.spoken) == ["Ravenshaw Park"])
}

@Test(arguments: [
  ("We are planning the Orchard Lane launch.", "OrchardLane", "We are planning the OrchardLane launch."),
  ("Inspect the i-viewer demo on Tuesday.", "iViewer", "Inspect the iViewer demo on Tuesday."),
  ("The IOS relay team is ready.", "iOSRelay", "The iOSRelay team is ready."),
  ("The Atlas Wave migration starts tomorrow.", "AtlasWave", "The AtlasWave migration starts tomorrow."),
])
func productNamesWithSpokenInitialsAndAppCues(_ sample: (String, String, String)) throws {
  let result = try resolveSpoken(sample.0, [sample.1])
  #expect(result.baseline == sample.2)
  #expect(result.protectedForms == [sample.1])
  #expect(VocabularySwap.spokenText(of: result.baseline, swaps: result.vocabularySwaps) == sample.0)
}

@Test(arguments: [
  ("Open Flex Studio now.", ["Flex Studio"]),
  ("The e-mail arrived today.", ["eMail"]),
  ("We used an i-viewer for the prints.", ["iViewer"]),
  ("The tool is /opt/i-viewer demo.", ["iViewer"]),
  ("Install `i-viewer` for the demo.", ["iViewer"]),
  ("The i-viewer-demo build completed.", ["iViewer"]),
  ("Open the Orchard-Lane app.", ["OrchardLane"]),
  ("Cedar Loft will visit. The Braydon Terrace board will meet.", ["Cedar Loft", "Brayden Terrace"]),
])
func intactTermsAndHyphenatedTextRemainSafe(_ sample: (String, [String])) throws {
  let result = try resolveSpoken(sample.0, sample.1)
  #expect(result.baseline == sample.0)
  #expect(result.vocabularySwaps.isEmpty)
}

@Test func dotsInsideANameAreNotSentenceBreaks() throws {
  let raw = "Cedar Loft sent the acme.org files to the Braydon Terrace board."
  let result = try resolveSpoken(raw, ["Cedar Loft", "Brayden Terrace"])
  #expect(result.baseline == "Cedar Loft sent the acme.org files to the Brayden Terrace board.")
}

@Test(arguments: [
  ("We drove to Monterey Bay.", ["Monterey Lea"]),
  ("We stopped at Bradley Terrace.", ["Brayden Terrace"]),
  ("Cedar Loft has a meeting at Monterey Bay.", ["Monterey Lea", "Cedar Loft"]),
  ("We stayed at Silver Oak.", ["Silver Elm"]),
  ("Sunrise is early today.", ["SunRise"]),
  ("Notebook paper was on sale.", ["NoteBook"]),
  ("I was tired. Keynote starts tomorrow.", ["KeyNote"]),
  ("I ordered a Notebook for the trip.", ["NoteBook"]),
  ("The department issued a warning. Sunrise was quite late.", ["SunRise"]),
])
func unrelatedNameComponentsAndOrdinaryCompoundsAreNotRewritten(_ sample: (String, [String])) throws {
  let result = try resolveSpoken(sample.0, sample.1)
  #expect(result.baseline == sample.0)
  #expect(result.vocabularySwaps.isEmpty)
}
