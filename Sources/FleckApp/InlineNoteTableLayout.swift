#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  @MainActor
  final class InlineNoteTableLayout: NSObject {
    enum LinePresentation {
      case grid(CGFloat)
      case markdown(CGFloat)
      case hidden
    }

    @MainActor
    private final class Entry {
      var block: NoteMarkdownTable.Block
      var range: NSRange
      var trackedRange: NSRange?
      var width: CGFloat = 0
      var height: CGFloat = 0
      var host: NSHostingView<InlineNoteTableCard>?

      init(block: NoteMarkdownTable.Block, range: NSRange) {
        self.block = block
        self.range = range
        trackedRange = range
      }
    }

    private struct SourceChange {
      let prefix: Int
      let previousSuffix: Int
      let currentSuffix: Int

      init(previous: String, current: String) {
        let old = previous.utf16
        let new = current.utf16
        let oldCount = old.count
        let newCount = new.count
        prefix = zip(old, new).prefix(while: { $0 == $1 }).count
        let sharedSuffix = zip(old.reversed(), new.reversed())
          .prefix(min(oldCount, newCount) - prefix).prefix(while: { $0 == $1 }).count
        previousSuffix = oldCount - sharedSuffix
        currentSuffix = newCount - sharedSuffix
      }

      func previousStart(of range: NSRange) -> Int? {
        if NSMaxRange(range) <= prefix { return range.location }
        if range.location >= currentSuffix {
          return previousSuffix + range.location - currentSuffix
        }
        return nil
      }

      func remapMarkdownAnchor(_ location: Int) -> Int? {
        if location >= previousSuffix { return currentSuffix + location - previousSuffix }
        return location <= prefix ? location : nil
      }
    }

    private static let maximumCards = 16
    private static let maximumCells = 256

    private weak var document: NativeEditorDocumentView?
    private weak var commands: EditorCommands?
    private var currentNote: (() -> Note?)?
    private var noteID: UUID?
    private var source: String?
    private var theme: FleckThemeSnapshot?
    private var appearance: FleckChromeAppearance?
    private var isEnabled = false
    private var entries: [Int: Entry] = [:]
    private var shownMarkdown: Int?
    private var hiddenCharacters = IndexSet()
    private var trackedCharacterEdit = false

    var hasHiddenCharacters: Bool { !hiddenCharacters.isEmpty }

    func projectsCharacter(at location: Int) -> Bool {
      hiddenCharacters.contains(location)
    }

    init(document: NativeEditorDocumentView) {
      self.document = document
      super.init()
      if let storage = document.textView.textStorage {
        NotificationCenter.default.addObserver(
          self, selector: #selector(trackStorageEdit(_:)),
          name: NSTextStorage.willProcessEditingNotification, object: storage
        )
      }
    }

    @objc private func trackStorageEdit(_ notification: Notification) {
      guard !entries.isEmpty, let storage = notification.object as? NSTextStorage,
        storage.editedMask.contains(.editedCharacters), storage.editedRange.location != NSNotFound
      else { return }
      trackedCharacterEdit = true
      let edited = storage.editedRange
      let delta = storage.changeInLength
      let previousLength = edited.length - delta
      for entry in entries.values {
        guard let range = entry.trackedRange else { continue }
        if previousLength < 0 {
          entry.trackedRange = nil
        } else if edited.location + previousLength <= range.location {
          entry.trackedRange = NSRange(location: range.location + delta, length: range.length)
        } else if edited.location < NSMaxRange(range) {
          entry.trackedRange = nil
        }
      }
    }

    func update(
      noteID: UUID?, source: String, theme: FleckThemeSnapshot, appearance: FleckChromeAppearance,
      isVisible: Bool, isEnabled: Bool, remap: Bool, usesLocalEditCoordinates: Bool,
      commands: EditorCommands, currentNote: @escaping () -> Note?
    ) -> Bool {
      self.commands = commands
      self.currentNote = currentNote
      let noteChanged = self.noteID != noteID
      let presentationChanged =
        self.theme != theme || self.appearance != appearance || self.isEnabled != isEnabled
      self.noteID = noteID
      self.theme = theme
      self.appearance = appearance
      self.isEnabled = isEnabled
      if presentationChanged {
        for entry in entries.values { entry.width = 0 }
      }
      let containsTableSyntax = source.contains("|") && source.contains("---")
      let keepsMarkdownAnchor = !noteChanged && shownMarkdown != nil && !source.isEmpty
      let tableSource = isVisible && (containsTableSyntax || keepsMarkdownAnchor) ? source : nil
      if tableSource == nil, self.source == nil { return false }
      if !noteChanged, !remap, !trackedCharacterEdit, let tableSource,
        self.source?.utf8.elementsEqual(tableSource.utf8) == true
      {
        return presentationChanged && !entries.isEmpty
      }
      let oldSource = self.source
      let useTrackedRanges = !noteChanged && usesLocalEditCoordinates && trackedCharacterEdit
      let change: SourceChange?
      if !noteChanged, let oldSource, let tableSource,
        shownMarkdown != nil || (!useTrackedRanges && !entries.isEmpty),
        !oldSource.utf8.elementsEqual(tableSource.utf8)
      {
        change = SourceChange(previous: oldSource, current: tableSource)
      } else {
        change = nil
      }
      let rawDisplayLocation = useTrackedRanges ? entries.values.first {
        $0.block.sourceRange.location == shownMarkdown
      }?.trackedRange?.location : nil
      if noteChanged || tableSource == nil {
        shownMarkdown = nil
      } else if rawDisplayLocation != nil {
        shownMarkdown = nil
      } else if let change, let shownMarkdown {
        self.shownMarkdown = change.remapMarkdownAnchor(shownMarkdown)
      }
      self.source = tableSource
      return reconcile(
        reuse: !noteChanged, change: change, oldSource: useTrackedRanges ? nil : oldSource,
        useTrackedRanges: useTrackedRanges, rawDisplayLocation: rawDisplayLocation
      ) || (presentationChanged && !entries.isEmpty)
    }

    func focusedDictationStateChanged() {
      guard source != nil else { return }
      if commands?.isFocusedDictationActive == true {
        hiddenCharacters.removeAll()
        for entry in entries.values {
          entry.host?.isHidden = true
          invalidate(entry.range, glyphs: true)
        }
        relayout()
      } else {
        _ = reconcile(useTrackedRanges: trackedCharacterEdit)
        refreshHiddenCharacters()
        for entry in entries.values { invalidate(entry.range, glyphs: true) }
        relayout()
      }
    }

    private func reconcile(
      reuse: Bool = true, change: SourceChange? = nil, oldSource: String? = nil,
      useTrackedRanges: Bool = false, rawDisplayLocation: Int? = nil
    ) -> Bool {
      guard commands?.isFocusedDictationActive != true else { return false }
      guard let storage = document?.textView.textStorage else { return false }
      trackedCharacterEdit = false
      let oldEntries = entries.values.map { ($0, $0.range) }
      let previous: [Int: Entry] = reuse ? Dictionary(uniqueKeysWithValues: oldEntries.compactMap { entry, _ in
        let location = useTrackedRanges ? entry.trackedRange?.location : entry.block.sourceRange.location
        return location.map { ($0, entry) }
      }) : [:]
      let previousBlocks = change == nil ? nil : oldSource.map(NoteMarkdownTable.blocks(in:))
      var next: [Int: Entry] = [:]
      var invalidated: [NSRange] = []
      var cells = 0
      if let source, commands != nil {
        let sourceIsDisplay = storage.string.utf8.elementsEqual(source.utf8)
        if sourceIsDisplay || InlineNoteImageProjection.expanded(storage).string.utf8.elementsEqual(source.utf8) {
          let blocks = NoteMarkdownTable.blocks(in: source)
          for block in blocks {
            if next.count == Self.maximumCards { break }
            let cellCount = block.table.headers.count * (block.table.rows.count + 1)
            guard cellCount <= Self.maximumCells - cells else { continue }
            guard let range = EditorNoteDataTarget.inlineDisplayRange(
              for: block, in: storage, source: source, sourceIsDisplay: sourceIsDisplay
            ) else { continue }
            cells += cellCount
            if rawDisplayLocation == range.location { shownMarkdown = block.sourceRange.location }
            let previousStart: Int?
            if useTrackedRanges {
              previousStart = range.location
            } else if let change {
              previousStart = change.previousStart(of: block.sourceRange)
            } else {
              previousStart = block.sourceRange.location
            }
            if let previousStart, let entry = previous[previousStart], entry.block.table == block.table,
              previousBlocks.map({ old in
                old.lazy.filter { $0.table == block.table }.prefix(2).count == 1
                  && blocks.lazy.filter { $0.table == block.table }.prefix(2).count == 1
              }) ?? true
            {
              if entry.range != range || (entry.block.chartRange == nil) != (block.chartRange == nil) {
                entry.width = 0
                invalidated.append(range)
              }
              entry.block = block
              entry.range = range
              entry.trackedRange = range
              next[range.location] = entry
            } else {
              next[range.location] = Entry(block: block, range: range)
              invalidated.append(range)
            }
          }
        }
      }
      entries = next
      for (entry, oldRange) in oldEntries {
        if next[entry.range.location] !== entry {
          entry.host?.removeFromSuperview()
          invalidated.append(oldRange)
        } else if oldRange != entry.range {
          invalidated.append(oldRange)
        }
      }
      guard !invalidated.isEmpty else { return false }
      refreshHiddenCharacters()
      for range in invalidated { invalidate(range, glyphs: true) }
      return true
    }

    func prepare(width: CGFloat) {
      guard commands?.isFocusedDictationActive != true, width > 0, let document, let theme,
        let appearance else { return }
      let chrome = NotesSolidChrome(theme: theme, appearance: appearance)
      for entry in entries.values where entry.width != width {
        entry.width = width
        let root = InlineNoteTableCard(
          table: entry.block.table, width: width, theme: theme, chrome: chrome,
          isEnabled: isEnabled, showsMarkdown: shownMarkdown == entry.block.sourceRange.location,
          canCreateChart: entry.block.chartRange == nil,
          makeChartTarget: { [weak self, weak entry] in
            guard let self, let entry, self.entries[entry.range.location] === entry,
              let commands = self.commands, let currentNote = self.currentNote, let note = currentNote(),
              note.id == self.noteID,
              let target = EditorNoteDataTarget(
                action: .chart, note: note, commands: commands, sourceBlock: entry.block
              )
            else { return nil }
            return { chart in target.applyChart(chart, note: currentNote(), commands: commands) }
          },
          onApply: { [weak self, weak entry] table in
            guard let self, let entry else { return false }
            return self.apply(table, to: entry)
          },
          onToggleMarkdown: { [weak self, weak entry] in
            guard let self, let entry, self.entries[entry.range.location] === entry else { return }
            let anchor = entry.block.sourceRange.location
            self.showMarkdown(self.shownMarkdown == anchor ? nil : anchor)
            if let textView = self.document?.textView {
              textView.window?.makeFirstResponder(textView)
              if self.shownMarkdown != nil {
                textView.setSelectedRange(NSRange(location: entry.range.location, length: 0))
              }
            }
          },
          onHeight: { [weak self, weak entry] height in
            DispatchQueue.main.async {
              guard let self, let entry, entry.width == width,
                self.entries[entry.range.location] === entry, self.setHeight(height, for: entry)
              else { return }
              self.relayout()
            }
          }
        )
        if let host = entry.host {
          host.rootView = root
        } else {
          let host = NSHostingView(rootView: root)
          host.setAccessibilityIdentifier("FleckInlineNoteTable")
          entry.host = host
          document.addSubview(host, positioned: .above, relativeTo: document.textView)
        }
        if let host = entry.host {
          let height = host.fittingSize.height
          _ = setHeight(height > 0 ? height : 38, for: entry)
        }
      }
    }

    func position() {
      guard commands?.isFocusedDictationActive != true, !entries.isEmpty, let textView = document?.textView,
        let manager = textView.layoutManager
      else { return }
      let origin = textView.textContainerOrigin
      for entry in entries.values {
        guard let host = entry.host, entry.height > 0,
          entry.range.location < (textView.textStorage?.length ?? 0)
        else { entry.host?.isHidden = true; continue }
        let glyph = manager.glyphIndexForCharacter(at: entry.range.location)
        guard glyph < manager.numberOfGlyphs else { host.isHidden = true; continue }
        let fragment = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        guard fragment.height >= entry.height + 8 else { host.isHidden = true; continue }
        let frame = NSRect(
          x: textView.frame.minX + origin.x,
          y: textView.frame.minY + origin.y + fragment.minY + 4,
          width: entry.width, height: entry.height
        )
        if host.frame != frame { host.frame = frame }
        host.isHidden = false
      }
    }

    func hidesCharacter(at location: Int, in text: NSString) -> Bool {
      guard hiddenCharacters.contains(location), location < text.length else { return false }
      switch text.character(at: location) {
      case 0xA, 0xD, 0x2028, 0x2029: return false
      default: return true
      }
    }

    func linePresentation(at location: Int) -> LinePresentation? {
      guard commands?.isFocusedDictationActive != true else { return nil }
      if let entry = entries[location], entry.height > 0 {
        return shownMarkdown == entry.block.sourceRange.location
          ? .markdown(entry.height + 8) : .grid(entry.height + 8)
      }
      return hiddenCharacters.contains(location) ? .hidden : nil
    }

    func revealGrid(containing location: Int) -> Bool {
      guard hiddenCharacters.contains(location),
        let document, let scroll = document.enclosingScrollView,
        let entry = entries.values.first(where: { NSLocationInRange(location, $0.range) }),
        let host = entry.host, !host.isHidden, !host.bounds.isEmpty,
        scroll.documentVisibleRect.height >= host.frame.height
      else { return false }
      _ = host.scrollToVisible(host.bounds)
      return true
    }

    func revealMarkdownForPartialEdit(_ range: NSRange) {
      guard range.location != NSNotFound, !hiddenCharacters.isEmpty else { return }
      let affected = entries.values.first {
        let start = $0.range.location
        let end = NSMaxRange($0.range)
        guard $0.block.sourceRange.location != shownMarkdown else { return false }
        if range.length == 0 { return range.location > start && range.location < end }
        return NSIntersectionRange($0.range, range).length > 0
          && !(range.location <= start && NSMaxRange(range) >= end)
      }
      if let affected { showMarkdown(affected.block.sourceRange.location) }
    }

    private func apply(_ table: NoteMarkdownTable, to entry: Entry) -> Bool {
      guard entries[entry.range.location] === entry, let commands, let note = currentNote?(),
        note.id == noteID, let textView = document?.textView, commands.textView === textView,
        let target = EditorNoteDataTarget(action: .edit, note: note, commands: commands, sourceBlock: entry.block),
        target.applyTable(table, note: note, commands: commands)
      else { return false }
      textView.window?.makeFirstResponder(textView)
      return true
    }

    private func showMarkdown(_ location: Int?) {
      let affected = entries.values.filter {
        $0.block.sourceRange.location == shownMarkdown || $0.block.sourceRange.location == location
      }
      shownMarkdown = location
      refreshHiddenCharacters()
      for entry in affected {
        entry.width = 0
        invalidate(entry.range, glyphs: true)
      }
      relayout()
    }

    private func refreshHiddenCharacters() {
      hiddenCharacters = IndexSet()
      for entry in entries.values where entry.block.sourceRange.location != shownMarkdown {
        hiddenCharacters.insert(integersIn: entry.range.location..<NSMaxRange(entry.range))
      }
    }

    private func setHeight(_ height: CGFloat, for entry: Entry) -> Bool {
      guard height.isFinite, height > 0 else { return false }
      let rounded = ceil(height)
      guard rounded != entry.height else { return false }
      entry.height = rounded
      invalidate(entry.range)
      return true
    }

    private func invalidate(_ range: NSRange, glyphs: Bool = false) {
      guard let textView = document?.textView, let storage = textView.textStorage,
        range.location < storage.length, let manager = textView.layoutManager
      else { return }
      let valid = NSRange(location: range.location, length: min(range.length, storage.length - range.location))
      let paragraphs = (storage.string as NSString).paragraphRange(for: valid)
      if glyphs {
        manager.invalidateGlyphs(forCharacterRange: paragraphs, changeInLength: 0, actualCharacterRange: nil)
      }
      manager.invalidateLayout(forCharacterRange: paragraphs, actualCharacterRange: nil)
    }

    private func relayout() {
      (document?.enclosingScrollView as? NativeEditorScrollView)?.relayoutDocument()
    }
  }
#endif
