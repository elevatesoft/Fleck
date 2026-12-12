#if os(macOS)
  import AppKit
  import FleckCore
  import UniformTypeIdentifiers

  /// The note, editor session and selection an Image or Attachment sheet was opened for.
  /// Confirming inserts only while all of them are still current; otherwise nothing is inserted.
  @MainActor
  struct EditorInsertionTarget {
    let noteID: UUID
    let revision: UInt64
    let generation: UInt64
    weak var editor: NSTextView?
    weak var storage: NSTextStorage?
    let selection: NSRange

    func isCurrent(note: Note?, commands: EditorCommands) -> Bool {
      guard note?.id == noteID, note?.revision == revision,
        commands.canPerformBodyCommand, commands.editorSessionGeneration == generation,
        let editor, commands.textView === editor, let storage, editor.textStorage === storage,
        !editor.hasMarkedText(), editor.selectedRange() == selection
      else { return false }
      return true
    }
  }

  enum EditorCalloutKind: String, CaseIterable, Hashable {
    case note = "Note"
    case tip = "Tip"
    case important = "Important"
    case warning = "Warning"
    case caution = "Caution"
  }

  enum EditorDateTimeFormat: String, CaseIterable, Hashable {
    case date = "Date"
    case shortDate = "Short Date"
    case time = "Time"
    case dateAndTime = "Date and Time"
    case isoDate = "ISO Date"

    @MainActor private static var formatters: [EditorDateTimeFormat: DateFormatter] = [:]

    @MainActor func string(from date: Date) -> String {
      if let formatter = Self.formatters[self] { return formatter.string(from: date) }
      let formatter = DateFormatter()
      switch self {
      case .date:
        formatter.dateStyle = .long
      case .shortDate:
        formatter.dateStyle = .short
      case .time:
        formatter.timeStyle = .short
      case .dateAndTime:
        formatter.dateStyle = .long
        formatter.timeStyle = .short
      case .isoDate:
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
      }
      Self.formatters[self] = formatter
      return formatter.string(from: date)
    }
  }

  enum EditorMathKind: String, CaseIterable, Hashable {
    case inline = "Inline Math"
    case block = "Math Block"

    var delimiter: String { self == .inline ? "$" : "$$" }
  }

  enum EditorCharacterSpacing: String, CaseIterable, Hashable {
    case tighter = "Tighter"
    case normal = "Normal"
    case loose = "Loose"
    case looser = "Looser"

    var kern: CGFloat {
      switch self {
      case .tighter: -0.5
      case .normal: 0
      case .loose: 1
      case .looser: 2
      }
    }
  }

  struct EditorWordCount: Equatable {
    var isSelection: Bool
    var words = 0
    var characters = 0
    var charactersExcludingSpaces = 0
    var paragraphs = 0

    var readingMinutes: Int { words == 0 ? 0 : max(1, Int((Double(words) / 230).rounded())) }

    init(isSelection: Bool) { self.isSelection = isSelection }

    init(text: String, isSelection: Bool) {
      self.isSelection = isSelection
      let ns = text as NSString
      let full = NSRange(location: 0, length: ns.length)
      var words = 0
      ns.enumerateSubstrings(in: full, options: [.byWords, .substringNotRequired]) { _, _, _, _ in
        words += 1
      }
      var characters = 0
      var visible = 0
      ns.enumerateSubstrings(in: full, options: [.byComposedCharacterSequences]) { substring, _, _, _ in
        guard let substring, substring != "\u{FFFC}" else { return }
        characters += 1
        if substring.unicodeScalars.contains(where: { !CharacterSet.whitespacesAndNewlines.contains($0) }) {
          visible += 1
        }
      }
      var paragraphs = 0
      ns.enumerateSubstrings(in: full, options: [.byParagraphs]) { substring, _, _, _ in
        if substring?.contains(where: { !$0.isWhitespace }) == true { paragraphs += 1 }
      }
      self.words = words
      self.characters = characters
      charactersExcludingSpaces = visible
      self.paragraphs = paragraphs
    }
  }

  struct EditorOutlineEntry: Equatable {
    let title: String
    /// 0 for Title, 1–6 for headings.
    let level: Int
    let location: Int
  }

  @MainActor
  extension EditorCommands {
    // MARK: - Text

    /// Switches the selection between the editor's monospaced code face and its body face,
    /// leaving bold and italic traits in place. Only the selected runs are read.
    @discardableResult
    func toggleInlineCode() -> Bool {
      guard canPerformBodyCommand, let textView, let storage = textView.textStorage else { return false }
      let range = textView.selectedRange()
      if range.length == 0 {
        let current = textView.typingAttributes[.font] as? NSFont
        textView.typingAttributes[.font] = inlineCodeToggled(current, toCode: current?.isFixedPitch != true)
        refreshFormattingState()
        return true
      }
      guard NSMaxRange(range) <= storage.length else { return false }
      var allCode = true
      storage.enumerateAttribute(.font, in: range) { value, _, stop in
        if (value as? NSFont)?.isFixedPitch != true {
          allCode = false
          stop.pointee = true
        }
      }
      return mutateAttributedRange(range, in: textView) { replacement in
        let full = NSRange(location: 0, length: replacement.length)
        replacement.enumerateAttribute(.font, in: full) { value, run, _ in
          replacement.addAttribute(
            .font, value: inlineCodeToggled(value as? NSFont, toCode: !allCode), range: run
          )
        }
      }
    }

    private func inlineCodeToggled(_ font: NSFont?, toCode: Bool) -> NSFont {
      let size = font?.pointSize ?? bodyFontSize
      let traits = font.map { NSFontManager.shared.traits(of: $0) }?
        .intersection([.boldFontMask, .italicFontMask]) ?? []
      var result = toCode
        ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        : EditorTypography.bodyFont(family: bodyFontFamily, size: size)
      if !traits.isEmpty { result = NSFontManager.shared.convert(result, toHaveTrait: traits) }
      return result
    }

    @discardableResult
    func applyCharacterSpacing(_ spacing: EditorCharacterSpacing) -> Bool {
      guard canPerformBodyCommand, let textView else { return false }
      let range = textView.selectedRange()
      if range.length == 0 {
        if spacing == .normal { textView.typingAttributes.removeValue(forKey: .kern) }
        else { textView.typingAttributes[.kern] = spacing.kern }
        refreshFormattingState()
        return true
      }
      return mutateAttributedRange(range, in: textView) { replacement in
        let full = NSRange(location: 0, length: replacement.length)
        if spacing == .normal { replacement.removeAttribute(.kern, range: full) }
        else { replacement.addAttribute(.kern, value: spacing.kern, range: full) }
      }
    }

    /// The tracking of the first selected character, or of the typing attributes at a caret.
    func selectedCharacterSpacing(in textView: NSTextView) -> EditorCharacterSpacing? {
      let range = textView.selectedRange()
      let value: Any?
      if range.length > 0, let storage = textView.textStorage, range.location < storage.length {
        value = storage.attribute(.kern, at: range.location, effectiveRange: nil)
      } else {
        value = textView.typingAttributes[.kern]
      }
      let kern = (value as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
      return EditorCharacterSpacing.allCases.first { abs($0.kern - kern) < 0.01 }
    }

    // MARK: - Paragraph

    /// Sorts the paragraphs the selection touches, keeping each line's own attributes, as one undo step.
    @discardableResult
    func sortSelectedLines(descending: Bool) -> Bool {
      guard canPerformBodyCommand, let textView, let storage = textView.textStorage else { return false }
      let ns = textView.string as NSString
      let selection = textView.selectedRange()
      guard selection.length > 0, NSMaxRange(selection) <= ns.length else { return false }
      let lastCharacter = max(selection.location, NSMaxRange(selection) - 1)
      let range = NSUnionRange(
        ns.paragraphRange(for: NSRange(location: selection.location, length: 0)),
        ns.paragraphRange(for: NSRange(location: lastCharacter, length: 0))
      )
      guard !Self.containsAttachment(in: range, storage: storage) else { return false }
      var lines: [NSAttributedString] = []
      var separator: NSAttributedString?
      var trailing: NSAttributedString?
      var location = range.location
      while location < NSMaxRange(range) {
        var end = 0
        var contentsEnd = 0
        ns.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
        let clampedEnd = min(end, NSMaxRange(range))
        lines.append(storage.attributedSubstring(from: NSRange(location: location, length: contentsEnd - location)))
        if contentsEnd < clampedEnd {
          let terminator = storage.attributedSubstring(
            from: NSRange(location: contentsEnd, length: clampedEnd - contentsEnd)
          )
          if separator == nil { separator = terminator }
          if clampedEnd == NSMaxRange(range) { trailing = terminator }
        }
        guard clampedEnd > location else { break }
        location = clampedEnd
      }
      guard lines.count > 1, let separator else { return false }
      let sorted = lines.enumerated().sorted { lhs, rhs in
        let order = lhs.element.string.localizedStandardCompare(rhs.element.string)
        if order == .orderedSame { return lhs.offset < rhs.offset }
        return descending ? order == .orderedDescending : order == .orderedAscending
      }.map(\.element)
      guard sorted.map(\.string) != lines.map(\.string) else { return false }
      let replacement = NSMutableAttributedString()
      for (index, line) in sorted.enumerated() {
        if index > 0 { replacement.append(separator) }
        replacement.append(line)
      }
      if let trailing { replacement.append(trailing) }
      return replaceAttributedRange(
        range, in: textView, with: replacement,
        selection: NSRange(location: range.location, length: replacement.length - (trailing?.length ?? 0))
      )
    }

    // MARK: - Insert

    @discardableResult
    func insertDivider() -> Bool {
      insertBlock("---", style: .normal, caretOffset: nil)
    }

    @discardableResult
    func insertCodeBlock() -> Bool {
      let selected = selectedPlainText
      return insertBlock(selected ?? "", style: .code, caretOffset: selected == nil ? 0 : nil)
    }

    @discardableResult
    func insertCallout(_ kind: EditorCalloutKind) -> Bool {
      let label = kind.rawValue + ": "
      let body = selectedPlainText ?? ""
      return insertBlock(label + body, style: .quote, caretOffset: (label + body).utf16.count) { block in
        let labelRange = NSRange(location: 0, length: (kind.rawValue as NSString).length + 1)
        if let font = block.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
          block.addAttribute(
            .font, value: NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask), range: labelRange
          )
        }
      }
    }

    @discardableResult
    func insertMath(_ kind: EditorMathKind) -> Bool {
      let delimiter = kind.delimiter
      let inner = selectedPlainText ?? ""
      let text = delimiter + inner + delimiter
      let caret = (delimiter + inner).utf16.count
      if kind == .block {
        return insertBlock(text, style: .code, caretOffset: caret)
      }
      return insertInline(text, caretOffset: caret) { inserted in
        let size = (inserted.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? self.bodyFontSize
        inserted.addAttribute(
          .font, value: NSFont.monospacedSystemFont(ofSize: size, weight: .regular),
          range: NSRange(location: 0, length: inserted.length)
        )
      }
    }

    /// Inserts the next free [^n] marker at the caret and its definition line at the end of the note,
    /// then leaves the caret on the definition. Both edits undo together.
    @discardableResult
    func insertFootnote() -> Bool {
      guard canPerformBodyCommand, let textView, let storage = textView.textStorage else { return false }
      let number = Self.nextFootnoteNumber(in: textView.string)
      let marker = "[^\(number)]"
      let selection = textView.selectedRange()
      let insertionPoint = NSMaxRange(selection)
      guard insertionPoint <= storage.length else { return false }
      let undoManager = textView.undoManager
      undoManager?.beginUndoGrouping()
      defer {
        undoManager?.endUndoGrouping()
        undoManager?.setActionName("Insert Footnote")
      }
      var attributes = textView.typingAttributes
      attributes.removeValue(forKey: .attachment)
      attributes.removeValue(forKey: .link)
      let markerText = NSAttributedString(string: marker, attributes: attributes)
      guard replaceAttributedRange(
        NSRange(location: insertionPoint, length: 0), in: textView, with: markerText,
        selection: NSRange(location: insertionPoint + markerText.length, length: 0)
      ) else { return false }
      let end = storage.length
      let needsBreak = end > 0
        && !CharacterSet.newlines.contains(
          UnicodeScalar((storage.string as NSString).character(at: end - 1)) ?? "a"
        )
      let definition = NSAttributedString(
        string: (needsBreak ? "\n" : "") + "[^\(number)]: ",
        attributes: EditorTypography.defaultAttributes(family: bodyFontFamily, size: bodyFontSize)
      )
      guard replaceAttributedRange(
        NSRange(location: end, length: 0), in: textView, with: definition,
        selection: NSRange(location: end + definition.length, length: 0)
      ) else { return false }
      textView.scrollRangeToVisible(textView.selectedRange())
      return true
    }

    static func nextFootnoteNumber(in text: String) -> Int {
      guard text.contains("[^") else { return 1 }
      let pattern = try? NSRegularExpression(pattern: #"\[\^(\d{1,6})\]"#)
      let ns = text as NSString
      var highest = 0
      pattern?.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { match, _, _ in
        guard let match, let value = Int(ns.substring(with: match.range(at: 1))) else { return }
        highest = max(highest, value)
      }
      return highest + 1
    }

    @discardableResult
    func insertDateTime(_ format: EditorDateTimeFormat, date: Date = Date()) -> Bool {
      let text = format.string(from: date)
      return insertInline(text, caretOffset: text.utf16.count)
    }

    @discardableResult
    func insertTag() -> Bool {
      guard let textView else { return false }
      let location = textView.selectedRange().location
      let ns = textView.string as NSString
      let needsSpace = location > 0 && location <= ns.length
        && ns.substring(with: ns.rangeOfComposedCharacterSequence(at: location - 1))
          .unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
      let selected = selectedPlainText.map { $0.replacingOccurrences(of: " ", with: "-") } ?? ""
      let text = (needsSpace ? " " : "") + "#" + selected
      return insertInline(text, caretOffset: text.utf16.count)
    }

    @discardableResult
    func showEmojiAndSymbols() -> Bool {
      guard canPerformBodyCommand, let textView, let window = textView.window else { return false }
      window.makeFirstResponder(textView)
      NSApp.orderFrontCharacterPalette(textView)
      return true
    }

    /// Inserts a link to a local file at the caret, labelled with the file name.
    @discardableResult
    func insertFileLink(_ url: URL) -> Bool {
      guard canPerformBodyCommand, let textView, url.isFileURL else { return false }
      let range = textView.selectedRange()
      guard let storage = textView.textStorage, !Self.containsAttachment(in: range, storage: storage)
      else { return false }
      return applyWebLink(
        url: url, range: range, displayText: range.length == 0 ? url.lastPathComponent : nil,
        expectedTextView: textView, expectedStorage: storage
      )
    }

    /// Hands the chosen image files to the editor's own file-paste pipeline, which imports
    /// them off the main thread and inserts them exactly like a pasted Finder image.
    @discardableResult
    func insertImageFiles(_ urls: [URL]) -> Bool {
      guard canPerformBodyCommand, let textView = textView as? ListAwareTextView,
        textView.inlineImageStore != nil, !urls.isEmpty
      else { return false }
      let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.fleck.insert-image.\(UUID().uuidString)"))
      defer { pasteboard.releaseGlobally() }
      pasteboard.clearContents()
      guard pasteboard.writeObjects(urls.map { $0 as NSURL }) else { return false }
      textView.window?.makeFirstResponder(textView)
      return textView.pasteClipboardImage(from: pasteboard)
    }

    /// Pins an insertion to the note, editor session and selection captured when a sheet opens.
    func insertionTarget(note: Note?) -> EditorInsertionTarget? {
      guard canPerformBodyCommand, let note, let textView, let storage = textView.textStorage
      else { return nil }
      return EditorInsertionTarget(
        noteID: note.id, revision: note.revision, generation: editorSessionGeneration,
        editor: textView, storage: storage, selection: textView.selectedRange()
      )
    }

    var canInsertImages: Bool {
      canPerformBodyCommand && (textView as? ListAwareTextView)?.inlineImageStore != nil
    }

    // MARK: - Review

    /// Counts the selection, or the whole note with no selection. Runs only when asked.
    func wordCount() -> EditorWordCount {
      guard let textView else { return EditorWordCount(isSelection: false) }
      let selection = textView.selectedRange()
      let ns = textView.string as NSString
      if selection.length > 0, NSMaxRange(selection) <= ns.length {
        return EditorWordCount(text: ns.substring(with: selection), isSelection: true)
      }
      return EditorWordCount(text: textView.string, isSelection: false)
    }

    /// Lists Title and Heading 1–6 paragraphs by reading one font and one paragraph style
    /// per paragraph. Runs only when the outline is opened.
    func documentOutline() -> [EditorOutlineEntry] {
      guard let textView, let storage = textView.textStorage, storage.length > 0 else { return [] }
      let levels: [(EditorTextStyle, Int)] = [
        (.title, 0), (.heading1, 1), (.heading2, 2), (.heading3, 3),
        (.heading4, 4), (.heading5, 5), (.heading6, 6),
      ]
      let presets = levels.map { style, level in
        (font: font(for: style),
         metrics: EditorTypography.presetParagraphMetrics(for: style, size: bodyFontSize),
         level: level)
      }
      let ns = storage.string as NSString
      var entries: [EditorOutlineEntry] = []
      var location = 0
      while location < ns.length {
        var end = 0
        var contentsEnd = 0
        ns.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
        defer { location = max(end, location + 1) }
        guard contentsEnd > location,
          let font = storage.attribute(.font, at: location, effectiveRange: nil) as? NSFont,
          NSFontManager.shared.traits(of: font).contains(.boldFontMask)
        else { continue }
        let paragraph = storage.attribute(.paragraphStyle, at: location, effectiveRange: nil)
          as? NSParagraphStyle ?? .default
        guard let preset = presets.first(where: {
          EditorTypography.fontsVisuallyMatch(font, $0.font) && $0.metrics.matches(paragraph)
        }) else { continue }
        let title = ns.substring(with: NSRange(location: location, length: contentsEnd - location))
          .trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { continue }
        entries.append(EditorOutlineEntry(title: title, level: preset.level, location: location))
      }
      return entries
    }

    func revealOutlineEntry(_ entry: EditorOutlineEntry) {
      guard let textView, let storage = textView.textStorage, entry.location <= storage.length else { return }
      let range = NSRange(location: entry.location, length: 0)
      textView.window?.makeFirstResponder(textView)
      textView.setSelectedRange(range)
      textView.scrollRangeToVisible(range)
      let title = (entry.title as NSString).length
      if entry.location + title <= storage.length {
        textView.showFindIndicator(for: NSRange(location: entry.location, length: title))
      }
    }

    // MARK: - Shared insertion

    private var selectedPlainText: String? {
      guard let textView else { return nil }
      let range = textView.selectedRange()
      guard range.length > 0, NSMaxRange(range) <= (textView.string as NSString).length,
        let storage = textView.textStorage, !Self.containsAttachment(in: range, storage: storage)
      else { return nil }
      return (textView.string as NSString).substring(with: range)
    }

    /// Replaces the selection with text in the surrounding typing attributes as one undo step.
    private func insertInline(
      _ text: String, caretOffset: Int,
      configure: ((NSMutableAttributedString) -> Void)? = nil
    ) -> Bool {
      guard canPerformBodyCommand, let textView, let storage = textView.textStorage else { return false }
      let range = textView.selectedRange()
      guard NSMaxRange(range) <= storage.length, !Self.containsAttachment(in: range, storage: storage)
      else { return false }
      var attributes = textView.typingAttributes
      attributes.removeValue(forKey: .attachment)
      attributes.removeValue(forKey: .link)
      let inserted = NSMutableAttributedString(string: text, attributes: attributes)
      configure?(inserted)
      return replaceAttributedRange(
        range, in: textView, with: inserted,
        selection: NSRange(location: range.location + min(caretOffset, inserted.length), length: 0)
      )
    }

    /// Replaces the selection with its own paragraph in a text style, adding line breaks
    /// only where the neighbours need them. A nil caret offset places the caret after the block.
    private func insertBlock(
      _ text: String, style: EditorTextStyle, caretOffset: Int?,
      configure: ((NSMutableAttributedString) -> Void)? = nil
    ) -> Bool {
      guard canPerformBodyCommand, let textView, let storage = textView.textStorage else { return false }
      let range = textView.selectedRange()
      let ns = textView.string as NSString
      guard NSMaxRange(range) <= ns.length, !Self.containsAttachment(in: range, storage: storage)
      else { return false }
      let isBreak = { (index: Int) in
        CharacterSet.newlines.contains(UnicodeScalar(ns.character(at: index)) ?? "a")
      }
      let leadingBreak = range.location > 0 && !isBreak(range.location - 1)
      let end = NSMaxRange(range)
      let followedByText = end < ns.length && !isBreak(end)
      let bodyAttributes = EditorTypography.defaultAttributes(family: bodyFontFamily, size: bodyFontSize)
      let blockAttributes: [NSAttributedString.Key: Any] = [
        .font: font(for: style),
        .paragraphStyle: EditorTypography.presetParagraphStyle(
          for: style, family: bodyFontFamily, size: bodyFontSize
        ),
      ]
      let block = NSMutableAttributedString(string: text, attributes: blockAttributes)
      configure?(block)
      let replacement = NSMutableAttributedString()
      if leadingBreak {
        let previous = storage.attributes(at: range.location - 1, effectiveRange: nil)
          .filter { $0.key != .attachment && $0.key != .link }
        replacement.append(NSAttributedString(string: "\n", attributes: previous))
      }
      if block.length == 0, !leadingBreak, end < ns.length, !followedByText {
        let isCRLF = ns.character(at: end) == 0x0D && end + 1 < ns.length && ns.character(at: end + 1) == 0x0A
        let breakRange = NSRange(location: end, length: isCRLF ? 2 : 1)
        let current = storage.attributedSubstring(from: breakRange)
        let styled = NSMutableAttributedString(attributedString: current)
        styled.addAttributes(blockAttributes, range: NSRange(location: 0, length: styled.length))
        if styled != current {
          guard mutateAttributedRange(breakRange, in: textView, mutation: { paragraph in
            paragraph.addAttributes(blockAttributes, range: NSRange(location: 0, length: paragraph.length))
          }) else { return false }
        }
        textView.setSelectedRange(NSRange(location: end, length: 0))
        textView.typingAttributes = blockAttributes
        refreshFormattingState()
        return true
      }
      let blockStart = replacement.length
      replacement.append(block)
      let reusesNextBreak = end < ns.length && !followedByText
      if !reusesNextBreak {
        replacement.append(NSAttributedString(string: "\n", attributes: blockAttributes))
      }
      let caret = caretOffset.map { blockStart + min($0, block.length) }
        ?? (replacement.length + (reusesNextBreak ? 1 : 0))
      let replaced = replaceAttributedRange(
        range, in: textView, with: replacement,
        selection: NSRange(location: range.location + caret, length: 0)
      )
      if replaced, caretOffset == nil, end == ns.length {
        textView.typingAttributes = bodyAttributes
        refreshFormattingState()
      } else if replaced, block.length == 0 {
        textView.typingAttributes = blockAttributes
        refreshFormattingState()
      }
      return replaced
    }
  }

#endif
