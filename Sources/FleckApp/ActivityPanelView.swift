#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  struct ActivityPanelView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.fleckThemeSnapshot) private var theme
    @ObservedObject var controller: WorkspaceSearchController
    let presentationID: UInt64
    let onOpenNote: (UUID) -> Bool
    let onDismiss: () -> Void
    var now: () -> Date = { Date() }
    @State private var readIDs: Set<UUID> = []
    @State private var showsClearConfirmation = false
    @State private var focusRequest: UInt64 = 0
    @FocusState private var confirmationFocus: ConfirmationAction?

    private enum ConfirmationAction { case cancel, clear }

    static func phrase(for record: AgentActivityRecord) -> String {
      switch record.operation {
      case .appendText, .insertText: return "added text"
      case .addTask: return "added a task"
      case .renameTask: return "renamed a task"
      case .removeTask: return "removed a task"
      case .undoChange: return "undid a change"
      case .replaceLines:
        let count = changedLines(record)?.count(where: { $0.kind == .removed }) ?? 0
        if count == 1 { return "replaced a line" }
        return count > 1 ? "replaced \(count) lines" : "edited"
      case .setTaskState:
        if let changed = changedLines(record)?.first(where: { $0.kind == .added }),
          let task = AgentNoteMutationEngine.tasks(in: changed.text).first
        {
          return task.completed ? "checked off a task" : "unchecked a task"
        }
        return "updated a task"
      }
    }

    private static func changedLines(_ record: AgentActivityRecord) -> [AgentActivityDiffLine]? {
      AgentActivityLineDiff.lines(before: record.patch.beforeText, after: record.patch.afterText)
    }

    static func time(
      for date: Date, now: Date, calendar: Calendar, locale: Locale
    ) -> String {
      guard calendar.isDate(date, inSameDayAs: now) else {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.locale = locale
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style).replacingOccurrences(of: "\u{202F}", with: " ")
      }
      let seconds = max(0, now.timeIntervalSince(date))
      if seconds < 60 { return "now" }
      return seconds < 3_600 ? "\(Int(seconds / 60))m" : "\(Int(seconds / 3_600))h"
    }

    private static func dayTitle(
      for date: Date, now: Date, calendar: Calendar, locale: Locale
    ) -> String {
      if calendar.isDate(date, inSameDayAs: now) { return "Today" }
      if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
        calendar.isDate(date, inSameDayAs: yesterday)
      {
        return "Yesterday"
      }
      var style = Date.FormatStyle.dateTime.month().day().year()
      style.locale = locale
      style.calendar = calendar
      style.timeZone = calendar.timeZone
      return date.formatted(style).replacingOccurrences(of: "\u{202F}", with: " ")
    }

    static func content(
      records: [AgentActivityRecord],
      notes: [Note],
      query: String,
      category: String,
      expandedID: String?,
      readIDs: Set<UUID>,
      now: Date,
      calendar: Calendar,
      locale: Locale
    ) -> NotesPanelContent {
      var content = NotesPanelContent(
        icon: .bell,
        title: "Activity",
        field: .init(
          placeholder: "Search activity",
          label: "Search activity",
          hint: "Search by note, app or action"
        ),
        closeLabel: "Close activity"
      )
      content.identifier = "notes-activity-inbox"
      guard !records.isEmpty else {
        content.empty = .init(
          title: "No changes from AI apps",
          detail: "When a connected app edits a note, you can review and undo it here."
        )
        return content
      }
      let agents = Set(records.map { AgentActivityRowPresentation.actorName($0.actor) })
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
      content.categories = [.all] + agents.map { NotesPanelCategory(id: "agent:" + $0, title: $0) }
      content.trailingAction = "Clear all"

      let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
      let notesByID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
      var unread = 0
      for record in records {
        let agent = AgentActivityRowPresentation.actorName(record.actor)
        guard !agents.contains(where: { "agent:" + $0 == category }) || category == "agent:" + agent
        else { continue }
        let phrase = phrase(for: record)
        guard term.isEmpty || record.noteTitle.localizedStandardContains(term)
          || "\(agent) \(phrase)".localizedStandardContains(term)
        else { continue }
        let id = record.changeID.uuidString
        let isUnread = !readIDs.contains(record.changeID)
        if isUnread { unread += 1 }
        let time = time(for: record.createdAt, now: now, calendar: calendar, locale: locale)
        var row = NotesPanelRow(
          id: id,
          icon: .unread(isUnread),
          title: record.noteTitle,
          detail: "\(agent) \(phrase)",
          isUnread: isUnread,
          trailing: .text(time),
          accessibilityLabel: "\(record.noteTitle), \(agent) \(phrase), \(time)",
          accessibilityValue: isUnread ? "Unread" : "Read",
          accessibilityIdentifier: "notes-activity-inbox-row-\(id)"
        )
        if expandedID == id {
          let note = notesByID[record.noteID]
          let presentation = AgentActivityRowPresentation(
            record: record, activeNote: note, activeProfileIDs: []
          )
          row.change = .init(
            lines: presentation.diffLines,
            before: presentation.beforeText,
            after: presentation.afterText,
            canOpen: note != nil,
            canUndo: presentation.canUndo,
            undoUnavailable: presentation.canUndo ? nil
              : note == nil ? "Undo unavailable · the note is no longer available"
              : "Undo unavailable · the note changed again here"
          )
        }
        let title = dayTitle(for: record.createdAt, now: now, calendar: calendar, locale: locale)
        if content.sections.last?.title == title {
          content.sections[content.sections.count - 1].rows.append(row)
        } else {
          content.sections.append(.init(title: title, rows: [row]))
        }
      }
      if content.sections.isEmpty {
        content.noResults = .init(title: term.isEmpty ? "No changes" : "No changes match “\(term)”")
      }
      if unread > 0 { content.footerLeading = "\(unread) new" }
      return content
    }

    static func hints(
      for content: NotesPanelContent, selectedID: String?, expandedID: String?
    ) -> [NotesPanelHint] {
      guard let selectedID,
        let row = content.sections.lazy.flatMap(\.rows).first(where: { $0.id == selectedID })
      else { return [] }
      if selectedID == expandedID {
        var hints = [NotesPanelHint(keys: ["←"], label: "Hide change")]
        if row.change?.canUndo == true { hints.append(.init(keys: ["⌘Z"], label: "Undo")) }
        return hints + [.activate("Open")]
      }
      return (content.rowIDs.count > 1 ? [.move] : [])
        + [.init(keys: ["→"], label: "Show change"), .activate("Open")]
    }

    private var currentContent: NotesPanelContent {
      var content = Self.content(
        records: appState.agentActivity,
        notes: appState.workspace.notes,
        query: controller.query,
        category: controller.category,
        expandedID: controller.expandedRowID,
        readIDs: readIDs,
        now: now(),
        calendar: calendar,
        locale: locale
      )
      content.hints = Self.hints(
        for: content,
        selectedID: controller.selection(in: content.rowIDs),
        expandedID: controller.expandedRowID
      )
      for section in content.sections.indices {
        for index in content.sections[section].rows.indices {
          let id = content.sections[section].rows[index].id
          content.sections[section].rows[index].menu = [
            .init(title: "Copy Details") { copyDetails(id) }
          ]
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
        focusRequest: focusRequest,
        onKey: { handle($0, selectedID: selectedID, content: content) },
        onActivate: open,
        onClick: toggle,
        onRowButton: open,
        onUndo: undo,
        onTrailingAction: { showsClearConfirmation = true },
        onDismiss: {
          if showsClearConfirmation { cancelClear() } else { onDismiss() }
        }
      )
      .disabled(showsClearConfirmation)
      .accessibilityHidden(showsClearConfirmation)
      .overlay {
        if showsClearConfirmation { clearConfirmation }
      }
      .task {
        readIDs = appState.agentActivityStore.inboxReadIDs()
        appState.refreshAgentActivity()
      }
    }

    private var clearConfirmation: some View {
      let theme = NotesSolidPaint.resolve(
        family: self.theme.notesSolidTheme?.rawValue ?? self.theme.colorTheme.rawValue,
        appearance: self.theme.appearance
      )?.applyToSettings(self.theme) ?? self.theme
      return ZStack {
        Color.black.opacity(0.6)
          .contentShape(Rectangle())
          .accessibilityHidden(true)
        NotesConfirmationCard(
          theme: theme,
          title: "Clear Agent Activity?",
          message: "This clears the changes for every note and app, not only the ones shown. You can’t undo them from Activity afterwards. Your notes stay as they are.",
          fitsMessage: true
        ) {
          Button(role: .cancel, action: cancelClear) {
            Text("Cancel").font(.system(size: 13))
          }
          .buttonStyle(NotesConfirmationStyle.neutral(theme))
          .focused($confirmationFocus, equals: .cancel)
          .fleckNeutralControlOutline(isFocused: confirmationFocus == .cancel, cornerRadius: 6)
          .keyboardShortcut(.cancelAction)
          Button(role: .destructive, action: confirmClear) {
            Text("Clear Activity").font(.system(size: 13))
          }
          .buttonStyle(NotesConfirmationStyle.destructive(theme))
          .focused($confirmationFocus, equals: .clear)
          .fleckNeutralControlOutline(isFocused: confirmationFocus == .clear, cornerRadius: 6)
        }
        .padding(.horizontal, 16)
        .accessibilityAddTraits(.isModal)
      }
      .background(NotesPanelFocusHolder(focusID: presentationID).frame(width: 0, height: 0))
      .onExitCommand(perform: cancelClear)
    }

    private func cancelClear() {
      guard showsClearConfirmation else { return }
      showsClearConfirmation = false
      focusRequest &+= 1
    }

    private func confirmClear() {
      guard showsClearConfirmation else { return }
      showsClearConfirmation = false
      appState.clearAgentActivity()
      focusRequest &+= 1
    }

    private func handle(
      _ key: NotesPanelKey, selectedID: String?, content: NotesPanelContent
    ) -> Bool {
      if showsClearConfirmation {
        if key == .escape { cancelClear() }
        return true
      }
      switch key {
      case .right:
        guard let selectedID, controller.expandedRowID != selectedID else { return false }
        expand(selectedID)
        return true
      case .left:
        guard let selectedID, controller.expandedRowID == selectedID else { return false }
        controller.expandedRowID = nil
        return true
      case .undo:
        guard let expanded = controller.expandedRowID,
          content.sections.lazy.flatMap(\.rows)
            .contains(where: { $0.id == expanded && $0.change?.canUndo == true })
        else { return false }
        undo(expanded)
        return true
      case .activate(let isInitialPress):
        if isInitialPress, let selectedID { open(selectedID) }
        return true
      case .up, .down, .escape:
        return false
      }
    }

    private func record(_ rowID: String) -> AgentActivityRecord? {
      appState.agentActivity.first { $0.changeID.uuidString == rowID }
    }

    private func expand(_ rowID: String) {
      guard let record = record(rowID) else { return }
      controller.highlight(row: rowID)
      controller.expandedRowID = rowID
      markRead(record)
    }

    private func toggle(_ rowID: String) {
      if controller.expandedRowID == rowID {
        controller.expandedRowID = nil
      } else {
        expand(rowID)
      }
    }

    private func markRead(_ record: AgentActivityRecord) {
      guard appState.agentActivityStore.markInboxRecordRead(id: record.changeID) else { return }
      readIDs = appState.agentActivityStore.inboxReadIDs()
    }

    private func open(_ rowID: String) {
      guard let record = record(rowID),
        appState.workspace.notes.contains(where: { $0.id == record.noteID })
      else { return }
      markRead(record)
      controller.activateRow(onDismiss: onDismiss) {
        onOpenNote(record.noteID) ? record.noteID : nil
      }
    }

    private func undo(_ rowID: String) {
      guard let record = record(rowID) else { return }
      Task {
        await appState.undoAgentChange(record)
        focusRequest &+= 1
      }
    }

    private func copyDetails(_ rowID: String) {
      guard let record = record(rowID) else { return }
      let presentation = AgentActivityRowPresentation(
        record: record,
        activeNote: appState.workspace.notes.first { $0.id == record.noteID },
        activeProfileIDs: []
      )
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(presentation.copiedDetails, forType: .string)
    }
  }
#endif
