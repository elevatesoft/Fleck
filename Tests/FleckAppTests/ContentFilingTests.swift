import FleckFiling
import Foundation
import Testing
import os

@testable import FleckApp
@testable import FleckCore

private final class FakeEngine: FilingDeciding, Sendable {
  struct State {
    var libraries: [[FilingNote]] = []
    var captures: [String] = []
    var engine = FilingEngineState.ready
    var checks: [(text: String, destination: String, byRules: Bool)] = []
    var judged: [(text: String, held: FilingJudgeReason?)] = []
    var judgement: String?
    var stray = false
    var strayAsked = 0
  }

  let state_ = OSAllocatedUnfairLock(initialState: State())
  let answer: @Sendable ([FilingNote]) -> FilingDecision
  let delay: Duration
  let verdict: SecondTopicResult
  let checkDelay: Duration

  init(
    delay: Duration = .zero, verdict: SecondTopicResult = .file, checkDelay: Duration = .zero,
    engine: FilingEngineState = .ready, answer: @escaping @Sendable ([FilingNote]) -> FilingDecision
  ) {
    self.delay = delay
    self.answer = answer
    self.verdict = verdict
    self.checkDelay = checkDelay
    state_.withLock { $0.engine = engine }
  }

  var state: FilingEngineState { state_.withLock { $0.engine } }

  func hasStrayPiece(_ text: String, destination: String) async -> Bool {
    state_.withLock {
      $0.strayAsked += 1
      return $0.stray
    }
  }

  func judgeMayReopen(_ text: String, destination: String, held: SecondTopicHold) async -> Bool {
    held == .namesAnotherNote || held == .piecePoorFit
  }

  func judge(_ capture: String, held: FilingJudgeReason?) async -> String? {
    state_.withLock {
      $0.judged.append((capture, held))
      return $0.judgement
    }
  }

  func secondTopicCheck(_ text: String, destination: String, byRules: Bool) async -> SecondTopicResult {
    state_.withLock { $0.checks.append((text, destination, byRules)) }
    if checkDelay > .zero {
      await withCheckedContinuation { continuation in
        DispatchQueue.global().asyncAfter(
          deadline: .now() + checkDelay / .seconds(1)
        ) { continuation.resume() }
      }
    }
    // A failure after a good load leaves the engine failed for good.
    if verdict == .unusable { state_.withLock { $0.engine = .failed("test") } }
    return verdict
  }

  func index(_ notes: [FilingNote]) { state_.withLock { $0.libraries.append(notes) } }

  func decide(_ capture: String, history: [FilingFeedback]) async -> FilingDecision {
    let library = state_.withLock {
      $0.captures.append(capture)
      return $0.libraries.last ?? []
    }
    // A plain sleep ignores cancellation, like a model call that cannot be stopped.
    if delay > .zero {
      await withCheckedContinuation { continuation in
        DispatchQueue.global().asyncAfter(deadline: .now() + Double(delay.components.seconds)) { continuation.resume() }
      }
    }
    return answer(library)
  }
}

private func filingCandidate(_ title: String, _ body: String) -> DictationRoutingCandidate {
  .init(destination: .init(noteID: UUID(), title: title), semanticContext: body, contentRevision: 1)
}

private func emptyUndone() -> UndoneFilings {
  let name = "content-filing-tests-\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: name)!
  defaults.removePersistentDomain(forName: name)
  return UndoneFilings(defaults: defaults)
}

private func filing(_ title: String) -> @Sendable ([FilingNote]) -> FilingDecision {
  { notes in
    notes.first { $0.title == title }.map { .file(noteID: $0.id, lead: 9) } ?? .hold(.leadTooSmall, lead: nil)
  }
}

private let unnamed = "The seedlings need repotting before the frost arrives."

private let library = [
  filingCandidate("Allotment", "beans, compost and the far corner that needs digging"),
  filingCandidate("Bike repair", "chain lube, brake pads, rear wheel truing"),
  filingCandidate("Inbox", ""),
]

private func route(
  _ text: String, _ service: ContentFilingService, _ candidates: [DictationRoutingCandidate] = library
) async -> DictationRoutingDecision {
  await TopicAwareDictationRouter(adjudicator: nil, contentFiling: service).route(
    transcript: text, candidates: candidates,
    inboxID: candidates.first { $0.destination.title == "Inbox" }?.destination.noteID
  )
}

private func isHeld(_ decision: DictationRoutingDecision) -> Bool {
  switch decision {
  case .inbox, .ambiguous: true
  case .resolved, .filing: false
  }
}

@Test func contentFilingFilesAnUnnamedCaptureThatTheRulesHeld() async {
  let engine = FakeEngine(answer: filing("Allotment"))
  let decision = await route(unnamed, ContentFilingService(engine: engine, undone: emptyUndone()))
  #expect(decision == .resolved(library[0].destination.noteID))
  let seen = engine.state_.withLock { $0 }
  #expect(seen.captures == [unnamed])
  #expect(seen.libraries.last?.map(\.title) == ["Allotment", "Bike repair"])
}

@Test func contentFilingHoldsStayInInbox() async {
  let engine = FakeEngine { _ in .hold(.modelsDisagree, lead: nil) }
  #expect(isHeld(await route(unnamed, ContentFilingService(engine: engine, undone: emptyUndone()))))
}

@Test func contentFilingIsNeverAskedAfterATimeWordOpening() async {
  let notes = [
    filingCandidate("Saturday Ceramics", "Glazing techniques and kiln temperatures"),
    filingCandidate("Garage Inventory", "Torque wrenches and socket sizes"),
  ]
  let engine = FakeEngine(answer: filing("Garage Inventory"))
  let decision = await route(
    "For Saturday, check the glazing and kiln temperatures.",
    ContentFilingService(engine: engine, undone: emptyUndone()), notes
  )
  #expect(isHeld(decision))
  #expect(engine.state_.withLock { $0.captures }.isEmpty)
}

private let twoParts =
  "The seedlings need repotting before the frost arrives. Also the rear wheel has started wobbling again."
private let splitByRules = "For Fleck, fix the dictation capsule. For Bike repair, order brake pads."
private let namedByRules = "For Fleck, fix the dictation capsule."
private let notes = [
  filingCandidate("Fleck", "dictation capsule release"),
  filingCandidate("Bike repair", "chain lube, brake pads, rear wheel truing"),
  filingCandidate("Inbox", ""),
]
private let fleck = DictationRoutingDecision.resolved(notes[0].destination.noteID)

private func filedNotes(_ decision: DictationRoutingDecision) -> Set<UUID> {
  let inbox = notes[2].destination.noteID
  switch decision {
  case .resolved(let id): return [id]
  case .filing(let plan): return Set(plan.outputs.map(\.destinationID).filter { $0 != inbox })
  case .inbox, .ambiguous: return []
  }
}

@Test func contentFilingLetsTheSecondTopicCheckDecideATwoPartCapture() async {
  let held = FakeEngine(verdict: .hold(.pieceElsewhere), answer: filing("Allotment"))
  #expect(isHeld(await route(twoParts, ContentFilingService(engine: held, undone: emptyUndone()))))
  #expect(held.state_.withLock { $0.captures } == [twoParts])
  #expect(held.state_.withLock { $0.checks.map(\.byRules) } == [false])
  let passed = FakeEngine(answer: filing("Allotment"))
  #expect(
    await route(twoParts, ContentFilingService(engine: passed, undone: emptyUndone()))
      == .resolved(library[0].destination.noteID))
}

@Test func contentFilingChecksARulesFilingAndHoldsWhenTold() async {
  let passed = FakeEngine(answer: filing("Fleck"))
  let filed = await route(namedByRules, ContentFilingService(engine: passed, undone: emptyUndone()), notes)
  #expect(filedNotes(filed) == [notes[0].destination.noteID])
  #expect(passed.state_.withLock { $0.checks.map(\.byRules) } == [true])
  let held = FakeEngine(verdict: .hold(.correction), answer: filing("Fleck"))
  #expect(await route(namedByRules, ContentFilingService(engine: held, undone: emptyUndone()), notes) == .inbox)
}

@Test func contentFilingChecksTheRecognizersOwnText() async {
  let engine = FakeEngine(answer: filing("Fleck"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  _ = await RecognizedCapture.$text.withValue("for flek um fix the dictation capsule") {
    await route(namedByRules, service, notes)
  }
  #expect(engine.state_.withLock { $0.checks.map(\.text) } == ["for flek um fix the dictation capsule"])
}

@Test func contentFilingHoldsARulesSplitAcrossTwoNotes() async {
  let engine = FakeEngine(answer: filing("Fleck"))
  #expect(await route(splitByRules, ContentFilingService(engine: engine, undone: emptyUndone()), notes) == .inbox)
  #expect(engine.state_.withLock { $0.checks }.isEmpty)
}

private let namedWithASecondClause = "Add this to Fleck, fix the dictation capsule, and the mint has aphids again."
private let unpunctuatedTwoTopics = "Fleck note fix the dictation capsule the mint has aphids again"

/// The shipping rules on their own, as they file with no content filing at all.
private func routeByRules(_ text: String) async -> DictationRoutingDecision {
  await TopicAwareDictationRouter(adjudicator: nil).route(
    transcript: text, candidates: notes, inboxID: notes[2].destination.noteID)
}

private func expectOnlyOneClauseFiles(_ service: ContentFilingService) async {
  #expect(filedNotes(await route(namedByRules, service, notes)) == [notes[0].destination.noteID])
  #expect(await route(namedWithASecondClause, service, notes) == .inbox)
  #expect(await route(unpunctuatedTwoTopics, service, notes) == .inbox)
  #expect(await route(splitByRules, service, notes) == .inbox)
  let heard = await RecognizedCapture.$text.withValue(namedWithASecondClause) {
    await route(namedByRules, service, notes)
  }
  #expect(heard == .inbox)
}

@Test func contentFilingWithoutModelsHoldsACaptureThatNamesNoNote() async {
  let hiring = [
    filingCandidate("Cedar Hiring", "Confirm interview schedule and employee onboarding, contractor eligibility"),
    filingCandidate("Oak Admissions", "Review interview schedule and transcript validation, student orientation"),
    filingCandidate("Inbox", ""),
  ]
  let text = "Review the contractor eligibility."
  let byRules = await TopicAwareDictationRouter(adjudicator: nil).route(
    transcript: text, candidates: hiring, inboxID: hiring[2].destination.noteID)
  #expect(byRules == .resolved(hiring[0].destination.noteID))
  let engine = FakeEngine(engine: .missing(["vocab.txt"]), answer: filing("Cedar Hiring"))
  #expect(await route(text, ContentFilingService(engine: engine, undone: emptyUndone()), hiring) == .inbox)
}

@Test(arguments: [
  "For Fleck, fix the dictation capsule.",
  "Um, add this to Fleck, fix the dictation capsule, please.",
  "Add this to the Fleck note: fix the dictation capsule.",
])
func aCaptureReadsAsOneClause(_ text: String) {
  #expect(SecondTopicCheck.isOneClause(text, filingTo: "Fleck", others: ["Bike repair"]))
}

@Test(arguments: [
  "For Fleck, fix the dictation capsule, scratch that.",
  "For Fleck, fix the dictation capsule for bike repair.",
  "For Fleck, fix the dictation capsule, купить молоко.",
  "Add this to Fleck, fix the dictation capsule, and remember to get back to her today.",
  "For Fleck, fix the dictation capsule\u{2014}the mint has aphids again.",
  "For Fleck, fix the dictation capsule.the mint has aphids again.",
  "Fleck note fix the dictation capsule the mint has aphids again. ",
  "Fleck note fix the dictation capsule the mint has aphids again\u{2026}",
  "Fleck note fix the dictation capsule the mint has aphids again\u{2014}",
])
func aCaptureDoesNotReadAsOneClause(_ text: String) {
  #expect(!SecondTopicCheck.isOneClause(text, filingTo: "Fleck", others: ["Bike repair"]))
}

@Test func theCapturesHeldWithoutModelsAreOnesTheRulesAloneFile() async {
  #expect(filedNotes(await routeByRules(namedWithASecondClause)) == [notes[0].destination.noteID])
  #expect(filedNotes(await routeByRules(unpunctuatedTwoTopics)) == [notes[0].destination.noteID])
  #expect(filedNotes(await routeByRules(splitByRules)).count == 2)
}

@Test(arguments: [FilingEngineState.missing(["vocab.txt"]), .failed("test")])
func contentFilingWithoutAUsableEngineFilesOnlyOneClause(_ state: FilingEngineState) async {
  let engine = FakeEngine(verdict: .hold(.correction), engine: state, answer: filing("Fleck"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  await expectOnlyOneClauseFiles(service)
  #expect(isHeld(await route(twoParts, service)))
  #expect(engine.state_.withLock { $0.captures.isEmpty && $0.checks.isEmpty })
}

@Test func contentFilingWithDamagedModelsFilesOnlyOneClause() async throws {
  let damaged = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: damaged) }
  for model in ["e5.mlmodelc", "ce.mlmodelc"] {
    try FileManager.default.createDirectory(
      at: damaged.appendingPathComponent(model), withIntermediateDirectories: true)
  }
  try Data("damaged".utf8).write(to: damaged.appendingPathComponent("vocab.txt"))
  let engine = FilingEngine(directory: damaged)
  while engine.state == .loading { try await Task.sleep(for: .milliseconds(20)) }
  guard case .failed = engine.state else {
    Issue.record("damaged models loaded as \(engine.state)")
    return
  }
  await expectOnlyOneClauseFiles(ContentFilingService(engine: engine, undone: emptyUndone()))
}

#if CLEAN_DICTATION_ENHANCED_CANDIDATE
  @Test func contentFilingUsesTheModelsOnceTheyArrive() async {
    let arrived = OSAllocatedUnfairLock<FakeEngine?>(initialState: nil)
    let engine = ReloadableFilingEngine(checking: false) { arrived.withLock { $0 } }
    let service = ContentFilingService(engine: engine, undone: emptyUndone())
    #expect(await route(namedWithASecondClause, service, notes) == .inbox)
    let models = FakeEngine(answer: filing("Fleck"))
    arrived.withLock { $0 = models }
    engine.reload()
    #expect(filedNotes(await route(namedWithASecondClause, service, notes)) == [notes[0].destination.noteID])
    #expect(models.state_.withLock { $0.checks.map(\.text) } == [namedWithASecondClause])
  }
#endif

@Test func contentFilingFallsBackWhenTheModelsFailAfterLoading() async {
  let engine = FakeEngine(verdict: .unusable, answer: filing("Fleck"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(filedNotes(await route(namedByRules, service, notes)) == [notes[0].destination.noteID])
  #expect(await route(splitByRules, service, notes) == .inbox)
  #expect(engine.state_.withLock { $0.checks.count } == 1)
  // The check that finds the failure already holds its own capture to the one-clause rule.
  let failing = ContentFilingService(
    engine: FakeEngine(verdict: .unusable, answer: filing("Fleck")), undone: emptyUndone())
  #expect(await route(namedWithASecondClause, failing, notes) == .inbox)
}

@Test(arguments: [(0.1, true), (0.7, false)])
func contentFilingGivesBothViewsOfACaptureOneWait(_ delay: Double, _ files: Bool) async {
  let engine = FakeEngine(checkDelay: .seconds(delay), answer: filing("Fleck"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone(), limit: .seconds(1))
  let clock = ContinuousClock()
  let start = clock.now
  let decision = await SpokenViewRouting.route(
    router: TopicAwareDictationRouter(adjudicator: nil, contentFiling: service),
    transcript: namedByRules,
    vocabularySwaps: [.init(term: "capsule", spoken: "capsul", occurrence: 0, termOccurrences: 1)],
    candidates: notes, inboxID: notes[2].destination.noteID, onShortlist: { _ in })
  #expect(start.duration(to: clock.now) < .milliseconds(1_300))
  #expect(engine.state_.withLock { $0.checks.count } == 2)
  #expect(filedNotes(decision) == (files ? [notes[0].destination.noteID] : []))
}

@Test(arguments: [FilingEngineState.ready, .loading])
func contentFilingHoldsWhenTheCheckRunsOutOfTime(_ state: FilingEngineState) async {
  let engine = FakeEngine(checkDelay: .seconds(5), engine: state, answer: filing("Fleck"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone(), limit: .milliseconds(200))
  let clock = ContinuousClock()
  let start = clock.now
  #expect(await route(namedByRules, service, notes) == .inbox)
  #expect(start.duration(to: clock.now) < .seconds(2))
}

@Test func contentFilingStopsWaitingWhenTheCaptureIsCancelled() async {
  let engine = FakeEngine(delay: .seconds(5), answer: filing("Allotment"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone(), limit: .seconds(4))
  let clock = ContinuousClock()
  let start = clock.now
  let task = Task { await service.destination(for: unnamed, in: library) }
  try? await Task.sleep(for: .milliseconds(50))
  task.cancel()
  #expect(await task.value == nil)
  #expect(start.duration(to: clock.now) < .seconds(2))
}

@Test func contentFilingNeverReceivesLockedNotes() async {
  let locked = library[0].destination.noteID
  let engine = FakeEngine(answer: filing("Allotment"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone(), locked: { [locked] })
  #expect(isHeld(await route(unnamed, service)))
  #expect(engine.state_.withLock { $0.libraries.last?.map(\.title) } == ["Bike repair"])
}

@Test func contentFilingIgnoresADeletedNote() async {
  let gone = UUID()
  let engine = FakeEngine { _ in .file(noteID: gone.uuidString, lead: 9) }
  #expect(isHeld(await route(unnamed, ContentFilingService(engine: engine, undone: emptyUndone()))))
}

@Test func contentFilingRevisesANoteWhenItsTitleOrBodyChanges() {
  let id = UUID()
  func revision(_ title: String, _ body: String) -> String? {
    ContentFilingService.filingNotes([
      .init(destination: .init(noteID: id, title: title), semanticContext: body, contentRevision: 1)
    ]).first?.revision
  }
  #expect(revision("Plot", "beans") == revision("Plot", "beans"))
  #expect(revision("Plot", "beans") != revision("Plot", "beans and peas"))
  #expect(revision("Plot", "beans") != revision("Allotment", "beans"))
}

@Test func contentFilingHoldsAnUndoneCaptureAndKeepsNoText() async {
  let undone = emptyUndone()
  let engine = FakeEngine(answer: filing("Allotment"))
  let service = ContentFilingService(engine: engine, undone: undone)
  service.recordUndo(of: unnamed, captureID: UUID())
  #expect(isHeld(await route("  " + unnamed.uppercased(), service)))
  #expect(engine.state_.withLock { $0.captures }.isEmpty)
  #expect(isHeld(await route("For Flek, the brake pads are stuck", serviceWithUndo("For Flek, the brake pads are stuck"))))
  let stored = undone.defaults.stringArray(forKey: "contentFilingUndoneCaptureDigests") ?? []
  #expect(stored.count == 1)
  #expect(stored.allSatisfy { $0.count == 101 && !$0.contains("seedlings") })
}

private func serviceWithUndo(_ text: String) -> ContentFilingService {
  let service = ContentFilingService(engine: nil, undone: emptyUndone())
  service.recordUndo(of: text, captureID: UUID())
  return service
}

@Test func contentFilingWithoutModelsAnswersAtOnce() async {
  let empty = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let engine = FilingEngine(directory: empty)
  #expect(engine.state == .missing(["e5.mlmodelc", "ce.mlmodelc", "vocab.txt"]))
  let clock = ContinuousClock()
  let start = clock.now
  #expect(isHeld(await route(unnamed, ContentFilingService(engine: engine, undone: emptyUndone()))))
  #expect(start.duration(to: clock.now) < .milliseconds(500))
}

@Test func contentFilingStopsWaitingForASlowEngine() async {
  let engine = FakeEngine(delay: .seconds(5), answer: filing("Allotment"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone(), limit: .milliseconds(200))
  let clock = ContinuousClock()
  let start = clock.now
  #expect(await service.destination(for: unnamed, in: library) == nil)
  #expect(start.duration(to: clock.now) < .seconds(2))
}

@Test func contentFilingIndexesOnceAfterSavesSettle() async {
  let engine = FakeEngine(answer: filing("Allotment"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone(), debounce: .milliseconds(100))
  for _ in 0..<5 {
    service.libraryChanged { library }
  }
  try? await Task.sleep(for: .milliseconds(600))
  #expect(engine.state_.withLock { $0.libraries.count } == 1)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["CONTENT_MODELS"] != nil))
func aCaptureNamingATitleTwoNotesShareGoesToInbox() async throws {
  let models = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CONTENT_MODELS"]))
  let engine = FilingEngine(directory: models)
  while engine.state == .loading { try await Task.sleep(for: .milliseconds(100)) }
  try #require(engine.state == .ready)
  let service = ContentFilingService(engine: engine, undone: emptyUndone(), limit: .seconds(30))
  let router = TopicAwareDictationRouter(adjudicator: nil, contentFiling: service)
  let candidates = [
    filingCandidate("Groceries", "oat milk, eggs, coffee beans for the weekly shop"),
    filingCandidate("Groceries", "dog food and cat litter from the pet shop"),
    filingCandidate("Bike repair", "chain lube, brake pads, rear wheel truing"),
    filingCandidate("Inbox", ""),
  ]
  let inbox = candidates[3].destination.noteID
  for text in [
    "oat milk and eggs, that goes with the Groceries.",
    "we are out of coffee beans, that goes with the Groceries.",
    "buy more oat milk for the weekly shop, that goes with the Groceries.",
    "Add this to Groceries, oat milk and eggs.",
  ] {
    let decision = await router.route(transcript: text, candidates: candidates, inboxID: inbox)
    switch decision {
    case .resolved(let id): #expect(id == inbox, "\(text)")
    case .filing: Issue.record("filed: \(text)")
    case .ambiguous, .inbox: break
    }
  }
}

@Test func theJudgeFilesACaptureTheScorerHeld() async {
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  engine.state_.withLock { $0.judgement = library[1].destination.noteID.uuidString }
  let decision = await route(unnamed, ContentFilingService(engine: engine, undone: emptyUndone()))
  #expect(decision == .resolved(library[1].destination.noteID))
  let judged = engine.state_.withLock { $0.judged }
  #expect(judged.map(\.text) == [unnamed])
  #expect(judged.map(\.held) == [nil])
}

@Test(arguments: [
  "Put the seedlings that need repotting in the inbox.",
  "The seedlings need repotting before the frost arrives, never mind.",
])
func theJudgeNeverSeesACaptureThatOptsOut(_ text: String) async {
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  engine.state_.withLock { $0.judgement = library[1].destination.noteID.uuidString }
  #expect(isHeld(await route(text, ContentFilingService(engine: engine, undone: emptyUndone()))))
  #expect(engine.state_.withLock { $0.judged }.isEmpty)
}

@Test(arguments: [SecondTopicHold.namesAnotherNote, .pieceElsewhere, .correction])
func theJudgeReopensOnlySomeSecondTopicHolds(_ why: SecondTopicHold) async {
  let engine = FakeEngine(verdict: .hold(why), answer: filing("Allotment"))
  engine.state_.withLock { $0.judgement = library[1].destination.noteID.uuidString }
  let decision = await route(unnamed, ContentFilingService(engine: engine, undone: emptyUndone()))
  let held = engine.state_.withLock { $0.judged }.map(\.held)
  if why == .namesAnotherNote {
    #expect(decision == .resolved(library[1].destination.noteID))
    #expect(held == [.check])
  } else {
    #expect(isHeld(decision))
    #expect(held.isEmpty)
  }
}

@Test func aStrayClauseKeepsAScorerFilingInInbox() async {
  let engine = FakeEngine(answer: filing("Allotment"))
  engine.state_.withLock {
    $0.stray = true
    $0.judgement = library[1].destination.noteID.uuidString
  }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let two = "The seedlings need repotting before the frost arrives, and the boiler engineer visits on friday."
  #expect(await route(two, service) == .inbox)
  #expect(engine.state_.withLock { $0.judged }.isEmpty)
  #expect(await route(unnamed, service) == .resolved(library[0].destination.noteID))
  #expect(engine.state_.withLock { $0.strayAsked } == 1)
}

private let fullTitled = [
  filingCandidate("Fleck features", "settings page ideas and toolbar polish"),
  filingCandidate("Fleck roadmap", "milestones and release order"),
  filingCandidate("Bike repair", "chain lube, brake pads, rear wheel truing"),
  filingCandidate("Inbox", ""),
]
private let settingsThought =
  "I want to start working on the settings page because the spacing feels a bit off."
private let fullTitleOpenings = [
  "For Fleck features, ", "For the Fleck features, ", "Fleck features: ", "Fleck features, ",
]

@Test(arguments: fullTitleOpenings, [SecondTopicHold.piecePoorFit, .pieceElsewhere])
func aFullTitleOpeningOutweighsAContentHold(_ opening: String, _ why: SecondTopicHold) async {
  let engine = FakeEngine(verdict: .hold(why), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(
    await route(opening + settingsThought, service, fullTitled)
      == .resolved(fullTitled[0].destination.noteID))
  let byRules = await rulesAlone(opening + settingsThought)
  #expect(engine.state_.withLock { $0.checks.map(\.byRules) } == [byRules])
}

private func rulesAlone(_ text: String) async -> Bool {
  await TopicAwareDictationRouter(adjudicator: nil).analyze(
    transcript: text, candidates: fullTitled, inboxID: fullTitled[3].destination.noteID
  ).abstention == nil
}

private func expectBaselineHold(_ engine: FakeEngine, byRules: Bool) {
  let seen = engine.state_.withLock { $0 }
  #expect(seen.checks.count <= 1)
  #expect(seen.checks.allSatisfy { $0.byRules == byRules })
  if !seen.checks.isEmpty { #expect(seen.judged.isEmpty) }
}

@Test(arguments: [
  "Fleck features, fix the toolbar spacing, no wait, put it in the other one.",
  "Fleck features, fix the toolbar spacing, and I think this should be in the archive.",
  "Fleck features, fix the toolbar spacing, and I think the buttons should be the same size, actually leave it.",
  "Fleck features, fix the toolbar spacing, and the Bike repair brake pads arrived.",
  "For Fleck features, fix the toolbar spacing, scratch that.",
])
func aFullTitleOpeningStillHoldsACorrectionOrASecondNote(_ text: String) async {
  let engine = FakeEngine(verdict: .hold(.pieceElsewhere), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(isHeld(await route(text, service, fullTitled)))
  expectBaselineHold(engine, byRules: await rulesAlone(text))
}

@Test func aFullTitleOpeningStillHoldsACorrectionThatCleanupDropped() async {
  let cleaned = "Fleck features, fix the toolbar spacing."
  let engine = FakeEngine(verdict: .hold(.pieceElsewhere), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(
    "Fleck features, fix the toolbar spacing, no wait, put it in the other one."
  ) {
    await route(cleaned, service, fullTitled)
  }
  #expect(isHeld(decision))
  expectBaselineHold(engine, byRules: await rulesAlone(cleaned))
}

@Test func aBenignActuallyAfterAFullTitleStillFilesWhenTheCheckSaysFile() async {
  let text = "Fleck features, I actually like the new toolbar spacing."
  let engine = FakeEngine(answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(await route(text, service, fullTitled) == .resolved(fullTitled[0].destination.noteID))
  let byRules = await rulesAlone(text)
  #expect(engine.state_.withLock { $0.checks.map(\.byRules) } == [byRules])
}

@Test func aSecondTitleTheCleanupDroppedCanStillReachTheJudge() async {
  let cleaned = "Fleck features, fix the toolbar spacing."
  let raw = "Fleck features, fix the toolbar spacing, and the Bike repair brake pads arrived."
  let engine = FakeEngine(verdict: .hold(.namesAnotherNote), answer: filing("Fleck features"))
  engine.state_.withLock { $0.judgement = fullTitled[0].destination.noteID.uuidString }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(raw) {
    await route(cleaned, service, fullTitled)
  }
  #expect(decision == .resolved(fullTitled[0].destination.noteID))
  let byRules = await rulesAlone(cleaned)
  let seen = engine.state_.withLock { $0 }
  #expect(seen.checks.map(\.byRules) == [byRules])
  #expect(seen.judged.map(\.held) == [.check])
}

private let noteAndInbox = "For Fleck features, fix the toolbar spacing. For Garden plans, order more seeds."

@Test func anUnknownSecondTitleLeavesANoteAndInboxPlan() async {
  let engine = FakeEngine(answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await route(noteAndInbox, service, fullTitled)
  guard case .filing(let plan) = decision else {
    Issue.record("expected a plan, got \(decision)")
    return
  }
  #expect(plan.reviewInboxID == fullTitled[3].destination.noteID)
  #expect(
    Set(plan.outputs.map(\.destinationID))
      == [fullTitled[0].destination.noteID, fullTitled[3].destination.noteID])
}

@Test(arguments: [SecondTopicHold.piecePoorFit, .pieceElsewhere])
func aNoteAndInboxPlanGetsNoTitleOverride(_ why: SecondTopicHold) async {
  let engine = FakeEngine(verdict: .hold(why), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(await route(noteAndInbox, service, fullTitled) == .inbox)
  let byRules = await rulesAlone(noteAndInbox)
  let seen = engine.state_.withLock { $0 }
  #expect(seen.checks.map(\.byRules) == [byRules])
  #expect(seen.judged.map(\.held) == (why == .piecePoorFit ? [.check] : []))
}

@Test(arguments: [SecondTopicResult.notReady, .hold(.failedCall)])
func aFullTitleOpeningDoesNotOutweighACheckThatDidNotAnswer(_ verdict: SecondTopicResult) async {
  let engine = FakeEngine(verdict: verdict, answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(await route("For Fleck features, " + settingsThought, service, fullTitled) == .inbox)
  let seen = engine.state_.withLock { $0 }
  #expect(seen.checks.count == 1)
  #expect(seen.judged.isEmpty)
}

@Test func aLockedNoteGetsNoTitleOverride() async {
  let locked = fullTitled[0].destination.noteID
  let engine = FakeEngine(verdict: .hold(.pieceElsewhere), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone(), locked: { [locked] })
  let text = "For Fleck features, " + settingsThought
  #expect(isHeld(await route(text, service, fullTitled)))
  expectBaselineHold(engine, byRules: await rulesAlone(text))
}

@Test func anUndoneCaptureGetsNoTitleOverride() async {
  let text = "For Fleck features, " + settingsThought
  let engine = FakeEngine(verdict: .hold(.pieceElsewhere), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  service.recordUndo(of: text, captureID: UUID())
  #expect(isHeld(await route(text, service, fullTitled)))
  expectBaselineHold(engine, byRules: await rulesAlone(text))
}

@Test(arguments: [SecondTopicHold.piecePoorFit, .pieceElsewhere])
func aOneWordTitleOpeningDoesNotOutweighAContentHold(_ why: SecondTopicHold) async {
  let engine = FakeEngine(verdict: .hold(why), answer: filing("Fleck"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(await route(namedByRules, service, notes) == .inbox)
  #expect(engine.state_.withLock { $0.checks.count } == 1)
}

@Test(arguments: [SecondTopicHold.piecePoorFit, .pieceElsewhere])
func partOfALongerTitleDoesNotOutweighAContentHold(_ why: SecondTopicHold) async {
  let candidates = [
    filingCandidate("Fleck features backlog", "settings page ideas and toolbar polish"),
    filingCandidate("Inbox", ""),
  ]
  let engine = FakeEngine(verdict: .hold(why), answer: filing("Fleck features backlog"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(isHeld(await route("For Fleck features, " + settingsThought, service, candidates)))
}

@Test(arguments: ["fleck features", "Fleck-features"])
func aTitleTwoNotesShareDoesNotOutweighAContentHold(_ twin: String) async {
  let candidates = fullTitled + [filingCandidate(twin, "older toolbar ideas")]
  let engine = FakeEngine(verdict: .hold(.pieceElsewhere), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(isHeld(await route("Fleck features, " + settingsThought, service, candidates)))
}

@Test func aCaptureSplitAcrossTwoFullTitlesStaysInInbox() async {
  let engine = FakeEngine(answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let text = "For Fleck features, fix the toolbar spacing. For Bike repair, order brake pads."
  #expect(await route(text, service, fullTitled) == .inbox)
  #expect(engine.state_.withLock { $0.checks }.isEmpty)
}

@Test(arguments: [true, false])
func aSameAttributeOnlyOutweighsAContentHoldWithBothOpenings(_ rawNamesTitle: Bool) async {
  let text = "Fleck features, \(settingsThought) The two toolbar buttons should be the same width."
  let raw = rawNamesTitle ? text : "\(settingsThought) The two toolbar buttons should be the same width."
  let engine = FakeEngine(verdict: .hold(.pieceElsewhere), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(raw) {
    await route(text, service, fullTitled)
  }
  #expect(decision == (rawNamesTitle ? .resolved(fullTitled[0].destination.noteID) : .inbox))
}

@Test(arguments: ["folder", "pages", "archive"])
func aSamePlaceDoesNotExcuseTheCorrectionCue(_ place: String) {
  let text = "Fleck features, the notes should be the same \(place)."
  #expect(SecondTopicCheck.isCorrection(text, filingTo: "Fleck features", allowingSameAttribute: true))
}
