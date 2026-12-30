import Foundation
import FleckCore
import SwiftUI
import Testing

@testable import FleckApp

@Test @MainActor
func WorkspaceSearchPresentationSelectsInlinePointerAndInstantKeyboard() {
  #expect(
    WorkspaceSearchPresentationKind.resolve(
      activation: .pointer,
      reduceMotion: false
    ) == .inline
  )
  #expect(
    WorkspaceSearchPresentationKind.resolve(
      activation: .pointer,
      reduceMotion: true
    ) == .crossfade
  )
  #expect(
    WorkspaceSearchPresentationKind.resolve(
      activation: .keyboard,
      reduceMotion: false
    ) == .instant
  )
  #expect(
    WorkspaceSearchPresentationKind.resolve(
      activation: .keyboard,
      reduceMotion: true
    ) == .instant
  )

  let controller = WorkspaceSearchController()
  controller.present(presentation: .inline)
  #expect(controller.presentationKind == .inline)
}

@Test
func WorkspaceSearchHighlightedTextExpandsPartialModifierAndZWJGraphemeMatches() {
  let accent = Color(red: 0.9, green: 0.2, blue: 0.1)
  let source = "before 👩🏽‍💻👩🏽‍💻 after"
  let highlighted = workspaceSearchHighlightedAttributedString(
    source,
    query: "👩",
    accent: accent
  )

  #expect(String(highlighted.characters) == source)
  #expect(
    highlightedSearchSubstrings(highlighted, accent: accent)
      == ["👩🏽‍💻👩🏽‍💻"]
  )

  let separated = workspaceSearchHighlightedAttributedString(
    "before 👩🏽‍💻 👩🏽‍💻 after",
    query: "🏽",
    accent: accent
  )
  #expect(
    highlightedSearchSubstrings(separated, accent: accent)
      == ["👩🏽‍💻", "👩🏽‍💻"]
  )
}

@Test
func WorkspaceSearchHighlightedTextMatchesTitleAndSnippetRuns() {
  let accent = Color(red: 0.9, green: 0.2, blue: 0.1)
  let titleSource = "Café cafe CAFE — untouched"
  let title = workspaceSearchHighlightedAttributedString(
    titleSource,
    query: "cafe",
    accent: accent
  )
  #expect(String(title.characters) == titleSource)
  #expect(highlightedSearchSubstrings(title, accent: accent) == ["Café", "cafe", "CAFE"])

  let selectedTitle = workspaceSearchHighlightedAttributedString(
    titleSource,
    query: "cafe",
    accent: accent,
    underlineMatches: true
  )
  #expect(String(selectedTitle.characters) == titleSource)
  #expect(underlinedSearchSubstrings(selectedTitle) == ["Café", "cafe", "CAFE"])

  let snippetSource = "prefix cafe, Café, CAFE suffix"
  let snippet = workspaceSearchHighlightedAttributedString(
    snippetSource,
    query: "cafe",
    accent: accent
  )
  #expect(String(snippet.characters) == snippetSource)
  #expect(highlightedSearchSubstrings(snippet, accent: accent) == ["cafe", "Café", "CAFE"])

  let selectedSnippet = workspaceSearchHighlightedAttributedString(
    snippetSource,
    query: "cafe",
    accent: accent,
    underlineMatches: true
  )
  #expect(String(selectedSnippet.characters) == snippetSource)
  #expect(underlinedSearchSubstrings(selectedSnippet) == ["cafe", "Café", "CAFE"])

  let unicodeSource = "📝 Café cafe"
  let unicode = workspaceSearchHighlightedAttributedString(
    unicodeSource,
    query: "CAFE",
    accent: accent
  )
  #expect(String(unicode.characters) == unicodeSource)
  #expect(highlightedSearchSubstrings(unicode, accent: accent) == ["Café", "cafe"])

  let whitespace = workspaceSearchHighlightedAttributedString(
    snippetSource,
    query: " \n\t",
    accent: accent
  )
  #expect(String(whitespace.characters) == snippetSource)
  #expect(highlightedSearchSubstrings(whitespace, accent: accent).isEmpty)

  let updatedAccent = Color(red: 0.0, green: 0.48, blue: 1.0)
  let updated = workspaceSearchHighlightedAttributedString(
    titleSource,
    query: "CAFE",
    accent: updatedAccent
  )
  #expect(String(updated.characters) == titleSource)
  #expect(highlightedSearchSubstrings(updated, accent: updatedAccent) == ["Café", "cafe", "CAFE"])
  #expect(highlightedSearchSubstrings(updated, accent: accent).isEmpty)
}

@Test @MainActor
func WorkspaceSearchPresentationRejectsWhitespaceAndKeepsSelectionOutOfRecomputation() async {
  let first = workspaceSearchTestNote("00000000-0000-0000-0000-000000000001", title: "First")
  let second = workspaceSearchTestNote("00000000-0000-0000-0000-000000000002", title: "Second")
  var activated: [UUID] = []
  let controller = WorkspaceSearchController(searchOperation: { _, notes, _ in
    notes.map(workspaceSearchTestResult)
  })

  controller.present()
  controller.setQuery(" \n\t", in: [first, second])
  await settleWorkspaceSearch()

  #expect(controller.results.isEmpty)
  #expect(controller.highlightedNoteID == nil)
  #expect(
    !controller.activateHighlighted(currentNoteIDs: Set([first.id, second.id])) {
      activated.append($0)
    }
  )
  #expect(activated.isEmpty)
}

@Test @MainActor
func WorkspaceSearchPresentationRefreshesOnlyForRelevantSnapshotChanges() async {
  let note = Note(title: "Café", body: "naïve")
  var requested: [[Note]] = []
  let controller = WorkspaceSearchController(searchOperation: { _, notes, _ in
    requested.append(notes)
    return notes.map(workspaceSearchTestResult)
  })
  controller.present()
  controller.refresh(in: [note])
  #expect(requested.isEmpty)

  controller.setQuery("ca", in: [note])
  controller.refresh(in: [note], recordsUsage: true)
  await settleWorkspaceSearch()
  #expect(controller.resultsAreCurrent)
  #expect(requested.count == 1)

  var changed = note
  changed.revision += 1
  changed.folderID = UUID()
  changed.richTextRTF = Data([1, 2, 3])
  controller.refresh(in: [changed])
  #expect(controller.resultsAreCurrent)

  changed.body = "nai\u{308}ve"
  controller.refresh(in: [changed])
  #expect(!controller.resultsAreCurrent)
  await settleWorkspaceSearch()
  #expect(controller.resultsAreCurrent)
  #expect(requested.count == 2)
  #expect(requested.last?.first?.body.utf8.count == changed.body.utf8.count)
}

@Test @MainActor
func WorkspaceSearchPresentationReranksAutomaticHighlightAndKeepsManualSelection() async {
  let first = Note(title: "First", body: "")
  let second = Note(title: "Second", body: "")
  let controller = WorkspaceSearchController(searchOperation: { query, _, _ in
    switch query {
    case "f": [first, second].map(workspaceSearchTestResult)
    case "fin": [second].map(workspaceSearchTestResult)
    default: [second, first].map(workspaceSearchTestResult)
    }
  })
  controller.present()

  controller.setQuery("f", in: [first, second])
  await settleWorkspaceSearch()
  #expect(controller.highlightedNoteID == first.id)

  controller.setQuery("fi", in: [first, second])
  await settleWorkspaceSearch()
  #expect(controller.highlightedNoteID == second.id)

  controller.moveHighlight(.down)
  controller.setQuery("fir", in: [first, second])
  await settleWorkspaceSearch()
  #expect(controller.highlightedNoteID == first.id)

  controller.setQuery("fin", in: [first, second])
  await settleWorkspaceSearch()
  #expect(controller.highlightedNoteID == second.id)

  controller.setQuery("final", in: [first, second])
  await settleWorkspaceSearch()
  #expect(controller.highlightedNoteID == second.id)

  controller.highlight(row: first.id.uuidString)
  controller.setQuery("finally", in: [first, second])
  await settleWorkspaceSearch()
  #expect(controller.highlightedNoteID == first.id)
}

@Test @MainActor
func WorkspaceSearchPresentationDoesNotRestoreAFilteredOutFolderHighlight() async {
  let note = Note(title: "Note", body: "")
  let noteID = note.id.uuidString
  let folderID = "folder:\(UUID().uuidString)"
  let controller = WorkspaceSearchController(searchOperation: { _, notes, _ in
    notes.map(workspaceSearchTestResult)
  })
  controller.present()
  controller.setQuery("fo", in: [note])
  await settleWorkspaceSearch()
  controller.highlight(row: folderID)
  #expect(controller.selection(in: [noteID, folderID]) == folderID)

  controller.setQuery("fox", in: [note])
  controller.reconcileSearchHighlight(in: [noteID])
  await settleWorkspaceSearch()
  controller.reconcileSearchHighlight(in: [noteID])

  controller.setQuery("fo", in: [note])
  await settleWorkspaceSearch()
  #expect(controller.selection(in: [noteID, folderID]) == noteID)
}

@Test @MainActor
func WorkspaceSearchPresentationNavigatesBoundariesByStableUUID() async {
  let notes = [
    workspaceSearchTestNote("00000000-0000-0000-0000-000000000001", title: "One"),
    workspaceSearchTestNote("00000000-0000-0000-0000-000000000002", title: "Two"),
    workspaceSearchTestNote("00000000-0000-0000-0000-000000000003", title: "Three"),
  ]
  let controller = WorkspaceSearchController(searchOperation: { _, notes, _ in
    notes.map(workspaceSearchTestResult)
  })

  controller.present()
  controller.setQuery("anything", in: notes)
  await settleWorkspaceSearch()

  #expect(controller.highlightedNoteID == notes[0].id)
  controller.moveHighlight(.down)
  #expect(controller.highlightedNoteID == notes[1].id)
  controller.moveHighlight(.down)
  #expect(controller.highlightedNoteID == notes[2].id)
  controller.moveHighlight(.down)
  #expect(controller.highlightedNoteID == notes[2].id)
  controller.moveHighlight(.up)
  #expect(controller.highlightedNoteID == notes[1].id)
  controller.moveHighlight(.up)
  #expect(controller.highlightedNoteID == notes[0].id)
  controller.moveHighlight(.up)
  #expect(controller.highlightedNoteID == notes[0].id)
}

@Test @MainActor
func WorkspaceSearchPresentationGuardsRacesAndPreservesUUIDAcrossReordering() async throws {
  let first = workspaceSearchTestNote("00000000-0000-0000-0000-000000000001", title: "First")
  let second = workspaceSearchTestNote("00000000-0000-0000-0000-000000000002", title: "Second")
  let third = workspaceSearchTestNote("00000000-0000-0000-0000-000000000003", title: "Third")
  let operation: WorkspaceSearchController.SearchOperation = { query, notes, _ in
    if query == "old" {
      try? await Task.sleep(for: .milliseconds(40))
      return [workspaceSearchTestResult(first)]
    }
    return notes.map(workspaceSearchTestResult)
  }
  let controller = WorkspaceSearchController(searchOperation: operation)

  controller.present()
  controller.setQuery("old", in: [first, second, third])
  controller.setQuery("new", in: [first, second, third])
  try await Task.sleep(for: .milliseconds(80))
  await settleWorkspaceSearch()

  #expect(controller.results.map(\.noteID) == [first.id, second.id, third.id])
  controller.moveHighlight(.down)
  #expect(controller.highlightedNoteID == second.id)

  controller.refresh(in: [third, second, first])
  await settleWorkspaceSearch()
  #expect(controller.highlightedNoteID == second.id)

  controller.refresh(in: [third, first])
  await settleWorkspaceSearch()
  #expect(controller.highlightedNoteID == third.id)
}

@Test(arguments: [false, true]) @MainActor
func WorkspaceSearchAnalyticsCountsResultOpenAndItsSearchExactlyOnce(
  settlesBeforeOpening: Bool
) async throws {
  let suite = "FleckWorkspaceSearchAnalytics-\(UUID())"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let (batches, continuation) = AsyncStream.makeStream(of: [UsageAnalytics.Event].self)
  let analytics = UsageAnalytics(defaults: defaults, upload: { _, events in
    continuation.yield(events)
  })
  defer { analytics.setEnabled(false) }
  analytics.setEnabled(true)
  let note = workspaceSearchTestNote("00000000-0000-0000-0000-000000000001", title: "Synthetic")
  let controller = WorkspaceSearchController(
    searchOperation: { _, notes, _ in notes.map(workspaceSearchTestResult) },
    usageAnalytics: analytics
  )
  controller.present()
  controller.setQuery("synthetic", in: [note])
  #expect(controller.isUpdatingResults)
  for _ in 0..<4 {
    #expect(controller.handleKey(.return, isInitialPress: false))
  }
  #expect(analytics.flush() == nil)
  await settleWorkspaceSearch()
  if settlesBeforeOpening {
    let deadline = ContinuousClock.now + .seconds(2)
    var pending = analytics.flush()
    while pending == nil && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(20))
      pending = analytics.flush()
    }
    await (try #require(pending)).value
  }
  #expect(controller.activateResult(note.id, currentNoteIDs: [note.id], activate: { _ in }))
  #expect(!controller.activateResult(note.id, currentNoteIDs: [note.id], activate: { _ in }))

  await (try #require(analytics.flush())).value
  continuation.finish()
  var events: [UsageAnalytics.Event] = []
  for await batch in batches { events.append(contentsOf: batch) }
  #expect(events.count == 3)
  #expect(events.contains(.feature(.noteSearched, count: 1)))
  #expect(events.contains(.feature(.searchResultOpened, count: 1)))
  #expect(events.contains { event in
    if case .performance(.searchLatency, let buckets) = event { return buckets.count == 1 }
    return false
  })
}

@Test @MainActor
func WorkspaceSearchPresentationInvalidatesResultsDuringRefresh() async throws {
  let first = workspaceSearchTestNote("00000000-0000-0000-0000-000000000001", title: "First")
  let second = workspaceSearchTestNote("00000000-0000-0000-0000-000000000002", title: "Second")
  let notes = [first, second]
  let operation: WorkspaceSearchController.SearchOperation = { query, _, _ in
    if query == "new" {
      try? await Task.sleep(for: .milliseconds(80))
      return [workspaceSearchTestResult(second)]
    }
    return [workspaceSearchTestResult(first)]
  }
  let controller = WorkspaceSearchController(searchOperation: operation)

  controller.present()
  controller.setQuery("old", in: notes)
  await settleWorkspaceSearch()
  #expect(controller.results.map(\.noteID) == [first.id])

  controller.setQuery("new", in: notes)
  #expect(!controller.resultsAreCurrent)
  var activated: [UUID] = []
  #expect(
    !controller.activateResult(
      first.id,
      currentNoteIDs: Set(notes.map(\.id)),
      activate: { activated.append($0) }
    )
  )
  #expect(activated.isEmpty)
  #expect(controller.isPresented)

  try await Task.sleep(for: .milliseconds(100))
  await settleWorkspaceSearch()
  #expect(controller.resultsAreCurrent)
  #expect(controller.results.map(\.noteID) == [second.id])
}

@Test @MainActor
func WorkspaceSearchPresentationActivatesOnceAndRejectsDeletedResults() async {
  let first = workspaceSearchTestNote("00000000-0000-0000-0000-000000000001", title: "First")
  let second = workspaceSearchTestNote("00000000-0000-0000-0000-000000000002", title: "Second")
  let third = workspaceSearchTestNote("00000000-0000-0000-0000-000000000003", title: "Third")
  let notes = [first, second, third]
  let controller = WorkspaceSearchController(searchOperation: { _, notes, _ in
    notes.map(workspaceSearchTestResult)
  })

  controller.present()
  controller.setQuery("anything", in: notes)
  await settleWorkspaceSearch()
  controller.moveHighlight(.down)

  var activated: [UUID] = []
  #expect(
    controller.activateHighlighted(currentNoteIDs: Set(notes.map(\.id))) {
      activated.append($0)
    }
  )
  #expect(
    !controller.activateHighlighted(currentNoteIDs: Set(notes.map(\.id))) {
      activated.append($0)
    }
  )
  #expect(activated == [second.id])
  #expect(!controller.isPresented)

  controller.present()
  controller.setQuery("anything", in: notes)
  await settleWorkspaceSearch()
  controller.moveHighlight(.down)
  #expect(
    !controller.activateHighlighted(currentNoteIDs: Set([first.id, third.id])) {
      activated.append($0)
    }
  )
  #expect(activated == [second.id])
  #expect(controller.isPresented)
}

@Test @MainActor
func WorkspaceSearchPresentationActivatesChosenResultExactlyOnceAndRejectsDeletedIDs() async {
  let first = workspaceSearchTestNote("00000000-0000-0000-0000-000000000001", title: "First")
  let second = workspaceSearchTestNote("00000000-0000-0000-0000-000000000002", title: "Second")
  let third = workspaceSearchTestNote("00000000-0000-0000-0000-000000000003", title: "Third")
  let notes = [first, second, third]
  let controller = WorkspaceSearchController(searchOperation: { _, notes, _ in
    notes.map(workspaceSearchTestResult)
  })

  controller.present()
  controller.setQuery("anything", in: notes)
  await settleWorkspaceSearch()

  var activated: [UUID] = []
  #expect(
    controller.activateResult(
      second.id,
      currentNoteIDs: Set(notes.map(\.id)),
      activate: { activated.append($0) }
    )
  )
  #expect(activated == [second.id])
  #expect(!controller.isPresented)
  #expect(
    !controller.activateResult(
      second.id,
      currentNoteIDs: Set(notes.map(\.id)),
      activate: { activated.append($0) }
    )
  )
  #expect(activated == [second.id])

  controller.present()
  controller.setQuery("anything", in: notes)
  await settleWorkspaceSearch()
  #expect(
    !controller.activateResult(
      second.id,
      currentNoteIDs: Set([first.id, third.id]),
      activate: { activated.append($0) }
    )
  )
  #expect(activated == [second.id])
  #expect(controller.isPresented)
}

private func workspaceSearchTestNote(_ id: String, title: String, body: String = "body") -> Note {
  Note(id: UUID(uuidString: id)!, title: title, body: body)
}

private func workspaceSearchTestResult(_ note: Note) -> WorkspaceSearchResult {
  WorkspaceSearchResult(
    noteID: note.id,
    displayTitle: note.displayTitle,
    snippet: note.body,
    match: WorkspaceSearchMatch(field: .title, location: 0, length: 1),
    score: 1
  )
}

private func highlightedSearchSubstrings(
  _ value: AttributedString,
  accent: Color
) -> [String] {
  value.runs.compactMap { run in
    guard run.foregroundColor == accent else { return nil }
    return String(value[run.range].characters)
  }
}

private func underlinedSearchSubstrings(_ value: AttributedString) -> [String] {
  value.runs.compactMap { run in
    guard run.underlineStyle == .single else { return nil }
    return String(value[run.range].characters)
  }
}

@MainActor
private func settleWorkspaceSearch() async {
  for _ in 0..<20 {
    await Task.yield()
  }
}
