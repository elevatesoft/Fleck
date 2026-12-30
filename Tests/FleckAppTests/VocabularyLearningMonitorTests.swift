#if os(macOS)
import FleckCore
import Foundation
import Testing
@testable import FleckApp

@MainActor
private func makeState(_ notes: [Note]) async throws -> (AppState, URL) {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent(UUID().uuidString, isDirectory: true)
  let store = LocalStore(rootURL: root)
  try await store.save(workspace: Workspace(notes: notes, selectedNoteID: notes[0].id), preferences: .init())
  let state = AppState(store: store)
  let deadline = ContinuousClock.now + .seconds(5)
  while state.workspace.notes.map(\.id) != notes.map(\.id), ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(10))
  }
  try #require(state.workspace.notes.map(\.id) == notes.map(\.id))
  return (state, root)
}

@MainActor
private func monitor(_ root: URL) -> VocabularyLearningMonitor {
  VocabularyLearningMonitor(
    learner: VocabularyEditLearner(
      store: PersonalDictionaryStore(rootURL: root),
      isKnownWord: VocabularyEditLearner.systemWordList()
    ),
    pause: .milliseconds(50)
  )
}

@Test @MainActor func editingAFiledDictationSuggestsTheCorrectionAfterAPause() async throws {
  let note = Note(title: "Inbox", body: "Earlier line")
  let (state, root) = try await makeState([note])
  defer { try? FileManager.default.removeItem(at: root) }
  let learning = monitor(root)
  state.vocabularyLearning = learning
  _ = try await state.saveSmartCapture(
    text: "Ask Shivon to check the draft.", captureID: UUID(), destinationID: note.id
  )
  let filed = try #require(state.selectedNote?.body)
  state.updateSelected(
    body: filed.replacingOccurrences(of: "Shivon", with: "Siobhan"), richTextRTF: nil
  )
  let deadline = ContinuousClock.now + .seconds(10)
  while learning.checked[note.id] == nil, ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(20))
  }
  let revision = try #require(state.selectedNote?.revision)
  #expect(learning.suggestions(noteID: note.id, revision: revision).map(\.meant) == ["Siobhan"])
  state.updateSelected(body: "Rewritten elsewhere.", recordsHumanEdit: false)
  let changed = try #require(state.selectedNote?.revision)
  #expect(learning.suggestions(noteID: note.id, revision: changed).isEmpty)
}

@Test @MainActor func editingAModelCleanedDictationStillSuggestsTheCorrection() async throws {
  let note = Note(title: "Inbox", body: "Earlier line")
  let (state, root) = try await makeState([note])
  defer { try? FileManager.default.removeItem(at: root) }
  let learning = monitor(root)
  state.vocabularyLearning = learning
  let receipt = try await state.saveSmartCapture(
    text: "Um, ask Shivon to check the draft.", captureID: UUID(), destinationID: note.id
  )
  _ = try #require(await state.replaceSmartCapture(
    receipt, replacing: "Um, ask Shivon to check the draft.", with: "Ask Shivon to check the draft."
  ))
  let filed = try #require(state.selectedNote?.body)
  state.updateSelected(
    body: filed.replacingOccurrences(of: "Shivon", with: "Siobhan"), richTextRTF: nil
  )
  let deadline = ContinuousClock.now + .seconds(10)
  while learning.checked[note.id] == nil, ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(20))
  }
  let revision = try #require(state.selectedNote?.revision)
  #expect(learning.suggestions(noteID: note.id, revision: revision).map(\.meant) == ["Siobhan"])
}

@Test @MainActor func aChangeFromElsewhereStopsTheComparison() async throws {
  let note = Note(title: "Inbox", body: "Earlier line")
  let (state, root) = try await makeState([note])
  defer { try? FileManager.default.removeItem(at: root) }
  let learning = monitor(root)
  state.vocabularyLearning = learning
  _ = try await state.saveSmartCapture(
    text: "Ask Shivon to check the draft.", captureID: UUID(), destinationID: note.id
  )
  let filed = try #require(state.selectedNote?.body)
  state.updateSelected(body: filed + "\nAdded elsewhere.", recordsHumanEdit: false)
  state.updateSelected(
    body: filed.replacingOccurrences(of: "Shivon", with: "Siobhan"), richTextRTF: nil
  )
  await learning.flush()
  #expect(learning.checked[note.id] == nil)
}

@Test @MainActor func dismissingAPairRemovesEveryCopyOfIt() async throws {
  let note = Note(title: "Inbox", body: "Earlier line")
  let (state, root) = try await makeState([note])
  defer { try? FileManager.default.removeItem(at: root) }
  let learning = monitor(root)
  state.vocabularyLearning = learning
  _ = try await state.saveSmartCapture(
    text: "Ask Shivon today. Then tell Shivon the plan for the week ahead of us.",
    captureID: UUID(), destinationID: note.id
  )
  let filed = try #require(state.selectedNote?.body)
  state.updateSelected(
    body: filed.replacingOccurrences(of: "Shivon", with: "Siobhan"), richTextRTF: nil
  )
  await learning.flush()
  let revision = try #require(state.selectedNote?.revision)
  let found = learning.suggestions(noteID: note.id, revision: revision)
  #expect(found.count == 2)
  await learning.dismiss(try #require(found.first))
  #expect(learning.suggestions(noteID: note.id, revision: revision).isEmpty)
}

@Test @MainActor func focusedDictationIsLearnedInTheNoteThatReceivedIt() async throws {
  let first = Note(title: "First", body: "Call Shivon")
  let second = Note(title: "Second", body: "Call Shivon")
  let (state, root) = try await makeState([first, second])
  defer { try? FileManager.default.removeItem(at: root) }
  let learning = monitor(root)
  state.vocabularyLearning = learning
  let receivedBy = state.focusedDictationNoteID
  state.select(second.id)
  state.learnFromFocusedDictation(captureID: UUID(), noteID: receivedBy, text: "Call Shivon")
  state.updateSelected(body: "Call Siobhan", richTextRTF: nil)
  await learning.flush()
  #expect(learning.checked[second.id] == nil)
}

@Test @MainActor func dictatingOverAWordIsNotTheUsersCorrection() async throws {
  let note = Note(title: "Inbox", body: "Earlier line")
  let (state, root) = try await makeState([note])
  defer { try? FileManager.default.removeItem(at: root) }
  let learning = monitor(root)
  state.vocabularyLearning = learning
  _ = try await state.saveSmartCapture(
    text: "Ask Shivon to check the draft.", captureID: UUID(), destinationID: note.id
  )
  let filed = try #require(state.selectedNote?.body)
  state.updateSelected(
    body: filed.replacingOccurrences(of: "Shivon", with: "Shavonne"), richTextRTF: nil
  )
  state.forgetLearning(noteID: state.focusedDictationNoteID)
  await learning.flush()
  #expect(learning.checked[note.id] == nil)
}

@Test @MainActor func typingCostWithAndWithoutAWatchedDictation() async throws {
  let filler = String(repeating: "The quarterly plan needs another careful pass today. ", count: 250)
  for watched in [false, true, false, true] {
    let note = Note(title: "Inbox", body: filler)
    let (state, root) = try await makeState([note])
    defer { try? FileManager.default.removeItem(at: root) }
    if watched { state.vocabularyLearning = monitor(root) }
    _ = try await state.saveSmartCapture(
      text: "Ask Shivon to check the draft.", captureID: UUID(), destinationID: note.id
    )
    var body = try #require(state.selectedNote?.body)
    var samples: [Duration] = []
    for _ in 0..<600 {
      body.append("a")
      let started = ContinuousClock.now
      state.updateSelected(body: body, richTextRTF: nil)
      samples.append(ContinuousClock.now - started)
    }
    samples.sort()
    print("typing watched=\(watched) p50=\(samples[300]) p95=\(samples[570]) max=\(samples[599])")
    if let learning = state.vocabularyLearning {
      let started = ContinuousClock.now
      await learning.flush()
      print("check after pause, off the main thread: \(ContinuousClock.now - started)")
    }
  }
}
#endif
