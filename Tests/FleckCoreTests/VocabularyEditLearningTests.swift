import Foundation
import Testing
@testable import FleckCore

private let lead = "Earlier notes stay here.\n"

private func detect(
  _ dictated: String, _ edited: String, terms: [String] = [],
  isKnownWord: @escaping @Sendable (String) -> Bool
) -> [VocabularyEditDetector.Candidate] {
  VocabularyEditDetector.candidates(
    baseline: lead + dictated, dictated: [NSRange(location: lead.utf16.count, length: dictated.utf16.count)],
    edited: lead + edited,
    entries: terms.map { PersonalDictionaryEntry(preferredForm: $0, aliases: []) },
    isKnownWord: isKnownWord
  )
}

private let nameFixes: [(String, String, String, Bool)] = [
  ("Open {} before the meeting.", "Versal", "Vercel", false),
  ("We moved the site to {} yesterday.", "Superbase", "Supabase", false),
  ("Ask {} to check the draft.", "Annalise", "Anneliese", false),
  ("Ask {} to check the draft.", "Chiobon", "Siobhan", false),
  ("The {} cluster needs more nodes.", "Cuber Neats", "Kubernetes", false),
  ("I talked to {} about pricing.", "Shivan", "Siobhan", false),
  ("Deploy it with {} tonight.", "Ansable", "Ansible", false),
  ("The dashboard in {} is red.", "Gravana", "Grafana", false),
  ("Send the notes to {} today.", "Priyanca", "Priyanka", false),
  ("We met {} at lunch.", "Tobias Ren", "Tobias Wren", false),
  ("The {} contract is signed.", "Northgait", "Northgate", false),
  ("Please email {} the file.", "Wojchek", "Wojciech", false),
  ("I put it in {} already.", "Terra Vista", "TerraVista", false),
  ("Sync {} after the build.", "Nova Sync", "NovaSync", false),
  ("Our {} trial ends soon.", "Pixel Forge", "PixelForge", false),
  ("Check {} for the logs.", "Prometheous", "Prometheus", false),
  ("I will call {} on Friday.", "Xiamara", "Xiomara", false),
  ("The invoice from {} arrived.", "Caspien", "Caspian", false),
  ("Book a room with {} for noon.", "Elodi", "Elodie", false),
  ("Review the {} proposal.", "Bhatacharya", "Bhattacharya", false),
  ("The {} team ships Monday.", "Halsion", "Halcyon", false),
  ("Add {} to the invite.", "Devraj Menan", "Devraj Menon", false),
  ("Open the {} app and sign in.", "flag", "Fleck", false),
  ("The {} release is ready.", "flex", "Fleck", true),
  ("Restart {} before the deploy.", "cooper nettys", "Kubernetes", true),
  ("Ask {} about the draft.", "shivon", "Siobhan", true),
  ("We talked about {} this morning.", "flake", "Fleck", true),
  ("Move the card to {} please.", "github", "GitHub", false),
  ("The bug is in {} again.", "test flight", "TestFlight", false),
  ("Tell {} the demo moved.", "Marin", "Maren", false),
  ("I shared it with {} this morning.", "Harlow Greene", "Harlow Green", false),
  ("Plan the {} launch next week.", "lantern ops", "Lantern Ops", false),
  ("Our {} account is locked.", "quill base", "QuillBase", false),
  ("Ping {} when it lands.", "Oshin", "Oisin", false),
  ("The note about {} is in the inbox.", "Quendle", "Quendale", false),
  ("We are testing {} this sprint.", "Code Atlas", "CodeAtlas", false),
]

private let otherEdits: [(String, String)] = [
  ("Please note the big for the project.", "Please note the large for the project."),
  ("Please note the meeting for the project.", "Please note the standup for the project."),
  ("Please note the quickly for the project.", "Please note the soon for the project."),
  ("Please note the send for the project.", "Please note the share for the project."),
  ("Please note the help for the project.", "Please note the assist for the project."),
  ("Please note the buy for the project.", "Please note the order for the project."),
  ("Please note the fix for the project.", "Please note the repair for the project."),
  ("Please note the start for the project.", "Please note the begin for the project."),
  ("Please note the maybe for the project.", "Please note the perhaps for the project."),
  ("Please note the issue for the project.", "Please note the problem for the project."),
  ("Please note the idea for the project.", "Please note the plan for the project."),
  ("Please note the report for the project.", "Please note the summary for the project."),
  ("Please note the draft for the project.", "Please note the outline for the project."),
  ("Please note the call for the project.", "Please note the chat for the project."),
  ("Please note the team for the project.", "Please note the group for the project."),
  ("Please note the review for the project.", "Please note the check for the project."),
  ("Please note the later for the project.", "Please note the tonight for the project."),
  ("Please note the phone for the project.", "Please note the tablet for the project."),
  ("Please note the client for the project.", "Please note the customer for the project."),
  ("Please note the budget for the project.", "Please note the estimate for the project."),
  ("We will ship on Monday morning.", "We will ship on Tuesday morning."),
  ("We will ship on Monday morning.", "We will ship on Sunday morning."),
  ("We will ship on June morning.", "We will ship on July morning."),
  ("We will ship on Tuesday morning.", "We will ship on Thursday morning."),
  ("I will ask Bob about it.", "I will ask Alice about it."),
  ("I will ask John about it.", "I will ask Sam about it."),
  ("I will ask Sarah about it.", "I will ask Kevin about it."),
  ("I will ask Paris about it.", "I will ask London about it."),
  ("I will ask Google about it.", "I will ask Apple about it."),
  ("I will ask Slack about it.", "I will ask Teams about it."),
  ("I will ask Mark about it.", "I will ask Priya about it."),
  ("I will ask Chris about it.", "I will ask Jordan about it."),
  ("I think their going to work.", "I think there going to work."),
  ("I think its going to work.", "I think it's going to work."),
  ("I think then going to work.", "I think than going to work."),
  ("I think affect going to work.", "I think effect going to work."),
  ("I think your going to work.", "I think you're going to work."),
  ("I think to going to work.", "I think too going to work."),
  ("I think lose going to work.", "I think loose going to work."),
  ("I think weather going to work.", "I think whether going to work."),
  ("We need the report today.", "We need the Q3 report today."),
  ("We need the final report today.", "We need the report today."),
  ("We need the report today.", "We need the report today!"),
  ("We need the report today.", "We need the **report** today."),
  ("We need the report today.", "- We need the report today."),
  ("We need the report today.", "We need the Report today."),
  ("we need the report today.", "We need the report today."),
  ("We have 15 seats left.", "We have 50 seats left."),
  ("We need the report today.", "Can someone finish the numbers before Friday?"),
  ("The plan looks good to me.", "Honestly I would rewrite this whole plan."),
  ("Read the guide before lunch.", "Read the [guide](https://example.com) before lunch."),
  ("We need the report today.", ""),
  ("I went to the store.", "I drove to the store."),
  ("The app is slow on launch.", "The App is slow on launch."),
  ("Check the logs for errors.", "Check the server for errors."),
  ("Email the list to everyone.", "Email the List to everyone."),
  ("The server is down again.", "The Server is down again."),
  ("Please review the changes.", "Please review the Changelog."),
  ("We can meet in the office.", "We can meet at the Office."),
  ("Put it on the roadmap.", "Put it on the Roadmap."),
  ("I like the new design.", "I love the new design."),
  ("The results were great.", "The results were good."),
  ("Ask them about the price.", "Ask him about the price."),
  ("Write up the notes.", "Write up the minutes."),
]

@Test func editDetectorReportsItsPrecisionOnTheSyntheticSet() {
  let known = VocabularyEditLearner.systemWordList()
  var right = [0, 0]
  var total = [0, 0]
  var wrong: [String] = []
  var missed: [String] = []
  var weak = 0
  for (index, fix) in nameFixes.enumerated() {
    let (sentence, heard, meant, existing) = fix
    let found = detect(
      sentence.replacingOccurrences(of: "{}", with: heard),
      sentence.replacingOccurrences(of: "{}", with: meant),
      terms: existing ? [meant] : [], isKnownWord: known
    )
    total[index % 2] += 1
    if found.count == 1, found[0].heard == heard, found[0].meant == meant {
      right[index % 2] += 1
      if found[0].strength == .weak { weak += 1 }
    } else {
      if !found.isEmpty { wrong.append("\(heard)->\(meant)") }
      missed.append("\(heard)->\(meant)")
    }
  }
  var strongNoise = [0, 0]
  var weakNoise = [0, 0]
  for (index, edit) in otherEdits.enumerated() {
    let found = detect(edit.0, edit.1, isKnownWord: known)
    for candidate in found {
      if candidate.strength == .strong { strongNoise[index % 2] += 1 } else { weakNoise[index % 2] += 1 }
      wrong.append("\(candidate.strength): \(candidate.heard)->\(candidate.meant)")
    }
  }
  print("name fixes even/odd \(right[0])/\(total[0]) \(right[1])/\(total[1]), weak \(weak)")
  print("other edits \(otherEdits.count): strong \(strongNoise), weak \(weakNoise)")
  print("missed \(missed)")
  print("wrong \(wrong)")
  #expect(strongNoise == [0, 0])
}

private let heldOutNameFixes: [(String, String, String, Bool)] = [
  ("Forward the minutes to {} tonight.", "Katelin", "Caitlyn", false),
  ("The {} importer is broken.", "Air table", "Airtable", false),
  ("I had coffee with {} today.", "Rajesh Kumer", "Rajesh Kumar", false),
  ("Put the files on {} please.", "Drop Box", "Dropbox", false),
  ("Ask {} for the numbers.", "Mikayla", "Michaela", false),
  ("We are moving to {} next month.", "Cloud Flare", "Cloudflare", false),
  ("The {} dashboard is slow.", "Data Dog", "Datadog", false),
  ("Tell {} I will be late.", "Niam", "Niamh", false),
  ("Book {} for the workshop.", "Ragnild", "Ragnhild", false),
  ("The design is in {} now.", "figma", "Figma", true),
  ("Please restart {} on the host.", "engine x", "Nginx", true),
  ("Our {} plan renews soon.", "Versel", "Vercel", false),
  ("Lunch with {} and the team.", "Kofi Mensa", "Kofi Mensah", false),
  ("Open a ticket in {} today.", "Linnear", "Linear", false),
  ("The note from {} is useful.", "Yevgenya", "Yevgenia", false),
  ("Deploy {} to staging first.", "Grid Pulse", "GridPulse", false),
]

private let heldOutOtherEdits: [(String, String)] = [
  ("Please send the file today.", "Please share the document today."),
  ("The meeting went well.", "The session went well."),
  ("Call the vendor on Monday.", "Email the vendor on Friday."),
  ("I like the blue one.", "I like the green one."),
  ("We should ship it now.", "We should ship it soon."),
  ("Tell Maria the price.", "Tell David the price."),
  ("The app crashed twice.", "The App crashed twice."),
  ("Update the website copy.", "Update the Website copy."),
  ("Review the changes tonight.", "Review the Roadmap tonight."),
  ("It is there own fault.", "It is their own fault."),
  ("Add milk to the list.", "Add oat milk to the list."),
  ("We met in the lobby.", "We met in the lounge."),
  ("Ping me about the invoice.", "Ping me about the Invoice."),
  ("The test passed again.", "The tests passed again."),
  ("Move the call to three.", "Move the call to four."),
  ("This is very important.", "This is really important."),
  ("Fix the login screen.", "Fix the sign in screen."),
  ("Send it to the finance team.", "Send it to the Finance Team."),
  ("Grab the laptop from Sam.", "Grab the charger from Sam."),
  ("The demo is on Zoom.", "The demo is on Teams."),
  ("We need more storage.", "We need more memory."),
  ("Check the inbox later.", "Check the Inbox later."),
  ("Write the blog post.", "Write the newsletter."),
  ("Ask the intern to help.", "Ask the Internet to help."),
]

@Test func editDetectorReportsItsPrecisionOnTheHeldOutSet() {
  let known = VocabularyEditLearner.systemWordList()
  var strong = 0
  var weak = 0
  var missed: [String] = []
  var wrong: [String] = []
  for (sentence, heard, meant, existing) in heldOutNameFixes {
    let found = detect(
      sentence.replacingOccurrences(of: "{}", with: heard),
      sentence.replacingOccurrences(of: "{}", with: meant),
      terms: existing ? [meant] : [], isKnownWord: known
    )
    if found.count == 1, found[0].heard == heard, found[0].meant == meant {
      if found[0].strength == .strong { strong += 1 } else { weak += 1 }
    } else {
      missed.append("\(heard)->\(meant)")
      wrong += found.map { "\($0.heard)->\($0.meant)" }
    }
  }
  var noise: [String] = []
  for edit in heldOutOtherEdits {
    noise += detect(edit.0, edit.1, isKnownWord: known).map {
      "\($0.strength): \($0.heard)->\($0.meant)"
    }
  }
  print("held-out name fixes strong \(strong) weak \(weak) of \(heldOutNameFixes.count), missed \(missed), wrong \(wrong)")
  print("held-out other edits \(heldOutOtherEdits.count): suggested \(noise)")
}

private func learner(_ store: PersonalDictionaryStore) -> VocabularyEditLearner {
  VocabularyEditLearner(store: store) {
    ["ask", "to", "check", "flag", "flags", "the", "open", "app", "fleck", "please"].contains($0.lowercased())
  }
}

private func temporaryRoot() -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
}

@Test func editLearnerAppliesNothingUntilAcceptedAndUndoRemovesOnlyWhatItAdded() async throws {
  let root = temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let learner = learner(store)
  let note = UUID()
  let body = "Ask Shivon to check."
  await learner.watch(captureID: UUID(), noteID: note, body: body, dictated: [NSRange(location: 0, length: body.utf16.count)])
  let found = await learner.suggestions(noteID: note, body: "Ask Siobhan to check.")
  #expect(found.map(\.heard) == ["Shivon"])
  #expect(found.map(\.meant) == ["Siobhan"])
  #expect(found.first?.range == NSRange(location: 4, length: 7))
  #expect(try await store.snapshot().entries.isEmpty)

  let acceptance = try await learner.accept(try #require(found.first))
  #expect(acceptance.createdEntry)
  let compiled = try await store.snapshotForCapture().compiled
  #expect(PersonalDictionaryResolver.resolve("Call Shivon.", compiled: compiled).baseline == "Call Siobhan.")
  #expect(await learner.suggestions(noteID: note, body: "Ask Siobhan to check.").isEmpty)

  try await learner.undo(acceptance)
  #expect(try await store.snapshot().entries.isEmpty)
}

@Test func editLearnerRemembersDismissalsAcrossLaunches() async throws {
  let root = temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let note = UUID()
  let body = "Ask Shivon to check."
  let range = [NSRange(location: 0, length: body.utf16.count)]
  let first = learner(store)
  await first.watch(captureID: UUID(), noteID: note, body: body, dictated: range)
  let found = await first.suggestions(noteID: note, body: "Ask Siobhan to check.")
  await first.dismiss(try #require(found.first))

  let second = learner(store)
  await second.watch(captureID: UUID(), noteID: note, body: body, dictated: range)
  #expect(await second.suggestions(noteID: note, body: "Ask Siobhan to check.").isEmpty)
  await second.clearDismissed()
  #expect(await second.suggestions(noteID: note, body: "Ask Siobhan to check.").count == 1)
}

@Test func editLearnerHoldsAnOrdinaryWordPairUntilASecondDictation() async throws {
  let root = temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let learner = learner(PersonalDictionaryStore(rootURL: root))
  let note = UUID()
  let body = "Open the flag app."
  let range = [NSRange(location: 0, length: body.utf16.count)]
  await learner.watch(captureID: UUID(), noteID: note, body: body, dictated: range)
  #expect(await learner.suggestions(noteID: note, body: "Open the Fleck app.").isEmpty)
  #expect(await learner.suggestions(noteID: note, body: "Open the Fleck app.").isEmpty)
  await learner.watch(captureID: UUID(), noteID: note, body: body, dictated: range)
  #expect(await learner.suggestions(noteID: note, body: "Open the Fleck app.").map(\.meant) == ["Fleck"])
}

@Test func editLearnerDropsANoteChangedBySomethingElse() async throws {
  let root = temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let learner = learner(PersonalDictionaryStore(rootURL: root))
  let note = UUID()
  let body = "Ask Shivon to check."
  await learner.watch(captureID: UUID(), noteID: note, body: body, dictated: [NSRange(location: 0, length: body.utf16.count)])
  await learner.drop(noteID: note)
  #expect(await learner.suggestions(noteID: note, body: "Ask Siobhan to check.").isEmpty)
}

@Test(arguments: [
  ("This is not ready.", "This is NOT ready."),
  ("Close TASK-644 today.", "Close TASK-645 today."),
  ("We asked GPT-4 first.", "We asked GPT-5 first."),
  ("Update the SDKs tonight.", "Update the SDK's tonight."),
  ("Open Versal today.", "Open Vercel's today."),
])
func editDetectorIgnoresEmphasisNumbersAndPunctuation(_ edit: (String, String)) {
  let known = VocabularyEditLearner.systemWordList()
  #expect(detect(edit.0, edit.1, isKnownWord: known).isEmpty)
}

@Test func editDetectorTeachesAPossessiveNameWithoutItsSuffix() {
  let found = detect(
    "Read Shivon's note.", "Read Siobhan's note.",
    isKnownWord: { ["read", "note"].contains($0.lowercased()) }
  )
  #expect(found.map(\.heard) == ["Shivon"])
  #expect(found.map(\.meant) == ["Siobhan"])
}

@Test func editDetectorGivesUpOnALargePasteOrDisabledTerm() {
  let known: @Sendable (String) -> Bool = { ["ask", "to", "check", "word"].contains($0.lowercased()) }
  let pasted = String(repeating: "word ", count: 2_000)
  #expect(detect("Ask Shivon to check.", "Ask Siobhan to check. " + pasted, isKnownWord: known).isEmpty)
  let body = "Ask Shivon to check."
  #expect(VocabularyEditDetector.candidates(
    baseline: body, dictated: [NSRange(location: 0, length: body.utf16.count)],
    edited: "Ask Siobhan to check.",
    entries: [PersonalDictionaryEntry(preferredForm: "Siobhan", aliases: [], isEnabled: false)],
    isKnownWord: known
  ).isEmpty)
}

@Test(arguments: [("Kevin", "Kevyn", false), ("test-flight", "TestFlight", true), ("flag", "Fleck", true)])
func editDetectorMarksAWordOrdinaryExactlyWhenTheCueRuleApplies(_ edit: (String, String, Bool)) throws {
  let found = VocabularyEditDetector.candidates(
    baseline: "Ask \(edit.0) today.", dictated: [NSRange(location: 0, length: "Ask \(edit.0) today.".utf16.count)],
    edited: "Ask \(edit.1) today.", entries: [], isKnownWord: VocabularyEditLearner.systemWordList()
  )
  if let candidate = found.first { #expect(candidate.heardIsOrdinaryWord == edit.2) }
  #expect(
    CompiledPersonalDictionary.isOrdinary(
      PersonalDictionaryText.normalized(edit.0), isOrdinaryWord: OrdinaryWords.system
    ) == edit.2
  )
}

@Test func editLearnerKeepsTheCueRuleForAnAcceptedOrdinaryWord() async throws {
  let root = temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let learner = learner(store)
  let suggestion = VocabularyEditSuggestion(
    heard: "Flag", meant: "Fleck", noteID: UUID(), captureID: UUID(),
    range: NSRange(location: 0, length: 5), heardIsOrdinaryWord: true, existingEntryID: nil
  )
  let acceptance = try await learner.accept(suggestion)
  for sentence in [
    "Send the notes to flag.", "Put the flag up for the national holiday", "Turn on the feature flag",
  ] {
    let compiled = try await store.snapshotForCapture().compiled
    #expect(
      PersonalDictionaryResolver.resolve(sentence, compiled: compiled, noteTitles: []).baseline
        == sentence)
  }
  let compiled = try await store.snapshotForCapture().compiled
  #expect(
    PersonalDictionaryResolver.resolve("Open flag with --debug.", compiled: compiled, noteTitles: [])
      .baseline == "Open Fleck with --debug.")
  _ = try await store.exportCanonicalTransfer(exportedAt: Date())
  try await learner.undo(acceptance)
  #expect(try await store.snapshot().entries.isEmpty)
}

@Test func editLearnerUndoKeepsACorrectionTheEntryAlreadyHad() async throws {
  let root = temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  try await store.upsert(PersonalDictionaryEntry(preferredForm: "Siobhan", aliases: ["Shivon"]))
  let learner = learner(store)
  let suggestion = VocabularyEditSuggestion(
    heard: "Shivon", meant: "Siobhan", noteID: UUID(), captureID: UUID(),
    range: NSRange(location: 0, length: 7), heardIsOrdinaryWord: false, existingEntryID: nil
  )
  let acceptance = try await learner.accept(suggestion)
  #expect(!acceptance.addedAlias)
  try await learner.undo(acceptance)
  #expect(try await store.snapshot().entries.map(\.aliases) == [["Shivon"]])
}

@Test func editDetectorIgnoresTextOutsideTheDictationAndCollidingTerms() {
  let known: @Sendable (String) -> Bool = { ["ask", "to", "check"].contains($0.lowercased()) }
  #expect(VocabularyEditDetector.candidates(
    baseline: "Chiobon wrote this.\nAsk to check.",
    dictated: [NSRange(location: 20, length: 13)],
    edited: "Siobhan wrote this.\nAsk to check.", entries: [], isKnownWord: known
  ).isEmpty)
  #expect(detect("Ask Shivan to check.", "Ask Siobhan to check.", terms: ["Shivan"], isKnownWord: known).isEmpty)
}

@Test func editLearnerKeepsTheCueRuleForACaseOnlyFixOfAnOrdinaryWord() async throws {
  let root = temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  try await store.upsert(PersonalDictionaryEntry(preferredForm: "Fleck", aliases: []))
  let learner = learner(store)
  let note = UUID()
  let body = "Open fleck please."
  await learner.watch(
    captureID: UUID(), noteID: note, body: body,
    dictated: [NSRange(location: 0, length: body.utf16.count)])
  let found = await learner.suggestions(noteID: note, body: "Open Fleck please.")
  let suggestion = try #require(found.first)
  #expect(suggestion.heardIsOrdinaryWord)
  let acceptance = try await learner.accept(suggestion)
  func written() async throws -> String {
    PersonalDictionaryResolver.resolve(
      "Open fleck please.", compiled: try await store.snapshotForCapture().compiled, noteTitles: []
    ).baseline
  }
  #expect(try await written() == "Open fleck please.")
  let compiled = try await store.snapshotForCapture().compiled
  #expect(
    PersonalDictionaryResolver.resolve("Open fleck with --debug.", compiled: compiled, noteTitles: [])
      .baseline == "Open Fleck with --debug.")
  try await learner.undo(acceptance)
  #expect(try await store.snapshot().entries.map(\.preferredForm) == ["Fleck"])
}

@Test func editLearnerCountsDismissalsAndRecordsLearnedSpellings() async throws {
  let root = temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let learner = learner(PersonalDictionaryStore(rootURL: root))
  let suggestion = VocabularyEditSuggestion(
    heard: "Shivon", meant: "Siobhan", noteID: UUID(), captureID: UUID(),
    range: NSRange(location: 0, length: 7), heardIsOrdinaryWord: false, existingEntryID: nil
  )
  let acceptance = try await learner.accept(suggestion)
  #expect(await learner.learnedSpellings() == [.init(entryID: acceptance.entryID, alias: "Shivon")])
  try await learner.undo(acceptance)
  #expect(await learner.learnedSpellings().isEmpty)
  await learner.dismiss(suggestion)
  #expect(await learner.dismissedCount() == 1)
  await learner.clearDismissed()
  #expect(await learner.dismissedCount() == 0)
}
