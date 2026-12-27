#if os(macOS)
import AppKit
@testable import FleckCore
import Foundation
import Testing
@testable import FleckApp

@MainActor
private struct Fixture {
  let root: URL
  let store: PersonalDictionaryStore
  let monitor: VocabularyLearningMonitor
  let note = UUID()

  init() {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    store = PersonalDictionaryStore(rootURL: root)
    monitor = VocabularyLearningMonitor(
      learner: VocabularyEditLearner(store: store, isKnownWord: VocabularyEditLearner.systemWordList()),
      pause: .milliseconds(20))
  }

  /// Dictates `dictated`, then makes the user's edit and compares it.
  func correct(_ dictated: String, to edited: String, revision: UInt64 = 2) async {
    monitor.dictationInserted(
      captureID: UUID(), noteID: note, body: dictated,
      ranges: [NSRange(location: 0, length: dictated.utf16.count)], revision: 1)
    monitor.userEdited(noteID: note, previousRevision: 1, revision: revision, body: edited)
    await monitor.flush()
  }

  func refresh(
    _ model: VocabularySuggestionModel, revision: UInt64 = 2, blocked: Bool = false,
    onWord: Bool = false
  ) {
    model.refresh(
      monitor: monitor, noteID: note, revision: revision, blocked: blocked,
      caretOnWord: { _ in onWord })
  }
}

@MainActor
private func asked(_ model: VocabularySuggestionModel) -> String? {
  if case .asking(let suggestion) = model.phase { return suggestion.meant }
  return nil
}

@Test @MainActor func bannerWaitsForTheCaretAndShowsAnIgnoredSuggestionOnce() async {
  let fixture = Fixture()
  defer { try? FileManager.default.removeItem(at: fixture.root) }
  await fixture.correct("Ask Shivon to check.", to: "Ask Siobhan to check.")
  let model = VocabularySuggestionModel()
  fixture.refresh(model, blocked: true)
  #expect(model.phase == .hidden)
  fixture.refresh(model, onWord: true)
  #expect(model.phase == .hidden)
  fixture.refresh(model)
  #expect(asked(model) == "Siobhan")
  model.reset()
  fixture.refresh(model)
  #expect(model.phase == .hidden)
  let other = VocabularySuggestionModel()
  fixture.refresh(other)
  #expect(other.phase == .hidden)
}

@Test @MainActor func bannerAddsThenOffersUndoThenConfirmsRemoval() async throws {
  let fixture = Fixture()
  defer { try? FileManager.default.removeItem(at: fixture.root) }
  await fixture.correct("Ask Shivon to check.", to: "Ask Siobhan to check.")
  let model = VocabularySuggestionModel(removedDuration: .milliseconds(100))
  fixture.refresh(model)
  try await model.accept(monitor: fixture.monitor)
  guard case .added = model.phase else { Issue.record("not added"); return }
  #expect(try await fixture.store.snapshot().entries.map(\.preferredForm) == ["Siobhan"])
  try await model.undo(monitor: fixture.monitor)
  guard case .removed = model.phase else { Issue.record("not removed"); return }
  #expect(try await fixture.store.snapshot().entries.isEmpty)
  try await Task.sleep(for: .milliseconds(400))
  #expect(model.phase == .hidden)
}

@Test @MainActor func addedStaysWhileHeld() async throws {
  let fixture = Fixture()
  defer { try? FileManager.default.removeItem(at: fixture.root) }
  await fixture.correct("Ask Shivon to check.", to: "Ask Siobhan to check.")
  let model = VocabularySuggestionModel(addedDuration: .milliseconds(100))
  fixture.refresh(model)
  model.isHeld = true
  try await model.accept(monitor: fixture.monitor)
  try await Task.sleep(for: .milliseconds(300))
  guard case .added = model.phase else { Issue.record("left while held"); return }
  model.isHeld = false
  try await Task.sleep(for: .milliseconds(400))
  #expect(model.phase == .hidden)
}

@Test @MainActor func neverAskDismissesThePairForGood() async {
  let fixture = Fixture()
  defer { try? FileManager.default.removeItem(at: fixture.root) }
  await fixture.correct("Ask Shivon to check.", to: "Ask Siobhan to check.")
  let model = VocabularySuggestionModel()
  fixture.refresh(model)
  await model.neverAsk(monitor: fixture.monitor)
  #expect(model.phase == .hidden)
  #expect(await fixture.monitor.dismissedCount() == 1)
  await fixture.correct("Ask Shivon to check.", to: "Ask Siobhan to check.")
  fixture.refresh(model)
  #expect(model.phase == .hidden)
}

@Test @MainActor func bannerGoesWhenTheWordIsRetypedOrTheNoteChangesElsewhere() async {
  let fixture = Fixture()
  defer { try? FileManager.default.removeItem(at: fixture.root) }
  await fixture.correct("Ask Shivon to check.", to: "Ask Siobhan to check.")
  let model = VocabularySuggestionModel()
  fixture.refresh(model)
  fixture.monitor.userEdited(
    noteID: fixture.note, previousRevision: 2, revision: 3, body: "Ask Shivon to check.")
  fixture.refresh(model, revision: 3)
  #expect(asked(model) == "Siobhan")
  await fixture.monitor.flush()
  fixture.refresh(model, revision: 3)
  #expect(model.phase == .hidden)

  let second = Fixture()
  defer { try? FileManager.default.removeItem(at: second.root) }
  await second.correct("Ask Shivon to check.", to: "Ask Siobhan to check.")
  let other = VocabularySuggestionModel()
  second.refresh(other)
  second.refresh(other, revision: 9)
  #expect(other.phase == .hidden)
}

@Test @MainActor func switchedOffSuggestionsCompareNothing() async {
  let fixture = Fixture()
  defer { try? FileManager.default.removeItem(at: fixture.root) }
  fixture.monitor.isEnabled = false
  await fixture.correct("Ask Shivon to check.", to: "Ask Siobhan to check.")
  #expect(fixture.monitor.checked[fixture.note] == nil)
}

@Test @MainActor func bannerCopyMatchesTheBoards() {
  func suggestion(_ heard: String, _ meant: String, ordinary: Bool, entry: UUID? = nil)
    -> VocabularyEditSuggestion {
    VocabularyEditSuggestion(
      heard: heard, meant: meant, noteID: UUID(), captureID: UUID(), range: NSRange(),
      heardIsOrdinaryWord: ordinary, existingEntryID: entry)
  }
  let name = VocabularySuggestionCopy(
    phase: .asking(suggestion("vor saint", "Vorssaint", ordinary: false)), position: (1, 1))
  #expect(name.title == "Add “Vorssaint” to Vocabulary?")
  #expect(name.detail == "Fleck will write it when it hears “vor saint”.")
  #expect(name.announcement == "Vocabulary suggestion. Add Vorssaint? Fleck will write it when it hears vor saint. Control Command V to review.")
  let word = VocabularySuggestionCopy(
    phase: .asking(suggestion("flag", "Fleck", ordinary: true)), position: (1, 3))
  #expect(word.title == "Use “Fleck” for “flag” when it fits?")
  #expect(word.detail == "“Flag” stays as it is unless the sentence is clearly technical.")
  #expect(word.primary == "Add")
  #expect(word.announcement.hasPrefix("Vocabulary suggestion. Suggestion 1 of 3. Use Fleck for flag when it fits?"))
  let cased = VocabularySuggestionCopy(
    phase: .asking(suggestion("fleck", "Fleck", ordinary: true)), position: (1, 1))
  #expect(cased.title == "Write “Fleck” for “fleck” when it fits?")
  #expect(cased.detail == "“fleck” stays as it is unless the sentence is clearly technical.")
  let joining = VocabularySuggestionCopy(
    phase: .asking(suggestion("fleque", "Fleck", ordinary: false, entry: UUID())), position: (1, 1))
  #expect(joining.title == "Also write “Fleck” for “fleque”?")
  #expect(joining.detail == "“Fleck” is already in Vocabulary.")
}

@Test @MainActor func onlyControlCommandVReachesTheBanner() throws {
  func event(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
    try #require(NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
      context: nil, characters: "v", charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9))
  }
  #expect(VocabularyBannerKeys.KeyView.isReviewShortcut(try event([.command, .control])))
  #expect(!VocabularyBannerKeys.KeyView.isReviewShortcut(try event([.command])))
  #expect(!VocabularyBannerKeys.KeyView.isReviewShortcut(try event([.command, .control, .shift])))
}

@Test @MainActor func theCaretTouchingTheCorrectedWordHoldsTheBanner() {
  let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
  textView.string = "Ask Siobhan to check."
  func blocks(_ location: Int) -> Bool {
    textView.setSelectedRange(NSRange(location: location, length: 0))
    return VocabularySuggestionBanner.caretPlacement(textView, meant: "Siobhan", near: 4) == .onWord
  }
  #expect(blocks(4))
  #expect(blocks(11))
  #expect(!blocks(12))
  #expect(!blocks(0))
}

@Test @MainActor func removingALearnedSpellingKeepsTheWord() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let model = PersonalDictionarySettingsViewModel(store: store)
  await model.load()
  model.beginAddingEntry()
  model.entryEditPreferredForm = "Fleck"
  model.entryEditAliases = "flag, fleet"
  await model.submitEntryEdit()
  let entry = try #require(model.entries.first)
  model.beginEditingEntry(entry)
  model.removeEntryEditSpelling("flag")
  await model.submitEntryEdit()
  #expect(try await store.snapshot().entries.map(\.aliases) == [["fleet"]])
}

@Test @MainActor func aSuggestionStaysHiddenWhileTheNoteIsAheadOfWhatTheBannerSees() async {
  let fixture = Fixture()
  defer { try? FileManager.default.removeItem(at: fixture.root) }
  await fixture.correct("Ask Shivon to check.", to: "Ask Siobhan to check.")
  let model = VocabularySuggestionModel()
  fixture.monitor.userEdited(
    noteID: fixture.note, previousRevision: 2, revision: 3, body: "Ask Siobhan to check. ")
  fixture.refresh(model, revision: 2)
  #expect(model.phase == .hidden)
}

@Test @MainActor func aSuggestionOverTheCaretLineWaitsForAPauseThenScrollsJustEnough() async throws {
  let scrollView = NativeEditorScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
  let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
  textView.isVerticallyResizable = true
  textView.string = String(repeating: "A line of a long note.\n", count: 60) + "Ask Siobhan."
  scrollView.documentView = textView
  let window = NSWindow(
    contentRect: scrollView.frame, styleMask: [.titled], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.contentView = scrollView
  defer { window.close() }
  window.makeFirstResponder(textView)
  textView.layoutManager?.ensureLayout(for: textView.textContainer!)
  textView.sizeToFit()
  let end = (textView.string as NSString).length
  textView.setSelectedRange(NSRange(location: end, length: 0))
  textView.scrollRangeToVisible(textView.selectedRange())
  let word = (textView.string as NSString).range(of: "Siobhan").location
  #expect(VocabularySuggestionBanner.caretPlacement(textView, meant: "Siobhan", near: word) == .covered)

  var pointerDown = false
  var pauses = 0
  let pause = VocabularyBannerPause(duration: .milliseconds(40), isPointerDown: { pointerDown })
  let noteID = UUID()
  let key = VocabularyBannerPause.Key(noteID: noteID, length: end, selection: textView.selectedRange())
  #expect(!pause.isOver(key) { pauses += 1 })
  let typed = VocabularyBannerPause.Key(
    noteID: noteID, length: end + 1, selection: NSRange(location: end + 1, length: 0))
  #expect(!pause.isOver(typed) { pauses += 1 })
  try await Task.sleep(for: .milliseconds(200))
  #expect(pauses == 1)
  #expect(pause.isOver(typed) {})
  pointerDown = true
  #expect(!pause.isOver(typed) {})
  pause.cancel()

  let bottom = scrollView.contentView.bounds.maxY
  scrollView.frame.size.height = 150
  scrollView.layoutSubtreeIfNeeded()
  let before = scrollView.contentView.bounds
  #expect(before.maxY < bottom)
  VocabularySuggestionBanner.revealCaret(in: textView, animated: false)
  let after = scrollView.contentView.bounds
  #expect(scrollView.isCaretVisible(in: textView))
  #expect(after.origin.y > before.origin.y)
  let caret = try #require(scrollView.caretRect(at: end, in: textView))
  #expect(abs(caret.maxY - after.maxY) < 1)
  VocabularySuggestionBanner.revealCaret(in: textView, animated: false)
  #expect(scrollView.contentView.bounds.origin.y == after.origin.y)
  #expect(textView.selectedRange() == NSRange(location: end, length: 0))
}
#endif
