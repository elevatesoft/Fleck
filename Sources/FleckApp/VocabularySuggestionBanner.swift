#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  /// What the banner under one notes panel shows. The monitor owns what to suggest.
  @MainActor
  final class VocabularySuggestionModel: ObservableObject {
    enum Phase: Equatable {
      case hidden
      case asking(VocabularyEditSuggestion)
      case added(VocabularyEditSuggestion, VocabularyEditLearner.Acceptance)
      case removed(VocabularyEditSuggestion)
    }

    @Published private(set) var phase = Phase.hidden
    /// This suggestion's number and how many there are.
    @Published private(set) var position = (index: 1, total: 1)
    /// Hover or focus keeps Added on screen.
    var isHeld = false

    private let addedDuration: Duration
    private let removedDuration: Duration
    private var noteID: UUID?
    private var answered = 0
    private var isWorking = false
    private var expiry: Task<Void, Never>?

    init(addedDuration: Duration = .seconds(6), removedDuration: Duration = .seconds(3)) {
      self.addedDuration = addedDuration
      self.removedDuration = removedDuration
    }

    func refresh(
      monitor: VocabularyLearningMonitor, noteID: UUID?, revision: UInt64, blocked: Bool,
      caretOnWord: (VocabularyEditSuggestion) -> Bool
    ) {
      if noteID != self.noteID {
        reset()
        self.noteID = noteID
      }
      guard let noteID else { return }
      let open = monitor.suggestions(noteID: noteID, revision: revision)
        .filter { !monitor.wasPresented($0) }
      switch phase {
      case .asking(let shown):
        // Typing elsewhere leaves it up until the next comparison says otherwise.
        guard monitor.isCurrent(noteID: noteID, revision: revision),
          let checked = monitor.checked[noteID],
          checked.revision != revision
            || checked.suggestions.contains(where: { Self.samePair($0, shown) })
        else {
          phase = .hidden
          return
        }
        if checked.revision == revision { setPosition(remaining: open.count + 1) }
      case .hidden:
        guard !blocked, !isWorking, let next = open.first else {
          if open.isEmpty { answered = 0 }
          return
        }
        guard !caretOnWord(next) else { return }
        monitor.markPresented(next)
        setPosition(remaining: open.count)
        phase = .asking(next)
      case .added, .removed:
        break
      }
    }

    /// The panel closed or the note changed. What was shown is not asked again.
    func reset() {
      expiry?.cancel()
      expiry = nil
      answered = 0
      isHeld = false
      if phase != .hidden { phase = .hidden }
    }

    func accept(monitor: VocabularyLearningMonitor) async throws {
      guard case .asking(let suggestion) = phase, !isWorking else { return }
      isWorking = true
      defer { isWorking = false }
      let asked = noteID
      let acceptance = try await monitor.accept(suggestion)
      guard noteID == asked else { return }
      answered += 1
      phase = .added(suggestion, acceptance)
      expire(after: addedDuration)
    }

    func undo(monitor: VocabularyLearningMonitor) async throws {
      guard case .added(let suggestion, let acceptance) = phase, !isWorking else { return }
      isWorking = true
      defer { isWorking = false }
      expiry?.cancel()
      let asked = noteID
      do {
        try await monitor.undo(acceptance)
      } catch {
        expire(after: addedDuration)
        throw error
      }
      guard noteID == asked else { return }
      phase = .removed(suggestion)
      expire(after: removedDuration)
    }

    func neverAsk(monitor: VocabularyLearningMonitor) async {
      guard case .asking(let suggestion) = phase, !isWorking else { return }
      answered += 1
      phase = .hidden
      await monitor.dismiss(suggestion)
    }

    private func expire(after duration: Duration) {
      expiry?.cancel()
      let step = Duration.milliseconds(100)
      expiry = Task { [weak self] in
        var remaining = duration
        while remaining > .zero {
          try? await Task.sleep(for: step)
          guard let self, !Task.isCancelled else { return }
          if !isHeld { remaining -= step }
        }
        self?.isHeld = false
        self?.phase = .hidden
      }
    }

    private func setPosition(remaining: Int) {
      let next = (index: answered + 1, total: answered + remaining)
      if next != position { position = next }
    }

    private static func samePair(
      _ a: VocabularyEditSuggestion, _ b: VocabularyEditSuggestion
    ) -> Bool {
      VocabularyEditLearningState.key(heard: a.heard, meant: a.meant)
        == VocabularyEditLearningState.key(heard: b.heard, meant: b.meant)
    }
  }

  /// Holds a suggestion that would cover the caret line until typing and selecting have paused.
  @MainActor
  final class VocabularyBannerPause {
    struct Key: Equatable {
      let noteID: UUID?
      let length: Int
      let selection: NSRange
    }

    private let duration: Duration
    private let isPointerDown: () -> Bool
    private var key: Key?
    private var isOver = false
    private var task: Task<Void, Never>?

    init(
      duration: Duration = .seconds(2),
      isPointerDown: @escaping () -> Bool = { NSEvent.pressedMouseButtons != 0 }
    ) {
      self.duration = duration
      self.isPointerDown = isPointerDown
    }

    /// True once `key` has stood still; `onPause` runs when it gets there.
    func isOver(_ key: Key, onPause: @escaping () -> Void) -> Bool {
      if key == self.key {
        if isOver, !isPointerDown() { return true }
        if !isOver { return false }
      }
      cancel()
      self.key = key
      task = Task { [weak self, duration] in
        repeat {
          try? await Task.sleep(for: duration)
          guard !Task.isCancelled, let self else { return }
          if !isPointerDown() { break }
        } while true
        self?.isOver = true
        onPause()
      }
      return false
    }

    func cancel() {
      task?.cancel()
      task = nil
      key = nil
      isOver = false
    }
  }

  struct VocabularySuggestionCopy: Equatable {
    let title: String
    let detail: String?
    let primary: String?
    let primaryLabel: String
    let announcement: String

    init(phase: VocabularySuggestionModel.Phase, position: (index: Int, total: Int)) {
      switch phase {
      case .hidden:
        (title, detail, primary, primaryLabel, announcement) = ("", nil, nil, "", "")
      case .asking(let suggestion):
        let heard = suggestion.heard
        let meant = suggestion.meant
        let count = position.total > 1 ? "Suggestion \(position.index) of \(position.total). " : ""
        let question: String
        if suggestion.heardIsOrdinaryWord {
          let caseOnly = heard.lowercased() == meant.lowercased()
          let word = caseOnly ? heard : heard.prefix(1).uppercased() + heard.dropFirst()
          title = caseOnly
            ? "Write “\(meant)” for “\(heard)” when it fits?"
            : "Use “\(meant)” for “\(heard)” when it fits?"
          detail = "“\(word)” stays as it is unless the sentence is clearly technical."
          primary = "Add"
          primaryLabel = "Add \(meant) to Vocabulary"
          question = caseOnly
            ? "Write \(meant) for \(heard) when it fits? \(word) stays as it is unless the sentence is clearly technical."
            : "Use \(meant) for \(heard) when it fits? \(word) stays as it is unless the sentence is clearly technical."
        } else if suggestion.existingEntryID != nil {
          title = "Also write “\(meant)” for “\(heard)”?"
          detail = "“\(meant)” is already in Vocabulary."
          primary = "Add"
          primaryLabel = "Add \(meant) to Vocabulary"
          question = "Also write \(meant) for \(heard)? \(meant) is already in Vocabulary."
        } else {
          title = "Add “\(meant)” to Vocabulary?"
          detail = "Fleck will write it when it hears “\(heard)”."
          primary = "Add"
          primaryLabel = "Add \(meant) to Vocabulary"
          question = "Add \(meant)? Fleck will write it when it hears \(heard)."
        }
        announcement = "Vocabulary suggestion. \(count)\(question) Control Command V to review."
      case .added(let suggestion, _):
        let fits = suggestion.heardIsOrdinaryWord ? " when it fits" : ""
        title = "Added. “\(suggestion.heard)” will be written “\(suggestion.meant)”\(fits)."
        detail = nil
        primary = "Undo"
        primaryLabel = "Undo adding \(suggestion.meant)"
        announcement = "Added. \(suggestion.heard) will be written \(suggestion.meant)\(fits). Undo available."
      case .removed(let suggestion):
        title = "Removed. “\(suggestion.heard)” will no longer be changed."
        detail = nil
        primary = nil
        primaryLabel = ""
        announcement = "Removed. \(suggestion.heard) will no longer be changed."
      }
    }
  }

  /// Sits in its own row below the note and never takes focus by itself.
  struct VocabularySuggestionBanner: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var appearance
    @FleckReduceMotion private var reduceMotion
    @ObservedObject var monitor: VocabularyLearningMonitor
    let commands: EditorCommands
    let noteID: UUID?
    let revision: UInt64
    /// Dictation, a save error or an agent update has the spot.
    let blocked: Bool
    let edgePadding: EdgeInsets
    let onError: (String) -> Void
    @StateObject private var model = VocabularySuggestionModel()
    @State private var pause = VocabularyBannerPause()
    @State private var pauses = 0
    /// Where the caret stood when a suggestion was let through onto its lines.
    @State private var coveredCaret: VocabularyBannerPause.Key?
    @AccessibilityFocusState private var hasVoiceOver: Bool
    @AccessibilityFocusState private var voiceOverButton: Int?
    @State private var focusedButton: Int?
    @State private var isHovered = false

    private struct Inputs: Equatable {
      let noteID: UUID?
      let revision: UInt64
      let blocked: Bool
      let checked: VocabularyLearningMonitor.Checked?
      let phase: VocabularySuggestionModel.Phase
      let pauses: Int
    }

    private var checked: VocabularyLearningMonitor.Checked? {
      noteID.flatMap { monitor.checked[$0] }
    }

    var body: some View {
      let visible = !blocked && model.phase != .hidden
      VStack(spacing: 0) {
        if visible {
          banner
            .padding(edgePadding)
            .padding(.top, 4)
            .transition(
              reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6))
            )
        }
      }
      .frame(maxWidth: .infinity)
      .animation(.easeOut(duration: AppMotion.revealDuration), value: visible)
      .onChange(
        of: Inputs(noteID: noteID, revision: revision, blocked: blocked, checked: checked,
          phase: model.phase, pauses: pauses),
        initial: true
      ) { _, _ in refresh() }
      .onChange(of: model.phase) { _, phase in
        if phase == .hidden {
          focusedButton = nil
          isHovered = false
        }
        if phase != .hidden, !blocked { announce() }
        if case .asking = phase, let key = coveredCaret, !blocked {
          coveredCaret = nil
          keepCaretVisible(key)
        }
      }
      .onChange(of: focusedButton) { _, index in voiceOverButton = index }
      .onChange(of: isHovered || focusedButton != nil || hasVoiceOver) { _, held in
        model.isHeld = held
      }
      .background {
        // Selection changes are watched only while something is waiting to be shown.
        if checked != nil, model.phase == .hidden {
          Color.clear.onReceive(
            NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)
          ) { notification in
            guard notification.object as AnyObject? === commands.textView else { return }
            Task { @MainActor in refresh() }
          }
        }
      }
      .onReceive(
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
      ) { notification in
        guard let window = notification.object as? NSWindow,
          window === commands.textView?.window
        else { return }
        if window.isVisible { refresh() } else { model.reset() }
      }
      .onDisappear {
        pause.cancel()
        model.reset()
      }
    }

    private func refresh() {
      guard commands.textView?.window?.isVisible != false else {
        model.reset()
        return
      }
      model.refresh(
        monitor: monitor, noteID: noteID, revision: revision, blocked: blocked,
        caretOnWord: { holds($0) }
      )
    }

    private var caretKey: VocabularyBannerPause.Key? {
      commands.textView.map {
        .init(noteID: noteID, length: ($0.string as NSString).length, selection: $0.selectedRange())
      }
    }

    /// Waits while text is selected or being composed, while the caret is on the corrected
    /// word, and, on the lines the banner would take, until typing pauses.
    private func holds(_ suggestion: VocabularyEditSuggestion) -> Bool {
      coveredCaret = nil
      guard let textView = commands.textView, let key = caretKey else { return false }
      if key.selection.length > 0 || textView.hasMarkedText() {
        pause.cancel()
        return true
      }
      switch Self.caretPlacement(textView, meant: suggestion.meant, near: suggestion.range.location) {
      case .onWord:
        pause.cancel()
        return true
      case .clear: return false
      case .covered:
        guard pause.isOver(key, onPause: { pauses += 1 }) else { return true }
        coveredCaret = key
        return false
      }
    }

    /// The editor has just given up a row. Scrolls by what hides the caret line, and only if
    /// nothing was typed or selected while the row opened. The note stays there afterwards.
    private func keepCaretVisible(_ key: VocabularyBannerPause.Key) {
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(AppMotion.revealDuration + 0.05))
        guard caretKey == key, let textView = commands.textView else { return }
        Self.revealCaret(in: textView, animated: !reduceMotion)
      }
    }

    static func revealCaret(in textView: NSTextView, animated: Bool) {
      guard let scrollView = textView.enclosingScrollView as? NativeEditorScrollView else { return }
      _ = scrollView.revealCaret(
        at: textView.selectedRange().location, in: textView, animated: animated)
    }

    enum CaretPlacement: Equatable { case onWord, covered, clear }

    static func caretPlacement(_ textView: NSTextView, meant: String, near: Int) -> CaretPlacement {
      let text = textView.string as NSString
      let selection = textView.selectedRange()
      var search = NSRange(location: 0, length: text.length)
      var word: NSRange?
      while search.length > 0 {
        let found = text.range(of: meant, options: .literal, range: search)
        guard found.location != NSNotFound else { break }
        if word.map({ abs(found.location - near) < abs($0.location - near) }) ?? true {
          word = found
        }
        search = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
      }
      if let word, selection.location <= NSMaxRange(word), NSMaxRange(selection) >= word.location {
        return .onWord
      }
      guard let window = textView.window, window.firstResponder === textView else { return .clear }
      let screen = textView.firstRect(
        forCharacterRange: NSRange(location: selection.location, length: 0), actualRange: nil
      )
      let caret = textView.convert(window.convertFromScreen(screen), from: nil)
      let visible = textView.visibleRect
      return caret.maxY > visible.maxY - bannerReserve && caret.minY < visible.maxY ? .covered : .clear
    }

    /// The tallest row the banner takes, stacked and wrapped in the narrowest panel.
    private static let bannerReserve: CGFloat = 120

    private func announce() {
      guard let window = commands.textView?.window else { return }
      let copy = VocabularySuggestionCopy(phase: model.phase, position: model.position)
      NSAccessibility.post(
        element: window, notification: .announcementRequested,
        userInfo: [
          .announcement: copy.announcement,
          .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ]
      )
    }

    private func press(_ index: Int) {
      let returnsFocus = focusedButton != nil
      let phase = model.phase
      if returnsFocus { returnToNote() }
      Task { @MainActor in
        do {
          switch phase {
          case .asking where index == 0: try await model.accept(monitor: monitor)
          case .asking: await model.neverAsk(monitor: monitor)
          case .added: try await model.undo(monitor: monitor)
          case .hidden, .removed: break
          }
        } catch {
          onError("Vocabulary could not be changed: \(error.localizedDescription)")
        }
      }
    }

    private func returnToNote() {
      guard let textView = commands.textView else { return }
      textView.window?.makeFirstResponder(textView)
    }

    private var paint: NotesSolidPaint? {
      NotesSolidChrome(theme: theme, appearance: appearance).paint
    }

    private var ink: Color { paint?.bannerInk ?? theme.color(.textPrimary) }

    private var mutedInk: Color {
      theme.increasedContrast ? ink : paint?.bannerMute ?? theme.color(.textSecondary)
    }

    private var banner: some View {
      let copy = VocabularySuggestionCopy(phase: model.phase, position: model.position)
      let shape = RoundedRectangle(cornerRadius: 7)
      return ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) {
          glyph
          text(copy)
            .frame(maxWidth: .infinity, alignment: .leading)
          count
          buttons(copy, spacing: 8)
        }
        .padding(.leading, 11)
        .padding(.trailing, 7)
        .padding(.vertical, 5)
        VStack(alignment: .leading, spacing: 0) {
          HStack(spacing: 8) {
            glyph
            text(copy)
              .fixedSize(horizontal: false, vertical: true)
              .frame(maxWidth: .infinity, alignment: .leading)
            count
          }
          if copy.primary != nil {
            buttons(copy, spacing: 4).padding(.leading, 14)
          }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
      }
      .frame(maxWidth: .infinity, minHeight: 36)
      .background(paint?.bannerSurface ?? theme.color(.raised), in: shape)
      .overlay {
        shape.strokeBorder(
          theme.increasedContrast ? ink.opacity(0.3) : paint?.bannerOutline ?? ink.opacity(18.0 / 255)
        )
        .allowsHitTesting(false)
      }
      .background {
        VocabularyBannerKeys(
          buttonCount: buttonCount, focused: $focusedButton, press: press,
          leave: returnToNote
        )
      }
      .onHover { isHovered = $0 }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Vocabulary suggestion")
      .accessibilityIdentifier("vocabulary-suggestion-banner")
      .accessibilityFocused($hasVoiceOver)
    }

    private var buttonCount: Int {
      switch model.phase {
      case .asking: 2
      case .added: 1
      case .hidden, .removed: 0
      }
    }

    private var glyph: some View {
      VocabularyGlyph()
        .stroke(mutedInk, style: StrokeStyle(lineWidth: 1.6 * 14 / 24, lineCap: .round, lineJoin: .round))
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }

    private func text(_ copy: VocabularySuggestionCopy) -> some View {
      VStack(alignment: .leading, spacing: 0) {
        Text(copy.title)
          .font(.system(size: 12))
          .foregroundStyle(ink)
          .frame(minHeight: 18)
        if let detail = copy.detail {
          Text(detail)
            .font(.system(size: 11))
            .foregroundStyle(mutedInk)
            .frame(minHeight: 15)
        }
      }
      .padding(.vertical, copy.detail == nil ? 0 : 2)
    }

    @ViewBuilder
    private var count: some View {
      if case .asking = model.phase, model.position.total > 1 {
        Text("\(model.position.index) of \(model.position.total)")
          .font(.system(size: 11))
          .foregroundStyle(mutedInk)
          .fixedSize()
          .accessibilityLabel("Suggestion \(model.position.index) of \(model.position.total)")
      }
    }

    @ViewBuilder
    private func buttons(_ copy: VocabularySuggestionCopy, spacing: CGFloat) -> some View {
      if let primary = copy.primary {
        HStack(spacing: spacing) {
          button(primary, index: 0, label: copy.primaryLabel, isPrimary: true)
          if case .asking = model.phase {
            button("Never ask", index: 1, label: "Never ask about this again", isPrimary: false)
          }
        }
        .fixedSize()
      }
    }

    private func button(_ title: String, index: Int, label: String, isPrimary: Bool) -> some View {
      let ring = paint?.focusInk ?? theme.color(.focusRing)
      return Button { press(index) } label: {
        Text(title)
          .font(.system(size: 12, weight: isPrimary ? .medium : .regular))
          .foregroundStyle(isPrimary ? ink : mutedInk)
          .padding(.horizontal, 11)
          .frame(height: 28)
      }
      .buttonStyle(NotesBannerButtonStyle())
      .overlay {
        if focusedButton == index {
          RoundedRectangle(cornerRadius: 6)
            .inset(by: -1)
            .strokeBorder(ring, lineWidth: theme.increasedContrast ? 3 : 2)
            .allowsHitTesting(false)
        }
      }
      .accessibilityLabel(label)
      .accessibilityFocused($voiceOverButton, equals: index)
    }
  }

  private struct VocabularyGlyph: Shape {
    func path(in rect: CGRect) -> Path {
      let unit = rect.width / 24
      func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit)
      }
      var path = Path()
      path.move(to: point(5, 4))
      path.addQuadCurve(to: point(7, 2), control: point(5, 2))
      path.addLines([point(7, 2), point(19, 2), point(19, 19), point(7, 19)])
      path.addQuadCurve(to: point(5, 21), control: point(5, 19))
      path.addLine(to: point(5, 4))
      path.move(to: point(5, 21))
      path.addQuadCurve(to: point(7, 22), control: point(5.6, 22))
      path.addLines([point(7, 22), point(19, 22), point(19, 19)])
      path.move(to: point(9, 13))
      path.addLines([point(9, 13), point(12, 6), point(15, 13)])
      path.move(to: point(10, 11))
      path.addLine(to: point(14, 11))
      return path
    }
  }

  /// Control-Command-V moves focus here. Nothing else does.
  struct VocabularyBannerKeys: NSViewRepresentable {
    let buttonCount: Int
    @Binding var focused: Int?
    let press: (Int) -> Void
    let leave: () -> Void

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) {
      view.buttonCount = buttonCount
      view.press = press
      view.leave = leave
      view.onFocus = { focused = $0 }
    }

    static func dismantleNSView(_ view: KeyView, coordinator: ()) {
      view.removeMonitor()
    }

    final class KeyView: NSView {
      var buttonCount = 0
      var press: (Int) -> Void = { _ in }
      var leave: () -> Void = {}
      var onFocus: (Int?) -> Void = { _ in }
      private var index = 0
      private var monitor: Any?

      override var acceptsFirstResponder: Bool { true }

      override func hitTest(_ point: NSPoint) -> NSView? { nil }

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeMonitor()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
          guard let self, buttonCount > 0, let window, event.window === window,
            Self.isReviewShortcut(event)
          else { return event }
          window.makeFirstResponder(self)
          focus(0)
          return nil
        }
      }

      static func isReviewShortcut(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .control, .option, .shift])
          == [.command, .control]
          && event.charactersIgnoringModifiers?.lowercased() == "v"
      }

      override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 48 where buttonCount > 0:  // Tab and Shift-Tab
          let step = event.modifierFlags.contains(.shift) ? buttonCount - 1 : 1
          focus((index + step) % buttonCount)
        case 36, 49, 76:  // Return, Space, Enter
          guard index < buttonCount else { return }
          press(index)
        case 53:  // Escape
          leave()
        default:
          super.keyDown(with: event)
        }
      }

      override func resignFirstResponder() -> Bool {
        onFocus(nil)
        return true
      }

      private func focus(_ next: Int) {
        index = next
        onFocus(next)
      }

      func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
      }

      isolated deinit { removeMonitor() }
    }
  }
#endif
