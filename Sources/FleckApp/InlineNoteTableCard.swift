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
    let chart: NoteTableChartSpec?
    let makeChartTarget: () -> ((NoteTableChartSpec) -> Bool)?
    let onApply: (NoteMarkdownTable) -> Bool
    let onToggleMarkdown: () -> Void
    let onExitToNote: () -> Void
    let onHeight: (CGFloat) -> Void
    let onChromeVisible: (Bool) -> Void
    let onTableFrame: (CGRect) -> Void

    @State private var activeCell: InlineNoteTableCell?
    @State private var hovering = false
    @State private var hoverRow: Int?
    @State private var hoverColumn: Int?
    @State private var gripRow: Int?
    @State private var menuColumn: Int?
    @State private var failure: String?
    @State private var fallback: (cell: InlineNoteTableCell, text: String)?
    @State private var chartTarget: ((NoteTableChartSpec) -> Bool)?
    @State private var chartPreset: NoteTableChartSpec?
    @State private var handle = InlineTableCellFieldHandle()
    @FleckReduceMotion private var reduceMotion

    private let metrics: InlineNoteTableMetrics

    init(
      table: NoteMarkdownTable, width: CGFloat, theme: FleckThemeSnapshot,
      chrome: NotesSolidChrome, isEnabled: Bool, showsMarkdown: Bool, canCreateChart: Bool,
      chart: NoteTableChartSpec?, makeChartTarget: @escaping () -> ((NoteTableChartSpec) -> Bool)?,
      onApply: @escaping (NoteMarkdownTable) -> Bool,
      onToggleMarkdown: @escaping () -> Void,
      onExitToNote: @escaping () -> Void,
      onHeight: @escaping (CGFloat) -> Void,
      onChromeVisible: @escaping (Bool) -> Void,
      onTableFrame: @escaping (CGRect) -> Void
    ) {
      self.table = table
      self.width = width
      self.theme = theme
      self.chrome = chrome
      self.isEnabled = isEnabled
      self.showsMarkdown = showsMarkdown
      self.canCreateChart = canCreateChart
      self.chart = chart
      self.makeChartTarget = makeChartTarget
      self.onApply = onApply
      self.onToggleMarkdown = onToggleMarkdown
      self.onExitToNote = onExitToNote
      self.onHeight = onHeight
      self.onChromeVisible = onChromeVisible
      self.onTableFrame = onTableFrame
      metrics = InlineNoteTableMetrics(
        table: table,
        availableWidth: InlineNoteTableLayoutMetrics.availableTableWidth(for: width)
      )
    }

    private var style: InlineNoteTableStyle { InlineNoteTableStyle(theme: theme, chrome: chrome) }

    private var isChromeVisible: Bool { hovering || activeCell != nil || chartTarget != nil }

    private var canChart: Bool { isEnabled && canCreateChart && table.headers.count >= 2 }

    private var tableHeight: CGFloat {
      InlineNoteTableLayoutMetrics.headerHeight
        + CGFloat(table.rows.count) * InlineNoteTableLayoutMetrics.rowHeight
    }

    var body: some View {
      let style = self.style
      VStack(alignment: .leading, spacing: 0) {
        if showsMarkdown {
          markdownChrome(style)
        } else {
          chromeBand(style)
          tableSection(style)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
        }
      }
      .frame(width: width, alignment: .leading)
      .coordinateSpace(.named(Self.cardSpace))
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.colorScheme, theme.colorScheme)
      .onChange(of: table) { _, _ in
        fallback = nil
        failure = nil
      }
      .onAppear { onChromeVisible(isChromeVisible) }
      .onChange(of: isChromeVisible) { _, visible in onChromeVisible(visible) }
      .onHover { isHovering in
        hovering = isHovering
        if !isHovering {
          hoverRow = nil
          hoverColumn = nil
          gripRow = nil
          menuColumn = nil
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Table")
      .accessibilityActions {
        if !showsMarkdown {
          if canChart {
            Button("Chart…") {
              commitPendingEdit()
              openChart(column: nil)
            }
          }
          if isEnabled, table.rows.count < NoteDataMetrics.maxRows {
            Button("Add Row") { addRow(focusColumn: nil) }
          }
          if isEnabled, table.headers.count < NoteDataMetrics.maxColumns {
            Button("Add Column") { addColumn() }
          }
          Button("Edit Markdown") {
            commitPendingEdit()
            onToggleMarkdown()
          }
          Button("Copy as Markdown") { copyMarkdown() }
          Button("Copy as CSV") { copyCSV() }
        }
      }
    }

    private static let cardSpace = "InlineNoteTableCard"

    private func chromeBand(_ style: InlineNoteTableStyle) -> some View {
      hoverBar(style)
        .frame(
          width: InlineNoteTableLayoutMetrics.leadingGutter + metrics.tableWidth, alignment: .trailing
        )
        .frame(width: width, alignment: .leading)
        .frame(height: InlineNoteTableLayoutMetrics.barStrip, alignment: .bottom)
        .opacity(isChromeVisible ? 1 : 0)
        .allowsHitTesting(isChromeVisible)
        .accessibilityHidden(!isChromeVisible)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isChromeVisible)
    }

    private func tableSection(_ style: InlineNoteTableStyle) -> some View {
      VStack(alignment: .leading, spacing: 0) {
        Color.clear
          .frame(height: InlineNoteTableLayoutMetrics.topReserve)
          .allowsHitTesting(false)
        tableStack(style)
        notice(style)
      }
    }

    private func tableStack(_ style: InlineNoteTableStyle) -> some View {
      VStack(alignment: .leading, spacing: 0) {
        tableGrid(style)
        bottomStrip(style)
      }
      .padding(.leading, InlineNoteTableLayoutMetrics.leadingGutter)
      .background {
        GeometryReader { proxy in
          let frame = proxy.frame(in: .named(Self.cardSpace))
          Color.clear
            .onAppear { onTableFrame(frame) }
            .onChange(of: frame) { _, next in onTableFrame(next) }
        }
      }
    }

    private func bottomStrip(_ style: InlineNoteTableStyle) -> some View {
      ZStack(alignment: .topLeading) {
        if activeCell == nil {
          addRowRail(style).padding(.top, InlineNoteTableLayoutMetrics.railGap)
        } else {
          hintRow(style)
        }
      }
      .frame(
        width: metrics.tableWidth, height: InlineNoteTableLayoutMetrics.bottomReserve,
        alignment: .topLeading
      )
    }

    private func tableGrid(_ style: InlineNoteTableStyle) -> some View {
      let grid = VStack(alignment: .leading, spacing: 0) {
        headerRow(style)
        ForEach(table.rows.indices, id: \.self) { row in
          bodyRow(row, style)
        }
      }
      .frame(width: metrics.tableWidth, alignment: .leading)
      .overlay(alignment: .topTrailing) {
        addColumnRail(style)
          .offset(
            x: InlineNoteTableLayoutMetrics.railGap + InlineNoteTableLayoutMetrics.railThickness)
      }
      let available = InlineNoteTableLayoutMetrics.availableTableWidth(for: width)
      if metrics.tableWidth > available {
        return AnyView(
          ScrollView(.horizontal) {
            grid
          }
          .scrollIndicators(.hidden)
          .frame(width: available, height: tableHeight, alignment: .leading)
        )
      }
      return AnyView(grid)
    }

    private func headerRow(_ style: InlineNoteTableStyle) -> some View {
      HStack(spacing: 0) {
        ForEach(table.headers.indices, id: \.self) { column in
          headerCell(column, style)
        }
      }
      .frame(height: InlineNoteTableLayoutMetrics.headerHeight)
      .overlay(alignment: .bottom) {
        Rectangle().fill(style.headerHairline).frame(height: 1).allowsHitTesting(false)
      }
    }

    private func headerCell(_ column: Int, _ style: InlineNoteTableStyle) -> some View {
      let cell = InlineNoteTableCell.header(column)
      let alignment = table.resolvedAlignment(for: column, metrics: metrics)
      let isEditing = activeCell == cell
      let showsChevron = (hovering && hoverColumn == column) || menuColumn == column || isEditing
      return ZStack {
        if isEditing {
          cellEditor(cell, alignment: alignment, style: style)
        } else {
          Text(displayText(cell))
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(style.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.leading, InlineNoteTableLayoutMetrics.cellPadding)
            .padding(
              .trailing,
              showsChevron
                ? InlineNoteTableLayoutMetrics.cellPadding + InlineNoteTableLayoutMetrics.chevronSlot
                : InlineNoteTableLayoutMetrics.cellPadding
            )
            .frame(
              width: metrics.columnWidths[column],
              height: InlineNoteTableLayoutMetrics.headerHeight,
              alignment: InlineNoteTableMetrics.swiftUIAlignment(alignment)
            )
            .contentShape(Rectangle())
            .onTapGesture { beginEditing(cell) }
        }
      }
      .frame(width: metrics.columnWidths[column], height: InlineNoteTableLayoutMetrics.headerHeight)
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Header \(column + 1), \(headerName(column))")
      .accessibilityValue(displayText(cell))
      .accessibilityActions {
        if isEnabled {
          Button("Sort Low to High") { sort(column: column, ascending: true) }
          Button("Sort High to Low") { sort(column: column, ascending: false) }
          Button("Align Left") { align(column: column, to: .leading) }
          Button("Align Center") { align(column: column, to: .center) }
          Button("Align Right") { align(column: column, to: .trailing) }
          if table.headers.count < NoteDataMetrics.maxColumns {
            Button("Insert Column Left") { insertColumn(at: column) }
            Button("Insert Column Right") { insertColumn(at: column + 1) }
          }
          if canChart {
            Button("Chart This Column") {
              commitPendingEdit()
              openChart(column: column)
            }
          }
          if table.headers.count > 1, !columnUsedByChart(column) {
            Button("Delete Column") { deleteColumn(column) }
          }
        }
      }
      .overlay(alignment: .trailing) {
        headerMenu(column, style)
          .padding(.trailing, 2)
          .opacity(showsChevron ? 1 : 0)
          .allowsHitTesting(showsChevron)
          .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: showsChevron)
          .onHover { isInside in
            if isInside {
              menuColumn = column
            } else if menuColumn == column {
              menuColumn = nil
            }
          }
      }
      .onHover { isInside in
        if isInside {
          hoverColumn = column
        } else if hoverColumn == column {
          hoverColumn = nil
        }
      }
    }

    private func bodyRow(_ row: Int, _ style: InlineNoteTableStyle) -> some View {
      let hovered = hoverRow == row
      return HStack(spacing: 0) {
        ForEach(table.headers.indices, id: \.self) { column in
          bodyCell(row: row, column: column, style)
        }
      }
      .frame(height: InlineNoteTableLayoutMetrics.rowHeight)
      .background(hovered ? style.rowHover : Color.clear)
      .overlay(alignment: .bottom) {
        Rectangle().fill(style.rowHairline).frame(height: 1).allowsHitTesting(false)
      }
      .overlay(alignment: .leading) {
        Color.clear
          .frame(width: InlineNoteTableLayoutMetrics.leadingGutter, height: InlineNoteTableLayoutMetrics.rowHeight)
          .offset(x: -InlineNoteTableLayoutMetrics.leadingGutter)
          .contentShape(Rectangle())
          .onHover { setRowHover(row, $0) }
      }
      .overlay(alignment: .leading) {
        if hovered || gripRow == row { rowMenu(row, style).offset(x: -24) }
      }
      .onHover { setRowHover(row, $0) }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Row \(row + 1)")
      .accessibilityActions {
        if table.rows.count < NoteDataMetrics.maxRows {
          Button("Insert Row Above") { insertRow(at: row, below: false) }
          Button("Insert Row Below") { insertRow(at: row, below: true) }
        }
        if row > 0 { Button("Move Up") { moveRow(row, by: -1) } }
        if row + 1 < table.rows.count { Button("Move Down") { moveRow(row, by: 1) } }
        Button("Delete Row") { deleteRow(row) }
      }
    }

    private func bodyCell(row: Int, column: Int, _ style: InlineNoteTableStyle) -> some View {
      let cell = InlineNoteTableCell.body(row: row, column: column)
      let alignment = table.resolvedAlignment(for: column, metrics: metrics)
      let font = column == 0
        ? Font.system(size: 13.5, weight: .medium).monospacedDigit()
        : Font.system(size: 13.5, weight: .regular).monospacedDigit()
      return ZStack {
        if activeCell == cell {
          cellEditor(cell, alignment: alignment, style: style)
        } else {
          Text(displayText(cell))
            .font(font)
            .foregroundStyle(style.ink)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, InlineNoteTableLayoutMetrics.cellPadding)
            .frame(
              width: metrics.columnWidths[column],
              height: InlineNoteTableLayoutMetrics.rowHeight,
              alignment: InlineNoteTableMetrics.swiftUIAlignment(alignment)
            )
            .contentShape(Rectangle())
            .onTapGesture { beginEditing(cell) }
        }
      }
      .frame(width: metrics.columnWidths[column], height: InlineNoteTableLayoutMetrics.rowHeight)
      .accessibilityElement(children: .contain)
      .accessibilityLabel(cellAccessibilityLabel(cell))
    }

    private func cellEditor(
      _ cell: InlineNoteTableCell, alignment: NoteMarkdownTable.Alignment,
      style: InlineNoteTableStyle
    ) -> some View {
      let column = cell.column
      let font = column == 0
        ? NSFont.monospacedDigitSystemFont(ofSize: 13.5, weight: .medium)
        : NSFont.monospacedDigitSystemFont(ofSize: 13.5, weight: .regular)
      return InlineNoteTableCellEditor(
        text: displayText(cell),
        font: font,
        ink: theme.nsColor(.textPrimary),
        alignment: InlineNoteTableMetrics.nsAlignment(alignment),
        handle: handle,
        cell: cell,
        onCommit: { text in finishEditing(cell, text: text, advance: nil) },
        onTab: { forward in finishEditing(cell, text: nil, advance: forward ? .tab : .backtab) },
        onReturn: { finishEditing(cell, text: nil, advance: .returnKey) },
        onEscape: { finishEditing(cell, text: nil, advance: .escape) }
      )
      .padding(.horizontal, 3)
      .frame(
        width: metrics.columnWidths[column] - 6,
        height: (cell.row == nil
          ? InlineNoteTableLayoutMetrics.headerHeight : InlineNoteTableLayoutMetrics.rowHeight) - 6
      )
      .background(style.focusFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
          .strokeBorder(style.focusInk, lineWidth: 1.5)
          .allowsHitTesting(false)
      }
      .accessibilityLabel("Editing \(cellName(cell))")
    }

    private func hoverBar(_ style: InlineNoteTableStyle) -> some View {
      HStack(spacing: 2) {
        tableMenu(style)
        Rectangle().fill(style.barSeparator).frame(width: 1, height: 16)
        chartButton(style)
        iconButton("Edit Markdown", symbol: "chevron.left.forwardslash.chevron.right", style: style) {
          commitPendingEdit()
          onToggleMarkdown()
        }
        moreMenu(style)
      }
      .padding(3)
      .background(style.barSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(style.barBorder, lineWidth: 1)
          .allowsHitTesting(false)
      }
      .shadow(color: .black.opacity(0.18), radius: 9, y: 4)
      .fixedSize()
    }

    private func tableMenu(_ style: InlineNoteTableStyle) -> some View {
      Menu {
        Button("Insert Row Above") { insertRow(below: false) }
          .disabled(!isEnabled || table.rows.count >= NoteDataMetrics.maxRows)
        Button("Insert Row Below") { insertRow(below: true) }
          .disabled(!isEnabled || table.rows.count >= NoteDataMetrics.maxRows)
        Button("Add Column") { addColumn() }
          .disabled(!isEnabled || table.headers.count >= NoteDataMetrics.maxColumns)
        if !table.headers.isEmpty {
          Menu("Sort…") {
            ForEach(table.headers.indices, id: \.self) { column in
              Button("Sort by \(headerName(column))") { sort(column: column) }
            }
          }
          .disabled(!isEnabled || table.rows.count < 2)
        }
        Divider()
        Button("Show Markdown") {
          commitPendingEdit()
          onToggleMarkdown()
        }
      } label: {
        barLabel("Table", symbol: "tablecells", style: style)
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .buttonStyle(.plain)
      .fixedSize()
      .accessibilityLabel("Table")
      .help("Insert rows or columns, sort, or show the Markdown source")
    }

    private func chartButton(_ style: InlineNoteTableStyle) -> some View {
      Button {
        commitPendingEdit()
        openChart(column: nil)
      } label: {
        barLabel("Chart", symbol: "chart.bar", style: style)
      }
      .buttonStyle(.plain)
      .disabled(!canChart)
      .opacity(canChart ? 1 : 0.4)
      .accessibilityLabel("Chart")
      .help(
        canChart
          ? "Charts this table"
          : table.headers.count < 2
            ? "A table needs at least two columns before it can be charted."
            : "This table already has a chart."
      )
      .notesAnchoredPanel(
        isPresented: Binding(get: { chartTarget != nil }, set: { if !$0 { chartTarget = nil } }),
        chrome: chrome, theme: theme, nativeEdge: .bottom
      ) {
        if let chartTarget {
          NoteConfigurePanel(
            table: table, spec: nil, preset: chartPreset,
            width: max(300, min(680, width)),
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

    private func moreMenu(_ style: InlineNoteTableStyle) -> some View {
      Menu {
        Button("Copy as Markdown") { copyMarkdown() }
        Button("Copy as CSV") { copyCSV() }
      } label: {
        Image(systemName: "ellipsis")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(style.secondary)
          .frame(width: 26, height: 26)
          .contentShape(RoundedRectangle(cornerRadius: 6))
          .fleckHoverFill(in: RoundedRectangle(cornerRadius: 6), opacity: 0.06)
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .buttonStyle(.plain)
      .fixedSize()
      .accessibilityLabel("Table options")
      .help("Copy this table")
    }

    private func barLabel(_ title: String, symbol: String, style: InlineNoteTableStyle) -> some View {
      HStack(spacing: 5) {
        Image(systemName: symbol)
          .font(.system(size: 11, weight: .medium))
        Text(title)
          .font(.system(size: 12, weight: .medium))
      }
      .foregroundStyle(style.secondary)
      .padding(.horizontal, 8)
      .frame(height: 26)
      .contentShape(RoundedRectangle(cornerRadius: 6))
      .fleckHoverFill(in: RoundedRectangle(cornerRadius: 6), opacity: 0.06)
    }

    private func iconButton(
      _ label: String, symbol: String, style: InlineNoteTableStyle, action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        Image(systemName: symbol)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(style.secondary)
          .frame(width: 26, height: 26)
          .contentShape(RoundedRectangle(cornerRadius: 6))
          .fleckHoverFill(in: RoundedRectangle(cornerRadius: 6), opacity: 0.06)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(label)
      .help(label == "Edit Markdown" ? "Shows the table's Markdown source" : label)
    }

    private func headerMenu(_ column: Int, _ style: InlineNoteTableStyle) -> some View {
      let chartColumn = canChart
      return Menu {
        Text("\(headerName(column)) column")
        Button("Sort Low to High") { sort(column: column, ascending: true) }
          .disabled(!isEnabled)
        Button("Sort High to Low") { sort(column: column, ascending: false) }
          .disabled(!isEnabled)
        Menu("Align") {
          Button("Left") { align(column: column, to: .leading) }
          Button("Center") { align(column: column, to: .center) }
          Button("Right") { align(column: column, to: .trailing) }
        }
        .disabled(!isEnabled)
        Divider()
        Button("Insert Column Left") { insertColumn(at: column) }
          .disabled(!isEnabled || table.headers.count >= NoteDataMetrics.maxColumns)
        Button("Insert Column Right") { insertColumn(at: column + 1) }
          .disabled(!isEnabled || table.headers.count >= NoteDataMetrics.maxColumns)
        if chartColumn {
          Button("Chart This Column") {
            commitPendingEdit()
            openChart(column: column)
          }
        }
        Divider()
        Button("Delete Column", role: .destructive) { deleteColumn(column) }
          .disabled(!isEnabled || table.headers.count <= 1 || columnUsedByChart(column))
      } label: {
        Image(systemName: "chevron.down")
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(style.secondary)
          .frame(width: 12, height: 16)
          .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .buttonStyle(.plain)
      .accessibilityLabel("Column \(column + 1) options")
      .help("Column options for \(headerName(column))")
    }

    private func rowMenu(_ row: Int, _ style: InlineNoteTableStyle) -> some View {
      Menu {
        Button("Insert Row Above") { insertRow(at: row, below: false) }
          .disabled(table.rows.count >= NoteDataMetrics.maxRows)
        Button("Insert Row Below") { insertRow(at: row, below: true) }
          .disabled(table.rows.count >= NoteDataMetrics.maxRows)
        Divider()
        Button("Move Up") { moveRow(row, by: -1) }
          .disabled(row == 0)
        Button("Move Down") { moveRow(row, by: 1) }
          .disabled(row + 1 >= table.rows.count)
        Divider()
        Button("Delete Row", role: .destructive) { deleteRow(row) }
      } label: {
        grip(style)
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .buttonStyle(.plain)
      .accessibilityLabel("Row \(row + 1) actions")
      .help("Row actions")
      .onHover { isInside in
        if isInside {
          gripRow = row
        } else if gripRow == row {
          gripRow = nil
        }
      }
    }

    private func grip(_ style: InlineNoteTableStyle) -> some View {
      VStack(spacing: 2.5) {
        ForEach(0..<3, id: \.self) { _ in
          HStack(spacing: 3) {
            Circle().fill(style.secondary).frame(width: 2, height: 2)
            Circle().fill(style.secondary).frame(width: 2, height: 2)
          }
        }
      }
      .frame(width: 18, height: 18)
      .contentShape(RoundedRectangle(cornerRadius: 5))
      .background(style.gripSurface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5), opacity: 0.08)
    }

    private func addColumnRail(_ style: InlineNoteTableStyle) -> some View {
      Button {
        addColumn()
      } label: {
        rail(width: InlineNoteTableLayoutMetrics.railThickness, height: tableHeight, style: style)
      }
      .buttonStyle(.plain)
      .disabled(!isEnabled)
      .opacity(isChromeVisible ? 1 : 0)
      .allowsHitTesting(isChromeVisible)
      .accessibilityHidden(!isChromeVisible)
      .accessibilityLabel("Add Column")
      .help("Add a column at the end of the table")
    }

    private func addRowRail(_ style: InlineNoteTableStyle) -> some View {
      Button {
        addRow(focusColumn: nil)
      } label: {
        rail(
          width: metrics.tableWidth,
          height: InlineNoteTableLayoutMetrics.railThickness, style: style
        )
      }
      .buttonStyle(.plain)
      .disabled(!isEnabled)
      .opacity(isChromeVisible ? 1 : 0)
      .allowsHitTesting(isChromeVisible)
      .accessibilityHidden(!isChromeVisible)
      .accessibilityLabel("Add Row")
      .help("Add a row at the end of the table")
    }

    private func rail(width: CGFloat, height: CGFloat, style: InlineNoteTableStyle) -> some View {
      ZStack {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .strokeBorder(style.railStroke, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
          .allowsHitTesting(false)
        Image(systemName: "plus")
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(style.secondary)
      }
      .frame(width: width, height: height)
      .contentShape(Rectangle())
      .fleckHoverFill(in: RoundedRectangle(cornerRadius: 4), opacity: 0.06)
    }

    private func hintRow(_ style: InlineNoteTableStyle) -> some View {
      HStack(spacing: 12) {
        hint("Tab", "next cell", style)
        hint("↩", "next row", style)
      }
      .padding(.top, 3)
      .frame(
        width: metrics.tableWidth, height: InlineNoteTableLayoutMetrics.bottomReserve,
        alignment: .topLeading
      )
    }

    private func hint(_ key: String, _ title: String, _ style: InlineNoteTableStyle) -> some View {
      HStack(spacing: 4) {
        Text(key)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(style.secondary)
          .padding(.horizontal, 5)
          .padding(.vertical, 1)
          .overlay {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .strokeBorder(style.keycapBorder, lineWidth: 1)
          }
        Text(title)
          .font(.system(size: 11))
          .foregroundStyle(style.secondary)
      }
      .accessibilityElement(children: .combine)
      .accessibilityLabel("\(key): \(title)")
    }

    @ViewBuilder
    private func notice(_ style: InlineNoteTableStyle) -> some View {
      if let text = failure ?? (isEnabled ? nil : "Editing is unavailable in this note.") {
        Text(text)
          .font(.system(size: 11))
          .foregroundStyle(failure == nil ? style.secondary : style.error)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.leading, InlineNoteTableLayoutMetrics.leadingGutter)
          .padding(.top, 6)
      }
    }

    private func markdownChrome(_ style: InlineNoteTableStyle) -> some View {
      HStack(spacing: 0) {
        Spacer(minLength: 0)
        iconButton("Show Grid", symbol: "chevron.left.forwardslash.chevron.right", style: style) {
          onToggleMarkdown()
        }
        .padding(3)
        .background(style.barSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(style.barBorder, lineWidth: 1)
            .allowsHitTesting(false)
        }
        .padding(.trailing, InlineNoteTableLayoutMetrics.trailingReserve)
      }
      .frame(height: 34)
    }

    private func displayText(_ cell: InlineNoteTableCell) -> String {
      if let fallback, fallback.cell == cell { return fallback.text }
      return table.value(at: cell)
    }

    private func setRowHover(_ row: Int, _ isInside: Bool) {
      if isInside {
        hoverRow = row
      } else if hoverRow == row, gripRow != row {
        hoverRow = nil
      }
    }

    private func headerName(_ column: Int) -> String {
      guard table.headers.indices.contains(column),
        !table.headers[column].isEmpty
      else { return "Column \(column + 1)" }
      return table.headers[column]
    }

    private func cellAccessibilityLabel(_ cell: InlineNoteTableCell) -> String {
      let base = "Row \((cell.row ?? 0) + 1), column \(cell.column + 1), \(headerName(cell.column))"
      let text = displayText(cell)
      return text.isEmpty ? base : "\(base): \(text)"
    }

    private func cellName(_ cell: InlineNoteTableCell) -> String {
      switch cell {
      case .header(let column): return "header \(column + 1)"
      case .body(let row, let column): return "row \(row + 1), column \(column + 1)"
      }
    }

    private enum Advance {
      case tab
      case backtab
      case returnKey
      case escape
    }

    private func beginEditing(_ cell: InlineNoteTableCell) {
      guard isEnabled, !showsMarkdown else { return }
      if activeCell == cell { return }
      commitPendingEdit()
      failure = nil
      if fallback?.cell != cell { fallback = nil }
      activeCell = cell
    }

    @discardableResult
    private func takePendingEdit() -> NoteMarkdownTable {
      guard let cell = activeCell, !handle.isCommitting else { return table }
      handle.isCommitting = true
      let text = handle.cell == cell ? handle.currentText : table.value(at: cell)
      activeCell = nil
      handle.relinquish()
      defer { handle.isCommitting = false }
      guard text != table.value(at: cell), let updated = table.settingValue(text, at: cell) else {
        return table
      }
      return updated
    }

    @discardableResult
    private func commitPendingEdit() -> NoteMarkdownTable {
      let base = takePendingEdit()
      return base == table ? base : commit(base)
    }

    @discardableResult
    private func commit(_ updated: NoteMarkdownTable) -> NoteMarkdownTable {
      guard onApply(updated) else {
        failure = "This change couldn't be saved. The note may have changed."
        return table
      }
      failure = nil
      fallback = nil
      return updated
    }

    private func finishEditing(
      _ cell: InlineNoteTableCell, text: String?, advance: Advance?
    ) {
      guard activeCell == cell, !handle.isCommitting else { return }
      handle.isCommitting = true
      let typed = text ?? (handle.cell == cell ? handle.currentText : table.value(at: cell))
      activeCell = nil
      handle.relinquish()
      handle.isCommitting = false
      let changes = typed != table.value(at: cell)
      if changes, let updated = table.settingValue(typed, at: cell) {
        if commit(updated) == updated {
          fallback = nil
        } else {
          fallback = (cell, typed)
        }
      }
      switch advance {
      case .tab:
        focusNeighbor(of: cell, forward: true)
      case .backtab:
        focusNeighbor(of: cell, forward: false)
      case .returnKey:
        returnToNextRow(after: cell)
      case .escape:
        fallback = nil
        onExitToNote()
      case nil:
        break
      }
    }

    private func focusNeighbor(of cell: InlineNoteTableCell, forward: Bool) {
      let columns = table.headers.count
      guard columns > 0 else { return }
      let index = cell.row.map { ($0 + 1) * columns + cell.column } ?? cell.column
      let total = (table.rows.count + 1) * columns
      var next = index + (forward ? 1 : -1)
      if next < 0 { next = total - 1 }
      if next >= total { next = 0 }
      let target: InlineNoteTableCell = next < columns
        ? .header(next)
        : .body(row: next / columns - 1, column: next % columns)
      DispatchQueue.main.async { activeCell = target }
    }

    private func returnToNextRow(after cell: InlineNoteTableCell) {
      guard let row = cell.row else {
        if let first = table.rows.indices.first {
          let target = InlineNoteTableCell.body(row: first, column: cell.column)
          DispatchQueue.main.async { activeCell = target }
        } else {
          addRow(focusColumn: cell.column)
        }
        return
      }
      if row + 1 < table.rows.count {
        let target = InlineNoteTableCell.body(row: row + 1, column: cell.column)
        DispatchQueue.main.async { activeCell = target }
      } else {
        addRow(focusColumn: cell.column)
      }
    }

    private func insertRow(below: Bool) {
      let row = hoverRow ?? activeCell?.row ?? max(table.rows.count - 1, 0)
      insertRow(at: row, below: below)
    }

    private func insertRow(at row: Int, below: Bool) {
      let base = takePendingEdit()
      guard let updated = InlineNoteTableEdit.insertingRow(in: base, aboveOrBelow: row, below: below)
      else {
        failure = "This table already has the most rows it supports."
        return
      }
      commit(updated)
    }

    private func addRow(focusColumn: Int?) {
      let base = takePendingEdit()
      guard let updated = InlineNoteTableEdit.insertingRow(
        in: base, aboveOrBelow: base.rows.count - 1, below: true)
      else {
        failure = "This table already has the most rows it supports."
        return
      }
      guard commit(updated) == updated else { return }
      if let focusColumn {
        let target = InlineNoteTableCell.body(
          row: base.rows.count,
          column: min(max(focusColumn, 0), updated.headers.count - 1)
        )
        DispatchQueue.main.async { activeCell = target }
      }
    }

    private func deleteRow(_ row: Int) {
      let base = takePendingEdit()
      guard let updated = InlineNoteTableEdit.removingRow(in: base, at: row) else {
        failure = "A table needs at least one row."
        return
      }
      commit(updated)
    }

    private func moveRow(_ row: Int, by offset: Int) {
      let base = takePendingEdit()
      guard let updated = InlineNoteTableEdit.movingRow(in: base, at: row, by: offset) else {
        return
      }
      commit(updated)
    }

    private func addColumn() {
      let base = takePendingEdit()
      guard let updated = InlineNoteTableEdit.insertingColumn(
        in: base, at: base.headers.count, title: InlineNoteTableEdit.uniqueColumnTitle(in: base))
      else {
        failure = "This table already has the most columns it supports."
        return
      }
      commit(updated)
    }

    private func insertColumn(at index: Int) {
      let base = takePendingEdit()
      guard let updated = InlineNoteTableEdit.insertingColumn(
        in: base, at: index, title: InlineNoteTableEdit.uniqueColumnTitle(in: base))
      else {
        failure = "This table already has the most columns it supports."
        return
      }
      commit(updated)
    }

    private func deleteColumn(_ column: Int) {
      let base = takePendingEdit()
      guard let updated = InlineNoteTableEdit.removingColumn(in: base, at: column) else {
        failure = "A table needs at least one column."
        return
      }
      commit(updated)
    }

    private func sort(column: Int, ascending: Bool = true) {
      let base = takePendingEdit()
      guard let updated = InlineNoteTableEdit.sorting(base, by: column, ascending: ascending) else {
        return
      }
      commit(updated)
    }

    private func align(column: Int, to alignment: NoteMarkdownTable.Alignment) {
      let base = takePendingEdit()
      guard let updated = InlineNoteTableEdit.aligning(base, column: column, to: alignment),
        commit(updated) == updated
      else { return }
    }

    private func columnUsedByChart(_ column: Int) -> Bool {
      guard let chart, table.headers.indices.contains(column) else { return false }
      let header = table.headers[column]
      return chart.categoryHeader == header || chart.valueHeaders.contains(header)
    }

    private func openChart(column: Int?) {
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

    private func copyMarkdown() {
      let base = commitPendingEdit()
      guard let markdown = base.markdown(lineEnding: "\n") else { return }
      let pasteboard = NSPasteboard.general
      pasteboard.clearContents()
      pasteboard.setString(markdown, forType: .string)
    }

    private func copyCSV() {
      let base = commitPendingEdit()
      let pasteboard = NSPasteboard.general
      pasteboard.clearContents()
      pasteboard.setString(InlineNoteTableEdit.csv(base), forType: .string)
    }
  }

  struct InlineNoteTableStyle {
    let ink: Color
    let secondary: Color
    let headerHairline: Color
    let rowHairline: Color
    let rowHover: Color
    let focusInk: Color
    let focusFill: Color
    let railStroke: Color
    let keycapBorder: Color
    let gripSurface: Color
    let barSurface: Color
    let barBorder: Color
    let barSeparator: Color
    let error: Color

    init(theme: FleckThemeSnapshot, chrome: NotesSolidChrome) {
      let ink = theme.color(.textPrimary)
      let contrast = theme.increasedContrast
      self.ink = ink
      secondary = theme.color(.caption)
      headerHairline = ink.opacity(contrast ? 0.28 : 0.13)
      rowHairline = ink.opacity(contrast ? 0.16 : 0.07)
      rowHover = ink.opacity(contrast ? 0.08 : 0.03)
      focusInk = ink.opacity(0.85)
      focusFill = ink.opacity(contrast ? 0.08 : 0.04)
      railStroke = ink.opacity(contrast ? 0.3 : 0.13)
      keycapBorder = ink.opacity(contrast ? 0.34 : 0.16)
      gripSurface = ink.opacity(contrast ? 0.1 : 0.05)
      barSurface = chrome.popoverSurface
      barBorder = chrome.popoverOutline
      barSeparator = ink.opacity(contrast ? 0.28 : 0.13)
      error = theme.color(.error)
    }
  }

  extension InlineNoteTableMetrics {
    static func swiftUIAlignment(_ alignment: NoteMarkdownTable.Alignment) -> Alignment {
      switch alignment {
      case .center: return .center
      case .trailing: return .trailing
      default: return .leading
      }
    }

    static func nsAlignment(_ alignment: NoteMarkdownTable.Alignment) -> NSTextAlignment {
      switch alignment {
      case .center: return .center
      case .trailing: return .right
      default: return .left
      }
    }
  }
#endif
