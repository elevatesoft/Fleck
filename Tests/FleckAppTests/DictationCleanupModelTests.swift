#if CLEAN_DICTATION_ENHANCED_CANDIDATE
import AppKit
import Combine
import CryptoKit
import FleckFiling
import Foundation
import Testing
import os

@testable import FleckApp

private final class StubEngine: DictationCleanupEngine {
  struct Call: Equatable, Sendable {
    let dictated: String, rules: String, destination: String?
  }
  let answer: String?
  let held: Bool
  let calls = OSAllocatedUnfairLock<[Call]>(initialState: [])
  let prewarms = OSAllocatedUnfairLock(initialState: 0)
  let unloads = OSAllocatedUnfairLock(initialState: 0)

  init(_ answer: String?, held: Bool = false) {
    self.answer = answer
    self.held = held
  }

  func prewarm() async { prewarms.withLock { $0 += 1 } }
  func unload() async { unloads.withLock { $0 += 1 } }
  func clean(
    dictated: String, rules: String, destination: String?, deadline: ContinuousClock.Instant
  ) async -> DictationCleanupAnswer {
    calls.withLock { $0.append(.init(dictated: dictated, rules: rules, destination: destination)) }
    if held { try? await Task.sleep(until: deadline) }
    return .init(text: answer, path: "stub")
  }
}

private final class Publisher: ModelDownloading {
  static let weights = Data("base weights".utf8)
  let offline = OSAllocatedUnfairLock(initialState: false)
  let held = OSAllocatedUnfairLock(initialState: false)
  let quiet = OSAllocatedUnfairLock<[Bool]>(initialState: [])

  func sessionProducedResumeToken(for data: Data, remoteURL: URL) -> ModelResumeToken? { nil }
  func download(
    from remoteURL: URL, resumeToken: ModelResumeToken?, progress: @escaping @Sendable (Int64, Int64) -> Void
  ) async throws -> ModelDownloadResult {
    if offline.withLock({ $0 }) { throw ModelDownloadError.failed("Offline.") }
    if held.withLock({ $0 }) {
      progress(4, Int64(Self.weights.count))
      try? await Task.sleep(for: .seconds(60))
      throw ModelDownloadError.cancelled(resumeData: nil)
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Self.weights.write(to: url)
    progress(Int64(Self.weights.count), Int64(Self.weights.count))
    return ModelDownloadResult(temporaryURL: url, resumeData: nil)
  }
}

@MainActor
private final class Setup {
  let base = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-" + UUID().uuidString)
  let publisher = Publisher()
  let engine = StubEngine("Buy tea.")
  let voice = CurrentValueSubject<Bool, Never>(true)
  let recipe: FilingModelRecipe
  var cleaner: (any NoteCleaning)?
  var fetchers: [FilingModelFetcher] = []

  init() throws {
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let hash = SHA256.hash(data: Publisher.weights).map { String(format: "%02x", $0) }.joined()
    let count = Publisher.weights.count
    let json = try JSONSerialization.data(withJSONObject: [
      "sources": [["url": "https://huggingface.co/test/base/resolve/pin/model.safetensors", "bytes": count,
        "sha256": hash]],
      "files": [["path": "model.safetensors", "bytes": count, "sha256": hash, "source": 0,
        "segments": [[0, count]]]],
    ])
    try json.write(to: base.appendingPathComponent("recipe.json"))
    recipe = try FilingModelRecipe.load(from: base.appendingPathComponent("recipe.json"))
  }

  func model(onByDefault: Bool, choice: Bool? = nil, metered: Bool = false) -> DictationCleanupModel {
    let publisher = publisher
    let store = FilingModelStore(
      recipe: recipe, skeleton: base, root: base.appendingPathComponent("installed"), capacity: { .max },
      transport: { quiet in
        publisher.quiet.withLock { $0.append(quiet) }
        return publisher
      })
    let fetcher = FilingModelFetcher(store: store, watchesNetwork: false, announcesFiling: false, makeEngine: { _ in nil })
    fetchers.append(fetcher)
    if metered { fetcher.networkChanged(online: true, metered: true) }
    let model = DictationCleanupModel(fetcher: fetcher, onByDefault: onByDefault) { [engine] _ in engine }
    model.start(
      choice: choice, voice: voice, isDictationBusy: { false }, mayLoad: { true },
      setCleaner: { [weak self] in self?.cleaner = $0 })
    return model
  }

  var weights: URL {
    base.appendingPathComponent("installed/\(recipe.identifier)/model.safetensors")
  }

  func cleanup() {
    fetchers.forEach { $0.stop() }
    try? FileManager.default.removeItem(at: base)
  }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async {
  let deadline = ContinuousClock.now + .seconds(5)
  while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
  #expect(condition())
}

private func request(_ protected: [String] = []) -> NoteCleanupRequest {
  .init(rawText: "Um buy tea.", protectedForms: protected, destinationTitle: "Shopping", dictatedText: "um buy tea")
}

struct LongHesitationTestEngine: DictationCleanupEngine {
  var path = "tooLong"

  func prewarm() async {}
  func unload() async {}
  func clean(
    dictated: String, rules: String, destination: String?, deadline: ContinuousClock.Instant
  ) async -> DictationCleanupAnswer {
    .init(text: nil, path: path)
  }
}

@Test func onlyTooLongCanUseTheHesitationPass() async throws {
  let raw = "Renovation. Um. So I met the contractor, umm, and kept the sink."
  let request = NoteCleanupRequest(rawText: raw, protectedForms: [])
  let tooLong = ModelNoteCleaner(engine: LongHesitationTestEngine(), mayLoad: { true })
  #expect(try await tooLong.clean(request) ==
    .accepted("Renovation. So I met the contractor, and kept the sink."))
  for path in ["timedOut", "notInstalled", "badOutput"] {
    let cleaner = ModelNoteCleaner(engine: LongHesitationTestEngine(path: path), mayLoad: { true })
    #expect(try await cleaner.clean(request) == .rejected)
  }
}

@Test(arguments: [
  ("Uh, then I called. Erm. Umm, continue.", "Then I called. Continue."),
  ("I checked, um, uhh, and she agreed.", "I checked, and she agreed."),
  ("They went to the ER. Uh-huh. Well, okay, I like it, so I'll go.", nil),
  ("She wrote “um” and 'uh'. Um, keep the literal wording.", nil),
  ("Keep `um` verbatim. Uh, this is formatted text.", nil),
  ("    print(um, uh, value)", nil),
  ("# Notes, um, and other words", nil),
  ("Ask Um to call. Call Erm, too. UM is an acronym.", nil),
  ("I want to learn bookbinding. No wait, I want to try both.", nil),
  (" No hesitation.  Café\twith\u{00a0}spaces.\n", nil),
  ("Um. Uh. Erm.", nil),
] as [(String, String?)])
func longHesitationPassPreservesEverythingElse(row: (String, String?)) {
  let (raw, expected) = row
  let output = LongDictationHesitations.clean(raw, protectedForms: [], destinationTitle: nil)
  #expect(output.utf8.elementsEqual((expected ?? raw).utf8))
}

@Test func longHesitationPassDoesNotAlterVocabularyOrTitles() async throws {
  let raw = "Um, help with the notes. I spoke to Um, then left."
  let cleaner = ModelNoteCleaner(engine: LongHesitationTestEngine(), mayLoad: { true })
  let vocabulary = NoteCleanupRequest(rawText: raw, protectedForms: ["Um"])
  let title = NoteCleanupRequest(rawText: raw, protectedForms: [], destinationTitle: "Um Projects")
  #expect(try await cleaner.clean(vocabulary) == .rejected)
  #expect(try await cleaner.clean(title) == .rejected)
}

@Test func theEnginesTextIsSavedExactlyAndEveryDoubtKeepsTheRules() async throws {
  let engine = StubEngine("Buy tea")
  let cleaner = ModelNoteCleaner(engine: engine, mayLoad: { true })
  #expect(try await cleaner.clean(request()) == .accepted("Buy tea"))
  #expect(engine.calls.withLock { $0 } == [
    .init(dictated: "um buy tea", rules: "Um buy tea.", destination: "Shopping")
  ])
  #expect(try await cleaner.clean(request(["Fleck"])) == .rejected)
  #expect(try await ModelNoteCleaner(engine: StubEngine(nil), mayLoad: { true }).clean(request()) == .rejected)
}

@Test(arguments: [
  "For Northstar, I need to pack the samples.",
  "For the Northstar, I need to pack the samples.",
  "uh for Northstar I need to pack the samples.",
  "In Northstar, I need to pack the samples.",
  "Add to Northstar: I need to pack the samples.",
  "To my Northstar note, I need to pack the samples.",
])
func cleanupMayDropOnlyTheOpeningMentionOfTheFiledTitle(dictated: String) async throws {
  let answer = "I need to pack the samples."
  let cleaner = ModelNoteCleaner(engine: StubEngine(answer), mayLoad: { true })
  let request = NoteCleanupRequest(
    rawText: dictated, protectedForms: ["Northstar"], destinationTitle: "Northstar"
  )
  #expect(try await cleaner.clean(request) == .accepted(answer))
}

@Test func cleanupUsesTheProtectedSpellingFromTheRulesHeading() async throws {
  let answer = "I want to review the draft."
  let cleaner = ModelNoteCleaner(engine: StubEngine(answer), mayLoad: { true })
  let request = NoteCleanupRequest(
    rawText: "For Fleck I want to review the draft.", protectedForms: ["Fleck"],
    destinationTitle: "Fleck", dictatedText: "um for fleck i want to review the draft"
  )
  #expect(try await cleaner.clean(request) == .accepted(answer))
}

@Test func cleanupStillRequiresAllVocabularyOutsideTheOpeningMention() async throws {
  let request = NoteCleanupRequest(
    rawText: "For Northstar, ask Imani to check Northstar.",
    protectedForms: ["Northstar", "Imani", "Northstar"], destinationTitle: "Northstar"
  )
  let answer = "Ask Imani to check Northstar."
  #expect(try await ModelNoteCleaner(engine: StubEngine(answer), mayLoad: { true }).clean(request) == .accepted(answer))
  for answer in [
    "Ask Imani to check North Star.",
    "For Northstar, ask Imani to check North Star.",
    "For Northstar ask Imani to check it.",
    "For Northstar: ask Imani to check it.",
    "So for Northstar, ask Imani to check it.",
    "Add to Northstar: ask Imani to check it.",
    "To my Northstar note, ask Imani to check it.",
    "Ask her to check Northstar.",
  ] {
    #expect(try await ModelNoteCleaner(engine: StubEngine(answer), mayLoad: { true }).clean(request) == .rejected)
  }
}

@Test(arguments: [
  NoteCleanupRequest(rawText: "For Northstar, order samples.", protectedForms: ["Northstar"]),
  .init(rawText: "For Northstar, order samples.", protectedForms: ["Northstar"], destinationTitle: "Supplies"),
  .init(rawText: "Order samples for Northstar.", protectedForms: ["Northstar"], destinationTitle: "Northstar"),
  .init(rawText: "For Northstar staff, order samples.", protectedForms: ["Northstar"], destinationTitle: "Northstar"),
  .init(rawText: "For Northstar to test, order samples.", protectedForms: ["Northstar"], destinationTitle: "Northstar"),
  .init(rawText: "For Northstar, Imani, and Vera, order samples.", protectedForms: ["Northstar"], destinationTitle: "Northstar"),
  .init(rawText: "For Northstar, Imani and Vera, order samples.", protectedForms: ["Northstar"], destinationTitle: "Northstar"),
])
func cleanupCannotDropVocabularyInContentOrAnUnfiledHeading(request: NoteCleanupRequest) async throws {
  let cleaner = ModelNoteCleaner(engine: StubEngine("Order samples."), mayLoad: { true })
  #expect(try await cleaner.clean(request) == .rejected)
}

@Test func droppingACoordinatedRecipientBeforeThePayloadIsRejected() async throws {
  let cleaner = ModelNoteCleaner(engine: StubEngine("Imani and Vera, order samples."), mayLoad: { true })
  let request = NoteCleanupRequest(
    rawText: "For Northstar, Imani and Vera, order samples.",
    protectedForms: ["Northstar", "Imani", "Vera"], destinationTitle: "Northstar"
  )
  #expect(try await cleaner.clean(request) == .rejected)
}

private let statusLight = "We should add a small status light for the offline library."
private let settingsPage =
  "Start working on the settings page because the spacing feels a bit off, and I think the buttons should be the same size."

private func cleanupDecision(
  _ spoken: String, answer: String, title: String?, protected: [String]
) async throws -> NoteCleanupDecision {
  try await ModelNoteCleaner(engine: StubEngine(answer), mayLoad: { true })
    .clean(NoteCleanupRequest(rawText: spoken, protectedForms: protected, destinationTitle: title))
}

@Test(arguments: [
  (
    "For Fleck features, um, we should, um, add a small status light for the offline library.",
    "For Fleck features, we should, add a small status light for the offline library.",
    statusLight, "Fleck"
  ),
  (
    "For fleck features, I want to start working on the settings page because the spacing feels a bit off, and I think the buttons should be the same size.",
    "For fleck features, I want to start working on the settings page because the spacing feels a bit off, and I think the buttons should be the same size.",
    settingsPage, "fleck"
  ),
  (
    "For Fleck features, I want to start working on the settings page because the spacing feels a bit off, and I think the buttons should be the same size.",
    "For Fleck features, I want to start working on the settings page because the spacing feels a bit off, and I think the buttons should be the same size.",
    settingsPage, "Fleck"
  ),
  (
    "Fleck features, I want to start working on the settings page because the spacing feels a bit off, and I think the buttons should be the same size",
    "Fleck features, I want to start working on the settings page because the spacing feels a bit off, and I think the buttons should be the same size.",
    settingsPage, "Fleck"
  ),
])
func cleanupKeepsTheReplayedAnswersThatDroppedAFullTitleOpening(
  dictated: String, rules: String, answer: String, form: String
) async throws {
  let cleaner = ModelNoteCleaner(engine: StubEngine(answer), mayLoad: { true })
  let request = NoteCleanupRequest(
    rawText: rules, protectedForms: [form], destinationTitle: "fleck features", dictatedText: dictated
  )
  #expect(try await cleaner.clean(request) == .accepted(answer))
}

@Test(arguments: [
  ("Fleck features: order samples.", "fleck features", ["Fleck"]),
  ("um, Fleck features, order samples.", "fleck features", ["Fleck"]),
  ("Um, uh, so, Fleck features, order samples.", "fleck features", ["Fleck"]),
  ("okay right er Fleck features : order samples.", "fleck features", ["Fleck"]),
  ("uh For the Fleck feature ideas, order samples.", "fleck feature ideas", ["Fleck"]),
  ("Erm, Fleck feature ideas: order samples.", "Fleck Feature Ideas", ["Fleck"]),
  ("In Fleck features, order samples.", "Fleck features", ["Fleck"]),
  ("Add to Fleck features: order samples.", "Fleck features", ["Fleck"]),
  ("To my Fleck features note, order samples.", "Fleck features", ["Fleck"]),
  ("For Harry’s Fleck ideas, order samples.", "Harry's Fleck ideas", ["Harry’s", "Fleck"]),
  ("Harry's Fleck ideas, order samples.", "harry’s fleck ideas", ["Harry's", "Fleck"]),
  ("For Fleck and Fleck, order samples.", "Fleck and Fleck", ["Fleck", "Fleck"]),
])
func cleanupForgivesTheVocabularyInsideADroppedFullTitle(
  spoken: String, title: String, protected: [String]
) async throws {
  let answer = "Order samples."
  #expect(try await cleanupDecision(spoken, answer: answer, title: title, protected: protected) == .accepted(answer))
}

@Test(arguments: [
  "For Flek features, order samples.", "Flek features, order samples.", "For features, order samples.",
])
func cleanupCannotKeepADamagedFullTitleOpening(answer: String) async throws {
  #expect(try await cleanupDecision(
    "For Fleck features, order samples.", answer: answer, title: "fleck features", protected: ["Fleck"]
  ) == .rejected)
}

@Test(arguments: [
  ("For New York, I think New York is lovely.", "New York is lovely.", "New York", "New York"),
  ("Fleck features, I think Fleck is slow.", "Fleck is slow.", "fleck features", "Fleck"),
  ("For Fleck features I think Fleck is slow.", "I think Fleck is slow.", "fleck features", "Fleck"),
])
func cleanupKeepsAPhraseThatTheSpokenBodyReallyHas(
  spoken: String, answer: String, title: String, form: String
) async throws {
  #expect(try await cleanupDecision(spoken, answer: answer, title: title, protected: [form, form]) == .accepted(answer))
}

@Test func cleanupKeepsAnAnswerWhoseBodyStillNamesTheDroppedTitle() async throws {
  let answer = "Fleck features are slow."
  #expect(try await cleanupDecision(
    "For Fleck features, Fleck features are slow.", answer: answer, title: "fleck features", protected: ["Fleck", "Fleck"]
  ) == .accepted(answer))
}

@Test(arguments: [
  "For Fleck features, the Fleck pill is slow.",
  "Fleck features, the Fleck pill is slow.",
])
func cleanupCannotLoseABodyWordToTheOpeningTitle(spoken: String) async throws {
  for answer in [
    "The pill is slow.",
    "The fleck pill is slow.",
    "The Flec pill is slow.",
    "For Fleck features, the pill is slow.",
    "Fleck features, the pill is slow.",
    "fleck features: the pill is slow.",
    "Fleck features. The pill is slow.",
    "Fleck features the pill is slow.",
    "So, Fleck features, the pill is slow.",
    "The pill is slow for Fleck features.",
    "Fleck, the pill is slow.",
    "For Fleck feature, the pill is slow.",
    "um, Fleck feature the pill is slow.",
  ] {
    #expect(
      try await cleanupDecision(spoken, answer: answer, title: "fleck features", protected: ["Fleck", "Fleck"])
        == .rejected,
      "\(answer)")
  }
}

@Test(arguments: ["Fleck features, I want faster.", "Fleck features I want faster.", "um, fleck features I want faster."])
func cleanupCannotKeepTheHeadingInsteadOfARepeatedTitleInTheBody(answer: String) async throws {
  #expect(try await cleanupDecision(
    "Fleck features, I want Fleck features faster.", answer: answer,
    title: "fleck features", protected: ["Fleck", "Fleck"]
  ) == .rejected)
}

@Test(arguments: ["Northstar, order samples.", "Northstar: order samples."])
func cleanupDoesNotTreatABareSingleWordTitleAsAnOpening(spoken: String) async throws {
  #expect(try await cleanupDecision(spoken, answer: "Order samples.", title: "Northstar", protected: ["Northstar"]) == .rejected)
}

@Test func cleanupDoesNotForgiveAWordThatIsOnlyPartOfASingleWordTitle() async throws {
  #expect(try await cleanupDecision(
    "For Fleck-beta, order samples.", answer: "Order samples.", title: "Fleck-beta", protected: ["Fleck"]
  ) == .rejected)
}

@Test(arguments: [
  NoteCleanupRequest(rawText: "Fleck features, order samples.", protectedForms: ["Fleck"]),
  .init(rawText: "Fleck features, order samples.", protectedForms: ["Fleck"], destinationTitle: "Fleck roadmap"),
  .init(rawText: "For Fleck features, order samples.", protectedForms: ["Fleck"], destinationTitle: "Supplies"),
  .init(rawText: "Fleck features and Linear both need work.", protectedForms: ["Fleck", "Linear"], destinationTitle: "Fleck features"),
  .init(rawText: "Fleck features need work.", protectedForms: ["Fleck"], destinationTitle: "Fleck features"),
  .init(rawText: "Fleck features, Linear, and Notion need work.", protectedForms: ["Fleck"], destinationTitle: "Fleck features"),
  .init(rawText: "Order samples, Fleck features, today.", protectedForms: ["Fleck"], destinationTitle: "Fleck features"),
  .init(rawText: "For Fleck features, order samples.", protectedForms: ["fleck"], destinationTitle: "Fleck features"),
])
func cleanupCannotDropAFullTitleThatIsContentOrNotTheFiledNote(request: NoteCleanupRequest) async throws {
  let cleaner = ModelNoteCleaner(engine: StubEngine("Order samples."), mayLoad: { true })
  #expect(try await cleaner.clean(request) == .rejected)
}

@Test func memoryPressureKeepsTheModelUnloaded() async throws {
  let engine = StubEngine("Buy tea")
  let cleaner = ModelNoteCleaner(engine: engine, mayLoad: { false })
  cleaner.prewarm()
  #expect(try await cleaner.clean(request()) == .rejected)
  try await Task.sleep(for: .milliseconds(30))
  #expect(engine.calls.withLock { $0 }.isEmpty)
  #expect(engine.prewarms.withLock { $0 } == 0)
}

@Test @MainActor func aMemoryWarningLeavesCleanupLoadedAndOnlyCriticalTakesItAway() async {
  let root = TestPaths.temporaryDirectory()
  defer { TestPaths.remove(root) }
  let level = OSAllocatedUnfairLock<DictationMemoryPressure?>(initialState: .warning)
  let unloads = OSAllocatedUnfairLock<[String]>(initialState: [])
  let composition = DictationEnhancedCandidateComposition(
    applicationSupportURL: root,
    systemMemoryPressure: { level.withLock { $0 } },
    unloadCleanup: { cause in unloads.withLock { $0.append(cause) } }
  )

  await composition.releaseForResources()
  #expect(composition.allowsCleanup)
  #expect(unloads.withLock { $0 }.isEmpty)

  level.withLock { $0 = .critical }
  await composition.releaseForResources()
  #expect(!composition.allowsCleanup)
  #expect(unloads.withLock { $0 } == ["memory-critical"])

  level.withLock { $0 = .normal }
  #expect(composition.allowsCleanup)

  await composition.forceCold()
  #expect(unloads.withLock { $0 } == ["memory-critical", "quit"])
}

@Test @MainActor func aWarningWhoseEndIsNeverReportedDoesNotBlockTheNextNote() async throws {
  let source = OSAllocatedUnfairLock<(@Sendable (DictationMemoryPressureEvent) -> Void)?>(initialState: nil)
  let monitor = DictationResourcePressureMonitor(
    processNotificationCenter: NotificationCenter(),
    workspaceNotificationCenter: NotificationCenter(),
    makeMemoryPressureSource: {
      DictationMemoryPressureSourceAdapter(
        install: { handler in source.withLock { $0 = handler } }, activate: {}, cancel: {}
      )
    },
    systemMemoryPressure: { .normal }
  )
  monitor.start(onForceCold: {})
  defer { monitor.stop() }
  let cleaner = ModelNoteCleaner(engine: StubEngine("Buy tea"), mayLoad: { monitor.allowsCleanup })

  for event in [DictationMemoryPressureEvent.warning, .critical] {
    source.withLock { $0 }?(event)
    try await Task.sleep(for: .milliseconds(20))
    #expect(try await cleaner.clean(request()) == .accepted("Buy tea"))
  }
  #expect(monitor.memoryDescription.hasPrefix("stored=critical kernel=normal reclaimableMB="))
}

@Test @MainActor func cleanupFollowsTheKernelsLevelNowAndTheSourceOnlyWhenItCannotBeRead() async {
  let level = OSAllocatedUnfairLock<DictationMemoryPressure?>(initialState: nil)
  let source = OSAllocatedUnfairLock<(@Sendable (DictationMemoryPressureEvent) -> Void)?>(initialState: nil)
  let monitor = DictationResourcePressureMonitor(
    processNotificationCenter: NotificationCenter(),
    workspaceNotificationCenter: NotificationCenter(),
    makeMemoryPressureSource: {
      DictationMemoryPressureSourceAdapter(
        install: { handler in source.withLock { $0 = handler } }, activate: {}, cancel: {}
      )
    },
    systemMemoryPressure: { level.withLock { $0 } }
  )
  monitor.start(onForceCold: {})
  defer { monitor.stop() }
  func report(_ event: DictationMemoryPressureEvent) async throws {
    source.withLock { $0 }?(event)
    try await Task.sleep(for: .milliseconds(20))
  }

  try? await report(.warning)
  #expect(monitor.allowsCleanup)
  try? await report(.critical)
  #expect(!monitor.allowsCleanup)

  level.withLock { $0 = .normal }
  #expect(monitor.allowsCleanup)
  level.withLock { $0 = .warning }
  #expect(monitor.allowsCleanup)
  level.withLock { $0 = .critical }
  try? await report(.normal)
  #expect(!monitor.allowsCleanup)
}

@Test func anAnswerAfterTheDeadlineOrUnderNewPressureIsDropped() async throws {
  var late = ModelNoteCleaner(engine: StubEngine("Buy tea", held: true), mayLoad: { true })
  late.budget = .milliseconds(20)
  #expect(try await late.clean(request()) == .rejected)

  let checks = OSAllocatedUnfairLock(initialState: 0)
  let pressed = ModelNoteCleaner(engine: StubEngine("Buy tea"), mayLoad: {
    checks.withLock { $0 += 1; return $0 == 1 }
  })
  #expect(try await pressed.clean(request()) == .rejected)
}

@Test func aCancelledCleanNeverReturnsText() async throws {
  let engine = StubEngine("Buy tea", held: true)
  let task = Task { try await ModelNoteCleaner(engine: engine, mayLoad: { true }).clean(request()) }
  while engine.calls.withLock({ $0 }).isEmpty { try await Task.sleep(for: .milliseconds(5)) }
  task.cancel()
  await #expect(throws: CancellationError.self) { try await task.value }
}

@Test @MainActor func onByDefaultFetchesQuietlyAndOffKeepsTheFilesButFreesTheEngine() async throws {
  let setup = try Setup()
  defer { setup.cleanup() }
  let model = setup.model(onByDefault: true)
  #expect(setup.cleaner == nil)
  await waitUntil { model.download == .ready && setup.cleaner != nil }
  #expect(setup.publisher.quiet.withLock { $0 } == [true])

  model.choose(false)
  #expect(!model.isOn)
  #expect(setup.cleaner == nil)
  await waitUntil { setup.engine.unloads.withLock { $0 } == 1 }
  #expect(FileManager.default.fileExists(atPath: setup.weights.path))

  model.choose(true)
  #expect(setup.cleaner != nil)
  #expect(setup.publisher.quiet.withLock { $0 }.count == 1)

  await model.remove()
  #expect(setup.cleaner == nil)
  #expect(!FileManager.default.fileExists(atPath: setup.weights.path))
}

@Test @MainActor func offByDefaultFetchesNothingUntilThePersonTurnsItOn() async throws {
  let setup = try Setup()
  defer { setup.cleanup() }
  let model = setup.model(onByDefault: false)
  try await Task.sleep(for: .milliseconds(60))
  #expect(!model.isOn)
  #expect(setup.publisher.quiet.withLock { $0 }.isEmpty)

  model.choose(true)
  await waitUntil { model.download == .ready && setup.cleaner != nil }
  #expect(setup.publisher.quiet.withLock { $0 } == [false])
}

@Test @MainActor func aMeteredConnectionCarriesOnlyADownloadThePersonAskedFor() async throws {
  let setup = try Setup()
  defer { setup.cleanup() }
  let model = setup.model(onByDefault: true, metered: true)
  try await Task.sleep(for: .milliseconds(60))
  #expect(setup.publisher.quiet.withLock { $0 }.isEmpty)
  #expect(model.note == "Not downloaded yet. Fleck downloads 0 MB on Wi-Fi.")

  model.choose(true)
  await waitUntil { model.download == .ready }
  #expect(setup.publisher.quiet.withLock { $0 } == [false])
  #expect(model.note == "Downloaded and ready.")
}

@Test @MainActor func turningItOffStopsADownloadInProgress() async throws {
  let setup = try Setup()
  defer { setup.cleanup() }
  setup.publisher.held.withLock { $0 = true }
  let model = setup.model(onByDefault: false)
  model.choose(true)
  await waitUntil { !setup.publisher.quiet.withLock { $0 }.isEmpty }
  #expect(model.note?.hasPrefix("Downloading") == true)
  model.choose(false)
  try await Task.sleep(for: .milliseconds(300))
  #expect(model.download == .absent)
  #expect(setup.cleaner == nil)

  setup.publisher.held.withLock { $0 = false }
  model.choose(true)
  await waitUntil { model.download == .ready && setup.cleaner != nil }
}

@Test @MainActor func everyMacStartsWithItOn() {
  #expect(DictationCleanupModel.startsOn)
}

@Test @MainActor func theCursorInTheDictatedWordsCountsAsUsingThem() {
  let view = NSTextView(frame: .zero)
  view.string = "Milk\n\nUm buy tea."
  let dictated = NSRange(location: 6, length: 11)
  for (selection, used) in [
    (NSRange(location: 4, length: 0), false), (NSRange(location: 6, length: 0), false),
    (NSRange(location: 0, length: 6), false), (NSRange(location: 9, length: 0), true),
    (NSRange(location: 17, length: 0), true), (NSRange(location: 0, length: 8), true),
  ] {
    view.setSelectedRange(selection)
    #expect(view.isInUse(sourceRange: dictated) == used, "\(selection)")
  }
}

@Test @MainActor func aFailedDownloadSaysSoAndLeavesTheRulesInCharge() async throws {
  let setup = try Setup()
  defer { setup.cleanup() }
  setup.publisher.offline.withLock { $0 = true }
  let model = setup.model(onByDefault: false)
  model.choose(true)
  await waitUntil { model.download == .failed }
  #expect(setup.cleaner == nil)
  #expect(model.canRetry)
  model.retry()
  #expect(model.note?.hasPrefix("Downloading") == true)
  await waitUntil { model.download == .failed }
  #expect(model.canRetry)
  model.choose(false)
  #expect(model.download == .absent)
}

@Test @MainActor func aSavedOffChoiceBeatsTheDefault() async throws {
  let setup = try Setup()
  defer { setup.cleanup() }
  let model = setup.model(onByDefault: true, choice: false)
  try await Task.sleep(for: .milliseconds(60))
  #expect(!model.isOn)
  #expect(setup.publisher.quiet.withLock { $0 }.isEmpty)
}

@Test @MainActor func damagedFilesAreFetchedAgainBeforeTheEngineSeesThem() async throws {
  let setup = try Setup()
  defer { setup.cleanup() }
  let first = setup.model(onByDefault: true)
  await waitUntil { first.download == .ready }
  setup.fetchers[0].stop()
  setup.cleaner = nil
  try Data("BASE WEIGHTS".utf8).write(to: setup.weights)

  let second = setup.model(onByDefault: true)
  await waitUntil { second.download == .ready && setup.cleaner != nil }
  #expect(try Data(contentsOf: setup.weights) == Publisher.weights)
  #expect(setup.publisher.quiet.withLock { $0 } == [true, true])
}
#endif
