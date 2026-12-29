import AppKit
import FleckCore
import Testing

@testable import FleckApp

// Unless a test mounts an editor, every receipt takes the offscreen path.

@Test @MainActor
func receiptHistoryUndoesFocusedCommitBeforeTheFirstModelEcho() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  fixture.state.select(fixture.projects.id)
  let editor = try fixture.mount(fixture.projects)
  defer { editor.close() }
  let manager = try #require(editor.view.undoManager)
  let captureID = UUID()
  editor.view.setSelectedRange(NSRange(location: 2, length: 0))
  try #require(editor.commands.beginFocusedDictation())
  editor.commands.updateFocusedDictation(provisionalText: "A ")
  let commit = try #require(fixture.history.commitFocused(
    captureID: captureID, editor: editor.commands, text: "A "
  ))
  fixture.history.focusedDidPersist(captureID: captureID)
  editor.commands.finalizeCommittedFocusedDictation(commit)
  #expect(fixture.body(fixture.projects) == "# A Roadmap")
  manager.undo()
  try await fixture.settle(fixture.projects.body, in: editor)
  manager.redo()
  try await fixture.settle("# A Roadmap", in: editor)
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryKeepsNativeUndoWhenTheEditorLosesItsNoteID() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  fixture.state.select(fixture.projects.id)
  let editor = try fixture.mount(fixture.projects)
  defer { editor.close() }
  let manager = try #require(editor.view.undoManager)
  let scroll = try #require(editor.view.enclosingScrollView as? NativeEditorScrollView)
  editor.view.setSelectedRange(NSRange(location: 2, length: 0))
  try #require(editor.commands.beginFocusedDictation())
  editor.commands.updateFocusedDictation(provisionalText: "Draft ")
  scroll.noteID = nil
  let captureID = UUID()
  let commit = try #require(fixture.history.commitFocused(
    captureID: captureID, editor: editor.commands, text: "A "
  ))
  _ = try await fixture.state.flushFocusedDictationSave(captureID: captureID)
  fixture.history.focusedDidPersist(captureID: captureID)
  editor.commands.finalizeCommittedFocusedDictation(commit)
  #expect(editor.commands.usesDictationReceiptHistory)
  #expect(!fixture.history.canHandleRecoveryUndo(captureID: captureID))
  #expect(manager.undoActionName == "Dictation")
  manager.undo()
  try await fixture.settle(fixture.projects.body, in: editor)
  manager.redo()
  try await fixture.settle("# A Roadmap", in: editor)
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryFocusedCommitKeepsEarlierOffscreenDictationAboveTyping() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  let editor = try fixture.mount(fixture.selected)
  defer { editor.close() }
  let manager = try #require(editor.view.undoManager)
  try performMarkerTestEvent(editor.view) {
    editor.view.insertText("x", replacementRange: NSRange(location: 0, length: 0))
  }
  editor.publish()
  let generation = fixture.state.dictationWorkspaceGeneration
  _ = try await fixture.dictate("Groceries update one.", into: fixture.errands)
  let offscreen = try #require(fixture.body(fixture.errands))
  try #require(offscreen != fixture.errands.body)
  editor.view.setSelectedRange(NSRange(location: 1, length: 0))
  try #require(editor.commands.beginFocusedDictation())
  editor.commands.updateFocusedDictation(provisionalText: "测试🧪")
  let id = UUID()
  let commit = try #require(fixture.history.commitFocused(
    captureID: id, editor: editor.commands, text: "测试🧪"
  ))
  _ = try await fixture.state.flushFocusedDictationSave(captureID: id)
  fixture.history.focusedDidPersist(captureID: id)
  editor.commands.finalizeCommittedFocusedDictation(commit)
  editor.publish()
  #expect(fixture.state.dictationWorkspaceGeneration == generation)
  #expect(fixture.isNative(undo: true))
  manager.undo()
  try await fixture.settle("xUnrelated", in: editor)
  #expect(fixture.body(fixture.errands) == offscreen)
  #expect(await fixture.perform(undo: true) == .completed)
  #expect(fixture.body(fixture.errands) == fixture.errands.body)
  #expect(editor.view.string == "xUnrelated")
  #expect(await fixture.perform(undo: false) == .completed)
  #expect(fixture.body(fixture.errands) == offscreen)
  #expect(fixture.isNative(undo: false))
  manager.redo()
  try await fixture.settle("x测试🧪Unrelated", in: editor)
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryFocusedRollbackKeepsEarlierOffscreenDictationAboveTyping() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  let editor = try fixture.mount(fixture.selected)
  defer { editor.close() }
  try performMarkerTestEvent(editor.view) {
    editor.view.insertText("x", replacementRange: NSRange(location: 0, length: 0))
  }
  editor.publish()
  let generation = fixture.state.dictationWorkspaceGeneration
  _ = try await fixture.dictate("Groceries update one.", into: fixture.errands)
  let captureID = UUID()
  editor.view.setSelectedRange(NSRange(location: 1, length: 0))
  try #require(editor.commands.beginFocusedDictation())
  editor.commands.updateFocusedDictation(provisionalText: "cancelled")
  let commit = try #require(fixture.history.commitFocused(
    captureID: captureID, editor: editor.commands, text: "cancelled"
  ))
  #expect(fixture.body(fixture.selected) == "xcancelledUnrelated")
  fixture.history.focusedDidFail(captureID: captureID)
  try #require(fixture.history.rollbackFocused(editor: editor.commands, receipt: commit))
  #expect(fixture.state.dictationWorkspaceGeneration == generation)
  #expect(await fixture.perform(undo: true) == .completed)
  #expect(fixture.body(fixture.errands) == fixture.errands.body)
  #expect(fixture.body(fixture.selected) == "xUnrelated")
  #expect(editor.view.string == "xUnrelated")
  #expect(fixture.isNative(undo: true))
  editor.view.undoManager?.undo()
  #expect(editor.view.string == "Unrelated")
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryUndoesDeletionTypingThenFilingAndRedoesAllThree() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  fixture.state.select(fixture.projects.id)
  let editor = try fixture.mount(fixture.projects)
  defer { editor.close() }
  let manager = try #require(editor.view.undoManager)
  _ = try await fixture.dictate("Roadmap update one.", into: fixture.projects)
  editor.publish()
  let dictated = try #require(fixture.body(fixture.projects))
  let typed = dictated + "B"
  editor.view.setSelectedRange(NSRange(location: dictated.utf16.count, length: 0))
  try performMarkerTestEvent(editor.view) {
    editor.view.insertText("B", replacementRange: editor.view.selectedRange())
  }
  #expect(fixture.body(fixture.projects) == typed)
  try performMarkerTestEvent(editor.view) {
    editor.view.deleteBackward(nil)
  }
  #expect(fixture.body(fixture.projects) == dictated)
  for expected in [typed, dictated, fixture.projects.body] {
    manager.undo()
    try await fixture.settle(expected, in: editor)
  }
  for expected in [dictated, typed, dictated] {
    manager.redo()
    try await fixture.settle(expected, in: editor)
  }
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryConsumesRepeatedCommandsSilentlyDuringUndoAndRedo() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  fixture.state.select(fixture.projects.id)
  let editor = try fixture.mount(fixture.projects)
  defer { editor.close() }
  let window = try #require(editor.view.window)
  let manager = try #require(editor.view.undoManager)
  _ = try await fixture.dictate("Roadmap update one.", into: fixture.projects)
  editor.publish()
  let first = editor.view.string
  _ = try await fixture.dictate("Roadmap update two.", into: fixture.projects)
  editor.publish()
  let second = editor.view.string
  window.makeKeyAndOrderFront(nil)
  try #require(window.makeFirstResponder(editor.view))
  var failures: [String] = []
  fixture.history.onFailure = { failures.append($0) }

  manager.undo()
  try #require(fixture.history.operationInFlight)
  for _ in 0..<5 {
    #expect(fixture.history.handleUndoCommand())
  }
  manager.undo()
  try await fixture.settle(first, in: editor)
  #expect(failures.isEmpty)

  manager.redo()
  try #require(fixture.history.operationInFlight)
  #expect(fixture.history.handleRedoCommand())
  try await fixture.settle(second, in: editor)
  #expect(failures.isEmpty)
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryNativeMarkersFollowSaveOrderAndTypingEndsRedo() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  fixture.state.select(fixture.projects.id)
  let editor = try fixture.mount(fixture.projects)
  defer { editor.close() }
  let undoManager = try #require(editor.view.undoManager)
  let original = fixture.projects.body
  _ = try await fixture.dictate("Roadmap update one.", into: fixture.projects)
  editor.publish()
  let afterB = try #require(fixture.body(fixture.projects))
  _ = try await fixture.dictate("Roadmap update two.", into: fixture.projects)
  editor.publish()
  let afterA = try #require(fixture.body(fixture.projects))

  for expected in [afterB, original] {
    undoManager.undo()
    try await fixture.settle(expected, in: editor)
  }
  for expected in [afterB, afterA] {
    undoManager.redo()
    try await fixture.settle(expected, in: editor)
  }

  undoManager.undo()
  try await fixture.settle(afterB, in: editor)
  #expect(undoManager.canRedo)
  editor.view.insertText(
    "!", replacementRange: NSRange(location: editor.view.string.utf16.count, length: 0)
  )
  editor.view.breakUndoCoalescing()
  #expect(!undoManager.canRedo)
  #expect(fixture.body(fixture.projects) == afterB + "!")

  editor.close()
  #expect(fixture.isNative(undo: false))
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryBindsMarkersWhenTheTextViewArrivesAfterRegistration() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  _ = try await fixture.dictate("Roadmap update one.", into: fixture.projects)

  let editor = try fixture.mount(fixture.projects)
  defer { editor.close() }
  try #require(editor.view.undoManager).undo()

  try await fixture.settle(fixture.projects.body, in: editor)
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryFollowsSaveOrderWhenALateDictationLandsInTheSameNote() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  _ = try await fixture.dictate("Roadmap update one.", into: fixture.projects)
  let afterB = fixture.body(fixture.projects)
  _ = try await fixture.dictate("Roadmap update two.", into: fixture.projects)
  let afterA = fixture.body(fixture.projects)

  #expect(await fixture.perform(undo: true) == .completed)
  #expect(fixture.body(fixture.projects) == afterB)
  #expect(await fixture.perform(undo: true) == .completed)
  #expect(fixture.body(fixture.projects) == fixture.projects.body)
  #expect(await fixture.perform(undo: false) == .completed)
  #expect(fixture.body(fixture.projects) == afterB)
  #expect(await fixture.perform(undo: false) == .completed)
  #expect(fixture.body(fixture.projects) == afterA)
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryUndoesDictationsAcrossNotesNewestFirst() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  _ = try await fixture.dictate("Roadmap update one.", into: fixture.projects)
  let projectsAfter = fixture.body(fixture.projects)
  _ = try await fixture.dictate("Groceries update one.", into: fixture.errands)

  #expect(await fixture.perform(undo: true) == .completed)
  #expect(fixture.body(fixture.errands) == fixture.errands.body)
  #expect(fixture.body(fixture.projects) == projectsAfter)
  #expect(await fixture.perform(undo: true) == .completed)
  #expect(fixture.body(fixture.projects) == fixture.projects.body)
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryLeavesUndoToTheEditorAfterAnInterveningEdit() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  _ = try await fixture.dictate("Groceries update one.", into: fixture.errands)
  let dictated = fixture.body(fixture.errands)

  fixture.state.updateSelected(body: "Typed in another note")

  #expect(fixture.isNative(undo: true))
  #expect(fixture.body(fixture.errands) == dictated)
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryConsumesAStaleMarkerOnceInEitherDirection() async throws {
  for undo in [true, false] {
    let fixture = try await ReceiptHistoryFixture()
    defer { fixture.remove() }
    fixture.state.select(fixture.projects.id)
    let editor = try fixture.mount(fixture.projects)
    defer { editor.close() }
    let manager = try #require(editor.view.undoManager)
    let id = try await fixture.dictate("Roadmap update one.", into: fixture.projects)
    editor.publish()
    if !undo {
      manager.undo()
      try await fixture.settle(fixture.projects.body, in: editor)
    }
    let expected = editor.view.string
    let folder = try fixture.state.createFolder(named: "Archive")
    try #require(fixture.state.moveNote(fixture.projects.id, toFolderID: folder.id))
    var messages: [String] = []
    fixture.history.onFailure = { messages.append($0) }
    if undo { manager.undo() } else { manager.redo() }
    try await fixture.settle(expected, in: editor)
    #expect(messages.count == 1)
    #expect(!editor.view.hasDictationMarker(id: id, undo: true))
    #expect(!editor.view.hasDictationMarker(id: id, undo: false))
    if undo { manager.undo() } else { manager.redo() }
    try await fixture.settle(expected, in: editor)
    #expect(messages.count == 1)
    await fixture.state.quiescePersistenceForTesting()
  }
}

@Test @MainActor
func receiptHistoryRefusesAPinWithoutUndoingOlderTyping() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  let editor = try fixture.mount(fixture.selected)
  defer { editor.close() }
  let manager = try #require(editor.view.undoManager)
  try performMarkerTestEvent(editor.view) {
    editor.view.insertText("x", replacementRange: NSRange(location: 0, length: 0))
  }
  _ = try await fixture.dictate("Groceries update one.", into: fixture.errands)
  fixture.state.togglePinned(fixture.projects.id)
  guard case .refused = fixture.history.newestDecision(undo: true) else {
    Issue.record("A pin does not put a native edit above the offscreen receipt")
    return
  }
  #expect(editor.view.string == "xUnrelated")
  #expect(fixture.isNative(undo: true))
  manager.undo()
  #expect(editor.view.string == "Unrelated")
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryDeletesAnExistingTranscriptEvenIfHistoryIsNowOff() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  _ = try await fixture.dictate("Groceries update one.", into: fixture.errands, keepsTranscript: true)
  #expect(fixture.transcripts.records.count == 1)
  fixture.historyEnabled = false
  #expect(await fixture.perform(undo: true) == .completed)
  #expect(fixture.transcripts.records.isEmpty)
  #expect(await fixture.perform(undo: false) == .completed)
  #expect(fixture.transcripts.records.isEmpty)
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryRefusesAnExpiredDictationOnce() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  _ = try await fixture.dictate("Roadmap update one.", into: fixture.projects)
  _ = try await fixture.dictate("Groceries update one.", into: fixture.errands)
  let dictated = fixture.body(fixture.errands)

  fixture.instant = fixture.instant.advanced(by: .seconds(60))

  guard case .refused = fixture.history.newestDecision(undo: true) else {
    Issue.record("Expected a refusal")
    return
  }
  #expect(fixture.isNative(undo: true))
  #expect(fixture.body(fixture.errands) == dictated)
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryKeepsTheReceiptWhenUndoCannotBeSaved() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  _ = try await fixture.dictate("Groceries update one.", into: fixture.errands)
  let dictated = fixture.body(fixture.errands)

  await fixture.saves.setFailing(true)
  let failed = await fixture.perform(undo: true)
  #expect(failed == .refused("Could not undo the dictation. Try again."))
  #expect(fixture.body(fixture.errands) == dictated)

  await fixture.saves.setFailing(false)
  #expect(await fixture.perform(undo: true) == .completed)
  #expect(fixture.body(fixture.errands) == fixture.errands.body)
  await fixture.state.quiescePersistenceForTesting()
}

@Test @MainActor
func receiptHistoryRemovesTheTranscriptOnUndoAndSavesANewOneOnRedo() async throws {
  let fixture = try await ReceiptHistoryFixture()
  defer { fixture.remove() }
  let captureID = try await fixture.dictate("Groceries update one.", into: fixture.errands, keepsTranscript: true)

  #expect(await fixture.perform(undo: true) == .completed)
  #expect(fixture.transcripts.records.isEmpty)
  #expect(await fixture.perform(undo: false) == .completed)
  #expect(fixture.transcripts.records.map(\.rawTranscript) == ["Groceries update one."])
  #expect(fixture.transcripts.records.first?.id != captureID)
  await fixture.state.quiescePersistenceForTesting()
}

@MainActor
private final class ReceiptHistoryFixture {
  let root: URL
  let projects = Note(title: "Projects", body: "# Roadmap")
  let errands = Note(title: "Errands", body: "# Groceries")
  let selected = Note(title: "Selected", body: "Unrelated")
  let state: AppState
  let saves: ReceiptHistorySaves
  let transcripts: DictationHistoryController
  let registry = DictationEditorRegistry()
  var historyEnabled = true
  var instant = ContinuousClock().now
  private(set) var history: DictationUndoHistory!

  init() async throws {
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let store = LocalStore(rootURL: root)
    try await store.save(
      workspace: Workspace(notes: [projects, errands, selected], selectedNoteID: selected.id),
      preferences: .init()
    )
    let saves = ReceiptHistorySaves(store: store)
    self.saves = saves
    state = AppState(store: store, saveOperation: {
      try await saves.save(workspace: $0, preferences: $1, trashedNotes: $2, generation: $3)
    })
    transcripts = DictationHistoryController(store: DictationHistoryStore(rootURL: root))
    let deadline = ContinuousClock.now + .seconds(2)
    while state.workspace.notes.count != 3, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    let history = DictationUndoHistory(
      appState: state,
      historyController: transcripts,
      editorRegistry: registry,
      historyEnabled: { [unowned self] in historyEnabled },
      now: { [unowned self] in instant }
    )
    self.history = history
    state.dictationWillChange = { history.willChange(noteID: $0, expectedBody: $1) }
    state.dictationWillInsert = { history.willInsert(captureID: $0, noteIDs: $1) }
    state.dictationInsertionFailed = { history.insertionFailed(captureID: $0) }
    state.dictationDidCommit = { history.record($0) }
  }

  @discardableResult
  func dictate(_ text: String, into note: Note, keepsTranscript: Bool = false) async throws -> UUID {
    let captureID = UUID()
    if keepsTranscript {
      let saved = await transcripts.save(
        DictationHistoryRecord(
          id: captureID,
          mode: .smartCapture,
          engine: .standard,
          startedAt: Date(),
          completedAt: Date(),
          rawTranscript: text,
          cleanupOutcome: .usedRaw,
          insertionOutcome: .saved
        )
      )
      #expect(saved)
    }
    let plan = try #require(
      DictationFilingPlan.make(
        text: text,
        fragments: [DictationFilingPlan.Fragment(text: text, destinationID: note.id)],
        candidates: state.activeDestinations()
      )
    )
    _ = try await state.saveSmartFiling(plan, captureID: captureID)
    return captureID
  }

  /// Registers before the text view is assigned, as the Notes panel does.
  func mount(_ note: Note) throws -> ReceiptHistoryEditor {
    let editor = try ReceiptHistoryEditor(noteID: note.id, state: state, registry: registry)
    registry.register(editor.commands)
    history.editorDidMount(editor.commands)
    editor.commands.textView = editor.view
    editor.onClose = { [history, registry, commands = editor.commands] in
      history?.editorWillUnmount(commands)
      registry.unregister(commands)
    }
    return editor
  }

  func settle(_ expected: String, in editor: ReceiptHistoryEditor) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while history.operationInFlight, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(!history.operationInFlight)
    #expect(state.workspace.notes.first { $0.id == editor.noteID }?.body == expected)
    editor.publish()
    #expect(editor.view.string == expected)
  }

  func body(_ note: Note) -> String? {
    state.workspace.notes.first { $0.id == note.id }?.body
  }

  func isNative(undo: Bool) -> Bool {
    if case .native = history.newestDecision(undo: undo) { return true }
    return false
  }

  func perform(undo: Bool) async -> DictationUndoHistory.ReceiptResult? {
    guard case .receipt(let entry) = history.newestDecision(undo: undo) else { return nil }
    return await history.performOffscreen(entry, undo: undo)
  }

  func remove() {
    try? FileManager.default.removeItem(at: root)
  }
}

@MainActor
private final class ReceiptHistoryEditor {
  let noteID: UUID
  let commands = EditorCommands()
  let view: ListAwareTextView
  var onClose: (() -> Void)?
  private let state: AppState
  private let coordinator: NativeRichTextEditor.Coordinator
  private let window: NSWindow

  init(noteID: UUID, state: AppState, registry: DictationEditorRegistry) throws {
    self.noteID = noteID
    self.state = state
    let frame = NSRect(x: 0, y: 0, width: 420, height: 200)
    view = ListAwareTextView(frame: frame)
    view.isRichText = true
    view.importsGraphics = false
    view.allowsUndo = true
    coordinator = Self.editor(noteID: noteID, state: state, commands: commands).makeCoordinator()
    view.delegate = coordinator
    let scrollView = NativeEditorScrollView(frame: frame)
    scrollView.documentView = NativeEditorDocumentView(titleField: NSTextField(), textView: view)
    scrollView.noteID = noteID
    window = NSWindow(
      contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = scrollView
    let note = try #require(state.workspace.notes.first { $0.id == noteID })
    try #require(view.textStorage).setAttributedString(
      NSAttributedString(
        string: note.body,
        attributes: EditorTypography.defaultAttributes(family: "Helvetica", size: 17)
      )
    )
  }

  /// Stands in for SwiftUI handing the note's current content to the editor.
  func publish() {
    let editor = Self.editor(noteID: noteID, state: state, commands: commands)
    coordinator.parent = editor
    _ = editor.applyExternalContentIfNeeded(to: view, coordinator: coordinator)
  }

  func close() {
    onClose?()
    onClose = nil
    window.close()
  }

  private static func editor(
    noteID: UUID, state: AppState, commands: EditorCommands
  ) -> NativeRichTextEditor {
    let note = state.workspace.notes.first { $0.id == noteID }
    return NativeRichTextEditor(
      text: note?.body ?? "",
      richTextRTF: note?.richTextRTF,
      noteID: noteID,
      onChange: { state.updateSelected(body: $0, richTextRTF: $1) },
      fontFamily: "Helvetica",
      fontSize: 17,
      textColorHex: nil,
      backgroundColorHex: nil,
      accentColorHex: "#007AFF",
      reduceMotion: true,
      automaticLists: false,
      commands: commands
    )
  }
}

private actor ReceiptHistorySaves {
  private let store: LocalStore
  private var isFailing = false

  init(store: LocalStore) {
    self.store = store
  }

  func setFailing(_ failing: Bool) {
    isFailing = failing
  }

  func save(
    workspace: Workspace,
    preferences: AppPreferences,
    trashedNotes: [Note],
    generation: UInt64
  ) async throws -> LocalStoreSnapshotWriteResult {
    if isFailing { throw CocoaError(.fileWriteUnknown) }
    return try await store.save(
      workspace: workspace,
      preferences: preferences,
      trashedNotes: trashedNotes,
      generation: generation
    )
  }
}
