import Foundation
import FleckCore
import Testing

@testable import FleckApp

private final class RouteLog: @unchecked Sendable {
  private let lock = NSLock()
  private var transcripts: [String] = []
  var recorded: [String] { lock.withLock { transcripts } }
  func record(_ transcript: String) { lock.withLock { transcripts.append(transcript) } }
}

private struct ExactNameRouter: DestinationRouting {
  let log: RouteLog
  let destinationID: UUID

  func route(
    transcript: String, candidates: [DictationRoutingCandidate], inboxID: UUID?
  ) async -> DictationRoutingDecision {
    log.record(transcript)
    return transcript.contains("in Fleck") ? .resolved(destinationID) : .inbox
  }
}

private func candidate(_ title: String) -> DictationRoutingCandidate {
  DictationRoutingCandidate(
    destination: DictationDestination(noteID: UUID(), title: title), semanticContext: "")
}

private let swapOfFlex = VocabularySwap(term: "Fleck", spoken: "Flex", occurrence: 0, termOccurrences: 1)

@Test func aDecisionThatOnlyExistsBecauseOfASwapGoesToReview() async {
  let fleck = candidate("Fleck")
  let log = RouteLog()
  let router = ExactNameRouter(log: log, destinationID: fleck.destination.noteID)
  let decision = await SpokenViewRouting.route(
    router: router, transcript: "File this in Fleck: record a demo.", vocabularySwaps: [swapOfFlex],
    candidates: [fleck], inboxID: nil, onShortlist: { _ in })
  #expect(log.recorded == ["File this in Fleck: record a demo.", "File this in Flex: record a demo."])
  #expect(decision == .ambiguous([
    DictationRoutingChoice(destination: fleck.destination, contextHint: "")
  ]))
}

@Test func aSpokenExactNameStillFilesDirectly() async {
  let fleck = candidate("Fleck")
  let log = RouteLog()
  let router = ExactNameRouter(log: log, destinationID: fleck.destination.noteID)
  let decision = await SpokenViewRouting.route(
    router: router, transcript: "File this in Fleck: record a demo.", vocabularySwaps: [],
    candidates: [fleck], inboxID: nil, onShortlist: { _ in })
  #expect(log.recorded == ["File this in Fleck: record a demo."])
  #expect(decision == .resolved(fleck.destination.noteID))
}

@Test func aSwapElsewhereDoesNotDemoteASpokenExactName() async {
  let fleck = candidate("Fleck")
  let swap = VocabularySwap(term: "Fleck", spoken: "Flex", occurrence: 1, termOccurrences: 2)
  let router = ExactNameRouter(log: RouteLog(), destinationID: fleck.destination.noteID)
  let text = "File this in Fleck: Fleck users like it."
  let decision = await SpokenViewRouting.route(
    router: router, transcript: text, vocabularySwaps: [swap],
    candidates: [fleck], inboxID: nil, onShortlist: { _ in })
  #expect(decision == .resolved(fleck.destination.noteID))
}

@Test(arguments: [
  "File this in Flex: record a demo.",
  "Note this in Flex: record a demo.",
  "In Flex: record a demo.",
])
func aVocabularySwapCannotMakeASpokenCommandAnExactDestination(_ raw: String) async throws {
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(revision: 1, entries: []))
  for titles in [["Fleck", "Fleck Ideas"], ["Fleck"]] {
    let candidates = titles.map(candidate)
    let resolution = PersonalDictionaryResolver.resolve(raw, compiled: compiled, noteTitles: titles)
    #expect(resolution.vocabularySwaps.count == 1)
    let router = TopicAwareDictationRouter()
    let unchecked = await router.route(
      transcript: resolution.baseline, candidates: candidates, inboxID: nil)
    #expect(SpokenViewRouting.filedSlots(unchecked, inboxID: nil) != nil)
    let decision = await SpokenViewRouting.route(
      router: router, transcript: resolution.baseline, vocabularySwaps: resolution.vocabularySwaps,
      candidates: candidates, inboxID: nil, onShortlist: { _ in })
    #expect(SpokenViewRouting.filedSlots(decision, inboxID: nil) == nil)
  }
}

@Test func aSpokenFleckCommandStillFilesThroughTheRealRouter() async throws {
  let candidates = ["Fleck", "Fleck Ideas"].map(candidate)
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(revision: 1, entries: []))
  let raw = "File this in Fleck: record a demo."
  let resolution = PersonalDictionaryResolver.resolve(
    raw, compiled: compiled, noteTitles: ["Fleck", "Fleck Ideas"])
  #expect(resolution.baseline == raw)
  #expect(resolution.vocabularySwaps.isEmpty)
  let decision = await SpokenViewRouting.route(
    router: TopicAwareDictationRouter(), transcript: raw, vocabularySwaps: resolution.vocabularySwaps,
    candidates: candidates, inboxID: nil, onShortlist: { _ in })
  #expect(SpokenViewRouting.filedSlots(decision, inboxID: nil)?.compactMap(\.noteID) == [candidates[0].destination.noteID])
}

@Test(arguments: [false, true])
func typedPreferredSpellingPreservesRealRoutingAndExistingTitles(hasLiteralTitle: Bool) async throws {
  let titles = hasLiteralTitle ? ["Test Flight", "TestFlight"] : ["TestFlight"]
  let candidates = titles.map(candidate)
  let compiled = try CompiledPersonalDictionary.compile(.init(revision: 1, entries: [
    .init(preferredForm: "TestFlight"),
  ]))
  let raw = "File this in test flight: record a demo."
  let resolution = PersonalDictionaryResolver.resolve(
    raw, compiled: compiled, noteTitles: titles, editLearning: .init())
  #expect(resolution.baseline == (hasLiteralTitle ? raw : "File this in TestFlight: record a demo."))
  #expect(resolution.vocabularySwaps.isEmpty)
  let decision = await RecognizedCapture.$text.withValue(raw) {
    await SpokenViewRouting.route(
      router: TopicAwareDictationRouter(), transcript: resolution.baseline,
      vocabularySwaps: resolution.vocabularySwaps, trustedRoutingText: resolution.trustedRoutingText,
      candidates: candidates, inboxID: nil, onShortlist: { _ in })
  }
  #expect(SpokenViewRouting.filedSlots(decision, inboxID: nil)?.compactMap(\.noteID) == [candidates[0].destination.noteID])
}

@Test func aSwappedThoughtCannotHideBehindAnEqualOutputList() async throws {
  let inbox = candidate("Inbox")
  let fleckApp = candidate("Fleck app")
  let candidates = [inbox, fleckApp]
  let raw = "For Fleck app I want a faster menu, and for pottery, bring clay, and Flack app: record a demo."
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(revision: 1, entries: []))
  let resolution = PersonalDictionaryResolver.resolve(raw, compiled: compiled, noteTitles: ["Inbox", "Fleck app"])
  #expect(resolution.vocabularySwaps.count == 1)
  let router = TopicAwareDictationRouter()
  let decision = await SpokenViewRouting.route(
    router: router, transcript: resolution.baseline, vocabularySwaps: resolution.vocabularySwaps,
    candidates: candidates, inboxID: inbox.destination.noteID, onShortlist: { _ in })
  let spoken = await router.route(
    transcript: raw, candidates: candidates, inboxID: inbox.destination.noteID)
  let swapped = await router.route(
    transcript: resolution.baseline, candidates: candidates, inboxID: inbox.destination.noteID)
  let inboxID = inbox.destination.noteID
  #expect(SpokenViewRouting.filedSlots(spoken, inboxID: inboxID) != SpokenViewRouting.filedSlots(swapped, inboxID: inboxID))
  #expect(SpokenViewRouting.filedSlots(decision, inboxID: inboxID) == nil)
}

@Test func anUnrelatedBodySwapDoesNotDemoteAPlanThatNeedsANewInbox() async throws {
  let fleck = candidate("Fleck")
  let raw = "For Fleck I want to open Flex, and for pottery, bring clay."
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(revision: 1, entries: []))
  let resolution = PersonalDictionaryResolver.resolve(raw, compiled: compiled, noteTitles: ["Fleck"])
  #expect(resolution.vocabularySwaps.count == 1)
  let router = TopicAwareDictationRouter()
  let unchecked = await router.route(
    transcript: resolution.baseline, candidates: [fleck], inboxID: nil)
  guard case .filing = unchecked else {
    Issue.record("Expected the router to plan the swapped text, got \(unchecked)")
    return
  }
  let decision = await SpokenViewRouting.route(
    router: router, transcript: resolution.baseline, vocabularySwaps: resolution.vocabularySwaps,
    candidates: [fleck], inboxID: nil, onShortlist: { _ in })
  guard case .filing = decision else {
    Issue.record("An unrelated body swap demoted the plan: \(decision)")
    return
  }
}

private struct TrustedAliasRouteProbe: DestinationRouting {
  let log: RouteLog
  let destinationID: UUID

  func route(
    transcript: String, candidates: [DictationRoutingCandidate], inboxID: UUID?
  ) async -> DictationRoutingDecision {
    log.record(RecognizedCapture.text ?? "")
    log.record(RecognizedCapture.trustedRoutingText ?? "")
    log.record(transcript)
    return .resolved(destinationID)
  }
}

@Test(arguments: [
  ("Flex features: I want the settings buttons to be the same size and the spacing needs to be a bit tighter.",
   "Fleck features: I want the settings buttons to be the same size and the spacing needs to be a bit tighter."),
  ("Flec Roadmap after this release, we should work on filing one dictation into two notes.",
   "Fleck Roadmap after this release, we should work on filing one dictation into two notes."),
  ("Flag features, the flex pill needs more spacing.",
   "Fleck features, the Fleck pill needs more spacing."),
])
func typedAliasesReachTitleEvidenceWithoutReplacingRawSpeech(_ raw: String, _ titleEvidence: String) async throws {
  let entry = PersonalDictionaryEntry(preferredForm: "Fleck", aliases: ["Flex", "Flec", "Flag"])
  let compiled = try CompiledPersonalDictionary.compile(
    PersonalDictionarySnapshotV2(revision: 1, entries: [entry]))
  let log = RouteLog()
  let candidates = [candidate("Fleck features"), candidate("Fleck Roadmap")]
  let target = candidates[titleEvidence.hasPrefix("Fleck Roadmap") ? 1 : 0].destination.noteID
  let resolution = PersonalDictionaryResolver.resolve(
    raw, compiled: compiled, noteTitles: candidates.map(\.destination.title),
    editLearning: VocabularyEditLearningState())
  let decision = await RecognizedCapture.$text.withValue(raw) {
    await SpokenViewRouting.route(
      router: TrustedAliasRouteProbe(log: log, destinationID: target),
      transcript: resolution.baseline, vocabularySwaps: resolution.vocabularySwaps,
      trustedRoutingText: resolution.trustedRoutingText, candidates: candidates,
      inboxID: nil, onShortlist: { _ in })
  }
  #expect(log.recorded == [raw, titleEvidence, titleEvidence])
  #expect(decision == .resolved(target))
}
