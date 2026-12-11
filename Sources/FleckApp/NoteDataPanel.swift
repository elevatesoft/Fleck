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
          NoteInsertPanel(chrome: chrome, onTable: onTable, onClose: onClose)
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

  enum NoteDataMetrics {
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
      let button = Button(title, action: action).accessibilityLabel(title)
      if emphasized {
        button.buttonStyle(NoteDataPrimaryActionStyle())
      } else {
        button.buttonStyle(
          NotesSolidActionStyle(
            width: 0, height: 28,
            ink: theme.color(.textPrimary),
            outline: chrome.popoverOutline,
            fontSize: 12
          )
        )
        .opacity(isEnabled ? 1 : 0.45)
      }
    }
  }

  private struct NoteInsertPanel: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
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
      VStack(alignment: .leading, spacing: 13) {
        Label("Insert Table", systemImage: "tablecells")
          .font(.system(.headline))
          .foregroundStyle(theme.color(.textPrimary))
          .accessibilityAddTraits(.isHeader)
        preview
        VStack(spacing: 6) {
          sizeControl("Columns", accessibility: "Table columns", value: $columns, limit: NoteDataMetrics.maxColumns)
          sizeControl("Data rows", accessibility: "Table data rows", value: $rows, limit: NoteDataMetrics.maxRows)
        }
        if let failure {
          Text(failure).font(.system(size: 11)).foregroundStyle(theme.color(.error))
        }
        Rectangle().fill(chrome.popoverOutline).frame(height: 1)
          .accessibilityHidden(true)
        HStack(spacing: 7) {
          Spacer(minLength: 0)
          Button("Cancel", action: onClose)
            .buttonStyle(NotesSolidActionStyle(width: 0, height: 28, ink: theme.color(.textSecondary)))
            .keyboardShortcut(.cancelAction)
          Button("Insert", action: insert)
            .buttonStyle(NoteDataPrimaryActionStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(table.markdown(lineEnding: "\n") == nil)
        }
      }
      .padding(14)
    }

    private var preview: some View {
      let shape = RoundedRectangle(cornerRadius: 6)
      return VStack(spacing: 1) {
        ForEach(0...min(rows, 4), id: \.self) { row in
          HStack(spacing: 1) {
            ForEach(0..<min(columns, 8), id: \.self) { _ in
              theme.color(.textPrimary).opacity(row == 0 ? 0.17 : 0.055)
                .frame(height: row == 0 ? 11 : 8)
            }
          }
        }
      }
      .padding(9)
      .frame(height: 66)
      .background(theme.color(.textPrimary).opacity(0.025), in: shape)
      .overlay { shape.strokeBorder(chrome.popoverOutline).allowsHitTesting(false) }
      .accessibilityHidden(true)
    }

    private func sizeControl(
      _ label: String, accessibility: String, value: Binding<Int>, limit: Int
    ) -> some View {
      let layout = typeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
      return layout {
        Text(label).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
        HStack(spacing: 0) {
          sizeButton("minus", label: "Decrease \(accessibility.lowercased())", enabled: value.wrappedValue > 1) {
            value.wrappedValue -= 1
          }
          Text("\(value.wrappedValue)")
            .font(.subheadline.monospacedDigit())
            .frame(minWidth: 26)
            .accessibilityLabel(accessibility)
            .accessibilityValue("\(value.wrappedValue)")
          sizeButton("plus", label: "Increase \(accessibility.lowercased())", enabled: value.wrappedValue < limit) {
            value.wrappedValue += 1
          }
        }
        .padding(2)
        .background(theme.color(.textPrimary).opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
      }
      .foregroundStyle(theme.color(.textPrimary))
    }

    private func sizeButton(
      _ icon: String, label: String, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        Image(systemName: icon)
          .font(.system(size: 10, weight: .semibold))
          .frame(width: 24, height: 24)
          .fleckHoverFill(in: RoundedRectangle(cornerRadius: 4))
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!enabled)
      .opacity(enabled ? 1 : 0.35)
      .accessibilityLabel(label)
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

  private struct NoteDataPrimaryActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
      Label(configuration: configuration)
    }

    private struct Label: View {
      @Environment(\.fleckThemeSnapshot) private var theme
      @Environment(\.isEnabled) private var isEnabled
      @State private var hovered = false
      let configuration: ButtonStyleConfiguration

      var body: some View {
        let colors = SettingsPaperStyle.primaryButtonColors(
          theme, highlighted: isEnabled && hovered, pressed: isEnabled && configuration.isPressed
        )
        let shape = RoundedRectangle(cornerRadius: 6)
        configuration.label
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(Color(nsColor: colors.ink))
          .padding(.horizontal, 8)
          .frame(minHeight: 28)
          .background(Color(nsColor: colors.fill), in: shape)
          .overlay {
            if theme.increasedContrast {
              shape.strokeBorder(theme.color(.border)).allowsHitTesting(false)
            }
          }
          .contentShape(shape)
          .opacity(isEnabled ? 1 : 0.5)
          .onHover { hovered = $0 }
      }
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
      let validation = validation
      return VStack(alignment: .leading, spacing: 8) {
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
        footer(canApply: validation == nil && supportsStructuredEditing)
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

    private func applyButton(enabled: Bool) -> some View {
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
      .disabled(!enabled)
    }

    @ViewBuilder
    private func footer(canApply: Bool) -> some View {
      if width >= 460 {
        HStack(spacing: 7) {
          addRowButton
          addColumnButton
          Spacer(minLength: 8)
          NoteDataButton(chrome: chrome, title: "Cancel", action: onClose)
          applyButton(enabled: canApply)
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
            applyButton(enabled: canApply)
          }
        }
        .padding(.vertical, 8)
      }
    }
  }

  @MainActor
  final class NoteChartConfigurationDerivation {
    typealias DataResult = Result<NoteTableChartData, NoteTableChartSpec.DataError>

    struct Evaluation {
      let spec: NoteTableChartSpec
      let model: NoteChartPlot.Model?
      let error: NoteTableChartSpec.DataError?
      let canApply: Bool
    }

    private struct DataInput: Equatable {
      let table: NoteMarkdownTable
      let kind: NoteTableChartSpec.Kind
      let categoryHeader: String
      let valueHeaders: [String]
    }

    private var cached: (input: DataInput, data: DataResult, result: Evaluation)?

    func resolve(
      _ spec: NoteTableChartSpec?, table: NoteMarkdownTable,
      extract: (NoteTableChartSpec, NoteMarkdownTable) -> DataResult = { $0.data(in: $1) }
    ) -> Evaluation? {
      guard let spec else { return nil }
      let input = DataInput(
        table: table, kind: spec.kind, categoryHeader: spec.categoryHeader,
        valueHeaders: spec.valueHeaders
      )
      let data: DataResult
      if let cached, cached.input == input {
        if cached.result.spec == spec { return cached.result }
        data = cached.data
      } else {
        data = extract(spec, table)
      }
      let result: Evaluation
      switch data {
      case .success(let data):
        result = Evaluation(
          spec: spec, model: NoteChartPlot.Model(spec: spec, data: data, table: table),
          error: nil, canApply: !spec.title.isEmpty && spec.markdownMarker() != nil
        )
      case .failure(let error):
        result = Evaluation(spec: spec, model: nil, error: error, canApply: false)
      }
      cached = (input, data, result)
      return result
    }
  }

  struct NoteConfigurePanel: View {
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
    @State private var derivation = NoteChartConfigurationDerivation()
    @State private var addColumnAnchor = SettingsDropdownAnchor()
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

    private var suggestedTitle: String {
      guard let first = plotted.first else { return "Chart" }
      return "\(displayName(first)) by \(displayName(category))"
    }

    var body: some View {
      let result = derivation.resolve(proposed, table: table)
      return VStack(alignment: .leading, spacing: 0) {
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
            preview(result).padding(16).frame(maxWidth: .infinity, alignment: .topLeading)
            Rectangle().fill(chrome.popoverSeparator).frame(width: 1)
            inspector.padding(14).frame(width: 272)
          }
        } else {
          VStack(alignment: .leading, spacing: 0) {
            preview(result).padding(NoteDataMetrics.padding)
            Rectangle().fill(chrome.popoverSeparator).frame(height: 1)
            inspector.padding(NoteDataMetrics.padding)
          }
        }
        Rectangle().fill(chrome.popoverSeparator).frame(height: 1)
        footer(canApply: result?.canApply == true).padding(NoteDataMetrics.padding)
      }
      .onChange(of: category) { _, _ in refreshTitle() }
      .onChange(of: values) { _, _ in refreshTitle() }
      .onChange(of: kind) { _, _ in refreshTitle() }
    }

    private func refreshTitle() {
      guard !titleEdited else { return }
      title = suggestedTitle
    }

    private func preview(_ result: NoteChartConfigurationDerivation.Evaluation?) -> some View {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(trimmedTitle.isEmpty ? "Untitled chart" : trimmedTitle)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(theme.color(trimmedTitle.isEmpty ? .caption : .textPrimary))
            .lineLimit(2)
          Spacer(minLength: 8)
          if let model = result?.model, model.data.series.count > 1,
            model.spec.showsLegend, model.spec.kind != .donut
          {
            NoteChartLegend(
              names: model.data.series.map(\.name),
              colors: NoteChartPlot.colors(
                palette: model.spec.palette, count: model.data.series.count, ink: theme.color(.textPrimary),
                signal: NoteChartPlot.signal(for: theme.colorScheme)))
          }
        }
        if let model = result?.model {
          NoteChartPlot(model: model, height: isWide ? 220 : 160, compactLabels: !isWide)
            .equatable()
          if let skipped = model.data.skipped.first {
            NoteChartSkippedNotice(skipped: skipped, count: model.data.skipped.count)
          }
        } else if let error = result?.error {
          Text(error.localizedDescription)
            .font(.system(size: 12))
            .foregroundStyle(theme.color(.warning))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
        } else {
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
          SettingsPaperSegmentPicker(
            title: "Chart colors", selection: $palette,
            options: NoteTableChartSpec.Palette.allCases.map { ($0, $0.title, 52) }
          )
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
            if plotted.count > 1 {
              Capsule()
                .fill(seriesColor(position))
                .frame(width: 10, height: 3)
                .accessibilityHidden(true)
            }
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
          Button {
            let items = available.map { column in
              SettingsDropdownItem(title: displayName(column)) {
                guard column != category, !values.contains(column),
                  values.count < NoteTableChartSpec.maxSeries else { return }
                values.append(column)
              }
            }
            DispatchQueue.main.async { addColumnAnchor.present(items, edge: .leading) }
          } label: {
            Label("Add column", systemImage: "plus")
          }
          .buttonStyle(NotesSolidActionStyle(
            width: 0, height: 25, ink: theme.color(.textSecondary),
            outline: chrome.popoverOutline, fontSize: 11
          ))
          .background(SettingsDropdownAnchorView(anchor: addColumnAnchor).accessibilityHidden(true))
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
      HStack(spacing: 8) {
        Text(label)
          .font(.system(size: 12))
          .foregroundStyle(theme.color(.textSecondary))
          .accessibilityHidden(true)
        Spacer(minLength: 0)
        SettingsPaperMenuSelector(
          title: label, selection: selection,
          options: table.headers.indices.map { ($0, displayName($0)) },
          disabledValues: Set(excluding.filter { $0 != selection.wrappedValue }),
          menuEdge: .trailing, maximumLabelWidth: 98
        )
      }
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

    private func footer(canApply: Bool) -> some View {
      VStack(alignment: .trailing, spacing: 6) {
        if let failure {
          Text(failure)
            .font(.system(size: 11))
            .foregroundStyle(theme.color(.error))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack(spacing: 7) {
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
      guard let result = derivation.resolve(proposed, table: table), result.canApply else { return }
      guard onChart(result.spec) else {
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
    var onReveal: (() -> Void)? = nil

    private var signal: Color { NoteChartPlot.signal(for: theme.colorScheme) }

    var body: some View {
      let what = skipped.text.trimmingCharacters(in: .whitespaces).isEmpty
        ? "is empty" : "“\(skipped.text)” isn’t a number"
      let more = count > 1 ? " · \(count - 1) more skipped" : ""
      HStack(spacing: 8) {
        Image(systemName: "exclamationmark.triangle")
          .font(.system(size: 11))
          .foregroundStyle(signal)
          .accessibilityHidden(true)
        Text("Row \(skipped.row) in \(skipped.header) \(what)\(more).")
          .font(.system(size: 12))
          .foregroundStyle(theme.color(.textPrimary))
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        if let onReveal {
          Button("Go to cell", action: onReveal)
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(signal)
            .accessibilityLabel("Go to cell")
        }
      }
      .padding(.horizontal, 10)
      .frame(minHeight: 32)
      .background(signal.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
      .accessibilityElement(children: .combine)
    }
  }

  struct NoteChartPanel: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let table: NoteMarkdownTable
    let spec: NoteTableChartSpec?
    let width: CGFloat
    let chrome: NotesSolidChrome
    let onEditTable: () -> Void
    let onEditChart: () -> Void
    let onRemoveChart: () -> Bool
    let onApplyChart: ((NoteTableChartSpec) -> Bool)?
    let isInline: Bool
    let showsChrome: Bool?
    let currentTable: (() -> NoteMarkdownTable)?
    @State private var prepared: Prepared
    @State private var showsData = false
    @State private var actionFailed: String?
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    struct Prepared: Equatable {
      var model: NoteChartPlot.Model?
      var failure: String?
      var failureRow: Int?
      var skipped: [NoteTableChartData.SkippedCell] = []
      var missing: [String] = []
      var repaired: NoteTableChartSpec?

      init(table: NoteMarkdownTable, spec: NoteTableChartSpec?) {
        guard let spec else { return }
        missing = spec.missingHeaders(in: table)
        if !missing.isEmpty {
          repaired = spec.repaired(for: table)
          return
        }
        switch spec.data(in: table) {
        case .success(let data):
          model = NoteChartPlot.Model(spec: spec, data: data, table: table)
          skipped = data.skipped
        case .failure(let error):
          failure = error.localizedDescription
          failureRow = error.row.map { $0 - 1 }
        }
      }
    }

    init(
      table: NoteMarkdownTable, spec: NoteTableChartSpec?, width: CGFloat,
      chrome: NotesSolidChrome, onEditTable: @escaping () -> Void,
      onEditChart: @escaping () -> Void, onRemoveChart: @escaping () -> Bool,
      onApplyChart: ((NoteTableChartSpec) -> Bool)? = nil,
      isInline: Bool = false, showsChrome: Bool? = nil, prepared: Prepared? = nil,
      currentTable: (() -> NoteMarkdownTable)? = nil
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
      self.showsChrome = showsChrome
      self.currentTable = currentTable
      _prepared = State(initialValue: prepared ?? Prepared(table: table, spec: spec))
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

    private var contentWidth: CGFloat { max(240, width - 28) }

    private var isNarrow: Bool { width < 420 }

    private var plotHeight: CGFloat {
      width >= 420 ? 200 : max(150, (width * 200 / 420).rounded())
    }

    private var ink: Color { theme.color(.textPrimary) }

    private var signal: Color { NoteChartPlot.signal(for: theme.colorScheme) }

    private var isActive: Bool {
      if let showsChrome { return showsChrome }
      return isInline ? (isHovering || isFocused) : true
    }

    private var needsRepair: Bool { EditorNoteDataTarget.chartNeedsRepair(spec, in: table) }

    private var subtitle: String? {
      guard let spec, prepared.model != nil else { return nil }
      guard spec.palette == .signal, prepared.model?.data.series.count == 1,
        spec.kind == .bar || spec.kind == .line
      else { return nil }
      return "Signal highlights the latest value"
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        header
        content
          .padding(.top, 16)
        if let actionFailed {
          Text(actionFailed)
            .font(.system(size: 11))
            .foregroundStyle(theme.color(.error))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
        }
      }
      .padding(14)
      .frame(width: width, alignment: .leading)
      .background(
        isInline && isActive ? ink.opacity(0.025) : Color.clear,
        in: RoundedRectangle(cornerRadius: 12)
      )
      .overlay(alignment: .topTrailing) { toolbar }
      .contentShape(RoundedRectangle(cornerRadius: 12))
      .onHover { hovering in
        guard isInline else { return }
        isHovering = hovering
      }
      .focusable(isInline)
      .focused($isFocused)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isActive)
      .accessibilityElement(children: .contain)
      .accessibilityActions {
        Button(needsRepair ? "Repair Chart…" : "Edit Chart…") { onEditChart() }
        if prepared.model != nil, onApplyChart != nil, let spec {
          ForEach(NoteTableChartSpec.Kind.allCases, id: \.self) { kind in
            Button("Show as \(kind.title.lowercased()) chart") { apply(kind) }
          }
        }
        if prepared.model != nil {
          Button(showsData ? "Hide Data" : "Show Data") { showsData.toggle() }
          Button("Show source table") { onEditTable() }
          Button("Copy as image") { copyImage() }
          Button("Copy data as CSV") { copyCSV() }
        }
        Button("Remove Chart") { remove() }
      }
      .onChange(of: table) { _, value in
        prepared = Prepared(table: value, spec: spec)
      }
      .onChange(of: spec) { _, value in
        prepared = Prepared(table: table, spec: value)
      }
    }

    private var header: some View {
      VStack(alignment: .leading, spacing: 4) {
        Text(spec?.title ?? "Chart unavailable")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(ink)
          .lineLimit(2)
          .accessibilityAddTraits(.isHeader)
        if let subtitle {
          Text(subtitle)
            .font(.system(size: 11.5))
            .foregroundStyle(theme.color(.caption))
            .lineLimit(1)
        }
        if let spec, let model = prepared.model, spec.kind != .donut, spec.showsLegend,
          model.data.series.count > 1
        {
          NoteChartLegend(
            names: model.data.series.map(\.name),
            colors: NoteChartPlot.colors(
              palette: spec.palette, count: model.data.series.count, ink: ink, signal: signal),
            lineSeries: spec.kind == .line || spec.kind == .area
          )
          .padding(.top, 2)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var toolbar: some View {
      HStack(spacing: 2) {
        Button(action: onEditChart) {
          HStack(spacing: 5) {
            Image(systemName: needsRepair ? "wrench.adjustable" : "pencil")
              .font(.system(size: 12))
            Text(isNarrow ? "Edit" : (needsRepair ? "Repair" : "Edit chart"))
              .font(.system(size: 12, weight: .medium))
          }
          .foregroundStyle(ink)
          .padding(.horizontal, 8)
          .frame(height: 24)
          .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
          .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(needsRepair ? "Repair Chart…" : "Edit Chart…")
        .accessibilityLabel(needsRepair ? "Repair Chart…" : "Edit Chart…")
        if !isNarrow, prepared.model != nil, onApplyChart != nil, let spec {
          divider
          ForEach(NoteTableChartSpec.Kind.allCases, id: \.self) { kind in
            kindButton(kind, selected: kind == spec.kind)
          }
        }
        if prepared.model != nil {
          divider
          Button { showsData.toggle() } label: {
            Image(systemName: "tablecells")
              .font(.system(size: 11.5))
              .foregroundStyle(showsData ? ink : theme.color(.caption))
              .frame(width: 24, height: 24)
              .background(
                showsData ? ink.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
              .contentShape(RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
          .help(showsData ? "Hide Data" : "Show Data")
          .accessibilityLabel(showsData ? "Hide Data" : "Show Data")
          .accessibilityHint("Toggles the table values shown as text.")
        }
        divider
        Menu {
          Button("Show source table") { onEditTable() }
          Button("Copy as image") { copyImage() }
          Button("Copy data as CSV") { copyCSV() }
          Divider()
          Button("Remove Chart", role: .destructive) { remove() }
        } label: {
          Image(systemName: "ellipsis")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(ink)
            .frame(width: 24, height: 24)
            .contentShape(RoundedRectangle(cornerRadius: 5))
            .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5), opacity: 0.06)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .help("Chart actions")
        .accessibilityLabel("Chart actions")
      }
      .padding(3)
      .background(chrome.popoverSurface, in: RoundedRectangle(cornerRadius: 8))
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(ink.opacity(0.06), lineWidth: 1)
      }
      .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
      .opacity(isActive ? 1 : 0)
      .allowsHitTesting(isActive)
      .accessibilityHidden(isInline)
      .padding(.top, 2)
      .padding(.trailing, 4)
    }

    private var divider: some View {
      Rectangle()
        .fill(chrome.popoverSeparator)
        .frame(width: 1, height: 16)
        .padding(.horizontal, 3)
        .accessibilityHidden(true)
    }

    private func kindButton(_ kind: NoteTableChartSpec.Kind, selected: Bool) -> some View {
      Button { apply(kind) } label: {
        Image(systemName: NoteChartPanel.symbol(for: kind))
          .font(.system(size: 11.5))
          .foregroundStyle(selected ? ink : theme.color(.caption))
          .frame(width: 24, height: 24)
          .background(
            selected ? ink.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
          .contentShape(RoundedRectangle(cornerRadius: 5))
      }
      .buttonStyle(.plain)
      .help("Show as \(kind.title.lowercased()) chart")
      .accessibilityLabel("Show as \(kind.title.lowercased()) chart")
      .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var content: some View {
      if spec == nil {
        unreadable
      } else if let spec, !prepared.missing.isEmpty {
        lostColumns(spec)
      } else if let failure = prepared.failure {
        unavailableState(message: failure, row: prepared.failureRow)
      } else if showsData, prepared.model != nil {
        dataGrid(highlightedRow: nil)
      } else if let model = prepared.model {
        VStack(alignment: .leading, spacing: 8) {
          NoteChartPlot(
            model: model, height: plotHeight, compactLabels: isNarrow, plotWidth: contentWidth
          )
          .equatable()
          if let skipped = prepared.skipped.first {
            NoteChartSkippedNotice(skipped: skipped, count: prepared.skipped.count) {
              onEditTable()
            }
          }
        }
      }
    }

    private func recoveryBox<Actions: View>(
      icon: String, title: String, message: String, ghost: NoteChartPlot? = nil,
      @ViewBuilder actions: () -> Actions
    ) -> some View {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .top, spacing: 10) {
          Image(systemName: icon)
            .font(.system(size: 13))
            .foregroundStyle(signal)
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 3) {
            Text(title)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(ink)
            Text(message)
              .font(.system(size: 11.5))
              .foregroundStyle(theme.color(.textSecondary))
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        if let ghost {
          ghost
            .opacity(0.25)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) { actions() }
          VStack(alignment: .leading, spacing: 8) { actions() }
        }
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(ink.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
      .accessibilityElement(children: .contain)
    }

    private func lostColumns(_ spec: NoteTableChartSpec) -> some View {
      let names = prepared.missing.map { $0.isEmpty ? "an unnamed" : "the \($0)" }
      let repaired = prepared.repaired
      let replacements = repaired.map { fixed in
        zip([spec.categoryHeader] + spec.valueHeaders, [fixed.categoryHeader] + fixed.valueHeaders)
          .filter { $0.0 != $0.1 }.map(\.1)
      } ?? []
      return recoveryBox(
        icon: "exclamationmark.triangle",
        title: "This chart lost \(names.joined(separator: " and ")) column\(prepared.missing.count > 1 ? "s" : "")",
        message: "Your table is fine. The column was renamed or removed, so the chart has nothing to draw.",
        ghost: repaired.flatMap(ghostChart(for:))
      ) {
        if let repaired, onApplyChart != nil {
          compactButton("Use \(replacements.joined(separator: ", "))", primary: true) {
            apply(repaired, failure: "The chart couldn’t be repaired. Try again.")
          }
          .accessibilityHint("Points the chart at the closest matching column. Table cells don’t change.")
        }
        compactButton("Choose Columns…") { onEditChart() }
        compactButton("Remove Chart") { remove() }
      }
    }

    private var unreadable: some View {
      let rebuilt = NoteTableChartSpec.suggested(for: table)
      return recoveryBox(
        icon: "wrench.adjustable",
        title: "These chart settings can’t be read",
        message: "They may come from a newer Fleck or were edited outside the app. Your table wasn’t changed."
      ) {
        if let rebuilt, onApplyChart != nil {
          compactButton("Rebuild Chart", primary: true) {
            apply(rebuilt, failure: "The chart couldn’t be rebuilt. Try again.")
          }
          .accessibilityHint(
            "Creates a \(rebuilt.kind.title.lowercased()) chart of \(rebuilt.valueHeader) "
              + "by \(rebuilt.categoryHeader) from the table.")
        }
        compactButton("Choose Columns…") { onEditChart() }
        compactButton("Remove Chart") { remove() }
      }
    }

    private func ghostChart(for spec: NoteTableChartSpec) -> NoteChartPlot? {
      guard case .success(let data) = spec.data(in: table) else { return nil }
      return NoteChartPlot(
        model: NoteChartPlot.Model(spec: spec, data: data, table: table),
        height: 110, compactLabels: isNarrow, plotWidth: contentWidth)
    }

    @ViewBuilder private func compactButton(
      _ title: String, primary: Bool = false, action: @escaping () -> Void
    ) -> some View {
      if primary {
        Button(title, action: action)
          .buttonStyle(NoteDataPrimaryActionStyle())
          .accessibilityLabel(title)
      } else {
        Button(title, action: action)
          .buttonStyle(NotesSolidActionStyle(width: 0, height: 28, ink: ink, surface: ink.opacity(0.08)))
          .accessibilityLabel(title)
      }
    }

    private func apply(_ chart: NoteTableChartSpec, failure: String) {
      guard let onApplyChart else { return }
      actionFailed = onApplyChart(chart) ? nil : failure
    }

    private func apply(_ kind: NoteTableChartSpec.Kind) {
      guard var updated = spec, updated.kind != kind else { return }
      updated.kind = kind
      apply(updated, failure: "The chart type couldn’t be changed. Try again.")
    }

    private func remove() {
      actionFailed = onRemoveChart()
        ? nil : "The chart couldn’t be removed. Try again after the note finishes updating."
    }

    private func liveModel() -> NoteChartPlot.Model? {
      guard let currentTable, let spec else { return prepared.model }
      let table = currentTable()
      guard table != self.table else { return prepared.model }
      return Prepared(table: table, spec: spec).model ?? prepared.model
    }

    private func copyImage() {
      guard let model = liveModel() else { return }
      let content = NoteChartPlot(
        model: model, height: plotHeight, compactLabels: isNarrow, plotWidth: contentWidth
      )
      .frame(width: contentWidth, alignment: .leading)
      .padding(16)
      .background(theme.color(.editorOpaque))
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.colorScheme, theme.colorScheme)
      let renderer = ImageRenderer(content: content)
      renderer.scale = 2
      guard let image = renderer.nsImage else {
        actionFailed = "The chart image couldn’t be created."
        return
      }
      let pasteboard = NSPasteboard.general
      pasteboard.clearContents()
      var copied = pasteboard.writeObjects([image])
      if let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
        let png = bitmap.representation(using: .png, properties: [:])
      {
        copied = pasteboard.setData(png, forType: .png) || copied
      }
      actionFailed = copied ? nil : "The chart image couldn’t be copied."
    }

    private func copyCSV() {
      guard let model = liveModel() else { return }
      var lines = [
        csvRow([model.spec.categoryHeader] + model.data.series.map(\.name))
      ]
      for row in model.data.categories.indices {
        var cells = [model.data.categories[row]]
        for series in model.data.series {
          cells.append(
            series.values.indices.contains(row)
              ? series.values[row].map { NoteChartPlot.format($0) } ?? "" : "")
        }
        lines.append(csvRow(cells))
      }
      let pasteboard = NSPasteboard.general
      pasteboard.clearContents()
      actionFailed = pasteboard.setString(lines.joined(separator: "\n"), forType: .string)
        ? nil : "The chart data couldn’t be copied."
    }

    private func csvRow(_ cells: [String]) -> String {
      cells.map { cell in
        let escaped = cell.replacingOccurrences(of: "\"", with: "\"\"")
        return escaped.contains(",") || escaped.contains("\"") || escaped.contains("\n")
          ? "\"\(escaped)\"" : escaped
      }.joined(separator: ",")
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

    private var liveTable: NoteMarkdownTable { currentTable?() ?? table }

    private func dataGrid(highlightedRow: Int?, visibleRowLimit: Int? = nil) -> some View {
      Group {
        if liveTable.headers.isEmpty {
          Text("The source table has no columns.")
            .font(.system(size: 11))
            .foregroundStyle(theme.color(.caption))
        } else {
          NoteDataGrid(
            table: .constant(liveTable), editable: false, highlightedRow: highlightedRow,
            availableWidth: contentWidth, rowHeight: 26, headerHeight: 26, maxHeight: 260,
            visibleRowLimit: visibleRowLimit
          )
        }
      }
    }
  }

  struct NoteDataGrid: View {
    enum Cell: Hashable {
      case header(Int)
      case cell(row: Int, column: Int)

      static let headerRowID = -1

      var rowID: Int {
        switch self {
        case .header: Self.headerRowID
        case .cell(let row, _): row
        }
      }

      func tabTarget(columns: Int, rows: Int, forward: Bool) -> Self? {
        guard columns > 0 else { return nil }
        let index = switch self {
        case .header(let column): column
        case .cell(let row, let column): (row + 1) * columns + column
        }
        let next = index + (forward ? 1 : -1)
        guard next >= 0, next < (rows + 1) * columns else { return nil }
        return next < columns
          ? .header(next)
          : .cell(row: next / columns - 1, column: next % columns)
      }
    }

    struct FocusRequest: Equatable {
      struct Scope: Equatable {
        let columns: Int
        let rows: Int
      }

      let cell: Cell
      let scope: Scope
      private let id = UUID()

      func destination(matching pending: Self?, in scope: Scope?) -> Cell? {
        pending == self && scope == self.scope ? cell : nil
      }
    }

    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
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
    @State private var requestedFocus: FocusRequest?
    private let railWidth: CGFloat = 28
    private let railHeight: CGFloat = 22

    private var usesLazyEditing: Bool { editable && !showsStructureRails && !voiceOverEnabled }

    private var focusScope: FocusRequest.Scope? {
      guard usesLazyEditing else { return nil }
      return .init(columns: table.headers.count, rows: table.rows.count)
    }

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
              if usesLazyEditing {
                LazyVStack(spacing: 0) {
                  focusableRow(Cell.headerRowID) { headerRow(widths: widths) }
                    .id(Cell.headerRowID)
                  ForEach(0..<visibleRowCount, id: \.self) { row in
                    focusableRow(row) { dataRow(row, widths: widths) }
                  }
                }
              } else if editable {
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
            if let cell {
              requestedFocus = nil
              proxy.scrollTo(cell, anchor: .center)
            }
          }
          .onChange(of: focusScope) { _, scope in
            if requestedFocus?.scope != scope { requestedFocus = nil }
          }
          .onChange(of: requestedFocus) { _, request in
            if let request, let cell = request.destination(matching: requestedFocus, in: focusScope) {
              proxy.scrollTo(cell.rowID, anchor: .center)
            }
          }
          .onDisappear { requestedFocus = nil }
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

    private func focusableRow<Row: View>(
      _ row: Int, @ViewBuilder content: () -> Row
    ) -> some View {
      let request = requestedFocus.flatMap { $0.cell.rowID == row ? $0 : nil }
      return content()
        .onChange(of: request, initial: true) { _, request in
          guard let request else { return }
          DispatchQueue.main.async {
            guard let cell = request.destination(matching: requestedFocus, in: focusScope) else { return }
            focus = cell
            requestedFocus = nil
          }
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
      guard let target = cell.tabTarget(
        columns: table.headers.count, rows: table.rows.count, forward: forward
      ) else {
        requestedFocus = nil
        return .ignored
      }
      if let scope = focusScope, target.rowID != cell.rowID {
        requestedFocus = FocusRequest(cell: target, scope: scope)
      } else {
        requestedFocus = nil
        focus = target
      }
      return .handled
    }
  }
#endif
