import Foundation
import Testing

@Test(arguments: [
  ("Flex features are ready.", "Fleck features are ready."),
  ("I tried fLeX yesterday.", "I tried Fleck yesterday."),
  ("For Flec, save this.", "For Fleck, save this."),
  ("The flag is ready.", "The Fleck is ready."),
  ("“FLAG”, Flec; (flex)!", "“Fleck”, Fleck; (Fleck)!"),
  ("Flex’s menu and FLAG's color.", "Fleck’s menu and Fleck's color."),
  ("Flexbox, flagpole, reflex.", "Flexbox, flagpole, reflex."),
  ("Flex", "Fleck"),
  ("Flex's", "Fleck's"),
  ("Flex’s", "Fleck’s"),
  ("Flex,", "Fleck,"),
  ("Flex.", "Fleck."),
  ("(Flex)", "(Fleck)"),
  ("“Flex”", "“Fleck”"),
  ("Flex. Then", "Fleck. Then"),
  ("flex.com", "flex.com"),
  ("me@flex.com", "me@flex.com"),
  ("/usr/flex/bin", "/usr/flex/bin"),
  ("--flex", "--flex"),
  ("flex_grow", "flex_grow"),
  ("flex-box", "flex-box"),
  ("flex’s.com", "flex’s.com"),
  ("flex’self", "flex’self"),
])
func resolverAlwaysAppliesTypedWholeWords(input: String, expected: String) throws {
  let entry = PersonalDictionaryEntry(preferredForm: "Fleck", aliases: ["Flex", "Flec", "Flag"])
  let compiled = try CompiledPersonalDictionary.compile(
    .init(revision: 1, entries: [entry]),
    isOrdinaryWord: { ["flex", "flag"].contains($0.lowercased()) }
  )
  for decision: VocabularyAudioDecision? in [nil, .init(terms: ["Fleck"], heard: input)] {
    let resolution = PersonalDictionaryResolver.resolve(
      input, compiled: compiled, noteTitles: [], audioDecision: decision,
      editLearning: VocabularyEditLearningState()
    )
    #expect(resolution.baseline == expected)
    #expect(resolution.vocabularySwaps.isEmpty)
    if input != expected {
      #expect(!PersonalDictionaryResolver.cleanupPreserves(resolution.protectedForms, in: input))
    }
  }
}

@Test func resolverDoesNotForceASuggestedOrdinaryWordWithoutAliases() throws {
  let compiled = try CompiledPersonalDictionary.compile(
    .init(revision: 1, entries: [.init(preferredForm: "Apple", origin: .suggested)]),
    isOrdinaryWord: { $0.lowercased() == "apple" }
  )
  let heard = "I ate an apple."
  let prior = PersonalDictionaryResolver.resolve(heard, compiled: compiled, noteTitles: [])
  let current = PersonalDictionaryResolver.resolve(
    heard, compiled: compiled, noteTitles: [], editLearning: .init()
  )
  #expect(current == prior)
  #expect(current.baseline == heard)
}

@Test(arguments: [
  ("Linear", "use linear for the project timeline", "use Linear for the project timeline"),
  ("TestFlight", "send it to test flight.", "send it to TestFlight."),
  ("PostHog", "post hog caught it.", "PostHog caught it."),
  ("QuickBooks", "check Quick books.", "check QuickBooks."),
  ("HubSpot", "open hub-spot.", "open HubSpot."),
  ("WhatsApp", "try whats app.", "try WhatsApp."),
  ("TestFlight", "test  flight and test--flight.", "test  flight and test--flight."),
  ("TestFlight", "latest flight; test flights.", "latest flight; test flights."),
  ("TestFlight", #"`test flight`, "test flight", /tmp/test-flight.csv"#,
   #"`test flight`, "test flight", /tmp/test-flight.csv"#),
])
func resolverAppliesTypedPreferredSpelling(_ preferred: String, _ heard: String, _ expected: String) throws {
  let entry = PersonalDictionaryEntry(preferredForm: preferred)
  let compiled = try CompiledPersonalDictionary.compile(
    .init(revision: 1, entries: [entry]), isOrdinaryWord: { _ in true })
  let learning = VocabularyEditLearningState()
  for decision: VocabularyAudioDecision? in [nil, .init(terms: [preferred], heard: heard)] {
    let result = PersonalDictionaryResolver.resolve(
      heard, compiled: compiled, audioDecision: decision, editLearning: learning)
    #expect(result.baseline == expected)
    #expect(result.trustedRoutingText == (heard == expected ? nil : expected))
    #expect(result.vocabularySwaps.isEmpty)
  }
  #expect(PersonalDictionaryResolver.explicitReplacementSpans(
    in: heard, compiled: compiled, editLearning: learning).isEmpty == (heard == expected))
}

@Test(arguments: [
  ("PostHog", "post hog", "POST HOG", "post-hog", "post hock"),
  ("TestFlight", "test flight", "test flight", "test-flight", "test fright"),
])
func learnedAliasDoesNotSuppressItsOwnTypedPreferredSplit(
  _ preferred: String, _ split: String, _ savedAlias: String, _ hyphenated: String, _ other: String
) throws {
  for origin: PersonalDictionaryOrigin in [.manual, .suggested] {
    let entry = PersonalDictionaryEntry(preferredForm: preferred, aliases: [savedAlias, other], origin: origin)
    var learning = VocabularyEditLearningState()
    learning.learned = [.init(entryID: entry.id, alias: savedAlias), .init(entryID: entry.id, alias: other)]
    let compiled = try CompiledPersonalDictionary.compile(
      .init(revision: 1, entries: [entry]), isOrdinaryWord: { _ in true })
    let heard = "\(split) then \(hyphenated) and \(other)."
    let expected = "\(preferred) then \(preferred) and \(other)."
    let result = PersonalDictionaryResolver.resolve(heard, compiled: compiled, editLearning: learning)
    #expect(result.baseline == (origin == .manual ? expected : heard))
    #expect(result.trustedRoutingText == (origin == .manual ? expected : nil))
    #expect(result.vocabularySwaps.isEmpty)
    #expect(PersonalDictionaryResolver.explicitReplacementSpans(
      in: heard, compiled: compiled, editLearning: learning).count == (origin == .manual ? 2 : 0))
  }
}

@Test func learnedSplitDoesNotOverrideAnotherEntrysTypedAlias() throws {
  let manual = PersonalDictionaryEntry(preferredForm: "PostHog", aliases: ["post hog"])
  let other = PersonalDictionaryEntry(preferredForm: "Other", aliases: ["post hog"])
  var learning = VocabularyEditLearningState()
  learning.learned = [.init(entryID: manual.id, alias: "post hog")]
  let compiled = try CompiledPersonalDictionary.compile(
    .init(revision: 1, entries: [manual, other]), isOrdinaryWord: { _ in true })
  let result = PersonalDictionaryResolver.resolve("post hog and post-hog.", compiled: compiled, editLearning: learning)
  #expect(result.baseline == "post hog and post-hog.")
  #expect(result.trustedRoutingText == nil)
}

@Test func resolverKeepsUnownedAndConflictingPreferredSpellings() throws {
  let heard = "linear and face time."
  let compiled = try CompiledPersonalDictionary.compile(.init(revision: 1, entries: [
    .init(preferredForm: "Linear", isEnabled: false),
    .init(preferredForm: "FaceTime", origin: .suggested),
  ]), isOrdinaryWord: { _ in true })
  let empty = try CompiledPersonalDictionary.compile(.init())
  for dictionary in [compiled, empty] {
    #expect(PersonalDictionaryResolver.resolve(
      heard, compiled: dictionary, editLearning: .init()).baseline == heard)
  }
  let conflict = try CompiledPersonalDictionary.compile(.init(revision: 1, entries: [
    .init(preferredForm: "TestFlight"), .init(preferredForm: "Other", aliases: ["test flight"]),
  ]), isOrdinaryWord: { _ in true })
  let result = PersonalDictionaryResolver.resolve("test flight and test-flight.", compiled: conflict, editLearning: .init())
  #expect(result.baseline == "Other and test-flight.")
  #expect(result.trustedRoutingText == "Other and test-flight.")
}

@Test func resolverKeepsLearnedAndConflictingAliasesCautious() throws {
  let manual = PersonalDictionaryEntry(preferredForm: "Fleck", aliases: ["Flex", "Flag"])
  let suggestion = PersonalDictionaryEntry(preferredForm: "Other", aliases: ["Flex", "Flap"], origin: .suggested)
  let compiled = try CompiledPersonalDictionary.compile(
    .init(revision: 1, entries: [manual, suggestion]), isOrdinaryWord: { _ in true }
  )
  var learning = VocabularyEditLearningState()
  learning.learned.insert(.init(entryID: manual.id, alias: "Flag"))
  let heard = "Flex, flag, flap."
  let baseline = PersonalDictionaryResolver.resolve(heard, compiled: compiled, noteTitles: [])
  #expect(PersonalDictionaryResolver.resolve(
    heard, compiled: compiled, noteTitles: [], editLearning: learning
  ) == baseline)
  learning.learned.remove(.init(entryID: manual.id, alias: "Flag"))
  learning.typed.insert(.init(entryID: suggestion.id, alias: "Flap"))
  #expect(PersonalDictionaryResolver.resolve(
    heard, compiled: compiled, noteTitles: [], editLearning: learning
  ).baseline == "Flex, Fleck, Other.")
}

@testable import FleckCore

@Test func resolverLeavesAmbiguousAliasesUnchanged() throws {
  let entries = [
    dictionaryEntry(preferredForm: "Acme", aliases: ["acme"]),
    dictionaryEntry(preferredForm: "ACME", aliases: ["ACME"]),
  ]

  let result = try PersonalDictionaryResolver.resolve("acme ACME", entries: entries)

  #expect(result.baseline == "acme ACME")
  #expect(result.protectedForms == ["ACME"])
  #expect(result.replacements == 0)
}

@Test func resolverUsesLongestAliasFirstAndPreservesSafePunctuationBoundaries() throws {
  let entries = [
    dictionaryEntry(preferredForm: "New York", aliases: ["new york"]),
    dictionaryEntry(preferredForm: "York", aliases: ["york"]),
    dictionaryEntry(preferredForm: "App", aliases: ["app"]),
  ]

  let result = try PersonalDictionaryResolver.resolve(
    "new york york app.app application _app app_ app2 (app)",
    entries: entries
  )

  #expect(
    result.baseline
      == "New York York App.App application _app app_ app2 (App)"
  )
  #expect(result.replacements == 5)
  #expect(result.protectedForms == ["New York", "York", "York", "App", "App", "App"])
}

@Test func resolverHandlesIdentifierCasingMandarinAndDisabledEntries() throws {
  let entries = [
    dictionaryEntry(preferredForm: "camelCase", aliases: ["camel case"]),
    dictionaryEntry(preferredForm: "小明", aliases: ["小 名"]),
    dictionaryEntry(preferredForm: "Disabled", aliases: ["disabled"], enabled: false),
  ]

  let result = try PersonalDictionaryResolver.resolve(
    "Camel Case 小 名 disabled",
    entries: entries
  )

  #expect(result.baseline == "camelCase 小明 disabled")
  #expect(result.replacements == 2)
  #expect(result.protectedForms == ["camelCase", "小明"])
}

@Test func resolverLeavesShorterUniqueAliasInsideAmbiguousLongerAliasUnchanged() throws {
  let entries = [
    dictionaryEntry(preferredForm: "NewYork", aliases: ["new york"]),
    dictionaryEntry(preferredForm: "NewYorkAlt", aliases: ["NEW YORK"]),
    dictionaryEntry(preferredForm: "York", aliases: ["york"]),
  ]

  let result = try PersonalDictionaryResolver.resolve("new york", entries: entries)

  #expect(result.baseline == "new york")
  #expect(result.replacements == 0)
  #expect(result.protectedForms.isEmpty)
}

@Test func resolverReplacesUniqueAliasOutsideAmbiguousLongerAliasSpan() throws {
  let entries = [
    dictionaryEntry(preferredForm: "NewYork", aliases: ["new york"]),
    dictionaryEntry(preferredForm: "NewYorkAlt", aliases: ["NEW YORK"]),
    dictionaryEntry(preferredForm: "York", aliases: ["york"]),
  ]

  let result = try PersonalDictionaryResolver.resolve(
    "new york then york",
    entries: entries
  )

  #expect(result.baseline == "new york then York")
  #expect(result.replacements == 1)
  #expect(result.protectedForms == ["York"])
}

@Test func resolverProtectsAlreadyCorrectPreferredFormsWithoutReplacements() throws {
  let result = try PersonalDictionaryResolver.resolve(
    "Ship FleckApp today",
    entries: [dictionaryEntry(preferredForm: "FleckApp", aliases: ["fleck app"])]
  )

  #expect(result.baseline == "Ship FleckApp today")
  #expect(result.replacements == 0)
  #expect(result.protectedForms == ["FleckApp"])
}

@Test func resolverProtectsEachRepeatedPreferredOccurrence() throws {
  let result = try PersonalDictionaryResolver.resolve(
    "fleck app and fleck app",
    entries: [dictionaryEntry(preferredForm: "FleckApp", aliases: ["fleck app"])]
  )

  #expect(result.baseline == "FleckApp and FleckApp")
  #expect(result.protectedForms == ["FleckApp", "FleckApp"])
  #expect(!PersonalDictionaryResolver.cleanupPreserves(result.protectedForms, in: "FleckApp"))
  #expect(PersonalDictionaryResolver.cleanupPreserves(result.protectedForms, in: result.baseline))
}

@Test func resolverProtectsOnlySafeExactPreferredOccurrences() throws {
  let result = try PersonalDictionaryResolver.resolve(
    "myFleckApp FleckApp FleckAppish",
    entries: [dictionaryEntry(preferredForm: "FleckApp", aliases: ["fleck app"])]
  )

  #expect(result.baseline == "myFleckApp FleckApp FleckAppish")
  #expect(result.protectedForms == ["FleckApp"])
}

@Test func resolverProtectedFormsRequireExactSafeSpelling() {
  #expect(
    PersonalDictionaryResolver.cleanupPreserves(
      ["PascalCase", "snake_case"],
      in: "Use PascalCase and snake_case"
    )
  )
  #expect(
    !PersonalDictionaryResolver.cleanupPreserves(
      ["PascalCase"],
      in: "Use pascalcase"
    )
  )
  #expect(
    !PersonalDictionaryResolver.cleanupPreserves(
      ["PascalCase"],
      in: "Use PascalCaseValue"
    )
  )
}

@Test func resolverContextRankingIsDeterministicAndBounded() {
  let recent = Date(timeIntervalSince1970: 1_700_000_100)
  let older = Date(timeIntervalSince1970: 1_700_000_000)
  let entries = [
    dictionaryEntry(
      id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
      preferredForm: "zeta",
      aliases: ["z"],
      priority: false,
      usage: .init(useCount: 9, lastUsedAt: recent)
    ),
    dictionaryEntry(
      id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
      preferredForm: "Alpha",
      aliases: ["alpha", "A"],
      priority: true,
      usage: .init(useCount: 1, lastUsedAt: older)
    ),
    dictionaryEntry(
      preferredForm: "中文",
      aliases: ["中文别名"],
      locale: "zh-CN",
      usage: .init(useCount: 100, lastUsedAt: recent)
    ),
  ]

  let first = PersonalDictionaryResolver.contextualStrings(
    entries: entries,
    locale: Locale(identifier: "en-US"),
    limit: 4
  )
  let second = PersonalDictionaryResolver.contextualStrings(
    entries: entries.shuffled(),
    locale: Locale(identifier: "en-GB"),
    limit: 4
  )

  #expect(first == ["Alpha", "alpha", "A", "zeta"])
  #expect(second == first)
  #expect(PersonalDictionaryResolver.contextualStrings(entries: entries, locale: .current, limit: 0).isEmpty)
}

@Test func resolverCompiledIndexPreservesLegacyBoundaryAndLongestFirstBehavior() throws {
  let swiftUIID = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
  let xcodeID = UUID(uuidString: "00000000-0000-0000-0000-000000000102")!
  let appID = UUID(uuidString: "00000000-0000-0000-0000-000000000103")!
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(
      entries: [
        dictionaryEntry(id: swiftUIID, preferredForm: "SwiftUI", aliases: ["swift ui"]),
        dictionaryEntry(id: xcodeID, preferredForm: "Xcode", aliases: []),
        dictionaryEntry(id: appID, preferredForm: "AppKit", aliases: []),
      ]
    )
  )

  let result = PersonalDictionaryResolver.resolve(
    "swift ui xcode appkit.appkit appkitten _appkit appkit_ appkit2 (appkit)",
    compiled: compiled
  )

  #expect(result.baseline == "SwiftUI Xcode appkit.appkit appkitten _appkit appkit_ appkit2 (AppKit)")
  #expect(result.replacements == 3)
  #expect(result.protectedForms == ["SwiftUI", "Xcode", "appkit", "appkit", "AppKit"])
  #expect(result.appliedEntryIDs == [swiftUIID, xcodeID, appID])
}

@Test func resolverCompiledIndexShieldsNestedAliasInsideUnsafeLongerOccurrence() throws {
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(
      entries: [
        dictionaryEntry(preferredForm: "LaunchKit", aliases: ["swiftui launch"]),
        dictionaryEntry(preferredForm: "LaunchKitAlt", aliases: ["SWIFTUI LAUNCH"]),
        dictionaryEntry(preferredForm: "SwiftUI", aliases: []),
      ]
    )
  )

  let result = PersonalDictionaryResolver.resolve("swiftui launch", compiled: compiled)

  #expect(result.baseline == "swiftui launch")
  #expect(result.replacements == 0)
  #expect(result.protectedForms == ["swiftui"])
  #expect(result.appliedEntryIDs.isEmpty)
}

@Test func resolverCompiledResolutionReturnsPinnedIdentityAndAppliedEntryIDs() throws {
  let fleckID = UUID(uuidString: "00000000-0000-0000-0000-000000000201")!
  let openAIID = UUID(uuidString: "00000000-0000-0000-0000-000000000202")!
  let entries = [
    dictionaryEntry(id: fleckID, preferredForm: "FleckApp", aliases: ["fleck app"]),
    dictionaryEntry(id: openAIID, preferredForm: "OpenAI", aliases: ["open_ai"]),
  ]
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(revision: 42, entries: entries)
  )

  let result = PersonalDictionaryResolver.resolve(
    "open_ai then fleck app then open_ai",
    compiled: compiled
  )
  let noReplacement = PersonalDictionaryResolver.resolve("nothing to replace", compiled: compiled)
  let legacy = try PersonalDictionaryResolver.resolve("fleck app", entries: entries)

  #expect(result.dictionaryRevision == 42)
  #expect(result.dictionaryContentDigest == compiled.contentDigest)
  #expect(result.appliedEntryIDs == [openAIID, fleckID, openAIID])
  #expect(noReplacement.dictionaryRevision == 42)
  #expect(noReplacement.dictionaryContentDigest == compiled.contentDigest)
  #expect(noReplacement.appliedEntryIDs.isEmpty)
  #expect(legacy.baseline == "FleckApp")
  #expect(legacy.replacements == 1)
  #expect(legacy.dictionaryRevision == nil)
  #expect(legacy.dictionaryContentDigest == nil)
  #expect(legacy.appliedEntryIDs.isEmpty)
}

@Test(arguments: [
  "Her notion of time surprised us.",
  "We can go now.",
  "I kept a draft for Monday.",
  "They called it a long shot.",
  "We should open AI tools carefully.",
  "Inspect the `draft` before lunch.",
  "SwiftUI helped explain the notion of time.",
  "We put it in the toolkit.",
  "Read /tmp/project_helios/config.",
  "Read https://example.org/swiftui/reference.",
  "Check project_helios-v2 and module.swiftui.",
  "Compare `project_helios` and module(swiftui).",
  "Check `let project_helios = true` first.",
  "Check ``let value = `swiftui` `` first.",
  "Unclosed code: `let project_helios = true",
  "```swift\nlet project_helios = true\n```",
])
func compiledDictionaryLeavesOrdinaryWordsAndPhrasesAlone(_ transcript: String) throws {
  let compiled = try vocabularySafetyProfile()
  let result = PersonalDictionaryResolver.resolve(transcript, compiled: compiled)

  #expect(result.baseline == transcript)
  #expect(result.replacements == 0)
  #expect(result.appliedEntryIDs.isEmpty)
}

@Test(arguments: [
  ("Try swiftui in this view.", "Try SwiftUI in this view.", "SwiftUI"),
  ("Open xcode after lunch.", "Open Xcode after lunch.", "Xcode"),
  ("Try swift u i in this view.", "Try SwiftUI in this view.", "SwiftUI"),
  ("Load project_helios today.", "Load HeliosKit today.", "HeliosKit"),
  ("Inspect http_response today.", "Inspect HTTP_Response today.", "HTTP_Response"),
  ("Use `notion` in the sample.", "Use `Notion` in the sample.", "Notion"),
])
func compiledDictionaryRecoversDistinctiveTermsAndExplicitCode(_ example: (String, String, String)) throws {
  let (transcript, expected, protectedForm) = example
  let compiled = try vocabularySafetyProfile()
  let result = PersonalDictionaryResolver.resolve(transcript, compiled: compiled)

  #expect(result.baseline == expected)
  #expect(result.protectedForms == [protectedForm])
  #expect(result.replacements == 1)
  #expect(result.appliedEntryIDs.count == 1)
}

@Test func compiledDictionaryProtectsExactSpellingsWithoutRecasingOtherOccurrences() throws {
  let compiled = try vocabularySafetyProfile()
  let transcript = "Notion had a notion. I moved from Notion to SwiftUI."
  let result = PersonalDictionaryResolver.resolve(transcript, compiled: compiled)

  #expect(result.baseline == transcript)
  #expect(result.replacements == 0)
  #expect(result.protectedForms == ["Notion", "notion", "Notion", "SwiftUI"])
  #expect(PersonalDictionaryResolver.cleanupPreserves(result.protectedForms, in: transcript))
  #expect(!PersonalDictionaryResolver.cleanupPreserves(
    result.protectedForms,
    in: "Notion had a notion. I moved from notion to SwiftUI."
  ))
  #expect(!PersonalDictionaryResolver.cleanupPreserves(
    result.protectedForms,
    in: "Notion had a Notion. I moved from Notion to SwiftUI."
  ))
}

@Test func compiledDictionaryWritesASavedSpellingHeardInAnotherCase() throws {
  let entry = dictionaryEntry(preferredForm: "Kubernetes", aliases: [])
  let fleck = dictionaryEntry(preferredForm: "Fleck", aliases: [])
  let snapshot = PersonalDictionarySnapshotV2(entries: [entry, fleck])
  func written(_ text: String) throws -> String {
    PersonalDictionaryResolver.resolve(
      text, compiled: try CompiledPersonalDictionary.compile(snapshot), noteTitles: []
    ).baseline
  }

  #expect(try written("We moved to kubernetes today.") == "We moved to Kubernetes today.")
  let dictated = PersonalDictionaryResolver.resolve(
    "kubernetes and Kubernetes.", compiled: try CompiledPersonalDictionary.compile(snapshot), noteTitles: []
  )
  #expect(
    VocabularySwap.spokenText(of: dictated.baseline, swaps: dictated.vocabularySwaps)
      == "kubernetes and Kubernetes."
  )
  #expect(try written("Open fleck before the meeting.") == "Open fleck before the meeting.")
  #expect(try written("Run `kubectl get kubernetes-pods` now.") == "Run `kubectl get kubernetes-pods` now.")
  #expect(try written("See https://kubernetes.io/docs today.") == "See https://kubernetes.io/docs today.")
  #expect(try written("Open \"/tmp/kubernetes notes.md\" now.") == "Open \"/tmp/kubernetes notes.md\" now.")
}

@Test func compiledDictionaryProtectsOverlappingExactPreferredOccurrences() throws {
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(entries: [
      dictionaryEntry(preferredForm: "New York", aliases: []),
      dictionaryEntry(preferredForm: "York", aliases: [])
    ])
  )
  let transcript = "New York and York."
  let result = PersonalDictionaryResolver.resolve(transcript, compiled: compiled)

  #expect(result.baseline == transcript)
  #expect(result.protectedForms == ["New York", "York", "York"])
  #expect(!PersonalDictionaryResolver.cleanupPreserves(result.protectedForms, in: "New York and york."))
}

@Test func compiledEmptyDictionaryDoesNotSupplyTechnicalDefaults() throws {
  let compiled = try CompiledPersonalDictionary.compile(PersonalDictionarySnapshotV2())
  let transcript = "Try swiftui in xcode or open AI tools."
  let result = PersonalDictionaryResolver.resolve(transcript, compiled: compiled)

  #expect(compiled.recognitionStrings.isEmpty)
  #expect(result.baseline == transcript)
  #expect(result.protectedForms.isEmpty)
  #expect(result.replacements == 0)
}

@Test(arguments: [
  ("Use NimbusKit with storm desk.", "Use NimbusKit with WeatherDesk."),
  ("Enable storm desk in build 17.2.", "Enable WeatherDesk in build 17.2."),
  ("Install storm desk v2.", "Install WeatherDesk v2."),
  ("Install storm desk 6.", "Install WeatherDesk 6."),
  ("Use storm desk with version 6 today.", "Use WeatherDesk with version 6 today."),
  ("Open storm desk with --debug.", "Open WeatherDesk with --debug."),
  ("Wire taskRunner to storm desk.", "Wire taskRunner to WeatherDesk."),
  ("Connect module.worker to storm desk.", "Connect module.worker to WeatherDesk."),
  ("Read /tmp/config and launch storm desk.", "Read /tmp/config and launch WeatherDesk."),
  ("Open https://example.org/tools and run storm desk.", "Open https://example.org/tools and run WeatherDesk."),
  ("Send storm desk to fleck app.", "Send WeatherDesk to FleckApp."),
  ("Pair NimbusKit with delta.", "Pair NimbusKit with Delta."),
  ("Install delta 6.", "Install Delta 6."),
  ("Install delta v2.", "Install Delta v2."),
  ("Open delta with --debug.", "Open Delta with --debug."),
  ("Ask Delta to open the draft.", "Ask Delta to open the DraftKit."),
])
func compiledDictionaryUsesRawTechnicalContext(_ example: (String, String)) throws {
  let (transcript, expected) = example
  let result = PersonalDictionaryResolver.resolve(transcript, compiled: try contextSafetyProfile())
  #expect(result.baseline == expected)
}

@Test(arguments: [
  "The storm desk has our draft in it.",
  "NimbusKit is installed. Now check the storm desk.",
  "NimbusKit is installed. now check the storm desk.",
  "NimbusKit is installed\nNow check the storm desk.",
  "I kept 6 copies of the draft.",
  "I kept a draft 6 days ago.",
  "Keep the draft / copy.",
  "McDonald reads the draft.",
  "Delta had a delta.",
  "We use NimbusKit. delta is wide.",
  "I saw delta 6 days ago.",
  "Report the draft tomorrow.",
  "NimbusKit is one way to describe the delta of the river.",
  "Keep `draft` as typed with NimbusKit.",
  "Read \"/tmp/old draft copy.txt\".",
  "Read \"My Documents/old draft copy.txt\".",
  "Use NimbusKit to read “~/old draft copy.txt”.",
  "Read '/tmp/old draft copy.txt' and keep the draft.",
  "Read \"/tmp/old draft copy.txt",
  "Read /tmp/draft and https://example.org/draft with NimbusKit.",
  "Use NimbusKit with draft.swift.",
  "Use NimbusKit in the Delta test.",
])
func compiledDictionaryDoesNotCascadeOrCrossProtectionBoundaries(_ transcript: String) throws {
  let result = PersonalDictionaryResolver.resolve(transcript, compiled: try contextSafetyProfile())
  #expect(result.baseline == transcript)
  #expect(result.appliedEntryIDs.isEmpty)
}

@Test(arguments: [
  ("Restart cubernets before the deploy.", "Restart Kubernetes before the deploy."),
  ("Ask shivon about the draft.", "Ask Siobhan about the draft."),
  ("(Fleg) and fleg!", "(Fleck) and Fleck!"),
  ("We moved to superbase yesterday.", "We moved to Supabase yesterday."),
])
func compiledDictionaryAppliesTypedCorrectionsWithoutACue(_ example: (String, String)) throws {
  let result = PersonalDictionaryResolver.resolve(example.0, compiled: try typedCorrectionProfile())
  #expect(result.baseline == example.1)
  #expect(result.appliedEntryIDs.count == result.replacements)
}

@Test(arguments: [
  "I kept a flag for Monday.",
  "Flags and flagged items stay.",
  "Check the app for copies.",
  "Read my notion page.",
  "We need super bass tonight.",
])
func compiledDictionaryKeepsTheCueRuleForOrdinaryWordCorrections(_ transcript: String) throws {
  let result = PersonalDictionaryResolver.resolve(transcript, compiled: try typedCorrectionProfile())
  #expect(result.baseline == transcript)
  #expect(result.appliedEntryIDs.isEmpty)
}

@Test(arguments: [
  "paid", "held", "women", "larger", "fastest", "don't", "you're", "can't", "download",
  "database", "okay", "version 2", "10", "began", "happier",
])
func compiledDictionaryTreatsEverydayFormsAsOrdinary(_ correction: String) throws {
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(entries: [
      dictionaryEntry(preferredForm: "Zorvath", aliases: [correction])
    ])
  )
  let transcript = "Say \(correction) again."
  #expect(PersonalDictionaryResolver.resolve(transcript, compiled: compiled).baseline == transcript)
}

@Test func compiledDictionaryStillAppliesAnOrdinaryWordCorrectionBesideACue() throws {
  let result = PersonalDictionaryResolver.resolve(
    "Open flag with --debug.", compiled: try typedCorrectionProfile()
  )
  #expect(result.baseline == "Open Fleck with --debug.")
}

@Test(arguments: [
  "The flegship flegs stay.",
  "Red-fleg and fleg-day stay.",
  "Open fleg.swift and fleg_count.",
  "Run it with --fleg or -fleg.",
  "Tag #fleg and @fleg today.",
  "Mail fleg@example.org today.",
  "Keep `fleg` as typed.",
  "```\nfleg\n```",
  "Read /tmp/fleg today.",
  "Read \"My Documents/fleg copy.txt\".",
  "Open \"My Documents/old fleg\".",
  "Open https://example.org/fleg now.",
  "See [the guide](https://example.org/fleg).",
  "We met in Qarth Hall.",
  "we met in qarth hall.",
])
func compiledDictionaryKeepsTypedCorrectionsOffPartsNamesCodeAndLinks(_ transcript: String) throws {
  let result = PersonalDictionaryResolver.resolve(transcript, compiled: try typedCorrectionProfile())
  #expect(result.baseline == transcript)
  #expect(result.appliedEntryIDs.isEmpty)
}

@Test func compiledDictionaryAppliesEachTypedCorrectionOnceAndNeverChains() throws {
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(entries: [
      dictionaryEntry(preferredForm: "Alfa", aliases: ["brvo"]),
      dictionaryEntry(preferredForm: "Brvo", aliases: ["alfa"]),
      dictionaryEntry(preferredForm: "Big Gamx", aliases: ["gamx"]),
      dictionaryEntry(preferredForm: "Left", aliases: ["shrd"]),
      dictionaryEntry(preferredForm: "Right", aliases: ["shrd"]),
    ])
  )
  let once = PersonalDictionaryResolver.resolve("gamx and shrd and brvo", compiled: compiled)
  // "brvo" is also another entry's saved spelling, so only its case is restored.
  #expect(once.baseline == "Big Gamx and shrd and Brvo")
  #expect(PersonalDictionaryResolver.resolve(once.baseline, compiled: compiled).baseline == once.baseline)
}

private func typedCorrectionProfile() throws -> CompiledPersonalDictionary {
  try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(entries: [
      dictionaryEntry(preferredForm: "Fleck", aliases: ["flag", "fleg"]),
      dictionaryEntry(preferredForm: "Kubernetes", aliases: ["cubernets"]),
      dictionaryEntry(preferredForm: "Siobhan", aliases: ["shivon"]),
      dictionaryEntry(preferredForm: "Supabase", aliases: ["superbase", "super bass"]),
      dictionaryEntry(preferredForm: "Notion", aliases: ["notion"]),
      dictionaryEntry(preferredForm: "AppKit", aliases: ["app", "copies"]),
      dictionaryEntry(preferredForm: "Qarth Hall", aliases: []),
      dictionaryEntry(preferredForm: "Inness", aliases: ["in qarth"]),
    ])
  )
}

private func contextSafetyProfile() throws -> CompiledPersonalDictionary {
  try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(entries: [
      dictionaryEntry(preferredForm: "NimbusKit", aliases: []),
      dictionaryEntry(preferredForm: "WeatherDesk", aliases: ["storm desk", "delta test"]),
      dictionaryEntry(preferredForm: "DraftKit", aliases: ["draft"]),
      dictionaryEntry(preferredForm: "FleckApp", aliases: ["fleck app"]),
      dictionaryEntry(preferredForm: "Delta", aliases: []),
      dictionaryEntry(preferredForm: "Report", aliases: []),
    ])
  )
}

private func vocabularySafetyProfile() throws -> CompiledPersonalDictionary {
  try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(entries: [
      dictionaryEntry(preferredForm: "SwiftUI", aliases: ["swift u i", "long shot"]),
      dictionaryEntry(preferredForm: "Xcode", aliases: ["draft"], priority: true),
      dictionaryEntry(preferredForm: "HeliosKit", aliases: ["project_helios"]),
      dictionaryEntry(preferredForm: "HTTP_Response", aliases: []),
      dictionaryEntry(preferredForm: "Notion", aliases: []),
      dictionaryEntry(preferredForm: "Go", aliases: []),
      dictionaryEntry(preferredForm: "OpenAI", aliases: ["open ai"]),
      dictionaryEntry(preferredForm: "ToolKit", aliases: []),
    ])
  )
}

private func dictionaryEntry(
  id: UUID = UUID(),
  preferredForm: String,
  aliases: [String],
  locale: String = "en-US",
  priority: Bool = false,
  enabled: Bool = true,
  usage: PersonalDictionaryUsage = .init()
) -> PersonalDictionaryEntry {
  PersonalDictionaryEntry(
    id: id,
    preferredForm: preferredForm,
    aliases: aliases,
    localeIdentifier: locale,
    isPriority: priority,
    isEnabled: enabled,
    origin: .manual,
    usage: usage
  )
}

@Test func resolverProtectsBuiltInProductNameWithAnEmptyDictionary() throws {
  let compiled = try CompiledPersonalDictionary.compile(PersonalDictionarySnapshotV2())

  let result = PersonalDictionaryResolver.resolve(
    "For Fleck I want a smoother flow in the FleckApp target",
    compiled: compiled
  )
  let legacy = try PersonalDictionaryResolver.resolve("Fleck notes", entries: [])

  #expect(result.baseline == "For Fleck I want a smoother flow in the FleckApp target")
  #expect(result.protectedForms == ["Fleck"])
  #expect(result.replacements == 0)
  #expect(legacy.protectedForms == ["Fleck"])
}

@Test(arguments: [
  "I need to flex my schedule on Tuesday.",
  "It took a flick of the wrist.",
  "Add it to Flex Schedule.",
])
func resolverNeverRewritesOrdinaryFlexOrFlickAsTheProductName(_ transcript: String) throws {
  let compiled = try CompiledPersonalDictionary.compile(PersonalDictionarySnapshotV2())

  let result = PersonalDictionaryResolver.resolve(transcript, compiled: compiled)

  #expect(result.baseline == transcript)
  #expect(result.replacements == 0)
  #expect(result.protectedForms.isEmpty)
}

private func decidedProfile() throws -> CompiledPersonalDictionary {
  try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(entries: [
      dictionaryEntry(preferredForm: "SwiftUI", aliases: ["swift ui"]),
      dictionaryEntry(preferredForm: "Stripe", aliases: []),
      dictionaryEntry(preferredForm: "Siobhan Qarth", aliases: []),
      dictionaryEntry(preferredForm: "Matilda Hargreaves", aliases: ["Matilda Hargraves"]),
      dictionaryEntry(preferredForm: "Fleck", aliases: ["flag"]),
      dictionaryEntry(preferredForm: "Qarthine", aliases: ["Qarthine Inq"]),
    ])
  )
}

private let decidedTerms: Set<String> = [
  "SwiftUI", "Stripe", "Siobhan Qarth", "Matilda Hargreaves", "Fleck", "Qarthine",
]

private func decidedBaseline(_ text: String, _ decision: VocabularyAudioDecision?) throws -> String {
  PersonalDictionaryResolver.resolve(
    text, compiled: try decidedProfile(), noteTitles: [], audioDecision: decision
  ).baseline
}

/// What is written for `heard` once the check has made `swaps` and settled everything.
private func decidedBaseline(
  heard: String, swaps: [VocabularyAudioPick.Swap] = []
) throws -> String {
  try decidedBaseline(
    VocabularyAudioPick.apply(swaps, to: heard),
    .init(terms: decidedTerms, heard: heard, swaps: swaps)
  )
}

@Test func compiledDictionaryLeavesDecidedWordsToTheAudioCheck() throws {
  let text = "Ask siobhan qarth, then launch Strip and review the settings."
  let decided = PersonalDictionaryResolver.resolve(
    text, compiled: try decidedProfile(), noteTitles: [],
    audioDecision: .init(terms: decidedTerms, heard: text)
  )

  #expect(decided.baseline == text)
  #expect(decided.replacements == 0)
  #expect(decided.appliedEntryIDs.isEmpty)
  #expect(decided.vocabularySwaps.isEmpty)
  #expect(try decidedBaseline(text, nil)
    == "Ask Siobhan Qarth, then launch Stripe and review the settings.")
}

@Test func compiledDictionaryStillReplacesOverOpenWords() throws {
  let text = "Ask siobhan qarth, then launch Strip and review the settings."

  #expect(try decidedBaseline(text, .init(terms: decidedTerms, heard: text, openWords: [1..<3]))
    == "Ask Siobhan Qarth, then launch Strip and review the settings.")
  #expect(try decidedBaseline(text, .init(terms: decidedTerms, heard: text, openWords: [2..<3]))
    == text)
  #expect(try decidedBaseline(text, .init(terms: decidedTerms, heard: text, openWords: [5..<6]))
    == "Ask siobhan qarth, then launch Stripe and review the settings.")
}

@Test func compiledDictionaryKeepsOpenWordsInPlaceAfterAReplacementShortensTheText() throws {
  let text = "Use swift ui, then launch Strip and review the settings."

  #expect(try decidedBaseline(text, .init(terms: ["Stripe"], heard: text, openWords: [5..<6]))
    == "Use SwiftUI, then launch Stripe and review the settings.")
  #expect(try decidedBaseline(text, .init(terms: ["Stripe"], heard: text, openWords: [4..<5]))
    == "Use SwiftUI, then launch Strip and review the settings.")
}

@Test func compiledDictionaryStillWritesTermsTheAudioCheckWasNotGiven() throws {
  let text = "Open Flick and start dictating."
  #expect(try decidedBaseline(text, .init(terms: ["Stripe"], heard: text))
    == "Open Fleck and start dictating.")
}

@Test func compiledDictionaryKeepsASavedCorrectionTheAudioCheckTurnedDown() throws {
  let heard = "Tell strike that matilda hargraves, not Strip, is on hold."
  let decided = PersonalDictionaryResolver.resolve(
    "Tell Siobhan Qarth that matilda hargraves, not Strip, is on hold.",
    compiled: try decidedProfile(), noteTitles: [],
    audioDecision: .init(
      terms: decidedTerms, heard: heard,
      swaps: [.init(start: 1, count: 1, term: "Siobhan Qarth")]
    )
  )

  #expect(decided.baseline == "Tell Siobhan Qarth that Matilda Hargreaves, not Strip, is on hold.")
  #expect(decided.replacements == 1)
  #expect(decided.appliedEntryIDs.count == 1)
}

@Test(arguments: [
  "Raise the flag tomorrow.", "Open flag with --debug.", "Open flag in Xcode 27.",
  "I kept a flag for Monday.", "Use swift ui, then open flag.",
])
func compiledDictionaryTreatsAnOrdinaryWordCorrectionAsBeforeTheAudioCheck(_ text: String) throws {
  #expect(try decidedBaseline(heard: text) == decidedBaseline(text, nil))
}

@Test func compiledDictionaryDoesNotTakeTheAudioChecksWordAsACueForAnOrdinaryCorrection() throws {
  let heard = "Open flag with shift eye."
  let swaps = [VocabularyAudioPick.Swap(start: 3, count: 2, term: "SwiftUI")]

  #expect(try decidedBaseline(heard, nil) == heard)
  #expect(try decidedBaseline("Open flag with SwiftUI.", nil) == "Open Fleck with SwiftUI.")
  #expect(try decidedBaseline(heard: heard, swaps: swaps) == "Open flag with SwiftUI.")
}

@Test(arguments: ["Read Matilda Hargraves's notes.", "Read Matilda Hargraves’ notes."])
func compiledDictionaryTreatsAPossessiveCorrectionAsBeforeTheAudioCheck(_ text: String) throws {
  #expect(try decidedBaseline(heard: text) == decidedBaseline(text, nil))
}

@Test func compiledDictionaryKeepsSavedCorrectionsWhenTheCheckOnlyChangesHowALetterIsStored() throws {
  let swaps = [VocabularyAudioPick.Swap(start: 1, count: 1, term: "Jose\u{301}")]

  #expect(try decidedBaseline(heard: "Ask Jos\u{E9} about swift ui", swaps: swaps)
    == "Ask Jose\u{301} about SwiftUI")
}

@Test func compiledDictionaryPlacesSavedCorrectionsBetweenTheAudioChecksSwaps() throws {
  let heard = "Ask shiv on carth  about Matilda Hargraves, strike, siobhan qarth and Strip."
  let swaps = [
    VocabularyAudioPick.Swap(start: 1, count: 3, term: "Siobhan Qarth"),
    VocabularyAudioPick.Swap(start: 8, count: 1, term: "Stripe"),
  ]
  let written = VocabularyAudioPick.apply(swaps, to: heard)
  #expect(written == "Ask Siobhan Qarth  about Matilda Hargraves, Stripe, siobhan qarth and Strip.")

  #expect(try decidedBaseline(heard: heard, swaps: swaps)
    == "Ask Siobhan Qarth  about Matilda Hargreaves, Stripe, siobhan qarth and Strip.")
  #expect(try decidedBaseline(
    written, .init(terms: decidedTerms, heard: heard, swaps: swaps, openWords: [8..<10])
  ) == "Ask Siobhan Qarth  about Matilda Hargreaves, Stripe, Siobhan Qarth and Strip.")
}

@Test func compiledDictionaryNeverAppliesACorrectionOverTheAudioChecksWords() throws {
  #expect(try decidedBaseline(
    heard: "Read Matilda Hargraves's notes.",
    swaps: [.init(start: 1, count: 2, term: "Matilda Hargreaves")]
  ) == "Read Matilda Hargreaves's notes.")
  // The check wrote "Qarthine", which only now completes the saved correction "Qarthine Inq".
  #expect(try decidedBaseline("Call Qarthine Inq today.", nil) == "Call Qarthine today.")
  #expect(try decidedBaseline(
    heard: "Call Karteen Inq today.", swaps: [.init(start: 1, count: 1, term: "Qarthine")]
  ) == "Call Qarthine Inq today.")
}

@Test func trustedRoutingTextAppliesOnlyExplicitAliasesAndPreservesPunctuation() throws {
  let entry = PersonalDictionaryEntry(preferredForm: "Fleck", aliases: ["Flex", "Flec", "Flag"])
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(revision: 1, entries: [
      entry,
      PersonalDictionaryEntry(preferredForm: "NimbusKit", origin: .suggested),
    ]),
    isOrdinaryWord: { ["flex", "flag"].contains($0.lowercased()) }
  )
  let raw = "“Flex”, flec; (FLAG)! Flex’s menu. Use nimbuskit today."
  let resolution = PersonalDictionaryResolver.resolve(
    raw, compiled: compiled, editLearning: VocabularyEditLearningState()
  )
  #expect(resolution.baseline == "“Fleck”, Fleck; (Fleck)! Fleck’s menu. Use NimbusKit today.")
  #expect(resolution.trustedRoutingText == "“Fleck”, Fleck; (Fleck)! Fleck’s menu. Use nimbuskit today.")
}

@Test func trustedRoutingTextMatchesBaselineWhenEveryReplacementIsExplicit() throws {
  let entry = PersonalDictionaryEntry(preferredForm: "Fleck", aliases: ["Flex", "Flec", "Flag"])
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(revision: 1, entries: [entry])
  )
  let resolution = PersonalDictionaryResolver.resolve(
    "Flag features, the flex pill needs more spacing.",
    compiled: compiled, editLearning: VocabularyEditLearningState()
  )
  #expect(resolution.baseline == "Fleck features, the Fleck pill needs more spacing.")
  #expect(resolution.trustedRoutingText == resolution.baseline)
}

@Test func trustedRoutingTextExcludesLearnedAliasesAndSoundAlikeRepairs() throws {
  let entry = PersonalDictionaryEntry(preferredForm: "Fleck", aliases: ["Flex", "Flx"])
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(revision: 1, entries: [entry]),
    isOrdinaryWord: { _ in false }
  )
  var learning = VocabularyEditLearningState()
  learning.learned.insert(.init(entryID: entry.id, alias: "Flx"))
  let learned = PersonalDictionaryResolver.resolve(
    "Flex and Flx.", compiled: compiled, editLearning: learning
  )
  #expect(learned.baseline == "Fleck and Fleck.")
  #expect(learned.trustedRoutingText == "Fleck and Flx.")

  let soundAlike = PersonalDictionaryResolver.resolve(
    "Flex features, then open Flick and start dictating.",
    compiled: compiled, noteTitles: [], editLearning: VocabularyEditLearningState()
  )
  #expect(soundAlike.baseline == "Fleck features, then open Fleck and start dictating.")
  #expect(soundAlike.trustedRoutingText == "Fleck features, then open Flick and start dictating.")
}

@Test func trustedRoutingTextIsNilWithoutAcceptedExplicitReplacements() throws {
  let entry = PersonalDictionaryEntry(preferredForm: "Fleck", aliases: ["Flex"])
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(revision: 1, entries: [entry])
  )
  let learning = VocabularyEditLearningState()
  #expect(PersonalDictionaryResolver.resolve(
    "Nothing to replace.", compiled: compiled, editLearning: learning
  ).trustedRoutingText == nil)
  #expect(PersonalDictionaryResolver.resolve(
    "", compiled: compiled, editLearning: learning
  ).trustedRoutingText == nil)
  let simple = try PersonalDictionaryResolver.resolve("Flex features.", entries: [entry])
  #expect(simple.trustedRoutingText == nil)

  let raw = "Keep `Flex`, Flexbox, /tmp/Flex and \"My Documents/Flex copy.txt\" then Flex."
  let resolution = PersonalDictionaryResolver.resolve(
    raw, compiled: compiled, editLearning: learning
  )
  #expect(
    resolution.baseline
      == "Keep `Flex`, Flexbox, /tmp/Flex and \"My Documents/Flex copy.txt\" then Fleck."
  )
  #expect(resolution.trustedRoutingText == resolution.baseline)
}

@Test func trustedRoutingTextKeepsExplicitAliasesWhenTheAudioCheckSettlesTheTerm() throws {
  let entry = PersonalDictionaryEntry(preferredForm: "Fleck", aliases: ["Flex"])
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(revision: 1, entries: [entry])
  )
  let raw = "Flex features, then open Flick and start dictating."
  let settled = PersonalDictionaryResolver.resolve(
    raw, compiled: compiled, noteTitles: [],
    audioDecision: .init(terms: ["Fleck"], heard: raw),
    editLearning: VocabularyEditLearningState()
  )
  #expect(settled.baseline == "Fleck features, then open Flick and start dictating.")
  #expect(settled.trustedRoutingText == "Fleck features, then open Flick and start dictating.")

  let open = PersonalDictionaryResolver.resolve(
    raw, compiled: compiled, noteTitles: [],
    audioDecision: .init(terms: ["Fleck"], heard: raw, openWords: [0..<8]),
    editLearning: VocabularyEditLearningState()
  )
  #expect(open.baseline == "Fleck features, then open Fleck and start dictating.")
  #expect(open.trustedRoutingText == "Fleck features, then open Flick and start dictating.")
}
