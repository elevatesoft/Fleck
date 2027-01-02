#if os(macOS)
  import AppKit
  import Combine
  import CoreGraphics
  import CoreImage
  import CoreText
  import FleckCore
  import SwiftUI
  import UniformTypeIdentifiers

  @MainActor
  enum EditorCanvasInk {
    static func canvasColor(for textView: NSTextView) -> NSColor {
      var color = NSColor.textBackgroundColor
      textView.effectiveAppearance.performAsCurrentDrawingAppearance {
        let background = textView.drawsBackground ? textView.backgroundColor
          : (textView.superview as? NativeEditorDocumentView)?.canvasColor ?? .textBackgroundColor
        color = background
          .usingColorSpace(.sRGB) ?? .white
      }
      return color
    }

    static func drawText(
      grayscale: Bool,
      inkHalo: NSColor? = nil,
      _ draw: () -> Void
    ) {
      guard let context = NSGraphicsContext.current?.cgContext,
        grayscale || inkHalo != nil
      else {
        draw()
        return
      }
      context.saveGState()
      defer { context.restoreGState() }
      if grayscale { context.setShouldSmoothFonts(false) }
      if let inkHalo {
        context.setShadow(offset: .zero, blur: 2, color: inkHalo.cgColor)
      }
      draw()
    }
  }

  final class NoteEditorLayoutManager: NSLayoutManager {
    var photoInkHalo: NSColor?

    /// AppKit fills selection with the whole line fragment, which is taller than
    /// a photo that sits on the baseline. The editor paints a selected photo's own
    /// tint inside its outline, so the line-sized fill would bleed past the photo.
    override func fillBackgroundRectArray(
      _ rectArray: UnsafePointer<NSRect>, count rectCount: Int,
      forCharacterRange charRange: NSRange, color: NSColor
    ) {
      if let storage = textStorage, Self.isOnlyInlineImages(in: charRange, of: storage) { return }
      guard rectCount > 0, color.alphaComponent >= 1, NSPrintOperation.current == nil,
        let graphics = NSGraphicsContext.current
      else {
        super.fillBackgroundRectArray(
          rectArray, count: rectCount, forCharacterRange: charRange, color: color)
        return
      }
      let transform = graphics.cgContext.userSpaceToDeviceSpaceTransform
      let aligned = (0..<rectCount).map {
        HighlightRunGeometry.deviceAlignedOutward(rectArray[$0], userToDevice: transform)
      }
      aligned.withUnsafeBufferPointer { buffer in
        super.fillBackgroundRectArray(
          buffer.baseAddress!, count: rectCount, forCharacterRange: charRange, color: color)
      }
    }

    private static func isOnlyInlineImages(in range: NSRange, of storage: NSTextStorage) -> Bool {
      guard range.length > 0, NSMaxRange(range) <= storage.length else { return false }
      let text = storage.string as NSString
      var imageCount = 0
      for index in range.location..<NSMaxRange(range) {
        if storage.attribute(.attachment, at: index, effectiveRange: nil)
          is InlineNoteImageAttachment
        {
          imageCount += 1
        } else if !CharacterSet.newlines.contains(UnicodeScalar(text.character(at: index)) ?? "a") {
          return false
        }
      }
      return imageCount > 0
    }

    override func showCGGlyphs(
      _ glyphs: UnsafePointer<CGGlyph>, positions: UnsafePointer<CGPoint>, count: Int, font: NSFont,
      textMatrix: CGAffineTransform, attributes: [NSAttributedString.Key: Any],
      in graphicsContext: CGContext
    ) {
      let strokeColor = photoInkHalo?.cgColor
      if let strokeColor {
        graphicsContext.saveGState()
        graphicsContext.setShouldSmoothFonts(false)
        graphicsContext.setAllowsFontSmoothing(false)
        graphicsContext.setStrokeColor(strokeColor)
        graphicsContext.setLineJoin(.round)
        graphicsContext.setLineWidth(1.6)
        graphicsContext.setTextDrawingMode(.stroke)
        super.showCGGlyphs(glyphs, positions: positions, count: count, font: font,
          textMatrix: textMatrix, attributes: attributes, in: graphicsContext)
        graphicsContext.setTextDrawingMode(.fill)
      }
      defer { if strokeColor != nil { graphicsContext.restoreGState() } }
      super.showCGGlyphs(glyphs, positions: positions, count: count, font: font,
        textMatrix: textMatrix, attributes: attributes, in: graphicsContext)
    }
  }

  enum HighlightRunGeometry {
    static func deviceAlignedOutward(
      _ rect: CGRect, userToDevice transform: CGAffineTransform
    ) -> CGRect {
      guard !rect.isEmpty, !rect.isInfinite else { return rect }
      let device = rect.applying(transform)
      let tolerance: CGFloat = 0.001
      let minX = (device.minX + tolerance).rounded(.down)
      let minY = (device.minY + tolerance).rounded(.down)
      let snapped = CGRect(
        x: minX, y: minY,
        width: (device.maxX - tolerance).rounded(.up) - minX,
        height: (device.maxY - tolerance).rounded(.up) - minY)
      return snapped.applying(transform.inverted())
    }
  }

  private func editorTextExactlyMatches(_ lhs: String, _ rhs: String) -> Bool {
    lhs.utf16.elementsEqual(rhs.utf16)
  }

  fileprivate enum DictationMarkerActionName {
    static let prefix = "Fleck.DictationMarker."

    static func name(for id: UUID) -> String {
      prefix + id.uuidString
    }

    static func isMarker(_ name: String) -> Bool {
      guard name.hasPrefix(prefix) else { return false }
      return UUID(uuidString: String(name.dropFirst(prefix.count))) != nil
    }
  }

  fileprivate final class DictationMarkerTarget {}

  fileprivate final class NoteUndoManager: UndoManager {
    override func undoMenuTitle(forUndoActionName actionName: String) -> String {
      DictationMarkerActionName.isMarker(actionName)
        ? "Undo Dictation"
        : super.undoMenuTitle(forUndoActionName: actionName)
    }

    override func redoMenuTitle(forUndoActionName actionName: String) -> String {
      DictationMarkerActionName.isMarker(actionName)
        ? "Redo Dictation"
        : super.redoMenuTitle(forUndoActionName: actionName)
    }
  }

  /// The small command surface shared by the SwiftUI toolbar and the AppKit editor.
  /// It deliberately keeps the text system inside AppKit instead of mirroring selection
  /// state through SwiftUI on every keystroke.
  @MainActor
  final class EditorCommands: ObservableObject {
    private struct FocusedDictationTransaction {
      var originalSelection: NSRange
      let originalAttributedSelection: NSAttributedString
      var provisionalRange: NSRange
      var chartLineBreak = ""
      var undoGroupOpen = false
    }

    private struct CommittedFocusedDictation {
      let receipt: FocusedDictationCommitReceipt
      let originalSelection: NSRange
      let originalAttributedSelection: NSAttributedString
      let finalRange: NSRange
      let finalAttributedText: NSAttributedString
    }

    private static let focusedDictationAttribute = NSAttributedString.Key(
      "FleckFocusedDictationProvisional"
    )

    /// Scroll offsets shared by every note this editor session shows.
    let scrollMemory = EditorScrollMemory()

    @Published private(set) var isBold = false
    @Published private(set) var isItalic = false
    @Published private(set) var isUnderlined = false
    @Published private(set) var currentFontFamily: String?
    @Published private(set) var currentFontSize: CGFloat?
    @Published private(set) var isFontFamilyMixed = false
    @Published private(set) var isFontSizeMixed = false
    @Published private(set) var currentForegroundColor: NSColor?
    @Published private(set) var currentBackgroundColor: NSColor?
    @Published private(set) var isForegroundColorMixed = false
    @Published private(set) var isBackgroundColorMixed = false
    @Published private(set) var isBoldMixed = false
    @Published private(set) var isItalicMixed = false
    @Published private(set) var isUnderlineMixed = false
    @Published private(set) var isStrikethrough = false
    @Published private(set) var isStrikethroughMixed = false
    @Published private(set) var hasSelection = false
    @Published var canPasteFormatting = false
    @Published var currentTextStyle: EditorTextStyle?
    @Published var isTextStyleMixed = false
    @Published var currentAlignment: NSTextAlignment?
    @Published var isAlignmentMixed = false
    @Published var currentLineSpacing: EditorLineSpacing?
    @Published var currentParagraphSpacingBefore: CGFloat?
    @Published var currentParagraphSpacingAfter: CGFloat?
    @Published var currentBaseline: EditorBaseline?
    @Published var currentCharacterSpacing: EditorCharacterSpacing?

    weak var textView: NSTextView? {
      didSet {
        applyBodyFontDefaults()
        if textView !== oldValue {
          editorSessionGeneration &+= 1
          hideFindInterface(in: oldValue)
          copiedFormatting = nil
          if canPasteFormatting { canPasteFormatting = false }
          onTextViewReplacement?(oldValue)
        }
        guard focusedDictation != nil else { return }
        guard let origin = focusedDictationTextView else {
          clearFocusedDictation()
          return
        }
        if textView !== origin { cancelFocusedDictation() }
      }
    }
    private var focusedDictation: FocusedDictationTransaction?
    private var committedFocusedDictation: CommittedFocusedDictation?
    private var activeFocusedUndoReceipts = Set<FocusedDictationCommitReceipt>()
    private weak var focusedDictationTextView: NSTextView?
    private weak var focusedDictationStorage: NSTextStorage?
    private var focusedDictationTextViewID: ObjectIdentifier?
    private var focusedDictationStorageID: ObjectIdentifier?
    private var focusedDictationEditObserver: NSObjectProtocol?
    private var isApplyingFocusedDictationEdit = false
    var bodyFontFamily = ".AppleSystemUIFont" {
      didSet { applyBodyFontDefaults() }
    }
    var bodyFontSize: CGFloat = 17 {
      didSet { applyBodyFontDefaults() }
    }

    /// Keeps the view's indentation grid on the same body font the commands style
    /// paragraphs with, so list tab stops and block indentation cannot step by
    /// different amounts.
    private func applyBodyFontDefaults() {
      guard let listView = textView as? ListAwareTextView else { return }
      listView.configuredBodyFontFamily = bodyFontFamily
      listView.configuredBodyFontSize = bodyFontSize
    }
    var copiedFormatting: [NSAttributedString.Key: Any]?
    @Published var areBodyCommandsBlocked = false {
      didSet {
        guard areBodyCommandsBlocked != oldValue else { return }
        editorSessionGeneration &+= 1
        if areBodyCommandsBlocked {
          cancelCopiedFormatting()
          hideFindInterface(in: textView)
        }
      }
    }
    @Published var isBodyCommandContextBlocked = false {
      didSet {
        guard isBodyCommandContextBlocked != oldValue else { return }
        if isBodyCommandContextBlocked {
          editorSessionGeneration &+= 1
          cancelCopiedFormatting()
          hideFindInterface(in: textView)
        }
      }
    }
    private(set) var editorSessionGeneration: UInt64 = 0

    var isFocusedDictationActive: Bool { focusedDictation != nil }

    /// Set by the dictation runtime when receipt-backed history owns Undo for
    /// focused dictation, so a commit does not install its own native text edit.
    var usesDictationReceiptHistory = false

    /// Tells the dictation runtime that the editor moved to another text view.
    var onTextViewReplacement: ((NSTextView?) -> Void)?

    @MainActor private final class NoteLinkFocus {
      let noteID: UUID
      weak var window: NSWindow?
      weak var origin: NSResponder?
      var inputMonitor: Any?
      var cancellation: AnyCancellable?

      init(noteID: UUID, window: NSWindow) {
        self.noteID = noteID
        self.window = window
        origin = window.firstResponder
      }

      isolated deinit {
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
      }
    }

    private var pendingNoteLinkFocus: NoteLinkFocus?

    func cancelNoteLinkFocus() {
      pendingNoteLinkFocus = nil
    }

    func requestNoteLinkFocus(_ noteID: UUID, workspace: AnyPublisher<Workspace, Never>) {
      cancelNoteLinkFocus()
      guard let window = textView?.window ?? NSApp?.currentEvent?.window, window.isKeyWindow else { return }
      let request = NoteLinkFocus(noteID: noteID, window: window)
      pendingNoteLinkFocus = request
      request.inputMonitor = NSEvent.addLocalMonitorForEvents(
        matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
      ) { [weak self] event in
        MainActor.assumeIsolated { self?.cancelNoteLinkFocus() }
        return event
      }
      let resigned = NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification, object: window)
      request.cancellation = workspace.filter { $0.selectedNoteID != noteID }.map { _ in () }
        .merge(with: resigned.map { _ in () })
        .first()
        .sink { [weak self] in self?.cancelNoteLinkFocus() }
      if let textView { noteLinkEditorDidAttach(textView) }
    }

    fileprivate func noteLinkEditorDidAttach(_ editor: NSTextView) {
      guard let request = pendingNoteLinkFocus, editor === textView,
        editor.window != nil,
        (editor.enclosingScrollView as? NativeEditorScrollView)?.noteID == request.noteID
      else { return }
      DispatchQueue.main.async { [weak self, weak editor, weak request] in
        guard let self, let request, self.pendingNoteLinkFocus === request else { return }
        self.cancelNoteLinkFocus()
        guard let editor, self.textView === editor,
          let window = request.window, window.isKeyWindow, editor.window === window,
          (editor.enclosingScrollView as? NativeEditorScrollView)?.noteID == request.noteID,
          !editor.isHiddenOrHasHiddenAncestor, self.canPerformBodyCommand,
          window.firstResponder === window || window.firstResponder === request.origin || window.firstResponder == nil
        else { return }
        _ = window.makeFirstResponder(editor)
      }
    }

    private func hideFindInterface(in textView: NSTextView?) {
      guard textView?.usesFindBar == true else { return }
      let sender = NSMenuItem()
      sender.tag = NSTextFinder.Action.hideFindInterface.rawValue
      textView?.performTextFinderAction(sender)
      textView?.enclosingScrollView?.isFindBarVisible = false
    }

    func invalidateEditorSession() {
      editorSessionGeneration &+= 1
      cancelCopiedFormatting()
      hideFindInterface(in: textView)
    }

    var canPerformEditorHistoryCommand: Bool {
      guard let textView else { return false }
      return textView.isEditable && textView.isSelectable
        && !areBodyCommandsBlocked && !isFocusedDictationActive
    }

    func toggleBold() {
      toggleFontTrait(.boldFontMask)
      refreshFormattingState()
    }

    func toggleItalic() {
      toggleFontTrait(.italicFontMask)
      refreshFormattingState()
    }

    func toggleUnderline() {
      toggleAttribute(.underlineStyle, enabledValue: NSUnderlineStyle.single.rawValue)
      refreshFormattingState()
    }

    func toggleStrikethrough() {
      toggleAttribute(.strikethroughStyle, enabledValue: NSUnderlineStyle.single.rawValue)
      refreshFormattingState()
    }

    var isTitleEditing: Bool {
      guard let document = textView?.superview as? NativeEditorDocumentView,
        let fieldEditor = document.titleField.currentEditor()
      else { return false }
      return document.window?.firstResponder === fieldEditor
    }

    func applyFontFamily(_ family: String) {
      guard canPerformBodyCommand, let textView else { return }
      mutateSelection(defaultValue: NSFont.systemFont(ofSize: textView.font?.pointSize ?? 14)) {
        font, _ in
        NSFontManager.shared.convert(font, toFamily: family)
      }
      refreshFormattingState()
    }

    func applyForegroundColor(_ color: NSColor?) {
      applyColor(color, key: .foregroundColor)
    }

    func applyBackgroundColor(_ color: NSColor?) {
      applyColor(color, key: .backgroundColor)
    }

    @discardableResult
    func applyFontSize(_ size: CGFloat) -> Bool {
      guard canPerformBodyCommand, size.isFinite, (1...512).contains(size), let textView
      else { return false }
      mutateSelection(defaultValue: NSFont.systemFont(ofSize: textView.font?.pointSize ?? 14)) {
        font, _ in
        NSFontManager.shared.convert(font, toSize: size)
      }
      refreshFormattingState()
      return true
    }

    func applyList(_ style: EditorListStyle) {
      guard canPerformBodyCommand else { return }
      (textView as? ListAwareTextView)?.toggleList(style)
    }

    func applyAutomaticList(_ family: EditorListFamily) {
      guard canPerformBodyCommand else { return }
      (textView as? ListAwareTextView)?.toggleAutomaticList(family)
    }

    var activeUndoManager: UndoManager? { activeUndoManager(forRedo: false) }

    private func activeUndoManager(forRedo: Bool) -> UndoManager? {
      let responder = textView?.window?.firstResponder
      guard let document = textView?.superview as? NativeEditorDocumentView else {
        return responder?.undoManager ?? textView?.undoManager ?? textView?.window?.undoManager
      }
      let noteUndoManager = textView?.undoManager
      if let view = responder as? NSView, view.isDescendant(of: document),
        let focused = view.undoManager,
        focused !== noteUndoManager, focused !== document.window?.undoManager,
        noteUndoManager == nil || (forRedo ? focused.canRedo : focused.canUndo)
      {
        return focused
      }
      return noteUndoManager
    }

    func undo() {
      guard canPerformEditorHistoryCommand else { return }
      activeUndoManager(forRedo: false)?.undo()
    }

    func redo() {
      guard canPerformEditorHistoryCommand else { return }
      activeUndoManager(forRedo: true)?.redo()
    }

    @discardableResult
    func insertNoteLink(
      replacing range: NSRange,
      label: String,
      targetNoteID: UUID,
      expectedTextView: NSTextView? = nil,
      expectedStorage: NSTextStorage? = nil
    ) -> Bool {
      guard canPerformBodyCommand,
        let textView,
        expectedTextView == nil || textView === expectedTextView,
        expectedStorage == nil || textView.textStorage === expectedStorage,
        range.location != NSNotFound,
        range.location >= 0,
        NSMaxRange(range) <= (textView.string as NSString).length
      else {
        return false
      }

      let replacement = NoteLinkFormatter.markdown(label: label, targetNoteID: targetNoteID)
      textView.insertText(replacement, replacementRange: range)
      textView.setSelectedRange(
        NSRange(location: range.location + replacement.utf16.count, length: 0)
      )
      return true
    }

    func noteLinkAtSelection() -> NoteLink? {
      guard let textView else { return nil }
      let selection = textView.selectedRange()
      guard selection.location != NSNotFound,
        selection.location >= 0,
        NSMaxRange(selection) <= (textView.string as NSString).length
      else {
        return nil
      }
      if selection.length == 0 {
        return NoteLinkParser.link(
          atUTF16Location: selection.location,
          in: textView.string
        )
      }
      return NoteLinkParser.links(in: textView.string).first {
        NSIntersectionRange($0.range, selection).length > 0
      }
    }

    func isShowingNoteBody(_ noteBody: String) -> Bool {
      guard let textView, let storage = textView.textStorage else { return false }
      return InlineNoteImageProjection.expanded(storage).string == noteBody
    }

    @discardableResult
    func revealNoteBodyRange(_ range: NSRange, noteBody: String) -> Bool {
      guard isShowingNoteBody(noteBody),
        let textView, let storage = textView.textStorage,
        range.location != NSNotFound, range.location >= 0, range.length > 0,
        let sourceRange = Range(range, in: noteBody)
      else { return false }
      let displayRange = InlineNoteImageProjection.displayRange(
        forSourceRange: range,
        in: storage
      )
      guard displayRange.location != NSNotFound,
        displayRange.length > 0,
        NSMaxRange(displayRange) <= storage.length,
        (storage.string as NSString).substring(with: displayRange)
          == String(noteBody[sourceRange])
      else { return false }
      textView.setSelectedRange(displayRange)
      textView.enclosingScrollView?.layoutSubtreeIfNeeded()
      textView.scrollRangeToVisible(displayRange)
      return true
    }

    func assignIfChanged<Value: Equatable>(
      _ keyPath: ReferenceWritableKeyPath<EditorCommands, Value>, _ value: Value
    ) {
      if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    func refreshFormattingState() {
      defer { refreshExpandedFormattingState() }
      guard let textView else {
        assignIfChanged(\.hasSelection, false)
        assignIfChanged(\.isBold, false)
        assignIfChanged(\.isItalic, false)
        assignIfChanged(\.isUnderlined, false)
        assignIfChanged(\.isStrikethrough, false)
        assignIfChanged(\.isBoldMixed, false)
        assignIfChanged(\.isItalicMixed, false)
        assignIfChanged(\.isUnderlineMixed, false)
        assignIfChanged(\.isStrikethroughMixed, false)
        assignIfChanged(\.currentFontFamily, nil)
        assignIfChanged(\.currentFontSize, nil)
        assignIfChanged(\.isFontFamilyMixed, false)
        assignIfChanged(\.isFontSizeMixed, false)
        assignIfChanged(\.currentForegroundColor, nil)
        assignIfChanged(\.currentBackgroundColor, nil)
        assignIfChanged(\.isForegroundColorMixed, false)
        assignIfChanged(\.isBackgroundColorMixed, false)
        assignIfChanged(\.currentCharacterSpacing, nil)
        return
      }

      assignIfChanged(\.currentCharacterSpacing, selectedCharacterSpacing(in: textView))
      let range = textView.selectedRange()
      let attributes: [NSAttributedString.Key: Any]
      if range.length > 0, let storage = textView.textStorage, storage.length > 0 {
        attributes = storage.attributes(
          at: min(range.location, storage.length - 1),
          effectiveRange: nil
        )
      } else {
        attributes = textView.typingAttributes
      }

      let font = attributes[.font] as? NSFont
      assignIfChanged(\.hasSelection, range.length > 0)

      guard range.length > 0, let storage = textView.textStorage, storage.length > 0 else {
        let traits = font.map { NSFontManager.shared.traits(of: $0) } ?? []
        assignIfChanged(\.isBold, traits.contains(.boldFontMask))
        assignIfChanged(\.isItalic, traits.contains(.italicFontMask))
        assignIfChanged(\.isUnderlined, (attributes[.underlineStyle] as? Int ?? 0) != 0)
        assignIfChanged(\.isStrikethrough, (attributes[.strikethroughStyle] as? Int ?? 0) != 0)
        assignIfChanged(\.isBoldMixed, false)
        assignIfChanged(\.isItalicMixed, false)
        assignIfChanged(\.isUnderlineMixed, false)
        assignIfChanged(\.isStrikethroughMixed, false)
        assignIfChanged(\.currentFontFamily, font?.familyName)
        assignIfChanged(\.currentFontSize, font?.pointSize)
        assignIfChanged(\.isFontFamilyMixed, false)
        assignIfChanged(\.isFontSizeMixed, false)
        assignIfChanged(\.currentForegroundColor, attributes[.foregroundColor] as? NSColor)
        assignIfChanged(\.currentBackgroundColor, attributes[.backgroundColor] as? NSColor)
        assignIfChanged(\.isForegroundColorMixed, false)
        assignIfChanged(\.isBackgroundColorMixed, false)
        return
      }

      var family: String?
      var size: CGFloat?
      var familyMixed = false
      var sizeMixed = false
      var foreground: NSColor?
      var background: NSColor?
      var foregroundWasSet = false
      var backgroundWasSet = false
      var foregroundMixed = false
      var backgroundMixed = false
      var boldValues = Set<Bool>()
      var italicValues = Set<Bool>()
      var underlineValues = Set<Bool>()
      var strikethroughValues = Set<Bool>()
      storage.enumerateAttributes(in: range) { attributes, _, _ in
        let runFont = attributes[.font] as? NSFont
        let runFamily = runFont?.familyName
        let runSize = runFont?.pointSize
        if family == nil {
          family = runFamily
        } else if family != runFamily {
          familyMixed = true
        }
        if size == nil {
          size = runSize
        } else if size != runSize {
          sizeMixed = true
        }
        let runForeground = attributes[.foregroundColor] as? NSColor
        if !foregroundWasSet {
          foreground = runForeground
          foregroundWasSet = true
        } else if !colorsMatch(foreground, runForeground) {
          foregroundMixed = true
        }
        let runBackground = attributes[.backgroundColor] as? NSColor
        if !backgroundWasSet {
          background = runBackground
          backgroundWasSet = true
        } else if !colorsMatch(background, runBackground) {
          backgroundMixed = true
        }
        let runTraits = runFont.map { NSFontManager.shared.traits(of: $0) } ?? []
        boldValues.insert(runTraits.contains(.boldFontMask))
        italicValues.insert(runTraits.contains(.italicFontMask))
        underlineValues.insert((attributes[.underlineStyle] as? Int ?? 0) != 0)
        strikethroughValues.insert((attributes[.strikethroughStyle] as? Int ?? 0) != 0)
      }
      assignIfChanged(\.currentFontFamily, familyMixed ? nil : family)
      assignIfChanged(\.currentFontSize, sizeMixed ? nil : size)
      assignIfChanged(\.isFontFamilyMixed, familyMixed)
      assignIfChanged(\.isFontSizeMixed, sizeMixed)
      assignIfChanged(\.currentForegroundColor, foregroundMixed ? nil : foreground)
      assignIfChanged(\.currentBackgroundColor, backgroundMixed ? nil : background)
      assignIfChanged(\.isForegroundColorMixed, foregroundMixed)
      assignIfChanged(\.isBackgroundColorMixed, backgroundMixed)
      assignIfChanged(\.isBoldMixed, boldValues.count > 1)
      assignIfChanged(\.isItalicMixed, italicValues.count > 1)
      assignIfChanged(\.isUnderlineMixed, underlineValues.count > 1)
      assignIfChanged(\.isStrikethroughMixed, strikethroughValues.count > 1)
      assignIfChanged(\.isBold, boldValues == [true])
      assignIfChanged(\.isItalic, italicValues == [true])
      assignIfChanged(\.isUnderlined, underlineValues == [true])
      assignIfChanged(\.isStrikethrough, strikethroughValues == [true])
    }

    private func colorsMatch(_ lhs: NSColor?, _ rhs: NSColor?) -> Bool {
      switch (lhs, rhs) {
      case let (lhs?, rhs?):
        if let lhs = lhs.usingColorSpace(.sRGB), let rhs = rhs.usingColorSpace(.sRGB) {
          let tolerance: CGFloat = 0.0005
          return abs(lhs.redComponent - rhs.redComponent) <= tolerance
            && abs(lhs.greenComponent - rhs.greenComponent) <= tolerance
            && abs(lhs.blueComponent - rhs.blueComponent) <= tolerance
            && abs(lhs.alphaComponent - rhs.alphaComponent) <= tolerance
        }
        return lhs.isEqual(rhs)
      case (nil, nil):
        return true
      default:
        return false
      }
    }

    private func toggleFontTrait(_ trait: NSFontTraitMask) {
      guard canPerformBodyCommand, let textView else { return }
      let manager = NSFontManager.shared
      let selection = textView.selectedRange()
      var shouldEnable = true
      if selection.length > 0, let storage = textView.textStorage {
        shouldEnable = false
        storage.enumerateAttribute(.font, in: selection) { value, _, stop in
          guard let font = value as? NSFont,
            manager.traits(of: font).contains(trait)
          else {
            shouldEnable = true
            stop.pointee = true
            return
          }
        }
      } else if let font = textView.typingAttributes[.font] as? NSFont {
        shouldEnable = !manager.traits(of: font).contains(trait)
      }
      mutateSelection(defaultValue: NSFont.systemFont(ofSize: textView.font?.pointSize ?? 14)) {
        font, attributes in
        shouldEnable
          ? manager.convert(font, toHaveTrait: trait)
          : manager.convert(font, toNotHaveTrait: trait)
      }
    }

    private func mutateSelection(
      defaultValue: NSFont,
      transform: (NSFont, [NSAttributedString.Key: Any]) -> NSFont
    ) {
      guard let textView else { return }
      let range = textView.selectedRange()
      if range.length == 0 {
        let current = textView.typingAttributes[.font] as? NSFont ?? defaultValue
        textView.typingAttributes[.font] = transform(current, textView.typingAttributes)
        return
      }
      (textView as? ListAwareTextView)?.clearNoteLinkPresentation()
      textView.textStorage?.beginEditing()
      let original = textView.textStorage?.attributedSubstring(from: range)
      textView.textStorage?.enumerateAttributes(in: range) { attributes, subrange, _ in
        let current = attributes[.font] as? NSFont ?? defaultValue
        textView.textStorage?.addAttribute(
          .font, value: transform(current, attributes), range: subrange)
      }
      textView.textStorage?.endEditing()
      if let original { registerUndo(in: textView, range: range, replacement: original) }
      textView.didChangeText()
    }

    private func applyColor(_ color: NSColor?, key: NSAttributedString.Key) {
      guard canPerformBodyCommand, let textView else { return }
      let range = textView.selectedRange()
      if range.length == 0 {
        textView.typingAttributes[key] = color
        refreshFormattingState()
        return
      }
      guard let storage = textView.textStorage else { return }
      (textView as? ListAwareTextView)?.clearNoteLinkPresentation()
      let original = storage.attributedSubstring(from: range)
      if let color {
        storage.addAttribute(key, value: color, range: range)
      } else {
        storage.removeAttribute(key, range: range)
      }
      registerUndo(in: textView, range: range, replacement: original)
      textView.didChangeText()
      refreshFormattingState()
    }

    private func registerUndo(in textView: NSTextView, range: NSRange, replacement: NSAttributedString) {
      textView.undoManager?.registerUndo(withTarget: self) { [weak textView] commands in
        guard let textView else { return }
        commands.restoreAttributes(in: textView, range: range, replacement: replacement)
      }
    }

    private func restoreAttributes(in textView: NSTextView, range: NSRange, replacement: NSAttributedString) {
      guard let storage = textView.textStorage else { return }
      (textView as? ListAwareTextView)?.clearNoteLinkPresentation()
      let current = storage.attributedSubstring(from: range)
      registerUndo(in: textView, range: range, replacement: current)
      storage.replaceCharacters(in: range, with: replacement)
      textView.setSelectedRange(range)
      textView.didChangeText()
      refreshFormattingState()
    }

    private func toggleAttribute(_ key: NSAttributedString.Key, enabledValue: Int) {
      guard canPerformBodyCommand, let textView else { return }
      let range = textView.selectedRange()
      if range.length == 0 {
        let isEnabled = (textView.typingAttributes[key] as? Int ?? 0) != 0
        textView.typingAttributes[key] = isEnabled ? 0 : enabledValue
        return
      }
      (textView as? ListAwareTextView)?.clearNoteLinkPresentation()
      let original = textView.textStorage?.attributedSubstring(from: range)
      var shouldEnable = false
      textView.textStorage?.enumerateAttribute(key, in: range) { value, _, stop in
        if (value as? Int ?? 0) == 0 {
          shouldEnable = true
          stop.pointee = true
        }
      }
      textView.textStorage?.addAttribute(
        key,
        value: shouldEnable ? enabledValue : 0,
        range: range
      )
      if let original { registerUndo(in: textView, range: range, replacement: original) }
      textView.didChangeText()
      refreshFormattingState()
    }

    func attributedBindingSnapshot(for textView: NSTextView) -> NSAttributedString? {
      guard let storage = textView.textStorage else { return nil }
      guard let transaction = focusedDictation,
        let (origin, originStorage) = focusedDictationOrigin(),
        origin === textView,
        originStorage === storage,
        NSMaxRange(transaction.provisionalRange) <= storage.length
      else {
        return NSAttributedString(attributedString: storage)
      }

      let snapshot = NSMutableAttributedString(attributedString: storage)
      snapshot.replaceCharacters(
        in: transaction.provisionalRange,
        with: transaction.originalAttributedSelection
      )
      return snapshot
    }

    private func focusedDictationOrigin() -> (NSTextView, NSTextStorage)? {
      guard let textView = focusedDictationTextView,
        let storage = focusedDictationStorage,
        let textViewID = focusedDictationTextViewID,
        let storageID = focusedDictationStorageID,
        ObjectIdentifier(textView) == textViewID,
        ObjectIdentifier(storage) == storageID,
        textView.textStorage === storage
      else { return nil }
      return (textView, storage)
    }

    private func clearFocusedDictation(keepingOrigin: Bool = false) {
      stopObservingFocusedDictationEdits()
      focusedDictation = nil
      guard !keepingOrigin else { return }
      committedFocusedDictation = nil
      focusedDictationTextView = nil
      focusedDictationStorage = nil
      focusedDictationTextViewID = nil
      focusedDictationStorageID = nil
    }

    private func replaceFocusedDictationRange(
      in textView: NSTextView,
      storage: NSTextStorage,
      _ range: NSRange,
      with replacement: NSAttributedString,
      selection: NSRange
    ) {
      guard textView.textStorage === storage, NSMaxRange(range) <= storage.length else { return }
      withoutUndoRegistration(textView) {
        storage.replaceCharacters(in: range, with: replacement)
      }
      textView.setSelectedRange(selection)
    }

    private func replaceFocusedDictationUndo(
      in textView: NSTextView,
      storage: NSTextStorage,
      range: NSRange,
      replacement: NSAttributedString,
      selection: NSRange,
      inverseRange: NSRange,
      inverseReplacement: NSAttributedString,
      inverseSelection: NSRange
    ) {
      guard textView.textStorage === storage, NSMaxRange(range) <= storage.length else { return }
      replaceFocusedDictationRange(
        in: textView,
        storage: storage,
        range,
        with: replacement,
        selection: selection
      )
      textView.undoManager?.registerUndo(withTarget: self) { [weak textView, weak storage] commands in
        guard let textView, let storage else { return }
        commands.replaceFocusedDictationUndo(
          in: textView,
          storage: storage,
          range: inverseRange,
          replacement: inverseReplacement,
          selection: inverseSelection,
          inverseRange: range,
          inverseReplacement: replacement,
          inverseSelection: selection
        )
      }
      textView.didChangeText()
    }

    private func withoutUndoRegistration(_ textView: NSTextView, _ changes: () -> Void) {
      (textView as? ListAwareTextView)?.clearNoteLinkPresentation()
      let undoManager = textView.undoManager
      undoManager?.disableUndoRegistration()
      changes()
      undoManager?.enableUndoRegistration()
    }

    private func observeFocusedDictationEdits(in storage: NSTextStorage) {
      focusedDictationEditObserver = NotificationCenter.default.addObserver(
        forName: NSTextStorage.didProcessEditingNotification,
        object: storage,
        queue: nil
      ) { [weak self] notification in
        guard let storage = notification.object as? NSTextStorage else { return }
        let editedRange = storage.editedRange
        let changeInLength = storage.changeInLength
        MainActor.assumeIsolated {
          guard let self, !self.isApplyingFocusedDictationEdit,
            var transaction = self.focusedDictation
          else { return }

          if NSMaxRange(editedRange) <= transaction.provisionalRange.location {
            transaction.provisionalRange.location += changeInLength
            transaction.originalSelection.location += changeInLength
            self.focusedDictation = transaction
          }
        }
      }
    }

    private func stopObservingFocusedDictationEdits() {
      if let focusedDictationEditObserver {
        NotificationCenter.default.removeObserver(focusedDictationEditObserver)
      }
      focusedDictationEditObserver = nil
    }

  }

  extension EditorCommands: FocusedDictationEditing {
    var canBeginFocusedDictation: Bool {
      textView?.textStorage != nil
        && focusedDictation == nil
        && committedFocusedDictation == nil
    }

    func beginFocusedDictation() -> Bool {
      guard let textView, let storage = textView.textStorage, focusedDictation == nil else {
        return false
      }
      let selection = textView.selectedRange()
      guard NSMaxRange(selection) <= storage.length else { return false }
      let chartLineBreak = (textView.superview as? NativeEditorDocumentView)?.inlineCharts
        .hiddenMarkerLineEnding(endingAt: selection.location) ?? ""
      if let editor = textView as? ListAwareTextView,
        !editor.chartMetadataSurvives(selection, replacement: chartLineBreak + " ")
      { return false }
      if usesDictationReceiptHistory {
        (textView as? ListAwareTextView)?.cancelPasteOptions()
      }

      focusedDictation = FocusedDictationTransaction(
        originalSelection: selection,
        originalAttributedSelection: storage.attributedSubstring(from: selection),
        provisionalRange: selection,
        chartLineBreak: chartLineBreak
      )
      focusedDictationTextView = textView
      focusedDictationStorage = storage
      focusedDictationTextViewID = ObjectIdentifier(textView)
      focusedDictationStorageID = ObjectIdentifier(storage)
      observeFocusedDictationEdits(in: storage)
      editorSessionGeneration &+= 1
      hideFindInterface(in: textView)
      (textView.superview as? NativeEditorDocumentView)?.inlineCharts.focusedDictationStateChanged()
      (textView.superview as? NativeEditorDocumentView)?.inlineTables.focusedDictationStateChanged()
      return true
    }

    func updateFocusedDictation(provisionalText: String) {
      guard var transaction = focusedDictation else { return }
      guard let (textView, storage) = focusedDictationOrigin(), self.textView === textView,
        NSMaxRange(transaction.provisionalRange) <= storage.length
      else {
        cancelFocusedDictation()
        return
      }
      let provisional = NSMutableAttributedString(
        string: provisionalText.isEmpty ? "" : transaction.chartLineBreak + provisionalText,
        attributes: textView.typingAttributes
      )
      provisional.addAttribute(
        Self.focusedDictationAttribute,
        value: true,
        range: NSRange(location: 0, length: provisional.length)
      )
      provisional.addAttribute(
        .backgroundColor,
        value: NSColor.selectedContentBackgroundColor.withAlphaComponent(0.25),
        range: NSRange(location: 0, length: provisional.length)
      )

      isApplyingFocusedDictationEdit = true
      withoutUndoRegistration(textView) {
        storage.replaceCharacters(in: transaction.provisionalRange, with: provisional)
      }
      isApplyingFocusedDictationEdit = false
      transaction.provisionalRange.length = provisional.length
      focusedDictation = transaction
      textView.setSelectedRange(NSRange(location: NSMaxRange(transaction.provisionalRange), length: 0))
    }

    func commitFocusedDictation(text: String) -> FocusedDictationCommitReceipt? {
      commitFocusedDictation(text: text, registerNativeUndo: !usesDictationReceiptHistory)
    }

    func commitFocusedDictation(
      text: String, registerNativeUndo: Bool
    ) -> FocusedDictationCommitReceipt? {
      guard var transaction = focusedDictation else { return nil }
      guard let (textView, storage) = focusedDictationOrigin(), self.textView === textView,
        NSMaxRange(transaction.provisionalRange) <= storage.length
      else {
        cancelFocusedDictation()
        return nil
      }
      let finalText = NSMutableAttributedString(
        string: text.isEmpty ? "" : transaction.chartLineBreak + text,
        attributes: textView.typingAttributes
      )
      finalText.removeAttribute(
        Self.focusedDictationAttribute,
        range: NSRange(location: 0, length: finalText.length)
      )
      let finalRange = NSRange(location: transaction.provisionalRange.location, length: finalText.length)

      if usesDictationReceiptHistory {
        (textView as? ListAwareTextView)?.cancelPasteOptions()
        textView.breakUndoCoalescing()
      }
      isApplyingFocusedDictationEdit = true
      withoutUndoRegistration(textView) {
        storage.replaceCharacters(in: transaction.provisionalRange, with: finalText)
      }
      isApplyingFocusedDictationEdit = false
      if usesDictationReceiptHistory {
        textView.breakUndoCoalescing()
      }
      let receipt = FocusedDictationCommitReceipt(
        replacedSelection: transaction.originalSelection.length > 0
      )
      committedFocusedDictation = CommittedFocusedDictation(
        receipt: receipt,
        originalSelection: transaction.originalSelection,
        originalAttributedSelection: transaction.originalAttributedSelection,
        finalRange: finalRange,
        finalAttributedText: finalText
      )
      if registerNativeUndo {
        activeFocusedUndoReceipts.insert(receipt)
      }
      clearFocusedDictation(keepingOrigin: true)
      (textView.superview as? NativeEditorDocumentView)?.inlineTables.focusedDictationStateChanged()

      if registerNativeUndo, let undoManager = textView.undoManager {
        undoManager.beginUndoGrouping()
        transaction.undoGroupOpen = true
        let originalRange = NSRange(
          location: transaction.originalSelection.location,
          length: transaction.originalAttributedSelection.length
        )
        undoManager.registerUndo(withTarget: self) { [weak textView, weak storage] commands in
          guard let textView, let storage,
            commands.activeFocusedUndoReceipts.contains(receipt)
          else { return }
          commands.replaceFocusedDictationUndo(
            in: textView,
            storage: storage,
            range: finalRange,
            replacement: transaction.originalAttributedSelection,
            selection: transaction.originalSelection,
            inverseRange: originalRange,
            inverseReplacement: finalText,
            inverseSelection: NSRange(location: NSMaxRange(finalRange), length: 0)
          )
        }
        undoManager.setActionName("Dictation")
        undoManager.endUndoGrouping()
        transaction.undoGroupOpen = false
      }
      textView.setSelectedRange(NSRange(location: NSMaxRange(finalRange), length: 0))
      textView.didChangeText()
      return receipt
    }

    func cancelFocusedDictation() {
      guard let transaction = focusedDictation else { return }
      let document = focusedDictationTextView?.superview as? NativeEditorDocumentView
      guard let (textView, storage) = focusedDictationOrigin(),
        NSMaxRange(transaction.provisionalRange) <= storage.length
      else {
        clearFocusedDictation()
        document?.inlineCharts.focusedDictationStateChanged()
        document?.inlineTables.focusedDictationStateChanged()
        return
      }
      if usesDictationReceiptHistory {
        textView.breakUndoCoalescing()
      }
      isApplyingFocusedDictationEdit = true
      replaceFocusedDictationRange(
        in: textView,
        storage: storage,
        transaction.provisionalRange,
        with: transaction.originalAttributedSelection,
        selection: transaction.originalSelection
      )
      isApplyingFocusedDictationEdit = false
      if usesDictationReceiptHistory {
        textView.breakUndoCoalescing()
      }
      clearFocusedDictation()
      document?.inlineCharts.focusedDictationStateChanged()
      document?.inlineTables.focusedDictationStateChanged()
    }

    func rollbackCommittedFocusedDictation(
      _ receipt: FocusedDictationCommitReceipt
    ) -> Bool {
      guard let committed = committedFocusedDictation,
        committed.receipt == receipt,
        let (textView, storage) = focusedDictationOrigin(),
        NSMaxRange(committed.finalRange) <= storage.length,
        storage.attributedSubstring(from: committed.finalRange)
          .isEqual(to: committed.finalAttributedText)
      else { return false }
      activeFocusedUndoReceipts.remove(receipt)
      if usesDictationReceiptHistory {
        textView.breakUndoCoalescing()
      }
      replaceFocusedDictationRange(
        in: textView,
        storage: storage,
        committed.finalRange,
        with: committed.originalAttributedSelection,
        selection: committed.originalSelection
      )
      if usesDictationReceiptHistory {
        textView.breakUndoCoalescing()
      }
      textView.didChangeText()
      clearFocusedDictation()
      return true
    }

    func finalizeCommittedFocusedDictation(
      _ receipt: FocusedDictationCommitReceipt
    ) {
      guard committedFocusedDictation?.receipt == receipt else { return }
      clearFocusedDictation()
    }
  }

  private final class NoteTitleFieldEditor: NSTextView {
    var usesGrayscaleTextAntialiasing = false
    var photoInkHalo: NSColor? {
      didSet {
        if photoInkHalo != oldValue { needsDisplay = true }
      }
    }

    override func draw(_ dirtyRect: NSRect) {
      EditorCanvasInk.drawText(
        grayscale: usesGrayscaleTextAntialiasing,
        inkHalo: photoInkHalo
      ) {
        super.draw(dirtyRect)
      }
    }

    var history: UndoManager?
    override var undoManager: UndoManager? { history ?? super.undoManager }

    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) {}

    override func insertLineBreak(_ sender: Any?) {}

    override func insertParagraphSeparator(_ sender: Any?) {}

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
      let text: String
      if let attributed = insertString as? NSAttributedString {
        text = attributed.string
      } else if let string = insertString as? String {
        text = string
      } else {
        super.insertText(insertString, replacementRange: replacementRange)
        return
      }
      super.insertText(Self.singleLine(text), replacementRange: replacementRange)
    }

    override func readSelection(
      from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType
    ) -> Bool {
      guard let text = pasteboard.string(forType: .string) else { return false }
      insertText(text, replacementRange: selectedRange())
      return true
    }

    private static func singleLine(_ text: String) -> String {
      text.replacingOccurrences(of: "\r\n", with: "\n")
        .components(separatedBy: .newlines)
        .joined(separator: " ")
    }
  }

  private final class NoteTitleCell: NSTextFieldCell {
    var accentColor: NSColor = FleckThemeSnapshot.initial.nsColor(.focusRing) {
      didSet { updateCaretColor() }
    }
    var canvasColor: NSColor = .textBackgroundColor {
      didSet { updateCaretColor() }
    }
    var titleTextColor: NSColor = .labelColor {
      didSet { fieldEditor?.textColor = titleTextColor }
    }
    var photoInkHalo: NSColor? {
      didSet { titleFieldEditor.photoInkHalo = photoInkHalo }
    }
    let titleFieldEditor: NoteTitleFieldEditor = {
      let editor = NoteTitleFieldEditor(frame: .zero)
      editor.isFieldEditor = true
      return editor
    }()
    private weak var fieldEditor: NSTextView?
    private var originalCaretColor: NSColor?

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
      EditorCanvasInk.drawText(
        grayscale: titleFieldEditor.usesGrayscaleTextAntialiasing,
        inkHalo: photoInkHalo
      ) {
        super.drawInterior(withFrame: cellFrame, in: controlView)
      }
    }

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
      titleFieldEditor
    }

    override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
      let editor = super.setUpFieldEditorAttributes(textObj)
      if let editor = editor as? NSTextView {
        if fieldEditor !== editor {
          originalCaretColor = editor.insertionPointColor
          fieldEditor = editor
        }
        editor.textColor = titleTextColor
        updateCaretColor()
      }
      return editor
    }

    override func endEditing(_ textObj: NSText) {
      restoreCaretColor()
      super.endEditing(textObj)
    }

    func restoreCaretColor() {
      // AppKit reuses this editor for other controls in the same window.
      if let originalCaretColor {
        fieldEditor?.insertionPointColor = originalCaretColor
      }
      fieldEditor = nil
      originalCaretColor = nil
    }

    private func updateCaretColor() {
      fieldEditor?.insertionPointColor = FleckColorContrast.accessibleForeground(
        accentColor,
        against: canvasColor,
        minimumContrast: 3
      )
    }
  }

  final class NativeEditorDocumentView: NSView {
    private static let nativeTitleTextInset: CGFloat = 2

    let titleField: NSTextField
    let textView: ListAwareTextView
    lazy var inlineCharts = InlineNoteChartLayout(document: self)
    lazy var inlineTables = InlineNoteTableLayout(document: self)
    fileprivate private(set) var canvasColor: NSColor?
    private var titleTextColor: NSColor
    var photoInkHalo: NSColor? {
      didSet {
        if photoInkHalo != oldValue { applyPhotoInkHalo() }
      }
    }
    var drawsCanvasBackground = true {
      didSet {
        if drawsCanvasBackground != oldValue {
          updateCanvasColor()
          applyPhotoInkHalo()
        }
      }
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { drawsCanvasBackground }

    init(
      titleField: NSTextField,
      textView: ListAwareTextView,
      titleTextColor: NSColor = .labelColor,
      canvasColor: NSColor? = nil
    ) {
      self.titleField = titleField
      self.textView = textView
      self.titleTextColor = titleTextColor
      self.canvasColor = canvasColor
      super.init(frame: .zero)
      wantsLayer = true
      autoresizingMask = [.width]
      addSubview(titleField)
      addSubview(textView)
      updateCanvasColor()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
      updateCanvasColor()
    }

    override func beginDocument() {
      inlineTables.revealHostsForOutput()
      inlineCharts.materializePlotsForOutput()
      super.beginDocument()
    }

    override func dataWithPDF(inside rect: NSRect) -> Data {
      inlineTables.revealHostsForOutput()
      inlineCharts.materializePlotsForOutput()
      return super.dataWithPDF(inside: rect)
    }

    override func viewDidChangeEffectiveAppearance() {
      super.viewDidChangeEffectiveAppearance()
      updateCanvasColor()
      invalidateTextDrawing()
    }

    fileprivate func setGrayscaleTextAntialiasing(_ enabled: Bool) {
      guard textView.usesGrayscaleTextAntialiasing != enabled else { return }
      textView.usesGrayscaleTextAntialiasing = enabled
      (titleField.cell as? NoteTitleCell)?.titleFieldEditor.usesGrayscaleTextAntialiasing = enabled
      invalidateTextDrawing()
    }

    private func invalidateTextDrawing() {
      titleField.needsDisplay = true
      (titleField.cell as? NoteTitleCell)?.titleFieldEditor.needsDisplay = true
      textView.needsDisplay = true
    }

    func setCanvasColor(_ color: NSColor?, titleTextColor: NSColor) {
      canvasColor = color
      self.titleTextColor = titleTextColor
      updateCanvasColor()
    }

    private func updateCanvasColor() {
      var backgroundColor = NSColor.textBackgroundColor.cgColor
      var resolvedCanvasColor = NSColor.textBackgroundColor
      var resolvedTitleTextColor = titleTextColor
      effectiveAppearance.performAsCurrentDrawingAppearance {
        resolvedCanvasColor = (canvasColor ?? .textBackgroundColor)
          .usingColorSpace(.sRGB) ?? .white
        backgroundColor = resolvedCanvasColor.cgColor
        resolvedTitleTextColor = FleckColorContrast.accessibleForeground(
          titleTextColor,
          against: resolvedCanvasColor
        )
      }
      layer?.backgroundColor = drawsCanvasBackground ? backgroundColor : nil
      titleField.textColor = resolvedTitleTextColor
      (titleField.currentEditor() as? NSTextView)?.textColor = resolvedTitleTextColor
      if let titleCell = titleField.cell as? NoteTitleCell {
        titleCell.titleTextColor = resolvedTitleTextColor
        titleCell.canvasColor = resolvedCanvasColor
      }
    }

    private func applyPhotoInkHalo() {
      let halo = drawsCanvasBackground ? nil : photoInkHalo
      textView.photoInkHalo = halo
      (titleField.cell as? NoteTitleCell)?.photoInkHalo = halo
      invalidateTextDrawing()
    }

    func updateLayout(width: CGFloat, minimumHeight: CGFloat) {
      let signpostState = FleckPerformanceSignposts.signposter.beginInterval(
        FleckPerformanceSignposts.editorLayout
      )
      defer {
        FleckPerformanceSignposts.signposter.endInterval(
          FleckPerformanceSignposts.editorLayout,
          signpostState
        )
      }

      let width = max(0, width)
      let titleHeight = max(24, titleField.fittingSize.height)
      let leadingCompensation = Self.nativeTitleTextInset
      let titleFrame = NSRect(
        x: 16 - leadingCompensation,
        y: 12,
        width: max(0, width - 32 + leadingCompensation),
        height: titleHeight
      )
      if titleField.frame != titleFrame { titleField.frame = titleFrame }

      let bodyY = titleFrame.maxY
      let measurementFrame = NSRect(x: 0, y: bodyY, width: width, height: textView.frame.height)
      if textView.frame != measurementFrame { textView.frame = measurementFrame }
      let containerSize = NSSize(
        width: max(0, width - textView.textContainerInset.width * 2),
        height: .greatestFiniteMagnitude
      )
      if textView.textContainer?.containerSize != containerSize {
        textView.textContainer?.containerSize = containerSize
      }
      inlineCharts.prepare(width: containerSize.width)
      inlineTables.prepare(width: containerSize.width)
      if let textContainer = textView.textContainer,
        let layoutManager = textView.layoutManager
      {
        layoutManager.ensureLayout(for: textContainer)
      }
      let usedHeight = textView.textContainer.flatMap { textContainer -> CGFloat? in
        guard let layoutManager = textView.layoutManager else { return nil }
        let extraLineEnd = layoutManager.extraLineFragmentTextContainer === textContainer
          ? layoutManager.extraLineFragmentUsedRect.maxY : 0
        return max(layoutManager.usedRect(for: textContainer).maxY, extraLineEnd)
      } ?? 0
      let textInsets = textView.textContainerInset.height * 2
      let contentHeight = max(1, usedHeight + textInsets)
      let minimumBodyHeight = max(0, minimumHeight - bodyY - 10)
      let bodyHeight = max(contentHeight, minimumBodyHeight)
      let bodySize = NSSize(width: width, height: bodyHeight)
      if textView.frame.size != bodySize { textView.setFrameSize(bodySize) }

      var documentFrame = frame
      documentFrame.size = NSSize(
        width: width,
        height: max(minimumHeight, bodyY + bodyHeight + 10)
      )
      if frame != documentFrame { frame = documentFrame }
      inlineCharts.position()
      inlineTables.position()
    }
  }

  final class EditorScrollEdgeBlurView: NSView {
    var blurRadius: CGFloat = 0

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }

  /// Remembers the editor's vertical scroll offset for each note it shows, so a
  /// content reload or a note switch keeps the reader where they were. The
  /// memory belongs to the editor session rather than one SwiftUI view, because
  /// switching notes rebuilds the editor view and its coordinator.
  final class EditorScrollMemory {
    private var offsets: [UUID?: CGFloat] = [:]

    func offset(forNote noteID: UUID?) -> CGFloat? {
      offsets[noteID]
    }

    func remember(_ offset: CGFloat, forNote noteID: UUID?) {
      offsets[noteID] = max(0, offset)
    }
  }

  final class NativeEditorScrollView: NSScrollView {
    struct ScrollEdgeBlurBand: Equatable {
      let blurRadius: CGFloat
      let depth: CGFloat
    }

    static let scrollEdgeBlurMaximumDepth: CGFloat = 22
    static let scrollEdgeBlurMaximumRadius: CGFloat = 2
    private static let scrollEdgeBlurDepthExponent = 0.55
    private static let scrollEdgeBlurRadiusExponent = 0.7
    private static let scrollEdgeBlurDepthRatios: [CGFloat] = [1, 0.68, 0.41]
    private static let scrollEdgeBlurRadiusRatios: [CGFloat] = [1, 0.62, 0.38]
    private static let scrollEdgeRampDistance: CGFloat = 16

    static func scrollEdgeBands(forAmount amount: Double) -> [ScrollEdgeBlurBand] {
      let amount = AppPreferences.clampedScrollEdgeBlurAmount(amount)
      guard amount > 0 else { return [] }
      let depth = CGFloat(
        Double(scrollEdgeBlurMaximumDepth) * pow(amount, scrollEdgeBlurDepthExponent)
      )
      let radius = CGFloat(
        Double(scrollEdgeBlurMaximumRadius) * pow(amount, scrollEdgeBlurRadiusExponent)
      )
      return zip(scrollEdgeBlurDepthRatios, scrollEdgeBlurRadiusRatios)
        .map { depthRatio, radiusRatio in
          ScrollEdgeBlurBand(blurRadius: radius * radiusRatio, depth: depth * depthRatio)
        }
    }

    private var isLayingOutDocument = false
    private var isAnimatingReveal = false
    private var scrollEdgeBlurViews: [EditorScrollEdgeBlurView] = []
    var scrollMemory: EditorScrollMemory?
    var noteID: UUID?
    private var pendingScrollRestore: (offset: CGFloat, revealsCaret: Bool)?
    var showScrollEdgeBlur = false {
      didSet { updateScrollEdgeEffect() }
    }
    var scrollEdgeBlurAmount = AppPreferences.defaultScrollEdgeBlurAmount {
      didSet {
        guard scrollEdgeBlurAmount != oldValue else { return }
        configureScrollEdgeBands()
        updateScrollEdgeEffect()
      }
    }
    var reduceTransparency = false {
      didSet { updateScrollEdgeEffect() }
    }

    override init(frame frameRect: NSRect) {
      super.init(frame: frameRect)
      configureScrollEdgeEffect()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func tile() {
      super.tile()
      suppressFocusRingsInFindBar()
    }

    override func layout() {
      super.layout()
      suppressFocusRingsInFindBar()
      guard !isLayingOutDocument,
        let documentView = documentView as? NativeEditorDocumentView
      else {
        updateScrollEdgeEffect()
        return
      }
      isLayingOutDocument = true
      defer { isLayingOutDocument = false }
      let contentOrigin = contentView.bounds.origin
      let viewportSize = contentView.bounds.size
      documentView.updateLayout(
        width: viewportSize.width,
        minimumHeight: viewportSize.height
      )
      if let restore = pendingScrollRestore,
        hasUsableViewport(viewportSize, for: documentView)
      {
        contentView.scroll(to: scrollOrigin(restoring: restore.offset))
        if restore.revealsCaret {
          revealCaretIfHidden(in: documentView)
        }
        pendingScrollRestore = nil
      } else {
        contentView.scroll(to: contentOrigin)
      }
      reflectScrolledClipView(contentView)
      if scrollerStyle != .overlay { scrollerStyle = .overlay }
      if verticalScroller?.controlSize != .mini { verticalScroller?.controlSize = .mini }
      updateScrollEdgeEffect()
    }

    override func reflectScrolledClipView(_ cView: NSClipView) {
      super.reflectScrolledClipView(cView)
      if cView === contentView {
        updateScrollEdgeEffect()
        if pendingScrollRestore == nil {
          scrollMemory?.remember(contentView.bounds.origin.y, forNote: noteID)
        }
      }
    }

    /// Restores `offset` at the next layout pass, once the new content has been
    /// measured, so the scroll view cannot clamp against a stale content height.
    func scheduleScrollRestore(_ offset: CGFloat, revealingCaretIfNeeded: Bool) {
      pendingScrollRestore = (offset: offset, revealsCaret: revealingCaretIfNeeded)
    }

    private func scrollOrigin(restoring offset: CGFloat) -> NSPoint {
      let maximumOffset = (documentView as? NativeEditorDocumentView).map {
        max(0, $0.bounds.height - contentView.bounds.height)
      } ?? max(0, offset)
      return NSPoint(
        x: contentView.bounds.origin.x,
        y: min(max(0, offset), maximumOffset)
      )
    }

    private func revealCaretIfHidden(in documentView: NativeEditorDocumentView) {
      let textView = documentView.textView
      guard !isCaretVisible(in: textView) else { return }
      textView.scrollRangeToVisible(textView.selectedRange())
    }

    func isCaretVisible(in textView: NSTextView) -> Bool {
      let caretLocation = min(
        textView.selectedRange().location,
        (textView.string as NSString).length
      )
      guard let caret = caretRect(at: caretLocation, in: textView) else { return true }
      return contentView.bounds.contains(caret)
    }

    func revealCaret(at location: Int, in textView: NSTextView, animated: Bool = false) -> Bool {
      if isAnimatingReveal {
        // A later reveal wins: stop the animation where it stands.
        NSAnimationContext.runAnimationGroup { context in
          context.duration = 0
          contentView.animator().setBoundsOrigin(contentView.bounds.origin)
        }
        isAnimatingReveal = false
      }
      guard let caret = caretRect(at: location, in: textView) else { return false }
      let visible = contentView.bounds
      var origin = visible.origin
      if caret.minX < visible.minX {
        origin.x = caret.minX
      } else if caret.maxX > visible.maxX {
        origin.x += caret.maxX - visible.maxX
      }
      if caret.height > visible.height {
        origin.y = min(max(origin.y, caret.minY), caret.maxY - visible.height)
      } else if caret.minY < visible.minY {
        origin.y = caret.minY
      } else if caret.maxY > visible.maxY {
        origin.y += caret.maxY - visible.maxY
      }
      if origin != visible.origin {
        let proposed = NSRect(origin: origin, size: visible.size)
        let constrained = contentView.constrainBoundsRect(proposed).origin
        if constrained != visible.origin {
          if animated {
            isAnimatingReveal = true
            NSAnimationContext.runAnimationGroup { context in
              context.duration = AppMotion.revealDuration
              contentView.animator().setBoundsOrigin(constrained)
            } completionHandler: { [weak self] in
              MainActor.assumeIsolated {
                guard let self else { return }
                self.isAnimatingReveal = false
                self.reflectScrolledClipView(self.contentView)
              }
            }
          } else {
            contentView.scroll(to: constrained)
            reflectScrolledClipView(contentView)
          }
        }
      }
      return true
    }

    func caretRect(at location: Int, in textView: NSTextView) -> NSRect? {
      guard let storage = textView.textStorage,
        (0...storage.length).contains(location)
      else { return nil }
      if let window = textView.window {
        let screenRect = textView.firstRect(
          forCharacterRange: NSRange(location: location, length: 0), actualRange: nil
        )
        if screenRect.height > 0 {
          var caret = contentView.convert(window.convertFromScreen(screenRect), from: nil)
          caret.size.width = max(caret.size.width, 1)
          return caret
        }
      }
      guard let manager = textView.layoutManager, let container = textView.textContainer
      else { return nil }
      var caret: NSRect
      if location == storage.length, manager.extraLineFragmentTextContainer === container {
        caret = manager.extraLineFragmentUsedRect
        caret.origin.x += container.lineFragmentPadding
      } else {
        guard storage.length > 0 else { return nil }
        let probe = min(location, storage.length - 1)
        let glyph = manager.glyphIndexForCharacter(at: probe)
        guard glyph < manager.numberOfGlyphs else { return nil }
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        caret = manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        let count = manager.getLineFragmentInsertionPoints(
          forCharacterAt: probe, alternatePositions: false, inDisplayOrder: false,
          positions: nil, characterIndexes: nil
        )
        var positions = [CGFloat](repeating: 0, count: count)
        var characters = [Int](repeating: 0, count: count)
        _ = manager.getLineFragmentInsertionPoints(
          forCharacterAt: probe, alternatePositions: false, inDisplayOrder: false,
          positions: &positions, characterIndexes: &characters
        )
        caret.origin.x = characters.firstIndex(of: location).map { line.minX + positions[$0] }
          ?? line.minX + manager.location(forGlyphAt: glyph).x
      }
      guard caret.height > 0 else { return nil }
      caret.size.width = 1
      return contentView.convert(
        caret.offsetBy(dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y),
        from: textView
      )
    }

    func relayoutDocument() {
      needsLayout = true
      if let document = documentView as? NativeEditorDocumentView,
        !hasUsableViewport(contentView.bounds.size, for: document)
      {
        return
      }
      layoutSubtreeIfNeeded()
    }

    private func hasUsableViewport(_ size: NSSize, for document: NativeEditorDocumentView) -> Bool {
      size.width > document.textView.textContainerInset.width * 2 && size.height > 0
    }

    private func suppressFocusRingsInFindBar() {
      guard let findBarView else { return }
      suppressFocusRing(in: findBarView)
    }

    private func suppressFocusRing(in view: NSView) {
      view.focusRingType = .none
      for subview in view.subviews {
        suppressFocusRing(in: subview)
      }
    }

    private func configureScrollEdgeEffect() {
      for _ in Self.scrollEdgeBlurDepthRatios {
        let blurView = EditorScrollEdgeBlurView()
        blurView.wantsLayer = true
        blurView.layer?.masksToBounds = true
        blurView.isHidden = true
        blurView.setAccessibilityElement(false)
        blurView.setAccessibilityHidden(true)
        addSubview(blurView, positioned: .above, relativeTo: contentView)
        scrollEdgeBlurViews.append(blurView)
      }
      configureScrollEdgeBands()
      updateScrollEdgeEffect()
    }

    private func configureScrollEdgeBands() {
      let bands = Self.scrollEdgeBands(forAmount: scrollEdgeBlurAmount)
      for (index, view) in scrollEdgeBlurViews.enumerated() {
        guard index < bands.count,
          let maskImage = Self.scrollEdgeMaskImage(for: bands[index]),
          let blurFilter = CIFilter(
            name: "CIGaussianBlur",
            parameters: [kCIInputRadiusKey: bands[index].blurRadius]
          )
        else {
          view.blurRadius = 0
          view.backgroundFilters = []
          view.layer?.mask = nil
          view.isHidden = true
          continue
        }
        view.blurRadius = bands[index].blurRadius
        view.backgroundFilters = [blurFilter]
        let maskLayer = CALayer()
        maskLayer.contents = maskImage
        maskLayer.contentsGravity = .resize
        view.layer?.mask = maskLayer
      }
    }

    private func updateScrollEdgeEffect() {
      let bands = Self.scrollEdgeBands(forAmount: scrollEdgeBlurAmount)
      let viewportFrame = contentView.frame
      let documentRect = contentView.documentRect
      let scrollOffset = max(0, contentView.bounds.minY - documentRect.minY)
      let progress = min(1, scrollOffset / Self.scrollEdgeRampDistance)
      let easedProgress = Self.scrollEdgeEasedProgress(progress)
      let isVisible = showScrollEdgeBlur
        && !reduceTransparency
        && !bands.isEmpty
        && documentRect.height > contentView.bounds.height + 0.5
        && easedProgress > 0

      for (index, view) in scrollEdgeBlurViews.enumerated() {
        guard index < bands.count else {
          view.alphaValue = 0
          view.isHidden = true
          continue
        }
        let height = min(bands[index].depth, viewportFrame.height)
        view.frame = NSRect(
          x: viewportFrame.minX,
          y: viewportFrame.minY,
          width: viewportFrame.width,
          height: height
        )
        view.layer?.mask?.frame = view.bounds
        view.alphaValue = isVisible ? easedProgress : 0
        view.isHidden = !isVisible
      }
    }

    static func scrollEdgeEasedProgress(_ progress: CGFloat) -> CGFloat {
      let clamped = min(1, max(0, progress))
      return clamped * clamped * (3 - 2 * clamped)
    }

    static func scrollEdgeMaskAlpha(
      depth: CGFloat,
      band: ScrollEdgeBlurBand
    ) -> CGFloat {
      guard band.depth > 0 else { return 0 }
      return scrollEdgeEasedProgress(1 - depth / band.depth)
    }

    private static func scrollEdgeMaskImage(for band: ScrollEdgeBlurBand) -> CGImage? {
      let pixels = max(2, Int(band.depth.rounded()) + 1)
      guard
        let representation = NSBitmapImageRep(
          bitmapDataPlanes: nil,
          pixelsWide: 1,
          pixelsHigh: pixels,
          bitsPerSample: 8,
          samplesPerPixel: 4,
          hasAlpha: true,
          isPlanar: false,
          colorSpaceName: .deviceRGB,
          bitmapFormat: .alphaNonpremultiplied,
          bytesPerRow: 0,
          bitsPerPixel: 0
        ),
        let bitmapData = representation.bitmapData
      else { return nil }
      for row in 0..<pixels {
        let depth = CGFloat(row) / CGFloat(pixels - 1) * band.depth
        let alpha = scrollEdgeMaskAlpha(depth: depth, band: band)
        let bytes = bitmapData.advanced(by: row * representation.bytesPerRow)
        bytes[0] = 255
        bytes[1] = 255
        bytes[2] = 255
        bytes[3] = UInt8((alpha * 255).rounded())
      }
      let image = NSImage(size: NSSize(width: 1, height: CGFloat(pixels)))
      image.addRepresentation(representation)
      image.resizingMode = .stretch
      var proposedRect = NSRect(origin: .zero, size: image.size)
      return image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil)
    }
  }

  struct NativeRichTextEditor: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance

    let text: String
    let richTextRTF: Data?
    let noteID: UUID?
    let title: String
    let titleFontFamily: String
    let isPinned: Bool
    let usesTranslucentCanvas: Bool
    let photoInkHalo: NSColor?
    let onTitleChange: (String) -> Void
    let onTitleFocusChange: (Bool) -> Void
    let onChange: (String, Data?) -> Void
    let fontFamily: String
    let fontSize: Double
    let showScrollEdgeBlur: Bool
    let scrollEdgeBlurAmount: Double
    let reduceMotion: Bool
    let automaticLists: Bool
    let commands: EditorCommands
    let isVisible: Bool
    let liveNoteIDs: Set<UUID>
    let noteLinkTitles: [UUID: String]
    let inlineImageStore: InlineNoteImageStore?
    let onInlineImageError: ((String) -> Void)?
    let onRequestNoteLink: ((NSRange) -> Void)?
    let onOpenNoteLink: ((UUID) -> Void)?
    let onUnavailableNoteLink: (() -> Void)?
    let noteDataContext: (() -> Note?)?

    struct PresentationInputs {
      let title: String
      let titleFontFamily: String
      let fontFamily: String
      let fontSize: Double
      let palette: FleckThemePalette
      let liveNoteIDs: Set<UUID>
      var noteLinkTitles: [UUID: String] = [:]
      var noteLinkInkHex: String? = nil
      let isEnabled: Bool
      let reduceTransparency: Bool
      let showScrollEdgeBlur: Bool
      let scrollEdgeBlurAmount: Double
      let reduceMotion: Bool
      let automaticLists: Bool
      let isVisible: Bool
      let contentSize: NSSize
    }

    struct PresentationChanges {
      let contentReloaded: Bool
      let titleChanged: Bool
      let titleFontFamilyChanged: Bool
      let bodyFontChanged: Bool
      let paletteChanged: Bool
      let liveNoteIDsChanged: Bool
      let noteLinkTitlesChanged: Bool
      let isEnabledChanged: Bool
      let reduceTransparencyChanged: Bool
      let showScrollEdgeBlurChanged: Bool
      let scrollEdgeBlurAmountChanged: Bool
      let reduceMotionChanged: Bool
      let automaticListsChanged: Bool
      let visibilityChanged: Bool
      let contentSizeChanged: Bool

      init(
        previous: PresentationInputs?,
        current: PresentationInputs,
        contentReloaded: Bool
      ) {
        self.contentReloaded = contentReloaded
        titleChanged = previous.map { $0.title != current.title } ?? true
        titleFontFamilyChanged = previous.map {
          $0.titleFontFamily != current.titleFontFamily
        } ?? true
        bodyFontChanged = previous.map {
          $0.fontFamily != current.fontFamily || $0.fontSize != current.fontSize
        } ?? true
        paletteChanged = previous.map { $0.palette != current.palette } ?? true
        liveNoteIDsChanged = previous.map {
          $0.liveNoteIDs != current.liveNoteIDs
        } ?? true
        noteLinkTitlesChanged = previous.map {
          $0.noteLinkTitles != current.noteLinkTitles || $0.noteLinkInkHex != current.noteLinkInkHex
        } ?? true
        isEnabledChanged = previous.map { $0.isEnabled != current.isEnabled } ?? true
        reduceTransparencyChanged = previous.map {
          $0.reduceTransparency != current.reduceTransparency
        } ?? true
        showScrollEdgeBlurChanged = previous.map {
          $0.showScrollEdgeBlur != current.showScrollEdgeBlur
        } ?? true
        scrollEdgeBlurAmountChanged = previous.map {
          $0.scrollEdgeBlurAmount != current.scrollEdgeBlurAmount
        } ?? true
        reduceMotionChanged = previous.map { $0.reduceMotion != current.reduceMotion } ?? true
        automaticListsChanged = previous.map {
          $0.automaticLists != current.automaticLists
        } ?? true
        visibilityChanged = previous.map { $0.isVisible != current.isVisible } ?? true
        contentSizeChanged = previous.map { $0.contentSize != current.contentSize } ?? true
      }

      var shouldRefreshBaseAppearance: Bool {
        contentReloaded || paletteChanged
      }

      var shouldRefreshNoteLinks: Bool {
        contentReloaded || paletteChanged || liveNoteIDsChanged || noteLinkTitlesChanged
      }

      var shouldUpdateTypingFont: Bool {
        !contentReloaded && bodyFontChanged
      }

      var shouldRelayoutDocument: Bool {
        contentReloaded || titleChanged || titleFontFamilyChanged || bodyFontChanged
          || automaticListsChanged || contentSizeChanged
      }
    }

    init(
      text: String,
      richTextRTF: Data?,
      noteID: UUID? = nil,
      title: String = "",
      titleFontFamily: String? = nil,
      isPinned: Bool = false,
      usesTranslucentCanvas: Bool = false,
      photoInkHalo: NSColor? = nil,
      onTitleChange: @escaping (String) -> Void = { _ in },
      onTitleFocusChange: @escaping (Bool) -> Void = { _ in },
      onChange: @escaping (String, Data?) -> Void,
      fontFamily: String,
      fontSize: Double,
      textColorHex: String? = nil,
      backgroundColorHex: String? = nil,
      accentColorHex: String = AppPreferences.defaultAccentHex,
      showScrollEdgeBlur: Bool = false,
      scrollEdgeBlurAmount: Double = AppPreferences.defaultScrollEdgeBlurAmount,
      reduceMotion: Bool,
      automaticLists: Bool,
      commands: EditorCommands,
      isVisible: Bool = true,
      liveNoteIDs: Set<UUID> = [],
      noteLinkTitles: [UUID: String] = [:],
      inlineImageStore: InlineNoteImageStore? = nil,
      onInlineImageError: ((String) -> Void)? = nil,
      onRequestNoteLink: ((NSRange) -> Void)? = nil,
      onOpenNoteLink: ((UUID) -> Void)? = nil,
      onUnavailableNoteLink: (() -> Void)? = nil,
      noteDataContext: (() -> Note?)? = nil
    ) {
      self.text = text
      self.richTextRTF = richTextRTF
      self.noteID = noteID
      self.title = title
      self.titleFontFamily = titleFontFamily ?? fontFamily
      self.isPinned = isPinned
      self.usesTranslucentCanvas = usesTranslucentCanvas
      self.photoInkHalo = photoInkHalo
      self.onTitleChange = onTitleChange
      self.onTitleFocusChange = onTitleFocusChange
      self.onChange = onChange
      self.fontFamily = fontFamily
      self.fontSize = fontSize
      self.showScrollEdgeBlur = showScrollEdgeBlur
      self.scrollEdgeBlurAmount = scrollEdgeBlurAmount
      self.reduceMotion = reduceMotion
      self.automaticLists = automaticLists
      self.commands = commands
      self.isVisible = isVisible
      self.liveNoteIDs = liveNoteIDs
      self.noteLinkTitles = noteLinkTitles
      self.inlineImageStore = inlineImageStore
      self.onInlineImageError = onInlineImageError
      self.onRequestNoteLink = onRequestNoteLink
      self.onOpenNoteLink = onOpenNoteLink
      self.onUnavailableNoteLink = onUnavailableNoteLink
      self.noteDataContext = noteDataContext
    }

    private func presentationInputs(for contentSize: NSSize) -> PresentationInputs {
      PresentationInputs(
        title: title,
        titleFontFamily: titleFontFamily,
        fontFamily: fontFamily,
        fontSize: fontSize,
        palette: theme.palette,
        liveNoteIDs: liveNoteIDs,
        noteLinkTitles: noteLinkTitles,
        noteLinkInkHex: theme.noteLinkInkHex,
        isEnabled: isEnabled,
        reduceTransparency: reduceTransparency,
        showScrollEdgeBlur: showScrollEdgeBlur,
        scrollEdgeBlurAmount: scrollEdgeBlurAmount,
        reduceMotion: reduceMotion,
        automaticLists: automaticLists,
        isVisible: isVisible,
        contentSize: contentSize
      )
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
      let signpostState = FleckPerformanceSignposts.signposter.beginInterval(
        FleckPerformanceSignposts.editorMount
      )
      defer {
        FleckPerformanceSignposts.signposter.endInterval(
          FleckPerformanceSignposts.editorMount,
          signpostState
        )
      }

      let rememberedScrollOffset = commands.scrollMemory.offset(forNote: noteID) ?? 0
      let scrollView = NativeEditorScrollView()
      scrollView.focusRingType = .none
      scrollView.hasVerticalScroller = true
      scrollView.drawsBackground = false
      scrollView.autohidesScrollers = true
      scrollView.showScrollEdgeBlur = showScrollEdgeBlur
      scrollView.scrollEdgeBlurAmount = scrollEdgeBlurAmount
      scrollView.reduceTransparency = reduceTransparency

      let titleField = NSTextField()
      let titleCell = NoteTitleCell(textCell: "")
      titleCell.accentColor = theme.nsColor(.focusRing)
      titleField.cell = titleCell
      titleField.placeholderString = "Note title"
      titleField.stringValue = title
      titleField.isEditable = true
      titleField.isSelectable = true
      titleField.isEnabled = isEnabled
      titleField.isBordered = false
      titleField.drawsBackground = false
      titleField.focusRingType = .none
      titleField.font = EditorTypography.titleNSFont(family: titleFontFamily)
      let titleTextColor = theme.nsColor(.textPrimary)
      titleField.textColor = titleTextColor
      titleField.usesSingleLineMode = false
      titleField.cell?.wraps = false
      titleField.cell?.isScrollable = true
      titleField.maximumNumberOfLines = 1
      titleField.cell?.lineBreakMode = .byTruncatingTail
      titleField.setAccessibilityLabel("Note title")
      titleField.setAccessibilityElement(isEnabled)
      titleField.delegate = context.coordinator
      titleCell.titleFieldEditor.history = context.coordinator.history

      let textView = ListAwareTextView(frame: .zero)
      textView.delegate = context.coordinator
      textView.focusRingType = .none
      textView.isRichText = true
      textView.isEditable = isEnabled
      textView.isSelectable = isEnabled
      textView.importsGraphics = false
      textView.inlineImageStore = inlineImageStore
      textView.onInlineImageError = onInlineImageError
      textView.allowsUndo = true
      textView.isAutomaticSpellingCorrectionEnabled = true
      textView.isContinuousSpellCheckingEnabled = true
      textView.usesFindBar = true
      textView.isIncrementalSearchingEnabled = true
      textView.drawsBackground = false
      textView.textContainerInset = NSSize(width: 16, height: 8)
      textView.textContainer?.lineFragmentPadding = 0
      textView.isVerticallyResizable = true
      textView.isHorizontallyResizable = false
      textView.minSize = .zero
      textView.maxSize = NSSize(
        width: CGFloat.greatestFiniteMagnitude,
        height: CGFloat.greatestFiniteMagnitude
      )
      textView.autoresizingMask = []
      textView.textContainer?.widthTracksTextView = true
      textView.textContainer?.heightTracksTextView = false
      textView.textContainer?.containerSize = NSSize(
        width: 0,
        height: CGFloat.greatestFiniteMagnitude
      )
      textView.setAccessibilityLabel("Note body")
      let documentView = NativeEditorDocumentView(
        titleField: titleField,
        textView: textView,
        titleTextColor: titleTextColor
      )
      scrollView.documentView = documentView
      loadContent(into: textView)
      textView.automaticLists = automaticLists
      textView.checklistAccentColor = theme.nsColor(.accent)
      textView.checklistSecondaryColor = theme.nsColor(.textSecondary)
      textView.noteLinkWarningColor = theme.nsColor(.warning)
      textView.reduceMotion = reduceMotion
      applyColors(to: textView)
      Self.applyAccentAppearance(to: textView, palette: theme.palette)
      configureNoteLinks(on: textView)
      documentView.setCanvasColor(theme.nsColor(.editorOpaque), titleTextColor: titleTextColor)
      documentView.drawsCanvasBackground = !usesTranslucentCanvas
      documentView.photoInkHalo = usesTranslucentCanvas ? photoInkHalo : nil
      documentView.setGrayscaleTextAntialiasing(true)
      _ = updateInlineNoteData(in: documentView, source: text)
      documentView.autoresizingMask = [.width]
      scrollView.scheduleScrollRestore(rememberedScrollOffset, revealingCaretIfNeeded: false)
      scrollView.scrollMemory = commands.scrollMemory
      scrollView.noteID = noteID
      context.coordinator.scrollView = scrollView
      context.coordinator.attachedCommands = commands
      if isVisible {
        commands.configureBodyDefaults(family: fontFamily, size: fontSize)
        commands.textView = textView
        commands.refreshFormattingState()
      }
      scrollView.relayoutDocument()
      scrollView.reflectScrolledClipView(scrollView.contentView)
      context.coordinator.presentationInputs = presentationInputs(
        for: scrollView.contentView.bounds.size
      )
      return scrollView
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
      guard let documentView = nsView.documentView as? NativeEditorDocumentView else { return }
      let textView = documentView.textView
      let commands = coordinator.parent.commands
      (documentView.titleField.cell as? NoteTitleCell)?.restoreCaretColor()
      documentView.titleField.delegate = nil
      textView.clearNoteLinkPresentation()
      textView.onRequestNoteLink = nil
      textView.onOpenNoteLink = nil
      textView.onUnavailableNoteLink = nil
      textView.closeWebLinkCard()
      textView.webLinkNote = nil
      textView.webLinkCommands = nil
      textView.cancelDeferredHistoryPresentation()
      textView.clearExpectedDictationBodies()
      textView.clearDictationMarkerTargets()
      textView.delegate = nil
      if textView.layoutManager?.delegate === textView {
        textView.layoutManager?.delegate = nil
      }
      coordinator.history.removeAllActions()
      let undoManager = textView.undoManager
      undoManager?.removeAllActions(withTarget: textView)
      if let storage = textView.textStorage {
        undoManager?.removeAllActions(withTarget: storage)
      }
      coordinator.scrollView = nil
      if commands.textView === textView {
        commands.textView = nil
      }
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
      guard let scrollView = scrollView as? NativeEditorScrollView,
        let documentView = scrollView.documentView as? NativeEditorDocumentView
      else { return }
      documentView.drawsCanvasBackground = !usesTranslucentCanvas
      documentView.photoInkHalo = usesTranslucentCanvas ? photoInkHalo : nil
      documentView.setGrayscaleTextAntialiasing(true)
      let textView = documentView.textView
      if textView.drawsBackground {
        textView.drawsBackground = false
      }
      let coordinator = context.coordinator
      if coordinator.parent.noteID != noteID || coordinator.parent.commands !== commands {
        textView.cancelDeferredHistoryPresentation()
      }
      if coordinator.parent.noteID != noteID {
        textView.clearExpectedDictationBodies()
      }
      coordinator.parent = self
      coordinator.scrollView = scrollView
      let currentInputs = presentationInputs(for: scrollView.contentView.bounds.size)
      let commandsChanged = coordinator.attachedCommands !== commands
      let reloadedContent = applyExternalContentIfNeeded(
        to: textView,
        coordinator: coordinator
      )
      let noteChanged = scrollView.noteID != noteID
      if noteChanged {
        scrollView.noteID = noteID
        scrollView.scheduleScrollRestore(
          commands.scrollMemory.offset(forNote: noteID) ?? 0,
          revealingCaretIfNeeded: false
        )
      }
      let changes = PresentationChanges(
        previous: coordinator.presentationInputs,
        current: currentInputs,
        contentReloaded: reloadedContent
      )
      if changes.reduceTransparencyChanged {
        scrollView.reduceTransparency = reduceTransparency
      }
      if changes.showScrollEdgeBlurChanged {
        scrollView.showScrollEdgeBlur = showScrollEdgeBlur
      }
      if changes.scrollEdgeBlurAmountChanged {
        scrollView.scrollEdgeBlurAmount = scrollEdgeBlurAmount
      }
      if isVisible {
        if commandsChanged || changes.bodyFontChanged || changes.visibilityChanged {
          commands.configureBodyDefaults(family: fontFamily, size: fontSize)
        }
        if commands.textView !== textView {
          commands.textView = textView
        }
      }
      coordinator.attachedCommands = commands
      if changes.automaticListsChanged {
        textView.automaticLists = automaticLists
      }
      if changes.isEnabledChanged {
        textView.isEditable = isEnabled
        textView.isSelectable = isEnabled
        documentView.titleField.isEnabled = isEnabled
        documentView.titleField.setAccessibilityElement(isEnabled)
      }
      if changes.paletteChanged {
        textView.checklistAccentColor = theme.nsColor(.accent)
        textView.checklistSecondaryColor = theme.nsColor(.textSecondary)
        textView.noteLinkWarningColor = theme.nsColor(.warning)
        (documentView.titleField.cell as? NoteTitleCell)?.accentColor = theme.nsColor(
          .focusRing
        )
        documentView.setCanvasColor(
          theme.nsColor(.editorOpaque),
          titleTextColor: theme.nsColor(.textPrimary)
        )
        Self.applyAccentAppearance(to: textView, palette: theme.palette)
      }
      if changes.reduceMotionChanged {
        textView.reduceMotion = reduceMotion
      }
      if changes.titleFontFamilyChanged {
        documentView.titleField.font = EditorTypography.titleNSFont(family: titleFontFamily)
      }
      if documentView.titleField.stringValue != title {
        documentView.titleField.stringValue = title
      }
      if changes.shouldRefreshBaseAppearance {
        applyColors(to: textView)
      }
      configureNoteLinks(on: textView, refresh: changes.shouldRefreshNoteLinks)
      if changes.shouldUpdateTypingFont {
        applyTypingFont(to: textView)
      }
      let inlineDataChanged = updateInlineNoteData(
        in: documentView, source: coordinator.text, remap: reloadedContent || commandsChanged
      )
      if changes.shouldRelayoutDocument || noteChanged || inlineDataChanged {
        scrollView.relayoutDocument()
      }
      coordinator.presentationInputs = currentInputs
    }

    @discardableResult
    private func updateInlineNoteData(
      in document: NativeEditorDocumentView, source: String, remap: Bool = false,
      usesLocalEditCoordinates: Bool = false
    ) -> Bool {
      guard let noteDataContext else { return false }
      var source = source
      if document.inlineCharts.hasHiddenCharacters || document.inlineTables.hasHiddenCharacters {
        source = inlineNativeSource(source)
      } else {
        source.makeContiguousUTF8()
      }
      let chartsChanged = document.inlineCharts.update(
        source: source, theme: theme, appearance: chromeAppearance,
        isVisible: isVisible, isEnabled: isEnabled, reduceMotion: reduceMotion, remap: remap,
        commands: commands, currentNote: noteDataContext
      )
      let tablesChanged = document.inlineTables.update(
        noteID: noteID, source: source, theme: theme, appearance: chromeAppearance,
        isVisible: isVisible, isEnabled: isEnabled, remap: remap,
        usesLocalEditCoordinates: usesLocalEditCoordinates,
        commands: commands, currentNote: noteDataContext
      )
      return chartsChanged || tablesChanged
    }

    private func configureNoteLinks(on textView: ListAwareTextView, refresh: Bool = true) {
      textView.onRequestNoteLink = onRequestNoteLink
      textView.onOpenNoteLink = onOpenNoteLink
      textView.onUnavailableNoteLink = onUnavailableNoteLink
      textView.webLinkNote = isVisible && isEnabled ? noteDataContext : nil
      textView.webLinkCommands = commands
      if !isVisible || !isEnabled || textView.webLinkTheme != theme {
        textView.closeWebLinkCard()
      }
      textView.webLinkTheme = theme
      let linkInk = theme.nsColor(.link)
      if textView.linkTextAttributes?[.foregroundColor] as? NSColor != linkInk {
        textView.linkTextAttributes = [
          .foregroundColor: linkInk,
          .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
      }
      if refresh {
        textView.refreshNoteLinks(
          accentColorHex: theme.noteLinkInkHex,
          liveNoteIDs: liveNoteIDs,
          noteLinkTitles: noteLinkTitles
        )
      }
    }

    @discardableResult
    func applyExternalContentIfNeeded(
      to textView: NSTextView,
      coordinator: Coordinator
    ) -> Bool {
      let editor = textView as? ListAwareTextView
      let isDictationReceiptPublication = editor?.consumeExpectedDictationPublication(text) == true
      if editorTextExactlyMatches(coordinator.text, text),
        coordinator.richTextRTF == richTextRTF
      {
        coordinator.lastModelText = text
        coordinator.lastModelRichTextRTF = richTextRTF
        return false
      }
      if !isDictationReceiptPublication, coordinator.hasPendingLocalEdit,
        editorTextExactlyMatches(coordinator.lastModelText, text),
        coordinator.lastModelRichTextRTF == richTextRTF
      {
        return false
      }
      let modelChanged =
        !editorTextExactlyMatches(coordinator.lastModelText, text)
        || coordinator.lastModelRichTextRTF != richTextRTF
      if modelChanged, commands.isFocusedDictationActive {
        commands.cancelFocusedDictation()
      }
      guard !commands.isFocusedDictationActive,
        isDictationReceiptPublication || modelChanged || !editorTextExactlyMatches(textView.string, text)
      else { return false }
      editor?.imagePasteTask?.cancel()
      let scrollView = textView.enclosingScrollView as? NativeEditorScrollView
      let scrollOffset = scrollView?.contentView.bounds.origin.y
      let caretWasVisible = scrollView?.isCaretVisible(in: textView) ?? false
      coordinator.isApplyingExternalContent = true
      editor?.setApplyingExternalContent(true)
      defer {
        coordinator.isApplyingExternalContent = false
        coordinator.text = text
        coordinator.richTextRTF = richTextRTF
        coordinator.lastModelText = text
        coordinator.lastModelRichTextRTF = richTextRTF
        if let scrollView, let scrollOffset, scrollView.noteID == noteID {
          scrollView.scheduleScrollRestore(
            scrollOffset,
            revealingCaretIfNeeded: caretWasVisible
          )
        }
        editor?.setApplyingExternalContent(false)
      }
      let content = resolvedContent()
      // A dictation's new wording takes the place of its insertion's undo step, so one Undo removes it. With no
      // step to take over, it is loaded without one.
      let rewords = editor?.rewordsNextExternalEdit == true
      editor?.rewordsNextExternalEdit = false
      let cursor = textView.selectedRange()
      let afterCursor = (textView.string as NSString).substring(from: cursor.location)
      let takesOver =
        !isDictationReceiptPublication && rewords && editor?.undoLastProgrammaticEdit() == true
      if let editor,
        !isDictationReceiptPublication,
        !rewords || takesOver,
        scrollView == nil || scrollView?.noteID == noteID,
        let edit = contiguousProgrammaticEdit(for: editor, content: content),
        editor.applyProgrammaticEdit(
          range: edit.range,
          replacement: edit.replacement,
          actionName: "Agent Edit"
        )
      {
        if takesOver {
          // A selection below the rewording stays with its words.
          let updated = editor.string as NSString
          let location =
            afterCursor.isEmpty || updated.hasSuffix(afterCursor)
            ? updated.length - afterCursor.utf16.count : min(cursor.location, updated.length)
          editor.setSelectedRange(
            NSRange(location: location, length: min(cursor.length, updated.length - location)))
        }
        return true
      }
      editor?.clearNoteLinkPresentation()
      editor?.cancelPasteOptions()
      let current = NSAttributedString(attributedString: textView.textStorage ?? NSTextStorage())
      let currentSource = InlineNoteImageProjection.expanded(current)
      let sourceSelection = InlineNoteImageProjection.sourceRange(
        forDisplayRange: textView.selectedRange(),
        in: current
      )
      let remappedSourceSelection = canonicalTextReplacements(
        from: currentSource.string,
        to: text
      ).map { canonicalSelection(sourceSelection, applying: $0) } ?? sourceSelection
      if isDictationReceiptPublication {
        editor?.breakUndoCoalescing()
      }
      loadContent(content, into: textView)
      // A reload leaves no step to take over, and the insertion's old one no longer fits the text.
      if rewords && !isDictationReceiptPublication { textView.undoManager?.removeAllActions() }
      let reloaded = NSAttributedString(attributedString: textView.textStorage ?? NSTextStorage())
      let sourceLocation = min(remappedSourceSelection.location, text.utf16.count)
      let clampedSourceSelection = NSRange(
        location: sourceLocation,
        length: min(remappedSourceSelection.length, text.utf16.count - sourceLocation)
      )
      textView.setSelectedRange(
        InlineNoteImageProjection.displayRange(
          forSourceRange: clampedSourceSelection,
          in: reloaded
        )
      )
      if isDictationReceiptPublication {
        editor?.breakUndoCoalescing()
      }
      return true
    }

    private struct ResolvedContent {
      let attributedString: NSAttributedString
      let usesRichText: Bool
    }

    /// Resolves the content `loadContent(into:)` would install for the current
    /// model values, without touching a text view.
    private func resolvedContent() -> ResolvedContent {
      let source: NSAttributedString
      let usesRichText: Bool
      if let richTextRTF,
        let attributed = try? NoteRichTextCodec.decode(richTextRTF),
        let canonical = canonicalAttributedText(attributed)
      {
        source = canonical
        usesRichText = true
      } else {
        let plain = NSMutableAttributedString(string: text)
        if plain.length > 0 {
          plain.addAttributes(
            EditorTypography.defaultAttributes(family: fontFamily, size: fontSize),
            range: NSRange(location: 0, length: plain.length)
          )
        }
        source = plain
        usesRichText = false
      }
      return ResolvedContent(
        attributedString: inlineImageStore?.projectedContent(from: source) ?? source,
        usesRichText: usesRichText
      )
    }

    /// A model change that is one contiguous edit over a note that is otherwise
    /// unchanged is applied in place, so it becomes a single undo step instead of
    /// a reload. Whole-note rewrites and image-bearing content keep the reload.
    private func contiguousProgrammaticEdit(
      for editor: ListAwareTextView,
      content: ResolvedContent
    ) -> (range: NSRange, replacement: NSAttributedString)? {
      guard let storage = editor.textStorage else { return nil }
      let target = content.attributedString
      guard !target.containsAttachments, !storage.containsAttachments else { return nil }
      // Canonically equivalent text needs the reload's UTF-16 selection mapping,
      // including selections inside a decomposed character sequence.
      guard storage.string != target.string else { return nil }
      let current = storage.string as NSString
      let updated = target.string as NSString
      let sharedLimit = min(current.length, updated.length)
      var prefix = 0
      while prefix < sharedLimit,
        current.character(at: prefix) == updated.character(at: prefix)
      {
        prefix += 1
      }
      var suffix = 0
      while suffix < sharedLimit - prefix,
        current.character(at: current.length - 1 - suffix)
          == updated.character(at: updated.length - 1 - suffix)
      {
        suffix += 1
      }
      while prefix > 0,
        !editor.isSafeEditBoundary(prefix, in: current)
          || !editor.isSafeEditBoundary(prefix, in: updated)
      {
        prefix -= 1
      }
      while suffix > 0,
        !editor.isSafeEditBoundary(current.length - suffix, in: current)
          || !editor.isSafeEditBoundary(updated.length - suffix, in: updated)
      {
        suffix -= 1
      }
      guard prefix + suffix > 0,
        (prefix + suffix) * 2 >= max(current.length, updated.length)
      else { return nil }
      if content.usesRichText {
        let prefixRange = NSRange(location: 0, length: prefix)
        let currentSuffix = NSRange(location: current.length - suffix, length: suffix)
        let targetSuffix = NSRange(location: updated.length - suffix, length: suffix)
        guard attributesMatch(
          storage, in: prefixRange, target, in: prefixRange
        ), attributesMatch(
          storage, in: currentSuffix, target, in: targetSuffix
        ) else { return nil }
      }
      let range = NSRange(location: prefix, length: current.length - prefix - suffix)
      let replacement = target.attributedSubstring(
        from: NSRange(location: prefix, length: updated.length - prefix - suffix)
      )
      guard range.length > 0 || replacement.length > 0 else { return nil }
      return (range, replacement)
    }

    /// Text in these ranges already matches. Compare attribute runs without
    /// copying the unchanged parts of the note into attributed substrings.
    private func attributesMatch(
      _ current: NSAttributedString,
      in currentRange: NSRange,
      _ target: NSAttributedString,
      in targetRange: NSRange
    ) -> Bool {
      var offset = 0
      while offset < currentRange.length {
        var currentRun = NSRange()
        var targetRun = NSRange()
        let currentAttributes = current.attributes(
          at: currentRange.location + offset,
          effectiveRange: &currentRun
        )
        let targetAttributes = target.attributes(
          at: targetRange.location + offset,
          effectiveRange: &targetRun
        )
        guard NSDictionary(dictionary: currentAttributes).isEqual(to: targetAttributes) else {
          return false
        }
        offset = min(
          NSMaxRange(currentRun) - currentRange.location,
          NSMaxRange(targetRun) - targetRange.location
        )
      }
      return true
    }

    private func loadContent(into textView: NSTextView) {
      loadContent(resolvedContent(), into: textView)
    }

    private func loadContent(_ content: ResolvedContent, into textView: NSTextView) {
      if content.usesRichText {
        if let storage = textView.textStorage {
          storage.beginEditing()
          storage.setAttributedString(content.attributedString)
          if let listView = textView as? ListAwareTextView {
            listView.configuredBodyFontFamily = fontFamily
            listView.configuredBodyFontSize = fontSize
            listView.normalizeListMarkerFonts()
            listView.migrateLegacyTypography(family: fontFamily, size: fontSize)
          }
          storage.endEditing()
        }
        applyTypingFont(to: textView, normalizeListMarkers: false)
      } else {
        textView.textStorage?.setAttributedString(content.attributedString)
        applyDefaultFont(to: textView)
      }
    }

    private func canonicalAttributedText(
      _ attributed: NSAttributedString
    ) -> NSAttributedString? {
      guard let replacements = canonicalTextReplacements(
        from: attributed.string,
        to: text
      ) else { return nil }
      if replacements.isEmpty { return attributed }
      let result = NSMutableAttributedString(attributedString: attributed)
      for (range, replacement) in replacements.reversed() {
        result.replaceCharacters(in: range, with: replacement)
      }
      return editorTextExactlyMatches(result.string, text) ? result : nil
    }

    private func canonicalTextReplacements(
      from source: String,
      to target: String
    ) -> [(range: NSRange, replacement: String)]? {
      if editorTextExactlyMatches(source, target) { return [] }
      guard source == target else { return nil }
      var replacements: [(range: NSRange, replacement: String)] = []
      var sourceLocation = 0
      for (sourceCharacter, targetCharacter) in zip(source, target) {
        let sourceText = String(sourceCharacter)
        let targetText = String(targetCharacter)
        let sourceLength = sourceText.utf16.count
        if !editorTextExactlyMatches(sourceText, targetText) {
          replacements.append((
            NSRange(location: sourceLocation, length: sourceLength),
            targetText
          ))
        }
        sourceLocation += sourceLength
      }
      return replacements
    }

    private func canonicalSelection(
      _ selection: NSRange,
      applying replacements: [(range: NSRange, replacement: String)]
    ) -> NSRange {
      let start = canonicalLocation(
        selection.location,
        applying: replacements,
        towardEnd: false
      )
      guard selection.length > 0 else {
        return NSRange(location: start, length: 0)
      }
      let end = canonicalLocation(
        NSMaxRange(selection),
        applying: replacements,
        towardEnd: true
      )
      return NSRange(location: start, length: max(0, end - start))
    }

    private func canonicalLocation(
      _ location: Int,
      applying replacements: [(range: NSRange, replacement: String)],
      towardEnd: Bool
    ) -> Int {
      var delta = 0
      for (range, replacement) in replacements {
        let replacementStart = range.location + delta
        let replacementEnd = replacementStart + replacement.utf16.count
        if location < range.location { break }
        if location == range.location { return replacementStart }
        if location < NSMaxRange(range) {
          return towardEnd ? replacementEnd : replacementStart
        }
        if location == NSMaxRange(range) { return replacementEnd }
        delta += replacement.utf16.count - range.length
      }
      return location + delta
    }

    private func configuredFont() -> NSFont {
      EditorTypography.bodyFont(
        family: fontFamily,
        size: fontSize
      )
    }

    private func applyColors(to textView: NSTextView) {
      Self.applyAppearance(
        to: textView, palette: theme.palette, drawsBackground: false
      )
    }

    static func applyAppearance(
      to textView: NSTextView, palette: FleckThemePalette, drawsBackground: Bool = true
    ) {
      (textView as? ListAwareTextView)?.clearNoteLinkPresentation()
      let background = NSColor(hex: palette[.editorOpaque])!
      textView.drawsBackground = drawsBackground
      textView.backgroundColor = background
      applyDefaultForegroundColor(NSColor(hex: palette[.textPrimary])!, to: textView)
    }

    static func applyAppearance(
      to textView: NSTextView,
      textColorHex: String?,
      backgroundColorHex: String?
    ) {
      (textView as? ListAwareTextView)?.clearNoteLinkPresentation()
      if let background = NSColor(hex: backgroundColorHex) {
        textView.drawsBackground = true
        textView.backgroundColor = background
      } else {
        textView.drawsBackground = false
        textView.backgroundColor = .textBackgroundColor
      }
      let defaultForeground = backgroundColorHex == nil
        ? NSColor.textColor
        : FleckColorContrast.accessibleForeground(
          .textColor,
          against: EditorCanvasInk.canvasColor(for: textView)
        )
      applyDefaultForegroundColor(NSColor(hex: textColorHex) ?? defaultForeground, to: textView)
    }

    static func applyAccentAppearance(to textView: NSTextView, accentColorHex: String) {
      let accent = NSColor(hex: accentColorHex) ?? .controlAccentColor
      let canvasColor = EditorCanvasInk.canvasColor(for: textView)
      textView.insertionPointColor = FleckColorContrast.accessibleForeground(
        accent,
        against: canvasColor,
        minimumContrast: 3
      )
      let selectionColor = accent.withAlphaComponent(0.35)
      let selectionCanvas = FleckColorContrast.composite(selectionColor, over: canvasColor)
      var selectionAttributes = textView.selectedTextAttributes
      selectionAttributes[.backgroundColor] = selectionColor
      selectionAttributes[.foregroundColor] = FleckColorContrast.accessibleForeground(
        accent,
        against: selectionCanvas
      )
      textView.selectedTextAttributes = selectionAttributes
    }

    static func applyAccentAppearance(to textView: NSTextView, palette: FleckThemePalette) {
      textView.insertionPointColor = NSColor(hex: palette[.focusRing])!
      var selectionAttributes = textView.selectedTextAttributes
      selectionAttributes[.backgroundColor] = NSColor(hex: palette[.selectionFill])!
      selectionAttributes[.foregroundColor] = NSColor(hex: palette[.selectionText])!
      textView.selectedTextAttributes = selectionAttributes
    }

    private static func applyDefaultForegroundColor(
      _ color: NSColor, to textView: NSTextView, dirtyRange: NSRange? = nil
    ) {
      let listView = textView as? ListAwareTextView
      guard let storage = textView.textStorage, let layoutManager = textView.layoutManager else {
        listView?.defaultInkColor = color
        return
      }
      if dirtyRange == nil || listView?.defaultInkColor != color {
        listView?.defaultInkColor = color
      }
      listView?.resetDefaultInkEdits(in: storage)
      let range = dirtyRange ?? NSRange(location: 0, length: storage.length)
      guard range.length > 0 else { return }
      layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
      storage.enumerateAttribute(.foregroundColor, in: range) { value, subrange, _ in
        let foregroundColor = value as? NSColor
        guard foregroundColor == nil || foregroundColor?.isEqual(NSColor.textColor) == true else {
          return
        }
        layoutManager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: subrange)
      }
    }

    private func applyTypingFont(to textView: NSTextView, normalizeListMarkers: Bool = true) {
      if let listView = textView as? ListAwareTextView {
        listView.configuredBodyFontFamily = fontFamily
        listView.configuredBodyFontSize = fontSize
      }
      var attributes = textView.typingAttributes
      attributes.merge(
        EditorTypography.defaultAttributes(
          family: fontFamily,
          size: fontSize
        ),
        uniquingKeysWith: { _, new in new }
      )
      textView.typingAttributes = attributes
      guard normalizeListMarkers,
        let listView = textView as? ListAwareTextView, listView.textStorage?.length ?? 0 > 0
      else { return }
      listView.normalizeListMarkerFonts()
    }

    private func applyDefaultFont(to textView: NSTextView) {
      let font = configuredFont()
      textView.font = font
      if let storage = textView.textStorage, storage.length > 0 {
        storage.addAttributes(
          EditorTypography.defaultAttributes(
            family: fontFamily,
            size: fontSize
          ),
          range: NSRange(location: 0, length: storage.length)
        )
      }
      applyTypingFont(to: textView)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, NSTextFieldDelegate {
      var parent: NativeRichTextEditor
      let history: UndoManager = NoteUndoManager()
      fileprivate weak var scrollView: NativeEditorScrollView?
      var presentationInputs: NativeRichTextEditor.PresentationInputs?
      weak var attachedCommands: EditorCommands?
      var text: String
      var richTextRTF: Data?
      var lastModelText: String
      var lastModelRichTextRTF: Data?
      fileprivate var isApplyingExternalContent = false
      private var lastReportedNoteLinkTrigger: (text: String, range: NSRange)?
      var hasPendingLocalEdit: Bool {
        !editorTextExactlyMatches(text, lastModelText)
          || richTextRTF != lastModelRichTextRTF
      }
      @MainActor
      init(parent: NativeRichTextEditor) {
        self.parent = parent
        text = parent.text
        richTextRTF = parent.richTextRTF
        lastModelText = parent.text
        lastModelRichTextRTF = parent.richTextRTF
      }

      fileprivate func refreshEditedBaseInk(in textView: NSTextView, allowDirtyInk: Bool) {
        let linkTextView = textView as? ListAwareTextView
        if allowDirtyInk, let linkTextView, !linkTextView.hasRangeBoundInkPresentation,
          !parent.commands.isFocusedDictationActive,
          let dirtyRange = linkTextView.defaultInkDirtyParagraphs(),
          let foreground = NSColor(hex: parent.theme.palette[.textPrimary]),
          foreground == linkTextView.defaultInkColor,
          !textView.drawsBackground,
          textView.backgroundColor == NSColor(hex: parent.theme.palette[.editorOpaque])
        {
          linkTextView.clearNoteLinkPresentation()
          NativeRichTextEditor.applyDefaultForegroundColor(
            foreground, to: textView, dirtyRange: dirtyRange
          )
        } else {
          parent.applyColors(to: textView)
        }
      }

      fileprivate func refreshEditedNoteLinks(in textView: ListAwareTextView) {
        textView.refreshNoteLinks(
          accentColorHex: parent.theme.noteLinkInkHex,
          liveNoteIDs: parent.liveNoteIDs,
          noteLinkTitles: parent.noteLinkTitles,
          ensuringLayout: false
        )
      }

      func undoManager(for view: NSTextView) -> UndoManager? { history }

      func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let editor = textView as? ListAwareTextView, EditorWebLink.url(from: link) != nil else {
          return false
        }
        if let target = editor.webLinkTarget(at: charIndex) {
          editor.presentWebLink(target, mode: .card)
        }
        return true
      }

      func textDidChange(_ notification: Notification) {
        guard !isApplyingExternalContent, let textView = notification.object as? NSTextView else {
          return
        }
        (textView as? ListAwareTextView)?.closeWebLinkCard()
        let signpostState = FleckPerformanceSignposts.signposter.beginInterval(
          FleckPerformanceSignposts.editorChange
        )
        defer {
          FleckPerformanceSignposts.signposter.endInterval(
            FleckPerformanceSignposts.editorChange,
            signpostState
          )
        }

        if let linkTextView = textView as? ListAwareTextView,
          linkTextView.deferHistoryPublication(for: self)
        {
          if parent.noteDataContext != nil,
            let document = scrollView?.documentView as? NativeEditorDocumentView,
            let storage = textView.textStorage
          {
            parent.updateInlineNoteData(
              in: document, source: InlineNoteImageProjection.expanded(storage).string,
              remap: true, usesLocalEditCoordinates: true
            )
          }
          return
        }
        publishEdit(in: textView, completingHistory: false)
      }

      fileprivate func publishEdit(in textView: NSTextView, completingHistory: Bool) {
        guard !isApplyingExternalContent else { return }
        refreshEditedBaseInk(in: textView, allowDirtyInk: !completingHistory)
        guard let displaySnapshot = parent.commands.attributedBindingSnapshot(for: textView) else {
          return
        }
        let snapshot = InlineNoteImageProjection.expanded(displaySnapshot)
        let updatedRTF: Data?
        do {
          let serializationState = FleckPerformanceSignposts.signposter.beginInterval(
            FleckPerformanceSignposts.editorSerialization
          )
          defer {
            FleckPerformanceSignposts.signposter.endInterval(
              FleckPerformanceSignposts.editorSerialization,
              serializationState
            )
          }
          updatedRTF = try? NoteRichTextCodec.encode(snapshot)
        }
        text = snapshot.string
        richTextRTF = updatedRTF
        if let linkTextView = textView as? ListAwareTextView {
          refreshEditedNoteLinks(in: linkTextView)
        }
        parent.onChange(snapshot.string, updatedRTF)
        parent.commands.refreshFormattingState()

        if let trigger = noteLinkTrigger(in: textView) {
          if lastReportedNoteLinkTrigger?.text != snapshot.string
            || lastReportedNoteLinkTrigger?.range != trigger
          {
            lastReportedNoteLinkTrigger = (snapshot.string, trigger)
            parent.onRequestNoteLink?(trigger)
          }
        } else {
          lastReportedNoteLinkTrigger = nil
        }
        if let document = scrollView?.documentView as? NativeEditorDocumentView {
          parent.updateInlineNoteData(
            in: document, source: snapshot.string,
            remap: !completingHistory, usesLocalEditCoordinates: true
          )
        }
        scrollView?.relayoutDocument()
      }

      func controlTextDidBeginEditing(_ notification: Notification) {
        parent.onTitleFocusChange(true)
      }

      func controlTextDidEndEditing(_ notification: Notification) {
        parent.onTitleFocusChange(false)
      }

      func controlTextDidChange(_ notification: Notification) {
        guard let titleField = notification.object as? NSTextField else { return }
        parent.onTitleChange(titleField.stringValue)
      }

      func textViewDidChangeSelection(_ notification: Notification) {
        guard let textView = notification.object as? NSTextView else { return }
        (textView as? ListAwareTextView)?.updateNoteLinkGlyphVisibility()
        if noteLinkTrigger(in: textView) == nil {
          lastReportedNoteLinkTrigger = nil
        }
        parent.commands.refreshFormattingState()
      }

      private func noteLinkTrigger(in textView: NSTextView) -> NSRange? {
        guard !textView.hasMarkedText(), textView.selectedRange().length == 0 else {
          return nil
        }
        let cursor = textView.selectedRange().location
        guard cursor >= 2, cursor <= (textView.string as NSString).length else { return nil }
        let trigger = NSRange(location: cursor - 2, length: 2)
        return (textView.string as NSString).substring(with: trigger) == "[[" ? trigger : nil
      }
    }
  }

  enum PasteOption: Int, CaseIterable, Equatable {
    case keepSourceFormatting
    case pasteTextOnly
    case mergeFormatting

    var title: String {
      switch self {
      case .keepSourceFormatting: return "Keep Source Formatting"
      case .mergeFormatting: return "Merge Formatting"
      case .pasteTextOnly: return "Paste Text Only"
      }
    }
  }

  final class ListAwareTextView: NSTextView, @MainActor NSLayoutManagerDelegate {
    private lazy var imageEditing = InlineImageEditingController(textView: self)
    var inlineChartHeights: [Int: CGFloat] = [:]
    var trackedInlineChartHeights: [Int: CGFloat]?
    private var afterExternalContentWork: [() -> Void] = []
    private(set) var isApplyingExternalContent = false
    private var expectedDictationBodies: [String] = []
    private static let maximumExpectedDictationBodies = 8
    private var dictationMarkerTargets: [UUID: DictationMarkerTarget] = [:]
    private var isRestoringDictationMarker = false

    override func setSpellingState(_ value: Int, range: NSRange) {
      let spelling = NSAttributedString.SpellingState.spelling.rawValue
      guard value & spelling != 0, let storage = textStorage,
        range.location != NSNotFound, range.length > 0, NSMaxRange(range) <= storage.length
      else {
        super.setSpellingState(value, range: range)
        return
      }

      let withoutSpelling = value & ~spelling
      let end = NSMaxRange(range)
      var cursor = range.location
      let links = noteLinkPresentationLinks
      var first = 0
      var limit = links.count
      while first < limit {
        let middle = first + (limit - first) / 2
        if NSMaxRange(links[middle].range) <= cursor {
          first = middle + 1
        } else {
          limit = middle
        }
      }
      while first < links.count, links[first].range.location < end {
        let link = links[first].range
        if cursor < link.location {
          setWebAwareSpellingState(value, in: cursor..<link.location, storage: storage)
        }
        let start = max(cursor, link.location)
        cursor = min(end, NSMaxRange(link))
        super.setSpellingState(withoutSpelling, range: NSRange(start..<cursor))
        first += 1
      }
      if cursor < end {
        setWebAwareSpellingState(value, in: cursor..<end, storage: storage)
      }
    }

    private func setWebAwareSpellingState(_ value: Int, in range: Range<Int>, storage: NSTextStorage) {
      let withoutSpelling = value & ~NSAttributedString.SpellingState.spelling.rawValue
      storage.enumerateAttribute(.link, in: NSRange(range), options: .longestEffectiveRangeNotRequired) {
        link, run, _ in
        super.setSpellingState(link == nil ? value : withoutSpelling, range: run)
      }
    }

    func performAfterExternalContent(_ work: @escaping () -> Void) {
      guard isApplyingExternalContent else { return work() }
      afterExternalContentWork.append(work)
    }

    func setApplyingExternalContent(_ applying: Bool) {
      isApplyingExternalContent = applying
      if applying {
        closeWebLinkCard()
        cancelDeferredHistoryPresentation()
        return
      }
      let work = afterExternalContentWork
      afterExternalContentWork = []
      for action in work { action() }
    }

    var configuredBodyFontFamily = EditorTypography.systemFamily
    var configuredBodyFontSize: CGFloat = 17

    var configuredBodyFont: NSFont {
      EditorTypography.bodyFont(family: configuredBodyFontFamily, size: configuredBodyFontSize)
    }

    /// Restyles paragraphs that still carry an untouched earlier preset signature
    /// onto the current grid. Mutates text storage only; list paragraphs are left
    /// to the list engine so their indentation never moves.
    @discardableResult
    func migrateLegacyTypography(family: String, size: CGFloat) -> Int {
      guard let storage = textStorage else { return 0 }
      let text = string as NSString
      return EditorTypographyMigration.migrate(
        storage,
        family: family,
        size: size,
        isListParagraph: { paragraphRange in
          self.parsedListItem(in: paragraphRange, string: text) != nil
        }
      )
    }

    @MainActor
    private final class ChecklistIndentTextContainer: NSTextContainer {
      weak var listAwareTextView: ListAwareTextView?

      override func lineFragmentRect(
        forProposedRect proposedRect: NSRect,
        at characterIndex: Int,
        writingDirection baseWritingDirection: NSWritingDirection,
        remaining remainingRect: UnsafeMutablePointer<NSRect>?
      ) -> NSRect {
        let lineFragmentRect = super.lineFragmentRect(
          forProposedRect: proposedRect,
          at: characterIndex,
          writingDirection: baseWritingDirection,
          remaining: remainingRect
        )
        guard let textView = listAwareTextView,
          characterIndex < (textView.string as NSString).length
        else {
          return lineFragmentRect
        }

        let ns = textView.string as NSString
        let paragraphRange = ns.paragraphRange(
          for: NSRange(location: characterIndex, length: 0)
        )
        guard let item = textView.parsedListItem(in: paragraphRange, string: ns),
          item.parsed.style == .checklist,
          characterIndex > item.contentRange.location,
          characterIndex < NSMaxRange(item.contentRange),
          let layoutManager = textView.layoutManager
        else {
          return lineFragmentRect
        }

        let firstContentGlyph = layoutManager.glyphIndexForCharacter(
          at: item.contentRange.location
        )
        guard firstContentGlyph < layoutManager.numberOfGlyphs else {
          return lineFragmentRect
        }

        let firstContentLineRect = layoutManager.lineFragmentRect(
          forGlyphAt: firstContentGlyph,
          effectiveRange: nil,
          withoutAdditionalLayout: true
        )
        guard !firstContentLineRect.isEmpty else { return lineFragmentRect }

        let firstContentOriginX = firstContentLineRect.minX
          + layoutManager.location(forGlyphAt: firstContentGlyph).x
        let continuationHeadIndent = (
          textView.textStorage?.attribute(
            .paragraphStyle,
            at: characterIndex,
            effectiveRange: nil
          ) as? NSParagraphStyle
        )?.headIndent ?? 0
        let continuationOriginX = max(
          lineFragmentRect.minX,
          firstContentOriginX - continuationHeadIndent - lineFragmentPadding
        )
        guard continuationOriginX > lineFragmentRect.minX,
          continuationOriginX < lineFragmentRect.maxX
        else {
          return lineFragmentRect
        }

        return NSRect(
          x: continuationOriginX,
          y: lineFragmentRect.minY,
          width: max(0, lineFragmentRect.maxX - continuationOriginX),
          height: lineFragmentRect.height
        )
      }
    }

    private static let noteLinkSeparatorMenuTag = 0xF1EC
    private static let noteLinkRequestMenuTag = 0xF1ED
    private static let noteLinkOpenMenuTag = 0xF1EE
    private static let noteLinkRelabelMenuTag = 0xF1F0
    private static let copyImageMenuTag = 0xF1EF
    private static let managedImageReferenceType = NSPasteboard.PasteboardType(
      "com.harryjin.fleck.managed-image-reference"
    )
    private static let publicImagePasteboardTypes: [NSPasteboard.PasteboardType] = [.tiff, .png]
    private static let clipboardBitmapTypes: [NSPasteboard.PasteboardType] = [.png, .tiff]
      + [UTType.jpeg, .heic, .webP, .gif, .bmp].map { NSPasteboard.PasteboardType($0.identifier) }
    private static let managedImagePasteboardTypes: [NSPasteboard.PasteboardType] =
      publicImagePasteboardTypes + [managedImageReferenceType]
      + [.rtf, .string]
    private static let projectedSelectionType = NSPasteboard.PasteboardType(
      "com.harryjin.fleck.projected-selection"
    )
    private static let mixedSelectionPasteboardTypes: [NSPasteboard.PasteboardType] = [
      .html, .rtfd, .rtf, .string,
    ]
    private static let clipboardImageMaximumDimension = 2048
    private static let maximumProjectedSelectionBytes = 4 * 1024 * 1024
    private static let referencePasteboardTypes: [NSPasteboard.PasteboardType] = [.rtf, .string]
    private static let legacyFilenamesPasteboardType = NSPasteboard.PasteboardType(
      "NSFilenamesPboardType"
    )

    var automaticLists = true
    fileprivate var usesGrayscaleTextAntialiasing = false
    fileprivate var photoInkHalo: NSColor? {
      didSet {
        guard photoInkHalo != oldValue else { return }
        (layoutManager as? NoteEditorLayoutManager)?.photoInkHalo = photoInkHalo
        needsDisplay = true
      }
    }

    var liveNoteIDs: Set<UUID> = []
    var onRequestNoteLink: ((NSRange) -> Void)?
    var onOpenNoteLink: ((UUID) -> Void)?
    var onUnavailableNoteLink: (() -> Void)?
    var webLinkNote: (() -> Note?)?
    weak var webLinkCommands: EditorCommands?
    var webLinkTheme = FleckThemeSnapshot.initial
    var webLinkPopover: NSPopover?
    var openWebLink: (URL) -> Void = { NSWorkspace.shared.open($0) }
    private var linkModifierMonitor: Any?
    private var showsCommandLinkCursor = false
    var inlineImageStore: InlineNoteImageStore?
    var onInlineImageError: ((String) -> Void)?
    var checklistAccentColor = FleckThemeSnapshot.initial.nsColor(.accent) {
      didSet { needsDisplay = true }
    }
    var checklistSecondaryColor = FleckThemeSnapshot.initial.nsColor(.textSecondary) {
      didSet { needsDisplay = true }
    }
    var noteLinkWarningColor = FleckThemeSnapshot.initial.nsColor(.warning) {
      didSet { needsDisplay = true }
    }
    /// The ink the note body wears when neither the run nor the presentation
    /// layer names a colour. AppKit inserts marked (pre-commit input method) text
    /// with no foreground attribute, so the composing run needs this to match the
    /// text around it instead of the text system's default black.
    var defaultInkColor = NSColor.textColor {
      didSet { applyCompositionInk() }
    }
    private var compositionInkRange: NSRange?
    private var noteLinkTitles: [UUID: String] = [:]
    var reduceMotion = false
    private weak var checklistCompletionOverlay: ChecklistCompletionOverlay?
    private struct TemporaryAttributeSlice {
      let key: NSAttributedString.Key
      let range: NSRange
      let value: Any?
    }

    private struct TemporaryNoteLinkPresentation {
      let foregroundColor: [TemporaryAttributeSlice]
      let underlineStyle: [TemporaryAttributeSlice]
    }

    private struct ChecklistItem {
      let markerRange: NSRange
      let contentRange: NSRange
      let completed: Bool
    }

    private struct ParsedListItem {
      let markerRange: NSRange
      let contentRange: NSRange
      let parsed: ParsedEditorListLine
    }

    /// Solid for a current link, dashed when the label disagrees with the live title, and dotted
    /// when the target is gone. The pattern, not the color alone, carries the state.
    static func noteLinkUnderlineStyle(isLive: Bool, isStale: Bool) -> Int {
      guard isLive else {
        return NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue
      }
      guard isStale else { return NSUnderlineStyle.single.rawValue }
      return NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDash.rawValue
    }

    private var temporaryNoteLinkPresentations: [TemporaryNoteLinkPresentation] = []
    private var noteLinkPresentationLinks: [NoteLink] = []
    private var noteLinkAccentColorHex: String?
    private var noteLinkPresentationGeneration = -1
    private var hiddenNoteLinkDestinations = IndexSet()
    private var hiddenNoteLinkTokenRanges: [NSRange] = []
    private var temporaryChecklistSlices: [TemporaryAttributeSlice] = []
    private var checklistTrackingArea: NSTrackingArea?
    private var hoveredChecklistMarkerRange: NSRange?
    private var checklistPresentationNeedsRefresh = true
    private var isPerformingNativeDrop = false
    private struct PendingPaste {
      let range: NSRange
      let nativeText: NSAttributedString
      let plainText: String
      let destinationAttributes: [NSAttributedString.Key: Any]
      let hasRichFormatting: Bool
      let hasAttachments: Bool
    }

    private struct PasteContext {
      let replacementRange: NSRange
      let destinationAttributes: [NSAttributedString.Key: Any]
      let originalDocumentLength: Int
      let changeGeneration: Int
    }

    private var pendingPaste: PendingPaste?
    private(set) var imagePasteTask: Task<Void, Never>?
    private var pasteOptionsButton: NSButton?
    private var isApplyingPasteOption = false
    private var textChangeGeneration = 0
    private var pendingEditRange: NSRange?
    private weak var trackedDefaultInkStorage: NSTextStorage?
    private var defaultInkEdit: NSRange?
    private var hasMultipleDefaultInkEdits = false
    @MainActor
    private struct DeferredHistoryEdit {
      weak var coordinator: NativeRichTextEditor.Coordinator?
      let noteID: UUID?
      let commands: EditorCommands
      let storage: NSTextStorage
      var needsPublication = false

      func stillOwns(_ view: ListAwareTextView, coordinator: NativeRichTextEditor.Coordinator) -> Bool {
        self.coordinator === coordinator && view.delegate === coordinator
          && noteID == coordinator.parent.noteID && commands === coordinator.parent.commands
          && storage === view.textStorage
      }
    }
    private var deferredHistoryEdit: DeferredHistoryEdit?
    private var historyPresentationObserver: NSObjectProtocol?
    private var deferredHistoryScrollRange: NSRange?
    fileprivate var isDeferringHistoryPresentation: Bool {
      historyPresentationObserver != nil && canDeferHistoryPresentation
    }
    private var canDeferHistoryPresentation: Bool {
      !isApplyingExternalContent && !hasMarkedText() && compositionInkRange == nil
        && (delegate as? NativeRichTextEditor.Coordinator)?.parent.commands.isFocusedDictationActive
          == false
    }
    private var pasteOptionsBoundsObserver: NSObjectProtocol?
    private var pasteOptionsFocusObservers: [NSObjectProtocol] = []
    private var pasteOptionsClickMonitor: Any?
    private var isPasteOptionsMenuVisible = false

    override convenience init(frame frameRect: NSRect) {
      let storage = NSTextStorage()
      let layoutManager = NoteEditorLayoutManager()
      let textContainer = ChecklistIndentTextContainer(
        size: NSSize(width: frameRect.width, height: 10_000_000)
      )
      textContainer.widthTracksTextView = true
      textContainer.heightTracksTextView = false
      storage.addLayoutManager(layoutManager)
      layoutManager.addTextContainer(textContainer)
      self.init(frame: frameRect, textContainer: textContainer)
      isHorizontallyResizable = false
      isVerticallyResizable = true
      minSize = frameRect.size
      maxSize = NSSize(width: frameRect.width, height: 10_000_000)
    }

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
      super.init(frame: frameRect, textContainer: container)
      (container as? ChecklistIndentTextContainer)?.listAwareTextView = self
      layoutManager?.delegate = self
    }

    required init?(coder: NSCoder) {
      super.init(coder: coder)
      (textContainer as? ChecklistIndentTextContainer)?.listAwareTextView = self
      layoutManager?.delegate = self
    }

    var hasPasteOptions: Bool { pendingPaste != nil }

    var pasteOptionMenuTitles: [String] {
      PasteOption.allCases.map(\.title)
    }

    var pasteOptionEnabledStates: [Bool] {
      PasteOption.allCases.map(isPasteOptionEnabled)
    }

    private func checklistPrefixWidths(in characterRange: NSRange) -> [Int: CGFloat] {
      let ns = string as NSString
      guard characterRange.location >= 0,
        characterRange.location < ns.length,
        characterRange.length > 0
      else {
        return [:]
      }
      let boundedRange = NSRange(
        location: characterRange.location,
        length: min(characterRange.length, ns.length - characterRange.location)
      )
      let paragraphs = ns.paragraphRange(for: boundedRange)
      var widths: [Int: CGFloat] = [:]
      var location = paragraphs.location
      while location < NSMaxRange(paragraphs) {
        let paragraphRange = ns.paragraphRange(
          for: NSRange(location: location, length: 0)
        )
        if let item = parsedChecklistItem(in: paragraphRange, string: ns) {
          widths[item.markerRange.location] = ChecklistMarkerDrawing.markerDiameter
          widths[NSMaxRange(item.markerRange)] = ChecklistMarkerDrawing.minimumContentGap
        }
        let nextLocation = NSMaxRange(paragraphRange)
        guard nextLocation > location else { break }
        location = nextLocation
      }
      return widths
    }

    private func checklistPrefixWidth(at characterIndex: Int) -> CGFloat? {
      checklistPrefixWidths(in: NSRange(location: characterIndex, length: 1))[characterIndex]
    }

    func layoutManager(
      _ layoutManager: NSLayoutManager,
      shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
      lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
      baselineOffset: UnsafeMutablePointer<CGFloat>,
      in textContainer: NSTextContainer,
      forGlyphRange glyphRange: NSRange
    ) -> Bool {
      guard let storage = layoutManager.textStorage else { return false }
      let characterRange = layoutManager.characterRange(
        forGlyphRange: glyphRange,
        actualGlyphRange: nil
      )
      if let presentation = (superview as? NativeEditorDocumentView)?.inlineTables.linePresentation(
        at: characterRange.location
      ) {
        switch presentation {
        case .markdown(let height):
          lineFragmentRect.pointee.size.height += height
          lineFragmentUsedRect.pointee.size.height += height
          baselineOffset.pointee += height
        case .grid(let height):
          lineFragmentRect.pointee.size.height = height
          lineFragmentUsedRect.pointee.size.height = height
          baselineOffset.pointee = 1
        case .hidden:
          lineFragmentRect.pointee.size.height = 1
          lineFragmentUsedRect.pointee.size.height = 1
          baselineOffset.pointee = 1
        }
        return true
      }
      var maximumImageExtent: CGFloat = 0
      storage.enumerateAttributes(in: characterRange) { attributes, range, _ in
        guard let attachment = attributes[.attachment] as? InlineNoteImageAttachment else {
          return
        }
        let bounds = attachment.attachmentBounds(
          for: textContainer,
          proposedLineFragment: lineFragmentRect.pointee,
          glyphPosition: .zero,
          characterIndex: range.location
        )
        let baselineShift = CGFloat(
          (attributes[.baselineOffset] as? NSNumber)?.doubleValue ?? 0
        )
        maximumImageExtent = max(
          maximumImageExtent,
          bounds.maxY + max(0, baselineShift)
        )
      }
      let extraHeight = maximumImageExtent > 0 ? max(0, maximumImageExtent - baselineOffset.pointee) : 0
      let chartHeight = (trackedInlineChartHeights ?? inlineChartHeights)[characterRange.location] ?? 0
      guard extraHeight > 0 || chartHeight > 0 else { return false }
      lineFragmentRect.pointee.size.height += extraHeight + chartHeight
      lineFragmentUsedRect.pointee.size.height += extraHeight + chartHeight
      baselineOffset.pointee += extraHeight + chartHeight
      return true
    }

    func layoutManager(
      _ layoutManager: NSLayoutManager,
      shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
      properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
      characterIndexes charIndexes: UnsafePointer<Int>,
      font aFont: NSFont,
      forGlyphRange glyphRange: NSRange
    ) -> Int {
      let characters = UnsafeBufferPointer(start: charIndexes, count: glyphRange.length)
      guard let first = characters.first else { return 0 }
      var firstCharacter = first
      var lastCharacter = first
      for character in characters.dropFirst() {
        firstCharacter = min(firstCharacter, character)
        lastCharacter = max(lastCharacter, character)
      }
      let prefixWidths = checklistPrefixWidths(
        in: NSRange(location: firstCharacter, length: lastCharacter - firstCharacter + 1)
      )
      let document = superview as? NativeEditorDocumentView
      let tables = document?.inlineTables
      let charts = document?.inlineCharts
      let hidesChartSource = charts?.hasHiddenCharacters == true
      let tableText = tables?.hasHiddenCharacters == true ? string as NSString : nil
      let hidesLinkSource = !hiddenNoteLinkDestinations.isEmpty
      guard !prefixWidths.isEmpty || tableText != nil || hidesChartSource || hidesLinkSource
      else { return 0 }

      var outputGlyphs: [CGGlyph] = []
      var outputProperties: [NSLayoutManager.GlyphProperty] = []
      for (index, character) in characters.enumerated() {
        let property: NSLayoutManager.GlyphProperty
        if hidesChartSource, charts?.hidesCharacter(at: character) == true {
          property = .controlCharacter
        } else if let tableText, tables?.hidesCharacter(at: character, in: tableText) == true {
          property = .controlCharacter
        } else if hidesLinkSource, hiddenNoteLinkDestinations.contains(character) {
          property = .null
        } else if prefixWidths[character] != nil {
          property = .controlCharacter
        } else {
          continue
        }
        if outputGlyphs.isEmpty {
          outputGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: glyphRange.length))
          outputProperties = Array(UnsafeBufferPointer(start: props, count: glyphRange.length))
        }
        outputGlyphs[index] = 0
        outputProperties[index] = property
      }
      guard !outputGlyphs.isEmpty else { return 0 }
      outputGlyphs.withUnsafeBufferPointer { glyphBuffer in
        outputProperties.withUnsafeBufferPointer { propertyBuffer in
          layoutManager.setGlyphs(
            glyphBuffer.baseAddress!,
            properties: propertyBuffer.baseAddress!,
            characterIndexes: charIndexes,
            font: aFont,
            forGlyphRange: glyphRange
          )
        }
      }
      return glyphRange.length
    }

    func layoutManager(
      _ layoutManager: NSLayoutManager,
      shouldUse action: NSLayoutManager.ControlCharacterAction,
      forControlCharacterAt charIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
      if let tables = (superview as? NativeEditorDocumentView)?.inlineTables, tables.hasHiddenCharacters,
        tables.hidesCharacter(at: charIndex, in: string as NSString)
      { return .zeroAdvancement }
      if let charts = (superview as? NativeEditorDocumentView)?.inlineCharts, charts.hasHiddenCharacters,
        charts.hidesCharacter(at: charIndex)
      { return .zeroAdvancement }
      return checklistPrefixWidth(at: charIndex) == nil ? action : .whitespace
    }

    func layoutManager(
      _ layoutManager: NSLayoutManager,
      shouldBreakLineByWordBeforeCharacterAt charIndex: Int
    ) -> Bool {
      let ns = string as NSString
      guard charIndex >= 0, charIndex < ns.length else { return true }
      let paragraphRange = ns.paragraphRange(
        for: NSRange(location: charIndex, length: 0)
      )
      guard let item = parsedChecklistItem(in: paragraphRange, string: ns),
        item.contentRange.length > 0,
        item.contentRange.location == charIndex,
        ns.rangeOfComposedCharacterSequence(at: charIndex).location == charIndex
      else {
        return true
      }
      guard layoutManager.textStorage?.attribute(
        .attachment,
        at: charIndex,
        effectiveRange: nil
      ) == nil else { return true }
      return false
    }

    func layoutManager(
      _ layoutManager: NSLayoutManager,
      boundingBoxForControlGlyphAt glyphIndex: Int,
      for textContainer: NSTextContainer,
      proposedLineFragment proposedRect: NSRect,
      glyphPosition: NSPoint,
      characterIndex charIndex: Int
    ) -> NSRect {
      guard let width = checklistPrefixWidth(at: charIndex) else { return .zero }
      return NSRect(
        x: glyphPosition.x,
        y: proposedRect.minY,
        width: width,
        height: proposedRect.height
      )
    }

    static func pasteTextOnly(
      _ text: String,
      destinationAttributes: [NSAttributedString.Key: Any]
    ) -> NSAttributedString {
      NSAttributedString(string: text, attributes: destinationAttributes)
    }

    /// The pasteboard's text and inline emphasis, read the way Paste reads it.
    /// Nil when the pasteboard carries no text, which is how an image-only copy
    /// is refused instead of arriving as an attachment.
    static func matchedStylePasteboardContent(
      from pasteboard: NSPasteboard
    ) -> NSAttributedString? {
      richClipboardText(from: pasteboard)
        ?? pasteboardText(from: pasteboard, type: .string)
    }

    private static func richClipboardText(from pasteboard: NSPasteboard) -> NSAttributedString? {
      for type in [NSPasteboard.PasteboardType.rtfd, .rtf, .html] {
        if let text = pasteboardText(from: pasteboard, type: type) { return text }
      }
      return nil
    }

    private static func pasteboardText(
      from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType
    ) -> NSAttributedString? {
      let documentType: NSAttributedString.DocumentType
      switch type {
      case .string:
        guard let text = pasteboard.string(forType: type) else { return nil }
        return NSAttributedString(string: text)
      case .rtfd: documentType = .rtfd
      case .rtf: documentType = .rtf
      case .html: documentType = .html
      default: return nil
      }
      guard let data = pasteboard.data(forType: type),
        let text = try? NSAttributedString(
          data: data, options: [.documentType: documentType], documentAttributes: nil
        ),
        !containsAttachment(in: text)
      else { return nil }
      return text
    }

    static func mergePaste(
      _ source: NSAttributedString,
      destinationAttributes: [NSAttributedString.Key: Any]
    ) -> NSAttributedString {
      let result = NSMutableAttributedString()
      let semanticKeys: [NSAttributedString.Key] = [
        .underlineStyle,
        .strikethroughStyle,
        .link
      ]
      source.enumerateAttributes(
        in: NSRange(location: 0, length: source.length),
        options: []
      ) { sourceAttributes, range, _ in
        var attributes = destinationAttributes
        for key in semanticKeys {
          attributes.removeValue(forKey: key)
          if let value = sourceAttributes[key] { attributes[key] = value }
        }
        if let sourceFont = sourceAttributes[.font] as? NSFont,
          let destinationFont = destinationAttributes[.font] as? NSFont
        {
          attributes[.font] = mergedFont(
            sourceFont: sourceFont,
            destinationFont: destinationFont
          )
        }
        let fragment = source.attributedSubstring(from: range)
        result.append(NSAttributedString(string: fragment.string, attributes: attributes))
      }
      return result
    }

    private static func mergedFont(sourceFont: NSFont, destinationFont: NSFont) -> NSFont {
      var result = destinationFont
      for trait: NSFontTraitMask in [.boldFontMask, .italicFontMask] {
        if NSFontManager.shared.traits(of: sourceFont).contains(trait) {
          result = NSFontManager.shared.convert(result, toHaveTrait: trait)
        } else {
          result = NSFontManager.shared.convert(result, toNotHaveTrait: trait)
        }
      }
      return result
    }

    private func clearChecklistPresentation() {
      if let layoutManager, !temporaryChecklistSlices.isEmpty || !temporaryScaledMarkerSlices.isEmpty {
        let textLength = (string as NSString).length
        restoreTemporaryAttributeSlices(
          temporaryChecklistSlices,
          in: layoutManager,
          textLength: textLength
        )
        restoreTemporaryAttributeSlices(
          temporaryScaledMarkerSlices,
          in: layoutManager,
          textLength: textLength
        )
      }
      temporaryChecklistSlices = []
      temporaryScaledMarkerSlices = []
      scaledListMarkers = []
      checklistPresentationNeedsRefresh = true
    }

    func refreshChecklistPresentation() {
      refreshChecklistPresentation(linkRanges: NoteLinkParser.links(in: string).map(\.range))
    }

    private func refreshChecklistPresentation(linkRanges: [NSRange]) {
      clearChecklistPresentation()
      checklistPresentationNeedsRefresh = false
      guard let storage = textStorage, let layoutManager, storage.length > 0 else {
        needsDisplay = true
        return
      }

      let items = parsedListItems()
      for item in items where item.parsed.style == .checklist {
        temporaryChecklistSlices.append(contentsOf: temporaryAttributeSlices(
          .foregroundColor,
          in: item.markerRange,
          layoutManager: layoutManager
        ))
        layoutManager.addTemporaryAttribute(
          .foregroundColor,
          value: NSColor.clear,
          forCharacterRange: item.markerRange
        )

        guard item.parsed.isChecklistComplete, item.contentRange.length > 0 else { continue }
        for range in rangesExcluding(item.contentRange, ranges: linkRanges) {
          temporaryChecklistSlices.append(contentsOf: temporaryAttributeSlices(
            .foregroundColor,
            in: range,
            layoutManager: layoutManager
          ))
          temporaryChecklistSlices.append(contentsOf: temporaryAttributeSlices(
            .strikethroughColor,
            in: range,
            layoutManager: layoutManager
          ))
          applyChecklistRecession(in: range, storage: storage, layoutManager: layoutManager)
        }
      }
      refreshScaledListMarkers(items: items, storage: storage, layoutManager: layoutManager)
    }

    fileprivate var hasRangeBoundInkPresentation: Bool {
      !hiddenNoteLinkTokenRanges.isEmpty
        || !temporaryNoteLinkPresentations.isEmpty
        || !temporaryChecklistSlices.isEmpty
        || !scaledListMarkers.isEmpty
    }

    func clearNoteLinkPresentation() {
      let hadPresentation = hasRangeBoundInkPresentation
      clearChecklistPresentation()
      noteLinkPresentationGeneration = -1
      let collapsedTokens = hiddenNoteLinkTokenRanges
      hiddenNoteLinkDestinations.removeAll()
      hiddenNoteLinkTokenRanges = []
      invalidateNoteLinkGlyphs(tokens: collapsedTokens, layoutManager: layoutManager)
      noteLinkPresentationLinks = []
      guard let layoutManager else {
        temporaryNoteLinkPresentations = []
        return
      }
      restoreTemporaryNoteLinkPresentations(
        in: layoutManager,
        textLength: (string as NSString).length
      )
      temporaryNoteLinkPresentations = []
      if hadPresentation { invalidateAttachedLinkDisplay() }
    }

    func refreshNoteLinks(
      accentColorHex: String,
      liveNoteIDs: Set<UUID>,
      noteLinkTitles: [UUID: String] = [:],
      ensuringLayout: Bool = true
    ) {
      self.liveNoteIDs = liveNoteIDs
      self.noteLinkTitles = noteLinkTitles
      noteLinkAccentColorHex = accentColorHex
      refreshNoteLinkPresentation(ensuringLayout: ensuringLayout)
    }

    /// Re-collapses the links after an edit. Clearing the presentation to let an
    /// edit through also expands every destination, so without this the stored
    /// `fleck://note/` Markdown stays visible until the next model refresh.
    ///
    /// Only the collapse comes back here. The slices recorded for the previous
    /// presentation describe ranges an edit has since moved, so they are dropped
    /// instead of written back, and colour and underline are left to the next full
    /// refresh: AppKit carries temporary attributes through an edit itself, and
    /// the editor is not the only thing that paints them — a search highlight, the
    /// composing ink or a dictation mark would otherwise be erased by the very
    /// keystroke that moved it.
    private func restoreNoteLinkPresentationAfterEdit() {
      guard noteLinkAccentColorHex != nil else { return }
      temporaryNoteLinkPresentations = []
      noteLinkPresentationLinks = NoteLinkParser.links(in: string)
      updateNoteLinkGlyphVisibility()
      refreshChecklistPresentation(linkRanges: noteLinkPresentationLinks.map(\.range))
      noteLinkPresentationGeneration = textChangeGeneration
      invalidateAttachedLinkDisplay()
    }

    private func refreshNoteLinkPresentation(ensuringLayout: Bool) {
      clearNoteLinkPresentation()
      guard let layoutManager, let textContainer,
        let accentColorHex = noteLinkAccentColorHex
      else { return }
      let textLength = (string as NSString).length

      let links = NoteLinkParser.links(in: string)
      noteLinkPresentationLinks = links
      noteLinkPresentationGeneration = textChangeGeneration
      guard !links.isEmpty, textLength > 0 else {
        refreshChecklistPresentation(linkRanges: [])
        invalidateAttachedLinkDisplay()
        return
      }
      if ensuringLayout {
        layoutManager.ensureLayout(for: textContainer)
      }
      let canvasColor = EditorCanvasInk.canvasColor(for: self)
      let rawAccent = NSColor(hex: accentColorHex) ?? .controlAccentColor
      let accent = FleckColorContrast.accessibleForeground(rawAccent, against: canvasColor)
      let unavailableLinkColor = FleckColorContrast.accessibleForeground(
        noteLinkWarningColor,
        against: canvasColor
      )
      for link in links {
        let presentation = TemporaryNoteLinkPresentation(
          foregroundColor: temporaryAttributeSlices(
            .foregroundColor,
            in: link.range,
            layoutManager: layoutManager
          ),
          underlineStyle: temporaryAttributeSlices(
            .underlineStyle,
            in: link.range,
            layoutManager: layoutManager
          )
        )
        let isLive = liveNoteIDs.contains(link.targetNoteID)
        let isStale = NoteLinkDrift(
          link: link,
          currentTitle: noteLinkTitles[link.targetNoteID]
        ).isStale
        layoutManager.addTemporaryAttribute(
          .foregroundColor,
          value: isLive ? accent : unavailableLinkColor,
          forCharacterRange: link.range
        )
        layoutManager.addTemporaryAttribute(
          .underlineStyle,
          value: Self.noteLinkUnderlineStyle(isLive: isLive, isStale: isStale),
          forCharacterRange: link.range
        )
        temporaryNoteLinkPresentations.append(presentation)
      }
      updateNoteLinkGlyphVisibility()
      refreshChecklistPresentation(linkRanges: links.map(\.range))
      invalidateAttachedLinkDisplay()
    }

    /// AppKit inserts composing text without a foreground attribute, so the marked
    /// run draws in the text system's default black. Give it the ink the note around
    /// it wears, and keep that ink once the input method commits the run.
    private func applyCompositionInk() {
      guard let layoutManager else { return }
      let range: NSRange
      if hasMarkedText() {
        range = markedRange()
        compositionInkRange = range
      } else if let composed = compositionInkRange {
        compositionInkRange = nil
        let caret = selectedRange()
        let end = caret.location == NSNotFound
          ? NSMaxRange(composed)
          : max(NSMaxRange(composed), caret.location)
        range = NSRange(location: composed.location, length: max(0, end - composed.location))
      } else {
        return
      }
      let textLength = (string as NSString).length
      let start = min(max(0, range.location), textLength)
      let end = min(max(start, NSMaxRange(range)), textLength)
      guard end > start else { return }
      layoutManager.addTemporaryAttribute(
        .foregroundColor,
        value: compositionInk(at: start),
        forCharacterRange: NSRange(location: start, length: end - start)
      )
      needsDisplay = true
    }

    private func compositionInk(at location: Int) -> NSColor {
      guard let storage = textStorage, storage.length > 0 else { return defaultInkColor }
      let index = min(max(0, location), storage.length - 1)
      if let presented = layoutManager?.temporaryAttribute(
        .foregroundColor,
        atCharacterIndex: index,
        effectiveRange: nil
      ) as? NSColor {
        return presented
      }
      return (storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor)
        ?? defaultInkColor
    }

    override func unmarkText() {
      super.unmarkText()
      applyCompositionInk()
    }

    /// Collapses the `(fleck://note/<uuid>)` destination of every link the selection is not in,
    /// so the editor shows the link's label as the visible text while the note body keeps the
    /// complete Markdown token.
    func updateNoteLinkGlyphVisibility() {
      guard let layoutManager else { return }
      let selection = selectedRange()
      let textLength = (string as NSString).length
      var destinations = IndexSet()
      var tokens: [NSRange] = []
      for link in noteLinkPresentationLinks {
        let intersects = selection.length == 0
          ? selection.location >= link.range.location && selection.location < NSMaxRange(link.range)
          : NSIntersectionRange(link.range, selection).length > 0
        guard !intersects else { continue }
        let parts = link.nonLabelRanges.filter { range in
          range.location >= 0 && NSMaxRange(range) <= textLength
        }
        guard !parts.isEmpty else { continue }
        for part in parts {
          destinations.insert(integersIn: part.location..<NSMaxRange(part))
        }
        tokens.append(link.range)
      }
      guard tokens != hiddenNoteLinkTokenRanges else { return }
      let collapsed = tokens.filter { !hiddenNoteLinkTokenRanges.contains($0) }
      let revealed = hiddenNoteLinkTokenRanges.filter { !tokens.contains($0) }
      hiddenNoteLinkDestinations = destinations
      hiddenNoteLinkTokenRanges = tokens
      invalidateNoteLinkGlyphs(tokens: collapsed + revealed, layoutManager: layoutManager)
      invalidateAttachedLinkDisplay()
    }

    private func invalidateAttachedLinkDisplay() {
      if window != nil { needsDisplay = true }
    }

    /// Regenerates the glyphs of whole link tokens, widened by one character on each side so the
    /// layout manager splits the surrounding glyph runs instead of reusing a collapsed run.
    private func invalidateNoteLinkGlyphs(
      tokens: [NSRange],
      layoutManager: NSLayoutManager?
    ) {
      guard let layoutManager else { return }
      let textLength = (string as NSString).length
      for token in tokens where token.length > 0 {
        let start = max(0, token.location - 1)
        let end = min(textLength, NSMaxRange(token) + 1)
        guard end > start else { continue }
        let range = NSRange(location: start, length: end - start)
        layoutManager.invalidateGlyphs(
          forCharacterRange: range,
          changeInLength: 0,
          actualCharacterRange: nil
        )
        layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
      }
    }

    private func temporaryAttributeSlices(
      _ key: NSAttributedString.Key,
      in range: NSRange,
      layoutManager: NSLayoutManager
    ) -> [TemporaryAttributeSlice] {
      guard range.length > 0 else { return [] }
      var slices: [TemporaryAttributeSlice] = []
      var location = range.location
      let end = NSMaxRange(range)
      while location < end {
        var effectiveRange = NSRange(location: location, length: 0)
        let value = layoutManager.temporaryAttribute(
          key,
          atCharacterIndex: location,
          effectiveRange: &effectiveRange
        )
        let effectiveEnd = max(location + 1, min(end, NSMaxRange(effectiveRange)))
        slices.append(
          TemporaryAttributeSlice(
            key: key,
            range: NSRange(location: location, length: effectiveEnd - location),
            value: value
          )
        )
        location = effectiveEnd
      }
      return slices
    }

    private func restoreTemporaryNoteLinkPresentations(
      in layoutManager: NSLayoutManager,
      textLength: Int
    ) {
      for presentation in temporaryNoteLinkPresentations {
        restoreTemporaryAttributeSlices(
          presentation.foregroundColor,
          in: layoutManager,
          textLength: textLength
        )
        restoreTemporaryAttributeSlices(
          presentation.underlineStyle,
          in: layoutManager,
          textLength: textLength
        )
      }
    }

    private func restoreTemporaryAttributeSlices(
      _ slices: [TemporaryAttributeSlice],
      in layoutManager: NSLayoutManager,
      textLength: Int
    ) {
      for slice in slices {
        guard slice.range.location < textLength else { continue }
        let range = NSRange(
          location: slice.range.location,
          length: min(slice.range.length, textLength - slice.range.location)
        )
        guard range.length > 0 else { continue }
        if let value = slice.value {
          layoutManager.addTemporaryAttribute(slice.key, value: value, forCharacterRange: range)
        } else {
          layoutManager.removeTemporaryAttribute(slice.key, forCharacterRange: range)
        }
      }
    }

    var checklistCompletionOverlayCount: Int {
      subviews.filter { $0 is ChecklistCompletionOverlay }.count
    }

    private func removeChecklistCompletionOverlay() {
      checklistCompletionOverlay?.removeFromSuperview()
    }

    private func showChecklistCompletionAnimation(
      for markerRange: NSRange,
      contentLength: Int
    ) {
      removeChecklistCompletionOverlay()
      guard !reduceMotion, let rect = checklistMarkerRect(for: markerRange) else { return }
      let overlay = ChecklistCompletionOverlay(frame: rect, accentColor: checklistAccentColor)
      overlay.layer?.opacity = Float(
        contentLength == 0 ? ChecklistMarkerDrawing.emptyListMarkerOpacity : 1
      )
      checklistCompletionOverlay = overlay
      addSubview(overlay)
      overlay.start { [weak overlay] in
        overlay?.removeFromSuperview()
      }
    }

    func checklistMarkerRect(for markerRange: NSRange) -> NSRect? {
      guard let layoutManager, let textContainer,
        markerRange.location != NSNotFound,
        markerRange.location >= 0,
        NSMaxRange(markerRange) <= (string as NSString).length,
        markerRange.location + 2 <= (string as NSString).length
      else { return nil }

      layoutManager.ensureLayout(for: textContainer)
      let glyphRange = layoutManager.glyphRange(
        forCharacterRange: NSRange(location: markerRange.location, length: 2),
        actualCharacterRange: nil
      )
      guard glyphRange.length > 0 else { return nil }
      let slotRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
      var markerSlotRect = slotRect
      if let markerFont = (
        textStorage?.attribute(.font, at: markerRange.location + 1, effectiveRange: nil) as? NSFont
      ) ?? font {
        let insertionGlyph = layoutManager.glyphIndexForCharacter(at: markerRange.location + 1)
        let lineFragmentRect = layoutManager.lineFragmentRect(
          forGlyphAt: insertionGlyph,
          effectiveRange: nil
        )
        let baselineY = textContainerOrigin.y
          + lineFragmentRect.minY
          + layoutManager.location(forGlyphAt: insertionGlyph).y
        // The prefix space carries the list's insertion style, even while the item is empty.
        let markerCenterY = baselineY - markerFont.capHeight / 2
        markerSlotRect.origin.y += markerCenterY - markerSlotRect.midY
      }
      return ChecklistMarkerDrawing.markerRect(around: markerSlotRect)
    }

    func checklistHitRect(for markerRange: NSRange) -> NSRect? {
      guard let markerRect = checklistMarkerRect(for: markerRange) else { return nil }
      return ChecklistMarkerDrawing.hitRect(around: markerRect)
    }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
      if flag,
        (superview as? NativeEditorDocumentView)?.inlineTables.projectsCharacter(at: selectedRange().location)
          == true
      { return }
      super.drawInsertionPoint(in: rect, color: color, turnedOn: flag)
    }

    override func draw(_ dirtyRect: NSRect) {
      if checklistPresentationNeedsRefresh { refreshChecklistPresentation() }

      var selectedBulletPrefixes: [
        (range: NSRange, glyphs: NSRange, rect: NSRect, selectionRect: NSRect)
      ] = []
      if let layoutManager, let textContainer {
        for prefixRange in selectedBulletPrefixRanges() {
          let glyphRange = layoutManager.glyphRange(
            forCharacterRange: prefixRange,
            actualCharacterRange: nil
          )
          guard glyphRange.length > 0 else { continue }
          let prefixRect = layoutManager.boundingRect(
            forGlyphRange: glyphRange,
            in: textContainer
          ).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
          let firstLine = layoutManager.lineFragmentRect(
            forGlyphAt: glyphRange.location,
            effectiveRange: nil
          )
          let lastLine = layoutManager.lineFragmentRect(
            forGlyphAt: NSMaxRange(glyphRange) - 1,
            effectiveRange: nil
          )
          let selectionRect = NSRect(
            x: prefixRect.minX,
            y: firstLine.minY + textContainerOrigin.y,
            width: prefixRect.width,
            height: lastLine.maxY - firstLine.minY
          )
          guard selectionRect.intersects(dirtyRect) else { continue }
          selectedBulletPrefixes.append((prefixRange, glyphRange, prefixRect, selectionRect))
        }
      }

      NSGraphicsContext.saveGraphicsState()
      if !selectedBulletPrefixes.isEmpty {
        let clippingPath = NSBezierPath(rect: dirtyRect)
        clippingPath.windingRule = .evenOdd
        let context = NSGraphicsContext.current?.cgContext
        for prefix in selectedBulletPrefixes {
          var exclusion = prefix.selectionRect
          if let context {
            let deviceRect = context.convertToDeviceSpace(exclusion)
            let leading = deviceRect.minX.rounded(.down)
            exclusion = context.convertToUserSpace(NSRect(
              x: leading, y: deviceRect.minY,
              width: deviceRect.maxX - leading, height: deviceRect.height
            ))
          }
          clippingPath.append(NSBezierPath(rect: exclusion.intersection(dirtyRect)))
        }
        clippingPath.addClip()
      }
      EditorCanvasInk.drawText(grayscale: usesGrayscaleTextAntialiasing) {
        super.draw(dirtyRect)
      }
      NSGraphicsContext.restoreGraphicsState()

      if let storage = textStorage {
        for prefix in selectedBulletPrefixes {
          if drawsBackground {
            backgroundColor.setFill()
            NSBezierPath(rect: prefix.selectionRect).fill()
          }
          if let background = storage.attribute(
            .backgroundColor,
            at: prefix.range.location,
            effectiveRange: nil
          ) as? NSColor {
            background.setFill()
            NSBezierPath(rect: prefix.rect).fill()
          }
          EditorCanvasInk.drawText(grayscale: usesGrayscaleTextAntialiasing) {
            layoutManager?.drawGlyphs(forGlyphRange: prefix.glyphs, at: textContainerOrigin)
          }
        }
      }

      for item in checklistItems(in: dirtyRect) {
        guard let rect = checklistMarkerRect(for: item.markerRange), rect.intersects(dirtyRect) else {
          continue
        }
        let isHovered = hoveredChecklistMarkerRange == item.markerRange
        let hoverColor = checklistAccentColor.withAlphaComponent(isHovered ? 0.14 : 0)
        let opacity = item.contentRange.length == 0
          ? ChecklistMarkerDrawing.emptyListMarkerOpacity
          : 1
        if item.completed {
          ChecklistMarkerDrawing.drawCompleted(
            in: rect,
            accentColor: checklistAccentColor,
            flipped: isFlipped,
            hoverColor: isHovered ? hoverColor : nil,
            opacity: opacity
          )
        } else {
          ChecklistMarkerDrawing.drawOpen(
            in: rect,
            strokeColor: checklistSecondaryColor,
            hoverColor: isHovered ? hoverColor : nil,
            opacity: opacity
          )
        }
      }
      drawScaledListMarkers(in: dirtyRect)
      imageEditing.draw(in: dirtyRect)
    }

    override func deleteBackward(_ sender: Any?) {
      guard !hasMarkedText() else {
        super.deleteBackward(sender)
        return
      }
      let selection = selectedRange()
      let ns = string as NSString
      guard selection.location != NSNotFound,
        selection.location >= 0,
        NSMaxRange(selection) <= ns.length
      else {
        super.deleteBackward(sender)
        return
      }
      if removeNoteLinkBeforeCaret(selection: selection) { return }
      guard selection.length == 0, selection.location > 0 else {
        super.deleteBackward(sender)
        return
      }

      let paragraphRange = ns.paragraphRange(
        for: NSRange(location: selection.location, length: 0)
      )
      if isEditable,
        ns.character(at: selection.location - 1) == 0x09,
        let item = bulletListItem(at: selection.location, string: ns),
        selection.location > item.contentRange.location
      {
        breakUndoCoalescing()
        performUndoGroup {
          registerSelectionUndo(selection)
          super.deleteBackward(sender)
          registerSelectionUndo(selectedRange())
        }
        breakUndoCoalescing()
        return
      }
      if let item = parsedListItem(in: paragraphRange, string: ns),
        case .bullet = item.parsed.style,
        selection.location == item.contentRange.location
      {
        removeBulletPrefix(in: paragraphRange, contentStart: item.contentRange.location)
        return
      }
      guard let item = checklistItem(in: paragraphRange, string: ns),
        item.contentRange.length == 0,
        selection.location == item.contentRange.location
      else {
        super.deleteBackward(sender)
        return
      }

      performUndoGroup {
        _ = replaceText(
          in: NSRange(
            location: item.markerRange.location,
            length: item.markerRange.length + 1
          ),
          with: "",
          selecting: NSRange(location: item.markerRange.location, length: 0)
        )
      }
    }

    /// Forward delete mirrors the Backspace path so the list, checklist and
    /// rendered-link structure holds in both directions.
    override func deleteForward(_ sender: Any?) {
      guard !hasMarkedText(), isEditable else {
        super.deleteForward(sender)
        return
      }
      let selection = selectedRange()
      let ns = string as NSString
      guard selection.length == 0,
        selection.location >= 0,
        selection.location < ns.length
      else {
        super.deleteForward(sender)
        return
      }
      if let link = NoteLinkParser.link(atUTF16Location: selection.location, in: string) {
        performUndoGroup {
          registerSelectionUndo(selection)
          _ = replaceText(
            in: link.range,
            with: "",
            selecting: NSRange(location: link.range.location, length: 0)
          )
        }
        return
      }
      if mergeNextListItem(at: selection.location, string: ns) { return }
      guard isSafeEditBoundary(selection.location, in: ns) else {
        let cluster = ns.rangeOfComposedCharacterSequence(at: selection.location)
        performUndoGroup {
          registerSelectionUndo(selection)
          _ = replaceText(
            in: cluster,
            with: "",
            selecting: NSRange(location: cluster.location, length: 0)
          )
        }
        return
      }
      super.deleteForward(sender)
    }

    /// A forward delete at the end of a list item joins the next item to this
    /// one, dropping the next indent and marker so only one marker survives.
    private func mergeNextListItem(at location: Int, string ns: NSString) -> Bool {
      let paragraphRange = ns.paragraphRange(for: NSRange(location: location, length: 0))
      guard let item = parsedListItem(in: paragraphRange, string: ns),
        location == NSMaxRange(item.contentRange),
        NSMaxRange(paragraphRange) < ns.length
      else { return false }
      let nextParagraph = ns.paragraphRange(
        for: NSRange(location: NSMaxRange(paragraphRange), length: 0)
      )
      guard let next = parsedListItem(in: nextParagraph, string: ns) else { return false }
      let mergeRange = NSRange(
        location: location,
        length: next.contentRange.location - location
      )
      guard mergeRange.length > 0 else { return false }
      performUndoGroup {
        registerSelectionUndo(selectedRange())
        _ = replaceText(
          in: mergeRange,
          with: "",
          selecting: NSRange(location: location, length: 0)
        )
      }
      return true
    }

    override func deleteWordBackward(_ sender: Any?) {
      guard !hasMarkedText() else {
        super.deleteWordBackward(sender)
        return
      }
      let selection = selectedRange()
      let ns = string as NSString
      guard selection.location != NSNotFound,
        selection.location >= 0,
        NSMaxRange(selection) <= ns.length
      else {
        super.deleteWordBackward(sender)
        return
      }
      if removeNoteLinkBeforeCaret(selection: selection) { return }
      guard selection.length == 0,
        selection.location > 0,
        let item = bulletListItem(at: selection.location, string: ns),
        selection.location == item.contentRange.location
      else {
        super.deleteWordBackward(sender)
        return
      }
      removeBulletPrefix(
        in: ns.paragraphRange(for: NSRange(location: selection.location, length: 0)),
        contentStart: item.contentRange.location
      )
    }

    /// Backspace removes a rendered note link as one unit. The stored token is
    /// `[label](fleck://note/<uuid>)`, so deleting one character of it either
    /// breaks the link or reveals the destination the label stands in for; the
    /// link's range is the unit the reader sees and therefore the unit deleted.
    /// A selection deletes everything it covers: the rest of the selection plus
    /// every link it touches, because a link left half-deleted stops parsing and
    /// shows its destination.
    private func removeNoteLinkBeforeCaret(selection: NSRange) -> Bool {
      let deletion: NSRange
      if selection.length == 0 {
        guard selection.location > 0,
          let link = NoteLinkParser.link(atUTF16Location: selection.location - 1, in: string)
        else { return false }
        deletion = link.range
      } else {
        let touched = NoteLinkParser.links(in: string).filter {
          NSIntersectionRange($0.range, selection).length > 0
        }
        guard let first = touched.first else { return false }
        deletion = touched.dropFirst().reduce(first.range) { NSUnionRange($0, $1.range) }
      }
      let range = NSUnionRange(deletion, selection)
      performUndoGroup {
        registerSelectionUndo(selection)
        _ = replaceText(
          in: range,
          with: "",
          selecting: NSRange(location: range.location, length: 0)
        )
      }
      return true
    }

    override func smartDeleteRange(forProposedRange proposedCharRange: NSRange) -> NSRange {
      let expanded = super.smartDeleteRange(forProposedRange: proposedCharRange)
      let ns = string as NSString
      guard expanded.length > 0,
        expanded.location != NSNotFound,
        expanded.location >= 0,
        NSMaxRange(expanded) <= ns.length,
        proposedCharRange.location != NSNotFound,
        proposedCharRange.location >= 0,
        NSMaxRange(proposedCharRange) <= ns.length
      else {
        return expanded
      }

      var location = expanded.location
      var end = NSMaxRange(expanded)
      if let prefix = bulletPrefixRange(
        in: ns.paragraphRange(for: NSRange(location: location, length: 0)),
        string: ns
      ), prefix.location <= location, location < NSMaxRange(prefix),
        NSIntersectionRange(proposedCharRange, prefix).length == 0
      {
        location = NSMaxRange(prefix)
      }
      if let prefix = bulletPrefixRange(
        in: ns.paragraphRange(for: NSRange(location: end - 1, length: 0)),
        string: ns
      ), prefix.location < end, end < NSMaxRange(prefix),
        NSIntersectionRange(proposedCharRange, prefix).length == 0
      {
        end = prefix.location
      }
      guard end > location else { return NSRange(location: location, length: 0) }
      return NSRange(location: location, length: end - location)
    }

    override func moveLeft(_ sender: Any?) {
      defer { snapSelectionToNoteLink() }
      let selection = selectedRange()
      let ns = string as NSString
      guard !hasMarkedText(),
        selection.length == 0,
        let item = bulletListItem(at: selection.location, string: ns),
        selection.location == item.contentRange.location,
        item.paragraphRange.location > 0
      else {
        super.moveLeft(sender)
        return
      }

      let previousParagraph = ns.paragraphRange(
        for: NSRange(location: item.paragraphRange.location - 1, length: 0)
      )
      let previousText = ns.substring(with: previousParagraph)
      let previousContentLength = previousText.trimmingCharacters(in: .newlines).utf16.count
      setSelectedRange(
        NSRange(location: previousParagraph.location + previousContentLength, length: 0)
      )
    }

    override func moveRight(_ sender: Any?) {
      super.moveRight(sender)
      snapSelectionToNoteLink()
    }

    override func moveUp(_ sender: Any?) {
      super.moveUp(sender)
      snapSelectionToNoteLink()
    }

    override func moveDown(_ sender: Any?) {
      super.moveDown(sender)
      snapSelectionToNoteLink()
    }

    override func moveWordLeft(_ sender: Any?) {
      super.moveWordLeft(sender)
      snapSelectionToNoteLink()
    }

    override func moveWordRight(_ sender: Any?) {
      super.moveWordRight(sender)
      snapSelectionToNoteLink()
    }

    override func resetCursorRects() {
      super.resetCursorRects()
      for item in checklistItems(in: visibleRect) {
        guard let hitRect = checklistHitRect(for: item.markerRange) else { continue }
        addCursorRect(hitRect, cursor: .arrow)
      }
      imageEditing.addCursorRects()
    }

    override func updateTrackingAreas() {
      super.updateTrackingAreas()
      if let checklistTrackingArea {
        removeTrackingArea(checklistTrackingArea)
      }
      let trackingArea = NSTrackingArea(
        rect: bounds,
        options: [.activeInKeyWindow, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
        owner: self,
        userInfo: ["fleckChecklistMarker": true]
      )
      checklistTrackingArea = trackingArea
      addTrackingArea(trackingArea)
    }

    override func mouseMoved(with event: NSEvent) {
      super.mouseMoved(with: event)
      let point = convert(event.locationInWindow, from: nil)
      updateHoveredChecklistMarker(at: point)
      if imageEditing.updateHoverCursor(at: point) {
        showsCommandLinkCursor = false
      } else {
        updateCommandLinkCursor(at: point, modifiers: event.modifierFlags)
      }
    }

    override func mouseExited(with event: NSEvent) {
      super.mouseExited(with: event)
      updateHoveredChecklistMarker(at: nil)
      imageEditing.clearHoverCursor()
      showsCommandLinkCursor = false
    }

    private func updateCommandLinkCursor(at point: NSPoint, modifiers: NSEvent.ModifierFlags) {
      if modifiers.contains(.command), isSelectable, visibleRect.contains(point),
        let index = characterIndex(atViewPoint: point),
        webLinkURL(at: index) != nil || noteLinkPresentationLinks.contains(where: { NSLocationInRange(index, $0.range) })
      {
        showsCommandLinkCursor = true
        NSCursor.pointingHand.set()
      } else if showsCommandLinkCursor {
        showsCommandLinkCursor = false
        if NSCursor.current === NSCursor.pointingHand { NSCursor.iBeam.set() }
      }
    }

    override func insertNewline(_ sender: Any?) {
      guard automaticLists, !hasMarkedText(), selectedRange().length == 0 else {
        super.insertNewline(sender)
        return
      }

      let ns = string as NSString
      let cursor = min(selectedRange().location, ns.length)
      let paragraphRange = ns.paragraphRange(for: NSRange(location: cursor, length: 0))
      let rawParagraph = ns.substring(with: paragraphRange)
      let paragraph = rawParagraph.trimmingCharacters(in: .newlines)
      let paragraphNumberStyle = numberStyleMetadata(at: paragraphRange.location)
      guard
        let parsed = EditorListEngine.parse(
          paragraph,
          preferredNumberStyle: paragraphNumberStyle
        )
      else {
        super.insertNewline(sender)
        return
      }

      if parsed.content.isEmpty {
        let indent = String(repeating: "    ", count: parsed.depth)
        let trailingNewline = rawParagraph.hasSuffix("\n") ? "\n" : ""
        _ = replaceText(
          in: paragraphRange,
          with: indent + trailingNewline,
          selecting: NSRange(location: paragraphRange.location + indent.utf16.count, length: 0)
        )
        return
      }

      guard
        let continuation = EditorListEngine.continuation(
          after: paragraph,
          preferredNumberStyle: paragraphNumberStyle
        )
      else {
        super.insertNewline(sender)
        return
      }
      performUndoGroup {
        guard let storage = textStorage else { return }
        let replacement = "\n" + continuation
        let insertionRange = selectedRange()
        let relativeInsertion = insertionRange.location - paragraphRange.location
        let attributedParagraph = NSMutableAttributedString(
          attributedString: storage.attributedSubstring(from: paragraphRange)
        )
        attributedParagraph.insert(
          NSAttributedString(string: replacement, attributes: typingAttributes),
          at: relativeInsertion
        )
        attributedParagraph.removeAttribute(
          .strikethroughStyle,
          range: NSRange(
            location: relativeInsertion,
            length: attributedParagraph.length - relativeInsertion
          )
        )
        _ = replaceAttributedText(
          in: paragraphRange,
          with: attributedParagraph,
          selecting: NSRange(
            location: insertionRange.location + replacement.utf16.count,
            length: 0
          )
        )
        typingAttributes[.strikethroughStyle] = 0
        renumberNumberedList(
          around: NSRange(
            location: paragraphRange.location,
            length: attributedParagraph.length
          )
        )
      }
    }

    override func insertTab(_ sender: Any?) {
      guard isEditable else { return }
      if hasMarkedText() {
        super.insertTab(sender)
        return
      }
      clearInlineImageTypingAttributes()
      let selection = selectedRange()
      let ns = string as NSString
      if caretTakesTabStop(at: selection, string: ns) {
        breakUndoCoalescing()
        performUndoGroup {
          registerSelectionUndo(selection)
          super.insertText("\t", replacementRange: selection)
          registerSelectionUndo(selectedRange())
        }
        breakUndoCoalescing()
        return
      }
      if selection.length == 0,
        selection.location != NSNotFound,
        selection.location >= 0,
        selection.location <= ns.length,
        let item = bulletListItem(at: selection.location, string: ns),
        !item.parsed.content.isEmpty,
        selection.location >= item.contentRange.location,
        selection.location <= NSMaxRange(item.contentRange)
      {
        guard let storage = textStorage else { return }
        let paragraphRange = item.paragraphRange
        let baselineParagraphStyle = EditorTypography.defaultParagraphStyle(
          family: configuredBodyFontFamily,
          fontSize: configuredBodyFontSize
        )
        let existingParagraphStyle =
          storage.attribute(.paragraphStyle, at: paragraphRange.location, effectiveRange: nil)
          as? NSParagraphStyle
        let paragraphStyle =
          (existingParagraphStyle ?? baselineParagraphStyle).mutableCopy()
          as! NSMutableParagraphStyle
        let defaultInterval = baselineParagraphStyle.defaultTabInterval
        let matchesDefaultTabLayout =
          EditorTypography.hasOnlyDefaultTabStops(paragraphStyle)
          && (paragraphStyle.defaultTabInterval == 0
            || abs(paragraphStyle.defaultTabInterval - defaultInterval) < 0.05)
        if matchesDefaultTabLayout,
          !ns.substring(with: paragraphRange).contains("\t")
        {
          paragraphStyle.tabStops = []
          paragraphStyle.defaultTabInterval = defaultInterval
        }

        let attributedParagraph = NSMutableAttributedString(
          attributedString: storage.attributedSubstring(from: paragraphRange)
        )
        attributedParagraph.addAttribute(
          .paragraphStyle,
          value: paragraphStyle,
          range: NSRange(location: 0, length: attributedParagraph.length)
        )
        var tabAttributes = typingAttributes
        tabAttributes[.paragraphStyle] = paragraphStyle
        attributedParagraph.insert(
          NSAttributedString(string: "\t", attributes: tabAttributes),
          at: selection.location - paragraphRange.location
        )
        performUndoGroup {
          registerSelectionUndo(selection)
          guard replaceAttributedText(
            in: paragraphRange,
            with: attributedParagraph,
            selecting: NSRange(location: selection.location + 1, length: 0)
          ) else { return }
          registerSelectionUndo(selectedRange())
        }
        return
      }
      indentSelectedLines(removing: false)
    }
    /// A caret takes a tab stop where it sits whenever its paragraph is not a
    /// list item. A list item keeps the nesting behaviour, and a range
    /// selection keeps indenting whole lines.
    private func caretTakesTabStop(at selection: NSRange, string ns: NSString) -> Bool {
      guard
        selection.length == 0,
        selection.location != NSNotFound,
        selection.location >= 0,
        selection.location <= ns.length
      else { return false }
      return parsedListItem(
        in: ns.paragraphRange(for: selection),
        string: ns
      ) == nil
    }

    override func insertBacktab(_ sender: Any?) {
      guard isEditable else { return }
      if hasMarkedText() {
        super.insertBacktab(sender)
        return
      }
      let selection = selectedRange()
      let ns = string as NSString
      guard caretTakesTabStop(at: selection, string: ns) else {
        indentSelectedLines(removing: true)
        return
      }
      removeTabStopBeforeCaret(at: selection, string: ns)
    }

    /// Removes one tab stop, a literal tab or up to one indent of spaces,
    /// immediately before the caret. The command is consumed either way, so
    /// Shift+Tab after a caret tab never re-indents the line as a side effect.
    private func removeTabStopBeforeCaret(at selection: NSRange, string ns: NSString) {
      let cursor = min(selection.location, ns.length)
      let lineStart = ns.lineRange(for: NSRange(location: cursor, length: 0)).location
      var start = cursor
      if start > lineStart, ns.character(at: start - 1) == 9 {
        start -= 1
      } else {
        while start > lineStart,
          cursor - start < EditorListEngine.indentation.utf16.count,
          ns.character(at: start - 1) == 32
        {
          start -= 1
        }
      }
      guard start < cursor else { return }
      breakUndoCoalescing()
      performUndoGroup {
        registerSelectionUndo(selection)
        _ = replaceText(
          in: NSRange(location: start, length: cursor - start),
          with: "",
          selecting: NSRange(location: start, length: 0)
        )
        registerSelectionUndo(selectedRange())
      }
      breakUndoCoalescing()
    }

    override func insertText(_ proposedString: Any, replacementRange: NSRange) {
      let insertString = insertionBelowChartMetadata(
        proposedString,
        at: replacementRange.location == NSNotFound ? selectedRange() : replacementRange
      )
      clearInlineImageTypingAttributes()
      let hasExplicitReplacementRange = replacementRange.location != NSNotFound
      let effectiveRange =
        hasExplicitReplacementRange
        ? normalizedBulletCaretRange(replacementRange)
        : selectedRange()
      let nativeReplacementRange =
        hasExplicitReplacementRange ? effectiveRange : replacementRange
      if automaticLists,
        effectiveRange.length == 0,
        insertString as? String == " "
      {
        let ns = string as NSString
        let cursor = min(effectiveRange.location, ns.length)
        let lineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
        let prefixRange = NSRange(
          location: lineRange.location,
          length: cursor - lineRange.location
        )
        let typedPrefix = ns.substring(with: prefixRange) + " "
        if let normalized = EditorListEngine.normalizeTypedPrefix(typedPrefix) {
          _ = replaceText(
            in: prefixRange,
            with: normalized,
            selecting: NSRange(
              location: prefixRange.location + normalized.utf16.count,
              length: 0
            )
          )
          return
        }
      }
      if let plainText = insertString as? String {
        let text = NSAttributedString(string: plainText, attributes: typingAttributes)
        let completedText = completedChecklistInsertion(
          text, replacing: effectiveRange, clearingInheritedContinuation: true
        )
        if !completedText.isEqual(to: text) {
          let insertionRange = replacementRange.location == NSNotFound && hasMarkedText()
            ? markedRange() : effectiveRange
          let originalLength = (string as NSString).length
          let changeGeneration = textChangeGeneration
          performUndoGroup {
            super.insertText(completedText, replacementRange: nativeReplacementRange)
            guard textChangeGeneration > changeGeneration, let storage = textStorage else { return }
            let insertedLength = storage.length - originalLength + insertionRange.length
            guard insertionRange.location >= 0,
              insertionRange.location <= storage.length,
              insertedLength > 0,
              insertedLength <= storage.length - insertionRange.location
            else { return }
            let insertedRange = NSRange(location: insertionRange.location, length: insertedLength)
            let nativeText = storage.attributedSubstring(from: insertedRange)
            let normalizedText = completedChecklistInsertion(
              nativeText, replacing: insertedRange, clearingInheritedContinuation: true
            )
            if !normalizedText.isEqual(to: nativeText) {
              _ = replaceAttributedText(
                in: insertedRange, with: normalizedText, selecting: selectedRange()
              )
            }
          }
          return
        }
      } else if let text = insertString as? NSAttributedString {
        super.insertText(
          completedChecklistInsertion(text, replacing: effectiveRange),
          replacementRange: nativeReplacementRange
        )
        return
      }
      super.insertText(insertString, replacementRange: nativeReplacementRange)
    }

    /// Text typed where a hidden chart marker ends starts its own line, so the
    /// saved chart metadata stays intact instead of absorbing the new text.
    private func insertionBelowChartMetadata(_ insertString: Any, at range: NSRange) -> Any {
      guard !hasMarkedText(),
        let lineEnding = (superview as? NativeEditorDocumentView)?.inlineCharts
          .hiddenMarkerLineEnding(endingAt: range.location)
      else { return insertString }
      if let text = insertString as? String {
        guard let first = text.unicodeScalars.first, !CharacterSet.newlines.contains(first)
        else { return insertString }
        return lineEnding + text
      }
      guard let text = insertString as? NSAttributedString,
        let first = text.string.unicodeScalars.first, !CharacterSet.newlines.contains(first)
      else { return insertString }
      let result = NSMutableAttributedString(
        string: lineEnding,
        attributes: withoutInlineImageAttachment(text.attributes(at: 0, effectiveRange: nil)))
      result.append(text)
      return result
    }

    /// Starts a new line below a hidden chart marker before composed
    /// text lands where the marker ends, keeping any selection after it.
    private func openLineBelowChartMetadata() {
      let selection = selectedRange()
      guard !hasMarkedText(), selection.location != NSNotFound,
        let lineEnding = (superview as? NativeEditorDocumentView)?.inlineCharts
          .hiddenMarkerLineEnding(endingAt: selection.location)
      else { return }
      replaceText(
        in: NSRange(location: selection.location, length: 0),
        with: lineEnding,
        selecting: NSRange(location: selection.location + lineEnding.utf16.count, length: selection.length)
      )
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
      if replacementRange.location == NSNotFound { openLineBelowChartMetadata() }
      super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }

    /// Refuses an edit that would change part of a hidden chart marker, join
    /// other text onto its line, or break the separator tying it to its table.
    fileprivate func chartMetadataSurvives(_ range: NSRange, replacement: String?) -> Bool {
      guard range.location != NSNotFound, let replacement,
        let charts = (superview as? NativeEditorDocumentView)?.inlineCharts, charts.hasHiddenCharacters
      else { return true }
      let text = string as NSString
      func isLineBreak(_ character: unichar?) -> Bool {
        character.map { $0 == 0x0A || $0 == 0x0D } ?? true
      }
      for (marker, separator, allowsDirectAttachment) in charts.hiddenChartBoundaries {
        if range.location <= marker.location && NSMaxRange(range) >= NSMaxRange(marker) && range.length > 0 {
          continue
        }
        if range.location < NSMaxRange(marker) && NSMaxRange(range) > marker.location { return false }
        if range.location > marker.location && range.location < NSMaxRange(marker) { return false }
        if NSIntersectionRange(range, separator).length > 0
          || (range.location > separator.location && range.location <= marker.location)
          || (range.location == separator.location && range.length == 0
            && replacement.rangeOfCharacter(from: .newlines) != nil)
        {
          guard allowsDirectAttachment, range.location >= separator.location, NSMaxRange(range) <= marker.location
          else { return false }
          let existing = text.substring(with: separator) as NSString
          let local = NSRange(location: range.location - separator.location, length: range.length)
          let updated = existing.replacingCharacters(in: local, with: replacement)
          let lines = updated.split(omittingEmptySubsequences: false, whereSeparator: {
            switch $0 {
            case "\n", "\r", "\r\n", "\u{85}", "\u{2028}", "\u{2029}": true
            default: false
            }
          })
          guard (2...3).contains(lines.count), lines.first?.isEmpty == true, lines.last?.isEmpty == true,
            lines.count == 2 || lines[1].trimmingCharacters(in: .whitespaces).isEmpty
          else { return false }
          continue
        }
        if range.location == NSMaxRange(marker) {
          let after = replacement.utf16.first
            ?? (NSMaxRange(range) < text.length ? text.character(at: NSMaxRange(range)) : nil)
          if !isLineBreak(after) { return false }
        }
        if NSMaxRange(range) == marker.location {
          let before = replacement.utf16.last ?? (range.location > 0 ? text.character(at: range.location - 1) : nil)
          if !isLineBreak(before) { return false }
        }
      }
      return true
    }

    private func completedChecklistInsertion(
      _ text: NSAttributedString,
      replacing range: NSRange,
      clearingInheritedContinuation: Bool = false
    ) -> NSAttributedString {
      let ns = string as NSString
      guard text.length > 0,
        range.location != NSNotFound,
        range.location >= 0,
        range.location <= ns.length,
        range.length <= ns.length - range.location,
        let item = checklistItem(
          in: ns.paragraphRange(for: NSRange(location: range.location, length: 0)), string: ns
        ),
        item.completed,
        range.location >= item.contentRange.location,
        range.location <= NSMaxRange(item.contentRange)
      else { return text }
      var contentsEnd = 0
      (text.string as NSString).getParagraphStart(
        nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: 0, length: 0)
      )
      let result = NSMutableAttributedString(attributedString: text)
      if contentsEnd > 0 {
        result.addAttribute(
          .strikethroughStyle,
          value: NSUnderlineStyle.single.rawValue,
          range: NSRange(location: 0, length: contentsEnd)
        )
      }
      if clearingInheritedContinuation, contentsEnd < result.length {
        result.removeAttribute(
          .strikethroughStyle,
          range: NSRange(location: contentsEnd, length: result.length - contentsEnd)
        )
      }
      return result
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
      let inherited = [.fileURL] + super.readablePasteboardTypes.filter { $0 != .fileURL }
      guard inlineImageStore != nil else { return inherited }
      let managedTypes = [Self.managedImageReferenceType, Self.projectedSelectionType, .fileURL, .png, .tiff]
      return managedTypes + inherited.filter { !managedTypes.contains($0) }
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
      [.fileURL] + super.acceptableDragTypes.filter { $0 != .fileURL }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
      let previous = isPerformingNativeDrop
      isPerformingNativeDrop = true
      defer { isPerformingNativeDrop = previous }
      return super.performDragOperation(sender)
    }

    override func readSelection(from pasteboard: NSPasteboard) -> Bool {
      guard pasteboard.name != .drag else {
        return super.readSelection(from: pasteboard)
      }
      if let projected = projectedSelectionPaste(from: pasteboard) {
        return insertProjectedPaste(projected)
          || super.readSelection(from: pasteboard)
      }
      if let inlineImageStore,
        let reference = pasteboard.string(forType: Self.managedImageReferenceType),
        let projected = projectedManagedImageReference(reference, store: inlineImageStore)
      {
        return insertProjectedPaste(projected)
          || super.readSelection(from: pasteboard)
      }
      if let inlineImageStore,
        (pasteboard.types ?? []).contains(where: { Self.isInlineImagePasteboardType($0) })
      {
        for type in Self.referencePasteboardTypes {
          if let projected = projectedManagedReferencePaste(
            from: pasteboard,
            type: type,
            store: inlineImageStore
          ) {
            return insertProjectedPaste(projected)
              || super.readSelection(from: pasteboard)
          }
        }
      }
      if let inlineImageStore,
        let type = preferredPasteboardType(
          from: pasteboard.types ?? [],
          restrictedToTypesFrom: readablePasteboardTypes
        ),
        let projected = projectedManagedReferencePaste(
          from: pasteboard,
          type: type,
          store: inlineImageStore
        )
      {
        return insertProjectedPaste(projected)
          || super.readSelection(from: pasteboard)
      }
      if let inlineImageStore, pasteboard.availableType(from: Self.publicImagePasteboardTypes) != nil {
        if pasteboard.availableType(from: [.fileURL]) != nil,
          let urls = declaredImageFileURLs(from: pasteboard, store: inlineImageStore)
        {
          return readImageFiles(urls, from: pasteboard, store: inlineImageStore)
        }
        let richTypes: [NSPasteboard.PasteboardType] = [.rtfd, .rtf]
        for richType in richTypes where pasteboard.types?.contains(richType) == true {
          if super.readSelection(from: pasteboard, type: richType) { return true }
        }
        if let richText = Self.richClipboardText(from: pasteboard), richText.length > 0,
          insertProjectedPaste(richText)
        {
          return true
        }
        if readRasterImage(from: pasteboard, store: inlineImageStore) {
          return true
        }
        let otherTypes = readablePasteboardTypes.filter {
          !Self.isInlineImagePasteboardType($0)
            && $0 != Self.managedImageReferenceType && $0 != Self.projectedSelectionType
        }
        guard let fallback = preferredPasteboardType(
          from: pasteboard.types ?? [], restrictedToTypesFrom: otherTypes
        ) else { return false }
        return readSelection(from: pasteboard, type: fallback)
      }
      return super.readSelection(from: pasteboard)
    }

    override func readSelection(
      from pasteboard: NSPasteboard,
      type: NSPasteboard.PasteboardType
    ) -> Bool {
      if type == Self.projectedSelectionType {
        if let projected = projectedSelectionPaste(from: pasteboard) {
          return insertProjectedPaste(projected)
        }
        let publicTypes = readablePasteboardTypes.filter {
          $0 != Self.projectedSelectionType && $0 != Self.managedImageReferenceType
        }
        guard let fallback = preferredPasteboardType(
          from: pasteboard.types ?? [],
          restrictedToTypesFrom: publicTypes
        ) else { return false }
        return readSelection(from: pasteboard, type: fallback)
      }
      if type == Self.managedImageReferenceType,
        let inlineImageStore,
        let reference = pasteboard.string(forType: type),
        let projected = projectedManagedImageReference(reference, store: inlineImageStore)
      {
        return insertProjectedPaste(projected)
          || super.readSelection(from: pasteboard, type: type)
      }
      if type == Self.managedImageReferenceType, let inlineImageStore {
        return readRasterImage(from: pasteboard, store: inlineImageStore)
      }
      if pasteboard.name != .drag, let inlineImageStore, Self.isInlineImagePasteboardType(type) {
        return readRasterImage(from: pasteboard, type: type, store: inlineImageStore)
      }
      if let inlineImageStore,
        let projected = projectedManagedReferencePaste(
          from: pasteboard,
          type: type,
          store: inlineImageStore
        )
      {
        return insertProjectedPaste(projected)
          || super.readSelection(from: pasteboard, type: type)
      }
      guard type == .fileURL else {
        if pasteboard.name != .drag,
          (superview as? NativeEditorDocumentView)?.inlineCharts
            .hiddenMarkerLineEnding(endingAt: selectedRange().location) != nil,
          let content = Self.pasteboardText(from: pasteboard, type: type)
        {
          let insertion = type == .string
            ? NSAttributedString(string: content.string, attributes: pasteDestinationAttributes(for: selectedRange()))
            : content
          return insertProjectedPaste(insertion)
        }
        return super.readSelection(from: pasteboard, type: type)
      }
      guard let inlineImageStore,
        let urls = declaredImageFileURLs(from: pasteboard, store: inlineImageStore)
      else { return fallbackFileURLRead(from: pasteboard) }
      return readImageFiles(urls, from: pasteboard, store: inlineImageStore)
    }

    private func declaredImageFileURLs(from pasteboard: NSPasteboard, store: InlineNoteImageStore) -> [URL]? {
      let urls = (pasteboard.readObjects(
        forClasses: [NSURL.self],
        options: [.urlReadingFileURLsOnly: true]
      ) as? [URL]) ?? []
      return !urls.isEmpty && urls.allSatisfy(store.isDeclaredImageFile) ? urls : nil
    }

    private func readImageFiles(_ urls: [URL], from pasteboard: NSPasteboard, store: InlineNoteImageStore) -> Bool {
      let imported: [InlineNoteImageImport]
      do {
        imported = try urls.map(store.importImage)
      } catch let error as InlineNoteImageError {
        onInlineImageError?(error.message)
        return fallbackFileURLRead(from: pasteboard)
      } catch {
        onInlineImageError?(InlineNoteImageError.importFailed.message)
        return fallbackFileURLRead(from: pasteboard)
      }

      var attributes = pasteDestinationAttributes(for: selectedRange())
      attributes.removeValue(forKey: .attachment)
      attributes.removeValue(forKey: .link)
      let insertion = NSMutableAttributedString()
      for (index, item) in imported.enumerated() {
        if index > 0 {
          insertion.append(NSAttributedString(string: "\n", attributes: attributes))
        }
        let reference = NSAttributedString(string: item.reference, attributes: attributes)
        guard let attachment = store.projectedAttachment(for: reference) else {
          onInlineImageError?(InlineNoteImageError.unsupportedImage.message)
          return fallbackFileURLRead(from: pasteboard)
        }
        insertion.append(attachment)
      }
      let range = selectedRange()
      let pasted = insertionBelowChartMetadata(insertion, at: range) as? NSAttributedString ?? insertion
      var inserted = false
      performUndoGroup {
        inserted = replaceAttributedText(
          in: range,
          with: pasted,
          selecting: NSRange(location: range.location + pasted.length, length: 0)
        )
        if inserted {
          undoManager?.setActionName(imported.count == 1 ? "Insert Image" : "Insert Images")
        }
      }
      return inserted || fallbackFileURLRead(from: pasteboard)
    }

    private func fallbackFileURLRead(from pasteboard: NSPasteboard) -> Bool {
      if isPerformingNativeDrop,
        pasteboard.types?.contains(Self.legacyFilenamesPasteboardType) == true
      {
        return super.readSelection(
          from: pasteboard,
          type: Self.legacyFilenamesPasteboardType
        )
      }
      return super.readSelection(from: pasteboard, type: .fileURL)
    }

    private func readRasterImage(
      from pasteboard: NSPasteboard,
      type: NSPasteboard.PasteboardType? = nil,
      store: InlineNoteImageStore
    ) -> Bool {
      guard isEditable else { return false }
      var failure: InlineNoteImageError?
      for candidate in type.map({ [$0] }) ?? [.png, .tiff] {
        guard let data = pasteboard.data(forType: candidate) else { continue }
        do {
          let imported = try store.importImage(data: data)
          guard let attachment = projectedManagedImageReference(imported.reference, store: store)
          else { throw InlineNoteImageError.unsupportedImage }
          return insertProjectedPaste(attachment)
        } catch {
          failure = error as? InlineNoteImageError ?? .importFailed
        }
      }
      if let failure { onInlineImageError?(failure.message) }
      return false
    }

    private func projectedManagedReferencePaste(
      from pasteboard: NSPasteboard,
      type: NSPasteboard.PasteboardType,
      store: InlineNoteImageStore
    ) -> NSAttributedString? {
      let source: NSAttributedString
      if type == .rtf || type.rawValue == "NeXT Rich Text Format v1.0 pasteboard type" {
        guard let data = pasteboard.data(forType: type) ?? pasteboard.data(forType: .rtf),
          let decoded = try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
          ),
          !Self.containsAttachment(in: decoded)
        else { return nil }
        source = decoded
      } else if type == .string || type.rawValue == "NSStringPboardType" {
        guard let text = pasteboard.string(forType: type) ?? pasteboard.string(forType: .string)
        else { return nil }
        source = NSAttributedString(
          string: text,
          attributes: pasteDestinationAttributes(for: selectedRange())
        )
      } else {
        return nil
      }
      let projected = store.projectedContent(from: source)
      return Self.containsInlineImage(in: projected) ? projected : nil
    }

    private func insertProjectedPaste(_ insertion: NSAttributedString) -> Bool {
      let range = selectedRange()
      let pasted = insertionBelowChartMetadata(insertion, at: range) as? NSAttributedString ?? insertion
      var inserted = false
      performUndoGroup {
        inserted = replaceAttributedText(
          in: range,
          with: pasted,
          selecting: NSRange(location: range.location + pasted.length, length: 0)
        )
        if inserted { undoManager?.setActionName("Paste") }
      }
      return inserted
    }

    private static func containsInlineImage(in text: NSAttributedString) -> Bool {
      var found = false
      text.enumerateAttribute(
        .attachment,
        in: NSRange(location: 0, length: text.length)
      ) { value, _, stop in
        guard value is InlineNoteImageAttachment else { return }
        found = true
        stop.pointee = true
      }
      return found
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
      if selectedImageCopy() != nil { return Self.managedImagePasteboardTypes }
      return selectedRanges.map(\.rangeValue).contains { containsInlineImage(in: $0) }
        ? Self.mixedSelectionPasteboardTypes
        : super.writablePasteboardTypes
    }

    override func copy(_ sender: Any?) {
      if let image = selectedImageCopy() {
        _ = writeManagedImageCopy(image.attachment, to: NSPasteboard.general)
        return
      }
      let selections = selectedRanges.map(\.rangeValue)
      if selections.contains(where: { containsInlineImage(in: $0) }) {
        _ = writeMixedSelectionCopy(selections, to: NSPasteboard.general)
        return
      }
      super.copy(sender)
    }

    override func writeSelection(
      to pasteboard: NSPasteboard,
      types: [NSPasteboard.PasteboardType]
    ) -> Bool {
      let selections = selectedRanges.map(\.rangeValue)
      if pasteboard.name == .drag {
        guard selections.contains(where: { containsInlineImage(in: $0) }),
          let projection = projectedCopy(selections: selections)
        else {
          return super.writeSelection(to: pasteboard, types: types)
        }
        let exportTypes = types.compactMap(Self.copyFormat(for:))
        guard !exportTypes.isEmpty else { return false }
        pasteboard.declareTypes(exportTypes, owner: nil)
        return exportTypes.allSatisfy { format in
          writeProjectedSelection(
            projection.selections,
            from: projection.source,
            to: pasteboard,
            format: format
          )
        }
      }
      let expandedSelections = expandedCopySelections(selections)
      if let image = selectedImageCopy(),
        types.contains(where: { Self.isInlineImagePasteboardType($0) })
      {
        return writeManagedImageCopy(image.attachment, to: pasteboard)
      }
      let containsImages = selections.contains { containsInlineImage(in: $0) }
      if containsImages {
        let textOnly = !types.isEmpty
          && types.allSatisfy { Self.copyFormat(for: $0) != nil }
        if textOnly {
          return writeSanitizedTextSelection(
            expandedSelections,
            to: pasteboard,
            types: types
          )
        }
        return writeMixedSelectionCopy(selections, to: pasteboard)
      }
      let exportsText = !types.isEmpty
        && types.allSatisfy { $0 == .rtf || $0 == .string }
        && selections.contains { $0.length > 0 }
      guard expandedSelections != selections || containsImages || exportsText,
        let projection = projectedCopy(selections: expandedSelections)
      else {
        return super.writeSelection(to: pasteboard, types: types)
      }

      let exportTypes = projection.containsImages
        ? types.filter { Self.copyFormat(for: $0) != nil }
        : types
      guard !exportTypes.isEmpty else { return false }
      if !projection.containsImages && !exportsText {
        return writeExportedSelection(projection, to: pasteboard, types: exportTypes)
      }
      return writeProjectedSelection(
        projection.selections,
        from: projection.source,
        to: pasteboard,
        types: exportTypes
      )
    }

    private func expandedCopySelections(_ selections: [NSRange]) -> [NSRange] {
      let ns = string as NSString
      return selections.map { selection -> NSRange in
        guard selection.length > 0,
          selection.location != NSNotFound,
          selection.location >= 0,
          selection.location <= ns.length,
          selection.length <= ns.length - selection.location,
          let item = bulletListItem(at: selection.location, string: ns),
          selection.location == item.contentRange.location,
          NSMaxRange(selection) >= NSMaxRange(item.contentRange)
        else {
          return selection
        }
        return NSRange(
          location: item.paragraphRange.location,
          length: NSMaxRange(selection) - item.paragraphRange.location
        )
      }
    }

    private func projectedCopy(
      selections: [NSRange]
    ) -> (source: NSAttributedString, selections: [NSRange], containsImages: Bool)? {
      guard let storage = textStorage else { return nil }
      let display = NSAttributedString(attributedString: storage)
      return (
        InlineNoteImageProjection.expanded(display),
        selections.map {
          InlineNoteImageProjection.sourceRange(forDisplayRange: $0, in: display)
        },
        Self.containsInlineImage(in: display)
      )
    }

    private static func copyFormat(
      for type: NSPasteboard.PasteboardType
    ) -> NSPasteboard.PasteboardType? {
      if type == .rtf || type.rawValue == "NeXT Rich Text Format v1.0 pasteboard type" {
        return .rtf
      }
      if type == .string || type.rawValue == "NSStringPboardType" {
        return .string
      }
      return nil
    }

    private func writeExportedSelection(
      _ projection: (source: NSAttributedString, selections: [NSRange], containsImages: Bool),
      to pasteboard: NSPasteboard,
      types: [NSPasteboard.PasteboardType]
    ) -> Bool {
      let exporter = NSTextView(frame: bounds)
      exporter.isRichText = isRichText
      exporter.textStorage?.setAttributedString(projection.source)
      exporter.setSelectedRanges(
        projection.selections.map { NSValue(range: $0) },
        affinity: selectionAffinity,
        stillSelecting: false
      )
      return exporter.writeSelection(to: pasteboard, types: types)
    }

    private func writeProjectedSelection(
      _ selections: [NSRange],
      from source: NSAttributedString,
      to pasteboard: NSPasteboard,
      types: [NSPasteboard.PasteboardType]
    ) -> Bool {
      let formats = Set(types.compactMap(Self.copyFormat(for:)))
      guard !formats.isEmpty else { return false }
      let item = NSPasteboardItem()
      guard let exportText = projectedExportText(selections, from: source) else { return false }
      if formats.contains(.rtf) {
        guard let data = try? exportText.data(
          from: NSRange(location: 0, length: exportText.length),
          documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        ), item.setData(data, forType: .rtf) else { return false }
      }
      if formats.contains(.string), !item.setString(exportText.string, forType: .string) {
        return false
      }
      guard !item.types.isEmpty else { return false }
      pasteboard.clearContents()
      return pasteboard.writeObjects([item])
    }

    private func writeProjectedSelection(
      _ selections: [NSRange],
      from source: NSAttributedString,
      to pasteboard: NSPasteboard,
      format: NSPasteboard.PasteboardType
    ) -> Bool {
      guard let exportText = projectedExportText(selections, from: source) else { return false }
      if format == .rtf {
        guard let data = try? exportText.data(
          from: NSRange(location: 0, length: exportText.length),
          documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        ) else { return false }
        return pasteboard.setData(data, forType: .rtf)
      }
      return pasteboard.setString(exportText.string, forType: .string)
    }

    private func projectedExportText(
      _ selections: [NSRange],
      from source: NSAttributedString
    ) -> NSAttributedString? {
      guard !selections.isEmpty,
        selections.allSatisfy({
          $0.location != NSNotFound
            && $0.location >= 0
            && $0.length >= 0
            && $0.location <= source.length
            && $0.length <= source.length - $0.location
        })
      else { return nil }

      let copiedText = NSMutableAttributedString(string: "")
      for (index, selection) in selections.enumerated() {
        if index > 0 {
          copiedText.append(NSAttributedString(string: "\n"))
        }
        copiedText.append(source.attributedSubstring(from: selection))
      }
      return Self.clipboardSafeAttributedString(copiedText)
    }

    private static func clipboardSafeAttributedString(
      _ text: NSAttributedString
    ) -> NSAttributedString {
      let result = NSMutableAttributedString(attributedString: text)
      guard result.length > 0 else { return result }
      var convertedColors: [(key: NSAttributedString.Key, range: NSRange, color: NSColor)] = []
      result.enumerateAttributes(
        in: NSRange(location: 0, length: result.length)
      ) { attributes, range, _ in
        for (key, value) in attributes {
          guard let color = value as? NSColor,
            let converted = color.usingColorSpace(.deviceRGB)
          else { continue }
          convertedColors.append((key, range, converted))
        }
      }
      for (key, range, color) in convertedColors {
        result.addAttribute(key, value: color, range: range)
      }
      return result
    }

    override func writeSelection(
      to pasteboard: NSPasteboard,
      type: NSPasteboard.PasteboardType
    ) -> Bool {
      let selections = selectedRanges.map(\.rangeValue)
      if pasteboard.name == .drag {
        if Self.isInlineImagePasteboardType(type), selectedInlineImage() != nil { return false }
        guard let format = Self.copyFormat(for: type),
          selections.contains(where: { containsInlineImage(in: $0) }),
          let projection = projectedCopy(selections: selections)
        else {
          return super.writeSelection(to: pasteboard, type: type)
        }
        return writeProjectedSelection(
          projection.selections,
          from: projection.source,
          to: pasteboard,
          format: format
        )
      }
      let expandedSelections = expandedCopySelections(selections)
      if let image = selectedImageCopy(), Self.isInlineImagePasteboardType(type) {
        guard let bitmap = bitmapForImageCopy(image.attachment),
          let data = bitmap.representation(using: type == .png ? .png : .tiff, properties: [:])
        else { return false }
        return pasteboard.setData(data, forType: type)
      }
      let containsImages = selections.contains { containsInlineImage(in: $0) }
      if containsImages, let requestedFormat = Self.copyFormat(for: type)
      {
        return writeSanitizedTextFlavor(
          requestedFormat,
          requestedType: type,
          selections: expandedSelections,
          to: pasteboard
        )
      }
      if containsImages, selectedImageCopy() == nil, type == .html || type == .rtfd {
        return writeMixedSelectionFlavor(
          type,
          selections: selections,
          to: pasteboard
        )
      }
      let exportsText = (type == .rtf || type == .string)
        && textStorage != nil
        && selections.contains { $0.length > 0 }
      guard expandedSelections != selections || containsImages || exportsText,
        let projection = projectedCopy(selections: expandedSelections)
      else {
        return super.writeSelection(to: pasteboard, type: type)
      }
      if containsImages, Self.copyFormat(for: type) == nil { return false }
      guard let format = Self.copyFormat(for: type) else {
        guard !projection.containsImages else { return false }
        return writeExportedSelection(projection, to: pasteboard, types: [type])
      }
      return writeProjectedSelection(
        projection.selections,
        from: projection.source,
        to: pasteboard,
        format: format
      )
    }

    private func containsInlineImage(in range: NSRange) -> Bool {
      guard let storage = textStorage,
        range.location != NSNotFound,
        range.location >= 0,
        NSMaxRange(range) <= storage.length,
        range.length > 0
      else { return false }
      var found = false
      storage.enumerateAttribute(.attachment, in: range) { value, _, stop in
        guard value is InlineNoteImageAttachment else { return }
        found = true
        stop.pointee = true
      }
      return found
    }

    private func selectedInlineImage() -> (attachment: InlineNoteImageAttachment, range: NSRange)? {
      let ranges = selectedRanges.map(\.rangeValue)
      guard ranges.count == 1, let range = ranges.first,
        let attachment = inlineImageAttachment(in: range)
      else { return nil }
      return (attachment, range)
    }

    private func selectedImageCopy() -> (attachment: InlineNoteImageAttachment, range: NSRange)? {
      let ranges = selectedRanges.map(\.rangeValue)
      guard ranges.count == 1, let range = ranges.first, range.length > 0,
        let storage = textStorage,
        range.location != NSNotFound,
        range.location >= 0,
        NSMaxRange(range) <= storage.length
      else { return nil }
      var attachment: InlineNoteImageAttachment?
      var rejects = false
      storage.enumerateAttribute(.attachment, in: range) { value, _, _ in
        guard let image = value as? InlineNoteImageAttachment else {
          if value != nil { rejects = true }
          return
        }
        if attachment != nil { rejects = true }
        attachment = image
      }
      guard !rejects, let image = attachment else { return nil }
      let ns = storage.string as NSString
      for index in range.location..<NSMaxRange(range) {
        if storage.attribute(.attachment, at: index, effectiveRange: nil)
          is InlineNoteImageAttachment
        {
          continue
        }
        let character = ns.substring(with: NSRange(location: index, length: 1))
        guard character.unicodeScalars.allSatisfy({
          CharacterSet.whitespacesAndNewlines.contains($0)
        }) else { return nil }
      }
      return (image, range)
    }

    private func projectedManagedImageReference(
      _ reference: String,
      store: InlineNoteImageStore
    ) -> NSAttributedString? {
      let source = NSAttributedString(string: reference)
      guard let attachment = store.projectClipboardReferences(in: source)
        ?? store.projectedAttachment(for: source), attachment.length == 1
      else { return nil }
      let projected = NSMutableAttributedString(attributedString: attachment)
      var attributes = pasteDestinationAttributes(for: selectedRange())
      attributes.removeValue(forKey: .attachment)
      attributes.removeValue(forKey: .link)
      projected.addAttributes(
        attributes,
        range: NSRange(location: 0, length: projected.length)
      )
      return projected
    }

    @discardableResult
    func writeManagedImageCopy(
      _ image: InlineNoteImageAttachment,
      to pasteboard: NSPasteboard
    ) -> Bool {
      guard let bitmap = bitmapForImageCopy(image) else { return false }
      let item = NSPasteboardItem()
      var wrotePublicImage = false
      for type in Self.publicImagePasteboardTypes {
        guard let data = bitmap.representation(
          using: type == .png ? .png : .tiff, properties: [:]
        ) else { continue }
        guard item.setData(data, forType: type) else { return false }
        wrotePublicImage = true
      }
      guard wrotePublicImage else { return false }
      if let reference = inlineImageStore?.clipboardReference(for: image),
        !item.setString(reference, forType: Self.managedImageReferenceType)
      { return false }
      pasteboard.clearContents()
      return pasteboard.writeObjects([item])
    }

    private struct MixedClipboardPayload {
      let html: Data
      let rtfd: Data
      let rtf: Data
      let plain: String
      let canonical: Data?
    }

    private func mixedClipboardPayload(_ selections: [NSRange]) -> MixedClipboardPayload? {
      let displaySelections = expandedCopySelections(selections)
      guard let display = mixedClipboardDisplay(displaySelections),
        let html = htmlClipboardData(for: display),
        let rtfd = rtfdClipboardData(for: display)
      else { return nil }
      let sanitized = sanitizedSelectionText(display)
      guard let rtf = try? sanitized.data(
        from: NSRange(location: 0, length: sanitized.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
      ) else { return nil }
      return MixedClipboardPayload(
        html: html,
        rtfd: rtfd,
        rtf: rtf,
        plain: sanitized.string,
        canonical: canonicalSelectionRTF(display)
      )
    }

    private func writeMixedSelectionCopy(
      _ selections: [NSRange],
      to pasteboard: NSPasteboard
    ) -> Bool {
      guard let payload = mixedClipboardPayload(selections) else { return false }
      let item = NSPasteboardItem()
      guard item.setData(payload.html, forType: .html),
        item.setData(payload.rtfd, forType: .rtfd),
        item.setData(payload.rtf, forType: .rtf),
        item.setString(payload.plain, forType: .string)
      else { return false }
      if let canonical = payload.canonical,
        !item.setData(canonical, forType: Self.projectedSelectionType)
      { return false }
      pasteboard.clearContents()
      return pasteboard.writeObjects([item])
    }

    private func writeMixedSelectionFlavor(
      _ type: NSPasteboard.PasteboardType,
      selections: [NSRange],
      to pasteboard: NSPasteboard
    ) -> Bool {
      guard let payload = mixedClipboardPayload(selections) else { return false }
      if type == .html { return pasteboard.setData(payload.html, forType: .html) }
      if type == .rtfd { return pasteboard.setData(payload.rtfd, forType: .rtfd) }
      return false
    }

    private func sanitizedTextPayload(
      _ selections: [NSRange]
    ) -> (rtf: Data, plain: String)? {
      guard let display = mixedClipboardDisplay(selections) else { return nil }
      let sanitized = sanitizedSelectionText(display)
      guard let rtf = try? sanitized.data(
        from: NSRange(location: 0, length: sanitized.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
      ) else { return nil }
      return (rtf: rtf, plain: sanitized.string)
    }

    private func writeSanitizedTextSelection(
      _ selections: [NSRange],
      to pasteboard: NSPasteboard,
      types: [NSPasteboard.PasteboardType]
    ) -> Bool {
      guard let payload = sanitizedTextPayload(selections) else { return false }
      let item = NSPasteboardItem()
      for type in types {
        guard let format = Self.copyFormat(for: type) else { return false }
        if format == .rtf {
          guard item.setData(payload.rtf, forType: .rtf) else { return false }
        } else {
          guard item.setString(payload.plain, forType: .string) else { return false }
        }
      }
      pasteboard.clearContents()
      return pasteboard.writeObjects([item])
    }

    private func writeSanitizedTextFlavor(
      _ format: NSPasteboard.PasteboardType,
      requestedType: NSPasteboard.PasteboardType,
      selections: [NSRange],
      to pasteboard: NSPasteboard
    ) -> Bool {
      guard let payload = sanitizedTextPayload(selections) else { return false }
      let canonical: NSPasteboard.PasteboardType = format == .rtf ? .rtf : .string
      for type in Set([requestedType, canonical]) {
        if format == .rtf {
          guard pasteboard.setData(payload.rtf, forType: type) else { return false }
        } else {
          guard pasteboard.setString(payload.plain, forType: type) else { return false }
        }
      }
      return true
    }

    private func mixedClipboardDisplay(_ selections: [NSRange]) -> NSAttributedString? {
      guard let storage = textStorage, !selections.isEmpty else { return nil }
      let display = NSAttributedString(attributedString: storage)
      let joined = NSMutableAttributedString(string: "")
      for (index, range) in selections.enumerated() {
        guard range.location != NSNotFound,
          range.location >= 0,
          NSMaxRange(range) <= display.length
        else { return nil }
        if index > 0 {
          joined.append(NSAttributedString(string: "\n"))
        }
        joined.append(display.attributedSubstring(from: range))
      }
      guard Self.containsInlineImage(in: joined) else { return nil }
      return Self.clipboardSafeAttributedString(Self.sanitizedImageRuns(joined))
    }

    private static func sanitizedImageRuns(_ display: NSAttributedString) -> NSAttributedString {
      let result = NSMutableAttributedString(attributedString: display)
      var imageRanges: [NSRange] = []
      display.enumerateAttribute(
        .attachment,
        in: NSRange(location: 0, length: display.length)
      ) { value, range, _ in
        if value is InlineNoteImageAttachment { imageRanges.append(range) }
      }
      for range in imageRanges {
        result.removeAttribute(.link, range: range)
      }
      return result
    }

    private static func managedImageCount(in text: NSAttributedString) -> Int {
      var count = 0
      text.enumerateAttribute(
        .attachment,
        in: NSRange(location: 0, length: text.length)
      ) { value, _, _ in
        if value is InlineNoteImageAttachment { count += 1 }
      }
      return count
    }

    private func canonicalSelectionRTF(_ display: NSAttributedString) -> Data? {
      guard let inlineImageStore else { return nil }
      var unresolved = false
      let text = sanitizedSelectionText(display, link: InlineNoteImageStore.clipboardAttachmentLink) { image in
        guard let reference = inlineImageStore.clipboardReference(for: image) else {
          unresolved = true
          return ""
        }
        return reference
      }
      guard !unresolved else { return nil }
      guard let data = try? text.data(
        from: NSRange(location: 0, length: text.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
      ), data.count <= Self.maximumProjectedSelectionBytes
      else { return nil }
      return data
    }

    private func sanitizedSelectionText(
      _ display: NSAttributedString,
      link: URL? = nil,
      replacement: (InlineNoteImageAttachment) -> String = { clipboardAltText(for: $0) }
    ) -> NSAttributedString {
      let sanitized = NSMutableAttributedString(attributedString: display)
      var replacements: [(NSRange, NSAttributedString)] = []
      display.enumerateAttribute(
        .attachment,
        in: NSRange(location: 0, length: display.length)
      ) { value, range, _ in
        guard let attachment = value as? InlineNoteImageAttachment else { return }
        var attributes = display.attributes(at: range.location, effectiveRange: nil)
        attributes.removeValue(forKey: .attachment)
        attributes[.link] = link
        replacements.append((
          range,
          NSAttributedString(
            string: replacement(attachment),
            attributes: attributes
          )
        ))
      }
      for (range, text) in replacements.reversed() {
        sanitized.replaceCharacters(in: range, with: text)
      }
      return sanitized
    }

    private func htmlClipboardData(for display: NSAttributedString) -> Data? {
      let tokenized = NSMutableAttributedString(attributedString: display)
      let nonce = UUID().uuidString
      var images: [(token: String, attachment: InlineNoteImageAttachment)] = []
      var replacements: [(NSRange, NSAttributedString)] = []
      display.enumerateAttribute(
        .attachment,
        in: NSRange(location: 0, length: display.length)
      ) { value, range, _ in
        guard let attachment = value as? InlineNoteImageAttachment else { return }
        var attributes = display.attributes(at: range.location, effectiveRange: nil)
        attributes.removeValue(forKey: .attachment)
        attributes.removeValue(forKey: .link)
        let token = "FLECKIMAGETOKEN\(images.count)-" + nonce
        images.append((token, attachment))
        replacements.append((
          range,
          NSAttributedString(string: token, attributes: attributes)
        ))
      }
      guard !images.isEmpty else { return nil }
      for (range, replacement) in replacements.reversed() {
        tokenized.replaceCharacters(in: range, with: replacement)
      }
      guard let data = try? tokenized.data(
        from: NSRange(location: 0, length: tokenized.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.html]
      ), var html = String(data: data, encoding: .utf8)
      else { return nil }
      for image in images {
        guard let png = Self.clipboardPNG(for: image.attachment) else { return nil }
        let tag = Self.clipboardImageTag(
          png: png,
          alt: Self.clipboardAltText(for: image.attachment),
          size: clipboardImageDisplaySize(for: image.attachment)
        )
        guard html.contains(image.token) else { return nil }
        html = html.replacingOccurrences(of: image.token, with: tag)
      }
      for image in images where html.contains(image.token) {
        return nil
      }
      return html.data(using: .utf8)
    }

    private func rtfdClipboardData(for display: NSAttributedString) -> Data? {
      let converted = NSMutableAttributedString(attributedString: display)
      var replacements: [(NSRange, NSAttributedString)] = []
      var failed = false
      display.enumerateAttribute(
        .attachment,
        in: NSRange(location: 0, length: display.length)
      ) { value, range, _ in
        guard let image = value as? InlineNoteImageAttachment else { return }
        guard let png = Self.clipboardPNG(for: image) else {
          failed = true
          return
        }
        let wrapper = FileWrapper(regularFileWithContents: png)
        wrapper.preferredFilename = "image-\(replacements.count).png"
        let attachment = NSTextAttachment()
        attachment.fileWrapper = wrapper
        attachment.bounds = NSRect(
          origin: .zero,
          size: clipboardImageDisplaySize(for: image)
        )
        var attributes = display.attributes(at: range.location, effectiveRange: nil)
        attributes.removeValue(forKey: .attachment)
        attributes.removeValue(forKey: .link)
        let replacement = NSMutableAttributedString(attachment: attachment)
        replacement.addAttributes(
          attributes,
          range: NSRange(location: 0, length: replacement.length)
        )
        replacements.append((range, replacement))
      }
      guard !failed, !replacements.isEmpty else { return nil }
      for (range, replacement) in replacements.reversed() {
        converted.replaceCharacters(in: range, with: replacement)
      }
      return try? converted.data(
        from: NSRange(location: 0, length: converted.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]
      )
    }

    private func clipboardImageDisplaySize(
      for attachment: InlineNoteImageAttachment
    ) -> NSSize {
      let rect = attachment.attachmentBounds(
        for: textContainer,
        proposedLineFragment: NSRect(origin: .zero, size: bounds.size),
        glyphPosition: .zero,
        characterIndex: 0
      )
      if rect.size.width > 0, rect.size.height > 0 { return rect.size }
      if attachment.originalPixelSize.width > 0, attachment.originalPixelSize.height > 0 {
        return attachment.originalPixelSize
      }
      return NSSize(width: 1, height: 1)
    }

    private static func clipboardPNG(for attachment: InlineNoteImageAttachment) -> Data? {
      guard let image = attachment.image,
        let tiff = image.tiffRepresentation,
        let bitmap = NSBitmapImageRep(data: tiff)
      else { return nil }
      let longest = max(bitmap.pixelsWide, bitmap.pixelsHigh)
      if longest <= clipboardImageMaximumDimension {
        return bitmap.representation(using: .png, properties: [:])
      }
      let ratio = Double(clipboardImageMaximumDimension) / Double(longest)
      let width = max(1, Int((Double(bitmap.pixelsWide) * ratio).rounded()))
      let height = max(1, Int((Double(bitmap.pixelsHigh) * ratio).rounded()))
      guard let target = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
      ) else { return nil }
      target.size = NSSize(width: width, height: height)
      guard let context = NSGraphicsContext(bitmapImageRep: target) else { return nil }
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = context
      context.imageInterpolation = .high
      image.draw(
        in: NSRect(x: 0, y: 0, width: width, height: height),
        from: .zero,
        operation: .copy,
        fraction: 1,
        respectFlipped: true,
        hints: nil
      )
      NSGraphicsContext.restoreGraphicsState()
      return target.representation(using: .png, properties: [:])
    }

    private static func clipboardImageTag(png: Data, alt: String, size: NSSize) -> String {
      let width = Int(size.width.rounded())
      let height = Int(size.height.rounded())
      let dimensions = width > 0 && height > 0 ? " width=\"\(width)\" height=\"\(height)\"" : ""
      return "<img src=\"data:image/png;base64,\(png.base64EncodedString())\" alt=\"\(clipboardHTMLEscaped(alt))\"\(dimensions)>"
    }

    private static func clipboardHTMLEscaped(_ text: String) -> String {
      return text
        .replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func clipboardAltText(for attachment: InlineNoteImageAttachment) -> String {
      let label = attachment.reference?.altText ?? ""
      let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty,
        !trimmed.contains("/"),
        !trimmed.lowercased().contains("file:")
      else { return "Image" }
      return trimmed
    }

    private func projectedSelectionPaste(
      from pasteboard: NSPasteboard
    ) -> NSAttributedString? {
      guard let store = inlineImageStore,
        let data = pasteboard.data(forType: Self.projectedSelectionType),
        !data.isEmpty,
        data.count <= Self.maximumProjectedSelectionBytes,
        let decoded = try? NSAttributedString(
          data: data,
          options: [.documentType: NSAttributedString.DocumentType.rtf],
          documentAttributes: nil
        ),
        !Self.containsAttachment(in: decoded)
      else { return nil }
      if let projected = store.projectClipboardReferences(in: decoded, markedOnly: true) { return projected }
      let expectedImages = InlineNoteImageStore.referenceRanges(in: decoded.string).count
      guard expectedImages > 0 else { return nil }
      let projected = store.projectedContent(from: decoded)
      guard Self.managedImageCount(in: projected) == expectedImages else { return nil }
      return projected
    }

    private func inlineImageAttachment(in range: NSRange) -> InlineNoteImageAttachment? {
      guard let storage = textStorage,
        range.location != NSNotFound,
        range.location >= 0,
        range.length == 1,
        NSMaxRange(range) <= storage.length
      else { return nil }
      return storage.attribute(.attachment, at: range.location, effectiveRange: nil)
        as? InlineNoteImageAttachment
    }

    private func inlineImageAttachment(atViewPoint point: NSPoint) -> InlineNoteImageAttachment? {
      guard let layoutManager, let textContainer, layoutManager.numberOfGlyphs > 0 else {
        return nil
      }
      layoutManager.ensureLayout(for: textContainer)
      let textPoint = NSPoint(
        x: point.x - textContainerOrigin.x,
        y: point.y - textContainerOrigin.y
      )
      let glyphIndex = layoutManager.glyphIndex(for: textPoint, in: textContainer)
      guard glyphIndex < layoutManager.numberOfGlyphs,
        layoutManager
          .boundingRect(
            forGlyphRange: NSRange(location: glyphIndex, length: 1),
            in: textContainer
          )
          .contains(textPoint)
      else { return nil }
      let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
      return inlineImageAttachment(in: NSRange(location: characterIndex, length: 1))
    }

    private func inlineImageRange(
      _ attachment: InlineNoteImageAttachment,
      in storage: NSTextStorage
    ) -> NSRange? {
      var result: NSRange?
      storage.enumerateAttribute(
        .attachment,
        in: NSRange(location: 0, length: storage.length)
      ) { value, range, stop in
        guard value as? InlineNoteImageAttachment === attachment else { return }
        result = NSRange(location: range.location, length: 1)
        stop.pointee = true
      }
      return result
    }

    private static func isInlineImagePasteboardType(
      _ type: NSPasteboard.PasteboardType
    ) -> Bool {
      type == .tiff || type == .png
    }

    private func bitmapForImageCopy(_ attachment: InlineNoteImageAttachment) -> NSBitmapImageRep? {
      if let original = inlineImageStore?.originalClipboardBitmap(for: attachment) { return original }
      guard let tiff = attachment.image?.tiffRepresentation else { return nil }
      return NSBitmapImageRep(data: tiff)
    }

    override func paste(_ sender: Any?) {
      paste(from: .general, sender: sender)
    }

    func paste(from pasteboard: NSPasteboard, sender: Any? = nil) {
      cancelPasteOptions()
      if pasteClipboardImage(from: pasteboard) { return }
      guard let context = pasteContext() else {
        super.paste(sender)
        return
      }

      let plainText = pasteboard.string(forType: .string)
      let hasRichFormatting = pasteboard.data(forType: .rtf) != nil
        || pasteboard.data(forType: .rtfd) != nil
        || pasteboard.data(forType: .html) != nil
      if !hasRichFormatting, !hasMarkedText(), let plainText, pasteWebLink(plainText) { return }

      performPaste(
        context: context,
        plainText: plainText,
        hasRichFormatting: hasRichFormatting
      ) {
        if pasteboard.name != .general
          || (inlineImageStore != nil && pasteboard.availableType(from: [.png, .tiff]) != nil)
        {
          _ = readSelection(from: pasteboard)
        } else {
          super.paste(sender)
        }
      }
    }

    @discardableResult
    func pasteClipboardImage(from pasteboard: NSPasteboard) -> Bool {
      guard isEditable, let store = inlineImageStore else { return false }
      let types = pasteboard.types ?? []
      let hasFileReference = types.contains(.fileURL)
      if !hasFileReference {
        guard !hasMarkedText(),
          Self.clipboardBitmapTypes.contains(where: { types.contains($0) }),
          !types.contains(where: {
            $0 == Self.managedImageReferenceType || $0 == Self.projectedSelectionType
              || $0 == .rtf || $0 == .rtfd || $0 == .html
          })
        else { return false }
      }
      guard let context = pasteContext() else { return false }
      if hasFileReference {
        guard !hasMarkedText() else { return true }
        if let urls = declaredImageFileURLs(from: pasteboard, store: store) {
          startImagePaste(context: context, store: store) {
            try await store.prepareFilePaste(urls)
          }
          return true
        }
        let fileItems = (pasteboard.pasteboardItems ?? []).filter { $0.types.contains(.fileURL) }
        if fileItems.isEmpty || fileItems.contains(where: { item in
          guard let value = item.string(forType: .fileURL), let url = URL(string: value),
            url.isFileURL
          else { return true }
          let fileURL = url.path.hasPrefix("/.file/id=") ? (url as NSURL).filePathURL : url
          return fileURL.map(store.isDeclaredImageFile) ?? true
        }) {
          imagePasteTask?.cancel()
          onInlineImageError?(InlineNoteImageError.unreadableClipboardFile.message)
          return true
        }
      }

      let declaredTypes = Set((pasteboard.pasteboardItems ?? []).flatMap(\.types))
      let bitmapTypes = Self.clipboardBitmapTypes.filter { declaredTypes.contains($0) }
        + Self.clipboardBitmapTypes.filter { !declaredTypes.contains($0) && types.contains($0) }
      guard !bitmapTypes.isEmpty else { return false }

      let changeCount = pasteboard.changeCount
      startImagePaste(context: context, store: store) {
        var failure: Error = InlineNoteImageError.unsupportedImage
        for type in bitmapTypes {
          try Task.checkCancellation()
          guard pasteboard.changeCount == changeCount else { return nil }
          guard let bytes = pasteboard.data(forType: type) else { continue }
          do {
            return [try await store.prepareClipboardPaste(bytes)]
          } catch let error as InlineNoteImageError {
            failure = error
          }
        }
        throw failure
      }
      return true
    }

    private func isCurrentImagePasteDestination(
      _ context: PasteContext, noteID: UUID?, store: InlineNoteImageStore
    ) -> Bool {
      isEditable && !hasMarkedText() && inlineImageStore === store
        && textChangeGeneration == context.changeGeneration
        && selectedRange() == context.replacementRange
        && (enclosingScrollView as? NativeEditorScrollView)?.noteID == noteID
    }

    private func startImagePaste(
      context: PasteContext,
      store: InlineNoteImageStore,
      prepare: @escaping @MainActor () async throws -> [InlineNoteImageStore.PreparedPaste]?
    ) {
      imagePasteTask?.cancel()
      let noteID = (enclosingScrollView as? NativeEditorScrollView)?.noteID
      imagePasteTask = Task { [weak self] in
        do {
          guard let images = try await prepare() else { return }
          guard !Task.isCancelled, let self,
            self.isCurrentImagePasteDestination(context, noteID: noteID, store: store)
          else {
            for image in images { image.discard() }
            return
          }
          var attributes = context.destinationAttributes
          attributes.removeValue(forKey: .attachment)
          attributes.removeValue(forKey: .link)
          let insertion = NSMutableAttributedString()
          for image in images {
            let imported = image.imported
            if insertion.length > 0 { insertion.append(NSAttributedString(string: "\n")) }
            insertion.append(NSAttributedString(attachment: InlineNoteImageAttachment(
              sourceReference: imported.reference,
              image: NSImage(cgImage: image.preview, size: imported.pixelSize),
              originalPixelSize: imported.pixelSize,
              accessibilityLabel: "Image file \(imported.url.lastPathComponent)"
            )))
          }
          insertion.addAttributes(attributes, range: NSRange(location: 0, length: insertion.length))
          if !self.insertProjectedPaste(insertion) {
            for image in images { image.discard() }
          }
        } catch {
          guard !Task.isCancelled, let self,
            self.isCurrentImagePasteDestination(context, noteID: noteID, store: store)
          else { return }
          self.onInlineImageError?((error as? InlineNoteImageError ?? .importFailed).message)
        }
      }
    }

    /// Edit ▸ Paste and Match Style (⇧⌥⌘V) reaches this view as the standard
    /// `pasteAsPlainText:` action: the pasted text keeps only its emphasis and
    /// links, and takes the destination paragraph's font, size, and spacing.
    override func pasteAsPlainText(_ sender: Any?) {
      guard !hasMarkedText(), pasteContext() != nil else {
        super.pasteAsPlainText(sender)
        return
      }
      pasteMatchedStyle(from: .general)
    }

    /// The command's insertion, split from the menu action so tests can drive a
    /// scratch pasteboard instead of the user's clipboard.
    func pasteMatchedStyle(from pasteboard: NSPasteboard) {
      guard let context = pasteContext() else { return }
      cancelPasteOptions()
      guard let source = Self.matchedStylePasteboardContent(from: pasteboard) else { return }
      let matched = completedChecklistInsertion(
        Self.mergePaste(source, destinationAttributes: context.destinationAttributes),
        replacing: context.replacementRange,
        clearingInheritedContinuation: true
      )
      let pasted = insertionBelowChartMetadata(matched, at: context.replacementRange) as? NSAttributedString ?? matched
      performUndoGroup {
        _ = replaceAttributedText(
          in: context.replacementRange,
          with: pasted,
          selecting: NSRange(
            location: context.replacementRange.location + pasted.length,
            length: 0
          )
        )
        undoManager?.setActionName("Paste and Match Style")
      }
    }

    func insertPastedTextForTesting(
      _ attributedText: NSAttributedString,
      plainText: String? = nil,
      hasRichFormatting: Bool = true
    ) {
      cancelPasteOptions()
      guard let context = pasteContext() else { return }
      performPaste(
        context: context,
        plainText: plainText ?? attributedText.string,
        hasRichFormatting: hasRichFormatting
      ) {
        _ = replaceAttributedText(
          in: context.replacementRange,
          with: attributedText,
          selecting: NSRange(
            location: context.replacementRange.location + attributedText.length,
            length: 0
          )
        )
      }
    }

    private func performPaste(
      context: PasteContext,
      plainText: String?,
      hasRichFormatting: Bool,
      insertion: () -> Void
    ) {
      performUndoGroup {
        insertion()
        guard textChangeGeneration > context.changeGeneration else { return }
        guard let updatedStorage = textStorage else { return }
        let insertedLength = updatedStorage.length
          - context.originalDocumentLength
          + context.replacementRange.length
        let insertedRange = NSRange(
          location: context.replacementRange.location,
          length: insertedLength
        )
        if insertedLength > 0,
          NSMaxRange(insertedRange) <= updatedStorage.length
        {
          let nativeText = updatedStorage.attributedSubstring(from: insertedRange)
          let completedText = completedChecklistInsertion(
            nativeText, replacing: insertedRange,
            clearingInheritedContinuation: !hasRichFormatting
          )
          if !completedText.isEqual(to: nativeText) {
            _ = replaceAttributedText(
              in: insertedRange, with: completedText, selecting: selectedRange()
            )
          }
        }
        finishPaste(
          insertedRange: insertedRange,
          plainText: plainText,
          destinationAttributes: context.destinationAttributes,
          hasRichFormatting: hasRichFormatting
        )
      }
    }

    private func pasteContext() -> PasteContext? {
      guard let storage = textStorage else { return nil }
      let selected = selectedRange()
      guard selected.location != NSNotFound,
        selected.location >= 0,
        selected.location <= storage.length
      else { return nil }
      let replacementLength = min(selected.length, storage.length - selected.location)
      let replacementRange = NSRange(location: selected.location, length: replacementLength)
      return PasteContext(
        replacementRange: replacementRange,
        destinationAttributes: pasteDestinationAttributes(for: replacementRange),
        originalDocumentLength: storage.length,
        changeGeneration: textChangeGeneration
      )
    }

    private func finishPaste(
      insertedRange: NSRange,
      plainText: String?,
      destinationAttributes: [NSAttributedString.Key: Any],
      hasRichFormatting: Bool
    ) {
      guard let updatedStorage = textStorage,
        insertedRange.length > 0,
        insertedRange.location >= 0,
        NSMaxRange(insertedRange) <= updatedStorage.length
      else { return }
      let nativeText = updatedStorage.attributedSubstring(from: insertedRange)
      pendingPaste = PendingPaste(
        range: insertedRange,
        nativeText: nativeText,
        plainText: plainText ?? nativeText.string,
        destinationAttributes: destinationAttributes,
        hasRichFormatting: hasRichFormatting,
        hasAttachments: Self.containsAttachment(in: nativeText)
      )
      showPasteOptions()
    }

    private static func containsAttachment(in text: NSAttributedString) -> Bool {
      var containsAttachment = false
      text.enumerateAttribute(
        .attachment,
        in: NSRange(location: 0, length: text.length),
        options: []
      ) { value, _, stop in
        guard value != nil else { return }
        containsAttachment = true
        stop.pointee = true
      }
      return containsAttachment
    }

    func applyPasteOption(_ option: PasteOption) {
      guard let pendingPaste else { return }
      guard isPasteOptionEnabled(option) else { return }
      guard option != .keepSourceFormatting else {
        cancelPasteOptions()
        return
      }
      let replacement: NSAttributedString
      switch option {
      case .keepSourceFormatting:
        replacement = pendingPaste.nativeText
      case .mergeFormatting:
        replacement = Self.mergePaste(
          pendingPaste.nativeText,
          destinationAttributes: pendingPaste.destinationAttributes
        )
      case .pasteTextOnly:
        replacement = Self.pasteTextOnly(
          pendingPaste.plainText,
          destinationAttributes: pendingPaste.destinationAttributes
        )
      }
      guard let storage = textStorage,
        pendingPaste.range.location >= 0,
        NSMaxRange(pendingPaste.range) <= storage.length
      else {
        cancelPasteOptions()
        return
      }

      let pasted = insertionBelowChartMetadata(replacement, at: pendingPaste.range)
        as? NSAttributedString ?? replacement
      isApplyingPasteOption = true
      performUndoGroup {
        _ = replaceAttributedText(
          in: pendingPaste.range,
          with: completedChecklistInsertion(
            pasted, replacing: pendingPaste.range,
            clearingInheritedContinuation: option == .pasteTextOnly
          ),
          selecting: NSRange(
            location: pendingPaste.range.location + pasted.length,
            length: 0
          )
        )
      }
      isApplyingPasteOption = false
      cancelPasteOptions()
    }

    func cancelPasteOptions() {
      pendingPaste = nil
      pasteOptionsButton?.removeFromSuperview()
      pasteOptionsButton = nil
      removePasteOptionsBoundsObserver()
      removePasteOptionsClickMonitor()
    }

    func isPasteOptionEnabled(_ option: PasteOption) -> Bool {
      guard let pendingPaste else { return false }
      switch option {
      case .keepSourceFormatting:
        return true
      case .mergeFormatting:
        guard pendingPaste.hasRichFormatting, !pendingPaste.hasAttachments else { return false }
        let merged = Self.mergePaste(
          pendingPaste.nativeText,
          destinationAttributes: pendingPaste.destinationAttributes
        )
        return !merged.isEqual(to: pendingPaste.nativeText)
      case .pasteTextOnly:
        guard pendingPaste.hasRichFormatting, !pendingPaste.hasAttachments else { return false }
        let textOnly = Self.pasteTextOnly(
          pendingPaste.plainText,
          destinationAttributes: pendingPaste.destinationAttributes
        )
        return !textOnly.isEqual(to: pendingPaste.nativeText)
      }
    }

    private func pasteDestinationAttributes(
      for range: NSRange
    ) -> [NSAttributedString.Key: Any] {
      let attributes: [NSAttributedString.Key: Any]
      if range.length > 0,
        let storage = textStorage,
        range.location < storage.length
      {
        attributes = storage.attributes(at: range.location, effectiveRange: nil)
      } else {
        attributes = typingAttributes
      }
      return withoutInlineImageAttachment(attributes)
    }

    private func showPasteOptions() {
      guard let pendingPaste else { return }
      guard let anchor = pasteOptionsAnchorRect(for: pendingPaste.range) else {
        cancelPasteOptions()
        return
      }
      let button = NSButton(frame: .zero)
      button.setButtonType(.momentaryPushIn)
      button.bezelStyle = .texturedRounded
      button.isBordered = true
      button.focusRingType = .none
      button.image = NSImage(
        systemSymbolName: "doc.on.clipboard",
        accessibilityDescription: "Paste options"
      )
      button.title = "⌄"
      button.imagePosition = .imageLeading
      button.imageScaling = .scaleProportionallyDown
      button.font = NSFont.systemFont(ofSize: 11, weight: .medium)
      button.contentTintColor = .secondaryLabelColor
      button.setAccessibilityElement(true)
      button.setAccessibilityLabel("Paste options")
      button.setAccessibilityHelp("Choose how the pasted content is formatted")
      button.target = self
      button.action = #selector(showPasteOptionsMenu(_:))
      addSubview(button)
      pasteOptionsButton = button
      positionPasteOptionsButton(anchor: anchor)
      guard self.pendingPaste != nil, pasteOptionsButton != nil else { return }
      installPasteOptionsBoundsObserver()
      installPasteOptionsClickMonitor()
    }

    private func pasteOptionsAnchorRect(for range: NSRange) -> NSRect? {
      guard let layoutManager, let textContainer,
        range.location >= 0,
        range.location <= (string as NSString).length
      else { return nil }
      layoutManager.ensureLayout(for: textContainer)
      let stringLength = (string as NSString).length
      let endpoint = min(NSMaxRange(range), stringLength)
      let glyphIndex: Int
      if endpoint < stringLength {
        glyphIndex = layoutManager.glyphIndexForCharacter(at: endpoint)
      } else {
        guard endpoint > 0 else { return nil }
        glyphIndex = layoutManager.glyphIndexForCharacter(at: endpoint - 1)
      }
      guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
      return layoutManager
        .boundingRect(
          forGlyphRange: NSRange(location: glyphIndex, length: 1),
          in: textContainer
        )
        .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    private func positionPasteOptionsButton(anchor: NSRect) {
      guard let button = pasteOptionsButton else { return }
      let visible = visibleRect.isEmpty ? bounds : visibleRect
      let size = NSSize(width: 36, height: 24)
      guard !visible.isEmpty, anchor.intersects(visible) else {
        cancelPasteOptions()
        return
      }
      var origin = NSPoint(x: anchor.maxX - size.width, y: anchor.maxY + 4)
      origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
      if origin.y + size.height > visible.maxY {
        origin.y = anchor.minY - size.height - 4
      }
      origin.y = min(max(origin.y, visible.minY + 4), visible.maxY - size.height - 4)
      button.frame = NSRect(origin: origin, size: size)
    }

    @objc private func showPasteOptionsMenu(_ sender: NSButton) {
      let menu = NSMenu(title: "Paste Options")
      menu.autoenablesItems = false
      for option in PasteOption.allCases {
        let item = NSMenuItem(
          title: option.title,
          action: #selector(selectPasteOptionFromMenu(_:)),
          keyEquivalent: ""
        )
        item.target = self
        item.representedObject = option.rawValue
        item.isEnabled = isPasteOptionEnabled(option)
        item.state = option == .keepSourceFormatting ? .on : .off
        menu.addItem(item)
      }
      isPasteOptionsMenuVisible = true
      defer {
        isPasteOptionsMenuVisible = false
        cancelPasteOptions()
      }
      menu.popUp(
        positioning: nil,
        at: NSPoint(x: 0, y: sender.bounds.maxY),
        in: sender
      )
    }

    @objc private func selectPasteOptionFromMenu(_ sender: NSMenuItem) {
      guard let rawValue = sender.representedObject as? Int,
        let option = PasteOption(rawValue: rawValue)
      else { return }
      applyPasteOption(option)
    }

    func toggleList(_ style: EditorListStyle) {
      let ns = string as NSString
      let lineRange = ns.lineRange(for: selectedRange())
      let original = ns.substring(with: lineRange)
      let changed = EditorListEngine.toggle(style: style, in: original)
      performUndoGroup {
        replaceSelectedLines(
          lineRange,
          original: original,
          with: changed
        )
        synchronizeNumberStyleMetadata(
          in: NSRange(location: lineRange.location, length: changed.utf16.count),
          explicitStyle: style.numberStyle
        )
        if case .number = style {
          renumberNumberedList(
            around: NSRange(location: lineRange.location, length: changed.utf16.count)
          )
        }
      }
    }

    func toggleAutomaticList(_ family: EditorListFamily) {
      let ns = string as NSString
      let lineRange = ns.lineRange(for: selectedRange())
      let original = ns.substring(with: lineRange)
      let changed = EditorListEngine.toggleAutomatic(family: family, in: original)
      performUndoGroup {
        replaceSelectedLines(
          lineRange,
          original: original,
          with: changed
        )
        synchronizeNumberStyleMetadata(
          in: NSRange(location: lineRange.location, length: changed.utf16.count),
          useAutomaticDepth: family == .numbers
        )
        if family == .numbers {
          renumberNumberedList(
            around: NSRange(location: lineRange.location, length: changed.utf16.count)
          )
        }
      }
    }

    private func indentSelectedLines(removing: Bool) {
      let ns = string as NSString
      let selection = selectedRange()
      let range = ns.lineRange(for: selection)
      let original = ns.substring(with: range)
      let changed = EditorListEngine.indent(original, removing: removing)
      guard changed != original else { return }
      let originalLine = original.trimmingCharacters(in: .newlines)
      let collapsedEmptyListCaret =
        selection.length == 0
        && EditorListEngine.parse(originalLine)?.content.isEmpty == true
        ? NSRange(
          location: range.location + changed.trimmingCharacters(in: .newlines).utf16.count,
          length: 0
        )
        : nil
      performUndoGroup {
        registerSelectionUndo(selection)
        replaceSelectedLines(
          range,
          original: original,
          with: changed,
          selectionOverride: collapsedEmptyListCaret
        )
        synchronizeNumberStyleMetadata(
          in: NSRange(location: range.location, length: changed.utf16.count),
          useAutomaticDepth: true
        )
        renumberNumberedList(
          around: NSRange(location: range.location, length: changed.utf16.count),
          preservingEmptyListCaretAt: collapsedEmptyListCaret?.location
        )
        registerSelectionUndo(selectedRange())
      }
    }

    var selectionContainsListParagraph: Bool {
      guard let range = selectedParagraphRange() else { return false }
      let ns = string as NSString
      var location = range.location
      while location < NSMaxRange(range) {
        var start = 0
        var end = 0
        var contentsEnd = 0
        ns.getParagraphStart(
          &start,
          end: &end,
          contentsEnd: &contentsEnd,
          for: NSRange(location: location, length: 0)
        )
        if EditorListEngine.parse(
          ns.substring(with: NSRange(location: start, length: contentsEnd - start))
        ) != nil {
          return true
        }
        location = end
      }
      return false
    }

    @discardableResult
    func adjustSelectedParagraphIndent(removing: Bool) -> Bool {
      guard isEditable, let storage = textStorage,
        let range = selectedParagraphRange()
      else { return false }
      let source = storage.attributedSubstring(from: range)
      let sourceNSString = source.string as NSString
      let replacement = NSMutableAttributedString()
      var relativeLocation = 0
      while relativeLocation < source.length {
        var start = 0
        var end = 0
        var contentsEnd = 0
        sourceNSString.getParagraphStart(
          &start,
          end: &end,
          contentsEnd: &contentsEnd,
          for: NSRange(location: relativeLocation, length: 0)
        )
        let lineLength = contentsEnd - start
        let segmentLength = end - start
        let line = sourceNSString.substring(
          with: NSRange(location: start, length: lineLength)
        )
        let segment = NSMutableAttributedString(
          attributedString: source.attributedSubstring(
            from: NSRange(location: start, length: segmentLength)
          )
        )
        let preferredNumberStyle = numberStyleMetadata(at: range.location + start)
        if EditorListEngine.parse(line, preferredNumberStyle: preferredNumberStyle) != nil {
          let changed = EditorListEngine.indentPreservingStyle(
            line,
            removing: removing,
            preferredNumberStyle: preferredNumberStyle
          )
          let whitespaceDelta = changed.utf16.count - lineLength
          if whitespaceDelta > 0 {
            let attributes = segment.length > 0
              ? segment.attributes(at: 0, effectiveRange: nil)
              : typingAttributes
            segment.insert(
              NSAttributedString(
                string: String(repeating: " ", count: whitespaceDelta),
                attributes: attributes
              ),
              at: 0
            )
          } else if whitespaceDelta < 0 {
            segment.deleteCharacters(
              in: NSRange(location: 0, length: -whitespaceDelta)
            )
          }
        } else if segment.length > 0 {
          let style = ((segment.attribute(
            .paragraphStyle,
            at: 0,
            effectiveRange: nil
          ) as? NSParagraphStyle) ?? .default).mutableCopy() as! NSMutableParagraphStyle
          let indentUnit = EditorTypography.indentWidth(font: configuredBodyFont)
          let delta: CGFloat = removing ? -indentUnit : indentUnit
          style.headIndent = min(max(style.headIndent + delta, 0), EditorTypography.maxIndentPoints)
          style.firstLineHeadIndent = min(
            max(style.firstLineHeadIndent + delta, 0),
            EditorTypography.maxIndentPoints
          )
          segment.addAttribute(
            .paragraphStyle,
            value: style,
            range: NSRange(location: 0, length: segment.length)
          )
        }
        replacement.append(segment)
        relativeLocation = end
      }

      guard !replacement.isEqual(to: source) else { return false }
      performUndoGroup {
        _ = replaceAttributedText(
          in: range,
          with: replacement,
          selecting: NSRange(location: range.location, length: replacement.length)
        )
      }
      return true
    }

    private func selectedParagraphRange() -> NSRange? {
      let ns = string as NSString
      let selection = selectedRange()
      guard ns.length > 0, selection.location != NSNotFound,
        selection.location >= 0, NSMaxRange(selection) <= ns.length
      else { return nil }
      if selection.length == 0, selection.location == ns.length {
        return ns.paragraphRange(for: selection)
      }
      let start = min(selection.location, ns.length - 1)
      let end = selection.length > 0
        ? min(max(start, NSMaxRange(selection) - 1), ns.length - 1)
        : start
      return NSUnionRange(
        ns.paragraphRange(for: NSRange(location: start, length: 0)),
        ns.paragraphRange(for: NSRange(location: end, length: 0))
      )
    }

    @objc func requestNoteLinkFromMenu(_ sender: Any?) {
      onRequestNoteLink?(selectedRange())
    }

    @objc func openNoteLinkFromMenu(_ sender: Any?) {
      guard let link = noteLinkAtSelection() else { return }
      if liveNoteIDs.contains(link.targetNoteID) {
        onOpenNoteLink?(link.targetNoteID)
      } else {
        onUnavailableNoteLink?()
      }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
      let menu = super.menu(for: event) ?? NSMenu()
      menu.items
        .filter {
          $0.tag == Self.noteLinkSeparatorMenuTag
            || $0.tag == Self.noteLinkRequestMenuTag
            || $0.tag == Self.noteLinkOpenMenuTag
            || $0.tag == Self.noteLinkRelabelMenuTag
            || $0.tag == Self.copyImageMenuTag
        }
        .forEach(menu.removeItem)

      if let image = inlineImageAttachment(
        atViewPoint: convert(event.locationInWindow, from: nil)
      ) {
        let copyItem = menu.addItem(
          withTitle: "Copy Image",
          action: #selector(copyImageFromMenu(_:)),
          keyEquivalent: ""
        )
        copyItem.tag = Self.copyImageMenuTag
        copyItem.target = self
        copyItem.representedObject = image
      }

      let separator = NSMenuItem.separator()
      separator.tag = Self.noteLinkSeparatorMenuTag
      menu.addItem(separator)
      let requestItem = menu.addItem(
        withTitle: "Link to Note…",
        action: #selector(requestNoteLinkFromMenu(_:)),
        keyEquivalent: ""
      )
      requestItem.tag = Self.noteLinkRequestMenuTag
      requestItem.target = self
      if let link = noteLinkAtSelection() {
        let openItem = menu.addItem(
          withTitle: "Open Note Link",
          action: #selector(openNoteLinkFromMenu(_:)),
          keyEquivalent: ""
        )
        openItem.tag = Self.noteLinkOpenMenuTag
        openItem.target = self
        if staleNoteLink(at: link) != nil, let title = noteLinkTitles[link.targetNoteID] {
          let relabelItem = menu.addItem(
            withTitle: "Use Current Title (“\(title)”)",
            action: #selector(useCurrentNoteLinkTitle(_:)),
            keyEquivalent: ""
          )
          relabelItem.tag = Self.noteLinkRelabelMenuTag
          relabelItem.target = self
        }
      }
      appendWebLinkMenuItems(
        to: menu,
        at: characterIndex(atViewPoint: convert(event.locationInWindow, from: nil))
      )
      return menu
    }

    var hasStaleNoteLinks: Bool {
      NoteLinkInspector.driftStates(
        in: string,
        titles: NoteLinkTargetTitles(titlesByID: noteLinkTitles)
      ).contains(where: \.isStale)
    }

    /// The link's target still exists and its live title no longer matches the written label.
    func staleNoteLink(at link: NoteLink) -> NoteLinkDrift? {
      let drift = NoteLinkDrift(link: link, currentTitle: noteLinkTitles[link.targetNoteID])
      return drift.isStale ? drift : nil
    }

    @objc func useCurrentNoteLinkTitle(_ sender: Any?) {
      guard let link = noteLinkAtSelection(), let state = staleNoteLink(at: link),
        let title = state.currentTitle
      else { return }
      replaceNoteLinkLabels(with: [(state.link.labelRange, title)])
    }

    @objc func relabelStaleNoteLinksFromMenu(_ sender: Any?) {
      let stale = NoteLinkInspector.driftStates(
        in: string,
        titles: NoteLinkTargetTitles(titlesByID: noteLinkTitles)
      ).filter(\.isStale)
      guard !stale.isEmpty else { return }
      replaceNoteLinkLabels(
        with: stale.compactMap { state in
          state.currentTitle.map { (state.link.labelRange, $0) }
        }
      )
    }

    private func replaceNoteLinkLabels(with replacements: [(NSRange, String)]) {
      guard isEditable, !replacements.isEmpty else { return }
      let selection = selectedRange()
      breakUndoCoalescing()
      undoManager?.beginUndoGrouping()
      for (range, title) in replacements.sorted(by: { $0.0.location > $1.0.location }) {
        guard NSMaxRange(range) <= (string as NSString).length else { continue }
        insertText(NoteLinkFormatter.escapeLabel(title), replacementRange: range)
      }
      undoManager?.endUndoGrouping()
      undoManager?.setActionName("Use Current Note Link Title")
      breakUndoCoalescing()
      let length = (string as NSString).length
      setSelectedRange(
        NSRange(location: min(selection.location, length), length: 0)
      )
    }

    @objc func copyImageFromMenu(_ sender: NSMenuItem) {
      guard let image = sender.representedObject as? InlineNoteImageAttachment else { return }
      _ = copyInlineImage(image, to: NSPasteboard.general)
    }

    @discardableResult
    func copyInlineImage(_ image: InlineNoteImageAttachment, to pasteboard: NSPasteboard) -> Bool {
      guard let storage = textStorage, inlineImageRange(image, in: storage) != nil else {
        return false
      }
      return writeManagedImageCopy(image, to: pasteboard)
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
      switch menuItem.action {
      case #selector(paste(_:)) where canPasteClipboardImage(from: .general):
        return true
      case #selector(requestNoteLinkFromMenu(_:)):
        return isEditable
      case #selector(copyImageFromMenu(_:)):
        return menuItem.representedObject is InlineNoteImageAttachment
      case #selector(openNoteLinkFromMenu(_:)):
        guard let link = noteLinkAtSelection() else { return false }
        return liveNoteIDs.contains(link.targetNoteID)
      case #selector(relabelStaleNoteLinksFromMenu(_:)):
        return isEditable && hasStaleNoteLinks
      default:
        return super.validateMenuItem(menuItem)
      }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
      switch item.action {
      case #selector(paste(_:)) where canPasteClipboardImage(from: .general):
        return true
      case #selector(requestNoteLinkFromMenu(_:)):
        return isEditable
      case #selector(openNoteLinkFromMenu(_:)):
        guard let link = noteLinkAtSelection() else { return false }
        return liveNoteIDs.contains(link.targetNoteID)
      case #selector(relabelStaleNoteLinksFromMenu(_:)):
        return isEditable && hasStaleNoteLinks
      default:
        return super.validateUserInterfaceItem(item)
      }
    }

    func canPasteClipboardImage(from pasteboard: NSPasteboard) -> Bool {
      isEditable && inlineImageStore != nil
        && pasteboard.availableType(from: Self.clipboardBitmapTypes) != nil
    }

    private func noteLinkAtSelection() -> NoteLink? {
      let selection = selectedRange()
      guard selection.location != NSNotFound,
        selection.location >= 0,
        NSMaxRange(selection) <= (string as NSString).length
      else {
        return nil
      }
      if selection.length == 0 {
        return NoteLinkParser.link(atUTF16Location: selection.location, in: string)
      }
      return NoteLinkParser.links(in: string).first {
        NSIntersectionRange($0.range, selection).length > 0
      }
    }

    override func shouldChangeText(
      inRanges affectedRanges: [NSValue], replacementStrings: [String]?
    ) -> Bool {
      if let replacementStrings {
        guard affectedRanges.count == replacementStrings.count,
          zip(affectedRanges, replacementStrings).allSatisfy({
            chartMetadataSurvives($0.0.rangeValue, replacement: $0.1)
          })
        else { return false }
      }
      return super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
    }

    override func shouldChangeText(
      in affectedCharRange: NSRange,
      replacementString: String?
    ) -> Bool {
      guard chartMetadataSurvives(affectedCharRange, replacement: replacementString),
        super.shouldChangeText(
        in: affectedCharRange,
        replacementString: replacementString
      ) else {
        return false
      }
      (superview as? NativeEditorDocumentView)?.inlineTables.revealMarkdownForPartialEdit(affectedCharRange)
      clearNoteLinkPresentation()
      if !isApplyingPasteOption { cancelPasteOptions() }
      pendingEditRange = NSRange(
        location: affectedCharRange.location == NSNotFound ? 0 : affectedCharRange.location,
        length: (replacementString as NSString?)?.length ?? 0
      )
      return true
    }

    override func didChangeText() {
      beginDeferringHistoryPresentationIfNeeded()
      textChangeGeneration += 1
      let edited = pendingEditRange
      pendingEditRange = nil
      normalizeListMarkerFonts(in: editedParagraphRange(for: edited))
      super.didChangeText()
      guard !isDeferringHistoryPresentation else { return }
      finishEditPresentation()
    }

    fileprivate func resetDefaultInkEdits(in storage: NSTextStorage) {
      if trackedDefaultInkStorage !== storage {
        if let trackedDefaultInkStorage {
          NotificationCenter.default.removeObserver(
            self, name: NSTextStorage.didProcessEditingNotification, object: trackedDefaultInkStorage
          )
        }
        trackedDefaultInkStorage = storage
        NotificationCenter.default.addObserver(
          self,
          selector: #selector(trackDefaultInkEdit(_:)),
          name: NSTextStorage.didProcessEditingNotification,
          object: storage
        )
      }
      defaultInkEdit = nil
      hasMultipleDefaultInkEdits = false
    }

    @objc private func trackDefaultInkEdit(_ notification: Notification) {
      guard let storage = notification.object as? NSTextStorage else { return }
      hasMultipleDefaultInkEdits = hasMultipleDefaultInkEdits || defaultInkEdit != nil
      defaultInkEdit = storage.editedRange
    }

    fileprivate func defaultInkDirtyParagraphs() -> NSRange? {
      guard !hasMarkedText(), compositionInkRange == nil,
        let storage = textStorage, trackedDefaultInkStorage === storage,
        !hasMultipleDefaultInkEdits, let range = defaultInkEdit,
        range.location != NSNotFound, NSMaxRange(range) <= storage.length
      else { return nil }
      let text = storage.string as NSString
      guard text.length > 0 else { return NSRange(location: 0, length: 0) }
      let start = min(range.location, text.length - 1)
      return text.paragraphRange(for: NSRange(
        location: start, length: min(range.length, text.length - start)
      ))
    }

    private func beginDeferringHistoryPresentationIfNeeded() {
      guard historyPresentationObserver == nil, canDeferHistoryPresentation,
        let manager = undoManager, let storage = textStorage,
        let coordinator = delegate as? NativeRichTextEditor.Coordinator
      else { return }
      let completion: Notification.Name
      if manager.isUndoing {
        completion = .NSUndoManagerDidUndoChange
      } else if manager.isRedoing {
        completion = .NSUndoManagerDidRedoChange
      } else {
        return
      }
      deferredHistoryEdit = DeferredHistoryEdit(
        coordinator: coordinator, noteID: coordinator.parent.noteID,
        commands: coordinator.parent.commands, storage: storage
      )
      historyPresentationObserver = NotificationCenter.default.addObserver(
        forName: completion, object: manager, queue: nil
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.finishHistoryPresentation() }
      }
      clearNoteLinkPresentation()
    }

    fileprivate func deferHistoryPublication(for coordinator: NativeRichTextEditor.Coordinator) -> Bool {
      guard isDeferringHistoryPresentation, let edit = deferredHistoryEdit,
        edit.stillOwns(self, coordinator: coordinator)
      else {
        deferredHistoryEdit?.needsPublication = false
        return false
      }
      deferredHistoryEdit?.needsPublication = true
      return true
    }

    fileprivate func cancelDeferredHistoryPresentation() {
      if let historyPresentationObserver {
        NotificationCenter.default.removeObserver(historyPresentationObserver)
      }
      historyPresentationObserver = nil
      deferredHistoryEdit = nil
      deferredHistoryScrollRange = nil
    }

    private func finishHistoryPresentation() {
      guard historyPresentationObserver != nil, let edit = deferredHistoryEdit else { return }
      let deferredScroll = deferredHistoryScrollRange
      cancelDeferredHistoryPresentation()
      guard let coordinator = edit.coordinator, edit.stillOwns(self, coordinator: coordinator)
      else { return }
      if edit.needsPublication {
        coordinator.publishEdit(in: self, completingHistory: true)
      } else {
        coordinator.refreshEditedBaseInk(in: self, allowDirtyInk: false)
        coordinator.refreshEditedNoteLinks(in: self)
      }
      guard edit.stillOwns(self, coordinator: coordinator) else { return }
      if let deferredScroll, deferredScroll.location != NSNotFound,
        NSMaxRange(deferredScroll) <= (string as NSString).length
      {
        revealEditorRange(deferredScroll)
      }
      finishEditPresentation()
    }

    private func finishEditPresentation() {
      // The coordinator refreshes presentation while handling the native change
      // notification. Standalone views still need that work, but doing it before
      // the notification rebuilds every link and marker twice per keystroke.
      if noteLinkPresentationGeneration != textChangeGeneration {
        restoreNoteLinkPresentationAfterEdit()
      }
      applyCompositionInk()
      needsDisplay = true
      window?.invalidateCursorRects(for: self)
      let caret = selectedRange()
      if window?.firstResponder === self, caret.length == 0,
        let scrollView = enclosingScrollView as? NativeEditorScrollView
      {
        _ = scrollView.revealCaret(at: caret.location, in: self)
        updateInsertionPointStateAndRestartTimer(false)
      }
    }

    override func scrollRangeToVisible(_ range: NSRange) {
      if isDeferringHistoryPresentation {
        deferredHistoryScrollRange = range
        return
      }
      revealEditorRange(range)
    }

    private func revealEditorRange(_ range: NSRange) {
      if range.length == 0,
        (superview as? NativeEditorDocumentView)?.inlineTables.revealGrid(containing: range.location)
          == true
      { return }
      if range.length == 0,
        let scrollView = enclosingScrollView as? NativeEditorScrollView,
        scrollView.revealCaret(at: range.location, in: self)
      { return }
      super.scrollRangeToVisible(range)
    }

    /// The paragraphs a typed edit can change the markers of: the one the caret
    /// lands in and the one before it, because a newline splits one paragraph
    /// into two and the marker can end up on either side of the split.
    private func editedParagraphRange(for edited: NSRange?) -> NSRange {
      let ns = string as NSString
      guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
      if let edited, edited.length > 0 {
        let start = min(max(0, edited.location), ns.length)
        let end = min(NSMaxRange(edited), ns.length)
        if start < end {
          let span = NSRange(location: start, length: end - start)
          let inserted = ns.substring(with: span)
          if inserted.contains("\n") { return ns.paragraphRange(for: span) }
        }
      }
      let caret = min(max(0, selectedRange().location), ns.length)
      let probe = caret == ns.length && caret > 0 ? caret - 1 : caret
      let paragraph = ns.paragraphRange(for: NSRange(location: probe, length: 0))
      guard paragraph.location > 0 else { return paragraph }
      let previous = ns.paragraphRange(
        for: NSRange(location: paragraph.location - 1, length: 0)
      )
      return NSUnionRange(previous, paragraph)
    }

    /// Keeps a caret out of a hidden chart marker: it may rest after the marker,
    /// below the chart card, and moving back from there lands on the line above.
    /// Larger selections include the entire marker, but hidden text cannot be selected on its own.
    private func chartMetadataCaretRange(_ range: NSRange) -> NSRange {
      guard range.location != NSNotFound, !hasMarkedText(),
        let charts = (superview as? NativeEditorDocumentView)?.inlineCharts, charts.hasHiddenCharacters
      else { return range }
      if range.length > 0 {
        var start = range.location
        var end = NSMaxRange(range)
        for marker in charts.hiddenMarkerRanges {
          if start >= marker.location && end <= NSMaxRange(marker) {
            return NSRange(location: NSMaxRange(marker), length: 0)
          }
          if start > marker.location && start < NSMaxRange(marker) { start = marker.location }
          if end > marker.location && end < NSMaxRange(marker) { end = NSMaxRange(marker) }
        }
        return NSRange(location: start, length: end - start)
      }
      guard let boundary = charts.hiddenChartBoundaries.first(where: {
        range.location > $0.separator.location && range.location < NSMaxRange($0.marker)
      }) else { return range }
      guard selectedRange().location >= NSMaxRange(boundary.marker) else {
        return NSRange(location: NSMaxRange(boundary.marker), length: 0)
      }
      return NSRange(location: boundary.separator.location, length: 0)
    }

    override func setSelectedRange(_ range: NSRange) {
      let normalizedRange = chartMetadataCaretRange(normalizedBulletCaretRange(range))
      let changed = normalizedRange != selectedRange()
      super.setSelectedRange(normalizedRange)
      clearInlineImageTypingAttributes()
      if changed, !isApplyingPasteOption { cancelPasteOptions() }
      if changed {
        applyCompositionInk()
        updateNoteLinkGlyphVisibility()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
      }
    }

    /// A boundary is safe when it falls on an edge of a composed character
    /// sequence, so no selection or deletion can split an emoji or an accented
    /// cluster in half.
    func isSafeEditBoundary(_ location: Int, in text: NSString) -> Bool {
      guard location >= 0, location <= text.length else { return false }
      guard location > 0, location < text.length else { return true }
      return text.rangeOfComposedCharacterSequence(at: location).location == location
    }

    /// Widens a proposed selection so it never lands inside the stored Markdown
    /// of a note link. A collapsed link renders as its label alone, so a caret
    /// placed in the label would sit in the middle of the token and let an edit
    /// cut a bracket or a destination away.
    func snappedSelection(for proposed: NSRange, in text: NSString) -> NSRange {
      guard !hasMarkedText(),
        proposed.location != NSNotFound,
        proposed.location >= 0,
        proposed.location <= text.length,
        NSMaxRange(proposed) <= text.length,
        isSafeEditBoundary(proposed.location, in: text),
        isSafeEditBoundary(NSMaxRange(proposed), in: text)
      else { return proposed }

      var result = proposed
      for link in NoteLinkParser.links(in: text as String) where link.range.length > 0 {
        let intersects = result.length == 0
          ? result.location > link.range.location && result.location < NSMaxRange(link.range)
          : NSIntersectionRange(link.range, result).length > 0
        guard intersects else { continue }
        let coversLink = link.range.location >= result.location
          && NSMaxRange(link.range) <= NSMaxRange(result)
        guard !coversLink else { continue }
        result = NSUnionRange(result, link.range)
      }
      return result
    }

    override func selectionRange(
      forProposedRange proposedCharRange: NSRange,
      granularity: NSSelectionGranularity
    ) -> NSRange {
      let proposed = super.selectionRange(
        forProposedRange: proposedCharRange,
        granularity: granularity
      )
      return normalizedBulletCaretRange(
        snappedSelection(for: proposed, in: string as NSString)
      )
    }

    override func setSelectedRanges(
      _ ranges: [NSValue],
      affinity: NSSelectionAffinity,
      stillSelecting flag: Bool
    ) {
      let previousRanges = selectedRanges
      let adjustedRanges = ranges.map {
        NSValue(range: chartMetadataCaretRange(normalizedBulletCaretRange($0.rangeValue)))
      }
      super.setSelectedRanges(adjustedRanges, affinity: affinity, stillSelecting: flag)
      clearInlineImageTypingAttributes()
      applyCompositionInk()
      updateNoteLinkGlyphVisibility()
      needsDisplay = true
      window?.invalidateCursorRects(for: self)
      guard !isApplyingPasteOption else { return }
      let currentRanges = selectedRanges
      guard previousRanges.count != currentRanges.count
        || zip(previousRanges, currentRanges).contains(where: { !$0.isEqual(to: $1) })
      else { return }
      cancelPasteOptions()
    }

    private func clearInlineImageTypingAttributes() {
      guard typingAttributes[.attachment] is InlineNoteImageAttachment else { return }
      typingAttributes.removeValue(forKey: .attachment)
    }

    override func cancelOperation(_ sender: Any?) {
      if imageEditing.cancel() { return }
      guard hasPasteOptions else {
        super.cancelOperation(sender)
        return
      }
      cancelPasteOptions()
    }

    override func resignFirstResponder() -> Bool {
      cancelPasteOptions()
      return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
      if newWindow == nil {
        closeWebLinkCard()
        removePasteOptionsBoundsObserver()
        removePasteOptionsFocusObservers()
        cancelPasteOptions()
      }
      super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      removeLinkModifierMonitor()
      removePasteOptionsBoundsObserver()
      removePasteOptionsFocusObservers()
      removePasteOptionsClickMonitor()
      guard let window else { return }
      linkModifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
        if let self, let window = self.window, window.isKeyWindow, (event.window ?? NSApp.keyWindow) === window {
          let point = self.convert(window.mouseLocationOutsideOfEventStream, from: nil)
          self.updateCommandLinkCursor(at: point, modifiers: event.modifierFlags)
        }
        return event
      }
      (delegate as? NativeRichTextEditor.Coordinator)?.parent.commands.noteLinkEditorDidAttach(self)
      installPasteOptionsFocusObservers(for: window)
      if pendingPaste != nil, pasteOptionsButton != nil {
        installPasteOptionsBoundsObserver()
        installPasteOptionsClickMonitor()
      }
    }

    isolated deinit {
      removeLinkModifierMonitor()
      if let historyPresentationObserver {
        NotificationCenter.default.removeObserver(historyPresentationObserver)
      }
      if let observer = pasteOptionsBoundsObserver {
        NotificationCenter.default.removeObserver(observer)
      }
      pasteOptionsFocusObservers.forEach(NotificationCenter.default.removeObserver)
      if let monitor = pasteOptionsClickMonitor {
        NSEvent.removeMonitor(monitor)
      }
    }

    private func removeLinkModifierMonitor() {
      if let linkModifierMonitor { NSEvent.removeMonitor(linkModifierMonitor) }
      linkModifierMonitor = nil
      showsCommandLinkCursor = false
    }

    override func layout() {
      super.layout()
      updatePasteOptionsPlacement()
    }

    private func updatePasteOptionsPlacement() {
      guard let pendingPaste else { return }
      guard let anchor = pasteOptionsAnchorRect(for: pendingPaste.range) else {
        cancelPasteOptions()
        return
      }
      positionPasteOptionsButton(anchor: anchor)
    }

    private func installPasteOptionsBoundsObserver() {
      guard pasteOptionsBoundsObserver == nil, let clipView = enclosingScrollView?.contentView
      else { return }
      clipView.postsBoundsChangedNotifications = true
      pasteOptionsBoundsObserver = NotificationCenter.default.addObserver(
        forName: NSView.boundsDidChangeNotification,
        object: clipView,
        queue: .main
      ) { [weak self] _ in
        DispatchQueue.main.async { [weak self] in
          self?.updatePasteOptionsPlacement()
        }
      }
    }

    private func removePasteOptionsBoundsObserver() {
      if let pasteOptionsBoundsObserver {
        NotificationCenter.default.removeObserver(pasteOptionsBoundsObserver)
        self.pasteOptionsBoundsObserver = nil
      }
    }

    private func installPasteOptionsClickMonitor() {
      guard pasteOptionsClickMonitor == nil else { return }
      pasteOptionsClickMonitor = NSEvent.addLocalMonitorForEvents(
        matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
      ) { [weak self] event in
        guard let self else { return event }
        MainActor.assumeIsolated {
          guard !self.isPasteOptionsMenuVisible,
            !self.isPasteOptionsEventInsideTextView(event)
          else { return }
          self.cancelPasteOptions()
        }
        return event
      }
    }

    private func isPasteOptionsEventInsideTextView(_ event: NSEvent) -> Bool {
      guard let textWindow = window, event.windowNumber == textWindow.windowNumber else {
        return false
      }
      let point = event.window == nil
        ? event.locationInWindow
        : convert(event.locationInWindow, from: nil)
      return bounds.contains(point)
    }

    private func removePasteOptionsClickMonitor() {
      if let pasteOptionsClickMonitor {
        NSEvent.removeMonitor(pasteOptionsClickMonitor)
        self.pasteOptionsClickMonitor = nil
      }
    }

    private func installPasteOptionsFocusObservers(for window: NSWindow) {
      let notificationCenter = NotificationCenter.default
      pasteOptionsFocusObservers = [
        notificationCenter.addObserver(
          forName: NSWindow.didResignKeyNotification,
          object: window,
          queue: .main
        ) { [weak self] _ in
          MainActor.assumeIsolated {
            self?.cancelPasteOptions()
          }
        },
        notificationCenter.addObserver(
          forName: NSApplication.didResignActiveNotification,
          object: NSApplication.shared,
          queue: .main
        ) { [weak self] _ in
          MainActor.assumeIsolated {
            self?.cancelPasteOptions()
          }
        }
      ]
    }

    private func removePasteOptionsFocusObservers() {
      pasteOptionsFocusObservers.forEach(NotificationCenter.default.removeObserver)
      pasteOptionsFocusObservers.removeAll()
    }

    func noteLinkTarget(atViewPoint point: NSPoint) -> UUID? {
      guard let character = characterIndex(atViewPoint: point) else { return nil }
      return NoteLinkParser.link(atUTF16Location: character, in: string)?.targetNoteID
    }

    private func webLinkURL(at index: Int) -> URL? {
      guard webLinkNote != nil, let storage = textStorage, index < storage.length else { return nil }
      return EditorWebLink.url(from: storage.attribute(.link, at: index, effectiveRange: nil))
    }

    private func characterIndex(atViewPoint point: NSPoint) -> Int? {
      guard let layoutManager, let textContainer,
        point.x >= textContainerOrigin.x,
        point.y >= textContainerOrigin.y,
        layoutManager.numberOfGlyphs > 0
      else {
        return nil
      }
      let textPoint = NSPoint(
        x: point.x - textContainerOrigin.x,
        y: point.y - textContainerOrigin.y
      )
      let glyphIndex = layoutManager.glyphIndex(for: textPoint, in: textContainer)
      guard glyphIndex < layoutManager.numberOfGlyphs,
        layoutManager
          .boundingRect(
            forGlyphRange: NSRange(location: glyphIndex, length: 1),
            in: textContainer
          )
          .contains(textPoint)
      else {
        return nil
      }
      let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
      guard characterIndex < (string as NSString).length else { return nil }
      return characterIndex
    }

    override func mouseDown(with event: NSEvent) {
      cancelPasteOptions()
      if hasMarkedText() {
        super.mouseDown(with: event)
        return
      }
      if imageEditing.begin(with: event) { return }
      guard let layoutManager, let textContainer else {
        super.mouseDown(with: event)
        return
      }

      let point = convert(event.locationInWindow, from: nil)
      if event.modifierFlags.contains(.command), let index = characterIndex(atViewPoint: point) {
        if let targetNoteID = NoteLinkParser.link(atUTF16Location: index, in: string)?.targetNoteID {
          if liveNoteIDs.contains(targetNoteID) {
            onOpenNoteLink?(targetNoteID)
          } else {
            onUnavailableNoteLink?()
          }
          return
        }
        if isSelectable, let url = webLinkURL(at: index) {
          closeWebLinkCard()
          openWebLink(url)
          return
        }
      }
      let textPoint = NSPoint(
        x: point.x - textContainerOrigin.x,
        y: point.y - textContainerOrigin.y
      )
      guard layoutManager.numberOfGlyphs > 0 else {
        super.mouseDown(with: event)
        return
      }

      let glyphPoint = NSPoint(
        x: max(0, textPoint.x),
        y: max(0, textPoint.y)
      )
      let glyphIndex = layoutManager.glyphIndex(for: glyphPoint, in: textContainer)
      guard glyphIndex < layoutManager.numberOfGlyphs else {
        super.mouseDown(with: event)
        return
      }
      let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
      let ns = string as NSString
      guard characterIndex < ns.length else {
        super.mouseDown(with: event)
        return
      }

      let paragraphRange = ns.paragraphRange(
        for: NSRange(location: characterIndex, length: 0)
      )
      guard let item = checklistItem(in: paragraphRange, string: ns) else {
        forwardClickSelection(with: event)
        return
      }

      guard checklistHitRect(for: item.markerRange)?.contains(point) == true else {
        forwardClickSelection(with: event)
        return
      }

      _ = toggleChecklist(
        markerRange: item.markerRange,
        contentLength: item.contentRange.length,
        currentlyCompleted: item.completed
      )
    }

    /// A checklist marker keeps priority over selection; every other click keeps
    /// AppKit's own depth, and a single click is widened off a note link so the
    /// caret cannot land inside the collapsed token.
    private func forwardClickSelection(with event: NSEvent) {
      let isMultiClick = event.clickCount > 1
      let extendsSelection = event.modifierFlags.contains(.shift)
      super.mouseDown(with: event)
      // Double-click selects the word and triple-click the paragraph through
      // AppKit, and Shift-click extends natively; the proposal snap in
      // selectionRange(forProposedRange:granularity:) widens those off a link.
      guard !isMultiClick, !extendsSelection else { return }
      snapSelectionToNoteLink()
    }

    private func snapSelectionToNoteLink() {
      let text = string as NSString
      let selection = selectedRange()
      let snapped = snappedSelection(for: selection, in: text)
      guard snapped != selection else { return }
      setSelectedRange(snapped)
    }

    override func mouseDragged(with event: NSEvent) {
      if imageEditing.isDragging {
        imageEditing.drag(with: event)
      } else {
        super.mouseDragged(with: event)
      }
    }

    override func mouseUp(with event: NSEvent) {
      if imageEditing.isDragging {
        imageEditing.end(with: event)
      } else {
        super.mouseUp(with: event)
      }
    }

    @discardableResult
    func applyInlineImageTransform(transform: InlineImageTransform, range: NSRange) -> Bool {
      guard isEditable, transform.isValid,
        let storage = textStorage,
        let original = inlineImageAttachment(in: range),
        let replacement = original.replacingTransform(transform)
      else { return false }
      var attributes = storage.attributes(at: range.location, effectiveRange: nil)
      attributes[.attachment] = replacement
      let content = NSAttributedString(string: "\u{fffc}", attributes: attributes)
      var changed = false
      breakUndoCoalescing()
      performUndoGroup {
        registerSelectionUndo(selectedRange())
        changed = replaceAttributedText(in: range, with: content, selecting: range)
        if changed { undoManager?.setActionName("Transform Image") }
      }
      breakUndoCoalescing()
      return changed
    }

    private func replaceSelectedLines(
      _ range: NSRange,
      original: String,
      with replacement: String,
      selectionOverride: NSRange? = nil
    ) {
      let clearsCompletedChecklist = original
        .split(separator: "\n", omittingEmptySubsequences: false)
        .contains { EditorListEngine.parse(String($0))?.isChecklistComplete == true }
      let replacementRange = NSRange(
        location: range.location,
        length: replacement.utf16.count
      )
      let originalParagraph = original.trimmingCharacters(in: .newlines)
      let isSingleEmptyListRemoval =
        (replacement.isEmpty || replacement == "\n")
        && (original == originalParagraph || original == originalParagraph + "\n")
        && EditorListEngine.parse(originalParagraph)?.content.isEmpty == true
      let selection: NSRange
      if let selectionOverride {
        selection = selectionOverride
      } else if original.isEmpty || original == "\n" {
        let offset = replacement.hasSuffix("\n")
          ? replacement.utf16.count - 1
          : replacement.utf16.count
        selection = NSRange(location: range.location + offset, length: 0)
      } else if isSingleEmptyListRemoval {
        selection = NSRange(location: range.location, length: 0)
      } else {
        selection = replacementRange
      }
      let attributed = attributedListReplacement(in: range, with: replacement)
      _ = replaceAttributedText(
        in: range,
        with: attributed,
        selecting: selection
      ) { storage, insertedRange in
        if clearsCompletedChecklist {
          storage.removeAttribute(.strikethroughStyle, range: insertedRange)
        }
      }
    }

    @discardableResult
    private func replaceText(
      in range: NSRange,
      with replacement: String,
      selecting selection: NSRange,
      updateAttributes: ((NSTextStorage, NSRange) -> Void)? = nil
    ) -> Bool {
      guard shouldChangeText(in: range, replacementString: replacement),
        let storage = textStorage
      else { return false }

      let insertedRange = NSRange(location: range.location, length: replacement.utf16.count)
      storage.beginEditing()
      storage.replaceCharacters(in: range, with: replacement)
      updateAttributes?(storage, insertedRange)
      storage.endEditing()
      setSelectedRange(selection)
      didChangeText()
      return true
    }

    @discardableResult
    private func replaceAttributedText(
      in range: NSRange,
      with replacement: NSAttributedString,
      selecting selection: NSRange,
      updateAttributes: ((NSTextStorage, NSRange) -> Void)? = nil
    ) -> Bool {
      guard shouldChangeText(in: range, replacementString: replacement.string),
        let storage = textStorage
      else { return false }

      let insertedRange = NSRange(location: range.location, length: replacement.length)
      storage.beginEditing()
      storage.replaceCharacters(in: range, with: replacement)
      updateAttributes?(storage, insertedRange)
      storage.endEditing()
      setSelectedRange(selection)
      didChangeText()
      return true
    }

    private func attributedListReplacement(
      in range: NSRange,
      with replacement: String
    ) -> NSAttributedString {
      guard let storage = textStorage else { return NSAttributedString(string: replacement) }
      let source = storage.attributedSubstring(from: range)
      let sourceLines = source.string.split(
        separator: "\n",
        omittingEmptySubsequences: false
      ).map(String.init)
      let replacementLines = replacement.split(
        separator: "\n",
        omittingEmptySubsequences: false
      ).map(String.init)
      guard sourceLines.count == replacementLines.count else {
        return NSAttributedString(string: replacement, attributes: typingAttributes)
      }

      let result = NSMutableAttributedString()
      var sourceLocation = 0
      for index in sourceLines.indices {
        let sourceLine = sourceLines[index]
        let replacementLine = replacementLines[index]
        let sourceLength = sourceLine.utf16.count
        let sourcePrefixLength = listPrefixLength(in: sourceLine)
        let replacementPrefixLength = listPrefixLength(in: replacementLine)
        let attributesLocation = min(
          sourceLocation + sourcePrefixLength,
          max(0, source.length - 1)
        )
        let sourceAttributes =
          source.length > 0
          ? source.attributes(at: attributesLocation, effectiveRange: nil)
          : typingAttributes
        let attributes = withoutInlineImageAttachment(sourceAttributes)
        let replacementNSString = replacementLine as NSString
        let replacementPrefix = replacementNSString.substring(
          with: NSRange(location: 0, length: replacementPrefixLength)
        )
        result.append(NSAttributedString(string: replacementPrefix, attributes: attributes))
        let contentLength = max(0, sourceLength - sourcePrefixLength)
        if contentLength > 0 {
          result.append(
            source.attributedSubstring(
              from: NSRange(
                location: sourceLocation + sourcePrefixLength,
                length: contentLength
              )
            )
          )
        }
        sourceLocation += sourceLength
        if index < sourceLines.index(before: sourceLines.endIndex) {
          let sourceNewlineAttributes =
            sourceLocation < source.length
            ? source.attributes(at: sourceLocation, effectiveRange: nil)
            : attributes
          let newlineAttributes = withoutInlineImageAttachment(sourceNewlineAttributes)
          result.append(NSAttributedString(string: "\n", attributes: newlineAttributes))
          sourceLocation += 1
        }
      }
      return result
    }

    private func withoutInlineImageAttachment(
      _ attributes: [NSAttributedString.Key: Any]
    ) -> [NSAttributedString.Key: Any] {
      guard attributes[.attachment] is InlineNoteImageAttachment else { return attributes }
      var result = attributes
      result.removeValue(forKey: .attachment)
      return result
    }

    private func listPrefixLength(in line: String) -> Int {
      if let parsed = EditorListEngine.parse(line) {
        return (parsed.depth * 4) + line.dropFirst(parsed.depth * 4)
          .prefix(while: { $0 != " " }).utf16.count + 1
      }
      return line.prefix(while: { $0 == " " }).utf16.count
    }

    @discardableResult
    private func toggleChecklist(
      markerRange: NSRange,
      contentLength: Int,
      currentlyCompleted: Bool
    ) -> Bool {
      let contentRange = NSRange(
        location: NSMaxRange(markerRange) + 1,
        length: contentLength
      )
      let selection = selectedRange()
      let completed = !currentlyCompleted
      undoManager?.beginUndoGrouping()
      defer { undoManager?.endUndoGrouping() }
      registerSelectionUndo(selection)
      registerStrikethroughUndo(
        enabled: currentlyCompleted,
        range: contentRange
      )
      let changed = replaceText(
        in: markerRange,
        with: completed ? "●" : "○",
        selecting: selection
      ) { storage, _ in
        guard contentRange.length > 0 else { return }
        if completed {
          storage.addAttribute(
            .strikethroughStyle,
            value: NSUnderlineStyle.single.rawValue,
            range: contentRange
          )
        } else {
          storage.removeAttribute(.strikethroughStyle, range: contentRange)
        }
      }
      guard changed else { return false }
      if selection.length == 0,
        selection.location >= contentRange.location,
        selection.location <= NSMaxRange(contentRange)
      {
        typingAttributes[.strikethroughStyle] = completed ? NSUnderlineStyle.single.rawValue : 0
      }
      registerSelectionUndo(selection)
      if completed {
        showChecklistCompletionAnimation(
          for: markerRange,
          contentLength: contentLength
        )
      } else {
        removeChecklistCompletionOverlay()
      }
      return true
    }

    private func checklistItems(in dirtyRect: NSRect? = nil) -> [ChecklistItem] {
      let ns = string as NSString
      guard ns.length > 0 else { return [] }
      let characterRange: NSRange
      if let dirtyRect {
        guard let layoutManager, let textContainer, layoutManager.numberOfGlyphs > 0 else {
          return []
        }
        let containerRect = dirtyRect.offsetBy(
          dx: -textContainerOrigin.x,
          dy: -textContainerOrigin.y
        )
        let glyphRange = layoutManager.glyphRange(
          forBoundingRect: containerRect,
          in: textContainer
        )
        guard glyphRange.length > 0 else { return [] }
        characterRange = layoutManager.characterRange(
          forGlyphRange: glyphRange,
          actualGlyphRange: nil
        )
      } else {
        characterRange = NSRange(location: 0, length: ns.length)
      }

      var location = min(characterRange.location, ns.length)
      let end = min(ns.length, NSMaxRange(characterRange))
      var items: [ChecklistItem] = []
      while location < end {
        let paragraphRange = ns.paragraphRange(
          for: NSRange(location: location, length: 0)
        )
        if let item = checklistItem(in: paragraphRange, string: ns) { items.append(item) }
        let nextLocation = NSMaxRange(paragraphRange)
        guard nextLocation > location else { break }
        location = nextLocation
      }
      return items
    }

    private func parsedListItems() -> [ParsedListItem] {
      let ns = string as NSString
      guard ns.length > 0 else { return [] }
      var location = 0
      var items: [ParsedListItem] = []
      while location < ns.length {
        let paragraphRange = ns.paragraphRange(
          for: NSRange(location: location, length: 0)
        )
        if let item = parsedListItem(in: paragraphRange, string: ns) {
          items.append(item)
        }
        let nextLocation = NSMaxRange(paragraphRange)
        guard nextLocation > location else { break }
        location = nextLocation
      }
      return items
    }

    private func checklistItem(in paragraphRange: NSRange, string ns: NSString) -> ChecklistItem? {
      guard let item = parsedListItem(in: paragraphRange, string: ns),
        item.parsed.style == .checklist
      else {
        return nil
      }
      return ChecklistItem(
        markerRange: item.markerRange,
        contentRange: item.contentRange,
        completed: item.parsed.isChecklistComplete
      )
    }

    private func selectedBulletPrefixRanges() -> [NSRange] {
      let ns = string as NSString
      guard ns.length > 0 else { return [] }
      var prefixes: [NSRange] = []
      var seenPrefixes = Set<NSRange>()
      for selection in selectedRanges.map(\.rangeValue) where selection.length > 0 {
        guard selection.location != NSNotFound,
          selection.location >= 0,
          selection.location < ns.length
        else {
          continue
        }
        let end = min(ns.length, NSMaxRange(selection))
        var location = selection.location
        while location < end {
          let paragraphRange = ns.paragraphRange(
            for: NSRange(location: location, length: 0)
          )
          if let prefix = bulletPrefixRange(in: paragraphRange, string: ns),
            NSIntersectionRange(selection, prefix).length > 0,
            seenPrefixes.insert(prefix).inserted
          {
            prefixes.append(prefix)
          }
          let nextLocation = NSMaxRange(paragraphRange)
          guard nextLocation > location else { break }
          location = nextLocation
        }
      }
      return prefixes
    }

    private func parsedListItem(in paragraphRange: NSRange, string ns: NSString) -> ParsedListItem? {
      if EditorListEngine.cannotStartListItem(in: paragraphRange, text: ns) { return nil }
      let paragraph = ns.substring(with: paragraphRange).trimmingCharacters(in: .newlines)
      guard let parsed = EditorListEngine.parse(paragraph) else { return nil }
      let markerStart = parsed.depth * 4
      guard markerStart < paragraph.utf16.count else { return nil }
      let remainder = paragraph.dropFirst(markerStart)
      guard let separator = remainder.firstIndex(of: " ") else { return nil }
      let markerLength = remainder[..<separator].utf16.count
      let markerRange = NSRange(
        location: paragraphRange.location + markerStart,
        length: markerLength
      )
      return ParsedListItem(
        markerRange: markerRange,
        contentRange: NSRange(
          location: NSMaxRange(markerRange) + 1,
          length: parsed.content.utf16.count
        ),
        parsed: parsed
      )
    }

    private func parsedChecklistItem(in paragraphRange: NSRange, string ns: NSString) -> ParsedListItem? {
      guard EditorListEngine.mayStartChecklist(in: paragraphRange, text: ns),
        let item = parsedListItem(in: paragraphRange, string: ns), item.parsed.style == .checklist
      else { return nil }
      return item
    }

    private func bulletListItem(at location: Int, string ns: NSString) -> (
      paragraphRange: NSRange,
      markerRange: NSRange,
      contentRange: NSRange,
      parsed: ParsedEditorListLine
    )? {
      guard location != NSNotFound, location >= 0, location <= ns.length else { return nil }
      let probe = location == ns.length && location > 0 ? location - 1 : location
      let paragraphRange = ns.paragraphRange(
        for: NSRange(location: probe, length: 0)
      )
      guard let item = parsedListItem(in: paragraphRange, string: ns),
        case .bullet = item.parsed.style
      else {
        return nil
      }
      return (
        paragraphRange: paragraphRange,
        markerRange: item.markerRange,
        contentRange: item.contentRange,
        parsed: item.parsed
      )
    }

    /// Gives every text list marker the font its own line's text wears.
    ///
    /// A marker that carried a bigger font would re-measure its line: the paragraph
    /// pins one line height, so a taller descender lifts the line's baseline inside
    /// it and the text jumps the moment the marker's font changes. The scaled marker
    /// an ideographic line needs is therefore drawn by the view — see
    /// `scaledListMarkers` — while storage keeps the line's own font, so a stray
    /// marker font from an older note, a paste, or an undo is repaired without
    /// moving anything.
    @discardableResult
    func normalizeListMarkerFonts(in range: NSRange? = nil) -> Int {
      guard !hasMarkedText(), let storage = textStorage, storage.length > 0 else { return 0 }
      let ns = string as NSString
      let start = min(max(0, range?.location ?? 0), ns.length)
      let end = min(max(start, range.map(NSMaxRange) ?? ns.length), ns.length)
      var changes = 0
      var location = start
      storage.beginEditing()
      while location < end {
        let paragraphRange = ns.paragraphRange(for: NSRange(location: location, length: 0))
        if let item = parsedListItem(in: paragraphRange, string: ns),
          item.markerRange.length > 0,
          isTextListMarker(item.parsed.style)
        {
          let contentIndex = min(item.contentRange.location, ns.length - 1)
          let contentFont =
            (storage.attribute(.font, at: contentIndex, effectiveRange: nil) as? NSFont)
            ?? configuredBodyFont
          let current =
            storage.attribute(.font, at: item.markerRange.location, effectiveRange: nil)
            as? NSFont
          let matches =
            current.map {
              $0.fontName == contentFont.fontName
                && abs($0.pointSize - contentFont.pointSize) < 0.01
            } ?? false
          if !matches {
            storage.addAttribute(.font, value: contentFont, range: item.markerRange)
            changes += 1
          }
        }
        let nextLocation = NSMaxRange(paragraphRange)
        guard nextLocation > location else { break }
        location = nextLocation
      }
      storage.endEditing()
      return changes
    }

    /// A marker the text system cannot draw at the size its line needs. An ideograph
    /// fills its em square far more completely than a capital, so a bullet at the body
    /// size reads as a smaller dot beside CJK text. Storage keeps the line's own font —
    /// a bigger one would change the line's metrics inside its fixed line height — and
    /// the view draws the marker at the scaled size in this font instead.
    private struct ScaledListMarker {
      let range: NSRange
      let font: NSFont
      /// The ink resolved from storage before the native glyph was hidden. Reading
      /// it at draw time would read back the clear temporary colour that hides that
      /// glyph, and the marker would be painted invisible.
      let ink: NSColor
      let isEmpty: Bool
    }

    /// Test hook: the markers this view draws itself instead of the text system.
    var drawnListMarkerPresentations: [(range: NSRange, font: NSFont)] {
      scaledListMarkers.map { ($0.range, $0.font) }
    }

    private var scaledListMarkers: [ScaledListMarker] = []
    private var temporaryScaledMarkerSlices: [TemporaryAttributeSlice] = []

    /// Collects every text list marker this view draws and hides the glyph the
    /// text system would otherwise paint for it.
    ///
    /// Every marker is registered, at every scale: a marker the view does not draw
    /// would fall back to the text system, and that fallback is a different size
    /// and weight from the drawn one, which is how a bullet came to change size
    /// while its own paragraph was being typed.
    private func refreshScaledListMarkers(
      items: [ParsedListItem],
      storage: NSTextStorage,
      layoutManager: NSLayoutManager
    ) {
      // The note's family is constant during this pass. Resolve each distinct
      // line size once; a local cache needs no invalidation when the note changes.
      var bodyFont: NSFont?
      var fonts: [CGFloat: NSFont] = [:]
      for item in items where isTextListMarker(item.parsed.style) {
        let contentIndex = min(item.contentRange.location, storage.length - 1)
        if bodyFont == nil { bodyFont = configuredBodyFont }
        guard let bodyFont else { continue }
        let contentFont =
          (storage.attribute(.font, at: contentIndex, effectiveRange: nil) as? NSFont)
          ?? bodyFont
        let font: NSFont
        if let cached = fonts[contentFont.pointSize] {
          font = cached
        } else {
          font = NSFont(descriptor: bodyFont.fontDescriptor, size: contentFont.pointSize) ?? bodyFont
          fonts[contentFont.pointSize] = font
        }
        let storedInk = (storage.attribute(
          .foregroundColor, at: item.markerRange.location, effectiveRange: nil
        ) as? NSColor) ?? (storage.attribute(
          .foregroundColor, at: contentIndex, effectiveRange: nil
        ) as? NSColor)
        let ink: NSColor
        if let storedInk, !storedInk.isEqual(NSColor.textColor) {
          ink = storedInk
        } else {
          ink = effectiveForegroundColor(
            at: item.markerRange.location,
            storage: storage,
            layoutManager: layoutManager
          )
        }
        scaledListMarkers.append(
          ScaledListMarker(
            range: item.markerRange,
            font: font,
            ink: ink,
            isEmpty: item.contentRange.length == 0
          )
        )
        temporaryScaledMarkerSlices.append(contentsOf: temporaryAttributeSlices(
          .foregroundColor,
          in: item.markerRange,
          layoutManager: layoutManager
        ))
        layoutManager.addTemporaryAttribute(
          .foregroundColor,
          value: NSColor.clear,
          forCharacterRange: item.markerRange
        )
      }
    }

    private func drawScaledListMarkers(in dirtyRect: NSRect) {
      guard let storage = textStorage, let layoutManager, let textContainer,
        !scaledListMarkers.isEmpty,
        let context = NSGraphicsContext.current?.cgContext
      else { return }
      let visibleGlyphs = layoutManager.glyphRange(
        forBoundingRect: dirtyRect.offsetBy(
          dx: -textContainerOrigin.x, dy: -textContainerOrigin.y
        ),
        in: textContainer
      )
      guard visibleGlyphs.length > 0 else { return }
      let visibleCharacters = layoutManager.characterRange(
        forGlyphRange: visibleGlyphs, actualGlyphRange: nil
      )
      let selection = selectedRange()
      for marker in scaledListMarkers(in: visibleCharacters) {
        let glyphRange = layoutManager.glyphRange(
          forCharacterRange: marker.range,
          actualCharacterRange: nil
        )
        guard glyphRange.length > 0 else { continue }
        let slot = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
          .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        guard slot.intersects(dirtyRect) else { continue }
        let fragment = layoutManager.lineFragmentRect(
          forGlyphAt: glyphRange.location,
          effectiveRange: nil
        )
        let location = layoutManager.location(forGlyphAt: glyphRange.location)
        // Both axes come from the glyph's own layout position, which is where the
        // text system would have painted it: drawing the marker ourselves must not
        // move it by so much as a pixel.
        let baseline = textContainerOrigin.y + fragment.minY + location.y
        let originX = textContainerOrigin.x + fragment.minX + location.x
        let isSelected =
          selection.length > 0
          && NSIntersectionRange(selection, marker.range).length > 0
        let ink =
          (isSelected ? selectedTextAttributes[.foregroundColor] as? NSColor : nil)
          ?? marker.ink
        let opacity = marker.isEmpty ? ChecklistMarkerDrawing.emptyListMarkerOpacity : 1
        let text = (storage.string as NSString).substring(with: marker.range)
        let line = CTLineCreateWithAttributedString(
          NSAttributedString(
            string: text,
            attributes: [
              .font: marker.font,
              .foregroundColor: ink.withAlphaComponent(ink.alphaComponent * opacity),
            ]
          )
        )
        context.saveGState()
        if usesGrayscaleTextAntialiasing { context.setShouldSmoothFonts(false) }
        context.textMatrix = CGAffineTransform(scaleX: 1, y: isFlipped ? -1 : 1)
        context.textPosition = CGPoint(x: originX, y: baseline)
        CTLineDraw(line, context)
        context.restoreGState()
      }
    }

    /// Markers are collected in document order. Find the dirty slice before
    /// asking TextKit for glyph geometry, so repainting a caret or scrolling a
    /// long note does not lay out every offscreen list marker.
    private func scaledListMarkers(in range: NSRange) -> ArraySlice<ScaledListMarker> {
      var lower = 0
      var upper = scaledListMarkers.count
      while lower < upper {
        let middle = lower + (upper - lower) / 2
        if NSMaxRange(scaledListMarkers[middle].range) <= range.location {
          lower = middle + 1
        } else {
          upper = middle
        }
      }
      let start = lower
      let end = NSMaxRange(range)
      while lower < scaledListMarkers.count, scaledListMarkers[lower].range.location < end {
        lower += 1
      }
      return scaledListMarkers[start..<lower]
    }

    /// Bullets and numbers are drawn from their stored characters; checklist
    /// markers are drawn by the editor itself, so they keep their own scale.
    private func isTextListMarker(_ style: EditorListStyle) -> Bool {
      switch style {
      case .bullet, .number: return true
      case .checklist: return false
      }
    }


    private func removeBulletPrefix(in paragraphRange: NSRange, contentStart: Int) {
      performUndoGroup {
        _ = replaceText(
          in: NSRange(
            location: paragraphRange.location,
            length: contentStart - paragraphRange.location
          ),
          with: "",
          selecting: NSRange(location: paragraphRange.location, length: 0)
        )
      }
    }

    private func bulletPrefixRange(in paragraphRange: NSRange, string ns: NSString) -> NSRange? {
      guard let item = parsedListItem(in: paragraphRange, string: ns),
        case .bullet = item.parsed.style
      else {
        return nil
      }
      return NSRange(
        location: item.markerRange.location,
        length: item.contentRange.location - item.markerRange.location
      )
    }

    private func normalizedBulletCaretRange(_ range: NSRange) -> NSRange {
      let ns = string as NSString
      guard range.location != NSNotFound,
        range.location >= 0,
        range.location <= ns.length,
        range.length <= ns.length - range.location
      else {
        return range
      }

      if range.length == 0 {
        guard let item = bulletListItem(at: range.location, string: ns),
          range.location < item.contentRange.location
        else {
          return range
        }
        return NSRange(location: item.contentRange.location, length: 0)
      }

      var location = range.location
      var end = NSMaxRange(range)
      if let prefix = bulletPrefixRange(
        in: ns.paragraphRange(for: NSRange(location: location, length: 0)),
        string: ns
      ), prefix.location <= location, location < NSMaxRange(prefix) {
        location = prefix.location
      }
      if let prefix = bulletPrefixRange(
        in: ns.paragraphRange(for: NSRange(location: end - 1, length: 0)),
        string: ns
      ), prefix.location < end, end < NSMaxRange(prefix) {
        end = NSMaxRange(prefix)
      }
      return NSRange(location: location, length: end - location)
    }

    private func rangesExcluding(
      _ range: NSRange,
      ranges excludedRanges: [NSRange]
    ) -> [NSRange] {
      let end = NSMaxRange(range)
      var location = range.location
      var result: [NSRange] = []
      for excluded in excludedRanges.sorted(by: { $0.location < $1.location }) {
        guard excluded.location < end else { break }
        let overlapStart = max(location, excluded.location)
        let overlapEnd = min(end, NSMaxRange(excluded))
        guard overlapEnd > location else { continue }
        if overlapStart > location {
          result.append(NSRange(location: location, length: overlapStart - location))
        }
        location = overlapEnd
        if location == end { break }
      }
      if location < end {
        result.append(NSRange(location: location, length: end - location))
      }
      return result
    }

    private func applyChecklistRecession(
      in range: NSRange,
      storage: NSTextStorage,
      layoutManager: NSLayoutManager
    ) {
      guard range.length > 0 else { return }
      storage.enumerateAttribute(.foregroundColor, in: range) { value, subrange, _ in
        let effectiveColor = (
          layoutManager.temporaryAttribute(
            .foregroundColor,
            atCharacterIndex: subrange.location,
            effectiveRange: nil
          ) as? NSColor
        ) ?? (value as? NSColor) ?? .textColor
        let recessionColor = effectiveColor.withAlphaComponent(
          effectiveColor.alphaComponent * 0.72
        )
        layoutManager.addTemporaryAttribute(
          .foregroundColor,
          value: recessionColor,
          forCharacterRange: subrange
        )
        layoutManager.addTemporaryAttribute(
          .strikethroughColor,
          value: recessionColor,
          forCharacterRange: subrange
        )
      }
    }

    private func effectiveForegroundColor(
      at location: Int,
      storage: NSTextStorage,
      layoutManager: NSLayoutManager
    ) -> NSColor {
      (layoutManager.temporaryAttribute(
        .foregroundColor,
        atCharacterIndex: location,
        effectiveRange: nil
      ) as? NSColor)
        ?? (storage.attribute(.foregroundColor, at: location, effectiveRange: nil) as? NSColor)
        ?? .textColor
    }

    private func updateHoveredChecklistMarker(at point: NSPoint?) {
      let hovered = point.flatMap { point -> NSRange? in
        guard let layoutManager, let textContainer, layoutManager.numberOfGlyphs > 0 else {
          return nil
        }
        let textPoint = NSPoint(
          x: max(0, point.x - textContainerOrigin.x),
          y: max(0, point.y - textContainerOrigin.y)
        )
        let glyphIndex = layoutManager.glyphIndex(for: textPoint, in: textContainer)
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
        let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        let ns = string as NSString
        guard characterIndex < ns.length,
          let item = checklistItem(
            in: ns.paragraphRange(for: NSRange(location: characterIndex, length: 0)),
            string: ns
          ),
          checklistHitRect(for: item.markerRange)?.contains(point) == true
        else { return nil }
        return item.markerRange
      }
      guard hovered != hoveredChecklistMarkerRange else { return }
      hoveredChecklistMarkerRange = hovered
      needsDisplay = true
    }

    private func registerStrikethroughUndo(enabled: Bool, range: NSRange) {
      undoManager?.registerUndo(withTarget: self) { target in
        target.registerStrikethroughUndo(enabled: !enabled, range: range)
        target.removeChecklistCompletionOverlay()
        target.clearChecklistPresentation()
        guard let storage = target.textStorage, range.length > 0 else { return }
        if enabled {
          storage.addAttribute(
            .strikethroughStyle,
            value: NSUnderlineStyle.single.rawValue,
            range: range
          )
        } else {
          storage.removeAttribute(.strikethroughStyle, range: range)
        }
        target.didChangeText()
      }
    }

    private func renumberNumberedList(
      around affectedRange: NSRange,
      preservingEmptyListCaretAt caretLocation: Int? = nil
    ) {
      guard let blockRange = numberedBlockRange(around: affectedRange) else { return }
      let ns = string as NSString
      let original = ns.substring(with: blockRange)
      let renumbered = EditorListEngine.renumber(
        original,
        preferredNumberStyle: numberStyleMetadata(at: affectedRange.location)
      )
      guard original != renumbered else { return }
      let selection: NSRange
      if let caretLocation,
        caretLocation >= blockRange.location,
        caretLocation <= NSMaxRange(blockRange)
      {
        let lineRange = ns.lineRange(
          for: NSRange(location: caretLocation, length: 0)
        )
        let prefixRange = NSRange(
          location: blockRange.location,
          length: lineRange.location - blockRange.location
        )
        let lineIndex = ns.substring(with: prefixRange).filter { $0 == "\n" }.count
        let renumberedLines = renumbered.components(separatedBy: "\n")
        if renumberedLines.indices.contains(lineIndex),
          EditorListEngine.parse(renumberedLines[lineIndex])?.content.isEmpty == true
        {
          let precedingLength = renumberedLines.prefix(lineIndex).reduce(0) {
            $0 + $1.utf16.count + 1
          }
          selection = NSRange(
            location: blockRange.location + precedingLength
              + renumberedLines[lineIndex].utf16.count,
            length: 0
          )
        } else {
          selection = selectedRange()
        }
      } else {
        selection = selectedRange()
      }
      let attributed = attributedListReplacement(in: blockRange, with: renumbered)
      _ = replaceAttributedText(in: blockRange, with: attributed, selecting: selection)
    }

    private func numberedBlockRange(around affectedRange: NSRange) -> NSRange? {
      let ns = string as NSString
      guard ns.length > 0 else { return nil }
      var block = ns.lineRange(for: NSRange(
        location: min(affectedRange.location, ns.length),
        length: min(affectedRange.length, max(0, ns.length - affectedRange.location))
      ))
      let selectedLines = ns.substring(with: block)
        .split(separator: "\n", omittingEmptySubsequences: true)
      guard selectedLines.contains(where: {
        guard let parsed = EditorListEngine.parse(String($0)) else { return false }
        if case .number = parsed.style { return true }
        return false
      }) else { return nil }

      while block.location > 0 {
        let previous = ns.lineRange(
          for: NSRange(location: block.location - 1, length: 0)
        )
        let line = ns.substring(with: previous).trimmingCharacters(in: .newlines)
        guard let parsed = EditorListEngine.parse(line), case .number = parsed.style else {
          break
        }
        block = NSUnionRange(block, previous)
      }
      while NSMaxRange(block) < ns.length {
        let next = ns.lineRange(
          for: NSRange(location: NSMaxRange(block), length: 0)
        )
        let line = ns.substring(with: next).trimmingCharacters(in: .newlines)
        guard let parsed = EditorListEngine.parse(line), case .number = parsed.style else {
          break
        }
        block = NSUnionRange(block, next)
      }
      return block
    }

    private func synchronizeNumberStyleMetadata(
      in range: NSRange,
      explicitStyle: EditorNumberStyle? = nil,
      useAutomaticDepth: Bool = false
    ) {
      guard let storage = textStorage, storage.length > 0 else { return }
      let ns = string as NSString
      var location = range.location
      let end = min(NSMaxRange(range), ns.length)
      while location <= end, location < ns.length {
        let paragraphRange = ns.paragraphRange(
          for: NSRange(location: location, length: 0)
        )
        let line = ns.substring(with: paragraphRange).trimmingCharacters(in: .newlines)
        let parsed = EditorListEngine.parse(line, preferredNumberStyle: explicitStyle)
        let style: EditorNumberStyle?
        if let explicitStyle, parsed.map({ if case .number = $0.style { true } else { false } }) == true {
          style = explicitStyle
        } else if useAutomaticDepth, let parsed,
          case .number = parsed.style
        {
          style = EditorListEngine.automaticNumber(depth: parsed.depth)
        } else {
          style = nil
        }
        let existing =
          (storage.attribute(.paragraphStyle, at: paragraphRange.location, effectiveRange: nil)
            as? NSParagraphStyle) ?? .default
        let paragraphStyle = existing.mutableCopy() as! NSMutableParagraphStyle
        paragraphStyle.textLists = style.map {
          [
            NSTextList(
              markerFormat: $0.markerFormat,
              options: 0
            )
          ]
        } ?? []
        storage.addAttribute(.paragraphStyle, value: paragraphStyle, range: paragraphRange)
        location = NSMaxRange(paragraphRange)
      }
    }

    private func numberStyleMetadata(at location: Int) -> EditorNumberStyle? {
      guard let storage = textStorage, storage.length > 0 else { return nil }
      let safeLocation = min(location, storage.length - 1)
      guard
        let paragraphStyle = storage.attribute(
          .paragraphStyle,
          at: safeLocation,
          effectiveRange: nil
        ) as? NSParagraphStyle,
        let format = paragraphStyle.textLists.last?.markerFormat
      else { return nil }
      return EditorNumberStyle(markerFormat: format)
    }

    /// Set just before the model rewrites a saved dictation.
    var rewordsNextExternalEdit = false
    private var lastProgrammaticText: String?

    /// Undoes the last programmatic edit, if nothing has changed the text since.
    fileprivate func undoLastProgrammaticEdit() -> Bool {
      guard let undoManager, undoManager.canUndo, undoManager.undoActionName == "Agent Edit",
        let last = lastProgrammaticText, string.utf8.elementsEqual(last.utf8)
      else { return false }
      lastProgrammaticText = nil
      undoManager.undo()
      return true
    }

    /// Applies one programmatic edit — a dictation commit or an agent rewrite —
    /// as a single undo step named after its author, over the exact range it
    /// replaces. A caller that cannot express a change as one edit must keep
    /// using the wholesale reload instead of routing a whole-note rewrite here.
    @discardableResult
    func applyProgrammaticEdit(
      range: NSRange,
      replacement: NSAttributedString,
      actionName: String
    ) -> Bool {
      guard isEditable, !hasMarkedText(), let storage = textStorage,
        range.location != NSNotFound,
        range.location >= 0,
        NSMaxRange(range) <= storage.length
      else { return false }
      let selection = selectionAfterEdit(range: range, replacementLength: replacement.length)
      breakUndoCoalescing()
      defer { breakUndoCoalescing() }
      var applied = false
      performStandaloneUndoGroup {
        registerSelectionUndo(selectedRange())
        applied = replaceAttributedText(in: range, with: replacement, selecting: selection)
        if applied { undoManager?.setActionName(actionName) }
      }
      lastProgrammaticText = applied ? string : nil
      return applied
    }

    private func selectionAfterEdit(range: NSRange, replacementLength: Int) -> NSRange {
      let selection = selectedRange()
      let delta = replacementLength - range.length
      if NSMaxRange(selection) <= range.location { return selection }
      if selection.location >= NSMaxRange(range) {
        return NSRange(location: selection.location + delta, length: selection.length)
      }
      return NSRange(location: range.location + replacementLength, length: 0)
    }

    private func registerSelectionUndo(_ selection: NSRange) {
      undoManager?.registerUndo(withTarget: self) { textView in
        textView.registerSelectionUndo(textView.selectedRange())
        textView.setSelectedRange(selection)
      }
    }

    private func performUndoGroup(_ action: () -> Void) {
      undoManager?.beginUndoGrouping()
      action()
      undoManager?.endUndoGrouping()
    }

    private func performStandaloneUndoGroup(_ action: () -> Void) {
      guard let undoManager, undoManager.groupsByEvent, undoManager.groupingLevel == 0 else {
        return performUndoGroup(action)
      }
      undoManager.groupsByEvent = false
      defer { undoManager.groupsByEvent = true }
      performUndoGroup(action)
    }

    func expectDictationBody(_ body: String) {
      if let index = expectedDictationBodies.firstIndex(where: {
        editorTextExactlyMatches($0, body)
      }) {
        expectedDictationBodies.remove(at: index)
      }
      expectedDictationBodies.append(body)
      if expectedDictationBodies.count > Self.maximumExpectedDictationBodies {
        expectedDictationBodies.removeFirst(
          expectedDictationBodies.count - Self.maximumExpectedDictationBodies
        )
      }
    }

    func installDictationMarker(
      id: UUID,
      perform: @escaping @MainActor (UUID, Bool) -> Void
    ) {
      guard let undoManager,
        !hasDictationMarker(id: id, undo: true),
        !hasDictationMarker(id: id, undo: false)
      else { return }
      let target = dictationMarkerTargets[id] ?? DictationMarkerTarget()
      dictationMarkerTargets[id] = target
      breakUndoCoalescing()
      defer { breakUndoCoalescing() }
      performStandaloneUndoGroup {
        registerDictationMarkerUndo(id: id, target: target, undo: true, perform: perform)
        undoManager.setActionName(DictationMarkerActionName.name(for: id))
      }
    }

    func discardDictationMarker(id: UUID) {
      guard !isRestoringDictationMarker, let undoManager,
        let target = dictationMarkerTargets.removeValue(forKey: id)
      else { return }
      if undoManager.isUndoing || undoManager.isRedoing {
        DispatchQueue.main.async { [weak self, weak undoManager] in
          MainActor.assumeIsolated {
            guard let self, let undoManager else { return }
            self.breakUndoCoalescing()
            undoManager.removeAllActions(withTarget: target)
            self.breakUndoCoalescing()
          }
        }
        return
      }
      breakUndoCoalescing()
      defer { breakUndoCoalescing() }
      undoManager.removeAllActions(withTarget: target)
    }

    /// Drops everything this note could redo, as a new edit would, and keeps its undo stack.
    func discardDictationRedoBranch() {
      guard let undoManager, undoManager.canRedo,
        !undoManager.isUndoing, !undoManager.isRedoing
      else { return }
      let target = DictationMarkerTarget()
      breakUndoCoalescing()
      defer { breakUndoCoalescing() }
      performStandaloneUndoGroup {
        undoManager.registerUndo(withTarget: target) { _ in }
      }
      undoManager.removeAllActions(withTarget: target)
    }

    func restoreDictationMarker(id: UUID, undo: Bool) {
      guard let undoManager else { return }
      if undoManager.isUndoing || undoManager.isRedoing {
        DispatchQueue.main.async { [weak self] in
          MainActor.assumeIsolated {
            self?.performDictationMarkerRestore(id: id, undo: undo)
          }
        }
        return
      }
      performDictationMarkerRestore(id: id, undo: undo)
    }

    func hasDictationMarker(id: UUID, undo: Bool) -> Bool {
      guard let undoManager, dictationMarkerTargets[id] != nil else { return false }
      let actionName = DictationMarkerActionName.name(for: id)
      return undo
        ? undoManager.undoActionName == actionName
        : undoManager.redoActionName == actionName
    }

    @discardableResult
    fileprivate func consumeExpectedDictationPublication(_ body: String) -> Bool {
      guard consumeExpectedDictationBody(body) else { return false }
      rewordsNextExternalEdit = false
      clearProgrammaticEditTracking()
      return true
    }

    fileprivate func clearExpectedDictationBodies() {
      expectedDictationBodies.removeAll()
    }

    fileprivate func clearDictationMarkerTargets() {
      dictationMarkerTargets.removeAll()
    }

    fileprivate func clearProgrammaticEditTracking() {
      lastProgrammaticText = nil
    }

    private func consumeExpectedDictationBody(_ body: String) -> Bool {
      guard !expectedDictationBodies.isEmpty,
        let index = expectedDictationBodies.firstIndex(where: {
          editorTextExactlyMatches($0, body)
        })
      else { return false }
      expectedDictationBodies.removeFirst(index + 1)
      return true
    }

    private func registerDictationMarkerUndo(
      id: UUID,
      target: DictationMarkerTarget,
      undo: Bool,
      perform: @escaping @MainActor (UUID, Bool) -> Void
    ) {
      undoManager?.registerUndo(withTarget: target) { [weak self] _ in
        self?.invokeDictationMarker(id: id, target: target, undo: undo, perform: perform)
      }
    }

    private func invokeDictationMarker(
      id: UUID,
      target: DictationMarkerTarget,
      undo: Bool,
      perform: @escaping @MainActor (UUID, Bool) -> Void
    ) {
      guard let undoManager else { return }
      registerDictationMarkerUndo(id: id, target: target, undo: !undo, perform: perform)
      undoManager.setActionName(DictationMarkerActionName.name(for: id))
      guard !isRestoringDictationMarker else { return }
      perform(id, undo)
    }

    private func performDictationMarkerRestore(id: UUID, undo: Bool) {
      guard let undoManager, !isRestoringDictationMarker else { return }
      let markerIsOnUndoStack = !undo
      guard hasDictationMarker(id: id, undo: markerIsOnUndoStack) else { return }
      breakUndoCoalescing()
      defer { breakUndoCoalescing() }
      isRestoringDictationMarker = true
      defer { isRestoringDictationMarker = false }
      if markerIsOnUndoStack {
        undoManager.undo()
      } else {
        undoManager.redo()
      }
    }

    private func maskingChartMetadata(_ text: NSMutableString, from offset: Int) {
      guard let charts = (superview as? NativeEditorDocumentView)?.inlineCharts else { return }
      let span = NSRange(location: offset, length: text.length)
      for marker in charts.hiddenMarkerRanges {
        let overlap = NSIntersectionRange(marker, span)
        guard overlap.length > 0 else { continue }
        text.replaceCharacters(
          in: NSRange(location: overlap.location - offset, length: overlap.length),
          with: String(repeating: " ", count: overlap.length)
        )
      }
    }

    override func accessibilityValue() -> String? {
      guard let text = super.accessibilityValue() else { return nil }
      let masked = NSMutableString(string: text)
      maskingChartMetadata(masked, from: 0)
      return masked as String
    }

    override func accessibilityString(for range: NSRange) -> String? {
      guard let text = super.accessibilityString(for: range) else { return nil }
      let masked = NSMutableString(string: text)
      maskingChartMetadata(masked, from: range.location)
      return masked as String
    }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
      guard let text = super.accessibilityAttributedString(for: range) else { return nil }
      let masked = NSMutableAttributedString(attributedString: text)
      maskingChartMetadata(masked.mutableString, from: range.location)
      return masked
    }

    override func accessibilitySelectedText() -> String? {
      guard let text = super.accessibilitySelectedText() else { return nil }
      let masked = NSMutableString(string: text)
      maskingChartMetadata(masked, from: selectedRange().location)
      return masked as String
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
      var actions = super.accessibilityCustomActions() ?? []
      if isEditable, selectedInlineImage() != nil {
        actions.append(contentsOf: [
          NSAccessibilityCustomAction(
            name: "Enlarge image", target: self, selector: #selector(enlargeSelectedImage)
          ),
          NSAccessibilityCustomAction(
            name: "Shrink image", target: self, selector: #selector(shrinkSelectedImage)
          ),
          NSAccessibilityCustomAction(
            name: "Rotate image clockwise", target: self, selector: #selector(rotateSelectedImageClockwise)
          ),
          NSAccessibilityCustomAction(
            name: "Rotate image counterclockwise", target: self,
            selector: #selector(rotateSelectedImageCounterclockwise)
          ),
        ])
      }
      if selectedChecklistLocation() != nil {
        actions.append(
          NSAccessibilityCustomAction(
            name: "Toggle checklist item",
            target: self,
            selector: #selector(toggleSelectedChecklist)
          )
        )
      }
      return actions
    }

    @objc func enlargeSelectedImage() -> Bool {
      adjustSelectedImage(scale: 1.1, rotation: 0)
    }

    @objc func shrinkSelectedImage() -> Bool {
      adjustSelectedImage(scale: 1 / 1.1, rotation: 0)
    }

    @objc func rotateSelectedImageClockwise() -> Bool {
      adjustSelectedImage(scale: 1, rotation: 15)
    }

    @objc func rotateSelectedImageCounterclockwise() -> Bool {
      adjustSelectedImage(scale: 1, rotation: -15)
    }

    private func adjustSelectedImage(scale: CGFloat, rotation: Double) -> Bool {
      guard let selected = selectedInlineImage(), let layout = imageEditing.currentLayout else {
        return false
      }
      let transform = selected.attachment.displayTransform ?? layout.transform
      return applyInlineImageTransform(
        transform: InlineImageTransform(
          size: NSSize(
            width: transform.size.width * scale,
            height: transform.size.height * scale
          ),
          rotationDegrees: transform.rotationDegrees + rotation
        ),
        range: selected.range
      )
    }

    @objc func toggleSelectedChecklist() -> Bool {
      guard let item = selectedChecklistLocation() else { return false }
      return toggleChecklist(
        markerRange: item.markerRange,
        contentLength: item.contentLength,
        currentlyCompleted: item.completed
      )
    }

    private func selectedChecklistLocation() -> (
      markerRange: NSRange, contentLength: Int, completed: Bool
    )? {
      let ns = string as NSString
      let cursor = min(selectedRange().location, ns.length)
      let range = ns.paragraphRange(for: NSRange(location: cursor, length: 0))
      let paragraph = ns.substring(with: range).trimmingCharacters(in: .newlines)
      guard let parsed = EditorListEngine.parse(paragraph), parsed.style == .checklist else {
        return nil
      }
      return (
        NSRange(location: range.location + (parsed.depth * 4), length: 1),
        parsed.content.utf16.count,
        parsed.isChecklistComplete
      )
    }
  }

  extension EditorNumberStyle {
    fileprivate var markerFormat: NSTextList.MarkerFormat {
      switch self {
      case .decimal: return .decimal
      case .alphabetic: return .lowercaseAlpha
      case .roman: return .lowercaseRoman
      }
    }

    fileprivate init?(markerFormat: NSTextList.MarkerFormat) {
      switch markerFormat {
      case .decimal: self = .decimal
      case .lowercaseAlpha: self = .alphabetic
      case .lowercaseRoman: self = .roman
      default: return nil
      }
    }
  }
#endif
