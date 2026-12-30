import Foundation

private enum Limits {
    static let documentUTF16 = 8_388_608, columns = 128, rows = 5_000, cellUTF16 = 4_096
    static let lineUTF16 = 65_536, tableUTF16 = 1_048_576, outputUTF16 = 4_194_304
    static let markerLineUTF16 = 8_192, markerFieldUTF16 = 1_024, lines = 200_000
    static let chartRows = 200
}

private struct Line { let text: String; let contentRange: NSRange; let lineEnding: String }

private func lines(in markdown: String) -> [Line] {
    let source = markdown as NSString
    var result: [Line] = []
    var location = 0
    while location < source.length {
        guard result.count < Limits.lines else { return [] }
        var start = 0, end = 0, contentsEnd = 0
        source.getLineStart(&start, end: &end, contentsEnd: &contentsEnd,
                            for: NSRange(location: location, length: 0))
        let range = NSRange(location: start, length: contentsEnd - start)
        result.append(Line(text: source.substring(with: range), contentRange: range,
            lineEnding: source.substring(
                with: NSRange(location: contentsEnd, length: end - contentsEnd))))
        guard end > location else { break }
        location = end
    }
    return result
}

private func isBlank(_ text: String) -> Bool {
    text.trimmingCharacters(in: .whitespaces).isEmpty
}
private func isTopLevel(_ text: String) -> Bool {
    guard let first = text.first else { return false }
    return first != " " && first != "\t"
}

private func isPipeFramed(_ line: String) -> Bool {
    guard line.hasPrefix("|") else { return false }
    let text = line.trimmingCharacters(in: .whitespaces)
    let prefix = text.dropLast()
    guard !prefix.isEmpty, text.last == "|" else { return false }
    return prefix.reversed().prefix(while: { $0 == "\\" }).count.isMultiple(of: 2)
}

private func cells(in line: String) -> [String]? {
    let text = line.trimmingCharacters(in: .whitespaces)
    var pipes: [String.Index] = []
    var index = text.startIndex
    while index < text.endIndex {
        let character = text[index]
        if character == "\\" {
            index = text.index(after: index)
            if index < text.endIndex { index = text.index(after: index) }
            continue
        }
        if character == "|" { pipes.append(index) }
        index = text.index(after: index)
    }
    guard let firstPipe = pipes.first else { return nil }

    var start = text.startIndex, end = text.endIndex
    if firstPipe == start { start = text.index(after: start) }
    if let lastPipe = pipes.last, lastPipe == text.index(before: end), end > start {
        end = lastPipe
    }
    var result: [String] = []
    var cellStart = start
    for pipe in pipes where pipe >= start && pipe < end {
        result.append(String(text[cellStart..<pipe]).trimmingCharacters(in: .whitespaces))
        cellStart = text.index(after: pipe)
    }
    result.append(String(text[cellStart..<end]).trimmingCharacters(in: .whitespaces))
    return result
}

private func alignment(of cell: String) -> NoteMarkdownTable.Alignment? {
    var body = cell
    let leading = body.first == ":", trailing = body.last == ":" && body.count > 1
    if leading { body.removeFirst() }
    if trailing { body.removeLast() }
    guard body.count >= 3, body.allSatisfy({ $0 == "-" }) else { return nil }
    switch (leading, trailing) {
    case (false, false): return NoteMarkdownTable.Alignment.none
    case (true, false): return .leading
    case (true, true): return .center
    case (false, true): return .trailing
    }
}

private func fenceOpening(_ line: String) -> (Character, Int)? {
    let spaces = line.prefix(while: { $0 == " " }).count
    guard spaces <= 3 else { return nil }
    let rest = line.dropFirst(spaces)
    guard let marker = rest.first, marker == "`" || marker == "~" else { return nil }
    let count = rest.prefix(while: { $0 == marker }).count
    return count >= 3 ? (marker, count) : nil
}

private func fenceCloses(_ line: String, marker: Character, count: Int) -> Bool {
    let spaces = line.prefix(while: { $0 == " " }).count
    guard spaces <= 3 else { return false }
    let rest = line.dropFirst(spaces)
    let run = rest.prefix(while: { $0 == marker }).count
    return run >= count && rest.dropFirst(run).allSatisfy { $0 == " " || $0 == "\t" }
}
private func isInterrupt(_ line: String) -> Bool {
    guard let first = line.first else { return false }
    if first == ">" { return true }
    if first == "#" {
        let hashes = line.prefix(while: { $0 == "#" })
        guard hashes.count <= 6 else { return false }
        if hashes.count == line.count { return true }
        let next = line[line.index(line.startIndex, offsetBy: hashes.count)]
        return next == " " || next == "\t"
    }
    return false
}

private func isSafeText(_ text: String, maxUTF16: Int) -> Bool {
    text.utf16.count <= maxUTF16 && !text.unicodeScalars.contains {
        let value = $0.value
        return value == 0 || value == 0x0A || value == 0x0D || value == 0x2028
            || value == 0x2029 || (0x01...0x08).contains(value) || value == 0x0B
            || value == 0x0C || (0x0E...0x1F).contains(value) || (0x7F...0x9F).contains(value)
    }
}

private func escapeCell(_ cell: String) -> String {
    var result = ""
    var escaped = false
    for character in cell {
        if escaped {
            result.append(character)
            escaped = false
        } else if character == "\\" {
            result.append(character)
            escaped = true
        } else {
            if character == "|" { result.append("\\") }
            result.append(character)
        }
    }
    return result
}
private func rowMarkdown(_ cells: [String]) -> String {
    "| " + cells.map { escapeCell($0) }.joined(separator: " | ") + " |"
}
private func delimiterMarkdown(_ alignments: [NoteMarkdownTable.Alignment]) -> String {
    rowMarkdown(alignments.map {
        switch $0 {
        case .none: "---"
        case .leading: ":---"
        case .center: ":---:"
        case .trailing: "---:"
        }
    })
}

private let markerPrefix = "fleck-table-chart", markerVersion = "v1", markerVersionV2 = "v2"
private let maxChartSeries = 4

private struct MarkerPayload: Codable {
    let version: Int; let kind: String; let title: String; let category: String; let value: String
}

private struct MarkerPayloadV2: Codable {
    let version: Int; let kind: String; let title: String; let category: String
    let values: [String]; let palette: String; let legend: Bool; let labels: Bool; let zero: Bool
}

private func markerLine(version: String, payload: some Encodable) -> String? {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(payload) else { return nil }
    let line = "<!-- \(markerPrefix) \(version) \(data.base64EncodedString()) -->"
    return line.utf16.count <= Limits.markerLineUTF16 ? line : nil
}

private func chartMarker(_ spec: NoteTableChartSpec) -> String? {
    guard isSafeText(spec.title, maxUTF16: Limits.markerFieldUTF16),
          isSafeText(spec.categoryHeader, maxUTF16: Limits.markerFieldUTF16),
          (1...maxChartSeries).contains(spec.valueHeaders.count),
          spec.valueHeaders.allSatisfy({ isSafeText($0, maxUTF16: Limits.markerFieldUTF16) })
    else { return nil }
    if spec.isVersion1Compatible {
        return markerLine(version: markerVersion, payload: MarkerPayload(
            version: 1, kind: spec.kind.rawValue, title: spec.title,
            category: spec.categoryHeader, value: spec.valueHeaders[0]))
    }
    return markerLine(version: markerVersionV2, payload: MarkerPayloadV2(
        version: 2, kind: spec.kind.rawValue, title: spec.title, category: spec.categoryHeader,
        values: spec.valueHeaders, palette: spec.palette.rawValue, legend: spec.showsLegend,
        labels: spec.showsValues, zero: spec.startsAtZero))
}

private func parseChartMarker(_ line: String) -> (recognized: Bool, spec: NoteTableChartSpec?) {
    let text = line.trimmingCharacters(in: .whitespaces)
    guard text.hasPrefix("<!--"), text.hasSuffix("-->"), text.utf16.count <= Limits.markerLineUTF16
    else { return (false, nil) }
    let body = text.dropFirst(4).dropLast(3)
    guard !body.contains("--") else { return (false, nil) }
    let tokens = body
        .split(whereSeparator: { $0 == " " || $0 == "\t" })
    guard tokens.count >= 2, tokens[0] == markerPrefix[...],
          tokens[1] == markerVersion[...] || tokens[1] == markerVersionV2[...]
    else { return (false, nil) }
    guard tokens.count == 3, let data = Data(base64Encoded: String(tokens[2]))
    else { return (true, nil) }
    let safe: (String) -> Bool = { isSafeText($0, maxUTF16: Limits.markerFieldUTF16) }
    if tokens[1] == markerVersion[...] {
        guard let payload = try? JSONDecoder().decode(MarkerPayload.self, from: data),
              payload.version == 1,
              let kind = NoteTableChartSpec.Kind(rawValue: payload.kind),
              kind == .bar || kind == .line,
              safe(payload.title), safe(payload.category), safe(payload.value)
        else { return (true, nil) }
        return (true, NoteTableChartSpec(
            kind: kind, title: payload.title,
            categoryHeader: payload.category, valueHeader: payload.value))
    }
    guard let payload = try? JSONDecoder().decode(MarkerPayloadV2.self, from: data),
          payload.version == 2,
          let kind = NoteTableChartSpec.Kind(rawValue: payload.kind),
          let palette = NoteTableChartSpec.Palette(rawValue: payload.palette),
          (1...maxChartSeries).contains(payload.values.count),
          safe(payload.title), safe(payload.category), payload.values.allSatisfy(safe)
    else { return (true, nil) }
    return (true, NoteTableChartSpec(
        kind: kind, title: payload.title, categoryHeader: payload.category,
        valueHeaders: payload.values, palette: palette, showsLegend: payload.legend,
        showsValues: payload.labels, startsAtZero: payload.zero))
}

private enum NumberParse { case value(Double), invalid, nonFinite }

private func isDecimal(_ text: String) -> Bool {
    let scalars = text.unicodeScalars.map(\.value)
    var index = 0
    if index < scalars.count, scalars[index] == 43 || scalars[index] == 45 { index += 1 }
    var digits = 0
    while index < scalars.count, scalars[index] >= 48, scalars[index] <= 57 {
        digits += 1; index += 1
    }
    if index < scalars.count, scalars[index] == 46 {
        index += 1
        while index < scalars.count, scalars[index] >= 48, scalars[index] <= 57 {
            digits += 1; index += 1
        }
    }
    guard digits > 0 else { return false }
    if index < scalars.count, scalars[index] == 69 || scalars[index] == 101 {
        index += 1
        if index < scalars.count, scalars[index] == 43 || scalars[index] == 45 { index += 1 }
        var exponentDigits = 0
        while index < scalars.count, scalars[index] >= 48, scalars[index] <= 57 {
            exponentDigits += 1; index += 1
        }
        guard exponentDigits > 0 else { return false }
    }
    return index == scalars.count
}

private func parseNumber(_ raw: String) -> NumberParse {
    let text = raw.trimmingCharacters(in: .whitespaces)
    if let value = Double(text), !value.isFinite { return .nonFinite }
    guard isDecimal(text), let value = Double(text) else { return .invalid }
    return .value(value)
}

private func chartFailure(
    _ code: NoteTableChartSpec.DataError.Code, row: Int? = nil, _ detail: String
) -> Result<[NoteTableChartSpec.Point], NoteTableChartSpec.DataError> {
    .failure(.init(code: code, row: row, detail: detail))
}

public struct NoteMarkdownTable: Equatable, Sendable {
    public enum Alignment: String, Equatable, Sendable {
        case none, leading, center, trailing
    }

    public struct Block: Equatable, Sendable {
        public let table: NoteMarkdownTable; public let sourceRange: NSRange
        public let lineEnding: String; public let chart: NoteTableChartSpec?
        public let chartRange: NSRange?
    }

    public var headers: [String]; public var rows: [[String]]; public var alignments: [Alignment]

    public init(headers: [String], rows: [[String]], alignments: [Alignment]) {
        self.headers = headers; self.rows = rows; self.alignments = alignments
    }

    public func markdown(lineEnding: String) -> String? {
        guard lineEnding == "\n" || lineEnding == "\r\n" || lineEnding == "\r",
              !headers.isEmpty, headers.count <= Limits.columns,
              rows.count <= Limits.rows, headers.count == alignments.count,
              rows.allSatisfy({ $0.count == headers.count }),
              headers.allSatisfy({ isSafeText($0, maxUTF16: Limits.cellUTF16) }),
              rows.allSatisfy({ row in
                  row.allSatisfy { isSafeText($0, maxUTF16: Limits.cellUTF16) }
              })
        else { return nil }

        var totalUTF16 = headers.reduce(0) { $0 + $1.utf16.count }
        for row in rows { for cell in row { totalUTF16 += cell.utf16.count } }
        guard totalUTF16 <= Limits.tableUTF16 else { return nil }

        let lines = [rowMarkdown(headers), delimiterMarkdown(alignments)]
            + rows.map { rowMarkdown($0) }
        let output = lines.joined(separator: lineEnding)
        return output.utf16.count <= Limits.outputUTF16 ? output : nil
    }

    package static func rebaseBlocks(
        _ blocks: [Block], from previous: String, to current: String,
        oldEdit: NSRange, newEdit: NSRange
    ) -> [Block]? {
        let oldText = previous as NSString
        let newText = current as NSString
        guard oldEdit.location == newEdit.location,
              oldText.length <= Limits.documentUTF16, newText.length <= Limits.documentUTF16
        else { return nil }
        if NSMaxRange(oldEdit) == oldText.length, NSMaxRange(newEdit) == newText.length,
           let start = separatedPlainTail(in: oldText, containing: oldEdit.location),
           start == separatedPlainTail(in: newText, containing: newEdit.location),
           (max(oldText.length, newText.length) <= Limits.lines ||
            start < min(oldText.length, newText.length)) {
            return blocks
        }
        guard let oldLine = inertLine(in: oldText, containing: oldEdit),
              let newLine = inertLine(in: newText, containing: newEdit),
              oldLine.start == newLine.start,
              isTopLevel(oldLine.text) == isTopLevel(newLine.text),
              isInterrupt(oldLine.text) == isInterrupt(newLine.text),
              oldText.length - NSMaxRange(oldEdit) == newText.length - NSMaxRange(newEdit)
        else { return nil }
        let delta = newEdit.length - oldEdit.length
        func moved(_ range: NSRange) -> NSRange? {
            if NSMaxRange(range) <= oldEdit.location { return range }
            guard range.location >= NSMaxRange(oldEdit) else { return nil }
            return NSRange(location: range.location + delta, length: range.length)
        }
        var shifted: [Block] = []
        shifted.reserveCapacity(blocks.count)
        for block in blocks {
            guard let sourceRange = moved(block.sourceRange) else { return nil }
            var chartRange: NSRange?
            if let range = block.chartRange {
                guard let updated = moved(range) else { return nil }
                chartRange = updated
            }
            shifted.append(Block(
                table: block.table, sourceRange: sourceRange, lineEnding: block.lineEnding,
                chart: block.chart, chartRange: chartRange))
        }
        return shifted
    }

    private static func separatedPlainTail(in source: NSString, containing location: Int) -> Int? {
        let end = source.length
        var start = end
        while start > 0 {
            let value = source.character(at: start - 1)
            if value == 0x0A { break }
            guard end - start < Limits.lineUTF16, isInertASCII(value) else { return nil }
            start -= 1
        }
        guard location >= start, start >= 2,
              source.character(at: start - 1) == 0x0A, source.character(at: start - 2) == 0x0A
        else { return nil }
        return start
    }

    private static func isInertASCII(_ value: UInt16) -> Bool {
        switch value {
        case 0x3C, 0x3E, 0x60, 0x7C, 0x7E: return false
        case 0x20...0x7E: return true
        default: return false
        }
    }

    private static func inertLine(
        in source: NSString, containing range: NSRange
    ) -> (start: Int, text: String)? {
        guard range.location >= 0, range.location < source.length,
              range.length >= 0, range.length <= source.length - range.location
        else { return nil }
        var start = 0
        var end = 0
        source.getLineStart(&start, end: nil, contentsEnd: &end,
                            for: NSRange(location: range.location, length: 0))
        guard NSMaxRange(range) <= end, end - start <= Limits.lineUTF16 else { return nil }
        let text = source.substring(with: NSRange(location: start, length: end - start))
        guard !isBlank(text), text.utf8.allSatisfy({ isInertASCII(UInt16($0)) }) else { return nil }
        return (start, text)
    }

    public static func blocks(in markdown: String) -> [Block] {
        guard markdown.utf16.count <= Limits.documentUTF16 else { return [] }
        let allLines = lines(in: markdown)
        var blocks: [Block] = []
        var fence: (Character, Int)?
        var inComment = false
        var index = 0

        while index < allLines.count {
            let line = allLines[index]
            if let active = fence {
                if fenceCloses(line.text, marker: active.0, count: active.1) { fence = nil }
                index += 1
                continue
            }
            let text = line.text.trimmingCharacters(in: .whitespaces)
            if inComment || text.hasPrefix("<!--") {
                inComment = !text.contains("-->")
                index += 1
                continue
            }
            if let opening = fenceOpening(line.text) {
                fence = opening; index += 1; continue
            }
            guard index + 1 < allLines.count, isTopLevel(line.text),
                  !isInterrupt(line.text), line.text.utf16.count <= Limits.lineUTF16
            else { index += 1; continue }

            let delimiterLine = allLines[index + 1]
            guard isTopLevel(delimiterLine.text),
                  delimiterLine.text.utf16.count <= Limits.lineUTF16,
                  index == 0 || isBlank(allLines[index - 1].text)
                    || (isPipeFramed(line.text) && isPipeFramed(delimiterLine.text)),
                  let headers = cells(in: line.text),
                  let delimiterCells = cells(in: delimiterLine.text),
                  headers.count == delimiterCells.count,
                  headers.count <= Limits.columns,
                  headers.allSatisfy({ $0.utf16.count <= Limits.cellUTF16 })
            else { index += 1; continue }
            let alignments = delimiterCells.compactMap { alignment(of: $0) }
            guard alignments.count == headers.count else { index += 1; continue }

            var rows: [[String]] = []
            var rowIndex = index + 2
            var invalid = false
            while rowIndex < allLines.count {
                let candidate = allLines[rowIndex]
                if isBlank(candidate.text) || fenceOpening(candidate.text) != nil ||
                    isInterrupt(candidate.text) || candidate.text.hasPrefix("<!--")
                { break }
                guard isTopLevel(candidate.text),
                      candidate.text.utf16.count <= Limits.lineUTF16,
                      let row = cells(in: candidate.text), row.count == headers.count
                else {
                    invalid = candidate.text.trimmingCharacters(in: .whitespaces).hasPrefix("|")
                    break
                }
                guard row.allSatisfy({ $0.utf16.count <= Limits.cellUTF16 })
                else { invalid = true; break }
                rows.append(row)
                if rows.count > Limits.rows { invalid = true; break }
                rowIndex += 1
            }
            if invalid { index += 1; continue }

            let lastLine = rows.isEmpty ? delimiterLine : allLines[rowIndex - 1]
            let end = lastLine.contentRange.location + lastLine.contentRange.length
            let length = end - line.contentRange.location
            guard length > 0, length <= Limits.tableUTF16 else { index += 1; continue }

            var chart: NoteTableChartSpec?
            var chartRange: NSRange?
            if rowIndex < allLines.count {
                let separated = isBlank(allLines[rowIndex].text)
                let markerIndex = rowIndex + (separated ? 1 : 0)
                if markerIndex < allLines.count {
                    let marker = allLines[markerIndex]
                    if isTopLevel(marker.text) {
                        let parsed = parseChartMarker(marker.text)
                        chart = parsed.spec
                        if parsed.recognized && (separated || chart != nil) {
                            chartRange = marker.contentRange
                        }
                    }
                }
            }
            let table = NoteMarkdownTable(headers: headers, rows: rows, alignments: alignments)
            let ending = line.lineEnding
            blocks.append(Block(
                table: table,
                sourceRange: NSRange(location: line.contentRange.location, length: length),
                lineEnding: ["\r\n", "\r", "\n"].contains(ending) ? ending : "\n",
                chart: chart, chartRange: chartRange))
            index = rowIndex
        }
        return blocks
    }
}

public struct NoteTableChartSpec: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Equatable, Sendable {
        case bar, line, area, stacked, donut

        public var title: String {
            switch self {
            case .bar: "Bar"
            case .line: "Line"
            case .area: "Area"
            case .stacked: "Stacked"
            case .donut: "Donut"
            }
        }

        public var allowsMultipleSeries: Bool { self != .donut }
    }

    public enum Palette: String, CaseIterable, Equatable, Sendable {
        case ink, signal

        public var title: String { self == .ink ? "Ink" : "Signal" }
    }

    public struct Point: Equatable, Sendable {
        public let category: String; public let value: Double
    }

    public struct DataError: Error, LocalizedError, Equatable, Sendable {
        public enum Code: String, Equatable, Sendable {
            case tableTooLarge, noColumns, noDataRows, invalidHeader
            case rowWidthMismatch, invalidNumber, nonFiniteNumber, numberOutOfRange
        }

        public let code: Code; public let row: Int?; public let detail: String

        public var errorDescription: String? {
            row.map { "Row \($0): \(detail)" } ?? detail
        }
    }

    public static let maxSeries = maxChartSeries

    public var kind: Kind; public var title: String
    public var categoryHeader: String; public var valueHeaders: [String]
    public var palette: Palette
    public var showsLegend: Bool; public var showsValues: Bool; public var startsAtZero: Bool

    public var valueHeader: String {
        get { valueHeaders.first ?? "" }
        set {
            if valueHeaders.isEmpty { valueHeaders = [newValue] } else { valueHeaders[0] = newValue }
        }
    }

    public init(kind: Kind, title: String, categoryHeader: String, valueHeader: String) {
        self.init(kind: kind, title: title, categoryHeader: categoryHeader, valueHeaders: [valueHeader])
    }

    public init(
        kind: Kind, title: String, categoryHeader: String, valueHeaders: [String],
        palette: Palette = .ink, showsLegend: Bool = true, showsValues: Bool = false,
        startsAtZero: Bool = true
    ) {
        self.kind = kind; self.title = title
        self.categoryHeader = categoryHeader; self.valueHeaders = valueHeaders
        self.palette = palette; self.showsLegend = showsLegend
        self.showsValues = showsValues; self.startsAtZero = startsAtZero
    }

    var isVersion1Compatible: Bool {
        (kind == .bar || kind == .line) && valueHeaders.count == 1 && palette == .ink
            && showsLegend && !showsValues && startsAtZero
    }

    public func markdownMarker() -> String? {
        chartMarker(self)
    }

    public func points(in table: NoteMarkdownTable) -> Result<[Point], DataError> {
        guard table.headers.count <= Limits.columns, table.rows.count <= Limits.chartRows else {
            return chartFailure(.tableTooLarge, "Charts can plot up to \(Limits.chartRows) data rows.")
        }
        guard !table.headers.isEmpty else {
            return chartFailure(.noColumns, "The table has no columns.")
        }
        guard !categoryHeader.isEmpty else {
            return chartFailure(.invalidHeader, "The category header name is empty.")
        }
        guard !valueHeader.isEmpty else {
            return chartFailure(.invalidHeader, "The value header name is empty.")
        }

        let categories = table.headers.indices.filter { table.headers[$0] == categoryHeader }
        guard categories.count == 1 else {
            return chartFailure(.invalidHeader, categories.isEmpty
                ? "The category header “\(categoryHeader)” was not found."
                : "The category header “\(categoryHeader)” appears more than once.")
        }
        let values = table.headers.indices.filter { table.headers[$0] == valueHeader }
        guard values.count == 1 else {
            return chartFailure(.invalidHeader, values.isEmpty
                ? "The value header “\(valueHeader)” was not found."
                : "The value header “\(valueHeader)” appears more than once.")
        }
        let categoryIndex = categories[0], valueIndex = values[0]
        guard categoryIndex != valueIndex else {
            return chartFailure(.invalidHeader,
                "The category and value headers name the same column.")
        }
        guard !table.rows.isEmpty else {
            return chartFailure(.noDataRows, "The table has no data rows to chart.")
        }

        var points: [Point] = []
        points.reserveCapacity(table.rows.count)
        for (offset, row) in table.rows.enumerated() {
            guard row.count == table.headers.count else {
                return chartFailure(.rowWidthMismatch, row: offset + 1,
                    "Expected \(table.headers.count) cells but found \(row.count).")
            }
            let rawValue = row[valueIndex]
            guard rawValue.utf16.count <= Limits.cellUTF16,
                  row[categoryIndex].utf16.count <= Limits.cellUTF16 else {
                return chartFailure(.tableTooLarge, row: offset + 1,
                    "A chart cell exceeds the size limit.")
            }
            switch parseNumber(rawValue) {
            case .value(let value):
                guard abs(value) <= 1e100 else {
                    return chartFailure(.numberOutOfRange, row: offset + 1,
                        "Column \(valueIndex + 1) contains a number too large to plot.")
                }
                points.append(Point(category: row[categoryIndex], value: value))
            case .invalid:
                return chartFailure(.invalidNumber, row: offset + 1,
                    "Column \(valueIndex + 1) expected a number, found “\(String(rawValue.prefix(40)))”.")
            case .nonFinite:
                return chartFailure(.nonFiniteNumber, row: offset + 1,
                    "Column \(valueIndex + 1) expected a finite number, found “\(String(rawValue.prefix(40)))”.")
            }
        }
        return .success(points)
    }
}

public struct NoteTableChartData: Equatable, Sendable {
    public struct Series: Equatable, Sendable {
        public let name: String; public let values: [Double?]
    }

    public struct SkippedCell: Equatable, Sendable {
        public let row: Int; public let column: Int; public let header: String; public let text: String
    }

    public let categories: [String]; public let series: [Series]; public let skipped: [SkippedCell]
}

private func lenientNumber(_ raw: String) -> NumberParse {
    var text = raw.trimmingCharacters(in: .whitespaces)
    var sign = ""
    if let first = text.first, first == "-" || first == "+" {
        sign = String(first); text.removeFirst()
    }
    if let first = text.first, "$€£¥".contains(first) { text.removeFirst() }
    if text.hasSuffix("%") { text.removeLast() }
    text = text.trimmingCharacters(in: .whitespaces)
    if text.contains(",") {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let groups = parts[0].split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count <= 2, groups.count > 1, (1...3).contains(groups[0].count),
              groups.dropFirst().allSatisfy({ $0.count == 3 })
        else { return .invalid }
        text = text.replacingOccurrences(of: ",", with: "")
    }
    return parseNumber(sign + text)
}

private func isNumericColumn(_ table: NoteMarkdownTable, _ column: Int) -> Bool {
    let cells = table.rows.compactMap { $0.indices.contains(column) ? $0[column] : nil }
        .filter { !isBlank($0) }
    guard !cells.isEmpty else { return false }
    let numbers = cells.filter { if case .value = lenientNumber($0) { true } else { false } }
    return numbers.count * 2 >= cells.count
}

private let temporalWords: Set<String> = [
    "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
    "january", "february", "march", "april", "june", "july", "august", "september", "october",
    "november", "december", "mon", "tue", "wed", "thu", "fri", "sat", "sun", "monday", "tuesday",
    "wednesday", "thursday", "friday", "saturday", "sunday",
]

private func looksTemporal(_ value: String) -> Bool {
    let text = value.trimmingCharacters(in: .whitespaces).lowercased()
    guard !text.isEmpty else { return false }
    let first = text.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "/" || $0 == "." })
        .first.map(String.init) ?? text
    if temporalWords.contains(first) { return true }
    if text.range(of: #"^(q[1-4]|h[12]|w(ee)?k ?\d{1,2})( ?'?\d{2,4})?$"#, options: .regularExpression) != nil {
        return true
    }
    if text.range(of: #"^(19|20)\d{2}([-/.]\d{1,2}([-/.]\d{1,2})?)?$"#, options: .regularExpression) != nil {
        return true
    }
    return text.range(of: #"^\d{1,2}[-/.]\d{1,2}([-/.]\d{2,4})?$"#, options: .regularExpression) != nil
}

extension NoteTableChartSpec {
    private static func failure(
        _ code: DataError.Code, row: Int? = nil, _ detail: String
    ) -> Result<NoteTableChartData, DataError> {
        .failure(.init(code: code, row: row, detail: detail))
    }

    private func uniqueColumn(_ header: String, in table: NoteMarkdownTable) -> Int? {
        let matches = table.headers.indices.filter { table.headers[$0] == header }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Headers this chart names that the table no longer has exactly once.
    public func missingHeaders(in table: NoteMarkdownTable) -> [String] {
        ([categoryHeader] + valueHeaders).filter { uniqueColumn($0, in: table) == nil }
    }

    /// Reads the plotted values. Cells that aren't numbers are skipped and reported
    /// instead of failing the whole chart; the table itself is never changed.
    public func data(in table: NoteMarkdownTable) -> Result<NoteTableChartData, DataError> {
        guard table.headers.count <= Limits.columns, table.rows.count <= Limits.chartRows else {
            return Self.failure(.tableTooLarge, "Charts can plot up to \(Limits.chartRows) data rows.")
        }
        guard !table.headers.isEmpty else { return Self.failure(.noColumns, "The table has no columns.") }
        guard !categoryHeader.isEmpty, !valueHeaders.isEmpty, !valueHeaders.contains("") else {
            return Self.failure(.invalidHeader, "Choose a label column and at least one number column.")
        }
        guard valueHeaders.count <= Self.maxSeries else {
            return Self.failure(.invalidHeader, "Charts can show up to \(Self.maxSeries) number columns.")
        }
        guard let categoryIndex = uniqueColumn(categoryHeader, in: table) else {
            return Self.failure(.invalidHeader,
                "The label column “\(categoryHeader)” is missing or appears more than once.")
        }
        let plotted = kind.allowsMultipleSeries ? valueHeaders : [valueHeaders[0]]
        var valueIndices: [Int] = []
        for header in plotted {
            guard let index = uniqueColumn(header, in: table) else {
                return Self.failure(.invalidHeader,
                    "The number column “\(header)” is missing or appears more than once.")
            }
            guard index != categoryIndex, !valueIndices.contains(index) else {
                return Self.failure(.invalidHeader, "Each chart column can be used only once.")
            }
            valueIndices.append(index)
        }
        guard !table.rows.isEmpty else {
            return Self.failure(.noDataRows, "The table has no data rows to chart.")
        }

        var categories: [String] = []
        var values = Array(repeating: [Double?](), count: valueIndices.count)
        var skipped: [NoteTableChartData.SkippedCell] = []
        for (offset, row) in table.rows.enumerated() {
            guard row.count == table.headers.count else {
                return Self.failure(.rowWidthMismatch, row: offset + 1,
                    "Expected \(table.headers.count) cells but found \(row.count).")
            }
            guard row[categoryIndex].utf16.count <= Limits.cellUTF16 else {
                return Self.failure(.tableTooLarge, row: offset + 1, "A chart cell exceeds the size limit.")
            }
            categories.append(row[categoryIndex])
            for (series, column) in valueIndices.enumerated() {
                let raw = row[column]
                var value: Double?
                if raw.utf16.count <= Limits.cellUTF16, case .value(let number) = lenientNumber(raw),
                   abs(number) <= 1e100, kind != .donut || number >= 0 {
                    value = number
                }
                if value == nil {
                    skipped.append(.init(row: offset + 1, column: column + 1,
                        header: table.headers[column], text: String(raw.prefix(40))))
                }
                values[series].append(value)
            }
        }
        guard values.contains(where: { $0.contains { $0 != nil } }) else {
            let first = skipped.first
            return Self.failure(.invalidNumber, row: first?.row,
                "“\(plotted[0])” has no numbers to plot.")
        }
        return .success(NoteTableChartData(
            categories: categories,
            series: zip(plotted, values).map { .init(name: $0, values: $1) },
            skipped: skipped))
    }

    /// The chart one click on a table inserts: labels from the first text column,
    /// the first number column as values, and a line when the labels read as time.
    public static func suggested(for table: NoteMarkdownTable) -> NoteTableChartSpec? {
        guard table.headers.count >= 2, !table.rows.isEmpty,
              table.rows.count <= Limits.chartRows else { return nil }
        let numeric = table.headers.indices.filter { isNumericColumn(table, $0) }
        let unique = table.headers.indices.filter { column in
            !table.headers[column].isEmpty
                && table.headers.filter { $0 == table.headers[column] }.count == 1
        }
        let category = unique.first { !numeric.contains($0) } ?? unique.first
        guard let category,
              let value = unique.first(where: { $0 != category && numeric.contains($0) })
        else { return nil }
        let labels = table.rows.map { $0.indices.contains(category) ? $0[category] : "" }
        let temporal = !labels.isEmpty && labels.allSatisfy(looksTemporal)
        let spec = NoteTableChartSpec(
            kind: temporal ? .line : .bar,
            title: "\(table.headers[value]) by \(table.headers[category])",
            categoryHeader: table.headers[category], valueHeader: table.headers[value])
        guard case .success = spec.data(in: table), spec.markdownMarker() != nil else { return nil }
        return spec
    }

    /// Replaces column names the table no longer has with the closest available
    /// columns. Returns nil when no complete, plottable replacement exists.
    public func repaired(for table: NoteMarkdownTable) -> NoteTableChartSpec? {
        let missing = Set(missingHeaders(in: table))
        guard !missing.isEmpty else { return nil }
        let unique = table.headers.indices.filter { column in
            !table.headers[column].isEmpty
                && table.headers.filter { $0 == table.headers[column] }.count == 1
        }
        let numeric = unique.filter { isNumericColumn(table, $0) }
        var used = Set(([categoryHeader] + valueHeaders).filter { !missing.contains($0) }
            .compactMap { uniqueColumn($0, in: table) })
        var result = self
        if missing.contains(categoryHeader) {
            guard let column = unique.first(where: { !used.contains($0) && !numeric.contains($0) })
                ?? unique.first(where: { !used.contains($0) }) else { return nil }
            result.categoryHeader = table.headers[column]
            used.insert(column)
        }
        for (index, header) in valueHeaders.enumerated() where missing.contains(header) {
            guard let column = numeric.first(where: { !used.contains($0) }) else { return nil }
            result.valueHeaders[index] = table.headers[column]
            used.insert(column)
        }
        guard case .success = result.data(in: table), result.markdownMarker() != nil else { return nil }
        return result
    }
}

extension NoteMarkdownTable {
    /// The number a cell shows, accepting currency symbols, grouping commas, and percents.
    public static func numericValue(_ cell: String) -> Double? {
        if case .value(let value) = lenientNumber(cell) { return value }
        return nil
    }

    /// Rows ordered by one column: numbers by value before other text, text by
    /// localized comparison, blank cells last. The sort is stable for equal cells.
    public func sortingRows(byColumn column: Int, ascending: Bool) -> NoteMarkdownTable {
        guard headers.indices.contains(column), rows.allSatisfy({ $0.count == headers.count })
        else { return self }
        let keyed = rows.enumerated().map { offset, row in
            (offset: offset, row: row, text: row[column].trimmingCharacters(in: .whitespaces),
             number: Self.numericValue(row[column]))
        }
        var copy = self
        copy.rows = keyed.sorted { lhs, rhs in
            if lhs.text.isEmpty != rhs.text.isEmpty { return rhs.text.isEmpty }
            if (lhs.number == nil) != (rhs.number == nil) { return lhs.number != nil }
            let order: ComparisonResult
            if let left = lhs.number, let right = rhs.number {
                order = left < right ? .orderedAscending : left > right ? .orderedDescending : .orderedSame
            } else {
                order = lhs.text.localizedStandardCompare(rhs.text)
            }
            if order == .orderedSame { return lhs.offset < rhs.offset }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }.map(\.row)
        return copy
    }
}
