#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  @MainActor
  final class InlineNoteChartLayout: NSObject {
    @MainActor
    private final class Entry {
      struct Content: Equatable {
        var prepared: NoteChartPanel.Prepared
        var spec: NoteTableChartSpec?
        var width: CGFloat
      }

      var block: NoteMarkdownTable.Block
      var marker: NSRange
      let viewport = InlineNoteChartViewport()
      var width: CGFloat = 0
      var height: CGFloat = 0
      var host: InlineNoteChartHostingView?
      var hiddenMarker: NSRange?
      var markerText: String
      var prepared: NoteChartPanel.Prepared
      var content: Content?

      var anchor: Int { marker.location }

      init(block: NoteMarkdownTable.Block, marker: NSRange, markerText: String) {
        self.block = block
        self.marker = marker
        self.markerText = markerText
        prepared = NoteChartPanel.Prepared(table: block.table, spec: block.chart)
        hiddenMarker = marker
      }
    }

    private typealias SourceChange = InlineNoteDataIndex.SourceChange

    let dataIndex = InlineNoteDataIndex()
    private weak var document: NativeEditorDocumentView?
    private weak var commands: EditorCommands?
    private var currentNote: (() -> Note?)?
    private var source: String?
    private var theme: FleckThemeSnapshot?
    private var appearance: FleckChromeAppearance?
    private var isEnabled = true
    private var reduceMotion = false
    private var entries: [Int: Entry] = [:]
    private var hiddenCharacters = IndexSet()
    private var directDisplaySource: String?
    private var pendingPlots: [Entry] = []
    private weak var observedClipView: NSClipView?
    private var voiceOverObservation: NSKeyValueObservation?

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

    var hasHiddenCharacters: Bool { !hiddenCharacters.isEmpty }

    var materializedPlotCount: Int {
      entries.values.lazy.filter { $0.viewport.isMaterialized }.count
    }

    var visiblePlotsAreMaterialized: Bool {
      guard let visible = document?.enclosingScrollView?.documentVisibleRect else { return true }
      return entries.values.allSatisfy { entry in
        guard let host = entry.host, !host.isHidden, visible.intersects(host.frame) else { return true }
        return entry.viewport.isMaterialized
      }
    }

    func revealHostsForOutput() {
      InlineHostCulling.revealAll(entries.values.compactMap(\.host))
    }

    func materializePlotsForOutput() {
      revealHostsForOutput()
      materializeAllPlots()
      for entry in entries.values {
        entry.host?.layoutSubtreeIfNeeded()
      }
    }

    var hiddenMarkerRanges: [NSRange] {
      entries.values.compactMap(\.hiddenMarker)
    }

    var hiddenChartBoundaries: [(marker: NSRange, separator: NSRange, allowsDirectAttachment: Bool)] {
      var liveText: NSString?
      return entries.values.compactMap { entry in
        guard let marker = entry.hiddenMarker, let sourceMarker = entry.block.chartRange else { return nil }
        let start: Int
        if marker == entry.marker {
          let length = sourceMarker.location - NSMaxRange(entry.block.sourceRange)
          start = marker.location - length
        } else {
          if liveText == nil, let text = document?.textView.string { liveText = text as NSString }
          guard let liveText, marker.location > 0, marker.location <= liveText.length else { return nil }
          start = Self.liveTableEnd(before: marker.location, in: liveText)
        }
        guard start >= 0, start < marker.location else { return nil }
        return (marker, NSRange(location: start, length: marker.location - start), entry.block.chart != nil)
      }
    }

    private static func liveTableEnd(before marker: Int, in text: NSString) -> Int {
      var lineStart = 0
      var contentEnd = 0
      text.getLineStart(&lineStart, end: nil, contentsEnd: &contentEnd,
        for: NSRange(location: marker - 1, length: 0))
      let content = NSRange(location: lineStart, length: contentEnd - lineStart)
      let nonWhitespace = text.rangeOfCharacter(from: .whitespaces.inverted, options: [], range: content)
      if lineStart > 0, nonWhitespace.location == NSNotFound {
        text.getLineStart(nil, end: nil, contentsEnd: &contentEnd,
          for: NSRange(location: lineStart - 1, length: 0))
      }
      return contentEnd
    }

    func hidesCharacter(at location: Int) -> Bool {
      hiddenCharacters.contains(location)
    }

    func hiddenMarker(touching location: Int) -> NSRange? {
      for entry in entries.values {
        guard let marker = entry.hiddenMarker,
          location >= marker.location, location <= NSMaxRange(marker)
        else { continue }
        return marker
      }
      return nil
    }

    func hiddenMarkerLineEnding(endingAt location: Int) -> String? {
      entries.values.first {
        $0.hiddenMarker.map(NSMaxRange) == location
      }?.block.lineEnding
    }

    @objc private func trackStorageEdit(_ notification: Notification) {
      guard !entries.isEmpty, let textView = document?.textView,
        let storage = notification.object as? NSTextStorage,
        storage.editedMask.contains(.editedCharacters), storage.editedRange.location != NSNotFound
      else { return }
      let edited = storage.editedRange
      let delta = storage.changeInLength
      let previousLength = edited.length - delta
      let directSource = directDisplaySource
      directDisplaySource = nil
      let canTranslate = textView.trackedInlineChartHeights == nil && directSource != nil
        && commands?.isFocusedDictationActive != true
        && entries.values.contains { $0.anchor > edited.location }
        && entries.values.allSatisfy { $0.hiddenMarker == $0.marker }
        && InlineNoteDataIndex.isPlainWordCharacterShift(in: storage, from: directSource)
      for entry in entries.values {
        guard let marker = entry.hiddenMarker else { continue }
        if previousLength < 0 {
          entry.hiddenMarker = nil
        } else if edited.location + previousLength <= marker.location {
          entry.hiddenMarker = NSRange(location: marker.location + delta, length: marker.length)
        } else if edited.location < NSMaxRange(marker) {
          let unchanged = delta == 0 && NSMaxRange(marker) <= storage.length
            && (storage.string as NSString).substring(with: marker) == entry.markerText
          if !unchanged { entry.hiddenMarker = nil }
        }
      }
      refreshHiddenCharacters()
      textView.trackedInlineChartHeights = nil
      if canTranslate && entries.values.allSatisfy({ $0.hiddenMarker != nil }) {
        var heights: [Int: CGFloat] = [:]
        for entry in entries.values where entry.height > 0 {
          if let anchor = entry.hiddenMarker?.location { heights[anchor] = entry.height + 8 }
        }
        textView.trackedInlineChartHeights = heights
      }
    }

    private func refreshHiddenCharacters() {
      hiddenCharacters = IndexSet()
      for entry in entries.values {
        guard let marker = entry.hiddenMarker, marker.length > 0 else { continue }
        hiddenCharacters.insert(integersIn: marker.location..<NSMaxRange(marker))
      }
    }

    func update(
      source: String, theme: FleckThemeSnapshot, appearance: FleckChromeAppearance,
      isVisible: Bool, isEnabled: Bool, reduceMotion: Bool, remap: Bool,
      commands: EditorCommands, currentNote: @escaping () -> Note?
    ) -> Bool {
      self.commands = commands
      self.currentNote = currentNote
      let presentationChanged =
        self.theme != theme || self.appearance != appearance || self.isEnabled != isEnabled
        || self.reduceMotion != reduceMotion
      self.theme = theme
      self.appearance = appearance
      self.isEnabled = isEnabled
      self.reduceMotion = reduceMotion
      if presentationChanged {
        for entry in entries.values { entry.width = 0 }
      }
      let chartSource = isVisible && inlineSourceContains(source, "fleck-table-chart") ? source : nil
      if chartSource == nil && self.source == nil { return false }
      if !remap, let chartSource, let source = self.source, inlineSourceBytesMatch(source, chartSource),
        entries.values.allSatisfy({ $0.hiddenMarker == $0.marker && $0.host != nil })
      {
        return presentationChanged && !entries.isEmpty
      }
      let previousSource = self.source
      let change: SourceChange?
      if let previousSource, let chartSource,
        !inlineSourceBytesMatch(previousSource, chartSource)
      {
        change = dataIndex.change(from: previousSource, to: chartSource)
      } else {
        change = nil
      }
      self.source = chartSource
      return reconcileEntries(change: change) || (presentationChanged && !entries.isEmpty)
    }

    func focusedDictationStateChanged() {
      guard source != nil, let textView = document?.textView else { return }
      textView.trackedInlineChartHeights = nil
      if commands?.isFocusedDictationActive == true {
        for entry in entries.values {
          entry.host?.removeFromSuperview()
          entry.host = nil
          entry.width = 0
          entry.height = 0
          textView.inlineChartHeights.removeValue(forKey: entry.anchor)
          invalidate(at: entry.hiddenMarker?.location ?? entry.anchor)
        }
      } else {
        _ = reconcileEntries(change: nil)
      }
      (document?.enclosingScrollView as? NativeEditorScrollView)?.relayoutDocument()
    }

    private func reconcileEntries(change: SourceChange?) -> Bool {
      guard let textView = document?.textView, let storage = textView.textStorage else { return false }
      if source != nil, commands?.isFocusedDictationActive == true { return false }
      let oldEntries = Array(entries.values)
      let trackedHeights = textView.trackedInlineChartHeights
      textView.trackedInlineChartHeights = nil
      directDisplaySource = nil
      var next: [Int: Entry] = [:]
      var shifted = false
      if let chartSource = source, commands != nil {
        let displayString = storage.string
        let sourceIsDisplay = inlineSourceBytesMatch(displayString, chartSource)
        if sourceIsDisplay { directDisplaySource = chartSource }
        let raw = chartSource as NSString
        let display = displayString as NSString
        let matchesSource = sourceIsDisplay
          || inlineSourceBytesMatch(InlineNoteImageProjection.expanded(storage).string, chartSource)
        let blocks = matchesSource ? dataIndex.blocks(in: chartSource) : []
        for block in blocks {
          guard let sourceMarker = block.chartRange else { continue }
          let marker = sourceIsDisplay ? sourceMarker
            : InlineNoteImageProjection.displayRange(forSourceRange: sourceMarker, in: storage)
          guard marker.location != NSNotFound, NSMaxRange(marker) <= display.length,
            marker.length == sourceMarker.length,
            display.lineRange(for: NSRange(location: marker.location, length: 0)).location == marker.location,
            display.substring(with: marker).utf8.elementsEqual(raw.substring(with: sourceMarker).utf8)
          else { continue }
          let markerText = display.substring(with: marker)
          if let entry = reuseEntry(for: block, marker: marker, oldEntries: oldEntries, change: change) {
            let previousAnchor = entry.anchor
            let trackedHeightMatches = trackedHeights.map {
              $0[marker.location] == (entry.height > 0 ? entry.height + 8 : nil)
            } ?? false
            if previousAnchor != marker.location {
              let rebuiltPresentation = entry.hiddenMarker == marker
                && entry.markerText == markerText
                && entry.block.table == block.table && entry.block.chart == block.chart
              if trackedHeights == nil || !trackedHeightMatches || !rebuiltPresentation {
                invalidate(at: previousAnchor)
                invalidate(at: marker.location)
              }
              shifted = true
            } else if (trackedHeights != nil && !trackedHeightMatches) || entry.hiddenMarker != marker {
              invalidate(at: marker.location)
            }
            if entry.block.table != block.table || entry.block.chart != block.chart {
              entry.prepared = NoteChartPanel.Prepared(table: block.table, spec: block.chart)
            }
            entry.block = block
            entry.marker = marker
            entry.hiddenMarker = marker
            entry.markerText = markerText
            next[marker.location] = entry
          } else {
            next[marker.location] = Entry(block: block, marker: marker, markerText: markerText)
          }
        }
      }
      let removed = oldEntries.filter { next[$0.anchor] !== $0 }
      let added = next.values.filter { entry in !oldEntries.contains { $0 === entry } }
      entries = next
      refreshHiddenCharacters()
      for entry in removed {
        entry.host?.removeFromSuperview()
        let location = entry.hiddenMarker?.location ?? entry.anchor
        if trackedHeights != nil, location != entry.anchor { invalidate(at: entry.anchor) }
        invalidate(at: location)
      }
      if trackedHeights != nil || shifted || !removed.isEmpty {
        var heights: [Int: CGFloat] = [:]
        for entry in entries.values where entry.height > 0 { heights[entry.anchor] = entry.height + 8 }
        textView.inlineChartHeights = heights
      }
      return !added.isEmpty || !removed.isEmpty || shifted || entries.values.contains { $0.host == nil }
    }

    private func reuseEntry(
      for block: NoteMarkdownTable.Block, marker: NSRange, oldEntries: [Entry], change: SourceChange?
    ) -> Entry? {
      if let exact = oldEntries.first(where: {
        ($0.hiddenMarker?.location ?? $0.marker.location) == marker.location
      }) { return exact }
      if let change, let previous = change.previousStart(of: marker) {
        return oldEntries.first {
          ($0.hiddenMarker?.location ?? $0.marker.location) == previous
        }
      }
      return nil
    }

    func prepare(width: CGFloat) {
      guard commands?.isFocusedDictationActive != true, width > 0, let document, let theme, let appearance
      else { return }
      let chrome = NotesSolidChrome(theme: theme, appearance: appearance)
      let requiresAllPlots = NSWorkspace.shared.isVoiceOverEnabled || NSPrintOperation.current != nil
      for entry in entries.values {
        if requiresAllPlots { entry.viewport.materialize() }
        let content = Entry.Content(prepared: entry.prepared, spec: entry.block.chart, width: width)
        let isNew = entry.host == nil
        let widthChanged = entry.width != width
        guard isNew || widthChanged || entry.content != content else { continue }
        entry.width = width
        entry.content = content
        let table = entry.block.table
        let root = InlineNoteChartCard(
          table: table, prepared: entry.prepared, spec: entry.block.chart, width: width,
          theme: theme, chrome: chrome, isEnabled: isEnabled, reduceMotion: reduceMotion,
          viewport: entry.viewport,
          currentTable: { [weak entry] in entry?.block.table ?? table },
          onEdit: { [weak self, weak entry] action in
            guard let self, let entry, self.entries[entry.anchor] === entry,
              let commands = self.commands, let currentNote = self.currentNote,
              let note = currentNote(),
              let target = EditorNoteDataTarget(
                action: action, note: note, commands: commands, sourceBlock: entry.block
              )
            else { return nil }
            return InlineNoteChartCard.Edit(
              action: action, target: target, currentNote: currentNote, commands: commands
            )
          },
          onHeight: { [weak self, weak entry] height in
            DispatchQueue.main.async {
              guard let self, let entry, entry.width == width,
                self.entries[entry.anchor] === entry,
                self.setHeight(height, for: entry)
              else { return }
              (self.document?.enclosingScrollView as? NativeEditorScrollView)?.relayoutDocument()
            }
          }
        )
        if let host = entry.host {
          host.rootView = root
        } else {
          let host = InlineNoteChartHostingView(rootView: root)
          host.onPrint = { [weak self] in self?.materializeAllPlots() }
          host.setAccessibilityIdentifier("FleckInlineNoteChart")
          entry.host = host
          document.addSubview(host, positioned: .above, relativeTo: document.textView)
        }
        if isNew || widthChanged || entry.height <= 0, let host = entry.host {
          let height = host.fittingSize.height
          _ = setHeight(height > 0 ? height : 180, for: entry)
        }
      }
    }

    func position() {
      guard !entries.isEmpty, let textView = document?.textView,
        let manager = textView.layoutManager
      else { return }
      let origin = textView.textContainerOrigin
      let cullContext = textView.enclosingScrollView.flatMap(InlineHostCulling.Context.init)
      pendingPlots = []
      for entry in entries.values {
        guard let host = entry.host, entry.height > 0,
          entry.anchor < (textView.textStorage?.length ?? 0)
        else { entry.host?.isLaidOut = false; entry.host?.isHidden = true; continue }
        let glyph = manager.glyphIndexForCharacter(at: entry.anchor)
        guard glyph < manager.numberOfGlyphs else { host.isLaidOut = false; host.isHidden = true; continue }
        let fragment = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        guard fragment.height >= entry.height + 8 else { host.isLaidOut = false; host.isHidden = true; continue }
        let frame = NSRect(
          x: textView.frame.minX + origin.x,
          y: textView.frame.minY + origin.y + fragment.minY + 4,
          width: entry.width, height: entry.height
        )
        if host.frame != frame { host.frame = frame }
        host.isLaidOut = true
        host.isHidden = cullContext.map { InlineHostCulling.isCulled(host, frame: frame, context: $0) } ?? false
        if !entry.viewport.isMaterialized { pendingPlots.append(entry) }
      }
      watchViewport(in: textView.enclosingScrollView?.contentView)
      materializeNearbyPlots()
    }

    private func watchViewport(in clipView: NSClipView?) {
      guard observedClipView !== clipView else { return }
      if let observedClipView {
        NotificationCenter.default.removeObserver(
          self, name: NSView.boundsDidChangeNotification, object: observedClipView
        )
      }
      observedClipView = clipView
      guard let clipView else { return }
      clipView.postsBoundsChangedNotifications = true
      NotificationCenter.default.addObserver(
        self, selector: #selector(viewportDidScroll(_:)),
        name: NSView.boundsDidChangeNotification, object: clipView
      )
      if voiceOverObservation == nil {
        voiceOverObservation = NSWorkspace.shared.observe(\.isVoiceOverEnabled, options: [.new]) {
          [weak self] _, change in
          guard change.newValue == true else { return }
          Task { @MainActor in
            guard let self else { return }
            self.revealHostsForOutput()
            self.document?.inlineTables.revealHostsForOutput()
            self.materializeAllPlots()
          }
        }
      }
    }

    @objc private func viewportDidScroll(_ notification: Notification) {
      InlineHostCulling.update(entries.values.compactMap(\.host), in: document?.enclosingScrollView)
      materializeNearbyPlots()
    }

    private func materializeNearbyPlots() {
      guard !pendingPlots.isEmpty else { return }
      guard let scrollView = document?.enclosingScrollView,
        !NSWorkspace.shared.isVoiceOverEnabled, NSPrintOperation.current == nil
      else {
        materializeAllPlots()
        return
      }
      let visible = scrollView.documentVisibleRect
      guard !visible.isEmpty else { return }
      let approaching = Self.prefetchFrame(for: visible)
      var eligible: [InlineNoteChartHostingView] = []
      pendingPlots.removeAll { entry in
        guard let host = entry.host, entries[entry.anchor] === entry else { return true }
        if entry.viewport.isMaterialized { return true }
        guard approaching.intersects(host.frame) else { return false }
        eligible.append(host)
        return true
      }
      for host in eligible { host.materializePlot() }
    }

    static func prefetchFrame(for visible: NSRect) -> NSRect {
      visible.insetBy(dx: 0, dy: -visible.height * 1.5)
    }

    private func materializeAllPlots() {
      pendingPlots.removeAll()
      for entry in entries.values {
        entry.host?.materializePlot()
      }
    }

    @discardableResult
    private func setHeight(_ height: CGFloat, for entry: Entry) -> Bool {
      guard height.isFinite, height > 0, let textView = document?.textView else { return false }
      let rounded = ceil(height)
      guard rounded != entry.height else { return false }
      entry.height = rounded
      textView.inlineChartHeights[entry.anchor] = rounded + 8
      invalidate(at: entry.anchor)
      return true
    }

    private func invalidate(at location: Int) {
      guard let textView = document?.textView, let storage = textView.textStorage, storage.length > 0
      else { return }
      let start = min(location, storage.length - 1)
      let paragraph = (storage.string as NSString).paragraphRange(for: NSRange(location: start, length: 0))
      textView.layoutManager?.invalidateGlyphs(
        forCharacterRange: paragraph, changeInLength: 0, actualCharacterRange: nil)
      textView.layoutManager?.invalidateLayout(forCharacterRange: paragraph, actualCharacterRange: nil)
    }
  }

  @MainActor
  private final class InlineNoteChartHostingView: NSHostingView<InlineNoteChartCard>, InlineCullableHost {
    var onPrint: (() -> Void)?
    var isLaidOut = false

    func materializePlot() {
      guard rootView.viewport.materialize() else { return }
      needsLayout = true
    }

    override func accessibilityChildren() -> [Any]? {
      if !rootView.viewport.isMaterialized {
        materializePlot()
        layoutSubtreeIfNeeded()
      }
      return super.accessibilityChildren()
    }

    override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? {
      if !rootView.viewport.isMaterialized {
        materializePlot()
        layoutSubtreeIfNeeded()
      }
      return super.accessibilityChildrenInNavigationOrder()
    }

    override func becomeFirstResponder() -> Bool {
      materializePlot()
      return super.becomeFirstResponder()
    }

    override func viewWillDraw() {
      if NSPrintOperation.current != nil {
        onPrint?()
        layoutSubtreeIfNeeded()
      }
      super.viewWillDraw()
    }
  }

  @MainActor
  private struct InlineNoteChartCard: View {
    struct Edit {
      let action: EditorNoteDataTarget.Action
      let target: EditorNoteDataTarget
      let currentNote: () -> Note?
      let commands: EditorCommands
    }

    let table: NoteMarkdownTable
    let prepared: NoteChartPanel.Prepared
    let spec: NoteTableChartSpec?
    let width: CGFloat
    let theme: FleckThemeSnapshot
    let chrome: NotesSolidChrome
    let isEnabled: Bool
    let reduceMotion: Bool
    let viewport: InlineNoteChartViewport
    let currentTable: () -> NoteMarkdownTable
    let onEdit: (EditorNoteDataTarget.Action) -> Edit?
    let onHeight: (CGFloat) -> Void
    @State private var edit: Edit?

    var body: some View {
      NoteChartPanel(
        table: table, spec: spec, width: width, chrome: chrome,
        onEditTable: { edit = onEdit(.edit) },
        onEditChart: { edit = onEdit(.chart) },
        onRemoveChart: {
          guard let request = onEdit(.chart) else { return false }
          return request.target.removeChart(note: request.currentNote(), commands: request.commands)
        },
        onApplyChart: { chart in
          guard let request = onEdit(.chart) else { return false }
          return request.target.applyChart(chart, note: request.currentNote(), commands: request.commands)
        },
        isInline: true, prepared: prepared, currentTable: currentTable
      )
      .fixedSize(horizontal: false, vertical: true)
      .disabled(!isEnabled)
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.colorScheme, theme.colorScheme)
      .environment(\.inlineNoteChartViewport, viewport)
      .environment(\.fleckMotionPreference, reduceMotion)
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
      .notesAnchoredPanel(
        isPresented: Binding(get: { edit != nil }, set: { if !$0 { edit = nil } }),
        chrome: chrome, theme: theme, nativeEdge: .bottom
      ) {
        if let edit {
          if edit.action == .edit, let guidance = edit.target.tableEditGuidance {
            Text(guidance)
              .frame(width: 270, alignment: .leading)
              .padding(12)
          } else {
            NoteDataPanel(
              mode: edit.action == .edit ? .edit(table) : .configure(
                table, spec, repairing: EditorNoteDataTarget.chartNeedsRepair(spec, in: table)
              ),
              width: max(300, min(680, width)),
              onTable: {
                edit.target.applyTable(
                  $0, note: edit.currentNote(), commands: edit.commands, preservesColumnPositions: true
                )
              },
              onChart: { chart in
                guard edit.target.applyChart(chart, note: edit.currentNote(), commands: edit.commands)
                else { return false }
                self.edit = nil
                return true
              },
              onEditTable: {}, onEditChart: {}, onRemoveChart: { false },
              onClose: { self.edit = nil }
            )
          }
        }
      }
    }
  }
#endif
