#if os(macOS)
  import FleckCore
  import SwiftUI

  struct TrashView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.calendar) private var calendar
    @ObservedObject var controller: WorkspaceSearchController
    let presentationID: UInt64
    let onDone: () -> Void
    var now: () -> Date = { Date() }

    static func daysRemaining(for trashedNote: TrashedNote, now: Date) -> Int {
      let expiry = trashedNote.deletedAt.addingTimeInterval(30 * 24 * 60 * 60)
      return max(0, Int(ceil(expiry.timeIntervalSince(now) / (24 * 60 * 60))))
    }

    static func content(
      trashed: [TrashedNote],
      query: String,
      error: String?,
      now: Date,
      calendar: Calendar
    ) -> NotesPanelContent {
      var content = NotesPanelContent(
        icon: .trash,
        title: "Trash",
        field: .init(placeholder: "Search Trash", label: "Search Trash", hint: "Search deleted notes"),
        closeLabel: "Close Trash"
      )
      content.error = error.map { ("Could not update Trash: \($0)", "notes-trash-error") }
      guard !trashed.isEmpty else {
        content.empty = .init(title: "Trash is empty", detail: "Deleted notes stay here for 30 days.")
        return content
      }
      let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
      content.highlight = term
      let week = calendar.dateInterval(of: .weekOfYear, for: now)
      var thisWeek: [NotesPanelRow] = []
      var earlier: [NotesPanelRow] = []
      for entry in trashed {
        let title = entry.note.displayTitle
        guard term.isEmpty || title.localizedStandardContains(term)
          || entry.note.body.localizedStandardContains(term)
        else { continue }
        let preview = NotePreview.text(of: entry.note.body, title: title)
        let days = daysRemaining(for: entry, now: now)
        let remaining = days == 1 ? "1 day left" : "\(days) days left"
        let row = NotesPanelRow(
          id: entry.id.uuidString,
          layout: .result,
          title: title,
          snippet: preview,
          trailing: days <= 3 ? .warning(remaining) : .text(remaining),
          buttonTitle: "Restore",
          accessibilityLabel: [title, preview, remaining].filter { !$0.isEmpty }.joined(separator: ", ")
        )
        if let week, week.start <= entry.deletedAt, entry.deletedAt < week.end {
          thisWeek.append(row)
        } else {
          earlier.append(row)
        }
      }
      content.sections = [
        NotesPanelSection(title: "Deleted this week", rows: thisWeek),
        NotesPanelSection(title: "Deleted earlier", rows: earlier),
      ].filter { !$0.rows.isEmpty }
      if content.sections.isEmpty {
        content.noResults = .init(title: "No notes match “\(term)”")
      }
      content.footerLeading = "Notes are deleted for good after 30 days"
      let count = content.rowIDs.count
      if count > 0 {
        content.hints = (count > 1 ? [.move] : []) + [.activate("Restore")]
      }
      return content
    }

    private var currentContent: NotesPanelContent {
      var content = Self.content(
        trashed: appState.trashedNotes,
        query: controller.query,
        error: appState.trashUpdateError,
        now: now(),
        calendar: calendar
      )
      for section in content.sections.indices {
        for index in content.sections[section].rows.indices {
          let id = content.sections[section].rows[index].id
          content.sections[section].rows[index].menu = [.init(title: "Restore") { restore(id) }]
        }
      }
      return content
    }

    var body: some View {
      let content = currentContent
      let selectedID = controller.selection(in: content.rowIDs)
      NotesSearchPanel(
        controller: controller,
        content: content,
        presentationID: presentationID,
        onKey: { key in
          guard case .activate(let isInitialPress) = key else { return false }
          if isInitialPress, let selectedID { restore(selectedID) }
          return true
        },
        onActivate: { controller.highlight(row: $0) },
        onRowButton: restore,
        onDismiss: onDone
      )
      .task {
        await appState.refreshTrash()
      }
    }

    private func restore(_ rowID: String) {
      let rows = currentContent.rowIDs
      guard let entry = appState.trashedNotes.first(where: { $0.id.uuidString == rowID }),
        appState.restore(entry, selectsRestoredNote: false) != nil
      else { return }
      guard let index = rows.firstIndex(of: rowID) else { return }
      let remaining = rows.filter { $0 != rowID }
      if !remaining.isEmpty {
        controller.highlight(row: remaining[min(index, remaining.count - 1)])
      }
    }
  }
#endif
