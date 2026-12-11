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
      let withMiddle = before + gap + "Between" + gap + editedMarkdown + gap + after
      let source = removesTable ? withMiddle : withoutMiddle
      let expected = removesTable ? withoutMiddle : withMiddle

      try withEditor(NSAttributedString(string: source, attributes: attributes)) { view, commands in
        let storage = try #require(view.textStorage)
        let note = Note(title: "Fixture", body: source)
        let selection = NSRange(
          location: (source as NSString).range(of: removesTable ? "August" : "Between").location,
          length: 0)
        view.setSelectedRange(selection)
        let target = try #require(EditorNoteDataTarget(
          action: removesTable ? .edit : .insert, note: note, commands: commands))
        let originalRTF = try NoteRichTextCodec.encode(storage)
        let applied = removesTable
          ? target.removeTable(note: note, commands: commands)
          : target.applyTable(edited, note: note, commands: commands)
        try #require(applied)

        #expect(view.string.utf8.elementsEqual(expected.utf8))
        #expect(try NoteRichTextCodec.encode(storage) == NoteRichTextCodec.encode(
          NSAttributedString(string: expected, attributes: attributes)))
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
      display.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(
        location: NSMaxRange(tableRange), length: gap.utf16.count))
      display.addAttribute(.foregroundColor, value: NSColor.systemBlue, range: markerRange)

      var revised = table
      revised.headers[1] = "Responses 🎈"
      var rebound = chart
      rebound.valueHeaders = [revised.headers[1]]
      let updatedTable = try #require(revised.markdown(lineEnding: "\r\n"))
      let updatedMarker = try #require(rebound.markdownMarker())
      let expected = prefix + reference + gap + updatedTable + gap + updatedMarker + gap + "After"

      try withEditor(display) { view, commands in
        let storage = try #require(view.textStorage)
        let originalRTF = try NoteRichTextCodec.encode(InlineNoteImageProjection.expanded(storage))
        let expectedDisplay = NSMutableAttributedString(attributedString: storage)
        for (range, replacement) in [(markerRange, updatedMarker), (tableRange, updatedTable)] {
          expectedDisplay.replaceCharacters(in: range, with: NSAttributedString(
            string: replacement, attributes: storage.attributes(at: range.location, effectiveRange: nil)))
        }
        let expectedRTF = try NoteRichTextCodec.encode(InlineNoteImageProjection.expanded(expectedDisplay))
        let selection = NSRange(location: tableRange.location + 2, length: 0)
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

    private func withEditor(
      _ source: NSAttributedString, perform: (ListAwareTextView, EditorCommands) throws -> Void
    ) throws {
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
      try perform(editor, commands)
    }
  }
#endif
