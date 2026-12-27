#if os(macOS)
  import AppKit
  import Combine
  import FleckCore
  import SwiftUI

  func workspaceSearchHighlightedAttributedString(
    _ text: String,
    query: String,
    accent: Color,
    underlineMatches: Bool = false,
    matchFont: Font? = nil
  ) -> AttributedString {
    let ranges = workspaceSearchHighlightRanges(in: text, query: query)
    guard !ranges.isEmpty else { return AttributedString(text) }

    var highlighted = AttributedString()
    var cursor = text.startIndex
    for nsRange in ranges {
      guard let range = Range(nsRange, in: text) else { continue }
      if cursor < range.lowerBound {
        highlighted.append(AttributedString(String(text[cursor..<range.lowerBound])))
      }
      var match = AttributedString(String(text[range]))
      match.foregroundColor = accent
      if let matchFont {
        match.font = matchFont
      }
      if underlineMatches {
        match.underlineStyle = .single
      }
      highlighted.append(match)
      cursor = range.upperBound
    }
    if cursor < text.endIndex {
      highlighted.append(AttributedString(String(text[cursor...])))
    }
    return highlighted
  }

  private func workspaceSearchHighlightRanges(
    in text: String,
    query: String
  ) -> [NSRange] {
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty, !text.isEmpty else { return [] }

    let source = text as NSString
    var searchRange = NSRange(location: 0, length: source.length)
    var ranges: [NSRange] = []
    while searchRange.length > 0 {
      let match = source.range(
        of: query,
        options: [.caseInsensitive, .diacriticInsensitive],
        range: searchRange,
        locale: Locale(identifier: "en_US_POSIX")
      )
      guard match.location != NSNotFound,
        match.length > 0
      else {
        break
      }
      let range = source.rangeOfComposedCharacterSequences(for: match)
      ranges.append(range)
      let nextLocation = match.location + match.length
      guard nextLocation < source.length else { break }
      searchRange = NSRange(
        location: nextLocation,
        length: source.length - nextLocation
      )
    }
    var coalesced: [NSRange] = []
    for range in ranges {
      guard let last = coalesced.last else {
        coalesced.append(range)
        continue
      }
      if range.location <= NSMaxRange(last) {
        coalesced[coalesced.count - 1] = NSUnionRange(last, range)
      } else {
        coalesced.append(range)
      }
    }
    return coalesced
  }

  enum WorkspaceSearchActivation: Equatable {
    case pointer
    case keyboard
  }

  enum WorkspaceSearchPresentationKind: Equatable {
    case inline
    case crossfade
    case instant

    static func resolve(
      activation: WorkspaceSearchActivation,
      reduceMotion: Bool
    ) -> Self {
      switch activation {
      case .pointer:
        return reduceMotion ? .crossfade : .inline
      case .keyboard:
        return .instant
      }
    }

    var interactionSource: AppInteractionSource {
      switch self {
      case .inline, .crossfade:
        return .pointer
      case .instant:
        return .keyboard
      }
    }

    var usesAnimatedDismissal: Bool {
      self != .instant
    }
  }

  @MainActor
  final class WorkspaceSearchController: ObservableObject {
    typealias SearchOperation = @MainActor (
      String,
      [Note],
      Int
    ) async -> [WorkspaceSearchResult]

    enum HighlightDirection {
      case up
      case down
    }

    @Published private(set) var isPresented = false
    @Published private(set) var kind = NotesPanelKind.search
    @Published private(set) var category = NotesPanelCategory.allID
    @Published var expandedRowID: String?
    @Published private(set) var presentationKind: WorkspaceSearchPresentationKind = .instant
    @Published private(set) var presentationID: UInt64 = 0
    @Published var query = ""
    @Published private(set) var results: [WorkspaceSearchResult] = []
    @Published private(set) var highlightedRowID: String?

    var highlightedNoteID: UUID? {
      kind == .search ? highlightedRowID.flatMap(UUID.init(uuidString:)) : nil
    }

    private let searchOperation: SearchOperation?
    private var searchIndex: WorkspaceSearchIndex?
    private var scheduledInput: (query: String, notes: WorkspaceSearchInput)?
    private var searchTask: Task<Void, Never>?
    private var searchGeneration: UInt64 = 0
    private var didMoveSearchHighlight = false
    @Published private var resultGeneration: UInt64?
    private(set) var resultsQuery: String?
    private(set) var resultSnippets: [UUID: String] = [:]
    private weak var hostingWindow: NSWindow?
    private var attachedPresentationID: UInt64?
    private var focusOrigin: WorkspaceSearchFocusOrigin?
    private var focusRestoreTask: Task<Void, Never>?
    private var focusRestoreGeneration: UInt64 = 0
    private var focusRestoreAction: (@MainActor () -> Bool)?
    private var activationFocusRestore: (@MainActor () -> Bool)?
    private(set) var hasActivatedCurrentPresentation = false
    private let usageAnalytics: UsageAnalytics?
    private var searchReport: SearchReport?
    private var retryBurst = UsageAnalytics.RetryBurst()

    private struct SearchReport {
      let measurement: UsageAnalytics.Measurement
      let endedAt: SuspendingClock.Instant
      let hasResults: Bool
      var recorded = false
    }

    func setActivationFocusRestore(_ restore: (@MainActor () -> Bool)?) {
      activationFocusRestore = restore
    }

    init(
      searchOperation: SearchOperation? = nil,
      usageAnalytics: UsageAnalytics? = nil
    ) {
      self.searchOperation = searchOperation
      self.usageAnalytics = usageAnalytics
    }

    var resultCountAccessibilityValue: String {
      let countDescription: String
      switch hasQuery ? results.count : 0 {
      case 0: countDescription = "No results"
      case 1: countDescription = "1 result"
      default: countDescription = "\(results.count) results"
      }
      guard isUpdatingResults else { return countDescription }
      guard !results.isEmpty else { return "Updating search results" }
      return "Updating search results; \(countDescription)"
    }

    var hasQuery: Bool {
      !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isUpdatingResults: Bool {
      isPresented && kind == .search && hasQuery && !resultsAreCurrent
    }

    var resultsAreCurrent: Bool {
      resultGeneration == searchGeneration && resultsQuery == query
    }

    func present(
      for noteID: UUID? = nil,
      presentation: WorkspaceSearchPresentationKind = .instant,
      kind: NotesPanelKind = .search
    ) {
      guard !isPresented || kind != self.kind else { return }
      cancelSearch()
      if !isPresented {
        cancelFocusRestore()
        focusOrigin = WorkspaceSearchFocusOrigin.capture(
          preferredWindow: hostingWindow,
          noteID: noteID
        )
      }
      self.kind = kind
      searchIndex = kind == .search && searchOperation == nil ? WorkspaceSearchIndex() : nil
      searchGeneration &+= 1
      presentationID &+= 1
      resetPanelState()
      presentationKind = presentation
      isPresented = true
      attachedPresentationID = nil
    }

    private func resetPanelState() {
      query = ""
      results = []
      category = NotesPanelCategory.allID
      highlightedRowID = nil
      didMoveSearchHighlight = false
      expandedRowID = nil
      resultGeneration = nil
      resultsQuery = nil
      hasActivatedCurrentPresentation = false
    }

    func dismiss(ifPresentationID presentationID: UInt64) {
      guard self.presentationID == presentationID else { return }
      dismiss()
    }

    func dismiss() {
      guard isPresented || focusOrigin != nil else { return }
      cancelFocusRestore()
      cancelSearch()
      searchIndex = nil
      searchGeneration &+= 1
      focusRestoreGeneration &+= 1
      let restoreGeneration = focusRestoreGeneration
      isPresented = false
      resetPanelState()
      let activationRestore = activationFocusRestore
      activationFocusRestore = nil
      let origin = focusOrigin
      focusOrigin = nil
      let dismissedPresentationID = presentationID
      let restoresActivationFocus = activationRestore != nil || origin?.activatedAnotherNote == true
      let waitsForTitleFocus = !restoresActivationFocus && origin?.restoresTitleField == true
      let waitsForFocusReadiness = restoresActivationFocus || waitsForTitleFocus
      if let activationRestore {
        focusRestoreAction = activationRestore
      } else if let origin {
        if !waitsForFocusReadiness { origin.restore() }
        focusRestoreAction = { origin.restore() }
      }
      guard focusRestoreAction != nil else { return }
      focusRestoreTask = Task { @MainActor [weak self] in
        let deadline = ContinuousClock.now + .seconds(2)
        let attachmentDeadline = ContinuousClock.now + .milliseconds(750)
        var attempts = 0
        var attemptedRestore = false
        var restoredFocus = false
        while true {
          if waitsForFocusReadiness {
            if attempts > 0 {
              let now = ContinuousClock.now
              guard now < deadline else { break }
              do {
                try await Task.sleep(for: min(.milliseconds(16), now.duration(to: deadline)))
              } catch {
                return
              }
            } else {
              await Task.yield()
            }
          } else {
            guard !Task.isCancelled else { return }
            guard attempts < 12 else { break }
            await Task.yield()
          }
          guard !Task.isCancelled,
            let self,
            self.focusRestoreGeneration == restoreGeneration
          else {
            return
          }
          attempts += 1
          if waitsForFocusReadiness,
            self.attachedPresentationID == dismissedPresentationID,
            ContinuousClock.now < attachmentDeadline
          {
            continue
          }
          if restoredFocus || (waitsForTitleFocus && attemptedRestore) {
            let window = waitsForTitleFocus ? origin?.window : self.hostingWindow
            guard let window else { continue }
            if let responder = window.firstResponder, !(responder is NSWindow) { continue }
          }
          attemptedRestore = true
          if self.focusRestoreAction?() == true {
            guard restoresActivationFocus else {
              self.focusRestoreAction = nil
              self.focusRestoreTask = nil
              return
            }
            restoredFocus = true
          }
        }
        guard let self, self.focusRestoreGeneration == restoreGeneration else { return }
        self.focusRestoreAction = nil
        self.focusRestoreTask = nil
      }
    }

    func setHostingWindow(_ window: NSWindow?) {
      hostingWindow = window
    }

    func setSearchAttachment(_ attached: Bool, presentationID: UInt64) {
      guard presentationID == self.presentationID else { return }
      attachedPresentationID = attached ? presentationID : nil
    }

    func setQuery(_ query: String, in notes: [Note]) {
      self.query = query
      refresh(in: notes, recordsUsage: true)
    }

    func refresh(in notes: [Note], recordsUsage: Bool = false) {
      let input = WorkspaceSearchInput(notes)
      if let scheduledInput, scheduledInput.query == query, scheduledInput.notes == input {
        return
      }
      cancelSearch()
      searchGeneration &+= 1
      let generation = searchGeneration
      let presentationID = presentationID
      resultGeneration = nil
      let requestQuery = query

      guard isPresented, kind == .search else { return }
      scheduledInput = (requestQuery, input)
      guard hasQuery else {
        resultsQuery = nil
        results = []
        highlightedRowID = nil
        didMoveSearchHighlight = false
        if let searchIndex {
          searchTask = Task {
            _ = await searchIndex.search(query: "", in: notes)
          }
        }
        return
      }

      let operation = searchOperation
      let index = searchIndex
      searchTask = Task { @MainActor [weak self] in
        let measurement = recordsUsage
          ? (self?.usageAnalytics ?? UsageAnalytics.shared).beginMeasurement() : nil
        let results: [WorkspaceSearchResult]
        if let operation {
          results = await operation(requestQuery, notes, 50)
        } else if let index {
          results = await index.search(query: requestQuery, in: notes)
        } else {
          return
        }
        let endedAt = SuspendingClock.now
        guard let self,
          !Task.isCancelled,
          self.isPresented,
          self.presentationID == presentationID,
          self.searchGeneration == generation,
          self.query == requestQuery
        else {
          return
        }
        self.retryBurst = .init()
        self.searchReport = measurement.map {
          SearchReport(measurement: $0, endedAt: endedAt, hasResults: !results.isEmpty)
        }
        let found = Set(results.prefix(50).map(\.noteID))
        let notesByID = Dictionary(
          uniqueKeysWithValues: notes.lazy.filter { found.contains($0.id) }.map { ($0.id, $0) }
        )
        self.resultSnippets = Dictionary(uniqueKeysWithValues: results.prefix(50).map {
          ($0.noteID, NotesQueryPanelChrome.snippet(for: $0, in: notesByID[$0.noteID]))
        })
        self.apply(results, generation: generation, query: requestQuery)
        guard measurement != nil else { return }
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        guard self.isPresented, self.presentationID == presentationID,
          self.searchGeneration == generation, self.query == requestQuery
        else { return }
        self.recordSearchResult()
      }
    }

    private func recordSearchResult(opened: Bool = false) {
      guard var report = searchReport else { return }
      let analytics = usageAnalytics ?? UsageAnalytics.shared
      if !report.recorded {
        report.recorded = true
        searchReport = report
        analytics.complete(
          report.measurement, feature: .noteSearched, metric: .searchLatency,
          endedAt: report.endedAt
        )
        if !report.hasResults {
          analytics.record(.searchNoResults, during: report.measurement)
        }
      }
      if opened {
        analytics.record(.searchResultOpened, during: report.measurement)
      }
    }

    func moveHighlight(_ direction: HighlightDirection) {
      guard resultsAreCurrent, !results.isEmpty else { return }
      let rows = results.map(\.noteID.uuidString)
      guard let highlightedRowID, rows.contains(highlightedRowID) else {
        if let target = direction == .up ? rows.last : rows.first { highlight(row: target) }
        return
      }
      moveHighlight(direction, in: rows)
    }

    func moveHighlight(_ direction: HighlightDirection, in rows: [String]) {
      guard !isUpdatingResults,
        let current = selection(in: rows),
        let index = rows.firstIndex(of: current)
      else { return }
      let target = rows[direction == .up ? max(0, index - 1) : min(rows.count - 1, index + 1)]
      if target != current { highlight(row: target) }
    }

    func selection(in rows: [String]) -> String? {
      highlightedRowID.flatMap { rows.contains($0) ? $0 : nil } ?? rows.first
    }

    func highlight(_ noteID: UUID) {
      guard results.contains(where: { $0.noteID == noteID }) else { return }
      highlightedRowID = noteID.uuidString
    }

    func highlight(row id: String) {
      if kind == .search {
        guard !isUpdatingResults else { return }
        didMoveSearchHighlight = true
      }
      guard highlightedRowID != id else { return }
      highlightedRowID = id
    }

    func reconcileSearchHighlight(in rows: [String]) {
      guard kind == .search, resultsAreCurrent, didMoveSearchHighlight,
        let highlightedRowID, !rows.contains(highlightedRowID)
      else { return }
      didMoveSearchHighlight = false
      self.highlightedRowID = rows.first
    }

    func isHighlighted(_ noteID: UUID) -> Bool {
      highlightedNoteID == noteID
    }

    func selectCategory(_ id: String) {
      guard category != id else { return }
      category = id
      highlightedRowID = nil
      didMoveSearchHighlight = false
      expandedRowID = nil
    }

    func moveCategory(by offset: Int, in ids: [String]) {
      guard !ids.isEmpty else { return }
      let index = ids.firstIndex(of: category) ?? 0
      selectCategory(ids[min(ids.count - 1, max(0, index + offset))])
    }

    @discardableResult
    func activateRow(
      restoringFocus: Bool = true,
      onDismiss: (() -> Void)? = nil,
      run: () -> UUID?
    ) -> Bool {
      guard isPresented, !hasActivatedCurrentPresentation, !isUpdatingResults else { return false }
      hasActivatedCurrentPresentation = true
      if !restoringFocus {
        focusOrigin = nil
        activationFocusRestore = nil
      }
      if let noteID = run() {
        focusOrigin?.markActivated(noteID)
      }
      if let onDismiss {
        onDismiss()
      } else {
        dismiss()
      }
      return true
    }

    @discardableResult
    func activateResult(
      _ noteID: UUID,
      currentNoteIDs: Set<UUID>,
      activate: (UUID) -> Void,
      onDismiss: (() -> Void)? = nil
    ) -> Bool {
      guard resultsAreCurrent,
        currentNoteIDs.contains(noteID),
        results.contains(where: { $0.noteID == noteID })
      else {
        return false
      }
      highlight(noteID)
      return activateHighlighted(
        currentNoteIDs: currentNoteIDs,
        activate: activate,
        onDismiss: onDismiss
      )
    }

    @discardableResult
    func activateHighlighted(
      currentNoteIDs: Set<UUID>,
      activate: (UUID) -> Void,
      onDismiss: (() -> Void)? = nil
    ) -> Bool {
      guard isPresented,
        !hasActivatedCurrentPresentation,
        resultsAreCurrent,
        let noteID = highlightedNoteID,
        currentNoteIDs.contains(noteID),
        results.contains(where: { $0.noteID == noteID })
      else {
        return false
      }

      hasActivatedCurrentPresentation = true
      recordSearchResult(opened: true)
      focusOrigin?.markActivated(noteID)
      activate(noteID)
      if let onDismiss {
        onDismiss()
      } else {
        dismiss()
      }
      return true
    }

    @discardableResult
    func handleKey(
      _ key: KeyEquivalent,
      isInitialPress: Bool = true,
      currentNoteIDs: Set<UUID> = [],
      activate: (UUID) -> Void = { _ in },
      onDismiss: (() -> Void)? = nil
    ) -> Bool {
      switch key {
      case .upArrow:
        moveHighlight(.up)
        return true
      case .downArrow:
        moveHighlight(.down)
        return true
      case .return:
        if isInitialPress && isUpdatingResults {
          let analytics = usageAnalytics ?? UsageAnalytics.shared
          analytics.recordUnacknowledgedSearchAction(burst: &retryBurst)
        }
        _ = activateHighlighted(
          currentNoteIDs: currentNoteIDs,
          activate: activate,
          onDismiss: onDismiss
        )
        return true
      case .escape:
        if let onDismiss {
          onDismiss()
        } else {
          dismiss()
        }
        return true
      default:
        return false
      }
    }

    private func apply(_ results: [WorkspaceSearchResult], generation: UInt64, query: String) {
      let results = Array(results.prefix(50))
      resultsQuery = query
      resultGeneration = generation
      self.results = results
      if didMoveSearchHighlight,
        highlightedNoteID.map({ id in results.contains { $0.noteID == id } }) ?? (highlightedRowID != nil)
      {
        return
      }
      didMoveSearchHighlight = false
      highlightedRowID = results.first?.noteID.uuidString
    }

    private func cancelSearch() {
      searchTask?.cancel()
      searchTask = nil
      scheduledInput = nil
      searchReport = nil
      retryBurst = .init()
    }

    private func cancelFocusRestore() {
      focusRestoreGeneration &+= 1
      focusRestoreTask?.cancel()
      focusRestoreTask = nil
      focusRestoreAction = nil
    }

    deinit {
      searchTask?.cancel()
      focusRestoreTask?.cancel()
    }
  }

  @MainActor
  private final class WorkspaceSearchFocusOrigin {
    private enum Surface: Equatable {
      case editor
      case title
      case unknown
    }

    weak var window: NSWindow?
    weak var responder: NSResponder?
    weak var fieldEditorOwner: NSView?
    let fieldEditorSelection: NSRange?
    let originalFieldEditorText: String?
    private let surface: Surface
    let noteID: UUID?
    private var activatedNoteID: UUID?

    private init(
      window: NSWindow,
      responder: NSResponder,
      fieldEditorOwner: NSView? = nil,
      fieldEditorSelection: NSRange? = nil,
      originalFieldEditorText: String? = nil,
      surface: Surface = .unknown,
      noteID: UUID? = nil
    ) {
      self.window = window
      self.responder = responder
      self.fieldEditorOwner = fieldEditorOwner
      self.fieldEditorSelection = fieldEditorSelection
      self.originalFieldEditorText = originalFieldEditorText
      self.surface = surface
      self.noteID = noteID
    }

    static func capture(
      preferredWindow: NSWindow?,
      noteID: UUID?
    ) -> WorkspaceSearchFocusOrigin? {
      guard let window = preferredWindow ?? NSApp?.keyWindow ?? NSApp?.mainWindow,
        let responder = window.firstResponder
      else {
        return nil
      }
      if responder is ListAwareTextView {
        return WorkspaceSearchFocusOrigin(
          window: window,
          responder: responder,
          surface: .editor,
          noteID: noteID
        )
      }
      guard let fieldEditor = responder as? NSTextView else {
        return WorkspaceSearchFocusOrigin(
          window: window,
          responder: responder,
          surface: .unknown,
          noteID: noteID
        )
      }
      let fieldEditorOwner = (fieldEditor.delegate as? NSView)
        ?? fieldEditorOwner(for: fieldEditor, in: window.contentView)
      let surface: Surface =
        (fieldEditorOwner as? NSTextField)?.frame.width ?? 0 > 200
          ? .title
          : .unknown
      return WorkspaceSearchFocusOrigin(
        window: window,
        responder: responder,
        fieldEditorOwner: fieldEditorOwner,
        fieldEditorSelection: fieldEditor.selectedRange(),
        originalFieldEditorText: (fieldEditorOwner as? NSTextField)?.stringValue,
        surface: surface,
        noteID: noteID
      )
    }

    func markActivated(_ noteID: UUID) {
      activatedNoteID = noteID
    }

    var activatedAnotherNote: Bool {
      guard let noteID, let activatedNoteID else { return false }
      return noteID != activatedNoteID
    }

    var restoresTitleField: Bool {
      surface == .title
    }

    @discardableResult
    func restore() -> Bool {
      guard let window else { return false }
      let titleChanged = if surface == .title,
        let fieldEditorOwner = fieldEditorOwner as? NSTextField,
        let originalFieldEditorText
      {
        fieldEditorOwner.stringValue != originalFieldEditorText
      } else {
        false
      }
      if activatedAnotherNote || titleChanged {
        return restoreSemanticSurface(in: window)
      }
      if let fieldEditorOwner,
        fieldEditorOwner.window === window
      {
        if window.makeFirstResponder(fieldEditorOwner) {
          if let control = fieldEditorOwner as? NSControl {
            guard let fieldEditor = control.currentEditor() as? NSTextView,
              window.firstResponder === fieldEditor
            else {
              return restoreSemanticSurface(in: window)
            }
            if let fieldEditorSelection {
              fieldEditor.setSelectedRange(fieldEditorSelection)
            }
            return true
          }
          if window.firstResponder === fieldEditorOwner { return true }
        }
      }
      if surface == .title {
        return restoreSemanticSurface(in: window)
      }
      if let responder {
        if let view = responder as? NSView, view.window !== window {
          return restoreSemanticSurface(in: window)
        }
        if window.makeFirstResponder(responder), window.firstResponder === responder {
          return true
        }
      }
      return restoreSemanticSurface(in: window)
    }

    private func restoreSemanticSurface(in window: NSWindow) -> Bool {
      let responder: NSResponder?
      switch surface {
      case .editor:
        responder = descendant(in: window.contentView) { view in
          guard let editor = view as? ListAwareTextView,
            editor !== self.responder
          else { return nil }
          return editor
        }
      case .title:
        responder = descendant(in: window.contentView) { view in
          guard let field = view as? NSTextField,
            field.placeholderString == "Note title"
          else {
            return nil
          }
          return field
        }
      case .unknown:
        responder = nil
      }
      guard let responder else { return false }
      guard window.makeFirstResponder(responder) else { return false }
      if let control = responder as? NSControl {
        return control.currentEditor().map { window.firstResponder === $0 } ?? false
      }
      return window.firstResponder === responder
    }

    private func descendant<T: NSView>(
      in view: NSView?,
      matching: (NSView) -> T?
    ) -> T? {
      guard let view else { return nil }
      if let match = matching(view) { return match }
      for subview in view.subviews {
        if let match = descendant(in: subview, matching: matching) {
          return match
        }
      }
      return nil
    }

    private static func fieldEditorOwner(
      for fieldEditor: NSTextView,
      in view: NSView?
    ) -> NSView? {
      guard let view else { return nil }
      if let control = view as? NSControl,
        view.window?.fieldEditor(false, for: control) === fieldEditor
      {
        return control
      }
      for subview in view.subviews {
        if let owner = fieldEditorOwner(for: fieldEditor, in: subview) {
          return owner
        }
      }
      return nil
    }
  }

  @MainActor
  final class WorkspaceSearchWindowObserver: NSView {
    let onWindowChange: (NSWindow?) -> Void

    init(onWindowChange: @escaping (NSWindow?) -> Void) {
      self.onWindowChange = onWindowChange
      super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      onWindowChange(window)
    }
  }

  struct WorkspaceSearchWindowReader: NSViewRepresentable {
    let controller: WorkspaceSearchController

    func makeNSView(context: Context) -> WorkspaceSearchWindowObserver {
      WorkspaceSearchWindowObserver { window in
        controller.setHostingWindow(window)
      }
    }

    func updateNSView(_ nsView: WorkspaceSearchWindowObserver, context: Context) {
      controller.setHostingWindow(nsView.window)
    }
  }

  struct WorkspaceSearchAttachmentReader: NSViewRepresentable {
    let controller: WorkspaceSearchController
    let presentationID: UInt64

    func makeNSView(context: Context) -> WorkspaceSearchWindowObserver {
      WorkspaceSearchWindowObserver { window in
        controller.setSearchAttachment(window != nil, presentationID: presentationID)
      }
    }

    func updateNSView(_ nsView: WorkspaceSearchWindowObserver, context: Context) {
      controller.setSearchAttachment(nsView.window != nil, presentationID: presentationID)
    }
  }

  struct NotesQueryPanelChrome: ViewModifier {
    let palette: NotesPanelPalette

    func body(content: Content) -> some View {
      let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
      return content
        .background { shape.fill(palette.surface).shadow(color: palette.shadow, radius: 18, y: 8) }
        .overlay {
          shape.strokeBorder(palette.outline)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
    }

    nonisolated static func snippet(for result: WorkspaceSearchResult, in note: Note?) -> String {
      guard let note else { return result.snippet }
      return NotePreview.text(
        of: note.body, title: result.displayTitle,
        around: result.match.field == .body ? result.match.location : nil
      )
    }
  }

  enum WorkspaceSearchCommand: Equatable {
    case newNote(title: String?)
    case newFolder
    case openSettings
    case openFolder(UUID)
  }

  enum WorkspaceSearchPanelModel {
    static let categories = [
      NotesPanelCategory.all,
      NotesPanelCategory(id: "notes", title: "Notes"),
      NotesPanelCategory(id: "folders", title: "Folders"),
      NotesPanelCategory(id: "actions", title: "Actions"),
    ]

    private static let newNoteID = "action:new-note"
    private static let newTitledNoteID = "action:new-titled-note"
    private static let newFolderID = "action:new-folder"
    private static let settingsID = "action:open-settings"
    private static let folderPrefix = "folder:"

    static func content(
      query: String,
      category: String,
      notes: [Note],
      results: [WorkspaceSearchResult],
      snippets: [UUID: String] = [:],
      isUpdating: Bool,
      highlight: String? = nil,
      folders: [Folder],
      shortcuts: [Shortcut]
    ) -> NotesPanelContent {
      let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
      let folderNames = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0.name) })
      var content = NotesPanelContent(
        icon: .search,
        title: "Search",
        field: .init(
          placeholder: "Search notes, folders, actions…",
          label: "Search notes",
          hint: "Search note titles and bodies"
        ),
        closeLabel: "Close search",
        categories: categories
      )
      content.isUpdating = isUpdating
      content.highlight = highlight ?? term
      let includes = { (id: String) in category == NotesPanelCategory.allID || category == id }

      let newNoteKey = shortcuts.first { $0.action == .newNote && $0.isEnabled }
        .map { ShortcutEventNormalizer.displayLabel(for: $0) }
      let actions = [
        actionRow(newNoteID, icon: .plus, title: "New note", key: newNoteKey),
        actionRow(newFolderID, icon: .folder, title: "New folder"),
        actionRow(settingsID, icon: .sliders, title: "Open Settings", key: "⌘,"),
      ]

      guard !term.isEmpty else {
        if includes("notes") {
          var recent: [Note] = []
          for note in notes where recent.count < 3 || note.modifiedAt > recent[2].modifiedAt {
            recent.insert(
              note, at: recent.firstIndex { $0.modifiedAt < note.modifiedAt } ?? recent.endIndex
            )
            if recent.count > 3 { recent.removeLast() }
          }
          content.sections.append(.init(title: "Recent", rows: recent.map { note in
            let folder = note.folderID.flatMap { folderNames[$0] }
            return NotesPanelRow(
              id: note.id.uuidString,
              title: note.displayTitle,
              trailing: folder.map { .text($0) } ?? .none,
              accessibilityLabel: [note.displayTitle, folder].compactMap { $0 }.joined(separator: ", ")
            )
          }))
        }
        if category == "folders" {
          content.sections.append(.init(title: "Folders", rows: folders.map(folderRow)))
        }
        if includes("actions") {
          content.sections.append(.init(title: "Actions", rows: actions))
        }
        content.sections.removeAll { $0.rows.isEmpty }
        return content
      }

      let notesByID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
      var noteRows: [NotesPanelRow] = []
      if includes("notes") {
        noteRows = results.map { result in
          let note = notesByID[result.noteID]
          let snippet = snippets[result.noteID] ?? NotesQueryPanelChrome.snippet(for: result, in: note)
          let folder = note?.folderID.flatMap { folderNames[$0] }
          return NotesPanelRow(
            id: result.noteID.uuidString,
            layout: .result,
            title: result.displayTitle,
            snippet: snippet,
            trailing: folder.map { .text($0) } ?? .none,
            accessibilityLabel: snippet.isEmpty ? result.displayTitle : "\(result.displayTitle), \(snippet)"
          )
        }
      }
      let folderRows = includes("folders")
        ? folders.filter { $0.name.localizedStandardContains(term) }.map(folderRow) : []
      var actionRows = includes("actions")
        ? actions.filter { $0.title.localizedStandardContains(term) } : []

      let foundNothing = noteRows.isEmpty && folderRows.isEmpty && actionRows.isEmpty
      if foundNothing, !isUpdating {
        content.noResults = category == "folders"
          ? .init(title: "No folders match “\(term)”")
          : .init(
            title: "No notes match “\(term)”",
            detail: "Search looks at titles, folders and note text."
          )
      }
      if category != "folders" {
        var createRow = actionRow(newTitledNoteID, icon: .plus, title: "New note called “\(term)”")
        createRow.highlightsTitle = false
        actionRows.append(createRow)
      }
      if !noteRows.isEmpty { content.sections.append(.init(title: "Notes", rows: noteRows)) }
      if !folderRows.isEmpty { content.sections.append(.init(title: "Folders", rows: folderRows)) }
      if !actionRows.isEmpty {
        content.sections.append(.init(title: content.noResults == nil ? "Actions" : nil, rows: actionRows))
      }
      if !noteRows.isEmpty {
        content.footerLeading = noteRows.count == 1 ? "1 note" : "\(noteRows.count) notes"
      }
      return content
    }

    static func hints(
      for content: NotesPanelContent, query: String, selectedID: String?
    ) -> [NotesPanelHint] {
      var hints: [NotesPanelHint] = []
      if query.isEmpty { hints.append(.category) }
      if content.rowIDs.count > 1 { hints.append(.move) }
      if let selectedID {
        hints.append(.activate(
          selectedID == newTitledNoteID || selectedID == newNoteID && !query.isEmpty ? "Create" : "Open"
        ))
      }
      return hints
    }

    static func command(for rowID: String, query: String) -> WorkspaceSearchCommand? {
      switch rowID {
      case newNoteID: return .newNote(title: nil)
      case newTitledNoteID: return .newNote(title: query.trimmingCharacters(in: .whitespacesAndNewlines))
      case newFolderID: return .newFolder
      case settingsID: return .openSettings
      default:
        guard rowID.hasPrefix(folderPrefix) else { return nil }
        return UUID(uuidString: String(rowID.dropFirst(folderPrefix.count))).map { .openFolder($0) }
      }
    }

    private static func actionRow(
      _ id: String, icon: NotesPanelIcon, title: String, key: String? = nil
    ) -> NotesPanelRow {
      NotesPanelRow(
        id: id, icon: icon, title: title, trailing: key.map { .key($0) } ?? .none,
        accessibilityLabel: title
      )
    }

    private static func folderRow(_ folder: Folder) -> NotesPanelRow {
      NotesPanelRow(
        id: folderPrefix + folder.id.uuidString, icon: .folder, title: folder.name,
        accessibilityLabel: "\(folder.name), folder"
      )
    }
  }

  struct WorkspaceSearchView: View {
    private struct SearchRequest: Equatable {
      let query: String
      let input: WorkspaceSearchInput
    }

    @ObservedObject var controller: WorkspaceSearchController
    let notes: [Note]
    var folders: [Folder] = []
    var shortcuts = Shortcut.defaults
    let presentationID: UInt64
    let currentNoteIDs: () -> Set<UUID>
    let onActivate: (UUID) -> Void
    var onCommand: (WorkspaceSearchCommand) -> UUID? = { _ in nil }
    let onDismiss: () -> Void

    var body: some View {
      var content = WorkspaceSearchPanelModel.content(
        query: controller.query,
        category: controller.category,
        notes: notes,
        results: controller.hasQuery ? controller.results : [],
        snippets: controller.resultSnippets,
        isUpdating: controller.isUpdatingResults,
        highlight: controller.isUpdatingResults && !controller.results.isEmpty
          ? controller.resultsQuery : nil,
        folders: folders,
        shortcuts: shortcuts
      )
      let rowIDs = content.rowIDs
      let selectedID = controller.selection(in: rowIDs)
      content.hints = WorkspaceSearchPanelModel.hints(
        for: content, query: controller.query, selectedID: selectedID
      )
      content.footerAccessibility = ("Search result count", controller.resultCountAccessibilityValue)
      return NotesSearchPanel(
        controller: controller,
        content: content,
        presentationID: presentationID,
        onKey: { key in
          guard case .activate(let isInitialPress) = key else { return false }
          if controller.isUpdatingResults {
            _ = controller.handleKey(.return, isInitialPress: isInitialPress)
          } else if isInitialPress, let selectedID {
            activate(selectedID)
          }
          return true
        },
        onActivate: activate,
        onDismiss: onDismiss
      )
      .onChange(
        of: SearchRequest(query: controller.query, input: WorkspaceSearchInput(notes)),
        initial: true
      ) { old, new in
        controller.refresh(in: new.input.notes, recordsUsage: old.query != new.query)
      }
      .onChange(of: rowIDs) { _, rows in
        controller.reconcileSearchHighlight(in: rows)
      }
      .onChange(of: controller.resultsAreCurrent) { _, current in
        if current { controller.reconcileSearchHighlight(in: rowIDs) }
      }
    }

    private func activate(_ rowID: String) {
      if let command = WorkspaceSearchPanelModel.command(for: rowID, query: controller.query) {
        let restoringFocus: Bool
        switch command {
        case .newFolder, .openSettings: restoringFocus = false
        case .newNote, .openFolder: restoringFocus = true
        }
        controller.activateRow(restoringFocus: restoringFocus, onDismiss: onDismiss) {
          onCommand(command)
        }
      } else if let noteID = UUID(uuidString: rowID) {
        if controller.hasQuery {
          controller.activateResult(
            noteID,
            currentNoteIDs: currentNoteIDs(),
            activate: onActivate,
            onDismiss: onDismiss
          )
        } else if currentNoteIDs().contains(noteID) {
          controller.activateRow(onDismiss: onDismiss) {
            onActivate(noteID)
            return noteID
          }
        }
      }
    }
  }
#endif
