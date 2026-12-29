import Foundation
import FleckCore
import Testing

@testable import FleckApp

#if CLEAN_DICTATION_ENHANCED_CANDIDATE
@Test(arguments: [false, true]) @MainActor
func longHesitationPassUsesVerifiedReplacementAndOneUndo(editedAfterSave: Bool) async throws {
  let root = undoReceiptTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let note = Note(title: "Projects", body: "Existing.")
  let store = LocalStore(rootURL: root)
  try await store.save(workspace: Workspace(notes: [note], selectedNoteID: note.id), preferences: .init())
  let state = try await undoReceiptLoadedState(store: store, noteIDs: [note.id])
  let body = "I am keeping the rest of this long dictation exactly as originally heard. "
  let rest = String(repeating: body, count: 8) + "That is all."
  let raw = "Um, continue. " + rest
  let receipt = try await state.saveSmartCapture(text: raw, captureID: UUID(), destinationID: note.id)
  let index = try #require(state.workspace.notes.firstIndex { $0.id == note.id })
  if editedAfterSave {
    let later = NoteTextAppender.appending("Later edit", to: state.workspace.notes[index])
    state.workspace.updateContent(id: note.id, body: later.body, rtf: later.richTextRTF)
  }
  let before = state.workspace.notes[index]
  let cleaner = ModelNoteCleaner(engine: LongHesitationTestEngine(), mayLoad: { true })
  let result = try await cleaner.clean(.init(rawText: raw, protectedForms: [], destinationTitle: note.title))
  let expected = "Continue. " + rest
  #expect(result == .accepted(expected))
  guard case .accepted(let cleaned) = result else { return }
  let replaced = await state.replaceSmartCapture(receipt, replacing: raw, with: cleaned)
  if editedAfterSave {
    #expect(replaced == nil)
    #expect(state.workspace.notes[index] == before)
  } else {
    let current = try #require(replaced)
    #expect(current.captureID == receipt.captureID)
    #expect(try await store.loadWorkspace().notes.first { $0.id == note.id }?.body ==
      "Existing.\n\n" + expected)
    #expect(await state.undoSmartCapture(current))
    #expect(try await store.loadWorkspace().notes.first { $0.id == note.id }?.body == "Existing.")
  }
}
#endif

@Test @MainActor
func undoReceiptNamedLedgerUndoTwiceRedoTwiceSameNote() async throws {
  let root = undoReceiptTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let projects = Note(title: "Projects", body: "# Roadmap\nExisting notes.")
  let other = Note(title: "Other", body: "Unrelated")
  let store = LocalStore(rootURL: root)
  try await store.save(
    workspace: Workspace(notes: [projects, other], selectedNoteID: other.id),
    preferences: .init()
  )
  let state = try await undoReceiptLoadedState(store: store, noteIDs: [projects.id, other.id])
  let generation = state.dictationWorkspaceGeneration
  var committed: [DictationUndoReceipt] = []
  var willChanges: [(UUID, String)] = []
  var willInserts: [(UUID, Set<UUID>)] = []
  state.dictationDidCommit = { committed.append($0) }
  state.dictationWillChange = { willChanges.append(($0, $1)) }
  state.dictationWillInsert = { willInserts.append(($0, $1)) }

  let plan1 = try undoReceiptFilingPlan(
    state: state, noteID: projects.id, text: "Roadmap update one."
  )
  let capture1 = UUID()
  let insertion1 = try await state.saveSmartFiling(plan1, captureID: capture1)
  let after1 = try #require(state.workspace.notes.first { $0.id == projects.id })
  let plan2 = try undoReceiptFilingPlan(
    state: state, noteID: projects.id, text: "Roadmap update two."
  )
  let capture2 = UUID()
  let insertion2 = try await state.saveSmartFiling(plan2, captureID: capture2)
  let after2 = try #require(state.workspace.notes.first { $0.id == projects.id })

  #expect(committed.count == 2)
  let receipt1 = try #require(committed.first { $0.captureID == capture1 })
  let receipt2 = try #require(committed.first { $0.captureID == capture2 })
  #expect(receipt1.before.map(\.id) == [projects.id])
  #expect(receipt1.after.map(\.id) == [projects.id])
  #expect(receipt1.before[0].body == projects.body)
  #expect(receipt1.after[0].body == after1.body)
  #expect(receipt1.filing?.captureID == capture1)
  #expect(receipt2.before[0].body == after1.body)
  #expect(receipt2.after[0].body == after2.body)
  #expect(insertion1.filing?.captureID == capture1)
  #expect(insertion2.filing?.captureID == capture2)
  #expect(willInserts.count == 2)
  #expect(willInserts[0].0 == capture1)
  #expect(willInserts[0].1 == Set([projects.id]))
  #expect(willInserts[1].0 == capture2)
  #expect(willInserts[1].1 == Set([projects.id]))
  #expect(state.workspace.dictationFilingLedger.isValid)
  #expect(state.workspace.dictationFilingLedger.commits.count == 2)
  #expect(state.workspace.dictationFilingLedger.commits.allSatisfy { $0.state == .committed })
  #expect(state.workspace.notes.first { $0.id == other.id }?.body == "Unrelated")
  #expect(willChanges.count == 2)
  #expect(willChanges[0].0 == projects.id && willChanges[0].1 == after1.body)
  #expect(willChanges[1].0 == projects.id && willChanges[1].1 == after2.body)
  #expect(!state.dictationSavePending)
  #expect(state.dictationWorkspaceGeneration == generation)

  let undone2 = await state.reverseDictation(receipt2, redoID: nil)
  #expect(undone2?.captureID == capture2)
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == after1.body)
  #expect(
    state.workspace.dictationFilingLedger.commits.first { $0.captureID == capture2 }?.state
      == .undone
  )
  #expect(
    state.workspace.dictationFilingLedger.commits.first { $0.captureID == capture1 }?.state
      == .committed
  )
  #expect(try await store.loadWorkspace().notes.first { $0.id == projects.id }?.body == after1.body)
  #expect(state.workspace.selectedNoteID == other.id)

  let undone1 = await state.reverseDictation(receipt1, redoID: nil)
  #expect(undone1?.captureID == capture1)
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == projects.body)
  #expect(state.workspace.dictationFilingLedger.commits.allSatisfy { $0.state == .undone })
  #expect(try await store.loadWorkspace().notes.first { $0.id == projects.id }?.body == projects.body)
  #expect(state.workspace.selectedNoteID == other.id)
  #expect(willChanges.suffix(2).map { $0.1 } == [after1.body, projects.body])
  #expect(state.dictationWorkspaceGeneration == generation)

  let redoID1 = UUID()
  let redone1 = await state.reverseDictation(receipt1, redoID: redoID1)
  #expect(redone1?.captureID == redoID1)
  #expect(redone1?.before.map(\.body) == [projects.body])
  #expect(redone1?.after.map(\.body) == [after1.body])
  #expect(redone1?.filing?.captureID == redoID1)
  #expect(redone1?.filing?.state == .committed)
  #expect(redone1?.filing?.inputDigest == receipt1.filing?.inputDigest)
  #expect(
    redone1?.filing?.insertions.first?.noteRevision
      == state.workspace.notes.first { $0.id == projects.id }?.revision
  )
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == after1.body)
  #expect(
    state.workspace.dictationFilingLedger.commits.first { $0.captureID == capture1 }?.state
      == .undone
  )
  #expect(
    state.workspace.dictationFilingLedger.commits.first { $0.captureID == redoID1 }?.state
      == .committed
  )
  #expect(state.workspace.dictationFilingLedger.isValid)
  #expect(try await store.loadWorkspace().notes.first { $0.id == projects.id }?.body == after1.body)

  let redoID2 = UUID()
  let redone2 = await state.reverseDictation(receipt2, redoID: redoID2)
  #expect(redone2?.captureID == redoID2)
  #expect(redone2?.filing?.captureID == redoID2)
  #expect(redone2?.filing?.inputDigest == receipt2.filing?.inputDigest)
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == after2.body)
  #expect(
    state.workspace.dictationFilingLedger.commits.first { $0.captureID == capture2 }?.state
      == .undone
  )
  #expect(
    state.workspace.dictationFilingLedger.commits.first { $0.captureID == redoID2 }?.state
      == .committed
  )
  #expect(state.workspace.dictationFilingLedger.isValid)
  #expect(try await store.loadWorkspace().notes.first { $0.id == projects.id }?.body == after2.body)
  #expect(state.workspace.notes.first { $0.id == other.id }?.body == "Unrelated")
  #expect(state.workspace.selectedNoteID == other.id)
  #expect(state.dictationWorkspaceGeneration == generation)

  let reloaded = try await undoReceiptLoadedState(store: store, noteIDs: [projects.id, other.id])
  #expect(reloaded.workspace.notes.first { $0.id == projects.id }?.body == after2.body)
  #expect(reloaded.workspace.dictationFilingLedger.commits.count == 4)
  #expect(reloaded.workspace.dictationFilingLedger.commits.filter { $0.state == .undone }.count == 2)
  #expect(
    reloaded.workspace.dictationFilingLedger.commits.filter { $0.state == .committed }.count == 2
  )
  #expect(reloaded.workspace.dictationFilingLedger.isValid)
}

@Test @MainActor
func undoReceiptCleanedWordingKeepsOriginalBeforeAndInvalidatesLateCleanup() async throws {
  let root = undoReceiptTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let projects = Note(title: "Projects", body: "Existing")
  let store = LocalStore(rootURL: root)
  try await store.save(
    workspace: Workspace(notes: [projects], selectedNoteID: projects.id),
    preferences: .init()
  )
  let state = try await undoReceiptLoadedState(store: store, noteIDs: [projects.id])
  let generation = state.dictationWorkspaceGeneration
  var committed: [DictationUndoReceipt] = []
  var willInserts: [(UUID, Set<UUID>)] = []
  state.dictationDidCommit = { committed.append($0) }
  state.dictationWillInsert = { willInserts.append(($0, $1)) }
  let captureID = UUID()
  let raw = try await state.saveSmartCapture(
    text: "um buy tea tomorrow", captureID: captureID, destinationID: projects.id
  )
  let cleaned = try #require(await state.replaceSmartCapture(
    raw, replacing: "um buy tea tomorrow", with: "Buy tea tomorrow."
  ))
  #expect(cleaned.captureID == captureID)
  #expect(committed.count == 2)
  #expect(willInserts.count == 1)
  let rawReceipt = try #require(committed.first)
  let cleanedReceipt = try #require(committed.last)
  #expect(rawReceipt.captureID == captureID)
  #expect(cleanedReceipt.captureID == captureID)
  #expect(rawReceipt.before.map(\.body) == ["Existing"])
  #expect(rawReceipt.after.map(\.body) == ["Existing\n\num buy tea tomorrow"])
  #expect(cleanedReceipt.before.map(\.body) == ["Existing"])
  #expect(cleanedReceipt.after.map(\.body) == ["Existing\n\nBuy tea tomorrow."])
  #expect(cleanedReceipt.filing == nil)
  #expect(state.dictationWorkspaceGeneration == generation)

  let undone = await state.reverseDictation(cleanedReceipt, redoID: nil)
  #expect(undone?.captureID == captureID)
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == "Existing")
  #expect(try await store.loadWorkspace().notes.first { $0.id == projects.id }?.body == "Existing")
  #expect(await state.replaceSmartCapture(raw, replacing: "Buy tea tomorrow.", with: "Other") == nil)
  let undoneRaw = await state.undoSmartCapture(raw)
  #expect(!undoneRaw)
  #expect(state.dictationWorkspaceGeneration == generation)

  let redoID = UUID()
  let redone = await state.reverseDictation(cleanedReceipt, redoID: redoID)
  #expect(redone?.captureID == redoID)
  #expect(redone?.before.map(\.body) == ["Existing"])
  #expect(redone?.after.map(\.body) == ["Existing\n\nBuy tea tomorrow."])
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == "Existing\n\nBuy tea tomorrow.")
  #expect(
    try await store.loadWorkspace().notes.first { $0.id == projects.id }?.body
      == "Existing\n\nBuy tea tomorrow."
  )
  #expect(state.dictationWorkspaceGeneration == generation)

  let undoneAgain = await state.reverseDictation(try #require(redone), redoID: nil)
  #expect(undoneAgain?.captureID == redoID)
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == "Existing")
  let redoID2 = UUID()
  let redoneAgain = await state.reverseDictation(try #require(redone), redoID: redoID2)
  #expect(redoneAgain?.captureID == redoID2)
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == "Existing\n\nBuy tea tomorrow.")
  #expect(state.dictationWorkspaceGeneration == generation)
}

@Test @MainActor
func undoReceiptCleanedRetryClosesTheRawLedgerRowAndReplaysTheCleanedSuffix() async throws {
  let root = undoReceiptTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let note = Note(title: "Projects", body: "Existing 🧪")
  let store = LocalStore(rootURL: root)
  try await store.save(
    workspace: Workspace(notes: [note], selectedNoteID: note.id), preferences: .init()
  )
  let state = try await undoReceiptLoadedState(store: store, noteIDs: [note.id])
  var latest: DictationUndoReceipt?
  state.dictationDidCommit = { latest = $0 }
  let id = UUID()
  let text = "um, buy tea tomorrow, please"
  let raw = try await state.saveDeferredSmartCapture(text: text, captureID: id, destinationID: note.id)
  let rawRow = try #require(latest?.filing)
  let cleaned = try #require(await state.replaceSmartCapture(raw, replacing: text, with: "买茶。"))
  let receipt = try #require(latest)
  #expect(receipt.filing == rawRow)
  _ = try #require(await state.reverseDictation(receipt, redoID: nil))
  let undone = try await store.loadWorkspace()
  #expect(undone.notes.first?.body == note.body)
  #expect(undone.dictationFilingLedger.commits.first?.state == .undone)
  let redoID = UUID()
  let redo = try #require(await state.reverseDictation(receipt, redoID: redoID))
  let saved = try await store.loadWorkspace()
  #expect(saved.notes.first?.body == note.body + cleaned.insertedSuffix)
  #expect(saved.dictationFilingLedger.preserves(undone.dictationFilingLedger))
  #expect(saved.dictationFilingLedger.commits.map(\.captureID) == [id, redoID])
  #expect(saved.dictationFilingLedger.commits.map(\.state) == [.undone, .committed])
  let insertion = try #require(saved.dictationFilingLedger.commits.last?.insertions.first)
  #expect(insertion.location == note.body.utf16.count)
  #expect(insertion.length == cleaned.insertedSuffix.utf16.count)
  #expect(insertion.digest == DictationFilingLedger.digest(cleaned.insertedSuffix))
  #expect(insertion.noteRevision == saved.notes.first?.revision)
  _ = try #require(await state.reverseDictation(redo, redoID: nil))
  #expect(try await store.loadWorkspace().notes.first?.body == note.body)
  await state.quiescePersistenceForTesting()
}

@Test @MainActor
func undoReceiptMatchesExactUTF8RTFIdentityAndFolder() async throws {
  let root = undoReceiptTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let projects = Note(title: "Projects", body: "Existing")
  let store = LocalStore(rootURL: root)
  try await store.save(
    workspace: Workspace(notes: [projects], selectedNoteID: projects.id),
    preferences: .init()
  )
  let state = try await undoReceiptLoadedState(store: store, noteIDs: [projects.id])
  var committed: [DictationUndoReceipt] = []
  state.dictationDidCommit = { committed.append($0) }
  _ = try await state.saveSmartCapture(
    text: "Captured", captureID: UUID(), destinationID: projects.id
  )
  let receipt = try #require(committed.first)
  let index = try #require(state.workspace.notes.firstIndex { $0.id == projects.id })
  let afterBody = state.workspace.notes[index].body
  let afterRTF = state.workspace.notes[index].richTextRTF

  state.workspace.notes[index].title = "Renamed"
  #expect(receipt.matches(state.workspace, undo: true))
  state.workspace.notes[index].body = afterBody + " "
  #expect(!receipt.matches(state.workspace, undo: true))
  #expect(await state.reverseDictation(receipt, redoID: nil) == nil)
  #expect(state.workspace.notes[index].body == afterBody + " ")

  state.workspace.notes[index].body = afterBody
  state.workspace.notes[index].richTextRTF = Data("different".utf8)
  #expect(!receipt.matches(state.workspace, undo: true))
  #expect(await state.reverseDictation(receipt, redoID: nil) == nil)

  state.workspace.notes[index].richTextRTF = afterRTF
  state.workspace.notes[index].folderID = UUID()
  #expect(!receipt.matches(state.workspace, undo: true))
  #expect(await state.reverseDictation(receipt, redoID: nil) == nil)

  state.workspace.notes[index].folderID = projects.folderID
  let decomposed = "e\u{301}"
  let precomposed = "\u{e9}"
  #expect(decomposed == precomposed)
  let exactNote = Note(id: projects.id, title: "Projects", body: precomposed)
  let exactReceipt = DictationUndoReceipt(
    captureID: UUID(), before: [exactNote], after: [exactNote]
  )
  let exactWorkspace = Workspace(
    notes: [Note(id: projects.id, title: "Projects", body: decomposed)],
    selectedNoteID: projects.id
  )
  #expect(!exactReceipt.matches(exactWorkspace, undo: true))
  #expect(!exactReceipt.matches(exactWorkspace, undo: false))

  state.workspace.notes[index].body = afterBody
  state.workspace.notes[index].richTextRTF = afterRTF
  state.workspace.notes[index].folderID = projects.folderID
  let generationBeforeUndo = state.dictationWorkspaceGeneration
  let undone = await state.reverseDictation(receipt, redoID: nil)
  #expect(undone?.captureID == receipt.captureID)
  let restored = try #require(state.workspace.notes.first { $0.id == projects.id })
  #expect(restored.body == "Existing")
  #expect(restored.title == "Renamed")
  #expect(restored.folderID == projects.folderID)
  #expect(restored.richTextRTF == receipt.before[0].richTextRTF)
  #expect(state.dictationWorkspaceGeneration == generationBeforeUndo)
}

@Test @MainActor
func undoReceiptRefusesWhileNoteIsLocked() async throws {
  let root = undoReceiptTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let projects = Note(title: "Projects", body: "Existing")
  let store = LocalStore(rootURL: root)
  try await store.save(
    workspace: Workspace(notes: [projects], selectedNoteID: projects.id),
    preferences: .init()
  )
  let blockedRestore = UndoReceiptBlockedRestore()
  let state = AppState(
    store: store,
    restoreOperation: { trashedNote, workspace, preferences, generation in
      try await blockedRestore.restore(
        trashedNote, into: workspace, preferences: preferences, generation: generation
      )
    }
  )
  try await undoReceiptWaitUntilLoaded(state, noteIDs: [projects.id])
  let generation = state.dictationWorkspaceGeneration
  var committed: [DictationUndoReceipt] = []
  state.dictationDidCommit = { committed.append($0) }
  _ = try await state.saveSmartCapture(
    text: "Captured", captureID: UUID(), destinationID: projects.id
  )
  let receipt = try #require(committed.first)
  let trashed = TrashedNote(note: projects, deletedAt: Date())
  let restoreTask = try #require(state.restore(trashed, selectsRestoredNote: false))
  await blockedRestore.waitUntilStarted()
  #expect(await state.reverseDictation(receipt, redoID: nil) == nil)
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == "Existing\n\nCaptured")
  await blockedRestore.release()
  _ = await restoreTask.value
  let undone = await state.reverseDictation(receipt, redoID: nil)
  #expect(undone?.captureID == receipt.captureID)
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == "Existing")
  #expect(state.dictationWorkspaceGeneration == generation)
}

@Test @MainActor
func undoReceiptFailedSaveRollsBackAndPublishesWillChange() async throws {
  let root = undoReceiptTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let projects = Note(title: "Projects", body: "Existing")
  let store = LocalStore(rootURL: root)
  try await store.save(
    workspace: Workspace(notes: [projects], selectedNoteID: projects.id),
    preferences: .init()
  )
  let failingSave = UndoReceiptFailingSave(store: store)
  let state = AppState(
    store: store,
    saveOperation: { workspace, preferences, trashedNotes, generation in
      try await failingSave.save(
        workspace: workspace, preferences: preferences,
        trashedNotes: trashedNotes, generation: generation
      )
    }
  )
  try await undoReceiptWaitUntilLoaded(state, noteIDs: [projects.id])
  let generation = state.dictationWorkspaceGeneration
  var committed: [DictationUndoReceipt] = []
  var willChanges: [(UUID, String)] = []
  state.dictationDidCommit = { committed.append($0) }
  state.dictationWillChange = { willChanges.append(($0, $1)) }
  _ = try await state.saveSmartCapture(
    text: "Captured", captureID: UUID(), destinationID: projects.id
  )
  let receipt = try #require(committed.first)
  let afterBody = "Existing\n\nCaptured"
  willChanges.removeAll()
  await failingSave.setFailing(true)
  let undoTask = Task { @MainActor in
    await state.reverseDictation(receipt, redoID: nil)
  }
  await failingSave.waitUntilStarted(count: 1)
  #expect(state.dictationSavePending)
  #expect(willChanges.map { $0.1 } == ["Existing"])
  await failingSave.release()
  let failedUndo = await undoTask.value
  #expect(failedUndo == nil)
  #expect(!state.dictationSavePending)
  #expect(willChanges.map { $0.1 } == ["Existing", afterBody])
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == afterBody)
  #expect(try await store.loadWorkspace().notes.first { $0.id == projects.id }?.body == afterBody)
  #expect(committed.count == 1)
  #expect(state.dictationWorkspaceGeneration == generation)

  await failingSave.setFailing(false)
  let undone = await state.reverseDictation(receipt, redoID: nil)
  #expect(undone?.captureID == receipt.captureID)
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == "Existing")
  willChanges.removeAll()
  await failingSave.setFailing(true)
  let redoID = UUID()
  let redoTask = Task { @MainActor in
    await state.reverseDictation(receipt, redoID: redoID)
  }
  await failingSave.waitUntilStarted(count: 2)
  #expect(state.dictationSavePending)
  #expect(willChanges.map { $0.1 } == [afterBody])
  await failingSave.release()
  let failedRedo = await redoTask.value
  #expect(failedRedo == nil)
  #expect(!state.dictationSavePending)
  #expect(willChanges.map { $0.1 } == [afterBody, "Existing"])
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == "Existing")
  #expect(try await store.loadWorkspace().notes.first { $0.id == projects.id }?.body == "Existing")
  #expect(committed.count == 1)
  #expect(state.dictationWorkspaceGeneration == generation)

  var willInserts: [(UUID, Set<UUID>)] = []
  var failedInsertions: [UUID] = []
  state.dictationWillInsert = { willInserts.append(($0, $1)) }
  state.dictationInsertionFailed = { failedInsertions.append($0) }
  await failingSave.setFailing(true, blocking: false)
  let failedCaptureID = UUID()
  do {
    _ = try await state.saveSmartCapture(
      text: "Never", captureID: failedCaptureID, destinationID: projects.id
    )
    Issue.record("Expected the failing store to reject the capture")
  } catch {}
  #expect(willInserts.count == 1)
  #expect(willInserts[0].0 == failedCaptureID)
  #expect(willInserts[0].1 == Set([projects.id]))
  #expect(failedInsertions == [failedCaptureID])
  #expect(state.workspace.notes.first { $0.id == projects.id }?.body == "Existing")
  #expect(state.dictationWorkspaceGeneration == generation)
}

@Test @MainActor
func undoReceiptAutoCreatedInboxStaysEmptyAndGenerationIgnoresDictationWrites() async throws {
  let root = undoReceiptTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let other = Note(title: "Other", body: "Unrelated")
  let store = LocalStore(rootURL: root)
  try await store.save(
    workspace: Workspace(notes: [other], selectedNoteID: other.id),
    preferences: .init()
  )
  let state = try await undoReceiptLoadedState(store: store, noteIDs: [other.id])
  let generation = state.dictationWorkspaceGeneration
  var committed: [DictationUndoReceipt] = []
  var willInserts: [(UUID, Set<UUID>)] = []
  state.dictationDidCommit = { committed.append($0) }
  state.dictationWillInsert = { willInserts.append(($0, $1)) }
  let captureID = UUID()
  _ = try await state.saveSmartCapture(
    text: "Captured", captureID: captureID, destinationID: nil
  )
  let receipt = try #require(committed.first)
  let inboxID = try #require(receipt.after.first?.id)
  #expect(receipt.before.map(\.id) == [inboxID])
  #expect(receipt.before.first?.body == "")
  #expect(receipt.after.first?.body == "Captured")
  #expect(willInserts.count == 1)
  #expect(willInserts[0].0 == captureID)
  #expect(willInserts[0].1 == Set([inboxID]))
  #expect(state.workspace.notes.map(\.id) == [other.id, inboxID])
  #expect(state.workspace.selectedNoteID == other.id)
  #expect(state.dictationWorkspaceGeneration == generation)

  let undone = await state.reverseDictation(receipt, redoID: nil)
  #expect(undone?.captureID == captureID)
  #expect(state.workspace.notes.map(\.id) == [other.id, inboxID])
  let emptyInbox = try #require(state.workspace.notes.first { $0.id == inboxID })
  #expect(emptyInbox.title == "Inbox")
  #expect(emptyInbox.body == "")
  #expect(emptyInbox.richTextRTF == receipt.before.first?.richTextRTF)
  #expect(state.workspace.selectedNoteID == other.id)
  #expect(state.dictationWorkspaceGeneration == generation)
  #expect(try await store.loadWorkspace().notes.first { $0.id == inboxID }?.body == "")

  let redoID = UUID()
  let redone = await state.reverseDictation(receipt, redoID: redoID)
  #expect(redone?.captureID == redoID)
  #expect(state.workspace.notes.first { $0.id == inboxID }?.body == "Captured")
  #expect(state.dictationWorkspaceGeneration == generation)

  state.updateSelected(body: "Edited")
  #expect(state.dictationWorkspaceGeneration == generation + 1)
  state.select(inboxID)
  #expect(state.workspace.selectedNoteID == inboxID)
  #expect(state.dictationWorkspaceGeneration == generation + 1)
  await state.quiescePersistenceForTesting()
}

@MainActor
private func undoReceiptLoadedState(
  store: LocalStore,
  noteIDs: [UUID],
  saveOperation: AppState.SaveOperation? = nil
) async throws -> AppState {
  let state = AppState(store: store, saveOperation: saveOperation)
  try await undoReceiptWaitUntilLoaded(state, noteIDs: noteIDs)
  return state
}

@MainActor
private func undoReceiptWaitUntilLoaded(_ state: AppState, noteIDs: [UUID]) async throws {
  let deadline = ContinuousClock.now + .seconds(2)
  while state.workspace.notes.map(\.id) != noteIDs, ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(10))
  }
  #expect(state.workspace.notes.map(\.id) == noteIDs)
}

@MainActor
private func undoReceiptFilingPlan(
  state: AppState, noteID: UUID, text: String
) throws -> DictationFilingPlan {
  let candidates = state.activeDestinations()
  let fragments = [DictationFilingPlan.Fragment(text: text, destinationID: noteID)]
  return try #require(DictationFilingPlan.make(
    text: text, fragments: fragments, candidates: candidates
  ))
}

private func undoReceiptTemporaryRoot() -> URL {
  FileManager.default.temporaryDirectory
    .appendingPathComponent(UUID().uuidString, isDirectory: true)
}

private enum UndoReceiptTestError: Error {
  case failed
}

private actor UndoReceiptFailingSave {
  private let store: LocalStore
  private var shouldFail = false
  private var blocksWhenFailing = true
  private var startedCount = 0
  private var startedWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
  private var releaseContinuation: CheckedContinuation<Void, Never>?

  init(store: LocalStore) {
    self.store = store
  }

  func setFailing(_ failing: Bool, blocking: Bool = true) {
    shouldFail = failing
    blocksWhenFailing = blocking
  }

  func save(
    workspace: Workspace,
    preferences: AppPreferences,
    trashedNotes: [Note],
    generation: UInt64
  ) async throws -> LocalStoreSnapshotWriteResult {
    if shouldFail {
      if blocksWhenFailing {
        startedCount += 1
        resumeStartedWaiters()
        await withCheckedContinuation { releaseContinuation = $0 }
      }
      throw UndoReceiptTestError.failed
    }
    return try await store.save(
      workspace: workspace,
      preferences: preferences,
      trashedNotes: trashedNotes,
      generation: generation
    )
  }

  func waitUntilStarted(count: Int) async {
    guard startedCount < count else { return }
    await withCheckedContinuation { continuation in
      startedWaiters.append((count, continuation))
    }
  }

  func release() {
    releaseContinuation?.resume()
    releaseContinuation = nil
  }

  private func resumeStartedWaiters() {
    let ready = startedWaiters.filter { $0.0 <= startedCount }
    startedWaiters.removeAll { $0.0 <= startedCount }
    for waiter in ready {
      waiter.1.resume()
    }
  }
}

private actor UndoReceiptBlockedRestore {
  private var started = false
  private var startedContinuation: CheckedContinuation<Void, Never>?
  private var releaseContinuation: CheckedContinuation<Void, Never>?

  func restore(
    _ trashedNote: TrashedNote,
    into workspace: Workspace,
    preferences: AppPreferences,
    generation: UInt64
  ) async throws -> LocalStore.RestoreOutcome {
    started = true
    startedContinuation?.resume()
    startedContinuation = nil
    await withCheckedContinuation { releaseContinuation = $0 }
    throw UndoReceiptTestError.failed
  }

  func waitUntilStarted() async {
    guard !started else { return }
    await withCheckedContinuation { startedContinuation = $0 }
  }

  func release() {
    releaseContinuation?.resume()
    releaseContinuation = nil
  }
}
