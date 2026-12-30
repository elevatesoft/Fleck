#if os(macOS)
  import AppKit
  import FleckCore
  import Testing

  @testable import FleckApp

  @MainActor
  struct EditorNoteDataTransactionTests {
    private let table = NoteMarkdownTable(
      headers: ["Week", "Replies"], rows: [["June", "4"]], alignments: [.none, .trailing])
    private let chart = NoteTableChartSpec(
      kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")

    @Test(arguments: [false, true])
    func structuralEditKeepsOtherChartsAndIgnoresFencedTables(removesTable: Bool) throws {
      let ending = "\r\n"
      let gap = ending + ending
      let markdown = try #require(table.markdown(lineEnding: ending))
      let marker = try #require(chart.markdownMarker())
      let damagedMarker = "<!-- fleck-table-chart v1 not-base64 -->"
      let fenced = "```md" + ending + markdown + gap + marker + ending + "```"
      let before = "Before 👩🏽‍💻" + gap + fenced + gap + markdown + gap + marker
      var edited = table
      edited.rows = [["August 🎈", "73"]]
      let editedMarkdown = try #require(edited.markdown(lineEnding: ending))
      let after = markdown + gap + damagedMarker + gap + "After"
      let withoutMiddle = before + gap + "Between" + gap + after
      let preceding = before + gap + "Between"
      let source = removesTable ? preceding + gap + editedMarkdown + gap + after : withoutMiddle
      let expected = removesTable ? withoutMiddle : preceding + ending + editedMarkdown + gap + after
      let original = NSAttributedString(string: source, attributes: attributes)
      let selection = NSRange(
        location: (source as NSString).range(of: removesTable ? "August" : "Between").location,
        length: 0)
      let expectedRange = NSRange(
        location: (preceding + (removesTable ? gap : "")).utf16.count,
        length: removesTable ? (editedMarkdown + gap).utf16.count : 0)
      let expectedRTF = try directEditRTF(
        original, selection: selection, range: expectedRange,
        replacement: NSAttributedString(string: removesTable ? "" : ending + editedMarkdown, attributes: attributes),
        expected: expected
      )

      try withEditor(original) { view, commands in
        let storage = try #require(view.textStorage)
        let note = Note(title: "Fixture", body: source)
        view.setSelectedRange(selection)
        let target = try #require(EditorNoteDataTarget(
          action: removesTable ? .edit : .insert, note: note, commands: commands))
        let originalRTF = try NoteRichTextCodec.encode(storage)
        let applied = removesTable
          ? target.removeTable(note: note, commands: commands)
          : target.applyTable(edited, note: note, commands: commands)
        try #require(applied)

        #expect(view.string.utf8.elementsEqual(expected.utf8))
        #expect(try NoteRichTextCodec.encode(storage) == expectedRTF)
        let blocks = NoteMarkdownTable.blocks(in: view.string)
        #expect(blocks.map(\.table) == (removesTable ? [table, table] : [table, edited, table]))
        #expect(blocks.first?.chart == chart)
        let last = try #require(blocks.last)
        #expect(last.chart == nil)
        let lastMarker = try #require(last.chartRange)
        #expect((view.string as NSString).substring(with: lastMarker) == damagedMarker)
        let undo = try #require(view.undoManager)
        #expect(undo.undoActionName == (removesTable ? "Delete Table" : "Insert Table"))
        undo.undo()
        #expect(view.string.utf8.elementsEqual(source.utf8))
        #expect(try NoteRichTextCodec.encode(storage) == originalRTF)
        #expect(view.selectedRange() == selection)
        #expect(!undo.canUndo)
      }
    }

    @Test func boundHeaderRewriteUsesProjectedRangeAndKeepsRichGapInOneUndo() throws {
      let gap = "\r\n\r\n"
      let markdown = try #require(table.markdown(lineEnding: "\r\n"))
      let marker = try #require(chart.markdownMarker())
      let reference = "![Fixture](fixture.png)"
      let prefix = "👩🏽‍💻 "
      let suffix = gap + markdown + gap + marker + gap + "After"
      let source = prefix + reference + suffix
      let display = NSMutableAttributedString(string: prefix + "\u{fffc}" + suffix, attributes: attributes)
      let attachment = InlineNoteImageAttachment(
        sourceReference: reference, image: NSImage(size: NSSize(width: 8, height: 8)),
        originalPixelSize: NSSize(width: 8, height: 8), accessibilityLabel: "Fixture")
      display.addAttribute(.attachment, value: attachment,
        range: NSRange(location: prefix.utf16.count, length: 1))
      let tableRange = (display.string as NSString).range(of: markdown)
      let markerRange = (display.string as NSString).range(of: marker)
      let gapRange = NSRange(location: NSMaxRange(tableRange), length: gap.utf16.count)
      display.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: gapRange)
      display.addAttribute(.foregroundColor, value: NSColor.systemBlue, range: markerRange)

      var revised = table
      revised.headers[1] = "Responses 🎈"
      var rebound = chart
      rebound.valueHeaders = [revised.headers[1]]
      let updatedTable = try #require(revised.markdown(lineEnding: "\r\n"))
      let updatedMarker = try #require(rebound.markdownMarker())
      let expected = prefix + reference + gap + updatedTable + gap + updatedMarker + gap + "After"
      let selection = NSRange(location: tableRange.location + 2, length: 0)
      let expectedRange = NSUnionRange(tableRange, markerRange)
      let replacement = NSMutableAttributedString(
        string: updatedTable, attributes: display.attributes(at: tableRange.location, effectiveRange: nil))
      replacement.append(display.attributedSubstring(from: gapRange))
      replacement.append(NSAttributedString(
        string: updatedMarker, attributes: display.attributes(at: markerRange.location, effectiveRange: nil)))
      let expectedRTF = try directEditRTF(
        display, selection: selection, range: expectedRange, replacement: replacement, expected: expected)

      try withEditor(display) { view, commands in
        let storage = try #require(view.textStorage)
        let originalRTF = try NoteRichTextCodec.encode(InlineNoteImageProjection.expanded(storage))
        view.setSelectedRange(selection)
        let note = Note(title: "Fixture", body: source)
        let target = try #require(EditorNoteDataTarget(action: .edit, note: note, commands: commands))
        try #require(target.applyTable(revised, note: note, commands: commands))
        let expanded = InlineNoteImageProjection.expanded(storage)
        #expect(expanded.string.utf8.elementsEqual(expected.utf8))
        #expect(try NoteRichTextCodec.encode(expanded) == expectedRTF)
        #expect(storage.attribute(.attachment, at: prefix.utf16.count, effectiveRange: nil)
          is InlineNoteImageAttachment)
        #expect(NoteMarkdownTable.blocks(in: expanded.string).first?.chart == rebound)
        let undo = try #require(view.undoManager)
        #expect(undo.undoActionName == "Edit Table")
        undo.undo()
        let restored = InlineNoteImageProjection.expanded(storage)
        #expect(restored.string.utf8.elementsEqual(source.utf8))
        #expect(try NoteRichTextCodec.encode(restored) == originalRTF)
        #expect(view.selectedRange() == selection)
        #expect(!undo.canUndo)
      }
    }

    private var attributes: [NSAttributedString.Key: Any] {
      EditorTypography.defaultAttributes(family: "Helvetica", size: 17)
    }

    private func directEditRTF(
      _ source: NSAttributedString, selection: NSRange, range: NSRange,
      replacement: NSAttributedString, expected: String
    ) throws -> Data {
      try withEditor(source) { view, _ in
        view.setSelectedRange(selection)
        try #require(view.applyProgrammaticEdit(
          range: range, replacement: replacement, actionName: "Fixture edit"))
        let storage = try #require(view.textStorage)
        let expanded = InlineNoteImageProjection.expanded(storage)
        try #require(expanded.string.utf8.elementsEqual(expected.utf8))
        return try NoteRichTextCodec.encode(expanded)
      }
    }

    private func withEditor<Result>(
      _ source: NSAttributedString, perform: (ListAwareTextView, EditorCommands) throws -> Result
    ) throws -> Result {
      let frame = NSRect(x: 0, y: 0, width: 540, height: 320)
      let editor = ListAwareTextView(frame: frame)
      let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = editor
      defer { closeEditorTestWindow(window) }
      editor.allowsUndo = true
      editor.textStorage?.setAttributedString(source)
      window.makeKeyAndOrderFront(nil)
      window.makeFirstResponder(editor)
      editor.undoManager?.removeAllActions()
      let commands = EditorCommands()
      commands.textView = editor
      commands.configureBodyDefaults(family: "Helvetica", size: 17)
      return try perform(editor, commands)
    }
  }
#endif
