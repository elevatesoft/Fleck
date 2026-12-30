import FleckCore
import Foundation
import Testing

@testable import FleckApp

@Test @MainActor func dictationLocalCorrectionOnlyPrioritizesSimilarCurrentLocalSuggestions() {
  let corrected = DictationDestination(noteID: UUID(), title: "Workshop")
  let other = DictationDestination(noteID: UUID(), title: "Purchases")
  let candidate = DictationRoutingCandidate(destination: corrected, semanticContext: "", contentRevision: 7)
  let choices = [
    DictationRoutingChoice(destination: other, contextHint: ""),
    DictationRoutingChoice(destination: corrected, contextHint: ""),
  ]
  let transcript = "Replace the vise clamp before testing the workbench."
  let now = ContinuousClock().now
  let memory = DictationLocalCorrections()
  let record = correctionRecord(transcript, destination: corrected)
  memory.remember(record, destination: candidate, now: now)

  #expect(memory.prioritize(
    choices, transcript: "Replace the vise clamp before testing the workbench tomorrow.",
    candidates: [candidate], history: [record], now: now
  ).map(\.destination) == [corrected, other])
  #expect(memory.prioritize(
    choices, transcript: "Buy a clamp and picture hooks for the new shelf.",
    candidates: [candidate], history: [record], now: now
  ) == choices)
  #expect(memory.prioritize(
    [choices[0]], transcript: transcript, candidates: [candidate], history: [record], now: now
  ) == [choices[0]])
}

@Test(arguments: ["deleted-history", "deleted-note", "changed-revision", "undo", "disabled", "expired"])
@MainActor func dictationLocalCorrectionPurgesIneligibleEvidence(reason: String) {
  let corrected = DictationDestination(noteID: UUID(), title: "Workshop")
  let other = DictationDestination(noteID: UUID(), title: "Purchases")
  let candidate = DictationRoutingCandidate(destination: corrected, semanticContext: "", contentRevision: 7)
  let choices = [
    DictationRoutingChoice(destination: other, contextHint: ""),
    DictationRoutingChoice(destination: corrected, contextHint: ""),
  ]
  let text = "Replace the vise clamp before testing the workbench."
  let now = ContinuousClock().now
  let memory = DictationLocalCorrections()
  let record = correctionRecord(text, destination: corrected)
  memory.remember(record, destination: candidate, now: now)
  var records = [record]
  var destinations = [candidate]
  var queryTime = now
  switch reason {
  case "deleted-history":
    records = []
    memory.purgeDeleted(from: records)
  case "deleted-note":
    destinations = []
  case "changed-revision":
    destinations = [.init(destination: corrected, semanticContext: "", contentRevision: 8)]
  case "undo":
    memory.remove(record.id)
  case "disabled":
    memory.removeAll()
  default:
    queryTime = now.advanced(by: .seconds(1_201))
  }
  #expect(memory.prioritize(
    choices, transcript: text, candidates: destinations, history: records, now: queryTime
  ) == choices)
  #expect(memory.prioritize(
    choices, transcript: text, candidates: [candidate], history: [record], now: queryTime
  ) == choices)
}

@Test @MainActor func dictationLocalCorrectionDoesNotPickBetweenConflictingConfirmations() {
  let first = DictationDestination(noteID: UUID(), title: "Workshop")
  let second = DictationDestination(noteID: UUID(), title: "Purchases")
  let candidates = [first, second].map {
    DictationRoutingCandidate(destination: $0, semanticContext: "", contentRevision: 1)
  }
  let choices = [first, second].map { DictationRoutingChoice(destination: $0, contextHint: "") }
  let text = "Replace the vise clamp before testing the workbench."
  let now = ContinuousClock().now
  let records = [first, second].map { correctionRecord(text, destination: $0) }
  let memory = DictationLocalCorrections()
  for (record, candidate) in zip(records, candidates) {
    memory.remember(record, destination: candidate, now: now)
  }
  #expect(memory.prioritize(
    choices.reversed().map { $0 }, transcript: text, candidates: candidates, history: records, now: now
  ) == choices.reversed().map { $0 })
}

private func correctionRecord(_ text: String, destination: DictationDestination) -> DictationHistoryRecord {
  .init(
    id: UUID(), mode: .smartCapture, engine: .standard, startedAt: Date(), completedAt: Date(),
    rawTranscript: text, cleanupOutcome: .usedRaw, destination: destination,
    insertionOutcome: .saved
  )
}
