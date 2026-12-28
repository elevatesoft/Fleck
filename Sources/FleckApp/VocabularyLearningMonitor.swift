#if os(macOS)
import FleckCore
import Foundation

/// What the suggestion UI observes and calls. A keystroke only stores the latest text; the
/// comparison runs on the learner's actor after typing pauses.
@MainActor
final class VocabularyLearningMonitor: ObservableObject {
  struct Checked: Equatable {
    let revision: UInt64
    let suggestions: [VocabularyEditSuggestion]
  }

  @Published private(set) var checked: [UUID: Checked] = [:]

  private let learner: VocabularyEditLearner
  private let pause: Duration
  private var revisions: [UUID: UInt64] = [:]
  private var pending: [UUID: String] = [:]
  private var lastEdit = ContinuousClock.now
  private var timer: Task<Void, Never>?
  private var registrations: Task<Void, Never>?
  private var presented: Set<String> = []

  /// Off drops every watched dictation, so edits are not compared.
  var isEnabled = true {
    didSet {
      guard !isEnabled, oldValue else { return }
      timer?.cancel()
      timer = nil
      for noteID in Array(revisions.keys) { forget(noteID: noteID) }
    }
  }

  init(learner: VocabularyEditLearner, pause: Duration = .seconds(3)) {
    self.learner = learner
    self.pause = pause
  }

  /// In the order they stand in the text. Empty once the note has moved past the text that
  /// was checked, whoever changed it, so a range is never used against other text.
  func suggestions(noteID: UUID, revision: UInt64) -> [VocabularyEditSuggestion] {
    guard let result = checked[noteID], result.revision == revision,
      revisions[noteID] == revision
    else { return [] }
    return result.suggestions
  }

  /// False once something other than the user's own editing changed the note.
  func isCurrent(noteID: UUID, revision: UInt64) -> Bool {
    revisions[noteID] == revision
  }

  /// A suggestion is shown once for the edit it came from, wherever the note is open.
  func wasPresented(_ suggestion: VocabularyEditSuggestion) -> Bool {
    presented.contains(Self.presentationKey(suggestion))
  }

  func markPresented(_ suggestion: VocabularyEditSuggestion) {
    presented.insert(Self.presentationKey(suggestion))
  }

  private static func presentationKey(_ suggestion: VocabularyEditSuggestion) -> String {
    suggestion.captureID.uuidString
      + VocabularyEditLearningState.key(heard: suggestion.heard, meant: suggestion.meant)
  }

  func dictationInserted(
    captureID: UUID, noteID: UUID, body: String, ranges: [NSRange], revision: UInt64
  ) {
    guard isEnabled else { return }
    checked[noteID] = nil
    revisions[noteID] = revision
    pending[noteID] = nil
    let previous = registrations
    registrations = Task { [learner] in
      await previous?.value
      await learner.watch(captureID: captureID, noteID: noteID, body: body, dictated: ranges)
    }
  }

  /// A change from the user's own editing. A gap in revisions means something else also wrote
  /// to the note, so its dictation is no longer compared.
  func userEdited(noteID: UUID, previousRevision: UInt64, revision: UInt64, body: String) {
    guard let expected = revisions[noteID] else { return }
    guard expected == previousRevision else {
      forget(noteID: noteID)
      return
    }
    revisions[noteID] = revision
    pending[noteID] = body
    lastEdit = .now
    guard timer == nil else { return }
    timer = Task { [weak self] in
      while let self, !Task.isCancelled {
        let remaining = pause - (ContinuousClock.now - lastEdit)
        if remaining <= .zero { break }
        try? await Task.sleep(for: remaining)
      }
      guard !Task.isCancelled else { return }
      await self?.check()
    }
  }

  /// Compares now, for example when a note closes.
  func flush() async {
    timer?.cancel()
    await check()
  }

  func accept(_ suggestion: VocabularyEditSuggestion) async throws
    -> VocabularyEditLearner.Acceptance {
    let acceptance = try await learner.accept(suggestion)
    remove(suggestion)
    return acceptance
  }

  func undo(_ acceptance: VocabularyEditLearner.Acceptance) async throws {
    try await learner.undo(acceptance)
    objectWillChange.send()
  }

  func dismiss(_ suggestion: VocabularyEditSuggestion) async {
    await learner.dismiss(suggestion)
    remove(suggestion)
  }

  func clearDismissed() async {
    await learner.clearDismissed()
    objectWillChange.send()
  }

  func dismissedCount() async -> Int {
    await learner.dismissedCount()
  }

  func learnedSpellings() async -> Set<VocabularyLearnedSpelling> {
    await learner.learnedSpellings()
  }

  func replacementPolicy() async -> VocabularyEditLearningState {
    await learner.replacementPolicy()
  }

  /// Every copy of the pair goes, wherever it stands.
  private func remove(_ suggestion: VocabularyEditSuggestion) {
    let key = VocabularyEditLearningState.key(heard: suggestion.heard, meant: suggestion.meant)
    for (noteID, result) in checked {
      let kept = result.suggestions.filter {
        VocabularyEditLearningState.key(heard: $0.heard, meant: $0.meant) != key
      }
      if kept.count != result.suggestions.count {
        checked[noteID] = Checked(revision: result.revision, suggestions: kept)
      }
    }
  }

  func forget(noteID: UUID) {
    revisions[noteID] = nil
    pending[noteID] = nil
    if checked[noteID] != nil { checked[noteID] = nil }
    let previous = registrations
    registrations = Task { [learner] in
      await previous?.value
      await learner.drop(noteID: noteID)
    }
  }

  private func check() async {
    timer = nil
    await registrations?.value
    let edits = pending
    pending = [:]
    for (noteID, body) in edits {
      let revision = revisions[noteID]
      let found = await learner.suggestions(noteID: noteID, body: body)
      guard let revision, revisions[noteID] == revision, pending[noteID] == nil else { continue }
      let result = found.isEmpty ? nil : Checked(revision: revision, suggestions: found)
      if checked[noteID] != result { checked[noteID] = result }
    }
  }
}
#endif
