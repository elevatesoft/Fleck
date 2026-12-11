import Combine
import FleckCore
import Foundation
import Testing

@testable import FleckApp

private actor SuspendedActivityRead {
  private let stale: AgentActivityRecord
  private let fresh: AgentActivityRecord
  private var resume: CheckedContinuation<Void, Never>?
  private var hasReleased = false
  private(set) var inputs: [[UUID]] = []
  var isSuspended: Bool { resume != nil }

  init(stale: AgentActivityRecord, fresh: AgentActivityRecord) {
    self.stale = stale
    self.fresh = fresh
  }

  func load(_ workspace: Workspace) async -> [AgentActivityRecord] {
    inputs.append(workspace.notes.map(\.id))
    guard inputs.count == 1 else { return [fresh] }
    if !hasReleased {
      await withCheckedContinuation { resume = $0 }
    }
    return [stale]
  }

  func release() {
    hasReleased = true
    resume?.resume()
    resume = nil
  }
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func agentActivityDropsReadsFromOldWorkspaceOrPrivacyGeneration(privacyChange: Bool) async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let oldNote = Note(title: "Old")
  let newNote = Note(title: "Current")
  func activity(for note: Note) -> AgentActivityRecord {
    let transaction = PreparedAgentTransaction(
      changeID: UUID(), noteID: note.id, noteTitle: note.title,
      actor: .integration(profileID: UUID(), displayName: "Fixture"),
      operationID: UUID(), createdAt: Date(), operation: .appendText,
      patch: AgentTextPatch(beforeText: "", afterText: "a",
        range: NSRange(location: 0, length: 0), prefixContext: "", suffixContext: ""),
      previousRevision: 1, resultingRevision: 2, resultingBodySHA256: ""
    )
    return AgentActivityRecord(transaction: transaction, receipt: AgentWriteReceipt(
      changeID: transaction.changeID, noteID: note.id, previousRevision: 1, resultingRevision: 2
    ))
  }
  let fresh = activity(for: newNote)
  let probe = SuspendedActivityRead(stale: activity(for: oldNote), fresh: fresh)
  let store = LocalStore(rootURL: root)
  try await store.save(
    workspace: Workspace(notes: [oldNote, newNote], selectedNoteID: newNote.id),
    preferences: AppPreferences(), trashedNotes: []
  )
  let state = AppState(store: store, loadAgentActivityOperation: { await probe.load($0) })
  var published: [[AgentActivityRecord]] = []
  let observation = state.$agentActivity.dropFirst().sink { published.append($0) }
  defer { observation.cancel() }

  let deadline = ContinuousClock.now.advanced(by: .seconds(10))
  while ContinuousClock.now < deadline {
    if state.hasFinishedInitialLoad, await probe.isSuspended { break }
    try? await Task.sleep(for: .milliseconds(10))
  }
  let suspended = await probe.isSuspended
  #expect(suspended)
  #expect(state.hasFinishedInitialLoad)
  #expect(published.isEmpty)
  guard suspended, state.hasFinishedInitialLoad else {
    await probe.release()
    return
  }
  if privacyChange {
    await state.setAgentNotePrivate(noteID: oldNote.id, isPrivate: true)
    #expect(state.agentPrivateNoteIDs.contains(oldNote.id))
  } else {
    state.workspace.notes.removeAll { $0.id == oldNote.id }
  }
  await probe.release()
  await state.waitForAgentActivityRefresh()

  #expect(await probe.inputs == [[oldNote.id, newNote.id], privacyChange ? [oldNote.id, newNote.id] : [newNote.id]])
  #expect(published == [[fresh]])
  #expect(state.agentActivity == [fresh])
}
