#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  @MainActor
  struct InlineNoteTableCard: View {
    let table: NoteMarkdownTable
    let width: CGFloat
    let theme: FleckThemeSnapshot
    let chrome: NotesSolidChrome
    let isEnabled: Bool
    let showsMarkdown: Bool
    let canCreateChart: Bool
    let makeChartTarget: () -> ((NoteTableChartSpec) -> Bool)?
    let onApply: (NoteMarkdownTable) -> Bool
    let onToggleMarkdown: () -> Void
    let onHeight: (CGFloat) -> Void
    @State private var draft: NoteMarkdownTable
    @State private var applied: NoteMarkdownTable
    @State private var failure: String?
    @State private var chartTarget: ((NoteTableChartSpec) -> Bool)?
    @State private var chartPreset: NoteTableChartSpec?

    init(
      table: NoteMarkdownTable, width: CGFloat, theme: FleckThemeSnapshot,
      chrome: NotesSolidChrome, isEnabled: Bool, showsMarkdown: Bool, canCreateChart: Bool,
      makeChartTarget: @escaping () -> ((NoteTableChartSpec) -> Bool)?,
      onApply: @escaping (NoteMarkdownTable) -> Bool,
      onToggleMarkdown: @escaping () -> Void,
      onHeight: @escaping (CGFloat) -> Void
    ) {
      self.table = table
      self.width = width
      self.theme = theme
      self.chrome = chrome
      self.isEnabled = isEnabled
      self.showsMarkdown = showsMarkdown
      self.canCreateChart = canCreateChart
      self.makeChartTarget = makeChartTarget
      self.onApply = onApply
      self.onToggleMarkdown = onToggleMarkdown
      self.onHeight = onHeight
      _draft = State(initialValue: table)
      _applied = State(initialValue: table)
    }

    private var style: InlineNoteTableStyle {
      InlineNoteTableStyle(theme: theme, chrome: chrome)
    }

    private var gridWidth: CGFloat { max(width - 2, 160) }

    private var isDirty: Bool { draft != applied }

    private var validationMessage: String? {
      if draft.headers.isEmpty { return "Add at least one column before applying." }
      if draft.alignments.count != draft.headers.count {
        return "The table's alignment data doesn't match its columns."
      }
      if let row = draft.rows.firstIndex(where: { $0.count != draft.headers.count }) {
        return "Row \(row + 1) doesn't have \(draft.headers.count) cells."
      }
      if !NoteDataPanel.canEdit(draft) {
        return "Structured editing supports up to \(NoteDataMetrics.maxRows) data rows "
          + "and \(NoteDataMetrics.maxColumns) columns."
      }
      if draft.markdown(lineEnding: "\n") == nil {
        return "This table can't be written as Markdown yet."
      }
      return nil
    }

    private var isStructurallyEditable: Bool {
      !draft.headers.isEmpty && draft.alignments.count == draft.headers.count
        && draft.rows.allSatisfy { $0.count == draft.headers.count }
        && NoteDataPanel.canEdit(draft)
    }

    private var canApply: Bool { isEnabled && isDirty && validationMessage == nil }

    private var footerNotice: (text: String, isError: Bool)? {
      if let failure { return (failure, true) }
      if isStructurallyEditable, let validationMessage { return (validationMessage, false) }
      return nil
    }

    var body: some View {
      let style = self.style
      let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
      VStack(spacing: 0) {
        header(style)
        if showsMarkdown {
          markdownControl(style)
        } else {
          grid(style)
          footer(style)
        }
      }
      .frame(width: width)
      .background(style.surface, in: shape)
      .clipShape(shape)
      .overlay { shape.strokeBorder(style.grid, lineWidth: 1).allowsHitTesting(false) }
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.colorScheme, theme.colorScheme)
      .disabled(!isEnabled)
      .fixedSize(horizontal: false, vertical: true)
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
      .onChange(of: table) { _, updated in
        let wasDirty = draft != applied
        applied = updated
        if !wasDirty { draft = updated }
      }
      .onChange(of: draft) { _, _ in
        if failure != nil { failure = nil }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Table")
    }

    private func header(_ style: InlineNoteTableStyle) -> some View {
      HStack(spacing: 8) {
        Label("Table", systemImage: "tablecells")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(style.ink)
          .lineLimit(1)
          .accessibilityAddTraits(.isHeader)
        Text("\(draft.rows.count) × \(draft.headers.count)")
          .font(.system(size: 10).monospacedDigit())
          .foregroundStyle(style.muted)
          .accessibilityLabel("\(draft.rows.count) rows, \(draft.headers.count) columns")
        Spacer(minLength: 8)
        if !showsMarkdown && canCreateChart {
          Button { openChart(column: nil) } label: {
            Label("Chart", systemImage: "chart.bar")
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(style.ink)
              .padding(.horizontal, 8)
              .frame(height: 24)
              .contentShape(RoundedRectangle(cornerRadius: 6))
              .fleckHoverFill(in: RoundedRectangle(cornerRadius: 6), isAllowed: isEnabled && !isDirty)
          }
          .buttonStyle(.plain)
          .disabled(!isEnabled || isDirty || table.headers.count < 2)
          .opacity(isEnabled && !isDirty && table.headers.count >= 2 ? 1 : 0.45)
          .help(isDirty ? "Apply or cancel your edits before charting." : "Chart this table")
          .accessibilityLabel("Create Chart…")
          .accessibilityHint("Previews a chart from the saved table values before inserting it.")
          .notesAnchoredPanel(
            isPresented: Binding(get: { chartTarget != nil }, set: { if !$0 { chartTarget = nil } }),
            chrome: chrome, theme: theme, nativeEdge: .bottom
          ) {
            if let chartTarget {
              NoteConfigurePanel(
                table: table, spec: nil, preset: chartPreset, width: max(300, min(680, width)),
                chrome: chrome, repairing: false,
                onChart: { chart in
                  guard chartTarget(chart) else { return false }
                  self.chartTarget = nil
                  return true
                },
                onClose: { self.chartTarget = nil }
              )
              .frame(width: max(300, min(680, width)))
            }
          }
        }
      }
      .padding(.horizontal, 9)
      .frame(height: 36)
      .background(style.band)
      .overlay(alignment: .bottom) {
        Rectangle().fill(style.grid).frame(height: 1)
      }
    }

    private func openChart(column: Int?) {
      guard !isDirty else {
        failure = "Apply or cancel your edits before charting this table."
        return
      }
      chartPreset = column.flatMap { column -> NoteTableChartSpec? in
        guard table.headers.indices.contains(column) else { return nil }
        let suggested = NoteTableChartSpec.suggested(for: table)
        let category = suggested.map(\.categoryHeader).flatMap { name -> String? in
          name == table.headers[column] ? nil : name
        } ?? table.headers.first { $0 != table.headers[column] }
        guard let category else { return nil }
        return NoteTableChartSpec(
          kind: suggested?.kind ?? .bar, title: "\(table.headers[column]) by \(category)",
          categoryHeader: category, valueHeader: table.headers[column])
      }
      chartTarget = makeChartTarget()
      if chartTarget == nil { failure = "The note changed. Try opening the chart editor again." }
    }

    @ViewBuilder
    private func grid(_ style: InlineNoteTableStyle) -> some View {
      if isStructurallyEditable {
        NoteDataGrid(
          table: $draft, editable: true, highlightedRow: nil, availableWidth: gridWidth,
          rowHeight: 29, headerHeight: 29, maxHeight: 260,
          separatorInk: style.grid, headerFill: style.headerRow, rowFill: style.surface,
          equalColumnWidths: true, horizontalInset: 8, editableFontSize: 12,
          showsStructureRails: true,
          onChartColumn: canCreateChart ? { openChart(column: $0) } : nil
        )
      } else {
        Text(validationMessage ?? "This table can't be edited here.")
          .font(.system(size: 11))
          .foregroundStyle(style.muted)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 9)
          .padding(.vertical, 10)
      }
    }

    private func footer(_ style: InlineNoteTableStyle) -> some View {
      VStack(spacing: 0) {
        if let notice = footerNotice {
          Text(notice.text)
            .font(.system(size: 11))
            .foregroundStyle(notice.isError ? theme.color(.error) : theme.color(.warning))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
        }
        HStack(spacing: 4) {
          inlineButton(
            "Edit Markdown",
            ink: isEnabled && !isDirty ? style.ink : style.muted,
            enabled: isEnabled && !isDirty
          ) {
            onToggleMarkdown()
          }
          .help("Shows the table's Markdown source. Apply or cancel changes first.")
          .accessibilityHint("Shows the table's Markdown source. Apply or cancel changes first.")
          Spacer(minLength: 8)
          if isDirty {
            inlineButton("Cancel", ink: style.muted, enabled: isEnabled) {
              draft = applied
              failure = nil
            }
            .accessibilityHint("Discards edited cells and restores the table.")
          }
          inlineButton(
            "Apply", ink: canApply ? style.ink : style.muted, enabled: canApply
          ) {
            apply()
          }
          .help(canApply ? "Applies the edited cells to this note." : "There are no changes to apply.")
          .accessibilityHint(
            canApply ? "Applies the edited cells to this note." : "There are no changes to apply."
          )
        }
        .padding(.horizontal, 9)
        .frame(height: 34)
      }
      .background(style.band)
    }

    private func markdownControl(_ style: InlineNoteTableStyle) -> some View {
      HStack(spacing: 8) {
        Spacer(minLength: 0)
        inlineButton("Show Grid", ink: style.ink, enabled: isEnabled) {
          onToggleMarkdown()
        }
        .help("Returns to the table cells.")
        .accessibilityHint("Returns to the table cells.")
      }
      .padding(.horizontal, 9)
      .frame(height: 36)
      .background(style.surface)
    }

    private func inlineButton(
      _ title: String, ink: Color, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        Text(title)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(ink)
          .padding(.horizontal, 6)
          .frame(height: 24)
          .contentShape(Rectangle())
          .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5), isAllowed: enabled)
      }
      .buttonStyle(.plain)
      .disabled(!enabled)
      .accessibilityLabel(title)
    }

    private func apply() {
      guard canApply else { return }
      guard onApply(draft) else {
        failure = "The table couldn't be applied. The note may have changed; your edits are still here."
        return
      }
      failure = nil
      applied = draft
    }
  }

  struct InlineNoteTableStyle {
    let surface: Color
    let band: Color
    let headerRow: Color
    let grid: Color
    let ink: Color
    let muted: Color

    init(theme: FleckThemeSnapshot, chrome: NotesSolidChrome) {
      let base = theme.nsColor(.editorOpaque)
      let bandColor = theme.nsColor(.sidebar)
      let headerColor = bandColor.blended(withFraction: 0.25, of: base) ?? bandColor
      let border = theme.nsColor(.border)
      let gridColor = theme.increasedContrast
        ? FleckColorContrast.accessibleForeground(border, against: base, minimumContrast: 3)
        : border.blended(withFraction: theme.appearance == .dark ? 0.4 : 0.28, of: base) ?? border
      surface = chrome.isActive ? theme.color(.editorOpaque) : chrome.popoverSurface
      band = chrome.isActive ? theme.color(.sidebar) : chrome.toolbarSurface
      headerRow = chrome.isActive ? Color(nsColor: headerColor) : chrome.popoverSurface
      ink = chrome.isActive ? theme.color(.textPrimary) : chrome.popoverInk
      muted = theme.color(.caption)
      grid = chrome.isActive ? Color(nsColor: gridColor) : chrome.popoverSeparator
    }
  }
#endif
