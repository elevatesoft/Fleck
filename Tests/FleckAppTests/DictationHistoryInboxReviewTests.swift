#if os(macOS)
  import AppKit
  import Foundation
  import FleckCore
  import Testing

  @testable import FleckApp

  private func inboxReviewChooser(captureID: UUID = UUID()) -> DictationCapsuleChooser {
    DictationCapsuleChooser(
      ambiguity: .init(
        captureID: captureID,
        choices: [
          .init(destination: .init(noteID: UUID(), title: "School"), contextHint: "Synthetic"),
          .init(destination: .init(noteID: UUID(), title: "Garden"), contextHint: "Synthetic"),
        ]
      ),
      currentDestinationID: UUID()
    )
  }

  @Test @MainActor func DictationHistoryOffersChooseNoteOnlyForTheReviewedSavedRecord() throws {
    let captureID = UUID()
    let chooser = inboxReviewChooser(captureID: captureID)
    var record = DictationHistoryRecord(
      id: captureID,
      mode: .smartCapture,
      engine: .standard,
      startedAt: Date(timeIntervalSince1970: 1),
      completedAt: Date(timeIntervalSince1970: 2),
      rawTranscript: "raw",
      cleanedTranscript: "clean",
      cleanupOutcome: .cleaned,
      destination: .init(noteID: UUID(), title: "Inbox"),
      insertionOutcome: .saved
    )
    #expect(DictationHistoryInboxReview.chooser(chooser, for: record) == nil)
    record.requiresInboxReview = true
    #expect(DictationHistoryInboxReview.chooser(chooser, for: record) == chooser)
    #expect(DictationHistoryInboxReview.chooser(nil, for: record) == nil)
    #expect(DictationHistoryInboxReview.chooser(inboxReviewChooser(), for: record) == nil)

    var chosen: [UUID?] = []
    let items = DictationHistoryInboxReview.items(for: chooser) { presentedChooser, noteID in
      #expect(presentedChooser == chooser)
      chosen.append(noteID)
    }
    #expect(items.map(\.title) == chooser.choices.map(\.menuTitle) + [chooser.keepInboxTitle])
    items.forEach { $0.action() }
    #expect(chosen == chooser.choices.map(\.id) + [nil])
  }

  @Test @MainActor func DictationHistoryOffersOnlyRetryAfterTheNoteWasAlreadyMoved() throws {
    let captureID = UUID()
    let school = DictationDestination(noteID: UUID(), title: "School")
    let chooser = DictationCapsuleChooser(
      ambiguity: .init(captureID: captureID, choices: [.init(destination: school, contextHint: "")]),
      currentDestinationID: school.noteID,
      allowsKeepInInbox: false
    )
    var dispatchedNoteID: UUID?
    let items = DictationHistoryInboxReview.items(for: chooser) { presentedChooser, noteID in
      #expect(presentedChooser == chooser)
      dispatchedNoteID = noteID
    }
    #expect(items.map(\.title) == ["Retry School"])
    try #require(items.first).action()
    #expect(dispatchedNoteID == school.noteID)
  }

  @Test @MainActor func DictationHistoryOffersExplicitKeepWithNoDestinationChoices() throws {
    let captureID = UUID()
    var keep = DictationCapsuleChooser(ambiguity: .init(captureID: captureID, choices: []))
    keep.reviewPresentationID = UUID()
    var choices: [UUID?] = []
    let items = DictationHistoryInboxReview.items(for: keep) { presentedChooser, noteID in
      #expect(presentedChooser == keep)
      choices.append(noteID)
    }
    #expect(choices.isEmpty)
    #expect(items.map(\.title) == ["Keep in Inbox"])
    try #require(items.first).action()
    #expect(choices == [nil])

    let none = DictationCapsuleChooser(
      ambiguity: .init(captureID: captureID, choices: []), allowsKeepInInbox: false
    )
    #expect(!none.displaysMenu)
    #expect(DictationHistoryInboxReview.items(for: none) { _, _ in
      Issue.record("No action can dispatch from an empty review")
    }.isEmpty)
  }
#endif
