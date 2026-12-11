#if os(macOS)
  import FleckCore
  import Testing

  @testable import FleckApp

  @Test @MainActor
  func chartConfigurationSharesExtractionAcrossPreviewAndPresentationChanges() throws {
    let table = NoteMarkdownTable(
      headers: ["Month", "Sales", "Costs"],
      rows: [["January", "$300", "$220"], ["February", "$340", "pending"]],
      alignments: [.none, .trailing, .trailing]
    )
    let original = NoteTableChartSpec(
      kind: .bar, title: "Quarterly", categoryHeader: "Month", valueHeaders: ["Sales", "Costs"]
    )
    let derivation = NoteChartConfigurationDerivation()
    var extractions = 0
    let extract: (NoteTableChartSpec, NoteMarkdownTable) -> NoteChartConfigurationDerivation.DataResult
      = { spec, table in
        extractions += 1
        return spec.data(in: table)
      }

    let initial = try #require(derivation.resolve(original, table: table, extract: extract))
    let initialModel = try #require(initial.model)
    #expect(initial.canApply)
    #expect(initialModel.data.skipped.map(\.header) == ["Costs"])
    #expect(derivation.resolve(original, table: table, extract: extract)?.model == initialModel)

    var restyled = original
    restyled.title = "Quarterly comparison"
    restyled.palette = .signal
    restyled.showsLegend = false
    restyled.showsValues = true
    restyled.startsAtZero = false
    let revised = try #require(derivation.resolve(restyled, table: table, extract: extract))
    #expect(revised.canApply)
    #expect(revised.model == NoteChartPlot.Model(spec: restyled, data: initialModel.data, table: table))

    restyled.title = ""
    let untitled = try #require(derivation.resolve(restyled, table: table, extract: extract))
    #expect(!untitled.canApply)
    #expect(untitled.model?.data == initialModel.data)
    #expect(extractions == 1)
  }

  @Test @MainActor
  func chartConfigurationInvalidatesForKindColumnsAndTableChanges() throws {
    var table = NoteMarkdownTable(
      headers: ["Name", "Value", "Other"], rows: [["A", "-3", "5"]],
      alignments: [.none, .none, .none]
    )
    var spec = NoteTableChartSpec(
      kind: .bar, title: "Chart", categoryHeader: "Name", valueHeader: "Value"
    )
    let derivation = NoteChartConfigurationDerivation()
    #expect(derivation.resolve(spec, table: table)?.canApply == true)

    spec.kind = .donut
    let negative = try #require(derivation.resolve(spec, table: table))
    #expect(negative.error?.code == .invalidNumber)
    #expect(negative.error?.row == 1)
    #expect(!negative.canApply)

    spec.valueHeader = "Other"
    #expect(derivation.resolve(spec, table: table)?.canApply == true)
    table.rows[0].removeLast()
    let malformed = try #require(derivation.resolve(spec, table: table))
    #expect(malformed.error?.code == .rowWidthMismatch)
    #expect(malformed.error?.row == 1)

    spec.categoryHeader = "Missing"
    let broken = try #require(derivation.resolve(spec, table: table))
    #expect(broken.error?.code == .invalidHeader)
    #expect(derivation.resolve(nil, table: table) == nil)
  }

  @Test @MainActor
  func structuredGridTabTargetsCrossLogicalRowsAndLeaveAtEdges() {
    typealias Cell = NoteDataGrid.Cell
    let lastHeader = Cell.header(11)
    let firstCell = Cell.cell(row: 0, column: 0)
    #expect(lastHeader.rowID == Cell.headerRowID)
    #expect(lastHeader.tabTarget(columns: 12, rows: 50, forward: true) == firstCell)
    #expect(firstCell.tabTarget(columns: 12, rows: 50, forward: false) == lastHeader)
    let beforeLastRow = Cell.cell(row: 48, column: 11)
    let lastRow = Cell.cell(row: 49, column: 0)
    #expect(lastRow.rowID == 49)
    #expect(beforeLastRow.tabTarget(columns: 12, rows: 50, forward: true) == lastRow)
    #expect(lastRow.tabTarget(columns: 12, rows: 50, forward: false) == beforeLastRow)
    #expect(Cell.cell(row: 49, column: 11).tabTarget(columns: 12, rows: 50, forward: true) == nil)
    #expect(Cell.header(0).tabTarget(columns: 12, rows: 50, forward: false) == nil)
    #expect(lastHeader.tabTarget(columns: 12, rows: 0, forward: true) == nil)
  }

  @Test @MainActor
  func deferredGridFocusRequiresTheCurrentRequestAndUnchangedLazyScope() throws {
    typealias Request = NoteDataGrid.FocusRequest
    let scope = Request.Scope(columns: 12, rows: 50)
    let origin = NoteDataGrid.Cell.cell(row: 48, column: 11)
    let target = try #require(origin.tabTarget(columns: scope.columns, rows: scope.rows, forward: true))
    let request = Request(cell: target, scope: scope)

    #expect(request.destination(matching: request, in: scope) == .cell(row: 49, column: 0))
    #expect(request.destination(matching: nil, in: scope) == nil)
    #expect(request.destination(matching: request, in: nil) == nil)
    #expect(request.destination(matching: request, in: .init(columns: 11, rows: 50)) == nil)
    #expect(request.destination(matching: request, in: .init(columns: 12, rows: 49)) == nil)

    let replacement = Request(cell: target, scope: scope)
    #expect(request.destination(matching: replacement, in: scope) == nil)
    #expect(replacement.destination(matching: replacement, in: scope) == target)
  }
#endif
