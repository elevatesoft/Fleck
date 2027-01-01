#if os(macOS)
  import FleckCore
  import Testing

  @testable import FleckApp

  private func table(_ rows: [[String]], headers: [String] = ["Task", "Owner"]) -> NoteMarkdownTable {
    NoteMarkdownTable(
      headers: headers, rows: rows,
      alignments: Array(repeating: .none, count: headers.count))
  }

  private let base = table([["Outline", "Ana"], ["Budget", "Ben"], ["Venue", "Ben"]])

  private func merge(
    _ value: String, row: Int = 1, column: Int = 0, from base: NoteMarkdownTable = base,
    onto current: NoteMarkdownTable
  ) throws -> InlineNoteTableMerge {
    let cell = InlineNoteTableCell.body(row: row, column: column)
    let edited = try #require(base.settingValue(value, at: cell))
    return InlineNoteTableMerge(edited, from: base, onto: current, cell: cell)
  }

  @Test func tableMergeFollowsAMovedRow() throws {
    let current = table([["Venue", "Ben"], ["New", "Eve"], ["Outline", "Ana"], ["Budget", "Ben"]])
    let result = try merge("Budget!", onto: current)
    #expect(result.table.rows == [["Venue", "Ben"], ["New", "Eve"], ["Outline", "Ana"], ["Budget!", "Ben"]])
    #expect(result.cell == .body(row: 3, column: 0))
  }

  @Test func tableMergeKeepsOtherCellsAndLetsTypedTextWin() throws {
    let current = table([["Agent", "Ana"], ["Agent", "Ben"], ["Venue", "Agent"]])
    #expect(try merge("Budget!", onto: current).table.rows
      == [["Agent", "Ana"], ["Budget!", "Ben"], ["Venue", "Agent"]])
  }

  @Test func tableMergePutsARemovedRowBack() throws {
    let result = try merge("Budget!", onto: table([["Outline", "Ana"], ["Venue", "Ben"]]))
    #expect(result.table.rows == [["Outline", "Ana"], ["Budget!", "Ben"], ["Venue", "Ben"]])
    #expect(result.cell == .body(row: 1, column: 0))
  }

  @Test func tableMergeKeepsBothRowsWhenARowCannotBeIdentified() throws {
    let twins = table([["Same", "Ana"], ["Same", "Ana"], ["Venue", "Ben"]])
    #expect(try merge("Same!", from: twins, onto: table([["Same", "Ana"], ["Venue", "Ben"]])).table.rows
      == [["Same", "Ana"], ["Same!", "Ana"], ["Venue", "Ben"]])
    let rewritten = table([["Outline", "Ana"], ["Agent", "Eve"], ["Venue", "Ben"]])
    #expect(try merge("Budget!", onto: rewritten).table.rows
      == [["Outline", "Ana"], ["Budget!", "Ben"], ["Agent", "Eve"], ["Venue", "Ben"]])
    let blanks = table([["", ""], ["", ""]])
    let filled = table([["Agent", ""], ["", ""]])
    #expect(try merge("Mine", row: 0, from: blanks, onto: filled).table.rows
      == [["Agent", ""], ["Mine", ""], ["", ""]])
  }

  @Test func tableMergeNeverWritesOverADifferentRowThatSharesAValue() throws {
    let headers = ["Item", "Quantity", "State"]
    let list = table([["Milk", "2", "open"], ["Eggs", "12", "done"]], headers: headers)
    let appended = table([["Eggs", "12", "done"], ["Bread", "7", "open"]], headers: headers)
    #expect(try merge("3", row: 0, column: 1, from: list, onto: appended).table.rows
      == [["Milk", "3", "open"], ["Eggs", "12", "done"], ["Bread", "7", "open"]])
    let replaced = table([["Bread", "7", "open"], ["Eggs", "12", "done"]], headers: headers)
    #expect(try merge("3", row: 0, column: 1, from: list, onto: replaced).table.rows
      == [["Bread", "7", "open"], ["Milk", "3", "open"], ["Eggs", "12", "done"]])
    let narrow = table([["Outline", "Ana"], ["Venue", "Ben"], ["New", "Ben"]])
    #expect(try merge("Budget!", onto: narrow).table.rows
      == [["Outline", "Ana"], ["Budget!", "Ben"], ["Venue", "Ben"], ["New", "Ben"]])
    let movedAndChanged = table([["Eggs", "12", "done"], ["Milk", "2", "bought"]], headers: headers)
    #expect(try merge("Oat milk", row: 0, from: list, onto: movedAndChanged).table.rows
      == [["Eggs", "12", "done"], ["Oat milk", "2", "bought"]])
  }

  @Test func tableMergeFollowsColumnsAndPutsARemovedColumnBack() throws {
    let moved = table(
      [["1", "Ana", "Outline"], ["2", "Ben", "Budget"], ["3", "Ben", "Venue"]],
      headers: ["No.", "Owner", "Task"])
    let result = try merge("Budget!", onto: moved)
    #expect(result.table.rows[1] == ["2", "Ben", "Budget!"])
    #expect(result.cell == .body(row: 1, column: 2))
    let removed = table([["Outline"], ["Budget"], ["Venue"]], headers: ["Task"])
    let restored = try merge("Bo", column: 1, onto: removed).table
    #expect(restored.headers == ["Task", "Owner"])
    #expect(restored.rows == [["Outline", "Ana"], ["Budget", "Bo"], ["Venue", "Ben"]])
  }

  @Test func tableMergeOnlyRestoresAnOpenCellThatWasTypedIn() {
    let cell = InlineNoteTableCell.body(row: 1, column: 0)
    let current = table([["Outline", "Ana"], ["Venue", "Ben"]])
    let untouched = InlineNoteTableMerge(base, from: base, onto: current, cell: cell, typed: "Budget")
    #expect(untouched.table == current)
    #expect(untouched.cell == nil)
    let typed = InlineNoteTableMerge(base, from: base, onto: current, cell: cell, typed: "Budget!")
    #expect(typed.table.rows == [["Outline", "Ana"], ["Budget!", "Ben"], ["Venue", "Ben"]])
    #expect(typed.cell == cell)
  }
#endif
