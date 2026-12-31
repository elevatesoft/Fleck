#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  @MainActor
  final class InlineNoteTableHostingView: NSHostingView<InlineNoteTableCard>, InlineCullableHost {
    var tableRect: CGRect = .zero
    var chromeVisible = false
    var usesMarkdownChrome = false
    var isLaidOut = false

    override func hitTest(_ point: NSPoint) -> NSView? {
      let local = superview.map { convert(point, from: $0) } ?? point
      guard usesMarkdownChrome ? chromeVisible && bounds.contains(local) : tableRect.contains(local) else {
        return nil
      }
      return super.hitTest(point)
    }
  }

  @MainActor
  final class InlineNoteTableLayout: NSObject {
    enum LinePresentation {
      case grid(CGFloat)
      case markdown(CGFloat)
      case hidden
    }

    private struct RenderKey: Equatable {
      let table: NoteMarkdownTable
      let chart: NoteTableChartSpec?
      let width: CGFloat
      let showsMarkdown: Bool
      let isEnabled: Bool
      let canCreateChart: Bool
      let theme: FleckThemeSnapshot
      let appearance: FleckChromeAppearance

      func matchesLayout(of other: RenderKey) -> Bool {
        chart == other.chart && width == other.width && showsMarkdown == other.showsMarkdown
          && isEnabled == other.isEnabled && canCreateChart == other.canCreateChart
          && theme == other.theme && appearance == other.appearance
      }
    }

    @MainActor
    private final class Entry {
      var block: NoteMarkdownTable.Block
      var range: NSRange
      var trackedRange: NSRange?
      var width: CGFloat = 0
      var height: CGFloat = 0
      var rendered: RenderKey?
      var host: InlineNoteTableHostingView?
      let session = InlineNoteTableSession()

      init(block: NoteMarkdownTable.Block, range: NSRange) {
        self.block = block
        self.range = range
        trackedRange = range
        session.noteTable = block.table
      }

      var isBeingEdited: Bool {
        if session.hasUnsavedDraft { return true }
        guard let host, let editor = host.window?.firstResponder as? NSTextView, editor.isFieldEditor,
          let field = editor.delegate as? NSView
        else { return false }
        return field.isDescendant(of: host)
      }
    }

    private typealias SourceChange = InlineNoteDataIndex.SourceChange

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
    private var directDisplaySource: String?
    private var trackedPresentation: (heights: [Int: CGFloat], hidden: IndexSet)?
    private var trackedCharacterEdit = false
    private var trackedEditKeepsTables = false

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
      let directSource = directDisplaySource
      directDisplaySource = nil
      let canTranslate = trackedPresentation == nil && directSource != nil
        && shownMarkdown == nil && commands?.isFocusedDictationActive != true
        && entries.values.contains { $0.range.location > edited.location }
        && entries.values.allSatisfy { $0.trackedRange == $0.range }
        && InlineNoteDataIndex.isPlainWordCharacterShift(in: storage, from: directSource)
      let inserted = (storage.string as NSString).substring(
        with: NSIntersectionRange(edited, NSRange(location: 0, length: (storage.string as NSString).length)))
      let keepsTablesIntact =
        !inserted.contains("|") && !inserted.contains("\n") && !inserted.contains("\r")
      var outsideTables = true
      for entry in entries.values {
        guard let range = entry.trackedRange else {
          outsideTables = false
          continue
        }
        let previousEdit = NSRange(location: edited.location, length: max(previousLength, 0))
        if NSIntersectionRange(previousEdit, range).length > 0 { outsideTables = false }
        if previousLength < 0 {
          entry.trackedRange = nil
          outsideTables = false
        } else if edited.location + previousLength <= range.location {
          entry.trackedRange = NSRange(location: range.location + delta, length: range.length)
        } else if edited.location < NSMaxRange(range) {
          entry.trackedRange = nil
          outsideTables = false
        }
      }
      trackedEditKeepsTables = keepsTablesIntact && outsideTables
      trackedPresentation = nil
      if canTranslate && trackedEditKeepsTables {
        var heights: [Int: CGFloat] = [:]
        var hidden = IndexSet()
        for entry in entries.values {
          guard let range = entry.trackedRange else { continue }
          if entry.height > 0 { heights[range.location] = entry.height }
          hidden.insert(integersIn: range.location..<NSMaxRange(range))
        }
        trackedPresentation = (heights, hidden)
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
      if noteChanged || self.source.map({ !inlineSourceBytesMatch($0, source) }) == true {
        flushPendingDrafts()
      }
      let presentationChanged =
        self.theme != theme || self.appearance != appearance || self.isEnabled != isEnabled
      self.noteID = noteID
      self.theme = theme
      self.appearance = appearance
      self.isEnabled = isEnabled
      if presentationChanged {
        for entry in entries.values { entry.rendered = nil }
      }
      let containsTableSyntax = inlineSourceContains(source, "|") && inlineSourceContains(source, "---")
      let keepsMarkdownAnchor = !noteChanged && shownMarkdown != nil && !source.isEmpty
      let tableSource = isVisible && (containsTableSyntax || keepsMarkdownAnchor) ? source : nil
      if tableSource == nil, self.source == nil { return false }
      if !noteChanged, !remap, !trackedCharacterEdit, let tableSource, let previous = self.source,
        inlineSourceBytesMatch(previous, tableSource)
      {
        return presentationChanged && !entries.isEmpty
      }
      let oldSource = self.source
      let useTrackedRanges = !noteChanged && usesLocalEditCoordinates && trackedCharacterEdit
      let keepsTablesAndShiftsOnly =
        !noteChanged && useTrackedRanges && trackedEditKeepsTables && shownMarkdown == nil
      let change: SourceChange?
      if !keepsTablesAndShiftsOnly, !noteChanged, let oldSource, let tableSource,
        shownMarkdown != nil || (!useTrackedRanges && !entries.isEmpty),
        !inlineSourceBytesMatch(oldSource, tableSource)
      {
        change = document?.inlineCharts.dataIndex.change(from: oldSource, to: tableSource)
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
        useTrackedRanges: useTrackedRanges, rawDisplayLocation: rawDisplayLocation,
        trustsTrackedRanges: keepsTablesAndShiftsOnly
      ) || (presentationChanged && !entries.isEmpty)
    }

    func focusedDictationStateChanged() {
      guard source != nil else { return }
      trackedPresentation = nil
      flushPendingDrafts()
      if commands?.isFocusedDictationActive == true {
        hiddenCharacters.removeAll()
        for entry in entries.values {
          entry.host?.isLaidOut = false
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
      useTrackedRanges: Bool = false, rawDisplayLocation: Int? = nil,
      trustsTrackedRanges: Bool = false
    ) -> Bool {
      guard commands?.isFocusedDictationActive != true else { return false }
      guard let document, let storage = document.textView.textStorage else { return false }
      let tracked = trackedPresentation
      trackedPresentation = nil
      directDisplaySource = nil
      trackedCharacterEdit = false
      let oldEntries = entries.values.map { ($0, $0.range) }
      let oldKeyed: [(entry: Entry, key: Int, range: NSRange)] = oldEntries.map { entry, range in
        let key: Int = useTrackedRanges
          ? entry.trackedRange?.location ?? entry.block.sourceRange.location
          : entry.block.sourceRange.location
        return (entry, key, range)
      }
      var previous: [Int: Entry] = [:]
      if reuse {
        if useTrackedRanges {
          for record in oldKeyed where record.entry.trackedRange != nil {
            if previous[record.key] == nil { previous[record.key] = record.entry }
          }
          for record in oldKeyed where record.entry.trackedRange == nil {
            if previous[record.key] == nil { previous[record.key] = record.entry }
          }
        } else {
          for record in oldKeyed where previous[record.key] == nil {
            previous[record.key] = record.entry
          }
        }
      }
      var next: [Int: Entry] = [:]
      var reused: Set<ObjectIdentifier> = []
      var invalidated: [NSRange] = []
      var rebased: Set<ObjectIdentifier> = []
      var cells = 0
      if let source, commands != nil {
        let sourceIsDisplay = inlineSourceBytesMatch(storage.string, source)
        if sourceIsDisplay { directDisplaySource = source }
        if sourceIsDisplay || trustsTrackedRanges
          || inlineSourceBytesMatch(InlineNoteImageProjection.expanded(storage).string, source)
        {
          let blocks = document.inlineCharts.dataIndex.blocks(in: source)
          struct Plan {
            let block: NoteMarkdownTable.Block
            let range: NSRange
            var previousStart: Int?
            let priority: Int
            let order: Int
          }
          var plans: [Plan] = []
          for (order, block) in blocks.enumerated() {
            guard let range = EditorNoteDataTarget.inlineDisplayRange(
              for: block, in: storage, source: source, sourceIsDisplay: sourceIsDisplay
            ) else { continue }
            let shifted = useTrackedRanges ? nil : change?.previousStart(of: block.sourceRange)
            var previousStart: Int?
            var priority = 2
            if useTrackedRanges {
              previousStart = range.location
              priority = 0
            } else if let shifted {
              previousStart = shifted
              priority = 0
            } else if change == nil {
              previousStart = block.sourceRange.location
              priority = 0
            } else if let change, block.sourceRange.location <= change.prefix,
              NSMaxRange(block.sourceRange) >= change.currentSuffix,
              let match = oldKeyed.first(where: {
                NSLocationInRange(change.prefix, $0.range) || NSMaxRange($0.range) == change.prefix
              })
            {
              previousStart = match.key
              priority = 1
            }
            plans.append(
              Plan(
                block: block, range: range, previousStart: previousStart, priority: priority,
                order: order
              )
            )
          }
          plans.sort { lhs, rhs in
            lhs.priority == rhs.priority ? lhs.order < rhs.order : lhs.priority < rhs.priority
          }
          if change != nil {
            let replaced = oldKeyed.filter { old in !plans.contains { $0.previousStart == old.key } }
            let pairs = plans.indices.filter { plans[$0].previousStart == nil }.flatMap { index in
              replaced.map { old in
                (index, old.key, Self.likeness(plans[index].block.table, old.entry.block.table))
              }
            }
            for (index, key, likeness) in pairs.sorted(by: { ($0.2, -$0.1) > ($1.2, -$1.1) })
            where likeness > 0 && plans[index].previousStart == nil
              && !plans.contains(where: { $0.previousStart == key })
            {
              plans[index].previousStart = key
            }
          }
          for plan in plans {
            if next.count == Self.maximumCards { break }
            let block = plan.block
            let range = plan.range
            let cellCount = block.table.headers.count * (block.table.rows.count + 1)
            guard cellCount <= Self.maximumCells - cells else { continue }
            cells += cellCount
            if rawDisplayLocation == range.location { shownMarkdown = block.sourceRange.location }
            if let previousStart = plan.previousStart, let entry = previous[previousStart],
              !reused.contains(ObjectIdentifier(entry))
            {
              if entry.range != range {
                let translatedByTracking = tracked.map {
                  $0.heights[range.location] == (entry.height > 0 ? entry.height : nil)
                    && $0.hidden.contains(range.location)
                    && entry.trackedRange == range
                } ?? false
                if translatedByTracking, entry.block.table == block.table,
                  entry.block.chart == block.chart, rawDisplayLocation == nil
                {
                  rebased.insert(ObjectIdentifier(entry))
                } else {
                  invalidated.append(range)
                }
              } else if let tracked,
                tracked.heights[range.location] != (entry.height > 0 ? entry.height : nil)
              {
                invalidated.append(range)
              }
              if entry.block.table != block.table
                || entry.block.chart != block.chart
                || (entry.block.chartRange == nil) != (block.chartRange == nil)
              {
                entry.rendered = nil
              }
              entry.block = block
              entry.session.noteTable = block.table
              entry.range = range
              entry.trackedRange = range
              reused.insert(ObjectIdentifier(entry))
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
          if tracked != nil, let tracked = entry.trackedRange, tracked != oldRange {
            invalidated.append(tracked)
          }
        } else if oldRange != entry.range, !rebased.contains(ObjectIdentifier(entry)) {
          invalidated.append(oldRange)
        }
      }
      guard !invalidated.isEmpty || !rebased.isEmpty else { return false }
      refreshHiddenCharacters()
      for range in invalidated { invalidate(range, glyphs: true) }
      return true
    }

    private static func likeness(_ table: NoteMarkdownTable, _ other: NoteMarkdownTable) -> Int {
      table.headers.filter { other.headers.contains($0) }.count
        + table.rows.filter { other.rows.contains($0) }.count
    }

    func prepare(width: CGFloat) {
      guard commands?.isFocusedDictationActive != true, width > 0, let document, let theme,
        let appearance else { return }
      let chrome = NotesSolidChrome(theme: theme, appearance: appearance)
      for entry in entries.values {
        let key = RenderKey(
          table: entry.block.table, chart: entry.block.chart, width: width,
          showsMarkdown: shownMarkdown == entry.block.sourceRange.location,
          isEnabled: isEnabled, canCreateChart: entry.block.chartRange == nil,
          theme: theme, appearance: appearance
        )
        guard entry.rendered != key else { continue }
        entry.width = width
        if let rendered = entry.rendered, key.table == entry.session.shownTable,
          rendered.matchesLayout(of: key),
          InlineNoteTableMetrics(
            table: key.table,
            availableWidth: InlineNoteTableLayoutMetrics.availableTableWidth(for: width)
          )
            == InlineNoteTableMetrics(
              table: rendered.table,
              availableWidth: InlineNoteTableLayoutMetrics.availableTableWidth(for: width)
            )
        {
          entry.rendered = key
          continue
        }
        entry.rendered = key
        let root = InlineNoteTableCard(
          table: entry.block.table, width: width, theme: theme, chrome: chrome,
          isEnabled: isEnabled, showsMarkdown: key.showsMarkdown,
          canCreateChart: entry.block.chartRange == nil, chart: entry.block.chart,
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
          onDeleteTable: { [weak self, weak entry] in
            guard let self, let entry, self.entries[entry.range.location] === entry,
              let commands = self.commands, let currentNote = self.currentNote, let note = currentNote(),
              note.id == self.noteID,
              let target = EditorNoteDataTarget(
                action: .edit, note: note, commands: commands, sourceBlock: entry.block)
            else { return false }
            return target.removeTable(note: note, commands: commands)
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
          onExitToNote: { [weak self, weak entry] in
            guard let self, let entry, self.entries[entry.range.location] === entry,
              let textView = self.document?.textView
            else { return }
            textView.window?.makeFirstResponder(textView)
          },
          onHeight: { [weak self, weak entry] height in
            DispatchQueue.main.async {
              guard let self, let entry, entry.width == width, entry.rendered?.showsMarkdown == false,
                self.entries[entry.range.location] === entry, self.setHeight(height, for: entry)
              else { return }
              self.relayout()
            }
          },
          onChromeVisible: { [weak entry] visible in
            entry?.host?.chromeVisible = visible
          },
          onTableFrame: { [weak entry] frame in
            entry?.host?.tableRect = frame
          },
          session: entry.session
        )
        if let host = entry.host {
          DispatchQueue.main.async { [weak host, weak entry] in
            guard let host, let entry, self.entries[entry.range.location] === entry,
              entry.rendered == key
            else { return }
            host.rootView = root
          }
        } else {
          let host = InlineNoteTableHostingView(rootView: root)
          host.setAccessibilityIdentifier("FleckInlineNoteTable")
          entry.host = host
          document.addSubview(host, positioned: .above, relativeTo: document.textView)
        }
        let layout = InlineNoteTableLayoutMetrics.self
        let estimate: CGFloat
        if key.showsMarkdown {
          estimate = layout.markdownChromeHeight
        } else {
          let availableWidth = layout.availableTableWidth(for: width)
          let metrics = entry.session.metrics.resolve(base: key.table, draft: nil, availableWidth: availableWidth)
          let footer = InlineNoteTableLayoutMetrics.Footer(
            tableWidth: metrics.tableWidth, availableWidth: availableWidth)
          estimate = layout.topReserve + layout.gridHeight(rows: key.table.rows.count) + footer.height
        }
        _ = setHeight(estimate, for: entry)
      }
    }

    func position() {
      guard commands?.isFocusedDictationActive != true, !entries.isEmpty, let textView = document?.textView,
        let manager = textView.layoutManager
      else { return }
      let origin = textView.textContainerOrigin
      let cullContext = textView.enclosingScrollView.flatMap(InlineHostCulling.Context.init)
      for entry in entries.values {
        guard let host = entry.host, entry.height > 0,
          entry.range.location < (textView.textStorage?.length ?? 0)
        else { entry.host?.isLaidOut = false; entry.host?.isHidden = true; continue }
        let glyph = manager.glyphIndexForCharacter(at: entry.range.location)
        guard glyph < manager.numberOfGlyphs else { host.isLaidOut = false; host.isHidden = true; continue }
        let fragment = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let markdown = shownMarkdown == entry.block.sourceRange.location
        let layout = InlineNoteTableLayoutMetrics.self
        let required = entry.height + (markdown ? layout.markdownSpacing : 0)
        guard fragment.height >= required else { host.isLaidOut = false; host.isHidden = true; continue }
        let overhang = markdown ? layout.markdownTopOverhang : 0
        let frame = NSRect(
          x: textView.frame.minX + origin.x - layout.leadingGutter,
          y: textView.frame.minY + origin.y + fragment.minY - overhang,
          width: entry.width,
          height: entry.height + overhang
        )
        if host.frame != frame { host.frame = frame }
        host.usesMarkdownChrome = markdown
        host.isLaidOut = true
        host.isHidden = !entry.session.hasDraft
          && (cullContext.map { InlineHostCulling.isCulled(host, frame: frame, context: $0) } ?? false)
      }
      watchViewport(in: textView.enclosingScrollView?.contentView)
    }

    private weak var observedClipView: NSClipView?
    private var voiceOverObservation: NSKeyValueObservation?

    private func watchViewport(in clipView: NSClipView?) {
      if voiceOverObservation == nil {
        voiceOverObservation = NSWorkspace.shared.observe(\.isVoiceOverEnabled, options: [.new]) {
          [weak self] _, change in
          guard change.newValue == true else { return }
          Task { @MainActor in self?.revealHostsForOutput() }
        }
      }
      guard observedClipView !== clipView, let clipView else { return }
      if let observedClipView {
        NotificationCenter.default.removeObserver(
          self, name: NSView.boundsDidChangeNotification, object: observedClipView)
      }
      observedClipView = clipView
      clipView.postsBoundsChangedNotifications = true
      NotificationCenter.default.addObserver(
        self, selector: #selector(viewportDidScroll(_:)),
        name: NSView.boundsDidChangeNotification, object: clipView
      )
    }

    @objc private func viewportDidScroll(_ notification: Notification) {
      InlineHostCulling.update(
        entries.values.filter { !$0.session.hasDraft }.compactMap(\.host),
        in: document?.enclosingScrollView
      )
    }

    func revealHostsForOutput() {
      InlineHostCulling.revealAll(entries.values.compactMap(\.host))
    }

    func hidesCharacter(at location: Int, in text: NSString) -> Bool {
      let characters = trackedPresentation?.hidden ?? hiddenCharacters
      guard characters.contains(location), location < text.length else { return false }
      switch text.character(at: location) {
      case 0xA, 0xD, 0x2028, 0x2029: return false
      default: return true
      }
    }

    func linePresentation(at location: Int) -> LinePresentation? {
      guard commands?.isFocusedDictationActive != true else { return nil }
      if let trackedPresentation {
        if let height = trackedPresentation.heights[location] { return .grid(height) }
        return trackedPresentation.hidden.contains(location) ? .hidden : nil
      }
      if let entry = entries[location], entry.height > 0 {
        return shownMarkdown == entry.block.sourceRange.location
          ? .markdown(entry.height + InlineNoteTableLayoutMetrics.markdownSpacing) : .grid(entry.height)
      }
      return hiddenCharacters.contains(location) ? .hidden : nil
    }

    func revealGrid(containing location: Int) -> Bool {
      guard hiddenCharacters.contains(location),
        let document, let scroll = document.enclosingScrollView,
        let entry = entries.values.first(where: { NSLocationInRange(location, $0.range) }),
        let host = entry.host, host.isLaidOut, !host.bounds.isEmpty,
        scroll.documentVisibleRect.height >= host.frame.height
      else { return false }
      _ = host.scrollToVisible(host.bounds)
      return true
    }

    func revealMarkdownForPartialEdit(_ range: NSRange) {
      guard range.location != NSNotFound, !hiddenCharacters.isEmpty else { return }
      let isAgentEdit = (document?.textView as? ListAwareTextView)?.isApplyingExternalContent == true
      let affected = entries.values.first {
        let start = $0.range.location
        let end = NSMaxRange($0.range)
        guard $0.block.sourceRange.location != shownMarkdown else { return false }
        if range.length == 0 { return range.location > start && range.location < end }
        return NSIntersectionRange($0.range, range).length > 0
          && !(range.location <= start && NSMaxRange(range) >= end)
      }
      if let affected, !(isAgentEdit && affected.isBeingEdited) {
        showMarkdown(affected.block.sourceRange.location)
      }
    }

    private func flushPendingDrafts() {
      let pending = entries.values.filter { $0.session.hasDraft }
      guard !pending.isEmpty else { return }
      DispatchQueue.main.async {
        for entry in pending { entry.session.flush?() }
      }
    }

    private func apply(_ table: NoteMarkdownTable, to entry: Entry) -> Bool {
      guard let textView = document?.textView, commands?.textView === textView else { return false }
      if let editor = textView as? ListAwareTextView, editor.isApplyingExternalContent {
        editor.performAfterExternalContent { [weak entry] in
          DispatchQueue.main.async {
            entry?.session.flushedTable = nil
            entry?.session.flush?()
          }
        }
        return true
      }
      return applyNow(table, to: entry)
    }

    private func applyNow(_ table: NoteMarkdownTable, to entry: Entry) -> Bool {
      guard entries[entry.range.location] === entry, let commands, let note = currentNote?(),
        note.id == noteID, let textView = document?.textView, commands.textView === textView,
        let target = EditorNoteDataTarget(
          action: .edit, note: note, commands: commands, sourceBlock: entry.block)
      else { return false }
      return target.applyTable(table, note: note, commands: commands)
    }

    private func showMarkdown(_ location: Int?) {
      trackedPresentation = nil
      let affected = entries.values.filter {
        $0.block.sourceRange.location == shownMarkdown || $0.block.sourceRange.location == location
      }
      shownMarkdown = location
      refreshHiddenCharacters()
      for entry in affected {
        entry.rendered = nil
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
