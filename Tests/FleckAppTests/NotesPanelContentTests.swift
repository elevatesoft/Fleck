import AppKit
import FleckCore
import Foundation
import SwiftUI
import Testing

@testable import FleckApp

private func panelFolder(_ name: String) throws -> Folder {
  try Folder(name: name)
}

@Test @MainActor
func notesPanelSearchCategoriesFilterRecentFoldersAndActions() throws {
  let folder = try panelFolder("Projects")
  let notes = (0..<5).map { index in
    Note(
      title: "Note \(index)", modifiedAt: Date(timeIntervalSince1970: Double(index)),
      folderID: index == 4 ? folder.id : nil
    )
  }
  func content(_ category: String) -> NotesPanelContent {
    WorkspaceSearchPanelModel.content(
      query: "", category: category, notes: notes, results: [], isUpdating: false,
      folders: [folder], shortcuts: Shortcut.defaults
    )
  }

  let all = content(NotesPanelCategory.allID)
  #expect(all.categories.map(\.title) == ["All", "Notes", "Folders", "Actions"])
  #expect(all.sections.map(\.title) == ["Recent", "Actions"])
  #expect(all.sections[0].rows.map(\.title) == ["Note 4", "Note 3", "Note 2"])
  #expect(all.sections[0].rows[0].trailing == .text("Projects"))
  #expect(all.sections[1].rows.map(\.title) == ["New note", "New folder", "Open Settings"])
  #expect(content("notes").sections.map(\.title) == ["Recent"])
  #expect(content("folders").sections.map(\.title) == ["Folders"])
  #expect(content("folders").sections[0].rows.map(\.title) == ["Projects"])
  #expect(content("actions").sections.map(\.title) == ["Actions"])
}

@Test @MainActor
func notesPanelSearchShowsOnlyEnabledNewNoteShortcutFromSettings() {
  func newNoteTrailing(_ shortcuts: [Shortcut]) -> NotesPanelRow.Trailing? {
    WorkspaceSearchPanelModel.content(
      query: "", category: NotesPanelCategory.allID, notes: [], results: [], isUpdating: false,
      folders: [], shortcuts: shortcuts
    ).sections.flatMap(\.rows).first { $0.title == "New note" }?.trailing
  }
  let enabled = Shortcut(action: .newNote, key: "n", modifiers: ["command"])
  #expect(newNoteTrailing([enabled]) == .key(ShortcutEventNormalizer.displayLabel(for: enabled)))
  #expect(
    newNoteTrailing([Shortcut(action: .newNote, key: nil, modifiers: [])])
      == NotesPanelRow.Trailing.none
  )
}

@Test @MainActor
func notesPanelSearchOffersANewNoteFromAQueryAndMatchingFolders() throws {
  let folder = try panelFolder("Webhooks")
  let content = WorkspaceSearchPanelModel.content(
    query: "  webhook ", category: NotesPanelCategory.allID, notes: [], results: [],
    isUpdating: false, folders: [folder], shortcuts: Shortcut.defaults
  )

  #expect(content.noResults == nil)
  #expect(content.sections.map(\.title) == ["Folders", "Actions"])
  let create = try #require(content.sections.last?.rows.last)
  #expect(create.title == "New note called “webhook”")
  #expect(
    WorkspaceSearchPanelModel.command(for: create.id, query: "  webhook ")
      == .newNote(title: "webhook")
  )
  let folderRow = try #require(content.sections.first?.rows.first)
  #expect(WorkspaceSearchPanelModel.command(for: folderRow.id, query: "webhook") == .openFolder(folder.id))
}

@Test @MainActor
func notesPanelSearchNoResultsKeepsTheCreateRow() {
  let content = WorkspaceSearchPanelModel.content(
    query: "zzz", category: NotesPanelCategory.allID, notes: [], results: [], isUpdating: false,
    folders: [], shortcuts: Shortcut.defaults
  )

  #expect(content.noResults?.title == "No notes match “zzz”")
  #expect(content.sections.map(\.title) == [nil])
  #expect(content.sections.flatMap(\.rows).map(\.title) == ["New note called “zzz”"])
  #expect(content.footerLeading.isEmpty)
}

@Test @MainActor
func notesPanelKeyboardSelectionAndCategoriesStayInBounds() {
  let controller = WorkspaceSearchController()
  controller.present(kind: .search)
  let rows = ["a", "b", "c"]

  #expect(controller.selection(in: rows) == "a")
  controller.moveHighlight(.up, in: rows)
  #expect(controller.selection(in: rows) == "a")
  controller.moveHighlight(.down, in: rows)
  controller.moveHighlight(.down, in: rows)
  controller.moveHighlight(.down, in: rows)
  #expect(controller.selection(in: rows) == "c")
  #expect(controller.selection(in: ["a"]) == "a")

  let categories = ["all", "notes", "folders"]
  controller.moveCategory(by: -1, in: categories)
  #expect(controller.category == "all")
  controller.moveCategory(by: 1, in: categories)
  #expect(controller.category == "notes")
  #expect(controller.highlightedRowID == nil)
  controller.moveCategory(by: 5, in: categories)
  #expect(controller.category == "folders")
}

@Test @MainActor
func notesPanelOpensOneKindAtATimeAndResetsItsState() {
  let controller = WorkspaceSearchController()
  controller.present(kind: .search)
  controller.query = "draft"
  controller.selectCategory("notes")
  let first = controller.presentationID

  controller.present(kind: .trash)

  #expect(controller.isPresented)
  #expect(controller.kind == .trash)
  #expect(controller.presentationID != first)
  #expect(controller.query.isEmpty)
  #expect(controller.category == NotesPanelCategory.allID)
  controller.dismiss(ifPresentationID: first)
  #expect(controller.isPresented)
}

@Test @MainActor
func notesPanelBacklinksFilterByTitleAndExcerptAndKeepLinkCounts() {
  let folderID = UUID()
  let target = UUID()
  let entries = [
    BacklinkSource(
      sourceNoteID: UUID(), sourceDisplayTitle: "Release plan", sourceFolderID: folderID,
      targetNoteID: target, excerpt: "See Retries before shipping", referenceCount: 2,
      sourceModifiedAt: Date()
    ),
    BacklinkSource(
      sourceNoteID: UUID(), sourceDisplayTitle: "Standup", sourceFolderID: nil,
      targetNoteID: target, excerpt: "Retries are flaky", referenceCount: 1,
      sourceModifiedAt: Date()
    ),
  ]
  func content(_ query: String) -> NotesPanelContent {
    BacklinksView.content(
      query: query, noteTitle: "Retries", entries: entries, foldersByID: [folderID: "Work"]
    )
  }

  #expect(content("").sections.first?.title == "Linked to Retries")
  #expect(content("").sections.first?.rows.map(\.trailing) == [.text("Work · 2 links"), .none])
  #expect(content("release").rowIDs == [entries[0].sourceNoteID.uuidString])
  #expect(content("flaky").rowIDs == [entries[1].sourceNoteID.uuidString])
  #expect(content("absent").noResults?.title == "No notes match “absent”")
}

@Test @MainActor
func notesPanelTrashGroupsByWeekWarnsInTheFinalThreeDaysAndSearchesBodies() {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(secondsFromGMT: 0)!
  calendar.firstWeekday = 2
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  let day: TimeInterval = 24 * 60 * 60
  let recent = TrashedNote(note: Note(title: "Fresh", body: "alpha"), deletedAt: now)
  let expiring = TrashedNote(
    note: Note(title: "Old", body: "bravo"), deletedAt: now.addingTimeInterval(-28 * day)
  )
  func content(_ query: String) -> NotesPanelContent {
    TrashView.content(
      trashed: [recent, expiring], query: query, error: nil, now: now, calendar: calendar
    )
  }

  #expect(TrashView.daysRemaining(for: expiring, now: now) == 2)
  #expect(content("").sections.map(\.title) == ["Deleted this week", "Deleted earlier"])
  let rows = content("").sections.flatMap(\.rows)
  #expect(rows.map(\.trailing) == [.text("30 days left"), .warning("2 days left")])
  #expect(rows.allSatisfy { $0.buttonTitle == "Restore" })
  #expect(content("bravo").rowIDs == [expiring.id.uuidString])
  #expect(content("zzz").noResults?.title == "No notes match “zzz”")
}

@Test @MainActor
func notesPanelTrashKeepsTheErrorTextAndShowsItsEmptyState() {
  let content = TrashView.content(
    trashed: [], query: "", error: "disk full", now: Date(),
    calendar: Calendar(identifier: .gregorian)
  )

  #expect(content.empty?.title == "Trash is empty")
  #expect(content.error?.message == "Could not update Trash: disk full")
  #expect(content.error?.identifier == "notes-trash-error")
}

private func panelActivityRecord(
  note: Note, agent: String, at date: Date, before: String = "", after: String = "after"
) -> AgentActivityRecord {
  let transaction = PreparedAgentTransaction(
    changeID: UUID(), noteID: note.id, noteTitle: note.title,
    actor: .integration(profileID: UUID(), displayName: agent), operationID: UUID(),
    createdAt: date, operation: before.isEmpty ? .appendText : .replaceLines,
    patch: AgentTextPatch(
      beforeText: before, afterText: after,
      range: NSRange(location: 0, length: before.utf16.count), prefixContext: "", suffixContext: ""
    ),
    previousRevision: 0, resultingRevision: 1, resultingBodySHA256: ""
  )
  return AgentActivityRecord(
    transaction: transaction,
    receipt: AgentWriteReceipt(
      changeID: transaction.changeID, noteID: note.id, previousRevision: 0, resultingRevision: 1
    )
  )
}

@Test @MainActor
func notesPanelActivityFiltersByAgentAndOpensOneChangeInPlace() throws {
  let note = Note(title: "Retries", body: "new line", revision: 1)
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  let records = [
    panelActivityRecord(
      note: note, agent: "Claude Code", at: now.addingTimeInterval(-120),
      before: "old line", after: "new line"
    ),
    panelActivityRecord(note: note, agent: "Codex", at: now.addingTimeInterval(-7_200)),
  ]
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(secondsFromGMT: 0)!
  func content(category: String, expandedID: String? = nil, readIDs: Set<UUID> = []) -> NotesPanelContent {
    ActivityPanelView.content(
      records: records, notes: [note], query: "", category: category, expandedID: expandedID,
      readIDs: readIDs, now: now, calendar: calendar, locale: Locale(identifier: "en_US")
    )
  }

  let all = content(category: NotesPanelCategory.allID)
  #expect(all.categories.map(\.title) == ["All", "Claude Code", "Codex"])
  #expect(all.footerLeading == "2 new")
  #expect(all.trailingAction == "Clear all")
  #expect(all.sections.flatMap(\.rows).allSatisfy { $0.change == nil })
  let codex = content(category: "agent:Codex")
  #expect(codex.rowIDs == [records[1].changeID.uuidString])

  let expandedID = records[0].changeID.uuidString
  let expanded = content(
    category: NotesPanelCategory.allID, expandedID: expandedID, readIDs: [records[0].changeID]
  )
  let row = try #require(expanded.sections.flatMap(\.rows).first { $0.id == expandedID })
  let change = try #require(row.change)
  #expect(row.detail == "Claude Code replaced a line")
  #expect(row.accessibilityValue == "Read")
  #expect(change.canOpen)
  #expect(change.lines?.isEmpty == false)
  #expect(change.canUndo == (change.undoUnavailable == nil))
  #expect(expanded.footerLeading == "1 new")

  let collapsedHints = ActivityPanelView.hints(for: all, selectedID: expandedID, expandedID: nil)
  #expect(collapsedHints.map(\.label) == ["Move", "Show change", "Open"])
  let openHints = ActivityPanelView.hints(for: expanded, selectedID: expandedID, expandedID: expandedID)
  #expect(openHints.first?.label == "Hide change")
  #expect(openHints.contains { $0.label == "Undo" } == change.canUndo)
}

@Test @MainActor
func notesPanelActivityExplainsWhyUndoIsUnavailable() throws {
  let note = Note(title: "Retries")
  let record = panelActivityRecord(note: note, agent: "Codex", at: Date())
  let content = ActivityPanelView.content(
    records: [record], notes: [], query: "", category: NotesPanelCategory.allID,
    expandedID: record.changeID.uuidString, readIDs: [], now: Date(),
    calendar: Calendar(identifier: .gregorian), locale: Locale(identifier: "en_US")
  )
  let change = try #require(content.sections.first?.rows.first?.change)

  #expect(!change.canOpen)
  #expect(!change.canUndo)
  #expect(change.undoUnavailable == "Undo unavailable · the note is no longer available")
}

@Test @MainActor
func notesPanelQueryFieldLeavesKeysToTheInputMethodWhileComposing() {
  var keys: [NotesPanelKey] = []
  let field = NotesPanelQueryField(
    text: .constant(""),
    field: .init(placeholder: "Search", label: "Search", hint: ""),
    textColor: .labelColor, placeholderColor: .placeholderTextColor, focusID: 1,
    onKey: {
      keys.append($0)
      return true
    }
  )
  let coordinator = field.makeCoordinator()
  let editor = NSTextView()
  let commands = [
    #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.moveDown(_:)),
    #selector(NSResponder.insertNewline(_:)),
  ]

  editor.setMarkedText(
    "にほ", selectedRange: NSRange(location: 2, length: 0),
    replacementRange: NSRange(location: NSNotFound, length: 0)
  )
  #expect(editor.hasMarkedText())
  for command in commands {
    #expect(!coordinator.control(NotesPanelTextField(), textView: editor, doCommandBy: command))
  }
  #expect(keys.isEmpty)

  editor.unmarkText()
  #expect(coordinator.control(
    NotesPanelTextField(), textView: editor,
    doCommandBy: #selector(NSResponder.cancelOperation(_:))
  ))
  #expect(keys == [.escape])
}

@Test @MainActor
func notesPanelActivityExpandsMarksReadAndUndoesFromTheKeyboard() async throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("NotesPanelUndo-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let note = Note(title: "Retries", body: "new line", revision: 1)
  let store = LocalStore(rootURL: root)
  try await store.save(
    workspace: Workspace(notes: [note], selectedNoteID: note.id), preferences: AppPreferences()
  )
  let activityStore = AgentActivityStore(rootURL: root)
  let transaction = PreparedAgentTransaction(
    changeID: UUID(), noteID: note.id, noteTitle: note.title,
    actor: .integration(profileID: UUID(), displayName: "Codex"), operationID: UUID(),
    createdAt: Date(), operation: .replaceLines,
    patch: AgentTextPatch(
      beforeText: "old line", afterText: "new line", range: NSRange(location: 0, length: 8),
      prefixContext: "", suffixContext: ""
    ),
    previousRevision: 0, resultingRevision: 1, resultingBodySHA256: ""
  )
  try activityStore.prepare(transaction)
  try activityStore.commit(
    changeID: transaction.changeID,
    receipt: AgentWriteReceipt(
      changeID: transaction.changeID, noteID: note.id, previousRevision: 0, resultingRevision: 1
    )
  )
  let state = AppState(store: store, agentActivityStore: activityStore)
  await state.waitUntilInitialLoad()
  await state.waitForAgentActivityRefresh()
  let runtime = DictationRuntime(appState: state, applicationSupportURL: root)
  let controller = WorkspaceSearchController()
  let host = NSHostingView(
    rootView: NotesPanel(dictationRuntime: runtime, sizing: .container, searchController: controller)
      .environmentObject(state)
      .fleckTheme(state)
  )
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 780, height: 560), styleMask: [.titled],
    backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  window.contentView = host
  window.makeKeyAndOrderFront(nil)
  defer {
    window.contentView = nil
    window.orderOut(nil)
  }

  func wait(_ ready: () -> Bool) async throws {
    for _ in 0..<120 where !ready() {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(25))
    }
    try #require(ready())
  }
  func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags) throws -> NSEvent {
    try #require(NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: flags,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, characters: characters, charactersIgnoringModifiers: characters,
      isARepeat: false, keyCode: code
    ))
  }

  controller.present(for: note.id, kind: .activity)
  try await wait { (window.firstResponder as? NSTextView)?.isFieldEditor == true }
  let changeID = transaction.changeID.uuidString

  window.sendEvent(try key("\u{F703}", code: 124, flags: [.numericPad, .function]))
  try await wait { controller.expandedRowID == changeID }
  #expect(activityStore.inboxReadIDs() == [transaction.changeID])
  #expect(state.selectedNote?.body == "new line")
  for _ in 0..<10 {
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(25))
  }

  #expect(window.performKeyEquivalent(with: try key("z", code: 6, flags: [.command])))
  try await wait { state.selectedNote?.body == "old line" }

  window.sendEvent(try key("\u{F702}", code: 123, flags: [.numericPad, .function]))
  try await wait { controller.expandedRowID == nil }
  #expect(controller.isPresented)
  await runtime.shutdown()
}
