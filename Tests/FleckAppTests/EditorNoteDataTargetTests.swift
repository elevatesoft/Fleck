#if os(macOS)
  import AppKit
  import FleckCore
  import Testing

  @testable import FleckApp

  @MainActor
  struct EditorNoteDataTargetTests {
    private let table = NoteMarkdownTable(
      headers: ["Week", "Replies"], rows: [["June", "4"], ["July", "-2"]],
      alignments: [.none, .trailing]
    )

    @Test(arguments: ["\n", "\r\n"], [true, false])
    func removalKeepsTableAndProseByteForByteAndUndoesOnce(
      ending: String, markerIsValid: Bool
    ) throws {
      let spec = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")
      let markdown = try #require(table.markdown(lineEnding: ending))
      let marker = markerIsValid
        ? try #require(spec.markdownMarker()) : "<!-- fleck-table-chart v1 not-base64 -->"
      let gap = ending + ending
      let before = "Before 👩🏽‍💻" + gap + markdown
      let after = gap + "After"
      let source = before + gap + marker + after
      try withEditor(source) { view, commands in
        let note = Note(title: "Fixture", body: source)
        let block = try #require(NoteMarkdownTable.blocks(in: source).first)
        let target = try #require(EditorNoteDataTarget(
          action: .chart, note: note, commands: commands, sourceBlock: block
        ))
        #expect(target.removeChart(note: note, commands: commands))
        #expect(view.string.utf8.elementsEqual((before + after).utf8))
        #expect(NoteMarkdownTable.blocks(in: view.string).first?.table == table)
        #expect(view.undoManager?.undoActionName == "Remove Chart")
        view.undoManager?.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
      }
    }

    @Test(arguments: ["\n", "\r\n"], [true, false])
    func deletingATableTakesItsChartLeavesProseAndUndoesOnce(
      ending: String, hasChart: Bool
    ) throws {
      let spec = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")
      let markdown = try #require(table.markdown(lineEnding: ending))
      let gap = ending
      let before = "Before 👩🏽‍💻"
      let after = "After"
      let block = hasChart
        ? markdown + gap + (try #require(spec.markdownMarker()))
        : markdown
      let source = before + gap + block + gap + after
      try withEditor(source) { view, commands in
        let note = Note(title: "Fixture", body: source)
        let table = try #require(NoteMarkdownTable.blocks(in: source).first)
        let target = try #require(EditorNoteDataTarget(
          action: .edit, note: note, commands: commands, sourceBlock: table
        ))
        #expect(target.removeTable(note: note, commands: commands))
        #expect(view.string.utf8.elementsEqual((before + gap + after).utf8))
        #expect(NoteMarkdownTable.blocks(in: view.string).isEmpty)
        #expect(view.undoManager?.undoActionName == "Delete Table")
        view.undoManager?.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
      }
    }

    @Test func repairReplacesOnlyDamagedMetadataAndUndoesOnce() throws {
      let markdown = try #require(table.markdown(lineEnding: "\n"))
      let damaged = "<!-- fleck-table-chart v1 not-base64 -->"
      let source = markdown + "\n\n" + damaged + "\n\nAfter"
      let spec = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")
      try withEditor(source) { view, commands in
        let note = Note(title: "Fixture", body: source)
        let block = try #require(NoteMarkdownTable.blocks(in: source).first)
        #expect(block.chart == nil)
        let target = try #require(EditorNoteDataTarget(
          action: .chart, note: note, commands: commands, sourceBlock: block
        ))
        #expect(target.applyChart(spec, note: note, commands: commands))
        let expected = markdown + "\n\n" + (try #require(spec.markdownMarker())) + "\n\nAfter"
        #expect(view.string.utf8.elementsEqual(expected.utf8))
        #expect(view.undoManager?.undoActionName == "Repair Chart")
        view.undoManager?.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
      }
    }

    @Test func insertionKeepsSelectedProseAndRestoresBytesInOneUndo() throws {
      let source = "Prep 👩🏽‍💻\r\nNext paragraph"
      try withEditor(source) { view, commands in
        let selection = (source as NSString).range(of: "Prep")
        view.setSelectedRange(selection)
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .insert, note: note, commands: commands))
        let markdown = try #require(table.markdown(lineEnding: "\r\n"))
        let rendered = "Prep 👩🏽‍💻\r\n" + markdown + "\r\nNext paragraph"
        #expect(target.applyTable(table, note: note, commands: commands))
        #expect(view.string.utf8.elementsEqual(rendered.utf8))
        #expect(NoteMarkdownTable.blocks(in: view.string).first?.table == table)
        let history = try #require(view.undoManager)
        #expect(history.undoActionName == "Insert Table")
        history.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
        #expect(view.selectedRange() == selection)
        history.redo()
        #expect(view.string.utf8.elementsEqual(rendered.utf8))
      }
    }

    @Test(arguments: ["before table", "after table", "before orphan marker"])
    func insertionUsesOnlyTheSeparatorsNeededToPreserveNeighbors(_ scenario: String) throws {
      let markdown = try #require(table.markdown(lineEnding: "\n"))
      let next = NoteMarkdownTable(headers: ["Area"], rows: [["Inbox"]], alignments: [.none])
      let nextMarkdown = try #require(next.markdown(lineEnding: "\n"))
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")
      let marker = try #require(chart.markdownMarker())
      let source: String
      let anchor: String
      let expected: String
      let expectedTables: [NoteMarkdownTable]
      switch scenario {
      case "before table":
        source = "Intro\n" + markdown
        anchor = "Intro"
        expected = "Intro\n" + nextMarkdown + "\n\n" + markdown
        expectedTables = [next, table]
      case "after table":
        source = markdown + "\nOutro"
        anchor = "July"
        expected = markdown + "\n\n" + nextMarkdown + "\nOutro"
        expectedTables = [table, next]
      default:
        source = "Intro\n" + marker
        anchor = "Intro"
        expected = "Intro\n" + nextMarkdown + "\n\n\n" + marker
        expectedTables = [next]
      }
      try withEditor(source) { view, commands in
        view.setSelectedRange(NSRange(location: (source as NSString).range(of: anchor).location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .insert, note: note, commands: commands))
        try #require(target.applyTable(next, note: note, commands: commands))
        #expect(view.string.utf8.elementsEqual(expected.utf8))
        let blocks = NoteMarkdownTable.blocks(in: view.string)
        #expect(blocks.map(\.table) == expectedTables)
        #expect(blocks.allSatisfy { $0.chartRange == nil })
        view.undoManager?.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
      }
    }

    @Test func insertionDoesNotAbsorbLegacyUnframedRowsAfterTheCaret() throws {
      let unframed = "A | B\n--- | ---\n1 | 2"
      let source = "Intro\n" + unframed
      let inserted = try #require(table.markdown(lineEnding: "\n"))
      try withEditor(source) { view, commands in
        view.setSelectedRange(NSRange(location: 0, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .insert, note: note, commands: commands))
        try #require(target.applyTable(table, note: note, commands: commands))
        #expect(view.string == "Intro\n" + inserted + "\n\n" + unframed)
        #expect(NoteMarkdownTable.blocks(in: view.string).map(\.table.headers) == [table.headers, ["A", "B"]])
        view.undoManager?.undo()
        #expect(view.string == source)
      }
    }

    @Test func chartEditStoresConfigurationOutsideTableAndRetainsExportedSource() throws {
      let source = "Before\n\n" + (try #require(table.markdown(lineEnding: "\n"))) + "\n\nAfter"
      try withEditor(source) { view, commands in
        view.setSelectedRange(NSRange(location: (source as NSString).range(of: "Week").location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .chart, note: note, commands: commands))
        let chart = NoteTableChartSpec(kind: .line, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")
        #expect(target.applyChart(chart, note: note, commands: commands))
        let updated = view.string
        let block = try #require(NoteMarkdownTable.blocks(in: updated).first)
        #expect(block.table == table)
        #expect(block.chart == chart)
        let rawTable = (updated as NSString).substring(with: block.sourceRange)
        #expect(rawTable == table.markdown(lineEnding: "\n"))
        #expect(updated.hasPrefix("Before\n\n"))
        #expect(updated.hasSuffix("\n\nAfter"))
        let exported = NoteExport(note: Note(title: "Fixture", body: updated), format: .markdown)
        let reopened = try NoteImport.note(from: exported.data, filename: exported.suggestedFilename)
        #expect(reopened.body.utf8.elementsEqual(updated.utf8))
        #expect(NoteMarkdownTable.blocks(in: reopened.body).first?.chart == chart)
        let history = try #require(view.undoManager)
        #expect(history.undoActionName == "Insert Chart")
        history.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
      }
    }

    @Test(arguments: ["\n", "\n\n"])
    func insertionEndingInsideAChartedTableKeepsItsChartAttachedThroughUndo(_ gap: String) throws {
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies"
      )
      let source = "Before\n\n" + (try #require(table.markdown(lineEnding: "\n")))
        + gap + (try #require(chart.markdownMarker())) + "\n\nAfter"
      try withEditor(source) { view, commands in
        let lastRow = (source as NSString).range(of: "July")
        let selection = NSRange(location: 0, length: NSMaxRange(lastRow))
        view.setSelectedRange(selection)
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .insert, note: note, commands: commands))
        let next = NoteMarkdownTable(
          headers: table.headers, rows: [["August", "7"]], alignments: table.alignments
        )
        #expect(target.applyTable(next, note: note, commands: commands))
        let blocks = NoteMarkdownTable.blocks(in: view.string)
        #expect(blocks.count == 2)
        #expect(blocks.first?.table == table)
        #expect(blocks.first?.chart == chart)
        #expect(blocks.last?.table == next)
        #expect(blocks.last?.chart == nil)
        view.undoManager?.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
        #expect(view.selectedRange() == selection)
        #expect(NoteMarkdownTable.blocks(in: view.string).first?.chart == chart)
      }
    }

    @Test(arguments: ["\n", "\r\n"])
    func editingAndRemovingADirectChartKeepsAdjacentProse(_ ending: String) throws {
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")
      var edited = chart
      edited.title = "Weekly replies"
      let before = "Start" + ending + (try #require(table.markdown(lineEnding: ending)))
      let after = ending + "End"
      let source = before + ending + (try #require(chart.markdownMarker())) + after
      let expected = before + ending + (try #require(edited.markdownMarker())) + after
      try withEditor(source) { view, commands in
        let note = Note(title: "Fixture", body: source)
        let block = try #require(NoteMarkdownTable.blocks(in: source).first)
        let target = try #require(EditorNoteDataTarget(
          action: .chart, note: note, commands: commands, sourceBlock: block))
        try #require(target.applyChart(edited, note: note, commands: commands))
        #expect(view.string.utf8.elementsEqual(expected.utf8))
        view.undoManager?.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
        let restored = try #require(EditorNoteDataTarget(
          action: .chart, note: note, commands: commands, sourceBlock: block))
        try #require(restored.removeChart(note: note, commands: commands))
        #expect(view.string.utf8.elementsEqual((before + after).utf8))
        view.undoManager?.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
      }
    }

    @Test(arguments: ["\n", "\r\n"], [false, true])
    func removingAChartOrItsTableKeepsRemainingGridsSeparate(ending: String, removesTable: Bool) throws {
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")
      let marker = try #require(chart.markdownMarker())
      let markdown = try #require(table.markdown(lineEnding: ending))
      let neighbor = NoteMarkdownTable(headers: ["Area"], rows: [["Inbox"]], alignments: [.none])
      let neighboringMarkdown = try #require(neighbor.markdown(lineEnding: ending))
      let gap = ending + ending
      let preceding = removesTable ? neighboringMarkdown + gap : ""
      let source = preceding + markdown + ending + marker + ending + neighboringMarkdown
      let expected = (removesTable ? neighboringMarkdown : markdown) + gap + neighboringMarkdown
      try withEditor(source) { view, commands in
        let note = Note(title: "Fixture", body: source)
        let block = try #require(NoteMarkdownTable.blocks(in: source).first(where: { $0.chart == chart }))
        let target = try #require(EditorNoteDataTarget(
          action: removesTable ? .edit : .chart, note: note, commands: commands, sourceBlock: block))
        try #require(removesTable
          ? target.removeTable(note: note, commands: commands)
          : target.removeChart(note: note, commands: commands))
        #expect(view.string.utf8.elementsEqual(expected.utf8))
        #expect(NoteMarkdownTable.blocks(in: view.string).map(\.table)
          == [removesTable ? neighbor : table, neighbor])
        let undo = try #require(view.undoManager)
        #expect(undo.undoActionName == (removesTable ? "Delete Table" : "Remove Chart"))
        undo.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
      }
    }

    @Test func importedOversizeTableCannotOpenOrApplyInTheStructuredGrid() throws {
      let large = NoteMarkdownTable(
        headers: table.headers, rows: Array(repeating: ["Week data", "2"], count: 51),
        alignments: table.alignments
      )
      let source = try #require(large.markdown(lineEnding: "\n"))
      try withEditor(source) { view, commands in
        let note = Note(title: "Fixture", body: source)
        let edit = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        #expect(!edit.canEditTable)
        #expect(edit.tableEditGuidance?.contains("too large") == true)
        #expect(!edit.applyTable(table, note: note, commands: commands))
        #expect(view.string.utf8.elementsEqual(source.utf8))
      }
    }

    @Test func staleOrRichEditsDoNotChangeTheNote() throws {
      let source = try #require(table.markdown(lineEnding: "\n"))
      try withEditor(source) { view, commands in
        let storage = try #require(view.textStorage)
        let selection = NSRange(location: 3, length: 0)
        view.setSelectedRange(selection)
        var note = Note(title: "Fixture", body: source)
        let original = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        #expect(original.canEditTable)
        var revised = table
        revised.rows[0][1] = "9"
        #expect(!original.applyTable(revised, note: Note(title: "Different note", body: source), commands: commands))
        note.revision += 1
        #expect(!original.applyTable(revised, note: note, commands: commands))
        storage.addAttribute(.link, value: URL(string: "https://example.org")!,
          range: (source as NSString).range(of: "June"))
        let expected = NSAttributedString(attributedString: storage)
        let rich = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        #expect(!rich.canEditTable)
        #expect(!rich.applyTable(revised, note: note, commands: commands))
        #expect(storage.isEqual(to: expected))

        storage.removeAttribute(.link, range: (source as NSString).range(of: "June"))
        let moved = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        view.setSelectedRange(NSRange(location: 4, length: 0))
        #expect(!moved.applyTable(revised, note: note, commands: commands))
        #expect(view.string == source)
      }
    }

    @Test func inlineActionTargetsTheSavedChartWithoutMovingTheProseSelection() throws {
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies"
      )
      let source = "Before\n\n" + (try #require(table.markdown(lineEnding: "\n")))
        + "\n\n" + (try #require(chart.markdownMarker())) + "\n\nAfter"
      try withEditor(source) { view, commands in
        let note = Note(title: "Fixture", body: source)
        let block = try #require(NoteMarkdownTable.blocks(in: source).first)
        let selection = (source as NSString).range(of: "Before")
        view.setSelectedRange(selection)
        let target = try #require(
          EditorNoteDataTarget(action: .chart, note: note, commands: commands, sourceBlock: block)
        )
        #expect(view.selectedRange() == selection)
        let revised = NoteTableChartSpec(
          kind: .line, title: "Updated forecast", categoryHeader: "Week", valueHeader: "Replies"
        )
        #expect(target.applyChart(revised, note: note, commands: commands))
        #expect(NoteMarkdownTable.blocks(in: view.string).first?.chart == revised)
        #expect(view.selectedRange() == selection)
        view.undoManager?.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
        #expect(view.selectedRange() == selection)
      }
    }

    @Test func fencedCodeInsertionIsRejectedWithoutChangingSource() throws {
      let source = "\u{60}\u{60}\u{60}txt\ncontents\n\u{60}\u{60}\u{60}"
      try withEditor(source) { view, commands in
        view.setSelectedRange(NSRange(location: (source as NSString).range(of: "contents").location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .insert, note: note, commands: commands))
        #expect(!target.applyTable(table, note: note, commands: commands))
        #expect(view.string == source)
      }
    }

    @Test func renamedBoundHeadersKeepTheSavedChartInOneUndo() throws {
      let chart = NoteTableChartSpec(
        kind: .line, title: "Replies", categoryHeader: "Week", valueHeader: "Replies"
      )
      let source = "Before\r\n\r\n" + (try #require(table.markdown(lineEnding: "\r\n")))
        + "\r\n\r\n" + (try #require(chart.markdownMarker())) + "\r\n\r\nAfter"
      try withEditor(source) { view, commands in
        view.setSelectedRange(
          NSRange(location: (source as NSString).range(of: "Week").location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        var revised = table
        revised.headers[0] = "Weeks"
        #expect(target.applyTable(revised, note: note, commands: commands))
        let expected = NoteTableChartSpec(
          kind: .line, title: "Replies", categoryHeader: "Weeks", valueHeader: "Replies"
        )
        let block = try #require(NoteMarkdownTable.blocks(in: view.string).first)
        #expect(block.table == revised)
        #expect(block.chart == expected)
        let markerText = (view.string as NSString).substring(with: try #require(block.chartRange))
        let expectedMarker = try #require(expected.markdownMarker())
        #expect(markerText.utf8.elementsEqual(expectedMarker.utf8))
        #expect(view.string.hasPrefix("Before\r\n\r\n"))
        #expect(view.string.hasSuffix("\r\n\r\nAfter"))
        let history = try #require(view.undoManager)
        #expect(history.undoActionName == "Edit Table")
        history.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
        history.redo()
        let redone = "Before\r\n\r\n" + (try #require(revised.markdown(lineEnding: "\r\n")))
          + "\r\n\r\n" + expectedMarker + "\r\n\r\nAfter"
        #expect(view.string.utf8.elementsEqual(redone.utf8))
      }
    }

    @Test func renamedHeadersKeepEveryVersion2ChartSettingInOneUndo() throws {
      let wide = NoteMarkdownTable(
        headers: ["Month", "Revenue", "Costs"], rows: [["Jul", "$8,240", "5100"], ["Aug", "$9,360", "5600"]],
        alignments: [.none, .trailing, .trailing]
      )
      let chart = NoteTableChartSpec(
        kind: .area, title: "Revenue and costs", categoryHeader: "Month",
        valueHeaders: ["Revenue", "Costs"], palette: .signal, showsLegend: false,
        showsValues: true, startsAtZero: false
      )
      let source = (try #require(wide.markdown(lineEnding: "\n")))
        + "\n\n" + (try #require(chart.markdownMarker())) + "\n\nAfter"
      try withEditor(source) { view, commands in
        view.setSelectedRange(
          NSRange(location: (source as NSString).range(of: "Month").location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        var revised = wide
        revised.headers[2] = "Spend"
        #expect(target.applyTable(revised, note: note, commands: commands))
        var expected = chart
        expected.valueHeaders = ["Revenue", "Spend"]
        let block = try #require(NoteMarkdownTable.blocks(in: view.string).first)
        #expect(block.table == revised)
        #expect(block.chart == expected)
        #expect(view.undoManager?.undoActionName == "Edit Table")
        view.undoManager?.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
      }
    }

    @Test func dataEditKeepsMarkerAndSurroundingFormattingByteForByte() throws {
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies"
      )
      let source = "Before\n\n" + (try #require(table.markdown(lineEnding: "\n")))
        + "\n\n" + (try #require(chart.markdownMarker())) + "\n\nAfter"
      try withEditor(source) { view, commands in
        let storage = try #require(view.textStorage)
        let original = try #require(NoteMarkdownTable.blocks(in: source).first)
        storage.addAttribute(
          .link, value: URL(string: "https://example.org")!,
          range: (source as NSString).range(of: "After"))
        view.setSelectedRange(
          NSRange(location: (source as NSString).range(of: "June").location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        var revised = table
        revised.rows[0][1] = "11"
        #expect(target.applyTable(revised, note: note, commands: commands))
        let block = try #require(NoteMarkdownTable.blocks(in: view.string).first)
        #expect(block.table == revised)
        #expect(block.chart == chart)
        let markerText = (view.string as NSString).substring(with: try #require(block.chartRange))
        let originalMarker = (source as NSString).substring(with: try #require(original.chartRange))
        #expect(markerText.utf8.elementsEqual(originalMarker.utf8))
        #expect(storage.attribute(
          .link, at: (view.string as NSString).range(of: "After").location,
          effectiveRange: nil) != nil)
        #expect(view.string.hasPrefix("Before\n\n"))
        #expect(view.string.hasSuffix("\n\nAfter"))
        let history = try #require(view.undoManager)
        #expect(history.undoActionName == "Edit Table")
        history.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
      }
    }

    @Test func insertingAColumnBeforeAPlottedColumnKeepsTheChartBinding() throws {
      let chart = NoteTableChartSpec(
        kind: .line, title: "Replies by week", categoryHeader: "Week", valueHeader: "Replies"
      )
      let marker = try #require(chart.markdownMarker())
      let source = try #require(table.markdown(lineEnding: "\n")) + "\n\n" + marker
      try withEditor(source) { view, commands in
        view.setSelectedRange(NSRange(location: 0, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        let revised = try #require(InlineNoteTableEdit.insertingColumn(
          in: table, at: 1, title: "Notes"))
        #expect(target.applyTable(revised, note: note, commands: commands))
        let block = try #require(NoteMarkdownTable.blocks(in: view.string).first)
        #expect(block.table == revised)
        #expect(block.chart == chart)
        #expect(view.string.hasSuffix(marker))
        view.undoManager?.undo()
        #expect(view.string == source)
      }
    }

    @Test func renamingAndAppendingFromTheTablePanelKeepsTheChartBoundThroughUndo() throws {
      let chart = NoteTableChartSpec(
        kind: .line, title: "Replies by week", categoryHeader: "Week", valueHeader: "Replies"
      )
      let source = try #require(table.markdown(lineEnding: "\n")) + "\n\n"
        + #require(chart.markdownMarker())
      try withEditor(source) { view, commands in
        view.setSelectedRange(NSRange(location: 0, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        var revised = try #require(InlineNoteTableEdit.insertingColumn(
          in: table, at: table.headers.count, title: "Notes"))
        revised.headers[1] = "Responses"
        #expect(target.applyTable(revised, note: note, commands: commands, preservesColumnPositions: true))
        let block = try #require(NoteMarkdownTable.blocks(in: view.string).first)
        #expect(block.table == revised)
        #expect(block.chart?.valueHeader == "Responses")
        view.undoManager?.undo()
        #expect(view.string == source)
      }
    }

    @Test func unboundHeaderRenameKeepsTheMarkerBytes() throws {
      let wide = NoteMarkdownTable(
        headers: ["Week", "Replies", "Notes"], rows: [["June", "4", "a"], ["July", "-2", "b"]],
        alignments: [.none, .trailing, .none]
      )
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies"
      )
      let source = (try #require(wide.markdown(lineEnding: "\n")))
        + "\n\n" + (try #require(chart.markdownMarker()))
      try withEditor(source) { view, commands in
        view.setSelectedRange(
          NSRange(location: (source as NSString).range(of: "Notes").location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        var revised = wide
        revised.headers[2] = "Comments"
        #expect(target.applyTable(revised, note: note, commands: commands))
        let block = try #require(NoteMarkdownTable.blocks(in: view.string).first)
        #expect(block.chart == chart)
        let markerText = (view.string as NSString).substring(with: try #require(block.chartRange))
        let expectedMarker = try #require(chart.markdownMarker())
        #expect(markerText.utf8.elementsEqual(expectedMarker.utf8))
      }
    }

    @Test func collidingUnboundHeaderRenameLeavesTheChartedNoteUnchanged() throws {
      let wide = NoteMarkdownTable(
        headers: ["Week", "Replies", "Notes"], rows: [["June", "4", "a"], ["July", "-2", "b"]],
        alignments: [.none, .trailing, .none]
      )
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies"
      )
      let source = (try #require(wide.markdown(lineEnding: "\n")))
        + "\n\n" + (try #require(chart.markdownMarker()))
      try withEditor(source) { view, commands in
        view.setSelectedRange(
          NSRange(location: (source as NSString).range(of: "Notes").location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        var revised = wide
        revised.headers[2] = "Week"
        #expect(!target.applyTable(revised, note: note, commands: commands))
        #expect(view.string.utf8.elementsEqual(source.utf8))
        #expect(view.undoManager?.canUndo != true)
      }
    }

    @Test func whitespaceOnlyBoundHeaderRenameKeepsTheMarkerBytes() throws {
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies"
      )
      let source = (try #require(table.markdown(lineEnding: "\n")))
        + "\n\n" + (try #require(chart.markdownMarker()))
      try withEditor(source) { view, commands in
        let original = try #require(NoteMarkdownTable.blocks(in: source).first)
        view.setSelectedRange(
          NSRange(location: (source as NSString).range(of: "June").location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        var revised = table
        revised.headers[0] = "Week "
        #expect(target.applyTable(revised, note: note, commands: commands))
        let block = try #require(NoteMarkdownTable.blocks(in: view.string).first)
        #expect(block.table == table)
        #expect(block.chart == chart)
        let markerText = (view.string as NSString).substring(with: try #require(block.chartRange))
        let originalMarker = (source as NSString).substring(with: try #require(original.chartRange))
        #expect(markerText.utf8.elementsEqual(originalMarker.utf8))
        func isChartable() -> Bool {
          if case .success = chart.points(in: block.table) { return true }
          return false
        }
        #expect(isChartable())
      }
    }

    @Test func invalidValueCellStillAppliesBesideTheSavedChart() throws {
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies"
      )
      let source = (try #require(table.markdown(lineEnding: "\n")))
        + "\n\n" + (try #require(chart.markdownMarker()))
      try withEditor(source) { view, commands in
        let original = try #require(NoteMarkdownTable.blocks(in: source).first)
        view.setSelectedRange(
          NSRange(location: (source as NSString).range(of: "June").location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        var revised = table
        revised.rows[0][1] = "n/a"
        #expect(target.applyTable(revised, note: note, commands: commands))
        let block = try #require(NoteMarkdownTable.blocks(in: view.string).first)
        #expect(block.chart == chart)
        let markerText = (view.string as NSString).substring(with: try #require(block.chartRange))
        let originalMarker = (source as NSString).substring(with: try #require(original.chartRange))
        #expect(markerText.utf8.elementsEqual(originalMarker.utf8))
        if case .success = chart.points(in: block.table) {
          Issue.record("The edited value cell should report a data error, not a rebinding.")
        }
        view.undoManager?.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
      }
    }

    @Test func unsafeBoundHeaderRenameLeavesTheNoteUnchanged() throws {
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies"
      )
      let source = (try #require(table.markdown(lineEnding: "\n")))
        + "\n\n" + (try #require(chart.markdownMarker()))
      try withEditor(source) { view, commands in
        view.setSelectedRange(
          NSRange(location: (source as NSString).range(of: "June").location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        var duplicated = table
        duplicated.headers[0] = "Replies"
        #expect(!target.applyTable(duplicated, note: note, commands: commands))
        var emptied = table
        emptied.headers[0] = ""
        #expect(!target.applyTable(emptied, note: note, commands: commands))
        #expect(view.string.utf8.elementsEqual(source.utf8))
        #expect(view.undoManager?.canUndo != true)
      }
    }

    @Test func staleChartSpecIsNotReboundToAnotherColumn() throws {
      let renamed = NoteMarkdownTable(
        headers: ["Month", "Replies"], rows: table.rows, alignments: table.alignments)
      let stale = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")
      let source = (try #require(renamed.markdown(lineEnding: "\n")))
        + "\n\n" + (try #require(stale.markdownMarker()))
      func isBound(_ spec: NoteTableChartSpec, _ table: NoteMarkdownTable) -> Bool {
        if case .success = spec.points(in: table) { return true }
        return false
      }
      try withEditor(source) { view, commands in
        let original = try #require(NoteMarkdownTable.blocks(in: source).first)
        #expect(original.chart == stale)
        #expect(!isBound(stale, original.table))
        view.setSelectedRange(
          NSRange(location: (source as NSString).range(of: "Month").location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        var revised = renamed
        revised.headers[0] = "Months"
        #expect(target.applyTable(revised, note: note, commands: commands))
        let block = try #require(NoteMarkdownTable.blocks(in: view.string).first)
        #expect(block.table == revised)
        #expect(block.chart == stale)
        #expect(!isBound(stale, block.table))
        let markerText = (view.string as NSString).substring(with: try #require(block.chartRange))
        let expectedMarker = try #require(stale.markdownMarker())
        #expect(markerText.utf8.elementsEqual(expectedMarker.utf8))
      }
    }

    @Test func richMarkerBlocksABoundHeaderRename() throws {
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")
      let source = (try #require(table.markdown(lineEnding: "\n")))
        + "\n\n" + (try #require(chart.markdownMarker()))
      try withEditor(source) { view, commands in
        let storage = try #require(view.textStorage)
        let block = try #require(NoteMarkdownTable.blocks(in: source).first)
        storage.addAttribute(
          .link, value: URL(string: "https://example.org")!,
          range: try #require(block.chartRange))
        view.setSelectedRange(
          NSRange(location: (source as NSString).range(of: "June").location, length: 0))
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        var revised = table
        revised.headers[1] = "Answers"
        #expect(!target.applyTable(revised, note: note, commands: commands))
        #expect(view.string.utf8.elementsEqual(source.utf8))
      }
    }

    @Test func inlineDisplayRangeCoversSupportedUniformTablesOnly() throws {
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")
      let source = "Before\n\n" + (try #require(table.markdown(lineEnding: "\n")))
        + "\n\n" + (try #require(chart.markdownMarker())) + "\n\nAfter"
      try withEditor(source) { view, commands in
        let storage = try #require(view.textStorage)
        let block = try #require(NoteMarkdownTable.blocks(in: source).first)
        #expect(
          EditorNoteDataTarget.inlineDisplayRange(
            for: block, in: storage, source: source, sourceIsDisplay: true) == block.sourceRange)
        #expect(
          EditorNoteDataTarget.inlineDisplayRange(
            for: block, in: storage, source: source, sourceIsDisplay: false) == block.sourceRange)
        let link = NSRange(location: block.sourceRange.location, length: 2)
        storage.addAttribute(.link, value: URL(string: "https://example.org")!, range: link)
        #expect(
          EditorNoteDataTarget.inlineDisplayRange(
            for: block, in: storage, source: source, sourceIsDisplay: true) == nil)
        storage.removeAttribute(.link, range: link)
        let large = NoteMarkdownTable(
          headers: table.headers, rows: Array(repeating: ["Week data", "2"], count: 51),
          alignments: table.alignments
        )
        let largeSource = try #require(large.markdown(lineEnding: "\n"))
        let largeBlock = try #require(NoteMarkdownTable.blocks(in: largeSource).first)
        #expect(
          EditorNoteDataTarget.inlineDisplayRange(
            for: largeBlock, in: storage, source: largeSource, sourceIsDisplay: true) == nil)
      }
    }

    private func withEditor(
      _ source: String, perform: (ListAwareTextView, EditorCommands) throws -> Void
    ) throws {
      let frame = NSRect(x: 0, y: 0, width: 540, height: 320)
      let editor = ListAwareTextView(frame: frame)
      let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = editor
      defer { closeEditorTestWindow(window) }
      editor.allowsUndo = true
      editor.textStorage?.setAttributedString(NSAttributedString(
        string: source, attributes: EditorTypography.defaultAttributes(family: "Helvetica", size: 17)
      ))
      window.makeKeyAndOrderFront(nil)
      window.makeFirstResponder(editor)
      editor.undoManager?.removeAllActions()
      let commands = EditorCommands()
      commands.textView = editor
      try perform(editor, commands)
    }
  }
#endif
