import Foundation
import FleckCore
import Testing

@testable import FleckApp

@Test @MainActor func deferredSingleFilingIsIdempotentAcrossRelaunchWithHistoryDisabled() async throws {
  let fixture = try await SmartFilingFixture.make()
  defer { fixture.removeFiles() }
  fixture.state.updatePreferences { $0.dictationHistoryEnabled = false }
  let captureID = UUID()
  let text = "Preserved thought."
  let pending = PendingDictationStore(rootURL: fixture.root)
  try pending.persist(id: captureID, samples: [0.25], sampleRate: 16_000, capturedAt: Date())

  let receipt = try await fixture.state.saveDeferredSmartCapture(
    text: text, captureID: captureID, destinationID: fixture.notes[0].id
  )
  #expect(receipt.captureID == captureID)
  #expect(pending.pending().map(\.id) == [captureID])

  let reopened = try await SmartFilingFixture.load(store: fixture.store, notes: fixture.notes)
  #expect(!reopened.preferences.dictationHistoryEnabled)
  let committed = reopened.workspace
  let queue = PendingDictationQueue(
    store: PendingDictationStore(rootURL: fixture.root),
    isFiled: { id in committed.dictationFilingLedger.commits.contains { $0.captureID == id } },
    canReplay: { true },
    publish: { _ in }
  )
  await queue.drain()
  #expect(pending.pending().isEmpty)

  _ = try await reopened.saveDeferredSmartCapture(
    text: text, captureID: captureID, destinationID: fixture.notes[1].id
  )
  #expect(reopened.workspace == committed)
  #expect(committed.notes[0].body.hasSuffix(text))
  #expect(committed.notes[1].body == fixture.notes[1].body)
  #expect(await fixture.state.undoSmartCapture(receipt))
  #expect(fixture.state.workspace.notes.map(\.body) == fixture.notes.map(\.body))
}

@Test @MainActor func smartFilingCommitsTwoNotesAndUndoAsOneSnapshot() async throws {
  let fixture = try await SmartFilingFixture.make()
  defer { fixture.removeFiles() }
  let plan = try fixture.plan()
  let receipt = try await fixture.state.saveSmartFiling(plan, captureID: UUID())
  let metadata = try #require(receipt.filing)
  #expect(metadata.insertions.count == 2)
  let persisted = try await fixture.store.loadWorkspace()
  let expected = try persistedSmartFilingWorkspace(fixture.state.workspace)
  #expect(persisted == expected)
  #expect(persisted.dictationFilingLedger.commits == [metadata])
  let alpha = try #require(persisted.notes.first(where: { $0.id == fixture.notes[0].id }))
  let captureStart = try #require(alpha.body.range(of: "Alpha planning task.")?.lowerBound)
  let nextHeadingStart = try #require(alpha.body.range(of: "# Later")?.lowerBound)
  #expect(captureStart < nextHeadingStart)
  #expect(await fixture.state.undoSmartCapture(receipt))
  #expect(fixture.state.workspace.notes.map(\.body) == fixture.notes.map(\.body))
  let undone = try await fixture.store.loadWorkspace()
  #expect(undone.dictationFilingLedger.commits.first?.state == .undone)
  #expect(undone.notes.map(\.body) == fixture.notes.map(\.body))
}

@Test @MainActor func smartFilingRetryAndRestartNeverRecommitEvenWhenRoutingChanges() async throws {
  let fixture = try await SmartFilingFixture.make()
  defer { fixture.removeFiles() }
  let plan = try fixture.plan()
  let captureID = UUID()
  let receipt = try await fixture.state.saveSmartFiling(plan, captureID: captureID)
  let committed = fixture.state.workspace
  #expect(try await fixture.state.saveSmartFiling(plan, captureID: captureID) == receipt)
  #expect(try await fixture.state.saveSmartCapture(
    text: plan.text, captureID: captureID, destinationID: fixture.notes[1].id
  ) == receipt)
  #expect(fixture.state.workspace == committed)
  let restarted = try await SmartFilingFixture.load(store: fixture.store, notes: fixture.notes)
  #expect(try await restarted.saveSmartFiling(plan, captureID: captureID) == receipt)
  let expected = try persistedSmartFilingWorkspace(committed)
  #expect(restarted.workspace == expected)
  #expect(await restarted.undoSmartCapture(receipt))
  do {
    _ = try await restarted.saveSmartFiling(plan, captureID: captureID)
    Issue.record("An undone capture identity must never be replayed")
  } catch DictationFilingSaveError.conflictingCapture {}
  #expect(restarted.workspace.notes.map(\.body) == fixture.notes.map(\.body))
}

@Test @MainActor func smartFilingReceiptIdentitySurvivesReversePlanOrderRetryRestartAndUndo()
  async throws
{
  let fixture = try await SmartFilingFixture.make()
  defer { fixture.removeFiles() }
  let text = "Beta cooking task. Alpha planning task."
  let chunks = try #require(DictationFilingPlan.hostChunks(in: text))
  let plan = try #require(DictationFilingPlan.make(
    text: text,
    fragments: zip(chunks, [fixture.notes[1].id, fixture.notes[0].id]).map {
      .init(text: $0.0, destinationID: $0.1)
    },
    candidates: fixture.state.activeDestinations(), inboxID: nil
  ))
  #expect(plan.outputs.first?.destinationID == fixture.notes[1].id)
  let captureID = UUID()
  let receipt = try await fixture.state.saveSmartFiling(plan, captureID: captureID)
  let committed = try #require(receipt.filing)
  let canonicalInsertion = try #require(committed.insertions.first)
  #expect(receipt.noteID == canonicalInsertion.noteID)
  #expect(receipt.noteID == fixture.notes[0].id)
  #expect(receipt.noteID != plan.outputs.first?.destinationID)
  #expect(try await fixture.state.saveSmartCapture(
    text: text, captureID: captureID, destinationID: fixture.notes[1].id
  ) == receipt)

  let restarted = try await SmartFilingFixture.load(store: fixture.store, notes: fixture.notes)
  let recovered = try await restarted.saveSmartFiling(plan, captureID: captureID)
  #expect(recovered == receipt)
  #expect(await restarted.undoSmartCapture(recovered))
  #expect(restarted.workspace.notes.map(\.body) == fixture.notes.map(\.body))
  #expect(restarted.workspace.dictationFilingLedger.commits.first?.state == .undone)
}

@Test @MainActor func smartFilingRebasesMultipleSectionRangesWithinOneDestination() async throws {
  let fixture = try await SmartFilingFixture.make()
  defer { fixture.removeFiles() }
  let text = "Alpha later task. Beta cooking task. Alpha planning task."
  let chunks = try #require(DictationFilingPlan.hostChunks(in: text))
  let destinationIDs = [fixture.notes[0].id, fixture.notes[1].id, fixture.notes[0].id]
  let plan = try #require(DictationFilingPlan.make(
    text: text,
    fragments: zip(chunks, destinationIDs).map { .init(text: $0.0, destinationID: $0.1) },
    candidates: fixture.state.activeDestinations(), inboxID: nil
  ))
  let receipt = try await fixture.state.saveSmartFiling(plan, captureID: UUID())
  #expect(receipt.filing?.insertions.count == 3)
  #expect(fixture.state.workspace.dictationFilingLedger.isValid)
  #expect(await fixture.state.undoSmartCapture(receipt))
  #expect(fixture.state.workspace.notes.map(\.body) == fixture.notes.map(\.body))
}

@Test @MainActor func smartFilingRejectsChangedInputAndStaleDestinationsWithoutWrites() async throws {
  let fixture = try await SmartFilingFixture.make()
  defer { fixture.removeFiles() }
  let plan = try fixture.plan()
  fixture.state.workspace.updateContent(id: fixture.notes[1].id, body: "newer edit", rtf: nil)
  let before = fixture.state.workspace
  do {
    _ = try await fixture.state.saveSmartFiling(plan, captureID: UUID())
    Issue.record("A stale routing snapshot must not commit any output")
  } catch DictationFilingSaveError.invalidPlan {}
  #expect(fixture.state.workspace == before)
  #expect(try await fixture.store.loadWorkspace().notes.map(\.body) == fixture.notes.map(\.body))

  let freshPlan = try fixture.plan()
  let captureID = UUID()
  _ = try await fixture.state.saveSmartFiling(freshPlan, captureID: captureID)
  let committed = fixture.state.workspace
  do {
    _ = try await fixture.state.saveSmartCapture(
      text: "different capture input", captureID: captureID, destinationID: nil
    )
    Issue.record("Changing text cannot reuse a committed identity")
  } catch DictationFilingSaveError.conflictingCapture {}
  #expect(fixture.state.workspace == committed)
}

@Test(arguments: [false, true]) @MainActor
func smartFilingFailureAndSupersededResultRollbackAllOutputs(_ superseded: Bool) async throws {
  let fixture = try await SmartFilingFixture.make(saveOperation: { store in
    { workspace, preferences, trashed, generation in
      if !workspace.dictationFilingLedger.commits.isEmpty {
        if superseded { return .superseded }
        throw SmartFilingFailure.injected
      }
      return try await store.save(
        workspace: workspace, preferences: preferences,
        trashedNotes: trashed, generation: generation
      )
    }
  })
  defer { fixture.removeFiles() }
  let before = fixture.state.workspace
  do {
    _ = try await fixture.state.saveSmartFiling(try fixture.plan(), captureID: UUID())
    Issue.record("A failed or superseded snapshot must not return a commit receipt")
  } catch {}
  #expect(fixture.state.workspace == before)
  #expect(try await fixture.store.loadWorkspace() == before)
}

@Test @MainActor func smartFilingLateCancellationReturnsReceiptForWholeCaptureCompensation()
  async throws
{
  let gate = SmartFilingGate()
  let fixture = try await SmartFilingFixture.make(saveOperation: { store in
    { workspace, preferences, trashed, generation in
      let result = try await store.save(
        workspace: workspace, preferences: preferences,
        trashedNotes: trashed, generation: generation
      )
      if !workspace.dictationFilingLedger.commits.isEmpty { await gate.pause() }
      return result
    }
  })
  defer { fixture.removeFiles() }
  let plan = try fixture.plan()
  let task = Task { try await fixture.state.saveSmartFiling(plan, captureID: UUID()) }
  await gate.waitUntilPaused()
  task.cancel()
  await gate.release()
  let receipt = try await task.value
  #expect(receipt.filing?.insertions.count == 2)
  #expect(await fixture.state.undoSmartCapture(receipt))
  #expect(fixture.state.workspace.notes.map(\.body) == fixture.notes.map(\.body))
}

@Test @MainActor func smartFilingCancellationBeforeEntryCannotMutateNotes() async throws {
  let fixture = try await SmartFilingFixture.make()
  defer { fixture.removeFiles() }
  let gate = SmartFilingGate()
  let plan = try fixture.plan()
  let before = fixture.state.workspace
  let task = Task {
    await gate.pause()
    return try await fixture.state.saveSmartFiling(plan, captureID: UUID())
  }
  await gate.waitUntilPaused()
  task.cancel()
  await gate.release()
  do {
    _ = try await task.value
    Issue.record("Cancelled filing must not enter its commit")
  } catch is CancellationError {}
  #expect(fixture.state.workspace == before)
}

@Test @MainActor func smartFilingInFlightRetryCannotReturnAnUndurableReceipt() async throws {
  let gate = SmartFilingGate()
  let fixture = try await SmartFilingFixture.make(saveOperation: { store in
    { workspace, preferences, trashed, generation in
      if !workspace.dictationFilingLedger.commits.isEmpty {
        await gate.pause()
        throw SmartFilingFailure.injected
      }
      return try await store.save(
        workspace: workspace, preferences: preferences,
        trashedNotes: trashed, generation: generation
      )
    }
  })
  defer { fixture.removeFiles() }
  let plan = try fixture.plan()
  let captureID = UUID()
  let task = Task { try await fixture.state.saveSmartFiling(plan, captureID: captureID) }
  await gate.waitUntilPaused()
  do {
    _ = try await fixture.state.saveSmartFiling(plan, captureID: captureID)
    Issue.record("An optimistic in-flight ledger entry is not a durable commit")
  } catch {}
  do {
    _ = try await fixture.state.saveSmartCapture(
      text: plan.text, captureID: captureID, destinationID: nil
    )
    Issue.record("Fallback retry cannot bypass the in-flight commit boundary")
  } catch {}
  await gate.release()
  do { _ = try await task.value } catch {}
  #expect(fixture.state.workspace.dictationFilingLedger.commits.isEmpty)
  let restarted = try await SmartFilingFixture.load(store: fixture.store, notes: fixture.notes)
  let receipt = try await restarted.saveSmartFiling(plan, captureID: captureID)
  #expect(receipt.filing?.captureID == captureID)
  #expect(restarted.workspace.dictationFilingLedger.commits.count == 1)
}

@Test @MainActor func smartFilingEditedTargetMakesAggregateUndoFailWithoutPartialRemoval()
  async throws
{
  let fixture = try await SmartFilingFixture.make()
  defer { fixture.removeFiles() }
  let receipt = try await fixture.state.saveSmartFiling(try fixture.plan(), captureID: UUID())
  fixture.state.workspace.updateContent(id: fixture.notes[1].id, body: "newer edit", rtf: nil)
  let edited = fixture.state.workspace
  #expect(!(await fixture.state.undoSmartCapture(receipt)))
  #expect(fixture.state.workspace == edited)
  #expect(fixture.state.workspace.dictationFilingLedger.commits.first?.state == .committed)
}

@Test @MainActor func smartFilingFailedSavePreservesConcurrentUnrelatedWorkspaceEdits()
  async throws
{
  let gate = SmartFilingGate()
  let fixture = try await SmartFilingFixture.make(saveOperation: { store in
    { workspace, preferences, trashed, generation in
      if !workspace.dictationFilingLedger.commits.isEmpty {
        await gate.pause()
        throw SmartFilingFailure.injected
      }
      return try await store.save(
        workspace: workspace, preferences: preferences,
        trashedNotes: trashed, generation: generation
      )
    }
  })
  defer { fixture.removeFiles() }
  let plan = try fixture.plan()
  let task = Task { try await fixture.state.saveSmartFiling(plan, captureID: UUID()) }
  await gate.waitUntilPaused()
  let unrelated = Note(title: "Unrelated", body: "concurrent user edit")
  fixture.state.workspace.notes.append(unrelated)
  await gate.release()
  do { _ = try await task.value } catch {}
  #expect(fixture.state.workspace.notes.contains(unrelated))
  #expect(fixture.state.workspace.notes.prefix(2).map(\.body) == fixture.notes.map(\.body))
  #expect(fixture.state.workspace.dictationFilingLedger.commits.isEmpty)
}

private func persistedSmartFilingWorkspace(_ workspace: Workspace) throws -> Workspace {
  let encoder = JSONEncoder()
  encoder.dateEncodingStrategy = .iso8601
  let decoder = JSONDecoder()
  decoder.dateDecodingStrategy = .iso8601
  return try decoder.decode(Workspace.self, from: encoder.encode(workspace))
}

@Test @MainActor func spokenCueSpellingSurvivesReviewMoveAndOriginalCaptureUndo() async throws {
  let fixture = try await SmartFilingFixture.make(notes: partialFilingNotes(inbox: true))
  defer { fixture.removeFiles() }
  let first = "For Flex I want to flex the shortcut"
  let second = " and for botany I have to flick the leaves"
  let inserted = "For botany I have to flick the leaves"
  let text = first + second
  let analysis = await TopicAwareDictationRouter().analyze(
    transcript: text, candidates: fixture.state.activeDestinations(), inboxID: fixture.notes[2].id
  )
  guard case .filing(let plan) = analysis.decision else {
    Issue.record("Expected a mixed spoken plan")
    return
  }
  let id = UUID()
  let receipt = try await fixture.state.saveSmartFiling(plan, captureID: id)
  #expect(receipt.filing?.inputDigest == DictationFilingLedger.digest(text))
  #expect(plan.reviewText == second)
  let saved = try await fixture.store.loadWorkspace()
  #expect(saved.notes[0].body == fixture.notes[0].body + "\n\nFor Fleck I want to flex the shortcut")
  #expect(saved.notes[2].body == fixture.notes[2].body + "\n\n" + inserted)
  let moved = try #require(await fixture.state.moveSmartCapture(receipt, to: fixture.notes[1].id))
  #expect(moved.filing?.inputDigest == DictationFilingLedger.digest(text))
  #expect(try await fixture.store.loadWorkspace().notes[1].body == fixture.notes[1].body + "\n\n" + inserted)
  #expect(await fixture.state.undoSmartCapture(moved))
  #expect(try await fixture.store.loadWorkspace().notes.map(\.body) == fixture.notes.map(\.body))
}

@Test(arguments: [false, true], [false, true]) @MainActor
func partialFilingMovesOnlyReviewTextAndUndoesEveryCurrentDestination(
  existingInbox: Bool, moveToMatchedNote: Bool
) async throws {
  let fixture = try await SmartFilingFixture.make(notes: partialFilingNotes(inbox: existingInbox))
  defer { fixture.removeFiles() }
  let plan = try await fixture.partialPlan()
  let inboxID = try #require(plan.reviewInboxID)
  let reviewText = try #require(plan.reviewText)
  #expect(reviewText == " and for botany, press leaves")
  let reviewInsertion = "For botany, press leaves"
  #expect(!reviewText.contains("fix recording"))
  #expect(plan.newInboxID == (existingInbox ? nil : inboxID))

  let captureID = UUID()
  let receipt = try await fixture.state.saveSmartFiling(plan, captureID: captureID)
  let saved = try await fixture.store.loadWorkspace()
  let inbox = try #require(saved.notes.first { $0.id == inboxID })
  let matched = try #require(saved.notes.first { $0.id == fixture.notes[0].id })
  #expect(saved.dictationFilingLedger.commits.count == 1)
  #expect(receipt.captureID == captureID)
  #expect(receipt.noteID == inboxID)
  #expect(receipt.filing?.insertions.first?.noteID == inboxID)
  #expect(receipt.insertedSuffix == (existingInbox ? "\n\n" : "") + reviewInsertion)
  #expect(inbox.title == "Inbox")
  #expect(inbox.body == (existingInbox ? "Existing Inbox thought" : "") + receipt.insertedSuffix)
  #expect(matched.body.contains("fix recording"))
  #expect(!matched.body.contains("press leaves"))
  #expect(saved.notes.first { $0.id == fixture.notes[1].id }?.body == fixture.notes[1].body)

  let restarted = try await SmartFilingFixture.load(store: fixture.store, notes: saved.notes)
  #expect(try await restarted.saveSmartFiling(plan, captureID: captureID) == receipt)
  let destination = fixture.notes[moveToMatchedNote ? 0 : 1]
  let moved = try #require(await restarted.moveSmartCapture(receipt, to: destination.id))
  #expect(moved.captureID == captureID)
  #expect(moved.noteID == destination.id)
  #expect(moved.insertedSuffix == "\n\n" + reviewInsertion)
  #expect(Set(try #require(moved.filing).insertions.map(\.noteID))
    == Set([fixture.notes[0].id, destination.id]))
  #expect(moved.filing?.insertions.count == 2)
  let relocated = try await fixture.store.loadWorkspace()
  #expect(relocated.dictationFilingLedger.preserves(saved.dictationFilingLedger))
  #expect(relocated.notes.first { $0.id == inboxID }?.body
    == (existingInbox ? "Existing Inbox thought" : ""))
  let destinationBeforeMove = try #require(saved.notes.first { $0.id == destination.id })
  #expect(relocated.notes.first { $0.id == destination.id }?.body
    == destinationBeforeMove.body + moved.insertedSuffix)
  if !moveToMatchedNote {
    #expect(relocated.notes.first { $0.id == matched.id } == matched)
  }

  let reopened = try await SmartFilingFixture.load(store: fixture.store, notes: relocated.notes)
  #expect(await reopened.moveSmartCapture(receipt, to: destination.id) == moved)
  #expect(await reopened.moveSmartCapture(moved, to: destination.id) == moved)
  #expect(await reopened.moveSmartCapture(moved, to: inboxID) == nil)
  #expect(try await reopened.saveSmartCapture(
    text: plan.text, captureID: captureID, destinationID: nil
  ) == moved)
  #expect(!(await reopened.undoSmartCapture(receipt)))
  #expect(await reopened.undoSmartCapture(moved))
  #expect(!(await reopened.undoSmartCapture(moved)))
  let undone = try await fixture.store.loadWorkspace()
  #expect(undone.notes.prefix(fixture.notes.count).map(\.body) == fixture.notes.map(\.body))
  #expect(undone.notes.first { $0.id == inboxID }?.body
    == (existingInbox ? "Existing Inbox thought" : ""))
  #expect(undone.dictationFilingLedger.commits.first?.state == .undone)
  #expect(undone.dictationFilingLedger.preserves(relocated.dictationFilingLedger))
  do {
    _ = try await reopened.saveSmartFiling(plan, captureID: captureID)
    Issue.record("An undone partial filing must not replay")
  } catch DictationFilingSaveError.conflictingCapture {}
}

@Test(arguments: [false, true]) @MainActor
func partialFilingFailedCommitRemovesNewInboxAndAllOutputs(_ superseded: Bool) async throws {
  let fixture = try await SmartFilingFixture.make(notes: partialFilingNotes(inbox: false)) { store in
    { workspace, preferences, trashed, generation in
      if !workspace.dictationFilingLedger.commits.isEmpty {
        if superseded { return .superseded }
        throw SmartFilingFailure.injected
      }
      return try await store.save(
        workspace: workspace, preferences: preferences, trashedNotes: trashed, generation: generation
      )
    }
  }
  defer { fixture.removeFiles() }
  let plan = try await fixture.partialPlan()
  let before = fixture.state.workspace
  #expect(plan.newInboxID != nil)
  do {
    _ = try await fixture.state.saveSmartFiling(plan, captureID: UUID())
    Issue.record("A nondurable partial filing must not return a receipt")
  } catch {}
  #expect(fixture.state.workspace == before)
  #expect(try await fixture.store.loadWorkspace() == before)
}

@Test(arguments: [false, true]) @MainActor
func partialFilingRejectsStaleNewInboxPlans(_ identifierConflict: Bool) async throws {
  let fixture = try await SmartFilingFixture.make(notes: partialFilingNotes(inbox: false))
  defer { fixture.removeFiles() }
  let plan = try await fixture.partialPlan()
  let inboxID = try #require(plan.newInboxID)
  fixture.state.workspace.notes.append(
    identifierConflict ? Note(id: inboxID, title: "Different note") : Note(title: "Inbox")
  )
  let before = fixture.state.workspace
  do {
    _ = try await fixture.state.saveSmartFiling(plan, captureID: UUID())
    Issue.record("A stale Inbox plan must not write to any destination")
  } catch DictationFilingSaveError.invalidPlan {}
  #expect(fixture.state.workspace == before)
  #expect(try await fixture.store.loadWorkspace().notes.map(\.body) == fixture.notes.map(\.body))
}

@Test(arguments: [false, true]) @MainActor
func partialFilingNondurableMoveLeavesOriginalReviewAndOneUndo(_ superseded: Bool) async throws {
  let fixture = try await SmartFilingFixture.make(notes: partialFilingNotes(inbox: true)) { store in
    { workspace, preferences, trashed, generation in
      if let commit = workspace.dictationFilingLedger.commits.first,
        commit.state == .committed, commit.review != nil, !commit.canMoveReview
      {
        if superseded { return .superseded }
        throw SmartFilingFailure.injected
      }
      return try await store.save(
        workspace: workspace, preferences: preferences, trashedNotes: trashed, generation: generation
      )
    }
  }
  defer { fixture.removeFiles() }
  let plan = try await fixture.partialPlan()
  let captureID = UUID()
  let receipt = try await fixture.state.saveSmartFiling(plan, captureID: captureID)
  let before = fixture.state.workspace
  let persisted = try await fixture.store.loadWorkspace()
  #expect(await fixture.state.moveSmartCapture(receipt, to: fixture.notes[1].id) == nil)
  #expect(fixture.state.workspace == before)
  #expect(try await fixture.store.loadWorkspace() == persisted)
  #expect(try await fixture.state.saveSmartFiling(plan, captureID: captureID) == receipt)
  #expect(await fixture.state.undoSmartCapture(receipt))
  #expect(try await fixture.store.loadWorkspace().notes.map(\.body) == fixture.notes.map(\.body))
}

@Test(arguments: [false, true]) @MainActor
func partialFilingRejectsReviewMoveAndAggregateUndoAfterEitherDestinationIsEdited(
  editedInbox: Bool
) async throws {
  let fixture = try await SmartFilingFixture.make(notes: partialFilingNotes(inbox: true))
  defer { fixture.removeFiles() }
  let plan = try await fixture.partialPlan()
  let receipt = try await fixture.state.saveSmartFiling(plan, captureID: UUID())
  fixture.state.workspace.updateContent(
    id: editedInbox ? receipt.noteID : fixture.notes[0].id, body: "newer edit", rtf: nil
  )
  let before = fixture.state.workspace
  #expect(await fixture.state.moveSmartCapture(receipt, to: fixture.notes[1].id) == nil)
  #expect(!(await fixture.state.undoSmartCapture(receipt)))
  #expect(fixture.state.workspace == before)
}

private func partialFilingNotes(inbox: Bool) -> [Note] {
  [
    Note(title: "Fleck", body: "Fleck development and audio recording fixes"),
    Note(title: "School", body: "Class schedules and study plans"),
  ] + (inbox ? [Note(title: "Inbox", body: "Existing Inbox thought")] : [])
}

@MainActor
private struct SmartFilingFixture {
  let state: AppState
  let store: LocalStore
  let root: URL
  let notes: [Note]

  func plan() throws -> DictationFilingPlan {
    let text = "Alpha planning task. Beta cooking task."
    let chunks = try #require(DictationFilingPlan.hostChunks(in: text))
    let fragments = chunks.enumerated().map {
      DictationFilingPlan.Fragment(text: $0.element, destinationID: notes[$0.offset].id)
    }
    return try #require(DictationFilingPlan.make(
      text: text, fragments: fragments, candidates: state.activeDestinations(), inboxID: nil
    ))
  }

  func partialPlan() async throws -> DictationFilingPlan {
    let analysis = await TopicAwareDictationRouter().analyze(
      transcript: "For Fleck, fix recording and for botany, press leaves",
      candidates: state.activeDestinations(),
      inboxID: notes.first { $0.title == "Inbox" }?.id
    )
    guard case .filing(let plan) = analysis.decision else {
      throw SmartFilingFailure.missingPartialPlan
    }
    _ = try #require(plan.reviewInboxID)
    return plan
  }

  func removeFiles() { try? FileManager.default.removeItem(at: root) }

  static func make(
    notes: [Note] = [
      Note(title: "Alpha", body: "# Planning\nExisting\n# Later\nTail"),
      Note(title: "Beta", body: "# Cooking\nExisting\n# Later\nTail"),
    ],
    saveOperation: ((LocalStore) -> AppState.SaveOperation)? = nil
  ) async throws -> Self {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let store = LocalStore(rootURL: root)
    try await store.save(
      workspace: Workspace(notes: notes, selectedNoteID: notes[0].id), preferences: .init()
    )
    let state = try await load(store: store, notes: notes, saveOperation: saveOperation?(store))
    return Self(state: state, store: store, root: root, notes: notes)
  }

  static func load(
    store: LocalStore, notes: [Note], saveOperation: AppState.SaveOperation? = nil
  ) async throws -> AppState {
    let state = AppState(store: store, saveOperation: saveOperation)
    let deadline = ContinuousClock.now + .seconds(2)
    while state.workspace.notes.map(\.id) != notes.map(\.id), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(state.workspace.notes.map(\.id) == notes.map(\.id))
    return state
  }
}

private actor SmartFilingGate {
  private var paused = false
  private var released = false
  private var entered: CheckedContinuation<Void, Never>?
  private var resume: CheckedContinuation<Void, Never>?

  func pause() async {
    guard !released else { return }
    paused = true
    entered?.resume()
    entered = nil
    await withCheckedContinuation { resume = $0 }
  }

  func waitUntilPaused() async {
    if !paused { await withCheckedContinuation { entered = $0 } }
  }

  func release() {
    released = true
    resume?.resume()
    resume = nil
  }
}

private enum SmartFilingFailure: Error {
  case injected
  case missingPartialPlan
}


@Test(arguments: [false, true]) @MainActor
func dictationReplayMixedTopicsCommitDurablyAndUndoTogether(unpunctuated: Bool) async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let store = LocalStore(rootURL: root)
  let inbox = Note(title: "Inbox")
  let homework = Note(title: "Math Homework", body: "Problem set due dates and worksheet deadlines for calculus class")
  let software = Note(title: "Fleck Dev", body: "Dictation router sends captures to inbox. Routing tests and release notes for the editor")
  let notes = [inbox, homework, software]
  try await store.save(workspace: .init(notes: notes, selectedNoteID: inbox.id), preferences: .init())
  let state = try await SmartFilingFixture.load(store: store, notes: notes)
  let homeworkText = "I need to finish problem set four for math homework" + (unpunctuated ? "" : ". It's due Friday.")
  let softwareText = " Also the Fleck dictation router sends everything to the inbox. Add a test for that."
  let transcript = homeworkText + softwareText

  let routing = await TopicAwareDictationRouter().route(
    transcript: transcript,
    candidates: state.activeDestinations(),
    inboxID: inbox.id
  )
  guard case .filing(let plan) = routing else {
    Issue.record("Expected a two-note filing plan")
    return
  }
  #expect(plan.outputs.map(\.text) == [homeworkText, softwareText])
  #expect(plan.extraCuts == (unpunctuated ? [homeworkText.utf16.count] : []))
  let captureID = UUID()
  let receipt = try await state.saveSmartFiling(plan, captureID: captureID)
  #expect(try await state.saveSmartFiling(plan, captureID: captureID) == receipt)
  let committed = try await store.loadWorkspace()
  #expect(committed.dictationFilingLedger.commits.count == 1)
  #expect(committed.notes.first { $0.id == inbox.id }?.body == inbox.body)
  #expect(committed.notes.first { $0.id == homework.id }?.body.contains("problem set four") == true)
  #expect(committed.notes.first { $0.id == software.id }?.body.contains("Add a test for that.") == true)
  #expect(await state.undoSmartCapture(receipt))
  #expect((try await store.loadWorkspace()).notes.map(\.body) == notes.map(\.body))
}
