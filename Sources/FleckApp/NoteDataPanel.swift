#if os(macOS)
  import AppKit
  import Charts
  import FleckCore
  import Foundation
  import SwiftUI

  struct NoteDataPanel: View {
    enum Mode {
      case insert
      case edit(NoteMarkdownTable)
      case configure(NoteMarkdownTable, NoteTableChartSpec?, repairing: Bool = false)
      case chart(NoteMarkdownTable, NoteTableChartSpec?)
    }

    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var appearance
    private let mode: Mode
    private let width: CGFloat
    private let onTable: (NoteMarkdownTable) -> Bool
    private let onChart: (NoteTableChartSpec) -> Bool
    private let onEditTable: () -> Void
    private let onEditChart: () -> Void
    private let onRemoveChart: () -> Bool
    private let onClose: () -> Void

    init(
      mode: Mode, width: CGFloat,
      onTable: @escaping (NoteMarkdownTable) -> Bool,
      onChart: @escaping (NoteTableChartSpec) -> Bool,
      onEditTable: @escaping () -> Void,
      onEditChart: @escaping () -> Void,
      onRemoveChart: @escaping () -> Bool,
      onClose: @escaping () -> Void
    ) {
      self.mode = mode
      self.width = width
      self.onTable = onTable
      self.onChart = onChart
      self.onEditTable = onEditTable
      self.onEditChart = onEditChart
      self.onRemoveChart = onRemoveChart
      self.onClose = onClose
    }

    static func canEdit(_ table: NoteMarkdownTable) -> Bool {
      !table.headers.isEmpty && table.headers.count <= NoteDataMetrics.maxColumns
        && table.rows.count <= NoteDataMetrics.maxRows
    }

    var body: some View {
      let chrome = NotesSolidChrome(theme: theme, appearance: appearance)
      Group {
        switch mode {
        case .insert:
          NoteInsertPanel(width: width, chrome: chrome, onTable: onTable, onClose: onClose)
        case .edit(let table):
          NoteEditPanel(
            table: table, width: width, chrome: chrome, onTable: onTable, onClose: onClose
          )
        case .configure(let table, let spec, let repairing):
          NoteConfigurePanel(
            table: table, spec: spec, width: width, chrome: chrome,
            repairing: repairing, onChart: onChart, onClose: onClose
          )
        case .chart(let table, let spec):
          NoteChartPanel(
            table: table, spec: spec, width: width, chrome: chrome,
            onEditTable: onEditTable, onEditChart: onEditChart, onRemoveChart: onRemoveChart
          )
        }
      }
      .frame(width: width)
    }
  }

  private enum NoteDataMetrics {
    static let padding: CGFloat = 12
    static let cardRadius: CGFloat = 9
    static let maxColumns = 12
    static let maxRows = 50
  }

  private struct NoteDataHeading: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let title: String
    let subtitle: String

    var body: some View {
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(theme.color(.textPrimary))
          .accessibilityAddTraits(.isHeader)
        Text(subtitle).font(.system(size: 12)).foregroundStyle(theme.color(.caption))
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private struct NoteDataButton: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.isEnabled) private var isEnabled
    let chrome: NotesSolidChrome
    let title: String
    var emphasized = false
    let action: () -> Void

    var body: some View {
      Button(title, action: action)
        .buttonStyle(
          NotesSolidActionStyle(
            width: 0, height: 28,
            ink: emphasized ? theme.color(.accentText) : theme.color(.textPrimary),
            surface: emphasized ? theme.color(.accent) : Color.clear,
            outline: emphasized ? Color.clear : chrome.popoverOutline,
            fontSize: 12
          )
        )
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(title)
    }
  }

  private struct NoteInsertPanel: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let width: CGFloat
    let chrome: NotesSolidChrome
    let onTable: (NoteMarkdownTable) -> Bool
    let onClose: () -> Void
    @State private var columns = 3
    @State private var rows = 2
    @State private var failure: String?

    private var table: NoteMarkdownTable {
      let columnCount = min(max(columns, 1), NoteDataMetrics.maxColumns)
      let rowCount = min(max(rows, 1), NoteDataMetrics.maxRows)
      return NoteMarkdownTable(
        headers: (1...columnCount).map { "Column \($0)" },
        rows: Array(repeating: Array(repeating: "", count: columnCount), count: rowCount),
        alignments: Array(repeating: .none, count: columnCount)
      )
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 10) {
        NoteDataHeading(title: "Insert Table", subtitle: "Starts with one header row.")
        Stepper("Columns: \(columns)", value: $columns, in: 1...NoteDataMetrics.maxColumns)
          .controlSize(.small)
          .accessibilityLabel("Table columns")
          .accessibilityValue("\(columns)")
        Stepper("Data rows: \(rows)", value: $rows, in: 1...NoteDataMetrics.maxRows)
          .controlSize(.small)
          .accessibilityLabel("Table data rows")
          .accessibilityValue("\(rows)")
        if let failure {
          Text(failure).font(.system(size: 11)).foregroundStyle(theme.color(.error))
        }
        HStack(spacing: 7) {
          Spacer(minLength: 0)
          NoteDataButton(chrome: chrome, title: "Cancel", action: onClose)
          NoteDataButton(chrome: chrome, title: "Insert", emphasized: true) { insert() }
            .keyboardShortcut(.defaultAction)
            .disabled(table.markdown(lineEnding: "\n") == nil)
        }
      }
      .padding(NoteDataMetrics.padding)
    }

    private func insert() {
      guard table.markdown(lineEnding: "\n") != nil else {
        failure = "This table can't be written as Markdown with the current size."
        return
      }
      guard onTable(table) else {
        failure = "The note changed before the table could be inserted. Try again."
        return
      }
      failure = nil
      onClose()
    }
  }

  private struct NoteEditPanel: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let width: CGFloat
    let chrome: NotesSolidChrome
    let onTable: (NoteMarkdownTable) -> Bool
    let onClose: () -> Void
    @State private var draft: NoteMarkdownTable
    @State private var failure: String?

    init(
      table: NoteMarkdownTable, width: CGFloat, chrome: NotesSolidChrome,
      onTable: @escaping (NoteMarkdownTable) -> Bool, onClose: @escaping () -> Void
    ) {
      _draft = State(initialValue: table)
      self.width = width
      self.chrome = chrome
      self.onTable = onTable
      self.onClose = onClose
    }

    private var columns: Int { draft.headers.count }

    private var supportsStructuredEditing: Bool { NoteDataPanel.canEdit(draft) }

    private var isConsistent: Bool {
      draft.alignments.count == columns && draft.rows.allSatisfy { $0.count == columns }
    }

    private var canAddRow: Bool {
      isConsistent && supportsStructuredEditing
        && draft.rows.count < NoteDataMetrics.maxRows
    }

    private var canAddColumn: Bool {
      isConsistent && supportsStructuredEditing && columns < NoteDataMetrics.maxColumns
    }

    private var structuredEditingGuidance: String {
      "This table has \(draft.rows.count) data rows and \(columns) columns. "
        + "Structured editing supports up to \(NoteDataMetrics.maxRows) data rows and "
        + "\(NoteDataMetrics.maxColumns) columns; edit the table source in the note instead."
    }

    private var validation: String? {
      if columns == 0 { return "Add at least one column before applying." }
      if draft.alignments.count != columns {
        return "The table's alignment data doesn't match its columns."
      }
      if let row = draft.rows.firstIndex(where: { $0.count != columns }) {
        return "Row \(row + 1) doesn't have \(columns) cells. Fix it in the note before editing here."
      }
      if !supportsStructuredEditing { return nil }
      if draft.markdown(lineEnding: "\n") == nil {
        return "This table can't be written as Markdown yet."
      }
      return nil
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 10) {
          Text("Edit Table")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(theme.color(.textPrimary))
            .accessibilityAddTraits(.isHeader)
          Spacer(minLength: 8)
          Text(
            width >= 460
              ? "Header cells use Markdown · Tab moves between cells"
              : "Header cells use Markdown"
          )
          .font(.system(size: 11))
          .foregroundStyle(theme.color(.caption))
          .lineLimit(1)
          .accessibilityHidden(true)
        }
        .padding(.horizontal, 11)
        .frame(height: 38)
        .background(Color.primary.opacity(theme.increasedContrast ? 0.08 : 0.04))
        .overlay(alignment: .bottom) {
          Rectangle().fill(chrome.popoverSeparator).frame(height: 1)
        }
        if supportsStructuredEditing {
          if isConsistent {
            NoteDataGrid(
              table: $draft, editable: true,
              availableWidth: max(240, width - NoteDataMetrics.padding * 2),
              rowHeight: 29, headerHeight: 29, maxHeight: 300
            )
          }
        } else {
          Text(structuredEditingGuidance)
            .font(.system(size: 11))
            .foregroundStyle(theme.color(.caption))
            .fixedSize(horizontal: false, vertical: true)
        }
        footer
        if let message = failure ?? validation {
          Text(message)
            .font(.system(size: 11))
            .foregroundStyle(theme.color(.error))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .padding(NoteDataMetrics.padding)
    }

    private var addRowButton: some View {
      NoteDataButton(chrome: chrome, title: "Add Row") {
        guard canAddRow else { return }
        draft.rows.append(Array(repeating: "", count: columns))
        failure = nil
      }
      .disabled(!canAddRow)
    }

    private var addColumnButton: some View {
      NoteDataButton(chrome: chrome, title: "Add Column") {
        guard canAddColumn else { return }
        draft.headers.append("Column \(columns + 1)")
        draft.alignments.append(.none)
        for row in draft.rows.indices { draft.rows[row].append("") }
        failure = nil
      }
      .disabled(!canAddColumn)
    }

    private var applyButton: some View {
      NoteDataButton(chrome: chrome, title: "Apply", emphasized: true) {
        guard validation == nil, supportsStructuredEditing else { return }
        guard onTable(draft) else {
          failure = "The note changed while this table was open. Your edits are still here; try again or copy them before closing."
          return
        }
        failure = nil
        onClose()
      }
      .keyboardShortcut(.defaultAction)
      .disabled(validation != nil || !supportsStructuredEditing)
    }

    @ViewBuilder
    private var footer: some View {
      if width >= 460 {
        HStack(spacing: 7) {
          addRowButton
          addColumnButton
          Spacer(minLength: 8)
          NoteDataButton(chrome: chrome, title: "Cancel", action: onClose)
          applyButton
        }
        .frame(height: 45)
      } else {
        VStack(spacing: 6) {
          HStack(spacing: 7) {
            addRowButton
            addColumnButton
            Spacer(minLength: 0)
          }
          HStack(spacing: 7) {
            Spacer(minLength: 0)
            NoteDataButton(chrome: chrome, title: "Cancel", action: onClose)
            applyButton
          }
        }
        .padding(.vertical, 8)
      }
    }
  }

  private struct NoteConfigurePanel: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let table: NoteMarkdownTable
    let width: CGFloat
    let chrome: NotesSolidChrome
    let onChart: (NoteTableChartSpec) -> Bool
    let onClose: () -> Void
    @State private var title: String
    @State private var kind: NoteTableChartSpec.Kind
    @State private var category: Int
    @State private var values: [Int]
    @State private var palette: NoteTableChartSpec.Palette
    @State private var showsLegend: Bool
    @State private var showsValues: Bool
    @State private var startsAtZero: Bool
    @State private var titleEdited: Bool
    @State private var failure: String?
    private let isEditing: Bool
    private let repairing: Bool

    init(
      table: NoteMarkdownTable, spec: NoteTableChartSpec?, preset: NoteTableChartSpec? = nil,
      width: CGFloat, chrome: NotesSolidChrome, repairing: Bool,
      onChart: @escaping (NoteTableChartSpec) -> Bool,
      onClose: @escaping () -> Void
    ) {
      let headers = table.headers
      let start = spec ?? preset ?? NoteTableChartSpec.suggested(for: table)
      let category = start.flatMap { headers.firstIndex(of: $0.categoryHeader) } ?? 0
      var values = (start?.valueHeaders ?? []).compactMap { headers.firstIndex(of: $0) }
        .filter { $0 != category }
      if values.isEmpty, let first = headers.indices.first(where: { $0 != category }) {
        values = [first]
      }
      let fallback = values.first.map { "\(headers[$0]) by \(headers[category])" } ?? "Chart"
      _title = State(initialValue: spec?.title ?? start?.title ?? fallback)
      _kind = State(initialValue: start?.kind ?? .bar)
      _category = State(initialValue: category)
      _values = State(initialValue: values)
      _palette = State(initialValue: start?.palette ?? .ink)
      _showsLegend = State(initialValue: start?.showsLegend ?? true)
      _showsValues = State(initialValue: start?.showsValues ?? false)
      _startsAtZero = State(initialValue: start?.startsAtZero ?? true)
      _titleEdited = State(initialValue: spec != nil)
      self.table = table
      self.isEditing = spec != nil || repairing
      self.repairing = repairing
      self.width = width
      self.chrome = chrome
      self.onChart = onChart
      self.onClose = onClose
    }

    private var isWide: Bool { width >= 600 }

    private var plotted: [Int] { kind.allowsMultipleSeries ? values : Array(values.prefix(1)) }

    private var trimmedTitle: String {
      title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func header(_ index: Int) -> String {
      table.headers.indices.contains(index) ? table.headers[index] : ""
    }

    private func displayName(_ index: Int) -> String {
      let name = header(index)
      return name.isEmpty ? "Column \(index + 1)" : name
    }

    private var proposed: NoteTableChartSpec? {
      guard table.headers.indices.contains(category), !plotted.isEmpty,
        plotted.allSatisfy(table.headers.indices.contains)
      else { return nil }
      return NoteTableChartSpec(
        kind: kind, title: trimmedTitle, categoryHeader: header(category),
        valueHeaders: plotted.map(header), palette: palette,
        showsLegend: showsLegend, showsValues: showsValues, startsAtZero: startsAtZero)
    }

    private var result: Result<NoteTableChartData, NoteTableChartSpec.DataError>? {
      proposed.map { $0.data(in: table) }
    }

    private var canApply: Bool {
      guard !trimmedTitle.isEmpty, let proposed, proposed.markdownMarker() != nil,
        case .success = proposed.data(in: table)
      else { return false }
      return true
    }

    private var suggestedTitle: String {
      guard let first = plotted.first else { return "Chart" }
      return "\(displayName(first)) by \(displayName(category))"
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        NoteDataHeading(
          title: repairing ? "Repair Chart" : (isEditing ? "Edit Chart" : "New Chart"),
          subtitle: repairing
            ? "Choose columns for this chart. Your table stays unchanged."
            : "From the table in this note · \(table.rows.count) rows"
        )
        .padding(NoteDataMetrics.padding)
        Rectangle().fill(chrome.popoverSeparator).frame(height: 1)
        if isWide {
          HStack(alignment: .top, spacing: 0) {
            preview.padding(16).frame(maxWidth: .infinity, alignment: .topLeading)
            Rectangle().fill(chrome.popoverSeparator).frame(width: 1)
            inspector.padding(14).frame(width: 272)
          }
        } else {
          VStack(alignment: .leading, spacing: 0) {
            preview.padding(NoteDataMetrics.padding)
            Rectangle().fill(chrome.popoverSeparator).frame(height: 1)
            inspector.padding(NoteDataMetrics.padding)
          }
        }
        Rectangle().fill(chrome.popoverSeparator).frame(height: 1)
        footer.padding(NoteDataMetrics.padding)
      }
      .onChange(of: category) { _, _ in refreshTitle() }
      .onChange(of: values) { _, _ in refreshTitle() }
      .onChange(of: kind) { _, _ in refreshTitle() }
    }

    private func refreshTitle() {
      guard !titleEdited else { return }
      title = suggestedTitle
    }

    private var preview: some View {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(trimmedTitle.isEmpty ? "Untitled chart" : trimmedTitle)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(theme.color(trimmedTitle.isEmpty ? .caption : .textPrimary))
            .lineLimit(2)
          Spacer(minLength: 8)
          if let proposed, case .success(let data)? = result, data.series.count > 1,
            proposed.showsLegend, proposed.kind != .donut
          {
            NoteChartLegend(
              names: data.series.map(\.name),
              colors: NoteChartPlot.colors(
                palette: palette, count: data.series.count, ink: theme.color(.textPrimary),
                signal: NoteChartPlot.signal(for: theme.colorScheme)))
          }
        }
        switch result {
        case .success(let data)?:
          if let proposed {
            NoteChartPlot(
              spec: proposed, data: data, height: isWide ? 220 : 160, compactLabels: !isWide)
            if let skipped = data.skipped.first {
              NoteChartSkippedNotice(skipped: skipped, count: data.skipped.count)
            }
          }
        case .failure(let error)?:
          Text(error.localizedDescription)
            .font(.system(size: 12))
            .foregroundStyle(theme.color(.warning))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
        case nil:
          Text("Choose a label column and a number column.")
            .font(.system(size: 12))
            .foregroundStyle(theme.color(.caption))
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Chart preview")
    }

    private var inspector: some View {
      VStack(alignment: .leading, spacing: 14) {
        field("Title") {
          TextField("Chart title", text: Binding(
            get: { title },
            set: { title = $0; titleEdited = true }
          ))
          .textFieldStyle(.roundedBorder)
          .fleckEditableTextPointer()
          .accessibilityLabel("Chart title")
        }
        columnPicker("Row labels", selection: $category, excluding: plotted)
          .accessibilityHint("Choose the column that names each bar, point, or slice.")
        valueRows
        field("Type") { kindGrid }
        Text(sentence)
          .font(.system(size: 11.5))
          .foregroundStyle(theme.color(.caption))
          .fixedSize(horizontal: false, vertical: true)
          .padding(8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(theme.color(.textPrimary).opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
          .accessibilityLabel("Summary: \(sentence)")
        field("Colors") {
          Picker("Colors", selection: $palette) {
            ForEach(NoteTableChartSpec.Palette.allCases, id: \.self) { Text($0.title).tag($0) }
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          .accessibilityLabel("Chart colors")
          .accessibilityHint("Ink follows the theme. Signal highlights one value in a warm color.")
        }
        VStack(alignment: .leading, spacing: 4) {
          if kind.allowsMultipleSeries && plotted.count > 1 {
            Toggle("Legend", isOn: $showsLegend)
          }
          if kind != .donut {
            Toggle("Values on chart", isOn: $showsValues)
            Toggle("Start at zero", isOn: $startsAtZero)
          }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(SettingsPaperStyle.switchTint(theme))
        .font(.system(size: 12))
      }
    }

    private func field<Content: View>(
      _ label: String, @ViewBuilder content: () -> Content
    ) -> some View {
      VStack(alignment: .leading, spacing: 5) {
        Text(label)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(theme.color(.caption))
          .accessibilityHidden(true)
        content()
      }
    }

    private var kindGrid: some View {
      let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: isWide ? 3 : 5)
      return LazyVGrid(columns: columns, spacing: 5) {
        ForEach(NoteTableChartSpec.Kind.allCases, id: \.self) { option in
          let selected = option == kind
          Button {
            kind = option
          } label: {
            VStack(spacing: 4) {
              Image(systemName: NoteChartPanel.symbol(for: option))
                .font(.system(size: 14))
              Text(option.title).font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(selected ? theme.color(.textPrimary) : theme.color(.caption))
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(
              theme.color(.textPrimary).opacity(selected ? 0.1 : 0.03),
              in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay {
              RoundedRectangle(cornerRadius: 7)
                .strokeBorder(
                  selected ? theme.color(.textPrimary) : chrome.popoverOutline,
                  lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7))
          }
          .buttonStyle(.plain)
          .accessibilityLabel("\(option.title) chart")
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Chart type")
    }

    @ViewBuilder
    private var valueRows: some View {
      VStack(alignment: .leading, spacing: 5) {
        ForEach(Array(plotted.enumerated()), id: \.offset) { position, column in
          HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2)
              .fill(seriesColor(position))
              .frame(width: 9, height: 9)
              .accessibilityHidden(true)
            columnPicker(
              position == 0 ? "Numbers to plot" : "Also plot",
              selection: Binding(
                get: { values.indices.contains(position) ? values[position] : column },
                set: { if values.indices.contains(position) { values[position] = $0 } }
              ),
              excluding: [category] + plotted.enumerated().filter { $0.offset != position }.map(\.element)
            )
            .accessibilityHint("Choose a column of numbers to graph.")
            if plotted.count > 1 {
              Button {
                if values.indices.contains(position) { values.remove(at: position) }
              } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                  .frame(width: 18, height: 18)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .foregroundStyle(theme.color(.caption))
              .accessibilityLabel("Remove \(displayName(column))")
            }
          }
        }
        if kind.allowsMultipleSeries {
          let available = table.headers.indices.filter { $0 != category && !values.contains($0) }
          Menu {
            ForEach(available, id: \.self) { column in
              Button(displayName(column)) { values.append(column) }
            }
          } label: {
            Label("Add column", systemImage: "plus").font(.system(size: 11.5))
          }
          .menuStyle(.borderlessButton)
          .fixedSize()
          .disabled(available.isEmpty || values.count >= NoteTableChartSpec.maxSeries)
          .accessibilityLabel("Add a number column")
        }
      }
    }

    private func seriesColor(_ position: Int) -> Color {
      let colors = NoteChartPlot.colors(
        palette: palette, count: max(plotted.count, 1), ink: theme.color(.textPrimary),
        signal: NoteChartPlot.signal(for: theme.colorScheme))
      return colors[position % colors.count]
    }

    private func columnPicker(
      _ label: String, selection: Binding<Int>, excluding: [Int]
    ) -> some View {
      Picker(label, selection: selection) {
        ForEach(table.headers.indices, id: \.self) { index in
          Text(displayName(index)).tag(index)
            .disabled(excluding.contains(index) && index != selection.wrappedValue)
        }
      }
      .pickerStyle(.menu)
      .font(.system(size: 12))
    }

    private var sentence: String {
      let label = displayName(category)
      let names = plotted.map(displayName)
      let list: String
      switch names.count {
      case 0: list = "nothing yet"
      case 1: list = names[0]
      case 2: list = "\(names[0]) with \(names[1])"
      default: list = names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
      }
      switch kind {
      case .bar:
        return names.count > 1
          ? "Bars for each \(label), comparing \(list)." : "One bar per \(label), showing \(list)."
      case .line: return "A line across each \(label), tracking \(list)."
      case .area: return "A filled line across each \(label), tracking \(list)."
      case .stacked: return "One stacked bar per \(label), adding up \(list)."
      case .donut: return "Each \(label) as a share of the total \(names.first ?? "value")."
      }
    }

    private var footer: some View {
      VStack(alignment: .trailing, spacing: 6) {
        if let failure {
          Text(failure)
            .font(.system(size: 11))
            .foregroundStyle(theme.color(.error))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack(spacing: 7) {
          Label("Stays linked to the table", systemImage: "link")
            .font(.system(size: 11))
            .foregroundStyle(theme.color(.caption))
            .lineLimit(1)
          Spacer(minLength: 0)
          NoteDataButton(chrome: chrome, title: "Cancel", action: onClose)
            .keyboardShortcut(.cancelAction)
          NoteDataButton(
            chrome: chrome, title: isEditing ? "Apply" : "Insert Chart", emphasized: true
          ) { apply() }
          .keyboardShortcut(.defaultAction)
          .disabled(!canApply)
        }
      }
    }

    private func apply() {
      guard let proposed, canApply else { return }
      guard onChart(proposed) else {
        failure = "The chart could not be saved. The note may have changed; try again."
        return
      }
      failure = nil
    }
  }

  struct NoteChartSkippedNotice: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let skipped: NoteTableChartData.SkippedCell
    let count: Int

    var body: some View {
      let what = skipped.text.trimmingCharacters(in: .whitespaces).isEmpty
        ? "is empty" : "“\(skipped.text)” isn’t a number"
      let more = count > 1 ? " · \(count - 1) more skipped" : ""
      Label {
        Text("Row \(skipped.row) in \(skipped.header) \(what), so it’s skipped\(more).")
          .fixedSize(horizontal: false, vertical: true)
      } icon: {
        Image(systemName: "exclamationmark.triangle")
      }
      .font(.system(size: 11))
      .foregroundStyle(theme.color(.caption))
      .accessibilityElement(children: .combine)
    }
  }

  struct NoteChartPanel: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let table: NoteMarkdownTable
    let spec: NoteTableChartSpec?
    let width: CGFloat
    let chrome: NotesSolidChrome
    let onEditTable: () -> Void
    let onEditChart: () -> Void
    let onRemoveChart: () -> Bool
    let onApplyChart: ((NoteTableChartSpec) -> Bool)?
    let isInline: Bool
    @State private var showsData = false
    @State private var actionFailed: String?
    @State private var isHovering = false

    init(
      table: NoteMarkdownTable, spec: NoteTableChartSpec?, width: CGFloat,
      chrome: NotesSolidChrome, onEditTable: @escaping () -> Void,
      onEditChart: @escaping () -> Void, onRemoveChart: @escaping () -> Bool,
      onApplyChart: ((NoteTableChartSpec) -> Bool)? = nil,
      isInline: Bool = false
    ) {
      self.table = table
      self.spec = spec
      self.width = width
      self.chrome = chrome
      self.onEditTable = onEditTable
      self.onEditChart = onEditChart
      self.onRemoveChart = onRemoveChart
      self.onApplyChart = onApplyChart
      self.isInline = isInline
    }

    static func symbol(for kind: NoteTableChartSpec.Kind) -> String {
      switch kind {
      case .bar: "chart.bar"
      case .line: "chart.xyaxis.line"
      case .area: "chart.line.uptrend.xyaxis"
      case .stacked: "chart.bar.fill"
      case .donut: "chart.pie"
      }
    }

    private var contentWidth: CGFloat {
      max(240, width - (isInline ? 28 : NoteDataMetrics.padding * 2))
    }

    private var isNarrow: Bool { width < 420 }

    private var outline: Color {
      chrome.isActive ? chrome.popoverOutline : theme.color(.border)
    }

    private var needsRepair: Bool { EditorNoteDataTarget.chartNeedsRepair(spec, in: table) }

    private var data: NoteTableChartData? {
      guard let spec, case .success(let data) = spec.data(in: table) else { return nil }
      return data
    }

    var body: some View {
      let card = VStack(alignment: .leading, spacing: 10) {
        header
        content
        if let actionFailed {
          Text(actionFailed)
            .font(.caption)
            .foregroundStyle(theme.color(.error))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      if isInline {
        let shape = RoundedRectangle(cornerRadius: NoteDataMetrics.cardRadius)
        card
          .padding(14)
          .frame(width: width, alignment: .leading)
          .background(isHovering ? theme.color(.textPrimary).opacity(0.025) : Color.clear, in: shape)
          .overlay {
            shape.strokeBorder(outline.opacity(isHovering || needsRepair ? 1 : 0))
              .allowsHitTesting(false)
          }
          .contentShape(shape)
          .onHover { isHovering = $0 }
          .animation(.easeOut(duration: 0.12), value: isHovering)
          .accessibilityElement(children: .contain)
      } else {
        card.padding(NoteDataMetrics.padding).frame(width: width)
      }
    }

    private var header: some View {
      Group {
        if isNarrow {
          VStack(alignment: .leading, spacing: 8) {
            titleBlock
            toolbar
          }
        } else {
          HStack(alignment: .top, spacing: 10) {
            titleBlock
            toolbar.fixedSize()
          }
        }
      }
    }

    private var titleBlock: some View {
      VStack(alignment: .leading, spacing: 3) {
        Text(spec?.title ?? "Chart unavailable")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(theme.color(.textPrimary))
          .lineLimit(2)
          .accessibilityAddTraits(.isHeader)
        if let spec, !needsRepair {
          Label {
            Text("From the table above · " + spec.valueHeaders.prefix(spec.kind.allowsMultipleSeries ? 4 : 1)
              .joined(separator: ", "))
              .lineLimit(1)
          } icon: {
            Image(systemName: "link")
          }
          .font(.system(size: 11))
          .foregroundStyle(theme.color(.caption))
        }
        if let spec, let data, data.series.count > 1, spec.showsLegend, spec.kind != .donut {
          NoteChartLegend(
            names: data.series.map(\.name),
            colors: NoteChartPlot.colors(
              palette: spec.palette, count: data.series.count, ink: theme.color(.textPrimary),
              signal: NoteChartPlot.signal(for: theme.colorScheme)))
            .padding(.top, 3)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var toolbar: some View {
      HStack(spacing: 2) {
        toolButton(
          needsRepair ? "Repair Chart…" : "Edit Chart…",
          systemImage: needsRepair ? "wrench.adjustable" : "pencil",
          text: needsRepair ? "Repair" : "Edit", action: onEditChart)
        if let spec, data != nil, onApplyChart != nil, width >= 560 {
          divider
          ForEach(NoteTableChartSpec.Kind.allCases, id: \.self) { kind in
            toolButton(
              "Show as \(kind.title.lowercased()) chart", systemImage: NoteChartPanel.symbol(for: kind),
              selected: kind == spec.kind
            ) {
              var updated = spec
              updated.kind = kind
              apply(updated, failure: "The chart type couldn’t be changed. Try again.")
            }
          }
        }
        divider
        if data != nil {
          toolButton(
            showsData ? "Hide Data" : "Show Data", systemImage: "tablecells",
            selected: showsData
          ) { showsData.toggle() }
          .accessibilityHint("Toggles the table values shown as text.")
        } else if spec != nil {
          toolButton("Edit Table…", systemImage: "tablecells", action: onEditTable)
        }
        toolButton("Remove Chart", systemImage: "trash") {
          actionFailed = onRemoveChart()
            ? nil : "The chart couldn’t be removed. Try again after the note finishes updating."
        }
        .accessibilityHint("Removes only the chart. Every table cell stays in this note.")
      }
      .padding(3)
      .background {
        RoundedRectangle(cornerRadius: 8)
          .fill(isHovering ? chrome.popoverSurface : Color.clear)
          .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(outline.opacity(isHovering ? 1 : 0))
          }
      }
    }

    private var divider: some View {
      Rectangle().fill(outline).frame(width: 1, height: 14).padding(.horizontal, 3)
        .accessibilityHidden(true)
    }

    private func toolButton(
      _ label: String, systemImage: String, text: String? = nil, selected: Bool = false,
      action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        HStack(spacing: 4) {
          Image(systemName: systemImage).font(.system(size: 11.5))
          if let text { Text(text).font(.system(size: 11.5, weight: .medium)) }
        }
        .foregroundStyle(
          selected || text != nil ? theme.color(.textPrimary) : theme.color(.caption))
        .padding(.horizontal, text == nil ? 5 : 7)
        .frame(minWidth: 24, minHeight: 22)
        .background(
          selected ? theme.color(.textPrimary).opacity(0.1) : Color.clear,
          in: RoundedRectangle(cornerRadius: 5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 5))
        .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5))
      }
      .buttonStyle(.plain)
      .help(label.replacingOccurrences(of: "…", with: ""))
      .accessibilityLabel(label)
      .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func apply(_ chart: NoteTableChartSpec, failure: String) {
      guard let onApplyChart else { return }
      actionFailed = onApplyChart(chart) ? nil : failure
    }

    @ViewBuilder
    private var content: some View {
      if let spec {
        let missing = spec.missingHeaders(in: table)
        if !missing.isEmpty {
          lostColumns(spec, missing: missing)
        } else {
          chartContent(spec)
        }
      } else {
        unreadable
      }
    }

    private func recoveryBox<Actions: View>(
      icon: String, title: String, message: String, @ViewBuilder actions: () -> Actions
    ) -> some View {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .top, spacing: 9) {
          Image(systemName: icon)
            .font(.system(size: 13))
            .foregroundStyle(NoteChartPlot.signal(for: theme.colorScheme))
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 3) {
            Text(title)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(theme.color(.textPrimary))
            Text(message)
              .font(.system(size: 12))
              .foregroundStyle(theme.color(.caption))
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 7) { actions() }
          VStack(alignment: .leading, spacing: 7) { actions() }
        }
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(theme.color(.textPrimary).opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
      .overlay {
        RoundedRectangle(cornerRadius: 8)
          .strokeBorder(outline, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
          .allowsHitTesting(false)
      }
      .accessibilityElement(children: .contain)
    }

    private func lostColumns(_ spec: NoteTableChartSpec, missing: [String]) -> some View {
      let names = missing.map { $0.isEmpty ? "an unnamed" : "the \($0)" }
      let repaired = spec.repaired(for: table)
      let replacements = repaired.map { fixed in
        zip([spec.categoryHeader] + spec.valueHeaders, [fixed.categoryHeader] + fixed.valueHeaders)
          .filter { $0.0 != $0.1 }.map(\.1)
      } ?? []
      return recoveryBox(
        icon: "exclamationmark.triangle",
        title: "This chart lost \(names.joined(separator: " and ")) column\(missing.count > 1 ? "s" : "")",
        message: "Your table is fine. The column was renamed or removed, so the chart has nothing to draw."
      ) {
        if let repaired, onApplyChart != nil {
          NoteDataButton(
            chrome: chrome, title: "Use \(replacements.joined(separator: ", "))", emphasized: true
          ) {
            apply(repaired, failure: "The chart couldn’t be repaired. Try again.")
          }
          .accessibilityHint("Points the chart at the closest matching column. Table cells don’t change.")
        }
        NoteDataButton(chrome: chrome, title: "Choose Columns…", action: onEditChart)
      }
    }

    private var unreadable: some View {
      let rebuilt = NoteTableChartSpec.suggested(for: table)
      return recoveryBox(
        icon: "wrench.adjustable",
        title: "These chart settings can’t be read",
        message: "They may come from a newer Fleck or were edited outside the app. Your table is intact."
      ) {
        if let rebuilt, onApplyChart != nil {
          NoteDataButton(chrome: chrome, title: "Rebuild Chart", emphasized: true) {
            apply(rebuilt, failure: "The chart couldn’t be rebuilt. Try again.")
          }
          .accessibilityHint(
            "Creates a \(rebuilt.kind.title.lowercased()) chart of \(rebuilt.valueHeader) "
              + "by \(rebuilt.categoryHeader) from the table.")
        }
      }
    }

    @ViewBuilder
    private func chartContent(_ spec: NoteTableChartSpec) -> some View {
      switch spec.data(in: table) {
      case .success(let data):
        if showsData {
          dataGrid(highlightedRow: nil)
        } else {
          NoteChartPlot(
            spec: spec, data: data, height: isNarrow ? 160 : 200, compactLabels: isNarrow)
          if let skipped = data.skipped.first {
            NoteChartSkippedNotice(skipped: skipped, count: data.skipped.count)
          }
        }
      case .failure(let error):
        unavailableState(message: error.localizedDescription, row: error.row.map { $0 - 1 })
      }
    }

    private func unavailableState(message: String, row: Int?) -> some View {
      VStack(alignment: .leading, spacing: 8) {
        Text(message)
          .font(.system(size: 12))
          .foregroundStyle(theme.color(.caption))
          .fixedSize(horizontal: false, vertical: true)
        dataGrid(highlightedRow: row, visibleRowLimit: NoteDataMetrics.maxRows)
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Chart unavailable")
    }

    private func dataGrid(highlightedRow: Int?, visibleRowLimit: Int? = nil) -> some View {
      Group {
        if table.headers.isEmpty {
          Text("The source table has no columns.")
            .font(.system(size: 11))
            .foregroundStyle(theme.color(.caption))
        } else {
          NoteDataGrid(
            table: .constant(table), editable: false, highlightedRow: highlightedRow,
            availableWidth: contentWidth, rowHeight: 26, headerHeight: 26, maxHeight: 260,
            visibleRowLimit: visibleRowLimit
          )
        }
      }
    }
  }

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

  private struct InlineNoteTableStyle {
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

  private struct NoteDataGrid: View {
    private enum Cell: Hashable {
      case header(Int)
      case cell(row: Int, column: Int)
    }

    @Environment(\.fleckThemeSnapshot) private var theme
    @Binding var table: NoteMarkdownTable
    let editable: Bool
    var highlightedRow: Int?
    let availableWidth: CGFloat
    let rowHeight: CGFloat
    let headerHeight: CGFloat
    let maxHeight: CGFloat
    var visibleRowLimit: Int? = nil
    var separatorInk: Color? = nil
    var headerFill: Color? = nil
    var rowFill: Color? = nil
    var equalColumnWidths = false
    var horizontalInset: CGFloat = 9
    var editableFontSize: CGFloat = 13
    var showsStructureRails = false
    var onChartColumn: ((Int) -> Void)? = nil
    @FocusState private var focus: Cell?
    private let railWidth: CGFloat = 28
    private let railHeight: CGFloat = 22

    private var visibleRowCount: Int {
      guard !editable else { return table.rows.count }
      return min(table.rows.count, visibleRowLimit ?? table.rows.count)
    }

    var body: some View {
      let widths = columnWidths
      let totalWidth = widths.reduce(0, +)
        + (equalColumnWidths ? CGFloat(max(table.headers.count - 1, 0)) : 0)
        + (showsStructureRails ? railWidth * 2 : 0)
      let contentWidth = max(totalWidth, availableWidth)
      return VStack(alignment: .leading, spacing: 0) {
        ScrollViewReader { proxy in
          ScrollView([.horizontal, .vertical]) {
            Group {
              if editable {
                VStack(spacing: 0) { cells(widths: widths) }
              } else {
                LazyVStack(spacing: 0) { cells(widths: widths) }
              }
            }
            .frame(width: contentWidth, alignment: .leading)
          }
          .frame(
            width: availableWidth,
            height: min(
              maxHeight, headerHeight + CGFloat(visibleRowCount) * rowHeight
                + (showsStructureRails ? railHeight : 0)
            )
          )
          .background(theme.color(.editorOpaque))
          .onChange(of: focus) { _, cell in
            if let cell { proxy.scrollTo(cell, anchor: .center) }
          }
        }
        if table.rows.count > visibleRowCount {
          Text(
            "Showing the first \(visibleRowCount) of \(table.rows.count) rows. "
              + "Edit the table source in the note to see the rest."
          )
          .font(.system(size: 11))
          .foregroundStyle(theme.color(.caption))
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 11)
          .padding(.vertical, 8)
        }
        if showsStructureRails && editable { addRowRail }
      }
    }

    private var addRowRail: some View {
      Button {
        table.rows.append(Array(repeating: "", count: table.headers.count))
        focus = .cell(row: table.rows.count - 1, column: 0)
      } label: {
        Image(systemName: "plus")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(theme.color(.caption))
          .frame(maxWidth: .infinity, minHeight: 20)
          .contentShape(Rectangle())
          .fleckHoverFill(in: Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(table.rows.count >= NoteDataMetrics.maxRows)
      .help("Add a row at the end")
      .accessibilityLabel("Add Row")
      .accessibilityHint("Adds an empty row at the end of the table.")
    }

    @ViewBuilder
    private func cells(widths: [CGFloat]) -> some View {
      if showsStructureRails { columnRail(widths: widths) }
      headerRow(widths: widths)
      ForEach(0..<visibleRowCount, id: \.self) { row in
        dataRow(row, widths: widths)
      }
    }

    private var separator: Color {
      separatorInk ?? Color.primary.opacity(theme.increasedContrast ? 0.5 : 0.16)
    }

    private func rowBackground(_ row: Int) -> Color {
      if row == highlightedRow { return theme.color(.error).opacity(0.16) }
      return rowFill ?? Color.clear
    }

    private var columnWidths: [CGFloat] {
      guard !table.headers.isEmpty else { return [availableWidth] }
      if equalColumnWidths {
        let dividers = CGFloat(max(table.headers.count - 1, 0))
        let width = max(
          (availableWidth - dividers - (showsStructureRails ? railWidth : 0))
            / CGFloat(table.headers.count),
          76
        )
        return Array(repeating: width, count: table.headers.count)
      }
      if table.headers.count == 1 { return [max(availableWidth, 140)] }
      let first = max(availableWidth * 0.46, 140)
      let rest = max((availableWidth - first) / CGFloat(table.headers.count - 1), 96)
      return [first] + Array(repeating: rest, count: table.headers.count - 1)
    }

    private func headerRow(widths: [CGFloat]) -> some View {
      HStack(spacing: 0) {
        if showsStructureRails { Color.clear.frame(width: railWidth, height: headerHeight) }
        ForEach(table.headers.indices, id: \.self) { column in
          headerCell(column, width: widths[column]).id(Cell.header(column))
          divider(column)
        }
      }
      .background(
        headerFill ?? Color.primary.opacity(theme.increasedContrast ? 0.08 : 0.04)
      )
      .overlay(alignment: .bottom) {
        Rectangle().fill(separator).frame(height: 1)
      }
    }

    @ViewBuilder
    private func headerCell(_ column: Int, width: CGFloat) -> some View {
      if editable {
          TextField("", text: Binding(
            get: { table.headers.indices.contains(column) ? table.headers[column] : "" },
            set: { if table.headers.indices.contains(column) { table.headers[column] = $0 } }
          ))
          .textFieldStyle(.plain)
          .font(.system(size: editableFontSize, weight: .semibold))
          .foregroundStyle(theme.color(.textPrimary))
          .multilineTextAlignment(textAlignment(column))
          .padding(.horizontal, horizontalInset)
          .frame(width: width, height: headerHeight, alignment: alignment(column))
          .focused($focus, equals: .header(column))
          .onKeyPress(.tab, phases: .down) { press in
            moveFocus(from: .header(column), forward: !press.modifiers.contains(.shift))
          }
          .overlay {
            if focus == .header(column) {
              Rectangle().strokeBorder(theme.color(.accent), lineWidth: 2)
                .allowsHitTesting(false)
            }
          }
          .focusEffectDisabled()
          .accessibilityLabel("Header \(column + 1), Markdown")
          .accessibilityHint("Header cells use Markdown. Tab moves to the next field.")
      } else {
        Text(table.headers[column].isEmpty ? "Column \(column + 1)" : table.headers[column])
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(theme.color(.textPrimary))
          .lineLimit(1)
          .padding(.horizontal, horizontalInset)
          .frame(width: width, height: headerHeight, alignment: alignment(column))
          .accessibilityLabel(
            "Header \(column + 1), \(table.headers[column].isEmpty ? "empty" : table.headers[column])"
          )
          .accessibilityAddTraits(.isHeader)
      }
    }

    private func dataRow(_ row: Int, widths: [CGFloat]) -> some View {
      HStack(spacing: 0) {
        if showsStructureRails { rowRail(row) }
        ForEach(table.headers.indices, id: \.self) { column in
          cellView(row: row, column: column, width: widths[column])
            .id(Cell.cell(row: row, column: column))
          divider(column)
        }
      }
      .background(rowBackground(row))
      .overlay(alignment: .bottom) {
        Rectangle().fill(separator).frame(height: 1)
      }
    }

    private func columnRail(widths: [CGFloat]) -> some View {
      HStack(spacing: 0) {
        Color.clear.frame(width: railWidth, height: railHeight)
        ForEach(table.headers.indices, id: \.self) { column in
          let letter = String(UnicodeScalar(65 + column)!)
          Menu {
            Button("Sort Ascending") { endCellEditing { sort(column, ascending: true) } }
            Button("Sort Descending") { endCellEditing { sort(column, ascending: false) } }
            Menu("Align") {
              ForEach(
                [("Left", NoteMarkdownTable.Alignment.leading), ("Center", .center), ("Right", .trailing)],
                id: \.0
              ) { title, value in
                Button(title) {
                  if table.alignments.indices.contains(column) { table.alignments[column] = value }
                }
              }
            }
            if let onChartColumn {
              Divider()
              Button("Chart This Column…") { endCellEditing { onChartColumn(column) } }
                .disabled(table.headers.count < 2)
            }
            Divider()
            Button("Insert Column Before") { insertColumn(at: column) }
              .disabled(table.headers.count >= NoteDataMetrics.maxColumns)
            Button("Insert Column After") { insertColumn(at: column + 1) }
              .disabled(table.headers.count >= NoteDataMetrics.maxColumns)
            Divider()
            Button("Remove Column", role: .destructive) {
              endCellEditing {
                guard table.headers.count > 1, table.headers.indices.contains(column) else { return }
                table.headers.remove(at: column)
                table.alignments.remove(at: column)
                for row in table.rows.indices { table.rows[row].remove(at: column) }
              }
            }
            .disabled(table.headers.count <= 1)
          } label: {
            Text(
              "\(letter) \(Image(systemName: "chevron.down"))"
            )
            .font(.system(size: 10, weight: .medium))
            .lineLimit(1)
          }
          .menuStyle(.borderlessButton)
          .frame(width: widths[column], height: railHeight)
          .accessibilityLabel("Column \(letter) actions")
          divider(column)
        }
        Button { insertColumn(at: table.headers.count) } label: {
          Image(systemName: "plus")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(theme.color(.caption))
            .frame(width: railWidth, height: railHeight)
            .contentShape(Rectangle())
            .fleckHoverFill(in: Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(table.headers.count >= NoteDataMetrics.maxColumns)
        .help("Add a column at the end")
        .accessibilityLabel("Add Column")
        .accessibilityHint("Adds an empty column at the end of the table.")
      }
      .background(headerFill ?? Color.clear)
      .overlay(alignment: .bottom) { Rectangle().fill(separator).frame(height: 1) }
    }

    private func rowRail(_ row: Int) -> some View {
      Menu {
        Button("Insert Row Below") {
          let next = row + 1
          table.rows.insert(Array(repeating: "", count: table.headers.count), at: next)
          focus = .cell(row: next, column: 0)
        }
        .disabled(table.rows.count >= NoteDataMetrics.maxRows)
        Button("Remove Row", role: .destructive) {
          endCellEditing {
            guard table.rows.indices.contains(row) else { return }
            table.rows.remove(at: row)
          }
        }
      } label: {
        Text("\(row + 1)").font(.system(size: 10, weight: .medium, design: .monospaced))
      }
      .menuStyle(.borderlessButton)
      .frame(width: railWidth, height: rowHeight)
      .accessibilityLabel("Row \(row + 1) actions")
    }

    private func insertColumn(at index: Int) {
      guard table.headers.count < NoteDataMetrics.maxColumns, index >= 0, index <= table.headers.count
      else { return }
      table.headers.insert("Column \(table.headers.count + 1)", at: index)
      table.alignments.insert(.none, at: index)
      for row in table.rows.indices { table.rows[row].insert("", at: index) }
      focus = .header(index)
    }

    private func sort(_ column: Int, ascending: Bool) {
      table = table.sortingRows(byColumn: column, ascending: ascending)
    }

    private func endCellEditing(then action: @escaping @MainActor () -> Void) {
      focus = nil
      DispatchQueue.main.async { action() }
    }

    @ViewBuilder
    private func cellView(row: Int, column: Int, width: CGFloat) -> some View {
      if editable {
        TextField("", text: Binding(
          get: { cell(row, column) },
          set: {
            guard table.rows.indices.contains(row), table.rows[row].indices.contains(column)
            else { return }
            table.rows[row][column] = $0
          }
        ))
          .textFieldStyle(.plain)
          .font(.system(size: editableFontSize))
          .foregroundStyle(theme.color(.textPrimary))
          .multilineTextAlignment(textAlignment(column))
          .padding(.horizontal, horizontalInset)
          .frame(width: width, height: rowHeight, alignment: alignment(column))
          .focused($focus, equals: .cell(row: row, column: column))
          .onKeyPress(.tab, phases: .down) { press in
            moveFocus(from: .cell(row: row, column: column), forward: !press.modifiers.contains(.shift))
          }
          .overlay {
            if focus == .cell(row: row, column: column) {
              Rectangle().strokeBorder(theme.color(.accent), lineWidth: 2)
                .allowsHitTesting(false)
            }
          }
          .focusEffectDisabled()
          .accessibilityLabel("Row \(row + 1), column \(column + 1), \(headerName(column))")
          .accessibilityHint(
            "Tab moves to the next cell. Shift-Tab moves to the previous cell. Tabbing past the last cell leaves the table."
          )
      } else {
        Text(cell(row, column))
          .font(.system(size: 12))
          .monospacedDigit()
          .foregroundStyle(theme.color(.textPrimary))
          .lineLimit(1)
          .padding(.horizontal, horizontalInset)
          .frame(width: width, height: rowHeight, alignment: alignment(column))
          .accessibilityLabel(
            "Row \(row + 1), \(headerName(column)): \(cell(row, column).isEmpty ? "empty" : cell(row, column))"
          )
          .accessibilityValue(row == highlightedRow ? "Invalid value" : "")
      }
    }

    @ViewBuilder
    private func divider(_ column: Int) -> some View {
      if column < table.headers.count - 1 {
        Rectangle().fill(separator).frame(width: 1)
      }
    }

    private func headerName(_ column: Int) -> String {
      guard table.headers.indices.contains(column) else { return "Column \(column + 1)" }
      return table.headers[column].isEmpty ? "Column \(column + 1)" : table.headers[column]
    }

    private func cell(_ row: Int, _ column: Int) -> String {
      guard table.rows.indices.contains(row), table.rows[row].indices.contains(column) else {
        return ""
      }
      return table.rows[row][column]
    }

    private func textAlignment(_ column: Int) -> TextAlignment {
      guard table.alignments.indices.contains(column) else { return .leading }
      switch table.alignments[column] {
      case .center: return .center
      case .trailing: return .trailing
      default: return .leading
      }
    }

    private func alignment(_ column: Int) -> Alignment {
      guard table.alignments.indices.contains(column) else { return .leading }
      switch table.alignments[column] {
      case .center: return .center
      case .trailing: return .trailing
      default: return .leading
      }
    }

    private func moveFocus(from cell: Cell, forward: Bool) -> KeyPress.Result {
      let columns = table.headers.count
      guard columns > 0 else { return .ignored }
      let index = switch cell {
      case .header(let column): column
      case .cell(let row, let column): (row + 1) * columns + column
      }
      let next = index + (forward ? 1 : -1)
      guard next >= 0, next < (table.rows.count + 1) * columns else { return .ignored }
      focus = next < columns
        ? .header(next)
        : .cell(row: next / columns - 1, column: next % columns)
      return .handled
    }
  }
#endif
