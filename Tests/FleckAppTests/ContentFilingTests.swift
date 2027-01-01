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
    var optIns: [(text: String, destination: String)] = []
    var poorFitStaysClosed = false
    var checkVerdicts: [String: SecondTopicResult] = [:]
  }

  let state_ = OSAllocatedUnfairLock(initialState: State())
  let answer: @Sendable ([FilingNote]) -> FilingDecision
  let delay: Duration
  let verdict: SecondTopicResult
  let checkDelay: Duration
  let optInVerdict: SecondTopicResult?

  init(
    delay: Duration = .zero, verdict: SecondTopicResult = .file, checkDelay: Duration = .zero,
    engine: FilingEngineState = .ready, optInVerdict: SecondTopicResult? = nil,
    answer: @escaping @Sendable ([FilingNote]) -> FilingDecision
  ) {
    self.delay = delay
    self.answer = answer
    self.verdict = verdict
    self.checkDelay = checkDelay
    self.optInVerdict = optInVerdict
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
    held == .namesAnotherNote || (held == .piecePoorFit && !state_.withLock { $0.poorFitStaysClosed })
  }

  func judge(_ capture: String, held: FilingJudgeReason?) async -> String? {
    state_.withLock {
      $0.judged.append((capture, held))
      return $0.judgement
    }
  }

  func secondTopicCheck(_ text: String, destination: String, byRules: Bool) async -> SecondTopicResult {
    let verdict = state_.withLock {
      $0.checks.append((text, destination, byRules))
      return $0.checkVerdicts[text] ?? self.verdict
    }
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

  func secondTopicCheck(
    _ text: String, destination: String, byRules: Bool, allowingPoorFit: Bool
  ) async -> SecondTopicResult {
    guard allowingPoorFit else {
      return await secondTopicCheck(text, destination: destination, byRules: byRules)
    }
    state_.withLock { $0.optIns.append((text, destination)) }
    if let optInVerdict { return optInVerdict }
    return verdict == .hold(.piecePoorFit) ? .file : verdict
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

@Test(arguments: [
  ["Harbor Shift 6", "For Harbor Shift six, lower the ramp.", "Lower the ramp."],
  ["Harbor Shift Six", "For Harbor Shift 6, lower the ramp.", "Lower the ramp."],
  ["Phase 21", "For Phase twenty-one, order the tiles.", "Order the tiles."],
  ["Phase Twenty One", "For Phase 21, order the tiles.", "Order the tiles."],
  ["Foundry", "Four Foundry I poured four samples.", "I poured four samples."],
  ["Foundry", "4 Foundry, pour 4 samples.", "Pour 4 samples."],
  ["Paint Orders", "Four Paint Orders, order the purple tint.", "Order the purple tint."],
])
func spokenNumberVariantsDoNotChangeTheSavedPayload(_ example: [String]) async {
  let note = filingCandidate(example[0], "shift readings and equipment adjustments")
  let text = example[1]
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  #expect(await route(text, ContentFilingService(engine: engine, undone: emptyUndone()), [note])
    == .resolved(note.destination.noteID))
  #expect(OpeningProof.filedPayload(text, title: example[0])?.lowercased() == example[2].lowercased())
}

@Test func numberedCommandsRequireAgreementAndCannotPreferAnExactSpellingInATie() async {
  let digit = filingCandidate("Packing Cycle 5", "tape rolls and cartons")
  let spelling = filingCandidate("Packing Cycle Five", "parcels and labels")
  let other = filingCandidate("Dispatch Table", "loading records")
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let text = "For Packing Cycle 5, reorder the blue tape."
  for notes in [[digit, spelling], [spelling, digit]] {
    #expect(isHeld(await route(text, service, notes)))
  }
  let agrees = await RecognizedCapture.$text.withValue("For Packing Cycle five, reorder the blue tape.") {
    await route(text, service, [digit, other])
  }
  #expect(agrees == .resolved(digit.destination.noteID))
  for heard in [
    "Four Dispatch Table, reorder the blue tape.",
    "For Packing Cycle five, reorder the blue tape. Don't save this.",
  ] {
    #expect(isHeld(await RecognizedCapture.$text.withValue(heard) {
      await route(text, service, [digit, other])
    }))
  }
}

@Test(arguments: [
  ["Lanterns", "Four Lanterns cost a fortune."],
  ["Lanterns", "4 Lanterns and a spare battery."],
  ["Lanterns", "Four Lanterns"],
  ["Lanterns", "Four Lanterns, two ropes and a tent."],
  ["Lanterns", "Four Lanterns we ordered arrived broken."],
  ["Lanterns", "Four Lanterns we ordered yesterday arrived broken."],
  ["Lanterns", "Four Lanterns we ordered from the supplier arrived today."],
  ["Lanterns", "Four Lanterns we ordered for the porch cost too much."],
  ["Garden", "Four garden plant pots cracked overnight."],
  ["Garden", "Four garden, plant pots cracked overnight."],
  ["Kitchen", "4 kitchen light bulbs burned out."],
])
func aRealQuantityIsNotAFilingCue(_ example: [String]) async {
  let note = filingCandidate(example[0], "replacement equipment")
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  #expect(isHeld(await route(example[1], ContentFilingService(engine: engine, undone: emptyUndone()), [note])))
  #expect(OpeningProof.filedPayload(example[1], title: example[0]) == nil)
}

@Test func aSpokenNumberCannotBeCutToMatchAShorterTitle() async {
  let twenty = filingCandidate("Phase 20", "early floor plans")
  let twentyOne = filingCandidate("Phase 21", "later floor plans")
  let one = filingCandidate("Room 1", "furniture deliveries")
  let two = filingCandidate("Version 2", "software notes")
  let service = ContentFilingService(
    engine: FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }, undone: emptyUndone())
  let text = "For Phase twenty one, order the tiles."
  #expect(await route(text, service, [twenty, twentyOne]) == .resolved(twentyOne.destination.noteID))
  #expect(isHeld(await route(text, service, [twenty])))
  #expect(isHeld(await route("For Room one hundred, order the chairs.", service, [one])))
  #expect(OpeningProof.filedPayload(text, title: twenty.destination.title) == nil)
  #expect(OpeningProof.filedPayload("For Room one hundred, order the chairs.", title: one.destination.title) == nil)
  let alternatives = ["For Room one oh five, order the chairs.",
                      "For Version two point five, fix the crash."]
  for (utterance, note) in zip(alternatives, [one, two]) {
    #expect(isHeld(await route(utterance, service, [note])))
    #expect(OpeningProof.filedPayload(utterance, title: note.destination.title) == nil)
  }
  #expect(await route("For Phase twenty, one tile cracked while I was cutting it.", service, [twenty])
    == .resolved(twenty.destination.noteID))
  #expect(await route("For Version two, oh, fix the crash.", service, [two]) == .resolved(two.destination.noteID))
  #expect(await route("For Phase twenty point the bricks.", service, [twenty]) == .resolved(twenty.destination.noteID))
}

@Test func twoNumberedCommandsCannotFallThroughToTheFirstNote() async {
  let candidates = ["Packing Cycle 5", "Harbor Shift 6", "Well House 7"].map {
    filingCandidate($0, "")
  }
  let service = ContentFilingService(
    engine: FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }, undone: emptyUndone())
  for continuation in [
    "and for Harbor Shift six we need a longer ramp.",
    "for Harbor Shift six we need a longer ramp.",
    "and um for Harbor Shift six we need a longer ramp.",
    "and for Harbor Shift six the coach leaves at eight.",
    "and about Harbor Shift six, check the gauge.",
    "then regarding Harbor Shift six point five, check the ramp.",
    "and for Well House seven we need a pump.",
  ] {
    let text = "For Packing Cycle five, reorder the tape, " + continuation
    #expect(await route(text, service, candidates) == .inbox)
    #expect(await TopicAwareDictationRouter().route(transcript: text, candidates: candidates, inboxID: nil) == .inbox)
  }
}

@Test(arguments: [false, true])
func aSharedOpeningNeedsTheDistinctiveTitleInBothViews(_ reversed: Bool) async {
  let road = filingCandidate("Beacon Road Survey", "east crossing and retaining wall")
  let permit = filingCandidate("Beacon Permit", "permits for closing the road")
  let candidates = reversed ? [permit, road] : [road, permit]
  let service = ContentFilingService(
    engine: FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }, undone: emptyUndone())
  let text = "For Beacon Road Survey I want to mark the east crossing."
  #expect(await route(text, service, candidates) == .resolved(road.destination.noteID))
  #expect(await route("For Beacon Permit we will submit the application.", service, candidates)
    == .resolved(permit.destination.noteID))
  for heard in [
    "For Beacon I want to mark the east crossing.",
    "For Beacon Permit I want to mark the east crossing.",
    "For Beacon Road Survey I want to mark the east crossing. Actually file this in Beacon Permit.",
  ] {
    let result = await RecognizedCapture.$text.withValue(heard) { await route(text, service, candidates) }
    #expect(isHeld(result))
  }
  #expect(isHeld(await route(text, service, [permit])))
  let shortText = "For Beacon I want to submit the application."
  #expect(isHeld(await route(shortText, service, candidates)))
  let shortTitle = filingCandidate("Beacon", "general project paperwork")
  #expect(isHeld(await route(shortText, service, candidates + [shortTitle])))
  #expect(await route("For Beacon, I want to submit the application.", service, candidates + [shortTitle])
    == .resolved(shortTitle.destination.noteID))
  let filled = await RecognizedCapture.$text.withValue("Hmm, for Beacon Permit we will submit the application.") {
    await route("For Beacon Permit we will submit the application.", service, candidates)
  }
  #expect(filled == .resolved(permit.destination.noteID))
}

@Test func twoUnrelatedForPhrasesStillReachTheContentJudge() async {
  let note = filingCandidate("Food Log", "meals, recipes and groceries")
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  engine.state_.withLock { $0.judgement = note.destination.noteID.uuidString }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let text = "For breakfast we had eggs, and for lunch we had soup."
  #expect(await route(text, service, [note]) == .resolved(note.destination.noteID))
  #expect(engine.state_.withLock { $0.judged.map(\.text) } == [text])
}

@Test(arguments: [
  ["Dispatch Map", "Dispatch map, which shows the new gate, needs replacing."],
  ["Workshop Ledger", "Workshop ledger, it turns out, was wrong all week."],
  ["Valve Estimates", "Valve estimates, will not be final before Friday."],
])
func punctuationAloneDoesNotTurnATitleSubjectIntoACommand(_ example: [String]) async {
  let service = ContentFilingService(
    engine: FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }, undone: emptyUndone())
  let note = filingCandidate(example[0], "replacement gear, shifts and notes")
  #expect(isHeld(await route(example[1], service, [note])))
  #expect(await route("For \(example[0]) I need to order the new seal.", service, [note])
    == .resolved(note.destination.noteID))
}

@Test(arguments: [
  ["Team meeting", "The team meeting is at 9:30 now, they pushed it back."],
  ["TB test", "TB test is in November, not October."],
  ["Power bill", "The power bill was $1420, not $1240, I misread the last digit."],
  ["Mackintosh", "The Mackintosh is closed for the first Monday in August."],
])
func aStatementAboutANoteIsLeftToTheContentModels(_ example: [String]) async {
  let note = filingCandidate(example[0], "earlier text")
  let other = filingCandidate("Bike repair", "chain lube and brake pads")
  let candidates = [note, other]
  #expect(OpeningProof.proseSubjectNote(example[1], candidates: candidates, inboxID: nil) == nil)
  let service = ContentFilingService(engine: FakeEngine(answer: filing(example[0])), undone: emptyUndone())
  #expect(await route(example[1], service, candidates) == .resolved(note.destination.noteID))
}

@Test func anOpeningUsedAsProseDoesNotBlockIndependentEvidence() async {
  struct Evidence: TopicRoutingEvidenceProviding {
    let note: DictationRoutingCandidate

    func evidence(
      for span: String, candidates: [DictationRoutingCandidate], limit: Int
    ) async -> [TopicRoutingEvidence] {
      [.init(noteID: note.destination.noteID, contentRevision: note.contentRevision,
        score: 400, exactTermMatches: 3, excerpt: "pump, filter, sprinkler")]
    }
  }

  let subject = filingCandidate("Garden", "plants and seedlings")
  let maintenance = filingCandidate("Equipment Maintenance", "pump, filter, sprinkler")
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  let router = TopicAwareDictationRouter(evidence: Evidence(note: maintenance),
    contentFiling: ContentFilingService(engine: engine, undone: emptyUndone()))
  let candidates = [subject, maintenance]
  let text = "Garden is flooded because the sprinkler pump filter cracked."
  #expect(await router.route(transcript: text, candidates: candidates, inboxID: nil)
    == .resolved(maintenance.destination.noteID))
}

@Test func correctingOnlyAKnownMisheardFirstWordKeepsTheSpokenTitleSuffix() async {
  let feature = filingCandidate("Fleck Features", "upload controls and status indicators")
  let roadmap = filingCandidate("Fleck Roadmap", "milestones and review dates")
  let candidates = [roadmap, feature]
  let service = ContentFilingService(
    engine: FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }, undone: emptyUndone())
  let swap = VocabularySwap(term: "Fleck", spoken: "Fluck", occurrence: 0, termOccurrences: 1)
  for lead in ["", "For "] {
    let tail = " Features I want a status dot beside the upload button."
    let corrected = lead + "Fleck" + tail
    let heard = lead + "Fluck" + String(tail.dropLast())
    let decision = await RecognizedCapture.$text.withValue(heard) {
      await SpokenViewRouting.route(
        router: TopicAwareDictationRouter(contentFiling: service), transcript: corrected, vocabularySwaps: [swap],
        candidates: candidates, inboxID: nil, onShortlist: { _ in }
      )
    }
    #expect(decision == .resolved(feature.destination.noteID))
  }
}

@Test func correctingTheFirstWordCannotInventTheSuffixOrBreakASuffixTie() async {
  let feature = filingCandidate("Fleck Features", "upload controls and status indicators")
  let roadmap = filingCandidate("Fleck Roadmap", "milestones and review dates")
  let features = filingCandidate("Features", "release notes for another product")
  let rival = filingCandidate("Flint Roadmap", "road construction")
  let service = ContentFilingService(
    engine: FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }, undone: emptyUndone())
  for (targets, heard, corrected) in [
    ([roadmap, feature], "For Fluck fixtures I want a taller panel.", "For Fleck Features I want a taller panel."),
    ([roadmap, feature], "For Flock Features I want a taller panel.", "For Fleck Features I want a taller panel."),
    ([feature, roadmap, features], "For Fluck Features I want a taller panel.", "For Fleck Features I want a taller panel."),
    ([roadmap, feature, rival], "For Flug Roadmap I will move the deadline.", "For Fleck Roadmap I will move the deadline."),
    ([feature, roadmap], "Fluck Features, which were discussed, cost more.", "Fleck Features, which were discussed, cost more."),
  ] {
    let decision = await RecognizedCapture.$text.withValue(heard) { await route(corrected, service, targets) }
    #expect(isHeld(decision))
  }
}

@Test func anUncorrectedMisheardFirstWordNeedsAUniqueExactSuffixAndAStandaloneThought() async {
  let roadmap = filingCandidate("Fleck Roadmap", "milestones and review dates")
  let features = filingCandidate("Fleck Features", "controls and status indicators")
  let rival = filingCandidate("Flint Roadmap", "road construction")
  let literal = filingCandidate("Flug Roadmap", "flight plan")
  let service = ContentFilingService(
    engine: FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }, undone: emptyUndone())
  let text = "For Flug Roadmap we need to move the meeting to noon."
  #expect(await route(text, service, [features, roadmap]) == .resolved(roadmap.destination.noteID))
  #expect(await route(text, service, [literal, roadmap]) == .resolved(literal.destination.noteID))
  for (utterance, targets) in [
    (text, [roadmap, rival]),
    ("Flug Roadmap, which we revised yesterday, needs approval.", [roadmap, features]),
    ("For Flug round maps we need a larger printer.", [roadmap, features]),
    ("For Fluke Roadmap, move the meeting to noon.", [roadmap, features]),
  ] {
    #expect(isHeld(await route(utterance, service, targets)))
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

private let settingsRivalBody =
  "The buttons on the settings page should be the same size. Tighten spacing, align button margins and reduce vertical padding."
private let settingsOpeningText =
  "Fleck features: I want the settings buttons to be the same size and the spacing needs to be a bit tighter."

private func settingsCandidates(_ rivalTitle: String) -> [DictationRoutingCandidate] {
  let mixed = Array(
    repeating:
      "Search speed, capture history, editor undo, Markdown rendering, and palette selection. Reference formatting, exports and app launch performance.",
    count: 18
  ).joined(separator: " ")
  return [
    filingCandidate("Fleck features", mixed),
    filingCandidate("Fleck roadmap", "Release milestones and dictation across notes."),
    filingCandidate("School", "Chemistry and computing class notes."),
    filingCandidate("SAT", "Math and reading practice."),
    filingCandidate("Studio website", "Web design."),
    filingCandidate("Travel planning", "Bookings."),
    filingCandidate("Groceries", "Shopping."),
    filingCandidate(rivalTitle, settingsRivalBody),
    filingCandidate("Inbox", ""),
  ]
}

@Test(arguments: ["Settings buttons", "Settings"])
func aJudgeCannotMoveAVerifiedOpeningToAnotherNote(_ rivalTitle: String) async {
  let candidates = settingsCandidates(rivalTitle)
  let engine = FakeEngine(verdict: .hold(.namesAnotherNote), answer: filing("Fleck features"))
  engine.state_.withLock { $0.judgement = candidates[7].destination.noteID.uuidString }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(settingsOpeningText) {
    await route(settingsOpeningText, service, candidates)
  }
  #expect(decision == .inbox)
  let seen = engine.state_.withLock { $0 }
  #expect(seen.checks.map(\.byRules) == [true])
  #expect(seen.judged.map(\.held) == [.check])
}

@Test func aJudgeCanRescueAVerifiedOpeningToTheSameNote() async {
  let candidates = settingsCandidates("Settings buttons")
  let engine = FakeEngine(verdict: .hold(.namesAnotherNote), answer: filing("Fleck features"))
  engine.state_.withLock { $0.judgement = candidates[0].destination.noteID.uuidString }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(settingsOpeningText) {
    await route(settingsOpeningText, service, candidates)
  }
  #expect(decision == .resolved(candidates[0].destination.noteID))
  let seen = engine.state_.withLock { $0 }
  #expect(seen.checks.map(\.byRules) == [true])
  #expect(seen.judged.map(\.held) == [.check])
}

@Test func aJudgeCanRescueAVerifiedOpeningAfterFillerCleanup() async {
  let candidates = settingsCandidates("Settings buttons")
  let raw =
    "Fleck features, um, I want the settings buttons to be the same size and the spacing needs to be a bit tighter."
  let engine = FakeEngine(verdict: .hold(.namesAnotherNote), answer: filing("Fleck features"))
  engine.state_.withLock { $0.judgement = candidates[0].destination.noteID.uuidString }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(raw) {
    await route(settingsOpeningText, service, candidates)
  }
  #expect(decision == .resolved(candidates[0].destination.noteID))
  let seen = engine.state_.withLock { $0 }
  #expect(seen.checks.map(\.byRules) == [true])
  #expect(seen.judged.map(\.held) == [.check])
}

@Test func aVerifiedOpeningWithDivergentRawIsNotReassignedByTheJudge() async {
  let candidates = settingsCandidates("Settings buttons")
  let cleaned = "Fleck features, fix the toolbar spacing."
  let raw =
    "Fleck features, fix the toolbar spacing, and the Settings buttons should be the same size."
  let engine = FakeEngine(verdict: .hold(.namesAnotherNote), answer: filing("Fleck features"))
  engine.state_.withLock { $0.judgement = candidates[7].destination.noteID.uuidString }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(raw) {
    await route(cleaned, service, candidates)
  }
  #expect(decision == .inbox)
  let seen = engine.state_.withLock { $0 }
  #expect(seen.judged.map(\.held) == [.check])
}

@Test func aLaterTimedTaskAfterAFullTitleStaysHeld() async {
  let engine = FakeEngine(verdict: .hold(.piecePoorFit), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let text = "Fleck features tidy the toolbar and next week I need to call the plumber."
  #expect(isHeld(await route(text, service, fullTitled)))
}

@Test func aTitleThatOnlyStartsWithATimeWordCanOpenACapture() async {
  let candidates = [filingCandidate("Morning run", "park loops and pace"), filingCandidate("Inbox", "")]
  let engine = FakeEngine(verdict: .hold(.piecePoorFit), answer: filing("Morning run"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(
    await route("Morning run we need to loop the park twice.", service, candidates)
      == .resolved(candidates[0].destination.noteID))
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

private let opening = [
  filingCandidate("Fleck features", "settings page ideas and toolbar polish"),
  filingCandidate("Bike repair", "chain lube, brake pads, rear wheel truing"),
  filingCandidate("Inbox", ""),
]
private let openingFiled = DictationRoutingDecision.resolved(opening[0].destination.noteID)
private let noPause = "Fleck features the toolbar spacing feels tight"

@Test(arguments: [true, false])
func aNoPauseExactOpeningRescuesALegacyHold(_ scorerNamesTheNote: Bool) async {
  let answer: @Sendable ([FilingNote]) -> FilingDecision
  if scorerNamesTheNote {
    answer = filing("Fleck features")
  } else {
    answer = { _ in .hold(.leadTooSmall, lead: nil) }
  }
  let engine = FakeEngine(verdict: .hold(.piecePoorFit), answer: answer)
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(await route(noPause, service, opening) == openingFiled)
  let optIns = engine.state_.withLock { $0.optIns }
  #expect(optIns.map(\.destination) == [opening[0].destination.noteID.uuidString])
}

@Test(arguments: [
  SecondTopicResult.hold(.pieceElsewhere), .hold(.namesAnotherNote), .hold(.correction),
  .hold(.notIndexed), .hold(.failedCall), .hold(.piecePoorFit), .notReady, .unusable,
])
func aRescueCheckThatDoesNotFileKeepsTheLegacyHold(_ verdict: SecondTopicResult) async {
  let engine = FakeEngine(
    verdict: .hold(.piecePoorFit), optInVerdict: verdict, answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(await route(noPause, service, opening) == .inbox)
  #expect(engine.state_.withLock { $0.optIns.count } == 1)
}

@Test(arguments: [
  SecondTopicResult.hold(.pieceElsewhere), .hold(.correction), .hold(.notIndexed), .hold(.failedCall),
  .notReady,
])
func onlyALegacyPoorFitIsCheckedAgain(_ verdict: SecondTopicResult) async {
  let engine = FakeEngine(verdict: verdict, optInVerdict: .file, answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(await route(noPause, service, opening) == .inbox)
  #expect(engine.state_.withLock { $0.optIns }.isEmpty)
}

@Test func aPunctuatedOpeningIsLeftToTheShippingRoute() async {
  let engine = FakeEngine(verdict: .hold(.piecePoorFit), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(await route("Fleck features— the toolbar spacing feels tight", service, opening) == .inbox)
  #expect(engine.state_.withLock { $0.optIns }.isEmpty)
}

@Test(arguments: [SecondTopicResult.file, .hold(.pieceElsewhere)])
func aPoorFitTheJudgeCannotReopenIsStillCheckedElsewhere(_ optInVerdict: SecondTopicResult) async {
  let engine = FakeEngine(
    verdict: .hold(.piecePoorFit), optInVerdict: optInVerdict, answer: filing("Fleck features"))
  engine.state_.withLock { $0.poorFitStaysClosed = true }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(await route(noPause, service, opening) == (optInVerdict == .file ? openingFiled : .inbox))
  #expect(engine.state_.withLock { $0.optIns.count } == 1)
  #expect(engine.state_.withLock { $0.judged }.isEmpty)
}

@Test func aNoteLockedDuringTheOptInCheckIsNotFiled() async {
  let engine = FakeEngine(verdict: .hold(.piecePoorFit), answer: filing("Fleck features"))
  let note = opening[0].destination.noteID
  let service = ContentFilingService(
    engine: engine, undone: emptyUndone(),
    locked: { engine.state_.withLock { $0.optIns.isEmpty } ? [] : [note] })
  #expect(await route(noPause, service, opening) == .inbox)
  #expect(engine.state_.withLock { $0.optIns.count } == 1)
}

private struct SplitEvidence: TopicRoutingEvidenceProviding {
  func evidence(
    for span: String, candidates _: [DictationRoutingCandidate], limit _: Int
  ) async -> [TopicRoutingEvidence] {
    let index = span.contains("brake") ? 1 : 0
    return [
      TopicRoutingEvidence(
        noteID: opening[index].destination.noteID, contentRevision: opening[index].contentRevision,
        score: 400, exactTermMatches: 3, excerpt: "")
    ]
  }
}

@Test func anUnrepresentableSplitIsNotRescued() async {
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  let router = TopicAwareDictationRouter(
    evidence: SplitEvidence(), adjudicator: nil, allowMultiNoteFiling: false,
    contentFiling: ContentFilingService(engine: engine, undone: emptyUndone()))
  let text = noPause + " also order new brake pads"
  let inbox = opening[2].destination.noteID
  let analysis = await router.analyze(transcript: text, candidates: opening, inboxID: inbox)
  #expect(analysis.abstention == .unrepresentableSplit)
  let decision = await router.route(transcript: text, candidates: opening, inboxID: inbox)
  #expect(decision == .ambiguous(analysis.suggestedChoices))
  #expect(engine.state_.withLock { $0.optIns }.isEmpty)
}

@Test func aStrayClauseStopsARescue() async {
  let engine = FakeEngine(verdict: .hold(.piecePoorFit), answer: { _ in .hold(.leadTooSmall, lead: nil) })
  engine.state_.withLock { $0.stray = true }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let text = noPause + ". The boiler engineer visits on Friday."
  #expect(isHeld(await route(text, service, opening)))
}

@Test func anOpeningTwoNotesShareIsNotRescued() async {
  let shared = opening + [filingCandidate("Fleck features", "release notes")]
  let engine = FakeEngine(verdict: .hold(.piecePoorFit), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(isHeld(await route(noPause, service, shared)))
  #expect(engine.state_.withLock { $0.optIns }.isEmpty)
}

@Test func aLegacyFilingStaysWhenTheNewGuardsWouldBlockIt() async {
  let engine = FakeEngine(answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let text = "Fleck features, I actually like the new toolbar spacing."
  #expect(await route(text, service, opening) == openingFiled)
  #expect(engine.state_.withLock { $0.optIns }.isEmpty)
}

@Test func aLegacyJudgeFilingStaysWhenCleanupDroppedASecondTitle() async {
  let cleaned = "Fleck features, fix the toolbar spacing."
  let raw = "Fleck features, fix the toolbar spacing, and the Bike repair brake pads arrived."
  let engine = FakeEngine(verdict: .hold(.namesAnotherNote), answer: filing("Fleck features"))
  engine.state_.withLock { $0.judgement = opening[0].destination.noteID.uuidString }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(raw) {
    await route(cleaned, service, opening)
  }
  #expect(decision == openingFiled)
  #expect(engine.state_.withLock { $0.optIns }.isEmpty)
}

@Test func aLegacyNoteAndInboxPlanIsRetained() async {
  let engine = FakeEngine(answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await route(noteAndInbox, service, fullTitled)
  guard case .filing(let plan) = decision else {
    Issue.record("expected a plan, got \(decision)")
    return
  }
  #expect(plan.reviewInboxID == fullTitled[3].destination.noteID)
  #expect(engine.state_.withLock { $0.optIns }.isEmpty)
}

@Test func aBlockedRedirectionLeavesTheLegacyChoicesAlone() async {
  let text = "Fleck features the toolbar spacing feels tight, actually put it in the archive"
  let analysis = await TopicAwareDictationRouter(adjudicator: nil).analyze(
    transcript: text, candidates: opening, inboxID: opening[2].destination.noteID)
  #expect(analysis.abstention == .noEvidence || analysis.abstention == .contested)
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(await route(text, service, opening) == .ambiguous(analysis.suggestedChoices))
  #expect(engine.state_.withLock { $0.optIns }.isEmpty)
}

@Test func aRedirectionOnlyTheRecognizerHeardBlocksARescue() async {
  let engine = FakeEngine(verdict: .hold(.piecePoorFit), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(noPause + " actually put it in the archive") {
    await route(noPause, service, opening)
  }
  #expect(isHeld(decision))
  #expect(engine.state_.withLock { $0.optIns }.isEmpty)
}

@Test(arguments: [true, false])
func aTypedAliasRescuesOnlyThroughItsTrustedText(_ trusted: Bool) async {
  let raw = "Flex features the toolbar spacing feels tight"
  let engine = FakeEngine(verdict: .hold(.piecePoorFit), answer: filing("Fleck features"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(raw) {
    await RecognizedCapture.$trustedRoutingText.withValue(trusted ? noPause : nil) {
      await route(noPause, service, opening)
    }
  }
  #expect(decision == (trusted ? openingFiled : .inbox))
  let seen = engine.state_.withLock { $0 }
  #expect(seen.checks.map(\.text) == [raw])
  #expect(seen.optIns.map(\.text) == (trusted ? [raw] : []))
}

private let errandNotes = [
  filingCandidate("School", "homework, teachers and lab reports"),
  filingCandidate("Bike repair", "chain lube, brake pads, rear wheel truing"),
  filingCandidate("Inbox", ""),
]

@Test(arguments: [
  ("Groceries, buy three apples, no wait, four apples", "Groceries"),
  ("Groceries, add milk to the list, scratch that, add eggs.", "Groceries"),
  ("invoices, add the Stripe invoice, no wait, use QuickBooks.", "Invoices"),
  ("Add to appointments. The test flight build review is at 2 p.m., not 3 p.m.", "Appointments"),
  ("Project plan. Quick update on the website. The homepage is done.", "Project Plan"),
  ("Um, notes, add a reminder to call the bank.", "Notes"),
  ("Uh, add the project plan. Move the launch to April 2nd.", "Project Plan"),
  ("Add the tax notes, store the receipts and one password.", "Tax Notes"),
  ("Ah, project plan, at the launch date, March 4th", "Project Plan"),
])
func aLiteralOpeningSurvivesRecognizerPunctuationAndPayloadRepairs(_ text: String, _ title: String) async {
  let candidate = filingCandidate(title, "")
  let candidates = [candidate, filingCandidate("Other arrangements", ""), filingCandidate("Inbox", "")]
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(text) {
    await route(text, service, candidates)
  }
  #expect(outputs(decision) == [candidate.destination.noteID])
}

@Test(arguments: [
  ("Groceries, buy three apples, no wait, Recipes, bake four apples.", "Groceries", "Recipes"),
  ("Groceries, add milk to the list, scratch that, put this in Recipes.", "Groceries", "Recipes"),
  ("Invoices, add the Stripe invoice, no wait, put this in Tax Notes.", "Invoices", "Tax Notes"),
  ("Add to appointments. Put this in Groceries instead.", "Appointments", "Groceries"),
  ("Project plan. Quick update. This goes in Meeting Notes.", "Project Plan", "Meeting Notes"),
  ("Meeting notes, stand-up, design review, and client call.", "Meeting Notes", "Design Review"),
  ("Um, notes, add a reminder, then put this in Appointments.", "Notes", "Appointments"),
  ("Uh, add the project plan.", "Project Plan", "Meeting Notes"),
  ("Add the tax notes, scratch that.", "Tax Notes", "Invoices"),
  ("Ah, project plan, cancel this note.", "Project Plan", "Meeting Notes"),
  ("Add to lecture notes, review the slides. Add this to Class Notes.", "Lecture Notes", "Class Notes"),
  ("Add to thesis ideas, on Reading Notes, cite Anthropic.", "Thesis Ideas", "Reading Notes"),
])
func literalOpeningCannotRescueASecondNoteOrCancellation(_ text: String, _ title: String, _ rival: String) async {
  let candidate = filingCandidate(title, "")
  let candidates = [candidate, filingCandidate(rival, ""), filingCandidate("Inbox", "")]
  let proof = OpeningProof.resolve(
    transcript: text, heard: text, trusted: nil, candidates: candidates,
    inboxID: candidates.last?.destination.noteID, punctuatedOnly: true)
  if case .verified(let opening) = proof { #expect(!opening.guardsPass) }
  let engine = FakeEngine(verdict: .hold(.namesAnotherNote)) { _ in .hold(.leadTooSmall, lead: nil) }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(text) {
    await route(text, service, candidates)
  }
  #expect(isHeld(decision))
}

@Test(arguments: [
  ("Add to lecture notes, post hog tracks the onboarding funnel", "Lecture Notes"),
  ("Add to thesis ideas, on the reading list, cite Anthropic.", "Thesis Ideas"),
])
func onePayloadDirectOrdersDoNotDependOnContentFit(_ text: String, _ title: String) async {
  let candidate = filingCandidate(title, "")
  let candidates = [candidate, filingCandidate("Reading Notes", ""), filingCandidate("Inbox", "")]
  let engine = FakeEngine(verdict: .hold(.piecePoorFit)) { _ in .hold(.leadTooSmall, lead: nil) }
  engine.state_.withLock { $0.stray = true }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(outputs(await route(text, service, candidates)) == [candidate.destination.noteID])
}

@Test func aDirectOrderKeepsAnIndependentSecondPayloadHeld() async {
  let candidates = [filingCandidate("Lecture Notes", ""), filingCandidate("Inbox", "")]
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  engine.state_.withLock { $0.stray = true }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(isHeld(await route("Add to lecture notes, review the slides. The freezer stopped working.", service, candidates)))
}

@Test func aFullStopOpeningKeepsAnAlreadyPassingContentCheck() async {
  let capture = "Bike. The bell dropped off while she was riding through the underpass and she needs a new one."
  let normalized = "bike, the bell dropped off while she was riding through the underpass and she needs a new one."
  let note = filingCandidate("Bike", "bell, riding")
  let candidates = [note, filingCandidate("Inbox", "")]
  let engine = FakeEngine(answer: filing("Bike"))
  engine.state_.withLock { $0.checkVerdicts[normalized] = .hold(.pieceElsewhere) }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(outputs(await route(capture, service, candidates)) == [note.destination.noteID])
  #expect(engine.state_.withLock { $0.checks.map(\.text) } == [capture])
}

private let longRenovation = "Renovation. The contractor measured the kitchen cabinets. No, wait. The 10th. "
  + String(repeating: "The contractor measured the kitchen cabinets today. ", count: 10)

@Test func aLongNamedCaptureChecksTheOpeningAndKeepsTheWholePayload() async {
  let capture = longRenovation + "The weather turned chilly after dinner."
  let note = filingCandidate("Renovation", "Measurements for the kitchen cabinet remodel")
  let candidates = [note, filingCandidate("Travel Packing", "Passports, sun cream and luggage"), filingCandidate("Inbox", "")]
  let engine = FakeEngine { _ in .hold(.tooLong, lead: nil) }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(capture) { await route(capture, service, candidates) }
  #expect(decision == .resolved(note.destination.noteID))
  #expect(engine.state_.withLock { $0.checks.map(\.text) } == ["the contractor measured the kitchen cabinets."])
}

@Test(arguments: [
  "Travel Packing, check the passport.", "For Travel Packing arrange the luggage.",
  "Actually put this in the archive.", "Cancel this capture.", "Switching topics. Pick up the new tickets.",
])
func aLongOpeningDoesNotOverrideARealSecondDirection(_ ending: String) async {
  let capture = longRenovation
  let heard = capture + ending
  let candidates = [
    filingCandidate("Renovation", "Measurements for the kitchen cabinet remodel"),
    filingCandidate("Travel Packing", "Passports, sun cream and luggage"), filingCandidate("Inbox", ""),
  ]
  let service = ContentFilingService(engine: FakeEngine { _ in .hold(.tooLong, lead: nil) }, undone: emptyUndone())
  #expect(isHeld(await RecognizedCapture.$text.withValue(heard) {
    await route(capture, service, candidates)
  }))
}

@Test func aLongOpeningDoesNotOverrideLocksUndoOrAModelFailure() async {
  let note = filingCandidate("Renovation", "Measurements for the kitchen cabinet remodel")
  let candidates = [note, filingCandidate("Travel Packing", "Passports, sun cream and luggage"), filingCandidate("Inbox", "")]
  let undone = emptyUndone()
  undone.insert(longRenovation, captureID: UUID())
  let engine = FakeEngine { _ in .hold(.tooLong, lead: nil) }
  let broken = FakeEngine(verdict: .hold(.failedCall)) { _ in .hold(.tooLong, lead: nil) }
  let services = [
    ContentFilingService(engine: engine, undone: emptyUndone(), locked: { [note.destination.noteID] }),
    ContentFilingService(engine: engine, undone: undone),
    ContentFilingService(engine: broken, undone: emptyUndone()),
  ]
  for service in services {
    #expect(isHeld(await RecognizedCapture.$text.withValue(longRenovation) {
      await route(longRenovation, service, candidates)
    }))
  }
}

@Test func aLongRulesFilingSurvivesANonRoutingContrast() async {
  let capture = "Hiring, I want to write up the interview with the second candidate before the debrief so the others don't sway me, um, overall I'd move her forward, she was strongest on debugging, we gave her the flaky upload test, and instead of guessing she asked how often it failed and on which machines, then added logging before touching any code."
  let note = filingCandidate("Hiring", "Interview schedule and candidates.")
  let candidates = [note, filingCandidate("Inbox", ""), filingCandidate("Groceries", "Fruit and drinks")]
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  engine.state_.withLock { $0.checkVerdicts[capture] = .hold(.correction) }
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(await RecognizedCapture.$text.withValue(capture) {
    await route(capture, service, candidates)
  } == .resolved(note.destination.noteID))
  #expect(engine.state_.withLock { !$0.checks.contains { $0.text == capture } })
}

@Test(arguments: [
  "Family calendar at 3 I'm picking up Layla at the station not the airport.",
  "For family calendar set the oven timer at 3 so I don't forget before pickup.",
])
func anExactCalendarOpeningIsNotMadeAmbiguousByItsTimeOrPlace(_ capture: String) async {
  let note = filingCandidate("Family calendar", "Appointments, pickups and shared events")
  let candidates = [note, filingCandidate("SAT", "Study for the practice test"), filingCandidate("Inbox", "")]
  let service = ContentFilingService(
    engine: FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }, undone: emptyUndone())
  #expect(await RecognizedCapture.$text.withValue(capture) {
    await route(capture, service, candidates)
  } == .resolved(note.destination.noteID))
}

private func outputs(_ decision: DictationRoutingDecision) -> [UUID] {
  switch decision {
  case .resolved(let id): [id]
  case .filing(let plan): plan.outputs.map(\.destinationID)
  case .inbox, .ambiguous: []
  }
}

private let explicitNamedNotes = [
  "Orchard", "Orchard Journal", "Project Atlas", "Receipts", "Retrospective", "Lab Records",
  "Art Books", "Lighting", "Print Queue", "Research Log", "Inventory", "Maintenance", "Desk Notes",
  "Backlog", "Toolbox", "Volunteers", "Running", "Cameras", "To File", "Inbox",
].map { filingCandidate($0, "Earlier unrelated note material") }

@Test(arguments: [
  ["Orchard water the tomato seedlings on Friday.", "Orchard"],
  ["Orchard journal check the grafts after lunch.", "Orchard Journal"],
  ["Project Atlas confirm the courier pickup.", "Project Atlas"],
  ["ProjectAtlas check the printer cartridge.", "Project Atlas"],
  ["project-atlas reserve the small conference room.", "Project Atlas"],
  ["Receipts what did the clerk charge for shipping?", "Receipts"],
  ["For Retrospective, a checklist for rotating meeting facilitators.", "Retrospective"],
  ["Add to Lab Records. Bring two clean sample vials.", "Lab Records"],
  ["Add this to Lab Records: the red lead broke during setup.", "Lab Records"],
  ["Please file the warranty slip in Receipts.", "Receipts"],
  ["Can you add the botanical sketchbook to Art Books?", "Art Books"],
  ["Lighting schedule the inspection May 4, actually no, May 5.", "Lighting"],
  ["Print queue print the blue labels instead of the green ones.", "Print Queue"],
  ["Research Log I saw six finches at the feeder.", "Research Log"],
  ["For Inventory we need another spare cable.", "Inventory"],
  ["Maintenance the garage shutter will not close fully.", "Maintenance"],
  ["Desk notes my copper lamp stopped working.", "Desk Notes"],
  ["Maintenance no more batteries from that supplier.", "Maintenance"],
  ["Volunteers someone needs to collect the name badges.", "Volunteers"],
  ["Cameras half the images have a bright spot.", "Cameras"],
  ["Backlog, review the export screen on Tuesday.", "Backlog"],
  ["Toolbox let’s put fresh blades in the utility knife.", "Toolbox"],
  ["To File review the school permission slip.", "To File"],
  ["Add to Art Books. Pack spare pens and the green notebook.", "Art Books"],
  ["Put this in Research Log. Shake the container before it goes in the bath.", "Research Log"],
  ["Receipts charge Aster 540 instead of 450.", "Receipts"],
])
func aStandalonePayloadProvesACompleteOpeningTitle(_ input: [String]) throws {
  let inbox = explicitNamedNotes.last?.destination.noteID
  let target = try #require(explicitNamedNotes.first { $0.destination.title == input[1] })
  #expect(OpeningProof.explicitIntent(
    transcript: input[0], heard: input[0], candidates: explicitNamedNotes, inboxID: inbox
  )?.noteID == target.destination.noteID)
}

@Test(arguments: [
  "Orchard fences look crooked after the storm.",
  "Orchard cover protects the plants all winter.",
  "Orchard Cover Protects The Plants All Winter.",
  "Orchard is busier when the sun’s out.",
  "Orchard Journal was delivered twice.",
  "Project Atlas is behind schedule.",
  "Project Atlas reports came in overnight.",
  "Retrospective photos were printed last week.",
  "Retrospective can be awkward when the room is full.",
  "Lab Records are locked before noon.",
  "Lighting is brighter in the next room.",
  "Print Queue problems are easy to spot.",
  "Research Log entries are useful in court.",
  "Inventory counts are inconsistent this month.",
  "Maintenance is noisy at the end of the day.",
  "Backlog might get worse at the next milestone.",
  "Toolbox handles are often rubber.",
  "Volunteers keep bringing paper cups.",
  "Running on wet gravel bothers my knees.",
  "Cameras in winter drain batteries faster.",
  "Receipts can be worth tracking for returns.",
  "Art Bookshelves need more dusting.",
  "Orchard check the gate. Buy noodles for dinner.",
  "Orchard check the gate and then schedule a medical checkup.",
  "Orchard water the trees. Actually file it in the archive.",
  "Orchard water the trees, put this in Inventory.",
  "Orchard water the trees. Cancel this capture.",
  "Orchard water the trees. For Lab Records, check the labels.",
  "Put the spare cable in Inventory and in Backlog.",
  "Add a spare bulb to Inbox.",
  "To file the new contracts you need a secure cabinet.",
  "Put this in Research Log. Shake the container before it goes in the team archive.",
  "Orchard check the gate for Inventory.",
])
func ordinaryOpeningsAndRealRedirectsAreNotExplicitFiling(_ text: String) {
  #expect(OpeningProof.explicitIntent(
    transcript: text, heard: text, candidates: explicitNamedNotes,
    inboxID: explicitNamedNotes.last?.destination.noteID
  ) == nil)
}

@Test(arguments: [
  ["Camping gear straps never stay tight in heavy rain.", "Camping gear"],
  ["Billing updates take longer in December.", "Billing updates"],
  ["West exhibit the curator needs is no longer available.", "West exhibit"],
  ["West exhibit they want to show the guests costs too much.", "West exhibit"],
])
func anOrdinaryTitleSubjectDoesNotGetAnUnpunctuatedRescue(_ example: [String]) async {
  let candidates = [filingCandidate(example[1], ""), filingCandidate("Inbox", "")]
  let service = ContentFilingService(engine: FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }, undone: emptyUndone())
  let text = example[0]
  #expect(isHeld(await RecognizedCapture.$text.withValue(text) { await route(text, service, candidates) }))
  #expect(OpeningProof.filedPayload(text, title: example[1]) == nil)
}

@Test(arguments: [
  ["Garden prune the roses behind the shed.", "Garden", "prune the roses behind the shed."],
  ["Recipes marinate the chicken overnight.", "Recipes", "marinate the chicken overnight."],
  ["Shopping list eggs, oat milk and bread", "Shopping list", "eggs, oat milk and bread"],
  ["Um Weekend plans Mateo can't leave until Saturday.", "Weekend plans", "Mateo can't leave until Saturday."],
  ["Hiring Priyanka should sit in on the review.", "Hiring", "Priyanka should sit in on the review."],
  ["Cedar website the footer needs their opening hours.", "Cedar website", "the footer needs their opening hours."],
  ["Volunteer rota I need to forward the permits this week.", "Volunteer rota", "I need to forward the permits this week."],
  ["Community hall the front gate open at noon.", "Community hall", "the front gate open at noon."],
  ["Uh put this in Reading list: Borrow the exhibition catalog.", "Reading list", "Borrow the exhibition catalog."],
  ["Add the exhibition catalog to Reading list.", "Reading list", ""],
  ["Workshop air out the room —", "Workshop", "air out the room —"],
])
func filedPayloadUsesTheSameOpeningShapeWithoutRewritingTheSuffix(_ example: [String]) {
  #expect(OpeningProof.filedPayload(example[0], title: example[1]) == (example[2].isEmpty ? nil : example[2]))
}

@Test func explicitOpeningNeedsTheSameUniqueTitleInBothViews() {
  let text = "Project Atlas confirm the courier pickup."
  let inbox = explicitNamedNotes.last?.destination.noteID
  #expect(OpeningProof.explicitIntent(
    transcript: text, heard: "Orchard confirm the courier pickup.",
    candidates: explicitNamedNotes, inboxID: inbox
  ) == nil)
  #expect(OpeningProof.explicitIntent(
    transcript: text, heard: text, candidates: explicitNamedNotes + [filingCandidate("Project-Atlas", "")],
    inboxID: inbox
  ) == nil)
}

@Test(arguments: [
  "Orchard check the south gate before lunch.",
  "Log this in Orchard. Check the south gate before lunch.",
])
func explicitOpeningWinsOverPoorFitButNotAnotherTopicOrAFailedCheck(_ text: String) async {
  for verdict in [SecondTopicResult.hold(.piecePoorFit), .hold(.pieceElsewhere), .hold(.failedCall), .notReady] {
    let engine = FakeEngine(verdict: verdict) { _ in .hold(.leadTooSmall, lead: nil) }
    let service = ContentFilingService(engine: engine, undone: emptyUndone())
    let decision = await RecognizedCapture.$text.withValue(text) { await route(text, service, explicitNamedNotes) }
    #expect(engine.state_.withLock { $0.optIns.contains { $0.text == "check the south gate before lunch" } })
    if verdict == .hold(.piecePoorFit) {
      #expect(decision == .resolved(explicitNamedNotes[0].destination.noteID))
    } else {
      #expect(isHeld(decision))
    }
  }
}

@Test func explicitOpeningStillHonorsLocksAndUndo() async {
  let text = "Orchard check the south gate before lunch."
  let engine = FakeEngine { _ in .hold(.leadTooSmall, lead: nil) }
  let undone = emptyUndone()
  undone.insert(text, captureID: UUID())
  let id = explicitNamedNotes[0].destination.noteID
  for service in [ContentFilingService(engine: engine, undone: undone),
                  ContentFilingService(engine: engine, undone: emptyUndone(), locked: { [id] })] {
    #expect(isHeld(await RecognizedCapture.$text.withValue(text) { await route(text, service, explicitNamedNotes) }))
  }
}

private let oneActionCaptures = [
  "For School, today I'm going to email my teacher about the lab before I leave.",
  "For school today I'm going to email my teacher about the lab before I leave",
  "For School, tomorrow morning I will email my teacher about the quiz because I missed it.",
  "For School, today we're going to ask the teacher about the trip after we finish.",
]

@Test(arguments: oneActionCaptures)
func aShortClosingSubordinateClauseStaysWithItsAction(_ text: String) async {
  let engine = FakeEngine(answer: filing("School"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  let decision = await RecognizedCapture.$text.withValue(text) {
    await route(text, service, errandNotes)
  }
  #expect(outputs(decision) == [errandNotes[0].destination.noteID])
  #expect(engine.state_.withLock { $0.checks.map(\.text) } == [text])
}

@Test
func aCaptureNamingTwoNotesStillStaysInInbox() async {
  let text = "For School, email my teacher about Bike repair I need new brake pads."
  let engine = FakeEngine(answer: filing("School"))
  let service = ContentFilingService(engine: engine, undone: emptyUndone())
  #expect(await route(text, service, errandNotes) == .inbox)
  #expect(engine.state_.withLock { $0.checks }.isEmpty)
}

@Test(arguments: [
  "For School, email my teacher about the picnic we need more cups.",
  "For School, email my teacher about Bike repair before I forget order pads.",
  "For School, email my teacher about the picnic before I forget the cups are dirty.",
])
func anIndependentClauseStillLeavesANoteAndInboxPlan(_ text: String) async {
  let service = ContentFilingService(engine: FakeEngine(answer: filing("School")), undone: emptyUndone())
  #expect(
    outputs(await route(text, service, errandNotes))
      == [errandNotes[0].destination.noteID, errandNotes[2].destination.noteID])
}
