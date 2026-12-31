#if os(macOS)
  import FleckCore

  /// Carries pending cell edits onto a table that changed underneath them. An edit follows its row and
  /// column. When either is gone, or can't be told apart from another, it's put back with the edit
  /// rather than written over something else.
  struct InlineNoteTableMerge {
    private(set) var table: NoteMarkdownTable
    private(set) var cell: InlineNoteTableCell?
    private var edited: NoteMarkdownTable
    private var rows: [Int?]
    private var columns: [Int?]

    init(
      _ edited: NoteMarkdownTable, from base: NoteMarkdownTable, onto current: NoteMarkdownTable,
      cell: InlineNoteTableCell? = nil, typed: String? = nil
    ) {
      self.edited = edited
      self.cell = cell
      table = current
      rows = []
      columns = []
      guard base != current, edited.headers.count == base.headers.count,
        edited.rows.count == base.rows.count
      else {
        table = edited
        return
      }
      columns = Self.matchedColumns(from: base.headers, to: current.headers)
      rows = Self.matchedRows(from: base, to: current, columns: columns)
      var edits = base.headers.indices.map { InlineNoteTableCell.header($0) }
      for row in base.rows.indices {
        edits += base.headers.indices.map { .body(row: row, column: $0) }
      }
      edits.removeAll { edited.value(at: $0) == base.value(at: $0) }
      if let cell, let typed, position(of: cell) == nil, typed != edited.value(at: cell),
        let updated = edited.settingValue(typed, at: cell)
      {
        self.edited = updated
        if !edits.contains(cell) { edits.append(cell) }
      }
      for edit in edits {
        restore(edit)
        guard let target = position(of: edit),
          let updated = table.settingValue(self.edited.value(at: edit), at: target)
        else { continue }
        table = updated
      }
      self.cell = cell.flatMap { position(of: $0) }
    }

    private func position(of cell: InlineNoteTableCell) -> InlineNoteTableCell? {
      guard columns.indices.contains(cell.column), let column = columns[cell.column] else { return nil }
      guard let row = cell.row else { return .header(column) }
      guard rows.indices.contains(row), let row = rows[row] else { return nil }
      return .body(row: row, column: column)
    }

    private mutating func restore(_ cell: InlineNoteTableCell) {
      if columns[cell.column] == nil {
        let index = Self.insertionIndex(for: cell.column, in: columns)
        columns = columns.map { $0.map { $0 >= index ? $0 + 1 : $0 } }
        columns[cell.column] = index
        table.headers.insert(edited.headers[cell.column], at: index)
        table.alignments.insert(
          edited.alignments.indices.contains(cell.column) ? edited.alignments[cell.column] : .none,
          at: min(index, table.alignments.count))
        for row in table.rows.indices {
          let source = rows.firstIndex(of: row)
          table.rows[row].insert(
            source.map { edited.value(at: .body(row: $0, column: cell.column)) } ?? "",
            at: min(index, table.rows[row].count))
        }
      }
      if let row = cell.row, rows[row] == nil {
        let index = Self.insertionIndex(for: row, in: rows)
        rows = rows.map { $0.map { $0 >= index ? $0 + 1 : $0 } }
        rows[row] = index
        table.rows.insert(
          table.headers.indices.map { column in
            columns.firstIndex(of: column).map { edited.value(at: .body(row: row, column: $0)) } ?? ""
          }, at: index)
      }
    }

    private static func insertionIndex(for index: Int, in matches: [Int?]) -> Int {
      if let before = matches[..<index].compactMap({ $0 }).last { return before + 1 }
      return matches[index...].compactMap { $0 }.first ?? 0
    }

    private static func matchedColumns(from base: [String], to current: [String]) -> [Int?] {
      var matches = base.indices.map { exactMatch(of: $0, in: base, to: current) }
      guard base.count == current.count else { return matches }
      for column in base.indices where matches[column] == nil && !matches.contains(column) {
        matches[column] = column
      }
      return matches
    }

    private static func matchedRows(
      from base: NoteMarkdownTable, to current: NoteMarkdownTable, columns: [Int?]
    ) -> [Int?] {
      let shared = columns.indices.filter { columns[$0] != nil }
      let old = base.rows.indices.map { row in
        shared.map { base.value(at: .body(row: row, column: $0)) }
      }
      let new = current.rows.indices.map { row in
        shared.map { current.value(at: .body(row: row, column: columns[$0]!)) }
      }
      let exact = old.indices.map { exactMatch(of: $0, in: old, to: new) }
      let changed = new.indices.filter { !old.contains(new[$0]) }
      var matches = exact
      for row in old.indices where exact[row] == nil {
        let filled = shared.indices.filter { !old[row][$0].isEmpty }
        func agreeing(_ candidate: Int) -> Int {
          filled.filter { old[row][$0] == new[candidate][$0] }.count
        }
        let moved = changed.filter { agreeing($0) >= 2 && agreeing($0) * 2 > filled.count }
        if moved.count == 1 {
          matches[row] = moved[0]
          continue
        }
        let above = row == 0 ? -1 : exact[row - 1]
        let below = row + 1 == old.count ? new.count : exact[row + 1]
        var candidate = old.count == new.count ? row : nil
        if let above, let below { candidate = below - above == 2 ? above + 1 : nil }
        if let candidate, changed.contains(candidate), agreeing(candidate) > 0,
          agreeing(candidate) * 2 >= filled.count
        {
          matches[row] = candidate
        }
      }
      return matches.map { match in
        match.flatMap { match in matches.filter { $0 == match }.count == 1 ? match : nil }
      }
    }

    private static func exactMatch<Value: Equatable>(
      of index: Int, in base: [Value], to current: [Value]
    ) -> Int? {
      let value = base[index]
      let old = base.indices.filter { base[$0] == value }
      let new = current.indices.filter { current[$0] == value }
      if new.count >= old.count, let order = old.firstIndex(of: index) { return new[order] }
      return base.count == current.count && current[index] == value ? index : nil
    }
  }
#endif
