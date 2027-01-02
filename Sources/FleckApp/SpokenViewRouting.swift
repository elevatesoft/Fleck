import Foundation
import FleckCore

/// Routes the inserted text, then confirms the same per-chunk destinations come from what was
/// actually spoken. A vocabulary swap may sharpen the text but can never be what turns a spoken
/// command into an exact destination match; a decision that only exists because of a swap goes to review.
/// Explicit typed aliases that were already resolved are neutral and do not trigger the reversal;
/// learned and fuzzy swaps remain strict, and untrusted swaps still reverse to the spoken text
/// before the second look.
enum SpokenViewRouting {
  struct Slot: Equatable {
    let noteID: UUID?
    let headingID: String?
    let wordCount: Int
  }

  static func route(
    router: any DestinationRouting,
    transcript: String,
    vocabularySwaps: [VocabularySwap],
    protectedDictionaryForms: [String] = [],
    trustedRoutingText: String? = nil,
    candidates: [DictationRoutingCandidate],
    inboxID: UUID?,
    onShortlist: @escaping @MainActor @Sendable ([DictationRoutingChoice]) -> Void
  ) async -> DictationRoutingDecision {
    // Both looks at this capture share one wait for content filing.
    await RecognizedCapture.$started.withValue(ContinuousClock().now) {
      await RecognizedCapture.$trustedRoutingText.withValue(trustedRoutingText) {
        await routeBothViews(
          router: router, transcript: transcript, vocabularySwaps: vocabularySwaps,
          protectedDictionaryForms: protectedDictionaryForms, candidates: candidates, inboxID: inboxID,
          onShortlist: onShortlist)
      }
    }
  }

  private static func routeBothViews(
    router: any DestinationRouting,
    transcript: String,
    vocabularySwaps: [VocabularySwap],
    protectedDictionaryForms: [String],
    candidates: [DictationRoutingCandidate],
    inboxID: UUID?,
    onShortlist: @escaping @MainActor @Sendable ([DictationRoutingChoice]) -> Void
  ) async -> DictationRoutingDecision {
    let decision = await router.route(
      transcript: transcript, candidates: candidates, inboxID: inboxID, onShortlist: onShortlist
    )
    let preservesProtectedForms = preservesLeadingSeparator(in: decision, forms: protectedDictionaryForms)
    let spoken = VocabularySwap.spokenText(of: transcript, swaps: vocabularySwaps)
    guard !preservesProtectedForms || spoken != transcript,
      let filed = filedSlots(decision, inboxID: inboxID)
    else { return decision }
    if preservesProtectedForms {
      if case .resolved(let id) = decision, let heard = RecognizedCapture.text,
        case .verified(let proof) = OpeningProof.correctedSharedIntent(
          transcript: transcript, heard: heard, candidates: candidates, inboxID: inboxID),
        proof.noteID == id,
        spoken == heard || confirmsOpening(
          id, transcript: transcript, heard: spoken, candidates: candidates, inboxID: inboxID)
      { return decision }
      let check = await router.route(
        transcript: spoken, candidates: candidates, inboxID: inboxID, onShortlist: { _ in }
      )
      if filedSlots(check, inboxID: inboxID) == filed { return decision }
    }
    var seen = Set<UUID>()
    return .ambiguous(filed.compactMap(\.noteID).filter { seen.insert($0).inserted }.compactMap { id in
      candidates.first { $0.destination.noteID == id }.map {
        DictationRoutingChoice(
          destination: $0.destination,
          contextHint: DictationRoutingChoice.boundedContextHint(from: $0.semanticContext)
        )
      }
    })
  }

  private static func confirmsOpening(
    _ id: UUID, transcript: String, heard: String, candidates: [DictationRoutingCandidate], inboxID: UUID?
  ) -> Bool {
    if case .verified(let proof) = OpeningProof.correctedSharedIntent(
      transcript: transcript, heard: heard, candidates: candidates, inboxID: inboxID
    ) { return proof.noteID == id }
    return OpeningProof.explicitIntent(
      transcript: transcript, heard: heard, candidates: candidates, inboxID: inboxID)?.noteID == id
  }

  private static func preservesLeadingSeparator(in decision: DictationRoutingDecision, forms: [String]) -> Bool {
    guard !forms.isEmpty, case .filing(let plan) = decision,
      plan.reviewInboxID != nil, plan.outputs.count == 2, plan.extraCuts.count == 1,
      let cut = plan.extraCuts.first, let first = plan.outputs.first,
      first.destinationID != plan.reviewInboxID, first.text.utf16.count == cut,
      first.text.last == ",", first.insertionText == String(first.text.dropLast()) + "."
    else { return true }
    let projected = first.insertionText + (plan.text as NSString).substring(from: cut)
    return PersonalDictionaryResolver.cleanupPreserves(forms, in: projected)
  }

  static func filedSlots(_ decision: DictationRoutingDecision, inboxID: UUID?) -> [Slot]? {
    let slots: [Slot]
    switch decision {
    case .resolved(let id):
      slots = [Slot(noteID: id == inboxID ? nil : id, headingID: nil, wordCount: 0)]
    case .filing(let plan):
      let assignments = plan.chunkAssignments
      guard !assignments.isEmpty else { return nil }
      slots = assignments.map {
        Slot(noteID: $0.isInbox ? nil : $0.destinationID, headingID: $0.headingID, wordCount: $0.wordCount)
      }
    case .ambiguous, .inbox:
      return nil
    }
    return slots.contains { $0.noteID != nil } ? slots : nil
  }
}
