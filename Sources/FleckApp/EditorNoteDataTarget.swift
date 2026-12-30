#if os(macOS)
  import AppKit
  import FleckCore

  @MainActor
  final class EditorNoteDataTarget {
    enum Action: Equatable {
      case insert, edit, chart
    }

    let noteID: UUID
    let block: NoteMarkdownTable.Block?
    let tableEditGuidance: String?
    var canEditTable: Bool { block != nil && tableEditGuidance == nil }
    private let action: Action
    private let revision: UInt64
    private let generation: UInt64
    private let selection: NSRange
    private let source: String
    private let originalBlocks: [NoteMarkdownTable.Block]
    private weak var editor: ListAwareTextView?
    private weak var storage: NSTextStorage?

    init?(
      action: Action, note: Note, commands: EditorCommands,
      sourceBlock: NoteMarkdownTable.Block? = nil
    ) {
      guard commands.canPerformBodyCommand, let editor = commands.textView as? ListAwareTextView,
        !editor.hasMarkedText(), let storage = editor.textStorage,
        Self.matchesSource(storage, note.body)
      else { return nil }
      let selection = editor.selectedRange()
      guard selection.location != NSNotFound, Range(selection, in: storage.string) != nil
      else { return nil }
      let sourceSelection = InlineNoteImageProjection.sourceRange(
        forDisplayRange: selection, in: storage
      )
      let originalBlocks = Self.dataIndex(for: editor)?.blocks(in: note.body)
        ?? NoteMarkdownTable.blocks(in: note.body)
      let block = originalBlocks.first {
        if let sourceBlock { return $0 == sourceBlock }
        let start = $0.sourceRange.location
        let end = NSMaxRange($0.chartRange ?? $0.sourceRange)
        if action == .insert {
          let insertionEnd = NSMaxRange(sourceSelection)
          return insertionEnd >= start && insertionEnd <= end
        }
        return sourceSelection.location >= start && NSMaxRange(sourceSelection) <= end
      }
      guard sourceBlock == nil || block != nil else { return nil }
      self.action = action
      self.block = block
      self.originalBlocks = originalBlocks
      self.selection = selection
      source = note.body
      noteID = note.id
      revision = note.revision
      generation = commands.editorSessionGeneration
      self.editor = editor
      self.storage = storage
      if let block, !NoteDataPanel.canEdit(block.table) {
        tableEditGuidance = "This table is too large for the grid. Edit its Markdown in the note."
      } else if let block,
        Self.editableTableRange(for: block, in: storage, source: note.body) == nil
      {
        tableEditGuidance = "Edit this table in the note to preserve its rich formatting or images."
      } else {
        tableEditGuidance = nil
      }
    }

    func isCurrent(note: Note?, commands: EditorCommands) -> Bool {
      guard note?.id == noteID, note?.revision == revision,
        commands.canPerformBodyCommand, commands.editorSessionGeneration == generation,
        let editor, commands.textView === editor, let storage, editor.textStorage === storage,
        !editor.hasMarkedText(), editor.selectedRange() == selection
      else { return false }
      return Self.matchesSource(storage, source)
    }

    func applyTable(
      _ table: NoteMarkdownTable, note: Note?, commands: EditorCommands,
      preservesColumnPositions: Bool = false
    ) -> Bool {
      guard isCurrent(note: note, commands: commands), NoteDataPanel.canEdit(table),
        let editor, let storage
      else { return false }
      switch action {
      case .edit, .chart:
        guard let block, canEditTable else { return false }
        if table == block.table { return true }
        guard let updated = table.markdown(lineEnding: block.lineEnding),
          let persisted = NoteMarkdownTable.blocks(in: updated).first?.table,
          let editableTable = Self.editableTableRange(for: block, in: storage, source: source)
        else { return false }
        let expectedTable = NSRange(
          location: block.sourceRange.location, length: updated.utf16.count)
        switch Self.chartBinding(
          for: block, persisting: persisted, preservesColumnPositions: preservesColumnPositions
        ) {
        case .reject:
          return false
        case .plain:
          let result = (source as NSString).replacingCharacters(in: block.sourceRange, with: updated)
          let parsed = InlineNoteDataIndex.ParsedSource(result)
          guard parsed.blocks.contains(where: {
            $0.sourceRange == expectedTable
          }) else { return false }
          return replace(editableTable, with: updated, validated: parsed, actionName: "Edit Table")
        case .preserve(let chart):
          return applyWithPreservedMarker(
            block, updated: updated, expectedTable: expectedTable, editableTable: editableTable,
            chart: chart, requiresBinding: true)
        case .legacy(let chart):
          return applyWithPreservedMarker(
            block, updated: updated, expectedTable: expectedTable, editableTable: editableTable,
            chart: chart, requiresBinding: false)
        case .rewrite(let chart):
          return applyWithRewrittenMarker(
            block, updated: updated, expectedTable: expectedTable, editableTable: editableTable,
            chart: chart, in: storage)
        }
      case .insert:
        let range = InlineNoteImageProjection.sourceRange(forDisplayRange: selection, in: storage)
        let text = source as NSString
        var end = 0
        var contentEnd = 0
        text.getLineStart(nil, end: &end, contentsEnd: &contentEnd,
          for: NSRange(location: NSMaxRange(range), length: 0))
        let offset = block.map { NSMaxRange($0.chartRange ?? $0.sourceRange) } ?? contentEnd
        let lineEnding = block?.lineEnding ?? Self.lineEnding(in: text, near: contentEnd, lineEnd: end)
        guard let markdown = table.markdown(lineEnding: lineEnding) else { return false }
        let insertion = NSRange(location: offset, length: 0)
        let left = text.substring(to: offset)
        let right = text.substring(from: offset)
        let separator = lineEnding + lineEnding
        let prefix = left.isEmpty || left.hasSuffix(separator) ? ""
          : left.hasSuffix(lineEnding) ? lineEnding : separator
        let suffix = right.isEmpty || right.hasPrefix(separator) ? ""
          : right.hasPrefix(lineEnding) ? lineEnding : separator
        let replacement = prefix + markdown + suffix
        let result = text.replacingCharacters(in: insertion, with: replacement)
        let parsed = InlineNoteDataIndex.ParsedSource(result)
        let insertedTable = NSRange(location: offset + prefix.utf16.count, length: markdown.utf16.count)
        let parsedResult = Dictionary(uniqueKeysWithValues: parsed.blocks.map {
          ($0.sourceRange.location, $0)
        })
        guard parsedResult[insertedTable.location]?.sourceRange == insertedTable else { return false }
        let delta = replacement.utf16.count
        func shifted(_ range: NSRange) -> NSRange {
          NSRange(location: range.location + (range.location < offset ? 0 : delta),
            length: range.length)
        }
        guard originalBlocks.allSatisfy({ original in
          guard let marker = original.chartRange else { return true }
          let oldTable = shifted(original.sourceRange)
          guard let retained = parsedResult[oldTable.location] else { return false }
          return retained.sourceRange == oldTable && retained.chartRange == shifted(marker)
            && retained.chart == original.chart
        }) else { return false }
        let attrs = EditorTypography.defaultAttributes(family: commands.bodyFontFamily, size: commands.bodyFontSize)
        guard replace(insertion, with: replacement, attributes: attrs, validated: parsed, actionName: "Insert Table")
        else { return false }
        if let display = Self.displayRange(for: insertedTable, source: result, in: storage) {
          let caret = NSRange(location: min(display.location + 2, NSMaxRange(display)), length: 0)
          editor.setSelectedRange(caret)
          editor.scrollRangeToVisible(caret)
        }
        return true
      }
    }

    func applyChart(_ chart: NoteTableChartSpec, note: Note?, commands: EditorCommands) -> Bool {
      guard isCurrent(note: note, commands: commands), let block, let storage,
        let marker = chart.markdownMarker()
      else { return false }
      if case .failure(let error) = chart.data(in: block.table),
        error.code == .invalidHeader || error.code == .noColumns
      { return false }
      if chart == block.chart { return true }
      let range = block.chartRange ?? NSRange(location: NSMaxRange(block.sourceRange), length: 0)
      let prefix = block.chartRange == nil ? block.lineEnding + block.lineEnding : ""
      let text = prefix + marker
      let result = (source as NSString).replacingCharacters(in: range, with: text)
      let parsed = InlineNoteDataIndex.ParsedSource(result)
      let markerRange = NSRange(location: range.location + prefix.utf16.count, length: marker.utf16.count)
      guard parsed.blocks.contains(where: {
        $0.sourceRange == block.sourceRange && $0.chartRange == markerRange && $0.chart == chart
      }) else { return false }
      if block.chartRange != nil {
        guard let editableMarker = Self.uniformEditableRange(in: storage, source: source, range: range)
        else { return false }
        let actionName = Self.chartNeedsRepair(block.chart, in: block.table)
          ? "Repair Chart" : "Edit Chart"
        return replace(editableMarker, with: text, validated: parsed, actionName: actionName)
      }
      let attributes = EditorTypography.defaultAttributes(family: commands.bodyFontFamily, size: commands.bodyFontSize)
      return replace(range, with: text, attributes: attributes, validated: parsed, actionName: "Insert Chart")
    }

    func removeChart(note: Note?, commands: EditorCommands) -> Bool {
      guard isCurrent(note: note, commands: commands), let block, let range = block.chartRange
      else { return false }
      let body = source as NSString
      let joinedRange = NSRange(location: NSMaxRange(block.sourceRange), length: 0)
      let removal = NSUnionRange(joinedRange, range)
      let result = body.replacingCharacters(in: removal, with: "")
      let parsed = InlineNoteDataIndex.ParsedSource(result)
      guard parsed.blocks.contains(where: {
        $0.sourceRange == block.sourceRange && $0.table == block.table && $0.chartRange == nil
      }) else { return false }
      return replace(removal, with: NSAttributedString(string: ""), validated: parsed, actionName: "Remove Chart")
    }

    func removeTable(note: Note?, commands: EditorCommands) -> Bool {
      guard isCurrent(note: note, commands: commands), let block else { return false }
      let body = source as NSString
      let lineEnding = block.lineEnding
      let gap = (lineEnding as NSString).length * 2
      let contentEnd = NSMaxRange(block.chartRange ?? block.sourceRange)
      var removal = NSRange(
        location: block.sourceRange.location, length: contentEnd - block.sourceRange.location)
      if body.substring(from: min(contentEnd, body.length)).hasPrefix(lineEnding + lineEnding) {
        removal.length += gap
      } else if removal.location >= gap,
        body.substring(to: removal.location).hasSuffix(lineEnding + lineEnding)
      {
        removal.location -= gap
        removal.length += gap
      }
      guard NSMaxRange(removal) <= body.length else { return false }
      let result = body.replacingCharacters(in: removal, with: "")
      let parsed = InlineNoteDataIndex.ParsedSource(result)
      let expected = originalBlocks.filter { $0 != block }.map(\.table)
      guard parsed.blocks.map(\.table) == expected else { return false }
      return replace(removal, with: NSAttributedString(string: ""), validated: parsed, actionName: "Delete Table")
    }

    static func chartNeedsRepair(_ spec: NoteTableChartSpec?, in table: NoteMarkdownTable) -> Bool {
      guard let spec else { return true }
      guard case .failure(let error) = spec.data(in: table) else { return false }
      return error.code == .invalidHeader || error.code == .noColumns
    }

    static func inlineDisplayRange(
      for block: NoteMarkdownTable.Block, in storage: NSTextStorage, source: String,
      sourceIsDisplay: Bool
    ) -> NSRange? {
      guard NoteDataPanel.canEdit(block.table) else { return nil }
      return editableTableRange(
        for: block, in: storage, source: source, sourceIsDisplay: sourceIsDisplay)?.display
    }

    private enum ChartBinding {
      case plain
      case preserve(NoteTableChartSpec)
      case legacy(NoteTableChartSpec)
      case rewrite(NoteTableChartSpec)
      case reject
    }

    private static func chartBinding(
      for block: NoteMarkdownTable.Block, persisting persisted: NoteMarkdownTable,
      preservesColumnPositions: Bool
    ) -> ChartBinding {
      guard let spec = block.chart, block.chartRange != nil else { return .plain }
      guard let indices = boundIndices(spec, in: block.table.headers) else { return .legacy(spec) }
      let headers = persisted.headers
      if !preservesColumnPositions, headers.count != block.table.headers.count {
        return isBound(spec, in: headers) ? .preserve(spec) : .legacy(spec)
      }
      guard ([indices.category] + indices.values).allSatisfy({ headers.indices.contains($0) }) else {
        return .reject
      }
      var rewritten = spec
      rewritten.categoryHeader = headers[indices.category]
      rewritten.valueHeaders = indices.values.map { headers[$0] }
      guard boundIndices(rewritten, in: headers) != nil else { return .reject }
      return rewritten == spec ? .preserve(spec) : .rewrite(rewritten)
    }

    private static func boundIndices(
      _ spec: NoteTableChartSpec, in headers: [String]
    ) -> (category: Int, values: [Int])? {
      let names = [spec.categoryHeader] + spec.valueHeaders
      guard spec.valueHeaders.count > 0, !names.contains("") else { return nil }
      var indices: [Int] = []
      for name in names {
        let matches = headers.indices.filter { headers[$0] == name }
        guard matches.count == 1, !indices.contains(matches[0]) else { return nil }
        indices.append(matches[0])
      }
      return (indices[0], Array(indices.dropFirst()))
    }

    private static func isBound(_ spec: NoteTableChartSpec, in headers: [String]) -> Bool {
      boundIndices(spec, in: headers) != nil
    }

    private func applyWithPreservedMarker(
      _ block: NoteMarkdownTable.Block, updated: String, expectedTable: NSRange,
      editableTable: EditableRange, chart: NoteTableChartSpec,
      requiresBinding: Bool
    ) -> Bool {
      guard let markerRange = block.chartRange else { return false }
      let delta = updated.utf16.count - block.sourceRange.length
      let expectedMarker = NSRange(
        location: markerRange.location + delta, length: markerRange.length)
      let result = (source as NSString).replacingCharacters(in: block.sourceRange, with: updated)
      let parsed = InlineNoteDataIndex.ParsedSource(result)
      guard parsed.blocks.contains(where: {
        $0.sourceRange == expectedTable && $0.chart == chart && $0.chartRange == expectedMarker
          && (!requiresBinding || Self.isBound(chart, in: $0.table.headers))
      }) else { return false }
      return replace(editableTable, with: updated, validated: parsed, actionName: "Edit Table")
    }

    private func applyWithRewrittenMarker(
      _ block: NoteMarkdownTable.Block, updated: String, expectedTable: NSRange,
      editableTable: EditableRange, chart: NoteTableChartSpec, in storage: NSTextStorage
    ) -> Bool {
      guard let marker = chart.markdownMarker(), let markerRange = block.chartRange,
        let editableMarker = Self.uniformEditableRange(
          in: storage, source: source, range: markerRange)
      else { return false }
      let gapRange = NSRange(
        location: NSMaxRange(block.sourceRange),
        length: markerRange.location - NSMaxRange(block.sourceRange))
      guard gapRange.length > 0 else { return false }
      let combined = NSRange(
        location: block.sourceRange.location,
        length: NSMaxRange(markerRange) - block.sourceRange.location)
      guard let display = Self.displayRange(for: combined, source: source, in: storage) else {
        return false
      }
      let gap = (source as NSString).substring(with: gapRange)
      let replacement = NSMutableAttributedString(string: updated, attributes: editableTable.attributes)
      replacement.append(storage.attributedSubstring(
        from: NSRange(location: NSMaxRange(editableTable.display), length: gapRange.length)))
      replacement.append(NSAttributedString(string: marker, attributes: editableMarker.attributes))
      guard replacement.string == updated + gap + marker else { return false }
      let result = (source as NSString).replacingCharacters(in: combined, with: replacement.string)
      let parsed = InlineNoteDataIndex.ParsedSource(result)
      let expectedMarker = NSRange(
        location: NSMaxRange(expectedTable) + gapRange.length, length: marker.utf16.count)
      guard parsed.blocks.contains(where: {
        $0.sourceRange == expectedTable && $0.chartRange == expectedMarker && $0.chart == chart
          && Self.isBound(chart, in: $0.table.headers)
      }) else { return false }
      return replaceDisplayRange(display, with: replacement, validated: parsed, actionName: "Edit Table")
    }

    private func replace(
      _ range: EditableRange, with text: String, validated: InlineNoteDataIndex.ParsedSource,
      actionName: String
    ) -> Bool {
      replaceDisplayRange(
        range.display, with: NSAttributedString(string: text, attributes: range.attributes),
        validated: validated, actionName: actionName)
    }

    private func replace(
      _ sourceRange: NSRange, with text: String, attributes: [NSAttributedString.Key: Any],
      validated: InlineNoteDataIndex.ParsedSource, actionName: String
    ) -> Bool {
      replace(
        sourceRange, with: NSAttributedString(string: text, attributes: attributes),
        validated: validated, actionName: actionName)
    }

    private func replace(
      _ sourceRange: NSRange, with replacement: NSAttributedString,
      validated: InlineNoteDataIndex.ParsedSource, actionName: String
    ) -> Bool {
      guard let storage,
        let range = Self.displayRange(for: sourceRange, source: source, in: storage)
      else { return false }
      return replaceDisplayRange(range, with: replacement, validated: validated, actionName: actionName)
    }

    private func replaceDisplayRange(
      _ range: NSRange, with replacement: NSAttributedString,
      validated: InlineNoteDataIndex.ParsedSource, actionName: String
    ) -> Bool {
      guard let editor else { return false }
      func apply() -> Bool {
        editor.applyProgrammaticEdit(range: range, replacement: replacement, actionName: actionName)
      }
      guard let index = Self.dataIndex(for: editor) else { return apply() }
      return index.applyingValidatedEdit(validated, apply)
    }

    private static func dataIndex(for editor: ListAwareTextView) -> InlineNoteDataIndex? {
      (editor.enclosingScrollView?.documentView as? NativeEditorDocumentView)?.inlineCharts.dataIndex
    }

    private static func matchesSource(_ storage: NSTextStorage, _ source: String) -> Bool {
      InlineNoteImageProjection.expanded(storage).string.utf8.elementsEqual(source.utf8)
    }

    private static func displayRange(
      for range: NSRange, source: String, in storage: NSTextStorage, sourceIsDisplay: Bool = false
    ) -> NSRange? {
      guard let sourceRange = Range(range, in: source) else { return nil }
      let display = sourceIsDisplay
        ? range : InlineNoteImageProjection.displayRange(forSourceRange: range, in: storage)
      guard Range(display, in: storage.string) != nil,
        (storage.string as NSString).substring(with: display).utf8.elementsEqual(source[sourceRange].utf8),
        !EditorCommands.containsAttachment(in: display, storage: storage)
      else { return nil }
      return display
    }

    private struct EditableRange {
      let display: NSRange
      let attributes: [NSAttributedString.Key: Any]
    }

    private static func editableTableRange(
      for block: NoteMarkdownTable.Block, in storage: NSTextStorage, source: String,
      sourceIsDisplay: Bool = false
    ) -> EditableRange? {
      uniformEditableRange(
        in: storage, source: source, range: block.sourceRange,
        sourceIsDisplay: sourceIsDisplay, allowingFontFallback: true)
    }

    private static func uniformEditableRange(
      in storage: NSTextStorage, source: String, range: NSRange,
      sourceIsDisplay: Bool = false, allowingFontFallback: Bool = false
    ) -> EditableRange? {
      guard let display = displayRange(
        for: range, source: source, in: storage, sourceIsDisplay: sourceIsDisplay
      ), display.length > 0 else { return nil }
      var span = NSRange()
      let first = storage.attributes(at: display.location, longestEffectiveRange: &span, in: display)
      guard first[.link] == nil else { return nil }
      if span == display { return EditableRange(display: display, attributes: first) }
      guard allowingFontFallback else { return nil }
      let text = storage.string as NSString
      let pipe = text.range(of: "|", options: .literal, range: display)
      guard pipe.location != NSNotFound else { return nil }
      let attributes = storage.attributes(at: pipe.location, effectiveRange: nil)
      guard attributes[.link] == nil, let font = attributes[.font] as? NSFont else { return nil }
      let expected = NSDictionary(dictionary: attributes)
      var editable = true
      storage.enumerateAttributes(in: display) { run, range, stop in
        if expected.isEqual(to: run) { return }
        var normalized = run
        normalized[.font] = font
        guard expected.isEqual(to: normalized), let substitute = run[.font] as? NSFont,
          substitute.pointSize == font.pointSize,
          isAutomaticFallback(substitute, for: text.substring(with: range), from: font)
        else {
          editable = false
          stop.pointee = true
          return
        }
      }
      return editable ? EditableRange(display: display, attributes: attributes) : nil
    }

    private static func isAutomaticFallback(
      _ substitute: NSFont, for text: String, from font: NSFont
    ) -> Bool {
      let sample = NSMutableAttributedString(string: text, attributes: [.font: font])
      let full = NSRange(location: 0, length: sample.length)
      sample.fixFontAttribute(in: full)
      var span = NSRange()
      let resolved = sample.attribute(.font, at: 0, longestEffectiveRange: &span, in: full) as? NSFont
      return span == full && resolved == substitute
    }

    private static func lineEnding(in source: NSString, near contentEnd: Int, lineEnd: Int) -> String {
      if lineEnd > contentEnd {
        let end = source.substring(with: NSRange(location: contentEnd, length: lineEnd - contentEnd))
        if end == "\r\n" || end == "\r" || end == "\n" { return end }
      }
      if source.range(of: "\r\n").location != NSNotFound { return "\r\n" }
      if source.range(of: "\n").location != NSNotFound { return "\n" }
      return source.range(of: "\r").location == NSNotFound ? "\n" : "\r"
    }
  }
#endif
