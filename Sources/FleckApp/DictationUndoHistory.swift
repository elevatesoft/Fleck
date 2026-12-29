#if !FLECK_APPLE_DICTATION_ONLY
  import AppKit
  import FleckCore
  import Foundation

  /// In-memory receipt history for dictation Undo and Redo.
  ///
  /// A mounted note is ordered by its own native undo marker; the marker callback
  /// is the only way a mounted note's receipt acts. An offscreen note is eligible
  /// for 60 seconds after its dictation until an intervening edit invalidates it.
  @MainActor
  final class DictationUndoHistory {
    struct Entry {
      let markerID: UUID
      var receipt: DictationUndoReceipt
      let savedAt: ContinuousClock.Instant
      var historyRecord: DictationHistoryRecord?
      var workspaceGeneration: UInt64
      var installedNoteIDs: Set<UUID>
    }

    private struct Provisional {
      let captureID: UUID
      let noteIDs: Set<UUID>
      let savedAt: ContinuousClock.Instant
      var workspaceGeneration: UInt64
      var installedNoteIDs: Set<UUID>
    }

    private struct FocusedSnapshot {
      let captureID: UUID
      let noteID: UUID
      let before: Note
      var after: Note?
    }

    enum Decision {
      case native
      case receipt(Entry)
      case refused(String)
    }

    enum ReceiptResult: Equatable {
      case completed
      case refused(String)
      case openHistory
      case openDestination(UUID)
    }

    private static let busyMessage = "Wait for the current dictation to finish, then try again."

    private weak var appState: AppState?
    private weak var historyController: DictationHistoryController?
    private weak var editorRegistry: DictationEditorRegistry?
    private weak var coordinator: DictationCoordinator?
    private let historyEnabled: @MainActor () -> Bool
    private let now: @MainActor () -> ContinuousClock.Instant
    private let sleep: @MainActor (Duration) async -> Void
    private let lifetime: Duration

    var onFailure: (@MainActor (String) -> Void)?

    private var undoStack: [Entry] = []
    private var redoStack: [Entry] = []
    private var provisional: [UUID: Provisional] = [:]
    private var focusedSnapshots: [UUID: FocusedSnapshot] = [:]
    private(set) var operationInFlight = false
    private var recoveryContinuation: CheckedContinuation<ReceiptResult, Never>?
    private var recoveryTimeoutTask: Task<Void, Never>?

    init(
      appState: AppState,
      historyController: DictationHistoryController,
      editorRegistry: DictationEditorRegistry,
      coordinator: DictationCoordinator? = nil,
      historyEnabled: @escaping @MainActor () -> Bool,
      now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock().now },
      sleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) },
      lifetime: Duration = .seconds(60)
    ) {
      self.appState = appState
      self.historyController = historyController
      self.editorRegistry = editorRegistry
      self.coordinator = coordinator
      self.historyEnabled = historyEnabled
      self.now = now
      self.sleep = sleep
      self.lifetime = lifetime
    }

    // MARK: - Recording

    func record(_ receipt: DictationUndoReceipt) {
      guard !receipt.noteIDs.isEmpty else { return }
      let record = historyController?.records.first { $0.id == receipt.captureID }
      if let index = undoStack.firstIndex(where: { $0.receipt.captureID == receipt.captureID }) {
        updateEntry(&undoStack[index], receipt: receipt, record: record)
        pruneInvalidEntries()
        return
      }
      if let index = redoStack.firstIndex(where: { $0.receipt.captureID == receipt.captureID }) {
        updateEntry(&redoStack[index], receipt: receipt, record: record)
        pruneInvalidEntries()
        return
      }
      var entry = Entry(
        markerID: receipt.captureID,
        receipt: receipt,
        savedAt: now(),
        historyRecord: record,
        workspaceGeneration: appState?.dictationWorkspaceGeneration ?? 0,
        installedNoteIDs: []
      )
      if let provisionalEntry = provisional.removeValue(forKey: receipt.captureID) {
        entry.workspaceGeneration = provisionalEntry.workspaceGeneration
        entry.installedNoteIDs = provisionalEntry.installedNoteIDs
        for noteID in provisionalEntry.installedNoteIDs where !receipt.noteIDs.contains(noteID) {
          discardMarker(markerID: entry.markerID, on: noteID)
          entry.installedNoteIDs.remove(noteID)
        }
      }
      installMarkers(for: &entry, onlyIfNoNativeEdits: true)
      discardRedoHistory(keeping: receipt.noteIDs)
      undoStack.append(entry)
      pruneInvalidEntries()
    }

    /// A new dictation ends every Redo, including the native ones left in other notes.
    private func discardRedoHistory(keeping noteIDs: Set<UUID>) {
      for entry in redoStack {
        for noteID in entry.installedNoteIDs where !noteIDs.contains(noteID) {
          guard let textView = editorRegistry?.textView(forNote: noteID) else { continue }
          textView.discardDictationMarker(id: entry.markerID)
          textView.discardDictationRedoBranch()
        }
      }
      redoStack.removeAll()
    }

    private func updateEntry(
      _ entry: inout Entry,
      receipt: DictationUndoReceipt,
      record: DictationHistoryRecord?
    ) {
      entry.receipt = receipt
      if let record { entry.historyRecord = record }
      for noteID in entry.installedNoteIDs where !receipt.noteIDs.contains(noteID) {
        discardMarker(markerID: entry.markerID, on: noteID)
        entry.installedNoteIDs.remove(noteID)
      }
      installMarkers(for: &entry, onlyIfNoNativeEdits: false)
    }

    func willInsert(captureID: UUID, noteIDs: Set<UUID>) {
      guard !noteIDs.isEmpty, provisional[captureID] == nil,
        !undoStack.contains(where: { $0.receipt.captureID == captureID }),
        !redoStack.contains(where: { $0.receipt.captureID == captureID })
      else { return }
      var provisionalEntry = Provisional(
        captureID: captureID,
        noteIDs: noteIDs,
        savedAt: now(),
        workspaceGeneration: appState?.dictationWorkspaceGeneration ?? 0,
        installedNoteIDs: []
      )
      let mounted = editorRegistry?.mountedNoteIDs() ?? []
      for noteID in noteIDs where mounted.contains(noteID) {
        guard let textView = editorRegistry?.textView(forNote: noteID) else { continue }
        installMarker(markerID: captureID, on: textView, noteID: noteID)
        provisionalEntry.installedNoteIDs.insert(noteID)
      }
      provisional[captureID] = provisionalEntry
    }

    func insertionFailed(captureID: UUID) {
      guard let provisionalEntry = provisional.removeValue(forKey: captureID) else { return }
      for noteID in provisionalEntry.installedNoteIDs {
        discardMarker(markerID: captureID, on: noteID)
      }
    }

    func willChange(noteID: UUID, expectedBody: String) {
      editorRegistry?.textView(forNote: noteID)?.expectDictationBody(expectedBody)
    }

    // MARK: - Focused dictation

    func commitFocused(
      captureID: UUID, editor: any FocusedDictationEditing, text: String
    ) -> FocusedDictationCommitReceipt? {
      guard let commands = editor as? EditorCommands else {
        return editor.commitFocusedDictation(text: text)
      }
      guard let appState, let noteID = editorRegistry?.noteID(for: commands),
        let before = appState.workspace.notes.first(where: { $0.id == noteID }),
        let textView = editorRegistry?.textView(forNote: noteID), textView === commands.textView
      else { return commands.commitFocusedDictation(text: text, registerNativeUndo: true) }
      installMarker(markerID: captureID, on: textView, noteID: noteID)
      provisional[captureID] = Provisional(
        captureID: captureID,
        noteIDs: [noteID],
        savedAt: now(),
        workspaceGeneration: appState.dictationWorkspaceGeneration,
        installedNoteIDs: [noteID]
      )
      var commit: FocusedDictationCommitReceipt?
      appState.writeDictationWorkspace {
        commit = editor.commitFocusedDictation(text: text)
      }
      guard let commit else {
        focusedDidFail(captureID: captureID)
        return nil
      }
      focusedSnapshots[captureID] = FocusedSnapshot(
        captureID: captureID, noteID: noteID, before: before,
        after: appState.workspace.notes.first(where: { $0.id == noteID })
      )
      return commit
    }

    func rollbackFocused(
      editor: any FocusedDictationEditing, receipt: FocusedDictationCommitReceipt
    ) -> Bool {
      guard let appState else { return editor.rollbackCommittedFocusedDictation(receipt) }
      var rolledBack = false
      appState.writeDictationWorkspace {
        rolledBack = editor.rollbackCommittedFocusedDictation(receipt)
      }
      return rolledBack
    }

    func focusedDidPersist(captureID: UUID) {
      guard let snapshot = focusedSnapshots.removeValue(forKey: captureID),
        let after = snapshot.after
      else {
        focusedDidFail(captureID: captureID)
        return
      }
      record(
        DictationUndoReceipt(
          captureID: captureID,
          before: [snapshot.before],
          after: [after],
          filing: nil
        )
      )
    }

    func focusedDidFail(captureID: UUID) {
      focusedSnapshots.removeValue(forKey: captureID)
      guard let provisionalEntry = provisional.removeValue(forKey: captureID) else { return }
      for noteID in provisionalEntry.installedNoteIDs {
        discardMarker(markerID: captureID, on: noteID)
      }
    }

    // MARK: - Editor attachment

    func editorDidMount(_ editor: any FocusedDictationEditing) {
      guard let commands = editor as? EditorCommands else { return }
      commands.usesDictationReceiptHistory = true
      commands.onTextViewReplacement = { [weak self, weak commands] replaced in
        guard let self, let commands else { return }
        self.forgetMarkers(in: replaced)
        self.attachMarkers(to: commands)
      }
      attachMarkers(to: commands)
    }

    func editorWillUnmount(_ editor: any FocusedDictationEditing) {
      guard let commands = editor as? EditorCommands else { return }
      commands.onTextViewReplacement = nil
      forgetMarkers(in: commands.textView)
    }

    private func forgetMarkers(in textView: NSTextView?) {
      guard let textView, let noteID = editorRegistry?.noteID(for: textView) else { return }
      forgetMarkers(forNote: noteID)
    }

    private func forgetMarkers(forNote noteID: UUID) {
      for captureID in provisional.keys {
        provisional[captureID]?.installedNoteIDs.remove(noteID)
      }
      for index in undoStack.indices {
        undoStack[index].installedNoteIDs.remove(noteID)
      }
      for index in redoStack.indices {
        redoStack[index].installedNoteIDs.remove(noteID)
      }
    }

    /// Rebuilds only Undo markers, and only on a view with no history of its own.
    private func attachMarkers(to commands: EditorCommands) {
      guard !undoStack.isEmpty || !redoStack.isEmpty || !provisional.isEmpty else { return }
      pruneInvalidEntries()
      guard let appState, let noteID = editorRegistry?.noteID(for: commands),
        let textView = commands.textView as? ListAwareTextView
      else { return }
      let undoManager = textView.undoManager
      guard undoManager?.canUndo != true, undoManager?.canRedo != true,
        var expected = appState.workspace.notes.first(where: { $0.id == noteID })
      else { return }
      forgetMarkers(forNote: noteID)
      if let pending = provisional.values.first(where: { $0.noteIDs.contains(noteID) }) {
        installMarker(markerID: pending.captureID, on: textView, noteID: noteID)
        provisional[pending.captureID]?.installedNoteIDs.insert(noteID)
        return
      }
      var chain: [Int] = []
      for index in undoStack.indices.reversed() {
        let entry = undoStack[index]
        guard entry.receipt.noteIDs.contains(noteID) else { continue }
        guard now() < entry.savedAt.advanced(by: lifetime),
          entry.workspaceGeneration == appState.dictationWorkspaceGeneration,
          let after = entry.receipt.after.first(where: { $0.id == noteID }),
          after.body.utf8.elementsEqual(expected.body.utf8),
          after.richTextRTF == expected.richTextRTF
        else { break }
        chain.append(index)
        guard let before = entry.receipt.before.first(where: { $0.id == noteID }) else { break }
        expected = before
      }
      for index in chain.reversed() {
        installMarker(markerID: undoStack[index].markerID, on: textView, noteID: noteID)
        undoStack[index].installedNoteIDs.insert(noteID)
      }
    }

    private func installMarkers(for entry: inout Entry, onlyIfNoNativeEdits: Bool) {
      let mounted = editorRegistry?.mountedNoteIDs() ?? []
      for noteID in entry.receipt.noteIDs where mounted.contains(noteID) {
        guard !entry.installedNoteIDs.contains(noteID) else { continue }
        guard let textView = editorRegistry?.textView(forNote: noteID) else { continue }
        if onlyIfNoNativeEdits {
          let undoManager = textView.undoManager
          if undoManager?.canUndo == true || undoManager?.canRedo == true { continue }
        }
        installMarker(markerID: entry.markerID, on: textView, noteID: noteID)
        entry.installedNoteIDs.insert(noteID)
      }
    }

    private func installMarker(markerID: UUID, on textView: ListAwareTextView, noteID: UUID) {
      textView.installDictationMarker(id: markerID) { [weak self] id, undo in
        self?.markerPerformed(id: id, undo: undo, noteID: noteID)
      }
    }

    private func discardMarker(markerID: UUID, on noteID: UUID) {
      editorRegistry?.textView(forNote: noteID)?.discardDictationMarker(id: markerID)
    }

    private func restoreMarker(id: UUID, undo: Bool, noteID: UUID) {
      editorRegistry?.textView(forNote: noteID)?.restoreDictationMarker(id: id, undo: undo)
    }

    // MARK: - Marker callback

    private func consumeRepeatDuringReversal() -> Bool {
      guard operationInFlight else { return false }
      if coordinator?.recoveryOperationInFlight == true || coordinator?.isNewCaptureActive == true
        || coordinator?.isReceiptSaveInFlight == true
        || (appState?.dictationSavePending == true && !provisional.isEmpty)
      {
        onFailure?(Self.busyMessage)
      }
      return true
    }

    private func markerPerformed(id: UUID, undo: Bool, noteID: UUID) {
      if consumeRepeatDuringReversal() {
        restoreMarker(id: id, undo: undo, noteID: noteID)
        return
      }
      operationInFlight = true
      Task { @MainActor [weak self] in
        guard let self else { return }
        let result = await self.performMarkerOperation(id: id, undo: undo, noteID: noteID)
        self.operationInFlight = false
        self.resumeRecoveryContinuation(result)
      }
    }

    private func performMarkerOperation(
      id: UUID,
      undo: Bool,
      noteID: UUID
    ) async -> ReceiptResult {
      let isRecovery = recoveryContinuation != nil
      if let entry = currentEntry(id: id, undo: undo),
        coordinator?.pendingNoteCleanCaptureID == entry.receipt.captureID
      {
        coordinator?.prepareReceiptUndo(captureID: entry.receipt.captureID)
      }
      if let refusal = await waitForPendingWork(isRecovery: isRecovery) {
        restoreMarker(id: id, undo: undo, noteID: noteID)
        onFailure?(refusal)
        return .refused(refusal)
      }
      guard let entry = currentEntry(id: id, undo: undo), let appState,
        entry.receipt.matches(appState.workspace, undo: undo)
      else {
        discardStaleMarker(id: id, undo: undo, noteID: noteID)
        let message = undo
          ? "That dictation can no longer be undone."
          : "That dictation can no longer be redone."
        onFailure?(message)
        return .refused(message)
      }
      return undo
        ? await performUndo(entry: entry, firingNoteID: noteID)
        : await performRedo(entry: entry, firingNoteID: noteID)
    }

    private func discardStaleMarker(id: UUID, undo: Bool, noteID: UUID) {
      if let view = editorRegistry?.textView(forNote: noteID),
        view.hasDictationMarker(id: id, undo: !undo)
      {
        if undo {
          view.undoManager?.removeAllActions()
          undoStack.removeAll { $0.installedNoteIDs.contains(noteID) }
        } else {
          view.discardDictationMarker(id: id)
          view.discardDictationRedoBranch()
        }
        redoStack.removeAll { $0.installedNoteIDs.contains(noteID) }
      }
      undoStack.removeAll { $0.markerID == id }
      redoStack.removeAll { $0.markerID == id }
    }

    private func currentEntry(id: UUID, undo: Bool) -> Entry? {
      undo
        ? undoStack.first { $0.markerID == id }
        : redoStack.first { $0.markerID == id }
    }

    private func waitForPendingWork(isRecovery: Bool) async -> String? {
      for _ in 0..<250 {
        if appState?.dictationSavePending != true,
          coordinator?.isReceiptSaveInFlight != true,
          isRecovery || coordinator?.recoveryOperationInFlight != true,
          isRecovery || coordinator?.isNewCaptureActive != true
        {
          break
        }
        await sleep(.milliseconds(20))
      }
      if appState?.dictationSavePending == true || coordinator?.isReceiptSaveInFlight == true
        || (!isRecovery && coordinator?.recoveryOperationInFlight == true)
        || (!isRecovery && coordinator?.isNewCaptureActive == true)
      {
        return Self.busyMessage
      }
      return nil
    }

    // MARK: - Undo and Redo

    private func performUndo(entry: Entry, firingNoteID: UUID?) async -> ReceiptResult {
      guard let appState else {
        return .refused("Dictation is unavailable.")
      }
      let captureID = entry.receipt.captureID
      coordinator?.prepareReceiptUndo(captureID: captureID)
      guard let reversed = await appState.reverseDictation(entry.receipt, redoID: nil) else {
        if let noteID = entry.receipt.after.first?.id ?? entry.receipt.before.first?.id {
          coordinator?.failReceiptUndo(captureID: captureID, noteID: noteID)
        }
        let message = "Could not undo the dictation. Try again."
        onFailure?(message)
        if let firingNoteID { restoreMarker(id: entry.markerID, undo: true, noteID: firingNoteID) }
        return .refused(message)
      }
      guard let index = undoStack.firstIndex(where: { $0.markerID == entry.markerID }) else {
        return .completed
      }
      var moved = undoStack.remove(at: index)
      moved.receipt = reversed
      moved.historyRecord =
        historyController?.records.first { $0.id == captureID } ?? moved.historyRecord
      let keepNoteID = firingNoteID
      for noteID in moved.installedNoteIDs where noteID != keepNoteID {
        discardMarker(markerID: moved.markerID, on: noteID)
      }
      moved.installedNoteIDs = keepNoteID.map { [$0] } ?? []
      redoStack.append(moved)
      coordinator?.completeReceiptUndo(captureID: captureID)
      if moved.historyRecord != nil {
        let deleted = await historyController?.deleteTranscript(captureID) ?? true
        if !deleted {
          coordinator?.markReceiptHistoryFailure()
          let message = "The dictation was undone, but its History entry could not be removed."
          onFailure?(message)
          return .openHistory
        }
      }
      return .completed
    }

    private func performRedo(entry: Entry, firingNoteID: UUID?) async -> ReceiptResult {
      guard let appState else {
        return .refused("Dictation is unavailable.")
      }
      let originalCaptureID = entry.receipt.captureID
      let redoID = UUID()
      var savedRecord: DictationHistoryRecord?
      if historyEnabled(),
        let retained =
          entry.historyRecord
          ?? historyController?.records.first(where: { $0.id == originalCaptureID })
      {
        let redone = redoneRecord(retained, id: redoID)
        guard await historyController?.save(redone) == true else {
          let message = "Could not redo the dictation because its History entry could not be saved."
          onFailure?(message)
          if let firingNoteID {
            restoreMarker(id: entry.markerID, undo: false, noteID: firingNoteID)
          }
          return .refused(message)
        }
        savedRecord = redone
      }
      guard let reversed = await appState.reverseDictation(entry.receipt, redoID: redoID) else {
        if let savedRecord {
          _ = await historyController?.deleteTranscript(savedRecord.id)
        }
        let message = "Could not redo the dictation. Try again."
        onFailure?(message)
        if let firingNoteID { restoreMarker(id: entry.markerID, undo: false, noteID: firingNoteID) }
        return .refused(message)
      }
      guard let index = redoStack.firstIndex(where: { $0.markerID == entry.markerID }) else {
        return .completed
      }
      var moved = redoStack.remove(at: index)
      moved.receipt = reversed
      moved.historyRecord = savedRecord ?? moved.historyRecord
      let keepNoteID = firingNoteID
      for noteID in moved.installedNoteIDs where noteID != keepNoteID {
        discardMarker(markerID: moved.markerID, on: noteID)
      }
      moved.installedNoteIDs = keepNoteID.map { [$0] } ?? []
      undoStack.append(moved)
      if let primaryNoteID = reversed.after.first?.id ?? reversed.before.first?.id {
        let beforeBody = reversed.before.first { $0.id == primaryNoteID }?.body ?? ""
        let afterBody = reversed.after.first { $0.id == primaryNoteID }?.body ?? ""
        let suffix =
          afterBody.hasPrefix(beforeBody)
          ? String(afterBody.dropFirst(beforeBody.count)) : afterBody
        coordinator?.restoreReceiptRecoveryState(
          captureID: redoID,
          noteID: primaryNoteID,
          insertedSuffix: suffix,
          filing: reversed.filing
        )
      }
      return .completed
    }

    private func redoneRecord(_ record: DictationHistoryRecord, id: UUID) -> DictationHistoryRecord {
      var redone = DictationHistoryRecord(
        id: id,
        mode: record.mode,
        engine: record.engine,
        startedAt: record.startedAt,
        completedAt: Date(),
        rawTranscript: record.rawTranscript,
        cleanedTranscript: record.cleanedTranscript,
        cleanupOutcome: record.cleanupOutcome,
        destination: record.destination,
        insertionOutcome: .saved
      )
      redone.filedDestinations = record.filedDestinations
      redone.requiresInboxReview = record.requiresInboxReview
      redone.vocabularyUnavailable = record.vocabularyUnavailable
      return redone
    }

    // MARK: - Eligibility

    private func offscreenRefusal(for entry: Entry, undo: Bool) -> String? {
      guard let appState else { return "Dictation is unavailable." }
      if now() >= entry.savedAt.advanced(by: lifetime) {
        return undo ? "That dictation is too old to undo." : "That dictation is too old to redo."
      }
      if entry.workspaceGeneration != appState.dictationWorkspaceGeneration {
        return "That dictation is no longer the newest change."
      }
      if !entry.receipt.matches(appState.workspace, undo: undo) {
        return undo
          ? "That dictation has changed since it was saved, so it can't be undone."
          : "That dictation has changed since it was undone, so it can't be redone."
      }
      return nil
    }

    /// Decides who owns the next Undo or Redo from the newest receipt alone.
    func newestDecision(undo: Bool) -> Decision {
      guard let appState, let entry = (undo ? undoStack : redoStack).last,
        entry.receipt.noteIDs.isDisjoint(with: editorRegistry?.mountedNoteIDs() ?? [])
      else { return .native }
      if let edit = appState.lastBodyEdit, edit.noteID == appState.workspace.selectedNoteID,
        edit.generation > entry.workspaceGeneration
      {
        dropOffscreen(undo: undo)
        return .native
      }
      if let refusal = offscreenRefusal(for: entry, undo: undo) {
        dropOffscreen(undo: undo)
        return .refused(
          refusal
            + (undo
              ? " Press Command-Z again to undo your last edit."
              : " Press Shift-Command-Z again to redo your last edit.")
        )
      }
      return .receipt(entry)
    }

    private func dropOffscreen(undo: Bool) {
      let mounted = editorRegistry?.mountedNoteIDs() ?? []
      if undo {
        undoStack.removeAll { $0.receipt.noteIDs.isDisjoint(with: mounted) }
      } else {
        redoStack.removeAll { $0.receipt.noteIDs.isDisjoint(with: mounted) }
      }
    }

    /// Bounds retention. Content is checked when a receipt is used, because an
    /// older receipt only matches again once the newer ones have been undone.
    private func pruneInvalidEntries() {
      guard let appState else { return }
      let noteIDs = Set(appState.workspace.notes.map(\.id))
      let mounted = editorRegistry?.mountedNoteIDs() ?? []
      let generation = appState.dictationWorkspaceGeneration
      let instant = now()
      func pruned(_ stack: [Entry]) -> [Entry] {
        stack.filter { entry in
          if entry.markerID == stack.last?.markerID { return true }
          guard entry.receipt.noteIDs.isSubset(of: noteIDs) else { return false }
          guard entry.receipt.noteIDs.isDisjoint(with: mounted) else { return true }
          return entry.workspaceGeneration == generation
            && instant < entry.savedAt.advanced(by: lifetime)
        }
      }
      undoStack = pruned(undoStack)
      redoStack = pruned(redoStack)
    }

    // MARK: - Commands

    func handleUndoCommand() -> Bool {
      handleCommand(undo: true)
    }

    func handleRedoCommand() -> Bool {
      handleCommand(undo: false)
    }

    private func handleCommand(undo: Bool) -> Bool {
      guard isNotesCommandContext() else { return false }
      if consumeRepeatDuringReversal() { return true }
      let mounted = editorRegistry?.mountedNoteIDs() ?? []
      if coordinator?.recoveryOperationInFlight == true
        || (appState?.dictationSavePending == true
          && provisional.values.contains(where: { $0.noteIDs.isDisjoint(with: mounted) }))
      {
        onFailure?(Self.busyMessage)
        return true
      }
      switch newestDecision(undo: undo) {
      case .native:
        return false
      case .refused(let message):
        onFailure?(message)
        return true
      case .receipt(let entry):
        operationInFlight = true
        Task { @MainActor [weak self] in
          guard let self else { return }
          let result = await self.performOffscreen(entry, undo: undo)
          self.operationInFlight = false
          self.resumeRecoveryContinuation(result)
        }
        return true
      }
    }

    func performOffscreen(_ entry: Entry, undo: Bool) async -> ReceiptResult {
      if let refusal = await waitForPendingWork(isRecovery: false) {
        onFailure?(refusal)
        return .refused(refusal)
      }
      // A newer dictation, an edit, the clock or a mounted editor may have changed the answer.
      let message: String
      switch newestDecision(undo: undo) {
      case .receipt(let current) where current.markerID == entry.markerID:
        return undo
          ? await performUndo(entry: current, firingNoteID: nil)
          : await performRedo(entry: current, firingNoteID: nil)
      case .refused(let refusal):
        message = refusal
      case .receipt, .native:
        message =
          undo
          ? "Something changed while waiting, so nothing was undone. Try again."
          : "Something changed while waiting, so nothing was redone. Try again."
      }
      onFailure?(message)
      return .refused(message)
    }

    // MARK: - Recovery

    func canHandleRecoveryUndo(captureID: UUID) -> Bool {
      undoStack.contains { $0.receipt.captureID == captureID }
        || redoStack.contains { $0.receipt.captureID == captureID }
    }

    func performRecoveryUndo(captureID: UUID) async -> ReceiptResult {
      guard !operationInFlight,
        let index = undoStack.firstIndex(where: { $0.receipt.captureID == captureID })
      else {
        let message = "That dictation can no longer be undone."
        onFailure?(message)
        return .refused(message)
      }
      var entry = undoStack[index]
      let mounted = editorRegistry?.mountedNoteIDs() ?? []
      let mountedNotes = entry.receipt.noteIDs.intersection(mounted)
      if !mountedNotes.isEmpty {
        guard
          let noteID = mountedNotes.first(where: { noteID in
            editorRegistry?.textView(forNote: noteID)?.hasDictationMarker(
              id: entry.markerID, undo: true
            ) == true
          }),
          let textView = editorRegistry?.textView(forNote: noteID)
        else {
          let message = "That dictation has newer edits on top, so it can't be undone."
          onFailure?(message)
          return .refused(message)
        }
        return await withCheckedContinuation {
          (continuation: CheckedContinuation<ReceiptResult, Never>) in
          recoveryContinuation = continuation
          recoveryTimeoutTask?.cancel()
          recoveryTimeoutTask = Task { @MainActor [weak self] in
            await self?.sleep(.seconds(5))
            guard !Task.isCancelled else { return }
            self?.resumeRecoveryContinuation(.refused("Could not undo the dictation. Try again."))
          }
          textView.undoManager?.undo()
        }
      }
      if let refusal = await waitForPendingWork(isRecovery: true) {
        onFailure?(refusal)
        return .refused(refusal)
      }
      guard !operationInFlight,
        let current = undoStack.first(where: { $0.markerID == entry.markerID }),
        current.receipt.noteIDs.isDisjoint(with: editorRegistry?.mountedNoteIDs() ?? [])
      else {
        onFailure?(Self.busyMessage)
        return .refused(Self.busyMessage)
      }
      entry = current
      if let refusal = offscreenRefusal(for: entry, undo: true) {
        dropOffscreen(undo: true)
        onFailure?(refusal)
        return .refused(refusal)
      }
      operationInFlight = true
      let result = await performUndo(entry: entry, firingNoteID: nil)
      operationInFlight = false
      return result
    }

    private func resumeRecoveryContinuation(_ result: ReceiptResult) {
      recoveryTimeoutTask?.cancel()
      recoveryTimeoutTask = nil
      guard let continuation = recoveryContinuation else { return }
      recoveryContinuation = nil
      continuation.resume(returning: result)
    }

    // MARK: - Context

    private func isNotesCommandContext() -> Bool {
      guard NSApp.isActive, let keyWindow = NSApp.keyWindow,
        let registry = editorRegistry, registry.isNotesWindow(keyWindow),
        keyWindow.attachedSheet == nil
      else { return false }
      let responder = keyWindow.firstResponder
      if let textView = responder as? NSTextView {
        guard let noteID = registry.noteID(for: textView),
          let editor = registry.editor(forNote: noteID),
          editor.textView === textView
        else { return false }
        return !editor.areBodyCommandsBlocked && !editor.isBodyCommandContextBlocked
      }
      if responder is NSTextField || responder is NSText { return false }
      guard let editor = registry.editor(in: keyWindow) else { return true }
      return !editor.areBodyCommandsBlocked && !editor.isBodyCommandContextBlocked
    }
  }
#endif
