#if os(macOS)
  import AppKit
  import FleckCore
  import Foundation
  import Testing

  @testable import FleckApp

  @Test func inlineSourceContainsMatchesStringContainsForMarkersAndBridgedText() {
    let long = String(repeating: "Long 🧪 prefix. ", count: 2048)
    let bridged = NSString(string: long + "```fleck-table-chart\n") as String
    for source in [
      "", "|", "a | b", "---", "|---|", "- -- ---", "```fleck-table-chart", "fleck-table-chart-x",
      "fleck-table-char", "e\u{301}---", "a\0|\0---", long, bridged,
    ] {
      for needle in ["|", "---", "fleck-table-chart"] as [StaticString] {
        #expect(
          inlineSourceContains(source, needle) == source.contains("\(needle)"),
          "\(needle) in \(source.prefix(24))")
      }
    }
  }

  @Test func inlineSourceComparisonPreservesExactBytesThroughStorageBridging() {
    let prefix = String(repeating: "Long 🧪 prefix. ", count: 2048)
    for (lhs, rhs) in [
      ("", ""), ("", "\0"), ("a\0z", "a\0x"), ("é", "e\u{301}"),
      (prefix + "x", prefix + "y"), (prefix + "👩🏽‍💻", prefix + "👩🏽‍💻"),
      (prefix + "\r\n", prefix + "\n"),
    ] {
      let storage = NSMutableString(string: lhs)
      let display = storage as String
      var normalized = rhs
      normalized.makeContiguousUTF8()
      #expect(inlineSourceBytesMatch(display, normalized) == lhs.utf8.elementsEqual(rhs.utf8))
      #expect(inlineSourceBytesMatch(normalized, display) == rhs.utf8.elementsEqual(lhs.utf8))
    }
  }

  @Test func inlineNativeSourceCopiesBridgedStringsToContiguousUTF8() {
    let cases = ["", "plain", "é e\u{301} 🧪👩🏽‍💻", String(repeating: "Long 🧪 text. ", count: 4096)]
    for text in cases {
      let bridged = NSMutableString(string: text) as String
      let native = inlineNativeSource(bridged)
      #expect(native.utf8.withContiguousStorageIfAvailable { _ in () } != nil)
      #expect(native.utf8.elementsEqual(text.utf8))
    }
  }

  @MainActor @Test func sourceChangeMatchesTheUTF16ReferenceForBridgedAndNativeStrings() {
    func reference(_ previous: String, _ current: String) -> (Int, Int, Int) {
      let old = previous.utf16
      let new = current.utf16
      let prefix = zip(old, new).prefix(while: { $0 == $1 }).count
      let shared = zip(old.reversed(), new.reversed())
        .prefix(min(old.count, new.count) - prefix).prefix(while: { $0 == $1 }).count
      return (prefix, old.count - shared, new.count - shared)
    }
    let long = String(repeating: "Row | 12 | 34\n", count: 3000)
    let pairs: [(String, String)] = [
      ("", ""), ("", "a"), ("a", ""), ("abc", "abc"), ("abc", "abxc"), ("abxc", "abc"),
      ("aaa", "aa"), ("aa", "aaa"), ("😀 x", "😁 x"), ("é", "e\u{301}"),
      (long, long + "!"), (long, "!" + long),
      (long, String(long.prefix(40_000)) + "x" + String(long.dropFirst(40_000))),
    ]
    for (previous, current) in pairs {
      let expected = reference(previous, current)
      for bridged in [false, true] {
        let a = bridged ? NSMutableString(string: previous) as String : previous
        let b = bridged ? NSMutableString(string: current) as String : current
        let change = InlineNoteDataIndex.SourceChange(previous: a, current: b)
        #expect((change.prefix, change.previousSuffix, change.currentSuffix) == expected)
      }
    }
  }

  @MainActor
  private final class GeometryShiftObserver: NSObject {
    let prior: String?
    private(set) var result: Bool?

    init(prior: String?) { self.prior = prior }

    @objc func storageWillProcess(_ notification: Notification) {
      guard let storage = notification.object as? NSTextStorage else { return }
      result = InlineNoteDataIndex.isPlainLineShift(in: storage, from: prior)
    }
  }

  @MainActor @Test func geometryShiftRequiresDirectSourceAndAnInertInteriorEdit() {
    func qualifies(_ body: String, offset: Int, length: Int, replacement: String,
                   directSource: Bool = true) -> Bool? {
      let storage = NSTextStorage(string: body)
      let observer = GeometryShiftObserver(prior: directSource ? body : nil)
      NotificationCenter.default.addObserver(
        observer, selector: #selector(GeometryShiftObserver.storageWillProcess(_:)),
        name: NSTextStorage.willProcessEditingNotification, object: storage
      )
      defer { NotificationCenter.default.removeObserver(observer) }
      storage.replaceCharacters(in: NSRange(location: offset, length: length), with: replacement)
      return observer.result
    }
    #expect(qualifies("# Weekly\n", offset: 5, length: 0, replacement: "x") == true)
    #expect(qualifies("# Weekxly\n", offset: 6, length: 1, replacement: "") == true)
    let ascii661 = String(repeating: "a", count: 661) + "\n"
    #expect(qualifies(ascii661, offset: 0, length: 0, replacement: "x") == true)
    #expect(qualifies("x" + ascii661, offset: 0, length: 1, replacement: "") == true)
    #expect(qualifies(String(repeating: "a", count: 1024) + "\n", offset: 0, length: 0, replacement: "x") == false)
    #expect(qualifies("Weekly notes\n", offset: 0, length: 0, replacement: "x") == true)
    #expect(qualifies("xWeekly notes\n", offset: 0, length: 1, replacement: "") == true)
    #expect(qualifies("Weekly notes\n", offset: 0, length: 0, replacement: "\n") == false)
    #expect(qualifies("Weekly notes\n", offset: 0, length: 0, replacement: "xy") == false)
    #expect(qualifies("Weekly|Total\n", offset: 0, length: 0, replacement: "x") == false)
    #expect(qualifies("| Weekly | Total |\n", offset: 0, length: 0, replacement: "x") == false)
    #expect(qualifies("# Weekly\n", offset: 5, length: 0, replacement: "x", directSource: false) == false)
    #expect(qualifies("# Weekly\n", offset: 5, length: 0, replacement: "|") == false)
    #expect(qualifies("| Weekly | Total |", offset: 6, length: 0, replacement: "x") == false)
    #expect(qualifies("# Weekly\n", offset: 1, length: 0, replacement: "x") == false)
    #expect(qualifies("Café notes\n", offset: 9, length: 0, replacement: "x") == true)
    #expect(qualifies("Footer", offset: 6, length: 0, replacement: "x") == false)
    let line = String(repeating: "x", count: 1022) + "é"
    #expect(qualifies(line + "\r\n", offset: 1023, length: 0, replacement: "·") == true)
    #expect(qualifies(line + "x\r\n", offset: 1024, length: 0, replacement: "·") == false)
    #expect(qualifies(line + "xx\r\n", offset: 1024, length: 1, replacement: "") == false)
    #expect(qualifies(line + "\r\n", offset: 1024, length: 0, replacement: "x") == false)
  }

  @MainActor @Test func geometryShiftCoversOrdinaryTypingAndKeepsParsedBlocks() throws {
    func qualifies(_ body: String, _ range: NSRange, _ replacement: String) -> Bool {
      let storage = NSTextStorage(string: body)
      let observer = GeometryShiftObserver(prior: body)
      NotificationCenter.default.addObserver(
        observer, selector: #selector(GeometryShiftObserver.storageWillProcess(_:)),
        name: NSTextStorage.willProcessEditingNotification, object: storage
      )
      defer { NotificationCenter.default.removeObserver(observer) }
      storage.replaceCharacters(in: range, with: replacement)
      return observer.result == true
    }
    let chart = NoteTableChartSpec(
      kind: .bar, title: "Total", categoryHeader: "Week", valueHeader: "Total")
    let marker = try #require(chart.markdownMarker())
    let table = "| Week | Total |\n| --- | ---: |\n| North | 40 |"
    let body = "# Weekly review\nThe teams met.\n- Follow up\n1. Next step\n\n" + table
      + "\n\n" + marker + "\n\nSee \u{60}code\u{60} <tag>\n\n" + table + "\n# After\nTail line\n"
      + "\nScore \u{2265} 4 \u{00B7} 2\u{2013}3 days \u{2192} \u{201C}done\u{201D} Caf\u{00E9} \u{1F9EA}\n"
    let text = body as NSString
    func end(of fragment: String) -> Int { NSMaxRange(text.range(of: fragment)) }

    let met = end(of: "The teams met.")
    #expect(qualifies(body, NSRange(location: met, length: 0), " "))
    #expect(qualifies(body, NSRange(location: met, length: 0), "x"))
    #expect(qualifies(body, NSRange(location: met - 1, length: 1), ""))
    #expect(qualifies(body, NSRange(location: end(of: "The "), length: 0), "n"))
    #expect(qualifies(body, NSRange(location: end(of: "- Follow up"), length: 0), ","))
    #expect(!qualifies(body, NSRange(location: met, length: 0), "\n"))
    #expect(!qualifies(body, NSRange(location: met, length: 1), ""))
    #expect(!qualifies(body, NSRange(location: end(of: "1. Next step\n"), length: 0), "x"))
    #expect(!qualifies(body, NSRange(location: text.range(of: "The teams").location, length: 0), " "))

    let days = end(of: "3 days")
    #expect(qualifies(body, NSRange(location: days, length: 0), " "))
    #expect(qualifies(body, NSRange(location: days, length: 0), "\u{2264}"))
    #expect(qualifies(body, NSRange(location: end(of: "\u{00B7}") - 1, length: 1), ""))
    #expect(qualifies(body, NSRange(location: end(of: "Caf\u{00E9}"), length: 0), "\u{0301}"))
    for separator in ["\u{0085}", "\u{2028}", "\u{2029}", "\u{1FEF}"] {
      #expect(!qualifies(body, NSRange(location: days, length: 0), separator))
    }

    let blocks = NoteMarkdownTable.blocks(in: body)
    try #require(blocks.count == 2)
    var accepted = 0
    for location in 0..<text.length {
      let insertions = [
        "a", "7", " ", ".", "-", "#", "|", ">", "<", "\u{60}", "~", "\n", "\u{00A0}", "\u{00B7}",
        "\u{0301}", "\u{0338}", "\u{1FEF}", "\u{2028}", "\u{3000}",
      ]
      var edits: [(NSRange, String)] = insertions.map { (NSRange(location: location, length: 0), $0) }
      edits.append((NSRange(location: location, length: 1), ""))
      for (range, replacement) in edits where qualifies(body, range, replacement) {
        accepted += 1
        let next = text.replacingCharacters(in: range, with: replacement)
        let delta = replacement.utf16.count - range.length
        let parsed = NoteMarkdownTable.blocks(in: next)
        #expect(parsed.map(\.table) == blocks.map(\.table), "\(location) \(replacement)")
        #expect(parsed.map(\.chart) == blocks.map(\.chart), "\(location) \(replacement)")
        #expect(
          parsed.map(\.sourceRange.location)
            == blocks.map(\.sourceRange.location).map { $0 >= location ? $0 + delta : $0 },
          "\(location) \(replacement)")
      }
    }
    #expect(accepted > 0)
  }

  @MainActor @Test func inlineDataIndexKeepsExactSourceCoordinatesAcrossEquivalentUnicode() throws {
    let index = InlineNoteDataIndex()
    let table = "| Week | Total |\n| --- | ---: |\n| North | 40 |"
    let chart = NoteTableChartSpec(
      kind: .bar, title: "Total", categoryHeader: "Week", valueHeader: "Total")
    let marker = try #require(chart.markdownMarker())
    let remainder = "\n\n" + table + "\n\n" + marker + "\n"
    let previous = "\u{00E9}" + remainder
    let current = "e\u{0301}" + remainder
    #expect(previous == current)

    let before = try #require(index.blocks(in: previous).first)
    let after = try #require(index.blocks(in: current).first)
    #expect(before.chart == chart)
    #expect(after.chart == chart)
    #expect(after.sourceRange.location == before.sourceRange.location + 1)
    let beforeChart = try #require(before.chartRange)
    let afterChart = try #require(after.chartRange)
    #expect(afterChart.location == beforeChart.location + 1)
    #expect(index.blocks(in: current) == [after])
  }

  @MainActor @Test func inlineDataIndexUsesSameUtf16RemappingForChartAndTableAnchors() {
    let index = InlineNoteDataIndex()
    let before = "First\n\n| A | B |\n| -- | -- |\n| 1 | 2 |\n"
    let after = "First ⇢ 🧪\n\n| A | B |\n| -- | -- |\n| 1 | 2 |\n"
    let beforeMarker = (before as NSString).range(of: "| 1 | 2 |")
    let afterMarker = (after as NSString).range(of: "| 1 | 2 |")

    let change = index.change(from: before, to: after)
    #expect(change.previousStart(of: afterMarker) == beforeMarker.location)
    #expect(change.remapMarkdownAnchor(beforeMarker.location) == afterMarker.location)
    #expect(index.change(from: "z" + before, to: after).previousStart(of: afterMarker)
      == beforeMarker.location + 1)
    #expect(index.change(from: before, to: after).previousStart(of: afterMarker)
      == beforeMarker.location)
  }

  @MainActor @Test func inlineDataIndexRebasesProseAndHeadingEditsLikeAFreshParse() throws {
    let index = InlineNoteDataIndex()
    let chart = NoteTableChartSpec(
      kind: .bar, title: "Total", categoryHeader: "Week", valueHeader: "Total")
    let marker = try #require(chart.markdownMarker())
    let table = "| Week | Total |\r\n| --- | ---: |\r\n| North | 40 |"
    let chartBlock = table + "\r\n\r\n" + marker
    var current = "# Weekly operations\r\n\r\n" + chartBlock
      + "\r\n\r\nRésumé 🧪\r\n\r\nOperations timeline\r\n\r\n" + chartBlock + "\r\n"
    var blocks = index.blocks(in: current)
    try #require(blocks.count == 2)
    for (original, replacement) in [
      ("Weekly", "Weekxly"), ("timeline", "timing"), ("Weekxly", "Monthly"),
      ("timing", "progress"), ("Résumé 🧪", "Cafe\u{0301} · ≥ 3 🧪"),
    ] {
      let next = current.replacingOccurrences(of: original, with: replacement)
      let edit = index.change(from: current, to: next)
      let shifted = try #require(edit.rebaseBlocks(blocks, from: current, to: next))
      #expect(shifted == NoteMarkdownTable.blocks(in: next))
      #expect(index.blocks(in: next) == shifted)
      #expect(shifted.allSatisfy { $0.chart == chart && $0.lineEnding == "\r\n" })
      current = next
      blocks = shifted
    }
  }

  @MainActor @Test func inlineDataIndexReparsesWhenAnEditCanChangeMarkdownStructure() {
    let table = "| A | B |\n| --- | --- |\n| 1 | 2 |\n"
    let changes = [
      ("Plain text\n", "Plain | text\n"),
      ("# Interrupt\n", "No interrupt\n"),
      ("Plain text\n", "\n"),
      ("Plain text\n", "Plain text\n~~~\n"),
      ("<!-- Plain -->\n", "<!-- Plain\n"),
      ("# Plain\n", "# Plain\u{2028}again\n"),
    ]
    for (previous, next) in changes {
      let index = InlineNoteDataIndex()
      let old = previous + "\n" + table
      let new = next + "\n" + table
      let blocks = index.blocks(in: old)
      let edit = index.change(from: old, to: new)
      #expect(edit.rebaseBlocks(blocks, from: old, to: new) == nil)
      #expect(index.blocks(in: new) == NoteMarkdownTable.blocks(in: new))
    }
  }

  @MainActor @Test func inlineDataIndexReusesBlocksOnlyAcrossAnInertSeparatedTail() throws {
    let table = "| A | B |\n| --- | --- |\n| 1 | 2 |"
    let chart = NoteTableChartSpec(
      kind: .bar, title: "Totals", categoryHeader: "A", valueHeader: "B")
    let marker = try #require(chart.markdownMarker())
    let withChart = table + "\n\n" + marker
    for prefix in [table + "\n\n", withChart + "\n\n"] {
      let index = InlineNoteDataIndex()
      let initial = index.blocks(in: prefix)
      try #require(initial.count == 1)
      var current = prefix
      for tail in ["x", "xx", "# End", " ", ""] {
        let next = prefix + tail
        let change = index.change(from: current, to: next)
        #expect(change.rebaseBlocks(initial, from: current, to: next) == initial)
        #expect(index.blocks(in: next) == NoteMarkdownTable.blocks(in: next))
        current = next
      }
    }
    for (prefix, tail) in [(table + "\n", "x"), (table + "\n\n", marker), (table + "\n\n", "Café"),
                           (table + "\n\n", "| New | Cells |"), (withChart + "\n\n", "x\n# y")] {
      let index = InlineNoteDataIndex()
      let initial = index.blocks(in: prefix)
      let next = prefix + tail
      #expect(index.change(from: prefix, to: next).rebaseBlocks(initial, from: prefix, to: next) == nil)
      #expect(index.blocks(in: next) == NoteMarkdownTable.blocks(in: next))
    }
  }

  @MainActor @Test func inlineDataIndexUsesValidatedEditOnlyForItsExactSource() {
    let index = InlineNoteDataIndex()
    let table = "| A | B |\n| --- | --- |\n| 1 | 2 |\n"
    let source = "Café\n\n" + table
    let projected = "Cafe\u{0301}\n\n" + table
    let candidate = InlineNoteDataIndex.ParsedSource(source)
    #expect(source == projected)

    let allowed = index.applyingValidatedEdit(candidate) {
      #expect(index.blocks(in: projected) == NoteMarkdownTable.blocks(in: projected))
      #expect(index.blocks(in: source) == candidate.blocks)
      return false
    }
    #expect(!allowed)
    #expect(index.blocks(in: projected) == NoteMarkdownTable.blocks(in: projected))
  }

  @MainActor @Test func inlineDataIndexReparsesAcrossTheDocumentLineLimit() throws {
    let atLimit = "| A |\n| --- |\n" + String(repeating: "\n", count: 199_998)
    let aboveLimit = atLimit + "x"
    let index = InlineNoteDataIndex()
    let blocks = index.blocks(in: atLimit)
    try #require(blocks.count == 1)

    let append = index.change(from: atLimit, to: aboveLimit)
    #expect(append.rebaseBlocks(blocks, from: atLimit, to: aboveLimit) == nil)
    #expect(index.blocks(in: aboveLimit).isEmpty)

    let delete = index.change(from: aboveLimit, to: atLimit)
    #expect(delete.rebaseBlocks([], from: aboveLimit, to: atLimit) == nil)
    #expect(index.blocks(in: atLimit) == blocks)
  }

  @MainActor @Test func inlineChartPrefetchReachesAboveAndBelowWithoutWidening() {
    let viewport = NSRect(x: 14, y: 1_000, width: 600, height: 400)
    let approaching = InlineNoteChartLayout.prefetchFrame(for: viewport)
    #expect(approaching == NSRect(x: 14, y: 400, width: 600, height: 1_600))
    #expect(approaching.contains(viewport))
  }

  @MainActor @Test func inlineChartMaterializesOnlyOnce() {
    let viewport = InlineNoteChartViewport()
    #expect(!viewport.isMaterialized)
    #expect(viewport.materialize())
    #expect(viewport.isMaterialized)
    #expect(!viewport.materialize())
  }
#endif
