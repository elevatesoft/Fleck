#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  enum InlineNoteTableCell: Hashable {
    case header(Int)
    case body(row: Int, column: Int)

    var column: Int {
      switch self {
      case .header(let column): return column
      case .body(_, let column): return column
      }
    }

    var row: Int? {
      switch self {
      case .header: return nil
      case .body(let row, _): return row
      }
    }

    var accessibilityIdentifier: String {
      switch self {
      case .header(let column): return "FleckInlineTable.header.\(column)"
      case .body(let row, let column): return "FleckInlineTable.body.\(row).\(column)"
      }
    }
  }

  enum InlineNoteTableLayoutMetrics {
    static let headerHeight: CGFloat = 32
    static let rowHeight: CGFloat = 38
    static let cellPadding: CGFloat = 14
    static let minimumColumnWidth: CGFloat = 56
    static let maximumColumnWidth: CGFloat = 260
    static let leadingGutter: CGFloat = 26
    static let topReserve: CGFloat = 12
    static let railGap: CGFloat = 6
    static let addColumnSize: CGFloat = 20
    static let trailingReserve = railGap + addColumnSize
    static let markdownChromeHeight: CGFloat = 34
    static let markdownTopOverhang: CGFloat = 32
    static let markdownSpacing: CGFloat = 8
    static let chevronSlot: CGFloat = 14
    static var headerFont: NSFont { NSFont.systemFont(ofSize: 11.5, weight: .medium) }
    static var bodyFont: NSFont { NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular) }
    static var leadingColumnFont: NSFont {
      NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium)
    }

    static func availableTableWidth(for width: CGFloat) -> CGFloat {
      max(width - leadingGutter - trailingReserve, 0)
    }

    static func gridHeight(rows: Int) -> CGFloat {
      headerHeight + CGFloat(rows) * rowHeight
    }

    static func textWidth(_ text: String, font: NSFont) -> CGFloat {
      (text as NSString).size(withAttributes: [.font: font]).width
    }

    struct Footer {
      static let barHeight: CGFloat = 32
      static let leadingHeight: CGFloat = 20
      static let labelWidth: CGFloat = 62
      static let iconWidth: CGFloat = 26
      static let itemGap: CGFloat = 2
      static let barPadding: CGFloat = 3
      static let gap: CGFloat = 8
      static let barWidth = 2 * labelWidth + 2 * iconWidth + 3 * itemGap + 2 * barPadding

      let width: CGFloat

      init(tableWidth: CGFloat, availableWidth: CGFloat) {
        width = min(max(tableWidth, Self.barWidth), availableWidth)
      }

      var stacks: Bool { width < Self.barWidth + Self.gap + 72 }
      var height: CGFloat { Self.barHeight + (stacks ? Self.leadingHeight + Self.itemGap : 0) }
    }
  }

  struct InlineNoteTableMetrics: Equatable {
    let columnWidths: [CGFloat]
    let numericColumns: [Bool]
    let tableWidth: CGFloat

    init(table: NoteMarkdownTable, availableWidth: CGFloat) {
      self = Intrinsic(table: table).fit(availableWidth)
    }

    private init(columnWidths: [CGFloat], numericColumns: [Bool]) {
      self.columnWidths = columnWidths
      self.numericColumns = numericColumns
      tableWidth = columnWidths.reduce(0, +)
    }

    struct Cache {
      private let measureText: (String, NSFont) -> CGFloat
      private var measurement: Measurement?

      init(measureText: @escaping (String, NSFont) -> CGFloat = InlineNoteTableLayoutMetrics.textWidth) {
        self.measureText = measureText
      }

      private struct Measurement {
        let table: NoteMarkdownTable
        let intrinsic: Intrinsic
        var fittedWidth: CGFloat
        var fittedMetrics: InlineNoteTableMetrics
      }

      mutating func resolve(
        base: NoteMarkdownTable, draft: NoteMarkdownTable?, availableWidth: CGFloat
      ) -> InlineNoteTableMetrics {
        let table = draft.flatMap { $0.headers.count != base.headers.count ? $0 : nil } ?? base
        if var previous = measurement, previous.table == table {
          if previous.fittedWidth != availableWidth {
            previous.fittedWidth = availableWidth
            previous.fittedMetrics = previous.intrinsic.fit(availableWidth)
            measurement = previous
          }
          return previous.fittedMetrics
        }
        let intrinsic = Intrinsic(table: table, measureText: measureText)
        let fitted = intrinsic.fit(availableWidth)
        measurement = Measurement(
          table: table, intrinsic: intrinsic, fittedWidth: availableWidth, fittedMetrics: fitted
        )
        return fitted
      }
    }

    private struct Intrinsic {
      let columnWidths: [CGFloat]
      let numericColumns: [Bool]

      init(
        table: NoteMarkdownTable,
        measureText: (String, NSFont) -> CGFloat = InlineNoteTableLayoutMetrics.textWidth
      ) {
        let metrics = InlineNoteTableLayoutMetrics.self
        let headerFont = metrics.headerFont
        let leadingFont = metrics.leadingColumnFont
        let bodyFont = metrics.bodyFont
        columnWidths = table.headers.indices.map { column in
          let header = table.headers[column]
          let font = column == 0 ? leadingFont : bodyFont
          let measured = table.rows.reduce(measureText(header, headerFont)) { width, row in
            guard row.indices.contains(column) else { return width }
            return max(width, measureText(row[column], font))
          }
          return min(
            max(measured + metrics.cellPadding * 2, metrics.minimumColumnWidth),
            metrics.maximumColumnWidth
          )
        }
        numericColumns = table.headers.indices.map { column in
          guard table.alignments.indices.contains(column), table.alignments[column] == .none else {
            return false
          }
          let values = table.rows.compactMap { row in
            row.indices.contains(column) ? row[column].trimmingCharacters(in: .whitespaces) : nil
          }.filter { !$0.isEmpty }
          return !values.isEmpty && values.allSatisfy(InlineNoteTableMetrics.isNumeric)
        }
      }

      func fit(_ availableWidth: CGFloat) -> InlineNoteTableMetrics {
        let minimum = InlineNoteTableLayoutMetrics.minimumColumnWidth
        var widths = columnWidths
        var excess = widths.reduce(0, +) - availableWidth
        while excess > 0 {
          let shrinkable = widths.indices.filter { widths[$0] > minimum }
          guard !shrinkable.isEmpty else { break }
          let share = excess / CGFloat(shrinkable.count)
          var removed: CGFloat = 0
          for column in shrinkable {
            let cut = min(share, widths[column] - minimum)
            widths[column] -= cut
            removed += cut
          }
          guard removed > 0.25 else { break }
          excess -= removed
        }
        return InlineNoteTableMetrics(columnWidths: widths, numericColumns: numericColumns)
      }
    }

    func alignment(for column: Int) -> NoteMarkdownTable.Alignment {
      guard numericColumns.indices.contains(column), numericColumns[column] else { return .leading }
      return .trailing
    }

    static func isNumeric(_ text: String) -> Bool {
      var value = text.trimmingCharacters(in: .whitespaces)
      guard !value.isEmpty else { return false }
      if let first = value.first, "$€£¥".contains(first) { value.removeFirst() }
      if value.hasSuffix("%") { value.removeLast() }
      value = value.replacingOccurrences(of: ",", with: "")
      value = value.trimmingCharacters(in: .whitespaces)
      guard value.contains(where: \.isNumber), let number = Double(value), number.isFinite else {
        return false
      }
      return true
    }
  }

  extension NoteMarkdownTable {
    func resolvedAlignment(for column: Int, metrics: InlineNoteTableMetrics) -> Alignment {
      guard alignments.indices.contains(column) else { return .leading }
      switch alignments[column] {
      case .leading: return .leading
      case .center: return .center
      case .trailing: return .trailing
      case .none: return metrics.alignment(for: column)
      }
    }

    func value(at cell: InlineNoteTableCell) -> String {
      switch cell {
      case .header(let column):
        return headers.indices.contains(column) ? headers[column] : ""
      case .body(let row, let column):
        guard rows.indices.contains(row), rows[row].indices.contains(column) else { return "" }
        return rows[row][column]
      }
    }

    func settingValue(_ value: String, at cell: InlineNoteTableCell) -> NoteMarkdownTable? {
      var updated = self
      switch cell {
      case .header(let column):
        guard updated.headers.indices.contains(column) else { return nil }
        updated.headers[column] = value
      case .body(let row, let column):
        guard updated.rows.indices.contains(row), updated.rows[row].indices.contains(column) else {
          return nil
        }
        updated.rows[row][column] = value
      }
      return updated
    }
  }

  enum InlineNoteTableEdit {
    static func insertingRow(
      in table: NoteMarkdownTable, aboveOrBelow row: Int, below: Bool
    ) -> NoteMarkdownTable? {
      guard table.rows.count < NoteDataMetrics.maxRows else { return nil }
      let index = min(max(below ? row + 1 : row, 0), table.rows.count)
      var updated = table
      updated.rows.insert(Array(repeating: "", count: table.headers.count), at: index)
      return updated
    }

    static func removingRow(in table: NoteMarkdownTable, at row: Int) -> NoteMarkdownTable? {
      guard table.rows.indices.contains(row), table.rows.count > 1 else { return nil }
      var updated = table
      updated.rows.remove(at: row)
      return updated
    }

    static func movingRow(
      in table: NoteMarkdownTable, at row: Int, by offset: Int
    ) -> NoteMarkdownTable? {
      let target = row + offset
      guard table.rows.indices.contains(row), table.rows.indices.contains(target) else { return nil }
      var updated = table
      let moved = updated.rows.remove(at: row)
      updated.rows.insert(moved, at: target)
      return updated
    }

    static func sorting(
      _ table: NoteMarkdownTable, by column: Int, ascending: Bool
    ) -> NoteMarkdownTable? {
      guard table.headers.indices.contains(column) else { return nil }
      let keyed = table.rows.enumerated().map { index, row -> (Int, String, Double?) in
        let value = row.indices.contains(column) ? row[column].trimmingCharacters(in: .whitespaces) : ""
        let number = InlineNoteTableMetrics.isNumeric(value)
          ? Double(value.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "%", with: "")) : nil
        return (index, value, number)
      }
      let sorted = keyed.sorted { lhs, rhs in
        if let left = lhs.2, let right = rhs.2, left != right {
          return ascending ? left < right : left > right
        }
        let order = lhs.1.localizedStandardCompare(rhs.1)
        if order == .orderedSame { return lhs.0 < rhs.0 }
        return ascending ? order == .orderedAscending : order == .orderedDescending
      }
      var updated = table
      updated.rows = sorted.map { table.rows[$0.0] }
      return updated
    }

    static func aligning(
      _ table: NoteMarkdownTable, column: Int, to alignment: NoteMarkdownTable.Alignment
    ) -> NoteMarkdownTable? {
      guard table.alignments.indices.contains(column) else { return nil }
      var updated = table
      updated.alignments[column] = alignment
      return updated
    }

    static func insertingColumn(
      in table: NoteMarkdownTable, at index: Int, title: String
    ) -> NoteMarkdownTable? {
      guard table.headers.count < NoteDataMetrics.maxColumns else { return nil }
      let position = min(max(index, 0), table.headers.count)
      var updated = table
      updated.headers.insert(title, at: position)
      updated.alignments.insert(.none, at: position)
      updated.rows = updated.rows.map { row in
        var copy = row
        copy.insert("", at: min(position, copy.count))
        return copy
      }
      return updated
    }

    static func removingColumn(
      in table: NoteMarkdownTable, at column: Int
    ) -> NoteMarkdownTable? {
      guard table.headers.indices.contains(column), table.headers.count > 1 else { return nil }
      var updated = table
      updated.headers.remove(at: column)
      if updated.alignments.indices.contains(column) { updated.alignments.remove(at: column) }
      updated.rows = updated.rows.map { row in
        var copy = row
        if copy.indices.contains(column) { copy.remove(at: column) }
        return copy
      }
      return updated
    }

    static func uniqueColumnTitle(in table: NoteMarkdownTable) -> String {
      let existing = Set(table.headers)
      var index = table.headers.count + 1
      var title = "Column \(index)"
      while existing.contains(title) {
        index += 1
        title = "Column \(index)"
      }
      return title
    }

    static func csv(_ table: NoteMarkdownTable) -> String {
      let rows = [table.headers] + table.rows
      return rows.map { row in
        row.map { cell -> String in
          guard cell.contains(",") || cell.contains("\"") || cell.contains("\n") else {
            return cell
          }
          return "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: ",")
      }.joined(separator: "\n")
    }
  }
#endif
