#if os(macOS)
  import AppKit
  import Combine
  import FleckCore
  import SwiftUI

  func workspaceSearchHighlightedAttributedString(
    _ text: String,
    query: String,
    accent: Color,
    underlineMatches: Bool = false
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

  private struct WorkspaceSearchHighlightedText: View, Equatable {
    let text: String
    let query: String
    let accent: Color
    let underlineMatches: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.query == rhs.query && lhs.accent == rhs.accent && lhs.underlineMatches == rhs.underlineMatches
        && WorkspaceSearchInput.sameText(lhs.text, rhs.text)
    }

    var body: some View {
      Text(workspaceSearchHighlightedAttributedString(
        text, query: query, accent: accent, underlineMatches: underlineMatches
      ))
    }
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
    @Published private(set) var presentationKind: WorkspaceSearchPresentationKind = .instant
    @Published private(set) var presentationID: UInt64 = 0
    @Published var query = ""
    @Published private(set) var results: [WorkspaceSearchResult] = []
    @Published private(set) var highlightedNoteID: UUID?

    private let searchOperation: SearchOperation?
    private var searchIndex: WorkspaceSearchIndex?
    private var scheduledInput: (query: String, notes: WorkspaceSearchInput)?
    private var searchTask: Task<Void, Never>?
    private var searchGeneration: UInt64 = 0
    @Published private var resultGeneration: UInt64?
    private(set) var resultsQuery: String?
    private weak var hostingWindow: NSWindow?
    private var attachedPresentationID: UInt64?
    private var focusOrigin: WorkspaceSearchFocusOrigin?
    private var focusRestoreTask: Task<Void, Never>?
    private var focusRestoreGeneration: UInt64 = 0
    private var focusRestoreAction: (@MainActor () -> Bool)?
    private var activationFocusRestore: (@MainActor () -> Bool)?
    private var hasActivatedCurrentPresentation = false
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
      isPresented && hasQuery && !resultsAreCurrent
    }

    var resultsAreCurrent: Bool {
      resultGeneration == searchGeneration && resultsQuery == query
    }

    func present(
      for noteID: UUID? = nil,
      presentation: WorkspaceSearchPresentationKind = .instant
    ) {
      guard !isPresented else { return }
      cancelFocusRestore()
      cancelSearch()
      searchIndex = searchOperation == nil ? WorkspaceSearchIndex() : nil
      searchGeneration &+= 1
      presentationID &+= 1
      focusOrigin = WorkspaceSearchFocusOrigin.capture(
        preferredWindow: hostingWindow,
        noteID: noteID
      )
      query = ""
      results = []
      highlightedNoteID = nil
      resultGeneration = nil
      resultsQuery = nil
      hasActivatedCurrentPresentation = false
      presentationKind = presentation
      isPresented = true
      attachedPresentationID = nil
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
      query = ""
      results = []
      highlightedNoteID = nil
      resultGeneration = nil
      resultsQuery = nil
      hasActivatedCurrentPresentation = false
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

      guard isPresented else { return }
      scheduledInput = (requestQuery, input)
      guard hasQuery else {
        resultsQuery = nil
        results = []
        highlightedNoteID = nil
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

      guard let highlightedNoteID,
        let currentIndex = results.firstIndex(where: { $0.noteID == highlightedNoteID })
      else {
        self.highlightedNoteID = direction == .up ? results.last?.noteID : results.first?.noteID
        return
      }

      let nextIndex: Int
      switch direction {
      case .up:
        nextIndex = max(0, currentIndex - 1)
      case .down:
        nextIndex = min(results.count - 1, currentIndex + 1)
      }
      self.highlightedNoteID = results[nextIndex].noteID
    }

    func highlight(_ noteID: UUID) {
      guard results.contains(where: { $0.noteID == noteID }) else { return }
      highlightedNoteID = noteID
    }

    func isHighlighted(_ noteID: UUID) -> Bool {
      highlightedNoteID == noteID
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
      let previousHighlight = highlightedNoteID
      resultsQuery = query
      resultGeneration = generation
      self.results = results
      if let previousHighlight,
        results.contains(where: { $0.noteID == previousHighlight })
      {
        highlightedNoteID = previousHighlight
      } else {
        highlightedNoteID = results.first?.noteID
      }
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
    @Environment(\.fleckThemeSnapshot) private var theme
    let solid: NotesSolidChrome
    let cornerRadius: CGFloat
    var idleOutline: Color?

    private static let surface = Color(nsColor: NSColor(hex: "#202123")!)
    private static let outline = Color(nsColor: NSColor(hex: "#3F4042")!)
    static let searchPrompt = Color(nsColor: NSColor(hex: "#97999F")!)
    static let searchSelection = Color(nsColor: NSColor(hex: "#3C3E42")!)
    static let linkSelection = Color(nsColor: NSColor(hex: "#383B3D")!)

    func body(content: Content) -> some View {
      let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
      return content
        .background(solid.isActive && solid.paint == nil ? Self.surface : theme.color(.card), in: shape)
        .overlay {
          Group {
            if let idleOutline {
              shape.strokeBorder(solid.increasedContrast ? theme.color(.border) : idleOutline)
            } else if solid.isActive {
              shape.strokeBorder(solid.increasedContrast ? solid.outline : solid.paint?.outline ?? Self.outline)
            } else {
              shape.strokeBorder(.quaternary)
            }
          }
          .accessibilityHidden(true)
          .allowsHitTesting(false)
        }
    }

    static func snippet(for result: WorkspaceSearchResult, in note: Note?) -> String {
      guard result.match.field == .title, let note else { return result.snippet }
      let prefix = note.body.drop(while: \.isWhitespace).prefix(121)
      let preview = prefix.prefix(120).split(whereSeparator: \.isWhitespace).joined(separator: " ")
      return prefix.count > 120 ? preview + "…" : preview
    }
  }

  struct WorkspaceSearchView: View {
    private struct SearchRequest: Equatable {
      let query: String
      let input: WorkspaceSearchInput
    }

    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var appearance
    @ObservedObject var controller: WorkspaceSearchController
    let notes: [Note]
    let accent: Color
    let presentationID: UInt64
    let reduceMotion: Bool
    let currentNoteIDs: () -> Set<UUID>
    let onActivate: (UUID) -> Void
    let onDismiss: () -> Void
    @FocusState private var isQueryFocused: Bool
    @State private var resultsHeight: CGFloat = 220

    var body: some View {
      let solid = NotesSolidChrome(theme: theme, appearance: appearance)
      let compact = solid.isActive
      let paint = solid.paint
      let detailInk = paint.map { _ in AnyShapeStyle(theme.color(.caption)) }
        ?? AnyShapeStyle(HierarchicalShapeStyle.secondary)
      let matchInk = paint.map { _ in
        Color(nsColor: FleckColorContrast.accessibleForeground(
          theme.nsColor(.accent), against: theme.nsColor(.card)
        ))
      } ?? accent
      ZStack(alignment: .topTrailing) {
        Color.clear
          .contentShape(Rectangle())
          .onTapGesture {
            onDismiss()
          }

        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            HStack(spacing: 8) {
              Image(systemName: "magnifyingglass")
                .font(compact ? .system(size: 12) : nil)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
              let prompt = compact ? Text("Search notes").foregroundColor(
                paint == nil ? NotesQueryPanelChrome.searchPrompt : theme.color(.caption)
              ) : nil
              TextField("Search notes", text: $controller.query, prompt: prompt)
                .font(compact ? .system(size: 14) : nil)
                .textFieldStyle(.plain)
                .frame(minHeight: 17)
                .focusEffectDisabled()
                .focused($isQueryFocused)
                .accessibilityLabel("Search notes")
                .accessibilityHint("Search note titles and bodies")
                .fleckEditableTextPointer()
                .onKeyPress(.upArrow) {
                  _ = controller.handleKey(
                    .upArrow,
                    currentNoteIDs: currentNoteIDs(),
                    activate: onActivate,
                    onDismiss: onDismiss
                  )
                  return .handled
                }
                .onKeyPress(.downArrow) {
                  _ = controller.handleKey(
                    .downArrow,
                    currentNoteIDs: currentNoteIDs(),
                    activate: onActivate,
                    onDismiss: onDismiss
                  )
                  return .handled
                }
                .onKeyPress(keys: [.return], phases: [.down, .repeat]) { press in
                  _ = controller.handleKey(
                    .return,
                    isInitialPress: press.phase == .down,
                    currentNoteIDs: currentNoteIDs(),
                    activate: onActivate,
                    onDismiss: onDismiss
                  )
                  return .handled
                }
                .onKeyPress(.escape) {
                  _ = controller.handleKey(
                    .escape,
                    currentNoteIDs: currentNoteIDs(),
                    activate: onActivate,
                    onDismiss: onDismiss
                  )
                  return .handled
                }
              if !controller.query.isEmpty {
                Button(action: clearQuery) {
                  Text("Clear")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 6)
                    .frame(minWidth: 38, minHeight: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(FleckQuietButtonStyle())
                .accessibilityLabel("Clear search")
                .help("Clear search")
                .modifier(WorkspaceSearchArrowPointer())
                .focusable(interactions: .edit)
                .onKeyPress(keys: [.space, .return], phases: .down) { press in
                  guard press.modifiers.isEmpty else { return .ignored }
                  clearQuery()
                  return .handled
                }
                .onKeyPress(.escape) {
                  onDismiss()
                  return .handled
                }
              }
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 26)
            .overlay {
              RoundedRectangle(cornerRadius: 6)
                .strokeBorder(theme.color(.border).opacity(solid.increasedContrast ? 1 : 0.55))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .fleckNeutralControlOutline(
              isFocused: compact && solid.increasedContrast && isQueryFocused,
              cornerRadius: 6
            )

            Button(action: onDismiss) {
              Image(systemName: "xmark")
                .font(.system(size: 10, weight: .medium))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(FleckQuietButtonStyle())
            .accessibilityLabel("Close search")
            .help("Close search")
            .modifier(WorkspaceSearchArrowPointer())
            .focusable(interactions: .edit)
            .onKeyPress(keys: [.space, .return], phases: .down) { press in
              guard press.modifiers.isEmpty else { return .ignored }
              onDismiss()
              return .handled
            }
            .onKeyPress(.escape) {
              onDismiss()
              return .handled
            }
          }

          Text(
            compact && controller.isUpdatingResults ? "Updating search results"
              : compact && (!controller.hasQuery || controller.results.isEmpty) ? "0 results"
              : controller.resultCountAccessibilityValue
          )
            .font(compact ? .system(size: 11) : .caption)
            .foregroundStyle(detailInk)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Search result count")
            .accessibilityValue(controller.resultCountAccessibilityValue)

          if !controller.hasQuery || controller.results.isEmpty {
            Text(controller.hasQuery ? "No matching notes" : "Type to search notes")
              .font(compact ? .system(size: 14) : .callout)
              .foregroundStyle(detailInk)
              .padding(.vertical, 8)
              .opacity(controller.isUpdatingResults ? 0 : 1)
              .accessibilityHidden(controller.isUpdatingResults)
          } else {
            let resultsAreCurrent = controller.resultsAreCurrent
            let resultQuery = controller.resultsQuery ?? ""
            let notesByID = compact ? Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) }) : [:]
            ScrollViewReader { scrollProxy in
              ScrollView(.vertical) {
                LazyVStack(spacing: 2) {
                  ForEach(controller.results) { result in
                    let isSelected = controller.isHighlighted(result.noteID)
                    let snippet = compact
                      ? NotesQueryPanelChrome.snippet(for: result, in: notesByID[result.noteID])
                      : result.snippet
                    Button {
                      _ = controller.activateResult(
                        result.noteID,
                        currentNoteIDs: currentNoteIDs(),
                        activate: onActivate,
                        onDismiss: onDismiss
                      )
                    } label: {
                      VStack(alignment: .leading, spacing: 2) {
                        WorkspaceSearchHighlightedText(
                          text: result.displayTitle,
                          query: resultQuery,
                          accent: isSelected ? theme.color(.selectionText) : matchInk,
                          underlineMatches: isSelected
                        )
                          .equatable()
                          .font(compact ? .system(size: 14, weight: .medium) : .body.weight(.semibold))
                          .foregroundStyle(
                            isSelected ? theme.color(.selectionText) : theme.color(.textPrimary)
                          )
                          .lineLimit(1)
                        WorkspaceSearchHighlightedText(
                          text: snippet,
                          query: resultQuery,
                          accent: compact || paint != nil ? theme.color(.caption)
                            : isSelected ? theme.color(.selectionText) : accent,
                          underlineMatches: isSelected
                        )
                          .equatable()
                          .font(compact ? .system(size: 11) : .caption)
                          .foregroundStyle(
                            isSelected && !compact && paint == nil
                              ? theme.color(.selectionText) : theme.color(.caption)
                          )
                          .lineLimit(2)
                      }
                      .frame(maxWidth: .infinity, alignment: .leading)
                      .padding(.horizontal, 8)
                      .padding(.vertical, compact ? 9 : 6)
                      .frame(minHeight: compact ? 50 : nil, alignment: .leading)
                      .background {
                        if isSelected {
                          RoundedRectangle(cornerRadius: 6).fill(
                            compact && paint == nil
                              ? NotesQueryPanelChrome.searchSelection : theme.color(.selectionFill)
                          )
                        }
                      }
                      .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable(resultsAreCurrent)
                    .id(result.noteID)
                    .accessibilityLabel(snippet.isEmpty ? result.displayTitle : "\(result.displayTitle), \(snippet)")
                    .accessibilityValue(isSelected ? "Selected" : "Not selected")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityHint(resultsAreCurrent ? "" : "Updating search results")
                    .disabled(!resultsAreCurrent)
                    .opacity(resultsAreCurrent || compact ? 1 : 0.65)
                    .onKeyPress(.upArrow) {
                      controller.moveHighlight(.up)
                      return .handled
                    }
                    .onKeyPress(.downArrow) {
                      controller.moveHighlight(.down)
                      return .handled
                    }
                    .onKeyPress(.escape) {
                      onDismiss()
                      return .handled
                    }
                  }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                  if compact && height > 0 { resultsHeight = height }
                }
              }
              .frame(maxHeight: compact && controller.results.count <= 3 ? min(220, resultsHeight) : 220)
              .onChange(of: controller.highlightedNoteID) { _, noteID in
                guard let noteID else { return }
                scrollProxy.scrollTo(noteID, anchor: .center)
              }
            }
          }
        }
        .padding(12)
        .frame(maxWidth: 360, alignment: .leading)
        .modifier(NotesQueryPanelChrome(
          solid: solid, cornerRadius: 10, idleOutline: paint?.searchOutline
        ))
        .shadow(color: .black.opacity(0.14), radius: 8, y: 4)
        .padding(.horizontal, 10)
        .padding(.top, 8)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
      .background(
        WorkspaceSearchAttachmentReader(
          controller: controller,
          presentationID: presentationID
        )
        .frame(width: 0, height: 0)
      )
      .onMoveCommand { direction in
        switch direction {
        case .up:
          controller.moveHighlight(.up)
        case .down:
          controller.moveHighlight(.down)
        default:
          break
        }
      }
      .onExitCommand {
        onDismiss()
      }
      .task(id: presentationID) {
        await Task.yield()
        guard !Task.isCancelled, controller.isPresented, controller.presentationID == presentationID else { return }
        isQueryFocused = true
      }
      .onChange(
        of: SearchRequest(query: controller.query, input: WorkspaceSearchInput(notes)),
        initial: true
      ) { old, new in
        controller.refresh(in: new.input.notes, recordsUsage: old.query != new.query)
      }
      .onDisappear {
        controller.dismiss(ifPresentationID: presentationID)
      }
    }

    private func clearQuery() {
      controller.query = ""
      isQueryFocused = true
    }
  }

  private struct WorkspaceSearchArrowPointer: ViewModifier {
    func body(content: Content) -> some View {
      if #available(macOS 15.0, *) {
        content.pointerStyle(.default)
      } else {
        content.background { WorkspaceSearchArrowCursor() }
      }
    }
  }

  private struct WorkspaceSearchArrowCursor: NSViewRepresentable {
    func makeNSView(context: Context) -> CursorView { CursorView() }
    func updateNSView(_ view: CursorView, context: Context) {}

    final class CursorView: NSView {
      override func hitTest(_ point: NSPoint) -> NSView? { nil }

      override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: .arrow)
      }
    }
  }
#endif
