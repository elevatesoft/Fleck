#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI
  import Testing

  @testable import FleckApp

  @MainActor
  struct InlineNoteTableResponsivenessTests {
    @Test
    func presentationAndWidthUpdatesDoNotRemeasureTableText() {
      var measurements = 0
      var cache = InlineNoteTableMetrics.Cache { text, font in
        measurements += 1
        return InlineNoteTableLayoutMetrics.textWidth(text, font: font)
      }
      let table = NoteMarkdownTable(
        headers: [String(repeating: "W", count: 100), "Count"],
        rows: [["East", " $1,200 "], ["West", "9%"], [""]], alignments: [.none, .none]
      )
      let expanded = cache.resolve(base: table, draft: nil, availableWidth: 1000)
      #expect(expanded.columnWidths[0] == 260)
      #expect(expanded.alignment(for: 1) == .trailing)
      let initialMeasurements = measurements
      #expect(initialMeasurements == 7)

      let narrow = cache.resolve(base: table, draft: nil, availableWidth: 100)
      #expect(narrow.columnWidths == [56, 56])
      #expect(narrow.tableWidth == 112)
      #expect(narrow.numericColumns == expanded.numericColumns)
      #expect(cache.resolve(base: table, draft: nil, availableWidth: 100) == narrow)
      #expect(cache.resolve(base: table, draft: nil, availableWidth: 1000) == expanded)
      #expect(measurements == initialMeasurements)
    }

    @Test
    func onlyDisplayedGeometryInputsInvalidateMeasurement() {
      var measurements = 0
      var cache = InlineNoteTableMetrics.Cache { _, _ in
        measurements += 1
        return 0
      }
      let base = NoteMarkdownTable(headers: ["Count"], rows: [["1"]], alignments: [.none])
      var draft = base
      draft.rows[0][0] = "Pending"
      let metrics = cache.resolve(base: base, draft: nil, availableWidth: 100)
      #expect(metrics.alignment(for: 0) == .trailing)
      #expect(cache.resolve(base: base, draft: draft, availableWidth: 100) == metrics)
      #expect(measurements == 2)
      let committed = cache.resolve(base: draft, draft: nil, availableWidth: 100)
      #expect(committed.alignment(for: 0) == .leading)
      #expect(measurements == 4)

      let structuralDraft = NoteMarkdownTable(
        headers: ["Count", "Unit"], rows: [["1", "Boxes"]], alignments: [.center, .none]
      )
      let resized = cache.resolve(base: draft, draft: structuralDraft, availableWidth: 100)
      #expect(resized.columnWidths.count == 2)
      #expect(cache.resolve(base: structuralDraft, draft: nil, availableWidth: 100) == resized)
      #expect(measurements == 8)
    }

    @Test
    func mountedCellUsesNativeFieldEditorAndKeepsLiveTextAcrossUpdates() async throws {
      _ = NSApplication.shared
      let handle = InlineTableCellFieldHandle()
      var committed: String?
      func content(ink: NSColor) -> InlineNoteTableCellEditor {
        InlineNoteTableCellEditor(
          text: "👩🏽‍💻 Seed", font: .systemFont(ofSize: 14), ink: ink, alignment: .left,
          handle: handle, cell: .body(row: 0, column: 1), isActive: { true },
          onRefocus: { true }, onCommit: { committed = $0 }, onTab: { _ in }, onReturn: {},
          onEscape: {}, onChange: {}
        )
      }
      let frame = NSRect(x: 0, y: 0, width: 230, height: 70)
      let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
      let host = NSHostingView(rootView: content(ink: .labelColor))
      window.contentView = host
      defer { window.contentView = nil }
      host.layoutSubtreeIfNeeded()

      for _ in 0..<30 where handle.field?.currentEditor() == nil {
        try await Task.sleep(for: .milliseconds(5))
      }
      let field = try #require(handle.field)
      let editor = try #require(field.currentEditor() as? NSTextView)
      #expect(window.firstResponder === editor)
      #expect(field.accessibilityIdentifier() == "FleckInlineTable.body.0.1.editor")
      #expect(editor.selectedRange == NSRange(location: 0, length: "👩🏽‍💻 Seed".utf16.count))

      editor.insertText("Live", replacementRange: editor.selectedRange)
      let selection = editor.selectedRange
      handle.cell = nil
      host.rootView = content(ink: .secondaryLabelColor)
      host.layoutSubtreeIfNeeded()
      #expect(window.firstResponder === editor)
      #expect(handle.cell == .body(row: 0, column: 1))
      #expect(editor.selectedRange == selection)
      #expect(handle.currentText == "Live")
      #expect(committed == nil)

      #expect(window.makeFirstResponder(nil))
      #expect(committed == "Live")
    }
  }
#endif
