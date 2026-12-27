#if os(macOS)
  import FleckCore
  import SwiftUI

  struct BacklinksView: View {
    @ObservedObject var controller: WorkspaceSearchController
    let noteTitle: String
    let entries: [BacklinkSource]
    let foldersByID: [UUID: String]
    let presentationID: UInt64
    let onOpen: (UUID) -> Void
    let onDismiss: () -> Void

    static func accessibilityLabel(for entry: BacklinkSource, folderName: String?) -> String {
      [
        entry.sourceDisplayTitle,
        folderName,
        entry.excerpt,
        entry.referenceCount == 1
          ? "1 reference"
          : "\(entry.referenceCount) references",
      ]
      .compactMap { $0 }
      .joined(separator: ", ")
    }

    static func content(
      query: String,
      noteTitle: String,
      entries: [BacklinkSource],
      foldersByID: [UUID: String]
    ) -> NotesPanelContent {
      var content = NotesPanelContent(
        icon: .link,
        title: "Backlinks",
        field: .init(
          placeholder: "Search notes that link here",
          label: "Search backlinks",
          hint: "Search titles and excerpts"
        ),
        closeLabel: "Close backlinks"
      )
      guard !entries.isEmpty else {
        content.empty = .init(
          title: "Nothing links to \(noteTitle) yet",
          detail: "Type [[ in another note to link to this one."
        )
        return content
      }
      content.highlight = noteTitle
      content.highlightsTitles = false
      let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
      let rows = entries.filter {
        term.isEmpty || $0.sourceDisplayTitle.localizedStandardContains(term)
          || $0.excerpt.localizedStandardContains(term)
      }
      .map { entry in
        let folder = entry.sourceFolderID.flatMap { foldersByID[$0] }
        let detail = [folder, entry.referenceCount > 1 ? "\(entry.referenceCount) links" : nil]
          .compactMap { $0 }
          .joined(separator: " · ")
        return NotesPanelRow(
          id: entry.sourceNoteID.uuidString,
          layout: .result,
          title: entry.sourceDisplayTitle,
          snippet: entry.excerpt,
          trailing: detail.isEmpty ? .none : .text(detail),
          accessibilityLabel: accessibilityLabel(for: entry, folderName: folder)
        )
      }
      if rows.isEmpty {
        content.noResults = .init(title: "No notes match “\(term)”")
      } else {
        content.sections = [.init(title: "Linked to \(noteTitle)", rows: rows)]
        content.footerLeading = rows.count == 1 ? "1 note" : "\(rows.count) notes"
        content.hints = (rows.count > 1 ? [.move] : []) + [.activate("Open")]
      }
      return content
    }

    var body: some View {
      NotesSearchPanel(
        controller: controller,
        content: Self.content(
          query: controller.query,
          noteTitle: noteTitle,
          entries: entries,
          foldersByID: foldersByID
        ),
        presentationID: presentationID,
        onActivate: { rowID in
          guard let noteID = UUID(uuidString: rowID) else { return }
          controller.activateRow(onDismiss: onDismiss) {
            onOpen(noteID)
            return noteID
          }
        },
        onDismiss: onDismiss
      )
    }
  }
#endif
