#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  @MainActor
  final class InlineNoteFlushScheduler {
    private var pending: DispatchWorkItem?
    var enqueue: (TimeInterval, DispatchWorkItem) -> Void = { delay, item in
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) {
      pending?.cancel()
      let item = DispatchWorkItem(block: work)
      pending = item
      enqueue(delay, item)
    }

    func cancel() {
      pending?.cancel()
      pending = nil
    }
  }

  @MainActor
  final class InlineNoteTableSession {
    let flusher = InlineNoteFlushScheduler()
    var noteTable: NoteMarkdownTable?
    var baseTable: NoteMarkdownTable?
    var shownTable: NoteMarkdownTable?
    var flushedTable: NoteMarkdownTable?
    var hasDraft = false
    var hasUnsavedDraft: Bool { hasDraft && shownTable != flushedTable }
    var isFlushing = false
    var flush: (() -> Void)?
    var metrics = InlineNoteTableMetrics.Cache()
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
    let chart: NoteTableChartSpec?
    let makeChartTarget: () -> ((NoteTableChartSpec) -> Bool)?
    let onApply: (NoteMarkdownTable) -> Bool
    let onDeleteTable: () -> Bool
    let onToggleMarkdown: () -> Void
    let onExitToNote: () -> Void
    let onHeight: (CGFloat) -> Void
    let onChromeVisible: (Bool) -> Void
    let onTableFrame: (CGRect) -> Void
    let session: InlineNoteTableSession

    @State private var activeCell: InlineNoteTableCell?
    @State private var hovering = false
    @State private var hoverRow: Int?
    @State private var hoverColumn: Int?
    @State private var gripRow: Int?
    @State private var menuColumn: Int?
    @State private var failure: String?
    @State private var chartTarget: ((NoteTableChartSpec) -> Bool)?
    @State private var chartPreset: NoteTableChartSpec?
    @State private var draft: NoteMarkdownTable?
    @State private var handle = InlineTableCellFieldHandle()
    @FleckReduceMotion private var reduceMotion

    private typealias Footer = InlineNoteTableLayoutMetrics.Footer
    private let availableWidth: CGFloat
    private var flusher: InlineNoteFlushScheduler { session.flusher }

    init(
      table: NoteMarkdownTable, width: CGFloat, theme: FleckThemeSnapshot,
      chrome: NotesSolidChrome, isEnabled: Bool, showsMarkdown: Bool, canCreateChart: Bool,
      chart: NoteTableChartSpec?, makeChartTarget: @escaping () -> ((NoteTableChartSpec) -> Bool)?,
      onApply: @escaping (NoteMarkdownTable) -> Bool,
      onDeleteTable: @escaping () -> Bool,
      onToggleMarkdown: @escaping () -> Void,
      onExitToNote: @escaping () -> Void,
      onHeight: @escaping (CGFloat) -> Void,
      onChromeVisible: @escaping (Bool) -> Void,
      onTableFrame: @escaping (CGRect) -> Void,
      session: InlineNoteTableSession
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
      self.onDeleteTable = onDeleteTable
      self.onToggleMarkdown = onToggleMarkdown
      self.onExitToNote = onExitToNote
      self.onHeight = onHeight
      self.onChromeVisible = onChromeVisible
      self.onTableFrame = onTableFrame
      self.session = session
      availableWidth = InlineNoteTableLayoutMetrics.availableTableWidth(for: width)
    }

    private var style: InlineNoteTableStyle { InlineNoteTableStyle(theme: theme, chrome: chrome) }

    private var isChromeVisible: Bool { hovering || activeCell != nil || chartTarget != nil }

    private var canChart: Bool { isEnabled && canCreateChart && displayed.headers.count >= 2 }

    private var displayed: NoteMarkdownTable { draft ?? table }

    var body: some View {
      let style = self.style
      VStack(alignment: .leading, spacing: 0) {
        if showsMarkdown {
          markdownChrome(style)
        } else {
          let metrics = session.metrics.resolve(
            base: table, draft: draft, availableWidth: availableWidth
          )
          tableSection(style, metrics)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
        }
      }
      .frame(width: width, alignment: .leading)
      .coordinateSpace(.named(Self.cardSpace))
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.colorScheme, theme.colorScheme)
      .onChange(of: table) { _, next in
        failure = nil
        rebase(onto: next)
        if draft == next {
          setDraft(nil)
        } else if draft != nil, draft != session.flushedTable {
          scheduleFlush(after: 0.05)
        }
        session.shownTable = draft ?? next
      }
      .onAppear {
        session.baseTable = table
        session.shownTable = displayed
        session.flush = { flushDraft() }
        onChromeVisible(isChromeVisible)
      }
      .onDisappear { session.flush = nil }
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
              guard flushDraft() else { return }
              openChart(column: nil)
            }
          }
          if isEnabled, displayed.rows.count < NoteDataMetrics.maxRows {
            Button("Add Row") { addRow(focusColumn: nil) }
          }
          if isEnabled, displayed.headers.count < NoteDataMetrics.maxColumns {
            Button("Add Column") { addColumn() }
          }
          Button("Edit Markdown") { showMarkdown() }
          Button("Copy as Markdown") { copyMarkdown() }
          Button("Copy as CSV") { copyCSV() }
          Button("Delete Table") { deleteTable() }
        }
      }
    }

    private static let cardSpace = "InlineNoteTableCard"

    private func tableSection(
      _ style: InlineNoteTableStyle, _ metrics: InlineNoteTableMetrics
    ) -> some View {
      VStack(alignment: .leading, spacing: 0) {
        Color.clear
          .frame(height: InlineNoteTableLayoutMetrics.topReserve)
          .allowsHitTesting(false)
        tableStack(style, metrics)
        notice(style)
      }
    }

    private func tableStack(
      _ style: InlineNoteTableStyle, _ metrics: InlineNoteTableMetrics
    ) -> some View {
      VStack(alignment: .leading, spacing: 0) {
        tableGrid(style, metrics)
        footer(style, metrics)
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

    private func footer(
      _ style: InlineNoteTableStyle, _ metrics: InlineNoteTableMetrics
    ) -> some View {
      let layout = Footer(tableWidth: metrics.tableWidth, availableWidth: availableWidth)
      let bar = hoverBar(style)
      return Group {
        if layout.stacks {
          VStack(alignment: .leading, spacing: Footer.itemGap) {
            footerLeading(style)
            if layout.width < Footer.barWidth {
              ScrollView(.horizontal) { bar }
                .scrollIndicators(.hidden)
                .frame(height: Footer.barHeight)
            } else {
              bar.frame(maxWidth: .infinity, alignment: .trailing)
            }
          }
        } else {
          HStack(spacing: Footer.gap) {
            footerLeading(style)
            bar
          }
        }
      }
      .frame(width: layout.width, height: layout.height, alignment: .topLeading)
      .opacity(isChromeVisible ? 1 : 0)
      .allowsHitTesting(isChromeVisible)
      .accessibilityHidden(!isChromeVisible)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isChromeVisible)
    }

    private func footerLeading(_ style: InlineNoteTableStyle) -> some View {
      Group {
        if activeCell == nil {
          addRowButton(style).fixedSize()
        } else {
          hintRow(style)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .frame(height: Footer.leadingHeight)
    }

    private func tableGrid(
      _ style: InlineNoteTableStyle, _ metrics: InlineNoteTableMetrics
    ) -> some View {
      let grid = VStack(alignment: .leading, spacing: 0) {
        headerRow(style, metrics)
        ForEach(displayed.rows.indices, id: \.self) { row in
          bodyRow(row, style, metrics)
        }
      }
      .frame(width: metrics.tableWidth, alignment: .leading)
      .overlay(alignment: .topLeading) { activeCellEditor(style, metrics) }
      let gridWithColumnControl = HStack(alignment: .top, spacing: InlineNoteTableLayoutMetrics.railGap) {
        grid
        addColumnButton(style)
          .frame(height: InlineNoteTableLayoutMetrics.headerHeight)
      }
      let available = availableWidth
      if metrics.tableWidth > available {
        return AnyView(
          ScrollView(.horizontal) {
            gridWithColumnControl
          }
          .scrollIndicators(.hidden)
          .frame(
            width: available + InlineNoteTableLayoutMetrics.trailingReserve,
            height: InlineNoteTableLayoutMetrics.gridHeight(rows: displayed.rows.count), alignment: .leading
          )
        )
      }
      return AnyView(gridWithColumnControl)
    }

    private func headerRow(
      _ style: InlineNoteTableStyle, _ metrics: InlineNoteTableMetrics
    ) -> some View {
      HStack(spacing: 0) {
        ForEach(displayed.headers.indices, id: \.self) { column in
          headerCell(column, style, metrics)
        }
      }
      .frame(height: InlineNoteTableLayoutMetrics.headerHeight)
      .overlay(alignment: .bottom) {
        Rectangle().fill(style.headerHairline).frame(height: 1).allowsHitTesting(false)
      }
    }

    private func headerCell(
      _ column: Int, _ style: InlineNoteTableStyle, _ metrics: InlineNoteTableMetrics
    ) -> some View {
      let cell = InlineNoteTableCell.header(column)
      let alignment = displayed.resolvedAlignment(for: column, metrics: metrics)
      let isEditing = activeCell == cell
      let showsChevron = (hovering && hoverColumn == column) || menuColumn == column || isEditing
      return Text(displayText(cell))
        .font(.system(size: 11.5, weight: .medium))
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
        .opacity(isEditing ? 0 : 1)
        .onTapGesture { beginEditing(cell) }
        .frame(width: metrics.columnWidths[column], height: InlineNoteTableLayoutMetrics.headerHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Header \(column + 1), \(headerName(column))")
        .accessibilityValue(displayText(cell))
        .accessibilityIdentifier(cell.accessibilityIdentifier)
        .accessibilityAction { beginEditing(cell) }
      .accessibilityActions {
        if isEnabled {
          Button("Sort Low to High") { sort(column: column, ascending: true) }
          Button("Sort High to Low") { sort(column: column, ascending: false) }
          Button("Align Left") { align(column: column, to: .leading) }
          Button("Align Center") { align(column: column, to: .center) }
          Button("Align Right") { align(column: column, to: .trailing) }
          if displayed.headers.count < NoteDataMetrics.maxColumns {
            Button("Insert Column Left") { insertColumn(at: column) }
            Button("Insert Column Right") { insertColumn(at: column + 1) }
          }
          if canChart {
            Button("Chart This Column") {
              guard flushDraft() else { return }
              openChart(column: column)
            }
          }
          if displayed.headers.count > 1, !columnUsedByChart(column) {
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

    private func bodyRow(
      _ row: Int, _ style: InlineNoteTableStyle, _ metrics: InlineNoteTableMetrics
    ) -> some View {
      let hovered = hoverRow == row
      return HStack(spacing: 0) {
        ForEach(displayed.headers.indices, id: \.self) { column in
          bodyCell(row: row, column: column, style, metrics)
        }
      }
      .frame(height: InlineNoteTableLayoutMetrics.rowHeight)
      .background {
        if hovered {
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(style.rowHover)
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
            .allowsHitTesting(false)
        }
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
        if displayed.rows.count < NoteDataMetrics.maxRows {
          Button("Insert Row Above") { insertRow(at: row, below: false) }
          Button("Insert Row Below") { insertRow(at: row, below: true) }
        }
        if row > 0 { Button("Move Up") { moveRow(row, by: -1) } }
        if row + 1 < displayed.rows.count { Button("Move Down") { moveRow(row, by: 1) } }
        Button("Delete Row") { deleteRow(row) }
      }
    }

    private func bodyCell(
      row: Int, column: Int, _ style: InlineNoteTableStyle, _ metrics: InlineNoteTableMetrics
    ) -> some View {
      let cell = InlineNoteTableCell.body(row: row, column: column)
      let alignment = displayed.resolvedAlignment(for: column, metrics: metrics)
      let font = column == 0
        ? Font.system(size: 14, weight: .medium).monospacedDigit()
        : Font.system(size: 14, weight: .regular).monospacedDigit()
      return Text(displayText(cell))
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
        .opacity(activeCell == cell ? 0 : 1)
        .onTapGesture { beginEditing(cell) }
        .frame(width: metrics.columnWidths[column], height: InlineNoteTableLayoutMetrics.rowHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(cellAccessibilityLabel(cell))
        .accessibilityIdentifier(cell.accessibilityIdentifier)
        .accessibilityAction { beginEditing(cell) }
    }

    @ViewBuilder
    private func activeCellEditor(
      _ style: InlineNoteTableStyle, _ metrics: InlineNoteTableMetrics
    ) -> some View {
      if let cell = activeCell {
        let alignment = displayed.resolvedAlignment(for: cell.column, metrics: metrics)
        cellEditor(cell, alignment: alignment, style: style, metrics: metrics)
          .offset(
            x: metrics.columnWidths.prefix(cell.column).reduce(0, +),
            y: cell.row.map { InlineNoteTableLayoutMetrics.headerHeight
              + CGFloat($0) * InlineNoteTableLayoutMetrics.rowHeight } ?? 0
          )
      }
    }

    private func cellEditor(
      _ cell: InlineNoteTableCell, alignment: NoteMarkdownTable.Alignment,
      style: InlineNoteTableStyle, metrics: InlineNoteTableMetrics
    ) -> some View {
      let column = cell.column
      let font = column == 0
        ? NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        : NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)
      let inset = InlineNoteTableLayoutMetrics.cellPadding - 2
      return InlineNoteTableCellEditor(
        text: displayText(cell),
        font: font,
        ink: NSColor(style.ink),
        alignment: InlineNoteTableMetrics.nsAlignment(alignment),
        handle: handle,
        cell: cell,
        isActive: { activeCell == cell },
        onRefocus: {
          if activeCell == nil { beginEditing(cell) }
          return activeCell == cell
        },
        onCommit: { text in finishEditing(cell, text: text, advance: nil) },
        onTab: { forward in finishEditing(cell, text: nil, advance: forward ? .tab : .backtab) },
        onReturn: { finishEditing(cell, text: nil, advance: .returnKey) },
        onEscape: { finishEditing(cell, text: nil, advance: .escape) },
        onChange: { noteActivity() }
      )
      .padding(.horizontal, inset + 2)
      .padding(.vertical, 2)
      .frame(
        width: metrics.columnWidths[column],
        height: cell.row == nil
          ? InlineNoteTableLayoutMetrics.headerHeight : InlineNoteTableLayoutMetrics.rowHeight
      )
      .background(style.focusFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .strokeBorder(style.focusInk, lineWidth: 1)
          .allowsHitTesting(false)
      }
      .accessibilityLabel("Editing \(cellName(cell))")
    }

    private func hoverBar(_ style: InlineNoteTableStyle) -> some View {
      HStack(spacing: Footer.itemGap) {
        tableMenu(style)
        chartButton(style)
        iconButton("Edit Markdown", symbol: "chevron.left.forwardslash.chevron.right", style: style) {
          showMarkdown()
        }
        moreMenu(style)
      }
      .padding(Footer.barPadding)
      .background(style.barSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(style.barBorder, lineWidth: 1)
          .allowsHitTesting(false)
      }
      .fixedSize()
    }

    private func tableMenu(_ style: InlineNoteTableStyle) -> some View {
      Menu {
        Button("Insert Row Above") { insertRow(below: false) }
          .disabled(!isEnabled || displayed.rows.count >= NoteDataMetrics.maxRows)
        Button("Insert Row Below") { insertRow(below: true) }
          .disabled(!isEnabled || displayed.rows.count >= NoteDataMetrics.maxRows)
        Button("Add Column") { addColumn() }
          .disabled(!isEnabled || displayed.headers.count >= NoteDataMetrics.maxColumns)
        if !displayed.headers.isEmpty {
          Menu("Sort…") {
            ForEach(displayed.headers.indices, id: \.self) { column in
              Button("Sort by \(headerName(column))") { sort(column: column) }
            }
          }
          .disabled(!isEnabled || displayed.rows.count < 2)
        }
        Divider()
        Button("Show Markdown") { showMarkdown() }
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
        guard flushDraft() else { return }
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
          : displayed.headers.count < 2
            ? "A table needs at least two columns before it can be charted."
            : "This table already has a chart."
      )
      .notesAnchoredPanel(
        isPresented: Binding(get: { chartTarget != nil }, set: { if !$0 { chartTarget = nil } }),
        chrome: chrome, theme: theme, nativeEdge: .bottom
      ) {
        if let chartTarget {
          NoteConfigurePanel(
            table: displayed, spec: nil, preset: chartPreset,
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
        Divider()
        Button("Delete Table", role: .destructive) { deleteTable() }
          .disabled(!isEnabled)
      } label: {
        Image(systemName: "ellipsis")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(style.barInk)
          .frame(width: Footer.iconWidth, height: Footer.iconWidth)
          .contentShape(RoundedRectangle(cornerRadius: 6))
          .fleckHoverFill(in: RoundedRectangle(cornerRadius: 6), opacity: 0.06)
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .buttonStyle(.plain)
      .fixedSize()
      .accessibilityLabel("Table options")
      .help("Copy or delete this table")
    }

    private func barLabel(_ title: String, symbol: String, style: InlineNoteTableStyle) -> some View {
      HStack(spacing: 5) {
        Image(systemName: symbol)
          .font(.system(size: 11, weight: .medium))
        Text(title)
          .font(.system(size: 12, weight: .medium))
      }
      .foregroundStyle(style.barInk)
      .frame(width: Footer.labelWidth, height: Footer.iconWidth)
      .contentShape(RoundedRectangle(cornerRadius: 6))
      .fleckHoverFill(in: RoundedRectangle(cornerRadius: 6), opacity: 0.06)
    }

    private func iconButton(
      _ label: String, symbol: String, style: InlineNoteTableStyle, action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        Image(systemName: symbol)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(style.barInk)
          .frame(width: Footer.iconWidth, height: Footer.iconWidth)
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
          .disabled(!isEnabled || displayed.headers.count >= NoteDataMetrics.maxColumns)
        Button("Insert Column Right") { insertColumn(at: column + 1) }
          .disabled(!isEnabled || displayed.headers.count >= NoteDataMetrics.maxColumns)
        if chartColumn {
          Button("Chart This Column") {
            guard flushDraft() else { return }
            openChart(column: column)
          }
        }
        Divider()
        Button("Delete Column", role: .destructive) { deleteColumn(column) }
          .disabled(!isEnabled || displayed.headers.count <= 1 || columnUsedByChart(column))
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
          .disabled(displayed.rows.count >= NoteDataMetrics.maxRows)
        Button("Insert Row Below") { insertRow(at: row, below: true) }
          .disabled(displayed.rows.count >= NoteDataMetrics.maxRows)
        Divider()
        Button("Move Up") { moveRow(row, by: -1) }
          .disabled(row == 0)
        Button("Move Down") { moveRow(row, by: 1) }
          .disabled(row + 1 >= displayed.rows.count)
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
      Image(systemName: "line.3.horizontal")
        .font(.system(size: 9, weight: .medium))
        .foregroundStyle(style.secondary)
        .frame(width: 18, height: 18)
        .contentShape(RoundedRectangle(cornerRadius: 5))
        .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5), opacity: 0.06)
    }

    private func addColumnButton(_ style: InlineNoteTableStyle) -> some View {
      Button {
        addColumn()
      } label: {
        Image(systemName: "plus")
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(style.secondary)
          .frame(
            width: InlineNoteTableLayoutMetrics.addColumnSize,
            height: InlineNoteTableLayoutMetrics.addColumnSize
          )
          .contentShape(RoundedRectangle(cornerRadius: 6))
          .fleckHoverFill(in: RoundedRectangle(cornerRadius: 6), opacity: 0.05)
      }
      .buttonStyle(.plain)
      .disabled(!isEnabled)
      .opacity(isChromeVisible ? 1 : 0)
      .allowsHitTesting(isChromeVisible)
      .accessibilityHidden(!isChromeVisible)
      .accessibilityLabel("Add Column")
      .help("Add a column at the end of the table")
    }

    private func addRowButton(_ style: InlineNoteTableStyle) -> some View {
      Button {
        addRow(focusColumn: nil)
      } label: {
        HStack(spacing: 4) {
          Image(systemName: "plus")
            .font(.system(size: 9, weight: .semibold))
          Text("Add row")
            .font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(style.secondary)
        .padding(.horizontal, 7)
        .frame(height: Footer.leadingHeight)
        .contentShape(RoundedRectangle(cornerRadius: 6))
        .fleckHoverFill(in: RoundedRectangle(cornerRadius: 6), opacity: 0.05)
      }
      .buttonStyle(.plain)
      .disabled(!isEnabled)
      .accessibilityLabel("Add Row")
      .help("Add a row at the end of the table")
    }

    private func hintRow(_ style: InlineNoteTableStyle) -> some View {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 12) {
          hint("Tab", "next cell", style)
          hint("↩", "next row", style)
        }
        Text("Tab · ↩")
          .font(.system(size: 11))
          .foregroundStyle(style.secondary)
          .lineLimit(1)
          .accessibilityLabel("Tab: next cell. Return: next row.")
      }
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
      .frame(height: InlineNoteTableLayoutMetrics.markdownChromeHeight)
    }

    private func displayText(_ cell: InlineNoteTableCell) -> String {
      displayed.value(at: cell)
    }

    private func setRowHover(_ row: Int, _ isInside: Bool) {
      if isInside {
        hoverRow = row
      } else if hoverRow == row, gripRow != row {
        hoverRow = nil
      }
    }

    private func headerName(_ column: Int) -> String {
      guard displayed.headers.indices.contains(column),
        !displayed.headers[column].isEmpty
      else { return "Column \(column + 1)" }
      return displayed.headers[column]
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
      absorbActiveEdit()
      failure = nil
      activeCell = cell
      scheduleFlush(after: 1.2)
    }

    private func absorbActiveEdit() {
      guard let cell = activeCell, !handle.isCommitting else { return }
      let current = displayed.value(at: cell)
      let text = handle.cell == cell ? handle.currentText : current
      guard text != current, let updated = displayed.settingValue(text, at: cell) else { return }
      setDraft(updated)
    }

    private func setDraft(_ updated: NoteMarkdownTable?) {
      draft = updated
      if updated == nil { session.flushedTable = nil }
      session.hasDraft = updated != nil
      session.shownTable = updated ?? table
    }

    private func rebase(onto current: NoteMarkdownTable) {
      guard session.baseTable != current else { return }
      let base = session.flushedTable ?? session.baseTable
      session.baseTable = current
      guard let base, draft != nil || activeCell != nil else { return }
      let isLive = activeCell != nil && handle.cell == activeCell && !handle.isCommitting
      let merge = InlineNoteTableMerge(
        draft ?? base, from: base, onto: current, cell: activeCell,
        typed: isLive ? handle.currentText : nil
      )
      setDraft(merge.table)
      session.flushedTable = merge.table == current ? current : nil
      guard activeCell != merge.cell else { return }
      if isLive { handle.cell = merge.cell }
      activeCell = merge.cell
    }

    private func noteActivity() {
      scheduleFlush(after: 1.2)
    }

    private func scheduleFlush(after delay: TimeInterval) {
      flusher.schedule(after: delay) { flushDraft() }
    }

    @discardableResult
    private func flushDraft(retries: Int = 2) -> Bool {
      guard !session.isFlushing else { return true }
      flusher.cancel()
      if draft != nil, let current = session.noteTable { rebase(onto: current) }
      guard let draft, draft != session.flushedTable else { return true }
      session.isFlushing = true
      let applied = onApply(draft)
      session.isFlushing = false
      guard applied else {
        failure = "This change couldn't be saved. The note may have changed."
        if retries > 0 {
          flusher.schedule(after: 0.2) { flushDraft(retries: retries - 1) }
        }
        return false
      }
      session.flushedTable = draft
      failure = nil
      return true
    }

    private func finishEditing(
      _ cell: InlineNoteTableCell, text: String?, advance: Advance?
    ) {
      guard activeCell == cell, !handle.isCommitting else { return }
      handle.isCommitting = true
      let typed = text ?? (handle.cell == cell ? handle.currentText : displayed.value(at: cell))
      handle.endCell()
      handle.isCommitting = false
      if typed != displayed.value(at: cell), let updated = displayed.settingValue(typed, at: cell) {
        setDraft(updated)
        scheduleFlush(after: 1.2)
      }
      switch advance {
      case .tab:
        focusNeighbor(of: cell, forward: true)
      case .backtab:
        focusNeighbor(of: cell, forward: false)
      case .returnKey:
        returnToNextRow(after: cell)
      case .escape:
        activeCell = nil
        flushDraft()
        onExitToNote()
      case nil:
        activeCell = nil
        flushDraft()
      }
    }

    private func focusNeighbor(of cell: InlineNoteTableCell, forward: Bool) {
      let columns = displayed.headers.count
      guard columns > 0 else { return }
      let index = cell.row.map { ($0 + 1) * columns + cell.column } ?? cell.column
      let total = (displayed.rows.count + 1) * columns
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
        if let first = displayed.rows.indices.first {
          let target = InlineNoteTableCell.body(row: first, column: cell.column)
          DispatchQueue.main.async { activeCell = target }
        } else {
          addRow(focusColumn: cell.column)
        }
        return
      }
      if row + 1 < displayed.rows.count {
        let target = InlineNoteTableCell.body(row: row + 1, column: cell.column)
        DispatchQueue.main.async { activeCell = target }
      } else {
        addRow(focusColumn: cell.column)
      }
    }

    private func absorbDraft() -> NoteMarkdownTable {
      absorbActiveEdit()
      let base = displayed
      if !handle.isCommitting {
        activeCell = nil
        handle.endCell()
      }
      return base
    }

    @discardableResult
    private func commit(
      _ updated: NoteMarkdownTable, fallback base: NoteMarkdownTable
    ) -> NoteMarkdownTable {
      flusher.cancel()
      setDraft(updated)
      guard onApply(updated) else {
        failure = "This change couldn't be saved. The note may have changed."
        setDraft(base == table ? nil : base)
        return base
      }
      session.flushedTable = updated
      failure = nil
      return updated
    }

    private func insertRow(below: Bool) {
      let row = hoverRow ?? activeCell?.row ?? max(displayed.rows.count - 1, 0)
      insertRow(at: row, below: below)
    }

    private func insertRow(at row: Int, below: Bool) {
      let base = absorbDraft()
      guard let updated = InlineNoteTableEdit.insertingRow(in: base, aboveOrBelow: row, below: below)
      else {
        failure = "This table already has the most rows it supports."
        return
      }
      commit(updated, fallback: base)
    }

    private func addRow(focusColumn: Int?) {
      let base = absorbDraft()
      guard let updated = InlineNoteTableEdit.insertingRow(
        in: base, aboveOrBelow: base.rows.count - 1, below: true)
      else {
        failure = "This table already has the most rows it supports."
        return
      }
      guard commit(updated, fallback: base) == updated else { return }
      if let focusColumn {
        let target = InlineNoteTableCell.body(
          row: base.rows.count,
          column: min(max(focusColumn, 0), updated.headers.count - 1)
        )
        DispatchQueue.main.async { activeCell = target }
      }
    }

    private func deleteRow(_ row: Int) {
      let base = absorbDraft()
      guard let updated = InlineNoteTableEdit.removingRow(in: base, at: row) else {
        failure = "A table needs at least one row."
        return
      }
      commit(updated, fallback: base)
    }

    private func moveRow(_ row: Int, by offset: Int) {
      let base = absorbDraft()
      guard let updated = InlineNoteTableEdit.movingRow(in: base, at: row, by: offset) else {
        return
      }
      commit(updated, fallback: base)
    }

    private func addColumn() {
      let base = absorbDraft()
      guard let updated = InlineNoteTableEdit.insertingColumn(
        in: base, at: base.headers.count, title: InlineNoteTableEdit.uniqueColumnTitle(in: base))
      else {
        failure = "This table already has the most columns it supports."
        return
      }
      guard flushDraft() else { return }
      commit(updated, fallback: base)
    }

    private func insertColumn(at index: Int) {
      let base = absorbDraft()
      guard let updated = InlineNoteTableEdit.insertingColumn(
        in: base, at: index, title: InlineNoteTableEdit.uniqueColumnTitle(in: base))
      else {
        failure = "This table already has the most columns it supports."
        return
      }
      guard flushDraft() else { return }
      commit(updated, fallback: base)
    }

    private func deleteColumn(_ column: Int) {
      let base = absorbDraft()
      guard let updated = InlineNoteTableEdit.removingColumn(in: base, at: column) else {
        failure = "A table needs at least one column."
        return
      }
      guard flushDraft() else { return }
      commit(updated, fallback: base)
    }

    private func sort(column: Int, ascending: Bool = true) {
      let base = absorbDraft()
      guard let updated = InlineNoteTableEdit.sorting(base, by: column, ascending: ascending) else {
        return
      }
      commit(updated, fallback: base)
    }

    private func align(column: Int, to alignment: NoteMarkdownTable.Alignment) {
      let base = absorbDraft()
      guard let updated = InlineNoteTableEdit.aligning(base, column: column, to: alignment),
        commit(updated, fallback: base) == updated
      else { return }
    }

    private func deleteTable() {
      flushDraft()
      guard onDeleteTable() else {
        failure = "The note changed. Try deleting the table again."
        return
      }
      setDraft(nil)
    }

    private func showMarkdown() {
      guard flushDraft() else { return }
      onToggleMarkdown()
    }

    private func columnUsedByChart(_ column: Int) -> Bool {
      guard let chart, displayed.headers.indices.contains(column) else { return false }
      let header = displayed.headers[column]
      return chart.categoryHeader == header || chart.valueHeaders.contains(header)
    }

    private func openChart(column: Int?) {
      chartPreset = column.flatMap { column -> NoteTableChartSpec? in
        guard displayed.headers.indices.contains(column) else { return nil }
        let suggested = NoteTableChartSpec.suggested(for: displayed)
        let category = suggested.map(\.categoryHeader).flatMap { name -> String? in
          name == displayed.headers[column] ? nil : name
        } ?? displayed.headers.first { $0 != displayed.headers[column] }
        guard let category else { return nil }
        return NoteTableChartSpec(
          kind: suggested?.kind ?? .bar, title: "\(displayed.headers[column]) by \(category)",
          categoryHeader: category, valueHeader: displayed.headers[column])
      }
      chartTarget = makeChartTarget()
      if chartTarget == nil { failure = "The note changed. Try opening the chart editor again." }
    }

    private func copyMarkdown() {
      flushDraft()
      guard let markdown = displayed.markdown(lineEnding: "\n") else { return }
      let pasteboard = NSPasteboard.general
      pasteboard.clearContents()
      pasteboard.setString(markdown, forType: .string)
    }

    private func copyCSV() {
      flushDraft()
      let pasteboard = NSPasteboard.general
      pasteboard.clearContents()
      pasteboard.setString(InlineNoteTableEdit.csv(displayed), forType: .string)
    }
  }

  struct InlineNoteTableStyle {
    let ink: Color
    let secondary: Color
    let headerHairline: Color
    let rowHover: Color
    let focusInk: Color
    let focusFill: Color
    let keycapBorder: Color
    let barSurface: Color
    let barInk: Color
    let barBorder: Color
    let error: Color

    init(theme: FleckThemeSnapshot, chrome: NotesSolidChrome) {
      let custom = theme.customColorRoles
      let contrast = theme.increasedContrast
      let canvas = theme.nsColor(.editorOpaque)
      let rowHover = custom.contains(.hoverFill)
        ? theme.color(.hoverFill) : theme.color(.textPrimary).opacity(contrast ? 0.09 : 0.04)
      let ink = custom.isDisjoint(with: [.editorOpaque, .textPrimary, .hoverFill])
        ? theme.color(.textPrimary) : Color(nsColor: NotesPanelTone.readable(
          theme.nsColor(.textPrimary),
          on: [canvas, FleckColorContrast.composite(NSColor(rowHover), over: canvas)],
          minimum: contrast ? 7 : 4.5
        ))
      self.ink = ink
      secondary = custom.isDisjoint(with: [.editorOpaque, .caption]) ? theme.color(.caption)
        : Color(nsColor: chrome.readableInk(.caption, on: theme.color(.editorOpaque)))
      headerHairline = chrome.custom(.border) ?? ink.opacity(contrast ? 0.28 : 0.10)
      self.rowHover = rowHover
      focusInk = chrome.custom(.focusRing) ?? ink.opacity(contrast ? 0.55 : 0.30)
      focusFill = ink.opacity(contrast ? 0.10 : 0.06)
      keycapBorder = chrome.custom(.border) ?? ink.opacity(contrast ? 0.34 : 0.16)
      barSurface = chrome.popoverSurface
      barInk = custom.isDisjoint(with: [.raised, .card, .caption]) ? secondary
        : Color(nsColor: chrome.readableInk(.caption, on: chrome.popoverSurface))
      barBorder = chrome.custom(.border) ?? ink.opacity(contrast ? 0.30 : 0.06)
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
