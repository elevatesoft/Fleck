#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  struct DictationHistoryPalette {
    let theme: FleckThemeSnapshot
    let paint: NotesSolidPaint?

    static func resolvedTheme(_ base: FleckThemeSnapshot, customColors: FleckCustomColors?) -> FleckThemeSnapshot {
      guard let customColors, !customColors.values(in: base.appearance).isEmpty else { return base }
      let paint = NotesSolidPaint.resolve(
        family: base.notesSolidTheme?.rawValue ?? base.colorTheme.rawValue, appearance: base.appearance
      )
      return FleckCustomPalette.applying(customColors, to: paint?.apply(to: base) ?? base)
    }

    var canvas: Color { custom(.editorOpaque) ?? paint?.historyCanvas ?? NotesSolidPaint.color("#18191A") }
    var field: Color { custom(.raised) ?? paint?.toolbarField ?? NotesSolidPaint.color("#2B2D30") }
    var outline: Color {
      if let border = custom(.border) { return border }
      if theme.increasedContrast { return theme.color(.border) }
      return paint?.outline ?? NotesSolidPaint.color("#3B3E42")
    }
    var ink: Color {
      readable(.textPrimary, fallback: paint?.primaryInk ?? NotesSolidPaint.color("#F2F2F0"), on: canvas,
        surfaceRole: .editorOpaque)
    }
    var secondary: Color {
      readable(.textSecondary, fallback: paint?.secondaryInk ?? NotesSolidPaint.color("#BCC0C3"), on: canvas,
        surfaceRole: .editorOpaque)
    }
    var quiet: Color {
      if custom(.caption) != nil { return readable(.caption, fallback: secondary, on: canvas, surfaceRole: .editorOpaque) }
      if custom(.textSecondary) != nil { return secondary }
      return secondary.opacity(theme.appearance == .dark ? 0.74 : 0.88)
    }
    var fieldInk: Color { readable(.textPrimary, fallback: ink, on: field, surfaceRole: .raised) }
    var fieldSecondary: Color { readable(.textSecondary, fallback: secondary, on: field, surfaceRole: .raised) }
    var scrim: Color { .black.opacity(theme.appearance == .dark ? 0.60 : 0.25) }
    var dialogTheme: FleckThemeSnapshot {
      theme.customColorRoles.isEmpty ? (paint?.applyToSettings(theme) ?? theme) : theme
    }

    private func custom(_ role: FleckThemeColor) -> Color? {
      theme.customColorRoles.contains(role) ? theme.color(role) : nil
    }

    private func readable(
      _ role: FleckThemeColor, fallback: Color, on surface: Color, surfaceRole: FleckThemeColor
    ) -> Color {
      guard !theme.customColorRoles.isDisjoint(with: [role, surfaceRole]) else { return fallback }
      return Color(nsColor: FleckColorContrast.accessibleForeground(
        NSColor(custom(role) ?? fallback), against: NSColor(surface),
        minimumContrast: theme.increasedContrast ? 7 : 4.5
      ))
    }
  }

  struct DictationHistoryView: View {
    private static let headerHeight: CGFloat = 52

    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var environmentCalendar
    @Environment(\.timeZone) private var timeZone
    @StateObject private var model: DictationHistoryViewModel
    @ObservedObject private var history: DictationHistoryController
    @FocusState private var focus: HeaderAction?

    private let notesChrome: NotesSolidChrome?
    private let liveNoteIDs: Set<UUID>?
    private let inboxChooser: DictationCapsuleChooser?
    private let onChooseInboxDestination: ((DictationCapsuleChooser, UUID?) -> Void)?
    private let isHostedInNotes: Bool
    private let onDone: (() -> Void)?
    private let onOpenDestination: (UUID) -> Void

    private enum HeaderAction: UInt64 { case close, clear, cancel, confirm, dismissError }
    private enum SectionID: Hashable { case recordings, day(Date) }

    private struct DaySection: Identifiable {
      let id: SectionID
      var records: [DictationHistoryRecord]
    }

    init(
      history: DictationHistoryController,
      notesChrome: NotesSolidChrome? = nil,
      liveNoteIDs: Set<UUID>? = nil,
      inboxChooser: DictationCapsuleChooser? = nil,
      onChooseInboxDestination: ((DictationCapsuleChooser, UUID?) -> Void)? = nil,
      isHostedInNotes: Bool = false,
      onDone: (() -> Void)? = nil,
      onOpenDestination: @escaping (UUID) -> Void
    ) {
      _model = StateObject(wrappedValue: DictationHistoryViewModel(controller: history))
      _history = ObservedObject(wrappedValue: history)
      self.notesChrome = notesChrome
      self.liveNoteIDs = liveNoteIDs
      self.inboxChooser = inboxChooser
      self.onChooseInboxDestination = onChooseInboxDestination
      self.isHostedInNotes = isHostedInNotes
      self.onDone = onDone
      self.onOpenDestination = onOpenDestination
    }

    private var palette: DictationHistoryPalette {
      DictationHistoryPalette(
        theme: theme,
        paint: notesChrome?.paint ?? NotesSolidPaint.resolve(
          family: theme.notesSolidTheme?.rawValue ?? theme.colorTheme.rawValue,
          appearance: theme.appearance
        )
      )
    }

    private var calendar: Calendar {
      var value = environmentCalendar
      value.timeZone = timeZone
      return value
    }

    private var showsClear: Bool { model.pendingConfirmation == .clear }
    private var showsInlineDelete: Bool {
      guard isHostedInNotes, case .delete = model.pendingConfirmation else { return false }
      return true
    }
    private var showsInlineError: Bool {
      isHostedInNotes && model.pendingConfirmation == nil && history.errorMessage != nil
    }
    private var showsInlineDialog: Bool { showsClear || showsInlineDelete || showsInlineError }
    private var dialogFocus: HeaderAction? {
      if showsClear || showsInlineDelete { return .cancel }
      if showsInlineError { return .dismissError }
      return nil
    }

    var body: some View {
      let palette = palette
      let calendar = calendar
      let pendingIDs = Set(history.pendingRecords.map(\.id))
      let sections = sections(calendar: calendar, pendingIDs: pendingIDs)
      let isEmpty = sections.isEmpty

      VStack(spacing: 0) {
        header(palette, canClear: !isEmpty)
        if isEmpty {
          emptyPage(palette)
        } else {
          page(sections, calendar: calendar, pendingIDs: pendingIDs, palette: palette)
        }
      }
      .disabled(showsInlineDialog)
      .accessibilityHidden(showsInlineDialog)
      .background(palette.canvas)
      .overlay {
        if isHostedInNotes {
          RoundedRectangle(cornerRadius: 14)
            .strokeBorder(palette.outline)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
      .overlay {
        if showsInlineDialog {
          ZStack {
            palette.scrim
              .padding(.top, Self.headerHeight)
              .accessibilityHidden(true)
            if showsClear {
              clearDialog(palette)
            } else {
              notesDialog(palette)
            }
          }
          .accessibilityElement(children: .contain)
          .accessibilityAddTraits(.isModal)
        }
      }
      .background {
        if isHostedInNotes {
          NotesPanelFocusHolder(
            focusID: dialogFocus?.rawValue ?? 0,
            onEscape: handleEscape,
            onFocus: { focus = dialogFocus }
          )
          .frame(width: 0, height: 0)
        }
      }
      .onChange(of: showsClear) { _, shown in
        guard !isHostedInNotes else { return }
        focus = shown ? .cancel : isEmpty ? nil : .clear
      }
      .confirmationDialog(
        "Delete this history item?",
        isPresented: Binding(
          get: {
            guard !isHostedInNotes, case .delete = model.pendingConfirmation else { return false }
            return true
          },
          set: { if !$0, !isHostedInNotes, case .delete = model.pendingConfirmation { model.cancelConfirmation() } }
        )
      ) {
        Button("Delete", role: .destructive, action: confirmRemoval)
        Button("Cancel", role: .cancel, action: model.cancelConfirmation)
      } message: {
        Text(Self.deleteMessage)
      }
      .alert(
        "Dictation History",
        isPresented: Binding(
          get: { !isHostedInNotes && history.errorMessage != nil },
          set: { if !$0 && !isHostedInNotes { history.errorMessage = nil } }
        )
      ) {
        Button("OK", action: dismissError)
      } message: {
        Text(history.errorMessage ?? "")
      }
      .task { await history.load() }
    }

    private func header(_ palette: DictationHistoryPalette, canClear: Bool) -> some View {
      HStack(spacing: 0) {
        if let onDone, isHostedInNotes {
          Button(action: onDone) {
            Text("Close")
              .padding(.horizontal, 8)
              .frame(height: 28)
              .contentShape(Rectangle())
          }
          .font(.system(size: 12.5, weight: .medium))
          .buttonStyle(.plain)
          .foregroundStyle(palette.secondary)
          .focusable()
          .focused($focus, equals: .close)
          .fleckNeutralControlOutline(isFocused: focus == .close, cornerRadius: 6)
          .keyboardShortcut(showsInlineDialog ? nil : .defaultAction)
          .accessibilityIdentifier("fleck-history-close")
          .frame(width: 72, alignment: .leading)
        } else {
          Color.clear.frame(width: 72, height: 1).accessibilityHidden(true)
        }

        Text("Dictation History")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(palette.ink)
          .lineLimit(1)
          .accessibilityAddTraits(.isHeader)
          .accessibilityIdentifier("fleck-history-title")
        Spacer(minLength: 8)
        if canClear {
          Button(action: model.requestClear) {
            Text("Clear…")
              .frame(height: 28)
              .contentShape(Rectangle())
          }
          .font(.system(size: 12.5, weight: .medium))
          .buttonStyle(.plain)
          .foregroundStyle(palette.secondary)
          .focused($focus, equals: .clear)
          .fleckNeutralControlOutline(isFocused: focus == .clear, cornerRadius: 6)
          .accessibilityLabel("Clear History…")
        }
      }
      .padding(.horizontal, 28)
      .frame(height: Self.headerHeight)
    }

    private func emptyPage(_ palette: DictationHistoryPalette) -> some View {
      VStack(spacing: 8) {
        Image(systemName: "mic")
          .font(.system(size: 19))
          .foregroundStyle(palette.quiet)
          .accessibilityHidden(true)
        Text("No dictations yet")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(palette.ink)
          .padding(.top, 8)
        Text("What you say shows up here and stays for 30 days.")
          .font(.system(size: 13))
          .foregroundStyle(palette.secondary)
          .multilineTextAlignment(.center)
      }
      .padding(.horizontal, 20)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sections(calendar: Calendar, pendingIDs: Set<UUID>) -> [DaySection] {
      var recordings: [DictationHistoryRecord] = []
      var days: [DaySection] = []
      let temporaryID = history.temporaryRecoveryRecord?.id
      for record in history.visibleRecords {
        if pendingIDs.contains(record.id) || record.id == temporaryID {
          recordings.append(record)
        } else {
          let day = SectionID.day(calendar.startOfDay(for: record.completedAt))
          if days.last?.id == day {
            days[days.count - 1].records.append(record)
          } else {
            days.append(DaySection(id: day, records: [record]))
          }
        }
      }
      return recordings.isEmpty ? days : [DaySection(id: .recordings, records: recordings)] + days
    }

    private func page(
      _ sections: [DaySection], calendar: Calendar,
      pendingIDs: Set<UUID>, palette: DictationHistoryPalette
    ) -> some View {
      let date = Date.FormatStyle(
        date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: timeZone
      )
      let time = Date.FormatStyle(
        date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: timeZone
      )
      return ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(sections) { section in
            Text(sectionTitle(section.id, calendar: calendar, format: date))
              .font(.system(size: 17, weight: .semibold))
              .foregroundStyle(palette.ink)
              .accessibilityAddTraits(.isHeader)
              .padding(.leading, 84)
              .padding(.top, section.id == sections.first?.id ? 14 : 26)
              .padding(.bottom, 8)

            ForEach(section.records) { record in
              let export: (() -> Void)? = section.id == .recordings
                ? { history.exportRecording(record.id) } : nil
              let timestamp = section.id == .recordings && !calendar.isDateInToday(record.completedAt)
                ? sectionTitle(.day(record.completedAt), calendar: calendar, format: date)
                : record.completedAt.formatted(time)
              DictationHistoryRow(
                record: record, timestamp: timestamp, palette: palette, liveNoteIDs: liveNoteIDs,
                onOpenDestination: onOpenDestination, onExportRecording: export,
                isPendingRecording: pendingIDs.contains(record.id),
                pendingExportReason: history.pendingExportReasons[record.id],
                onDelete: { model.requestDelete(record.id) },
                inboxChooser: DictationHistoryInboxReview.chooser(inboxChooser, for: record),
                onChooseInboxDestination: onChooseInboxDestination
              )
            }
          }
        }
        .frame(maxWidth: 648, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
      }
    }

    private func sectionTitle(_ id: SectionID, calendar: Calendar, format: Date.FormatStyle) -> String {
      switch id {
      case .recordings: "Not transcribed yet"
      case .day(let date):
        if calendar.isDateInToday(date) { "Today" }
        else if calendar.isDateInYesterday(date) { "Yesterday" }
        else { date.formatted(format) }
      }
    }

    private static let deleteMessage =
      "This removes the local History item and any recording it contains. This cannot be undone."

    private func clearDialog(_ palette: DictationHistoryPalette) -> some View {
      let dialogTheme = palette.dialogTheme
      let shape = RoundedRectangle(cornerRadius: 12)
      let cancel = compactDialogButton(NotesConfirmationStyle.neutral(dialogTheme), width: 70)
      let clear = compactDialogButton(NotesConfirmationStyle.destructive(dialogTheme), width: 108)
      return VStack(alignment: .leading, spacing: 8) {
        Text("Clear all dictation history?")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(palette.fieldInk)
          .accessibilityAddTraits(.isHeader)
        Text("This deletes every dictation here and any recordings that haven't been transcribed. Your notes don't change. You can't undo this.")
          .font(.system(size: 13))
          .lineSpacing(3)
          .foregroundStyle(palette.fieldSecondary)
          .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
          Spacer(minLength: 0)
          Button("Cancel", role: .cancel, action: model.cancelConfirmation)
            .buttonStyle(cancel)
            .focusable()
            .focused($focus, equals: .cancel)
            .fleckNeutralControlOutline(isFocused: focus == .cancel, cornerRadius: 6)
            .keyboardShortcut(isHostedInNotes ? nil : .cancelAction)
          Button("Clear History", role: .destructive, action: confirmRemoval)
            .buttonStyle(clear)
            .focused($focus, equals: .confirm)
            .fleckNeutralControlOutline(isFocused: focus == .confirm, cornerRadius: 6)
        }
        .padding(.top, 12)
      }
      .padding(22)
      .frame(maxWidth: 372)
      .background(palette.field, in: shape)
      .overlay { shape.strokeBorder(palette.outline).allowsHitTesting(false) }
      .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
      .padding(.horizontal, 16)
    }

    private func compactDialogButton(_ style: NotesSolidActionStyle, width: CGFloat) -> NotesSolidActionStyle {
      NotesSolidActionStyle(
        width: width, height: 30, ink: style.ink, surface: style.surface,
        outline: style.outline, fontSize: 12.5
      )
    }

    private func notesDialog(_ palette: DictationHistoryPalette) -> some View {
      let dialogTheme = palette.dialogTheme
      return NotesConfirmationCard(
        theme: dialogTheme,
        title: showsInlineDelete ? "Delete this history item?" : "Dictation History",
        message: showsInlineDelete ? Self.deleteMessage : history.errorMessage ?? "",
        scrollsMessage: !showsInlineDelete
      ) {
        if showsInlineDelete {
          Button("Cancel", role: .cancel, action: model.cancelConfirmation)
            .buttonStyle(NotesConfirmationStyle.neutral(dialogTheme))
            .focusable()
            .focused($focus, equals: .cancel)
            .fleckNeutralControlOutline(isFocused: focus == .cancel, cornerRadius: 6)
          Button("Delete", role: .destructive, action: confirmRemoval)
            .buttonStyle(NotesConfirmationStyle.destructive(dialogTheme))
            .focused($focus, equals: .confirm)
            .fleckNeutralControlOutline(isFocused: focus == .confirm, cornerRadius: 6)
        } else {
          Button("OK", action: dismissError)
            .buttonStyle(NotesConfirmationStyle.neutral(dialogTheme))
            .focusable()
            .focused($focus, equals: .dismissError)
            .fleckNeutralControlOutline(isFocused: focus == .dismissError, cornerRadius: 6)
        }
      }
    }

    private func confirmRemoval() {
      Task { await model.confirmRemoval() }
    }

    private func dismissError() { history.errorMessage = nil }

    private func handleEscape() {
      if showsClear || showsInlineDelete { model.cancelConfirmation() }
      else if showsInlineError { dismissError() }
      else { onDone?() }
    }
  }
#endif
