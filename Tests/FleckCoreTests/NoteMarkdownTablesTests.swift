import Foundation
import Testing

@testable import FleckCore

private func firstBlock(_ markdown: String) throws -> NoteMarkdownTable.Block {
    try #require(NoteMarkdownTable.blocks(in: markdown).first)
}

private func expectFailure(
    _ result: Result<[NoteTableChartSpec.Point], NoteTableChartSpec.DataError>,
    code: NoteTableChartSpec.DataError.Code,
    row: Int? = nil,
    detailContains: String? = nil
) {
    guard case .failure(let error) = result else {
        Issue.record("Expected chart data failure")
        return
    }
    #expect(error.code == code)
    #expect(error.row == row)
    if let detailContains {
        #expect(error.detail.contains(detailContains))
    }
}

@Test func recognizesTopLevelTableWithAlignmentsAndInlineMarkdown() throws {
    let markdown = """
    | Name | Score | Note |
    | :--- | :---: | ---: |
    | Ada | 10 | **fast** |
    | Bob | 7 | `x` |
    """
    let block = try firstBlock(markdown)

    #expect(block.table.headers == ["Name", "Score", "Note"])
    #expect(block.table.rows == [["Ada", "10", "**fast**"], ["Bob", "7", "`x`"]])
    #expect(block.table.alignments == [.leading, .center, .trailing])
    #expect(block.lineEnding == "\n")
    #expect(block.chart == nil)
    #expect(block.chartRange == nil)
    #expect((markdown as NSString).substring(with: block.sourceRange) == markdown)
    #expect(block.table.markdown(lineEnding: "\n") == markdown)
}

@Test func preservesEscapedPipesAndBackslashes() throws {
    let markdown = #"""
    | Header | Escapes |
    | --- | --- |
    | a \| b | path\\name |
    """#
    let block = try firstBlock(markdown)

    #expect(block.table.rows[0][0] == #"a \| b"#)
    #expect(block.table.rows[0][1] == #"path\\name"#)
    #expect(block.table.markdown(lineEnding: "\n") == markdown)
}

@Test func escapesOnlyNewUnescapedPipes() throws {
    let markdown = #"""
    | A | B |
    | --- | --- |
    | a \| b | c |
    """#
    var table = try firstBlock(markdown).table
    table.rows[0][1] = "x | y"
    let output = try #require(table.markdown(lineEnding: "\n"))

    #expect(output.contains(#"| a \| b | x \| y |"#))
}

@Test func backslashParityControlsPipeSplitting() throws {
    let markdown = "| A | B |\n| --- | --- |\n| x \\\\| y |\n"
    let block = try firstBlock(markdown)

    #expect(block.table.rows == [["x \\\\", "y"]])
}

@Test func usesUTF16RangesAcrossCRLFAndEmoji() throws {
    let tableText = "| A | B |\r\n| --- | --- |\r\n| 1 | 😀 |"
    let markdown = "😀 e\u{301}\r\n\r\n" + tableText + "\r\n"
    let block = try firstBlock(markdown)

    #expect(block.lineEnding == "\r\n")
    #expect((markdown as NSString).substring(with: block.sourceRange) == tableText)
    #expect(block.table.markdown(lineEnding: "\r\n") == tableText)
}

@Test func rejectsMalformedRaggedIndentedAndQuotedTables() {
    #expect(NoteMarkdownTable.blocks(in: "| A | B |\n| --- | --- |\n| 1 |").isEmpty)
    #expect(NoteMarkdownTable.blocks(in: "| A | B |\n| --- |\n| 1 | 2 |").isEmpty)
    #expect(NoteMarkdownTable.blocks(in: "| A | B |\n| -- | --- |\n| 1 | 2 |").isEmpty)
    #expect(
        NoteMarkdownTable.blocks(
            in: "    | A | B |\n    | --- | --- |\n    | 1 | 2 |"
        ).isEmpty
    )
    #expect(
        NoteMarkdownTable.blocks(
            in: "> | A | B |\n> | --- | --- |\n> | 1 | 2 |"
        ).isEmpty
    )
}

@Test func ignoresFencedCodeButFindsLaterTables() throws {
    let markdown = """
    ```text
    | A | B |
    | --- | --- |
    | 1 | 2 |
    ```

    | C | D |
    | --- | --- |
    | 3 | 4 |
    """
    let blocks = NoteMarkdownTable.blocks(in: markdown)

    #expect(blocks.count == 1)
    #expect(blocks[0].table.headers == ["C", "D"])
    #expect(NoteMarkdownTable.blocks(in: "```\n| A | B |\n| --- | --- |\n| 1 | 2 |\n").isEmpty)
}

@Test func returnsMultipleTablesInSourceOrder() throws {
    let first = "| A |\n| --- |\n| 1 |"
    let second = "| B |\n| --- |\n| 2 |"
    let blocks = NoteMarkdownTable.blocks(in: first + "\n\nText\n\n" + second)

    #expect(blocks.count == 2)
    #expect(blocks[0].table.headers == ["A"])
    #expect(blocks[1].table.headers == ["B"])
    #expect(blocks[0].sourceRange.location < blocks[1].sourceRange.location)
}

@Test func markdownRejectsUnsafeOrRaggedModels() throws {
    #expect(
        NoteMarkdownTable(headers: ["A"], rows: [["x\ny"]], alignments: [.none])
            .markdown(lineEnding: "\n") == nil
    )
    #expect(
        NoteMarkdownTable(headers: ["A"], rows: [["x\u{2028}y"]], alignments: [.none])
            .markdown(lineEnding: "\n") == nil
    )
    #expect(
        NoteMarkdownTable(headers: ["A", "B"], rows: [["1"]], alignments: [.none, .none])
            .markdown(lineEnding: "\n") == nil
    )
    #expect(
        NoteMarkdownTable(headers: ["A"], rows: [], alignments: [])
            .markdown(lineEnding: "\n") == nil
    )
    #expect(
        NoteMarkdownTable(headers: ["A"], rows: [], alignments: [.none])
            .markdown(lineEnding: "x") == nil
    )

    let trailingBackslash = NoteMarkdownTable(
        headers: ["A"], rows: [["x\\"]], alignments: [.none]
    )
    let serialized = try #require(trailingBackslash.markdown(lineEnding: "\n"))
    #expect(try firstBlock(serialized).table == trailingBackslash)
}

@Test func chartMarkerRoundTripsAfterOneBlankLine() throws {
    let tableText = """
    | Month | Revenue | Cost |
    | --- | ---: | ---: |
    | Jan | 10 | 3 |
    | Feb | 20 | 5 |
    """
    let spec = NoteTableChartSpec(
        kind: .bar, title: "Cost -- by --> \"month\" | \\",
        categoryHeader: "Month", valueHeader: "Cost"
    )
    let marker = try #require(spec.markdownMarker())
    #expect(!marker.contains("\n"))
    #expect(!marker.contains("|"))
    #expect(!marker.dropFirst(4).dropLast(3).contains("--"))

    let markdown = tableText + "\n\n" + marker + "\n"
    let block = try firstBlock(markdown)
    #expect(block.chart == spec)
    #expect(
        block.chartRange
            == NSRange(
                location: (tableText as NSString).length + 2,
                length: (marker as NSString).length
            )
    )
    #expect((markdown as NSString).substring(with: block.sourceRange) == tableText)
    #expect((markdown as NSString).substring(with: block.chartRange!) == marker)
}

@Test func chartMarkerAttachesWithAtMostOneBlankLine() throws {
    let table = "| A | B |\n| --- | --- |\n| 1 | 2 |"
    let marker = try #require(
        NoteTableChartSpec(
            kind: .line, title: "T", categoryHeader: "A", valueHeader: "B"
        ).markdownMarker()
    )

    #expect(try firstBlock(table + "\n\n" + marker).chart != nil)
    let direct = try firstBlock(table + "\n" + marker)
    #expect(direct.chart == (try firstBlock(table + "\n\n" + marker)).chart)
    #expect(direct.chartRange == NSRange(location: table.utf16.count + 1, length: marker.utf16.count))
    #expect(try firstBlock(table + "\n\n\n" + marker).chart == nil)
}

@Test func malformedChartMarkersRemainRepairable() throws {
    let table = "| A | B |\n| --- | --- |\n| 1 | 2 |"
    for marker in [
        "<!-- fleck-table-chart v1 not-base64 -->",
        "<!--   fleck-table-chart   v1   not-base64   -->",
        "<!-- fleck-table-chart v1 kind=bar title=x -->",
        "<!-- fleck-table-chart v2 preserve -->",
    ] {
        let block = try firstBlock(table + "\n\n" + marker)
        #expect(block.chart == nil)
        #expect(block.chartRange != nil)
        #expect(try firstBlock(table + "\n" + marker).chartRange == nil)
    }

    for comment in [
        "<!-- note -->", "<!-- fleck-table-charting v1 preserve -->",
        "<!-- fleck-table-chart v3 preserve -->", "<!-- fleck-table-chart v1 invalid",
        "<!-- fleck-table-chart v1 invalid --> <!-- unrelated -->",
    ] {
        let block = try firstBlock(table + "\n\n" + comment)
        #expect(block.chart == nil)
        #expect(block.chartRange == nil)
    }
}

@Test(arguments: ["\n", "\r\n"], [false, true])
func framedTableKeepsItsBytesNextToProseAndLists(ending: String, keepsBlanks: Bool) throws {
    let table = ["| A | B |", "| --- | --- |", #"| One \| two | 2 |"#].joined(separator: ending)
    let gap = keepsBlanks ? ending + ending : ending
    let body = "Intro 🧪" + gap + table + gap + "- See the next item"
    let block = try firstBlock(body)
    #expect(block.lineEnding == ending)
    #expect(block.table.rows == [[#"One \| two"#, "2"]])
    #expect((body as NSString).substring(with: block.sourceRange) == table)
    #expect(block.sourceRange.location == ("Intro 🧪" + gap).utf16.count)
}

@Test func ambiguousTableAndCommentContentStaysInSource() throws {
    let table = "| A | B |\n| --- | --- |\n| 1 | 2 |"
    let unframed = "A | B\n--- | ---\n1 | 2"
    #expect(NoteMarkdownTable.blocks(in: "Prose without a break\n" + unframed).isEmpty)
    #expect(try firstBlock("Prose with a break\n\n" + unframed).table == firstBlock(table).table)
    #expect(try firstBlock(table + "\nTrailing | prose").table.rows.last == ["Trailing", "prose"])
    #expect(NoteMarkdownTable.blocks(in: table + "\n  | malformed |").isEmpty)
    #expect(NoteMarkdownTable.blocks(in: "<!--\n\n" + table + "\n-->").isEmpty)
}

@Test func chartLimitsFailExplicitlyWithoutChangingTableData() {
    let spec = NoteTableChartSpec(kind: .bar, title: "Totals", categoryHeader: "A", valueHeader: "B")
    let oversized = NoteMarkdownTable(
        headers: ["A", "B"], rows: Array(repeating: ["High", "1"], count: 201),
        alignments: [.none, .none]
    )
    expectFailure(spec.points(in: oversized), code: .tableTooLarge)
    let extreme = NoteMarkdownTable(
        headers: ["A", "B"], rows: [["High", "1e120"]], alignments: [.none, .none]
    )
    expectFailure(spec.points(in: extreme), code: .numberOutOfRange, row: 1)
}

@Test func chartPointsResolveHeaderNamesAfterReorder() {
    let spec = NoteTableChartSpec(
        kind: .bar, title: "Cost", categoryHeader: "Month", valueHeader: "Cost"
    )
    let original = NoteMarkdownTable(
        headers: ["Month", "Revenue", "Cost"],
        rows: [["Jan", "10", "3"], ["Feb", "20", "5"]],
        alignments: [.none, .trailing, .trailing]
    )
    let reordered = NoteMarkdownTable(
        headers: ["Cost", "Month", "Revenue"],
        rows: [["3", "Jan", "10"], ["5", "Feb", "20"]],
        alignments: [.trailing, .none, .trailing]
    )

    for table in [original, reordered] {
        switch spec.points(in: table) {
        case .success(let points):
            #expect(points.map(\.category) == ["Jan", "Feb"])
            #expect(points.map(\.value) == [3, 5])
        case .failure:
            Issue.record("Unexpected chart data failure")
        }
    }
}

@Test func chartPointsRejectInvalidHeaderBindings() {
    let table = NoteMarkdownTable(
        headers: ["Month", "Revenue", "Cost"],
        rows: [["Jan", "10", "3"]],
        alignments: [.none, .trailing, .trailing]
    )
    let duplicate = NoteMarkdownTable(
        headers: ["Month", "Cost", "Cost"],
        rows: [["Jan", "3", "4"]],
        alignments: [.none, .none, .none]
    )

    expectFailure(
        NoteTableChartSpec(
            kind: .bar, title: "T", categoryHeader: "Regions", valueHeader: "Cost"
        ).points(in: table),
        code: .invalidHeader, detailContains: "not found"
    )
    expectFailure(
        NoteTableChartSpec(
            kind: .bar, title: "T", categoryHeader: "Month", valueHeader: "Profit"
        ).points(in: table),
        code: .invalidHeader, detailContains: "not found"
    )
    expectFailure(
        NoteTableChartSpec(
            kind: .bar, title: "T", categoryHeader: "Month", valueHeader: "Cost"
        ).points(in: duplicate),
        code: .invalidHeader, detailContains: "more than once"
    )
    expectFailure(
        NoteTableChartSpec(
            kind: .bar, title: "T", categoryHeader: "Month", valueHeader: "Month"
        ).points(in: table),
        code: .invalidHeader, detailContains: "same column"
    )
    expectFailure(
        NoteTableChartSpec(
            kind: .bar, title: "T", categoryHeader: "", valueHeader: "Cost"
        ).points(in: table),
        code: .invalidHeader, detailContains: "empty"
    )
}

@Test func chartPointsRejectBadRowsAndNonFiniteValues() {
    let spec = NoteTableChartSpec(
        kind: .line, title: "T", categoryHeader: "Month", valueHeader: "Cost"
    )
    let badRow = NoteMarkdownTable(
        headers: ["Month", "Cost"],
        rows: [["Jan", "3"], ["Feb", "n/a"], ["Mar", "4"]],
        alignments: [.none, .none]
    )
    let nonFinite = NoteMarkdownTable(
        headers: ["Month", "Cost"],
        rows: [["Jan", "nan"]],
        alignments: [.none, .none]
    )
    let overflow = NoteMarkdownTable(
        headers: ["Month", "Cost"],
        rows: [["Jan", "1e999"]],
        alignments: [.none, .none]
    )
    let shortRow = NoteMarkdownTable(
        headers: ["Month", "Cost"],
        rows: [["Jan"]],
        alignments: [.none, .none]
    )

    expectFailure(
        spec.points(in: badRow), code: .invalidNumber, row: 2, detailContains: "n/a"
    )
    expectFailure(spec.points(in: nonFinite), code: .nonFiniteNumber, row: 1)
    expectFailure(spec.points(in: overflow), code: .nonFiniteNumber, row: 1)
    expectFailure(spec.points(in: shortRow), code: .rowWidthMismatch, row: 1)
}

@Test func chartPointsAcceptDecimalForms() throws {
    let spec = NoteTableChartSpec(
        kind: .bar, title: "T", categoryHeader: "K", valueHeader: "V"
    )
    let table = NoteMarkdownTable(
        headers: ["K", "V"],
        rows: [
            ["a", "1"], ["b", "-2"], ["c", "+3"], ["d", ".5"],
            ["e", "5."], ["f", "1e3"], ["g", "1E-2"],
        ],
        alignments: [.none, .none]
    )
    let result = spec.points(in: table)
    let points = try #require(
        try? result.get()
    )

    #expect(points.map(\.value) == [1, -2, 3, 0.5, 5, 1_000, 0.01])
}

@Test func chartPointsRejectEmptyTables() {
    let spec = NoteTableChartSpec(
        kind: .bar, title: "T", categoryHeader: "Month", valueHeader: "Cost"
    )
    expectFailure(
        spec.points(
            in: NoteMarkdownTable(headers: [], rows: [], alignments: [])
        ),
        code: .noColumns
    )
    expectFailure(
        spec.points(
            in: NoteMarkdownTable(
                headers: ["Month", "Cost"], rows: [], alignments: [.none, .none]
            )
        ),
        code: .noDataRows
    )
}

@Test func boundsPathologicalTablesAndMarkers() {
    let headers = Array(repeating: "H", count: 129)
    let headerLine = "| " + headers.joined(separator: " | ") + " |"
    let delimiterLine =
        "| " + Array(repeating: "---", count: 129).joined(separator: " | ") + " |"
    #expect(NoteMarkdownTable.blocks(in: headerLine + "\n" + delimiterLine).isEmpty)

    let oversizedCell = NoteMarkdownTable(
        headers: ["A"], rows: [[String(repeating: "x", count: 4_097)]], alignments: [.none]
    )
    #expect(oversizedCell.markdown(lineEnding: "\n") == nil)

    let oversizedTitle = NoteTableChartSpec(
        kind: .bar, title: String(repeating: "x", count: 1_025),
        categoryHeader: "A", valueHeader: "B"
    )
    #expect(oversizedTitle.markdownMarker() == nil)
    #expect(
        NoteTableChartSpec(
            kind: .line, title: "a\nb", categoryHeader: "A", valueHeader: "B"
        ).markdownMarker() == nil
    )
}

private let roasteryTable = NoteMarkdownTable(
    headers: ["Month", "Orders", "Revenue", "Returns"],
    rows: [
        ["Jul", "412", "$8,240", "6"], ["Aug", "468", "$9,360", "9"],
        ["Sep", "451", "n/a", "4"], ["Oct", "527", "$10,540", ""],
    ],
    alignments: [.none, .trailing, .trailing, .trailing]
)

@Test func chartSpecWithoutVersion2SettingsStillWritesVersion1Marker() throws {
    let spec = NoteTableChartSpec(
        kind: .line, title: "Revenue", categoryHeader: "Month", valueHeader: "Revenue")
    let marker = try #require(spec.markdownMarker())
    #expect(marker.hasPrefix("<!-- fleck-table-chart v1 "))
}

@Test func version2ChartSettingsRoundTripThroughMarkdown() throws {
    let spec = NoteTableChartSpec(
        kind: .stacked, title: "Orders and returns", categoryHeader: "Month",
        valueHeaders: ["Orders", "Returns"], palette: .signal, showsLegend: false,
        showsValues: true, startsAtZero: false)
    let marker = try #require(spec.markdownMarker())
    #expect(marker.hasPrefix("<!-- fleck-table-chart v2 "))
    let table = try #require(roasteryTable.markdown(lineEnding: "\n"))
    let block = try firstBlock(table + "\n\n" + marker + "\n")
    #expect(block.chart == spec)
    #expect(block.table == roasteryTable)
}

@Test func chartRejectsMoreSeriesThanItCanDraw() {
    let spec = NoteTableChartSpec(
        kind: .bar, title: "Too many", categoryHeader: "A",
        valueHeaders: ["B", "C", "D", "E", "F"])
    #expect(spec.markdownMarker() == nil)
}

@Test func chartDataReadsFormattedNumbersAndSkipsTextCells() throws {
    let spec = NoteTableChartSpec(
        kind: .bar, title: "Revenue", categoryHeader: "Month",
        valueHeaders: ["Revenue", "Returns"])
    guard case .success(let data) = spec.data(in: roasteryTable) else {
        Issue.record("Expected chart data")
        return
    }
    #expect(data.categories == ["Jul", "Aug", "Sep", "Oct"])
    #expect(data.series.map(\.name) == ["Revenue", "Returns"])
    #expect(data.series[0].values == [8240, 9360, nil, 10540])
    #expect(data.series[1].values == [6, 9, 4, nil])
    #expect(data.skipped.map(\.row) == [3, 4])
    #expect(data.skipped[0].text == "n/a")
}

@Test func donutChartsPlotOnlyTheirFirstColumn() throws {
    let spec = NoteTableChartSpec(
        kind: .donut, title: "Orders", categoryHeader: "Month",
        valueHeaders: ["Orders", "Returns"])
    guard case .success(let data) = spec.data(in: roasteryTable) else {
        Issue.record("Expected chart data")
        return
    }
    #expect(data.series.map(\.name) == ["Orders"])
}

@Test func suggestedChartUsesLineForMonthsAndBarForCategories() throws {
    let monthly = try #require(NoteTableChartSpec.suggested(for: roasteryTable))
    #expect(monthly.kind == .line)
    #expect(monthly.categoryHeader == "Month")
    #expect(monthly.valueHeaders == ["Orders"])
    #expect(monthly.title == "Orders by Month")

    let blends = NoteMarkdownTable(
        headers: ["Blend", "Bags"], rows: [["Espresso", "1,284"], ["Decaf", "341"]],
        alignments: [.none, .none])
    #expect(NoteTableChartSpec.suggested(for: blends)?.kind == .bar)

    let words = NoteMarkdownTable(
        headers: ["Name", "Note"], rows: [["A", "x"]], alignments: [.none, .none])
    #expect(NoteTableChartSpec.suggested(for: words) == nil)
}

@Test func repairReplacesRenamedColumnsWithoutTouchingTheTable() throws {
    var renamed = roasteryTable
    renamed.headers[2] = "Sales"
    let spec = NoteTableChartSpec(
        kind: .bar, title: "Revenue", categoryHeader: "Month",
        valueHeaders: ["Orders", "Revenue"])
    #expect(spec.missingHeaders(in: renamed) == ["Revenue"])
    let repaired = try #require(spec.repaired(for: renamed))
    #expect(repaired.valueHeaders == ["Orders", "Sales"])
    #expect(repaired.title == "Revenue")
    #expect(spec.repaired(for: roasteryTable) == nil)
}

@Test func sortingRowsOrdersNumbersByValueAndKeepsBlankCellsLast() {
    let sorted = roasteryTable.sortingRows(byColumn: 3, ascending: false)
    #expect(sorted.rows.map { $0[0] } == ["Aug", "Jul", "Sep", "Oct"])
    #expect(sorted.headers == roasteryTable.headers)
    let byRevenue = roasteryTable.sortingRows(byColumn: 2, ascending: true)
    #expect(byRevenue.rows.map { $0[0] } == ["Jul", "Aug", "Oct", "Sep"])
    #expect(NoteMarkdownTable.numericValue("$10,540") == 10540)
    #expect(NoteMarkdownTable.numericValue("18.5%") == 18.5)
    #expect(NoteMarkdownTable.numericValue("1,23") == nil)
}
