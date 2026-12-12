import AppKit
import Combine
import FleckCore
import Testing

@testable import FleckApp

@MainActor
private func insertEditor(_ string: String) -> (NSWindow, ListAwareTextView, EditorCommands) {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 480, height: 240),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  let textView = ListAwareTextView(frame: window.contentView?.bounds ?? .zero)
  window.contentView = textView
  textView.isEditable = true
  textView.isSelectable = true
  textView.allowsUndo = true
  textView.string = string
  let commands = EditorCommands()
  commands.configureBodyDefaults(family: ".AppleSystemUIFont", size: 16)
  commands.textView = textView
  return (window, textView, commands)
}

@Test @MainActor func newHeadingAndTitlePresetsApplyAndAreRecognized() throws {
  let expectations: [(EditorTextStyle, CGFloat, NSFontTraitMask)] = [
    (.heading4, 16 * 1.05, .boldFontMask),
    (.heading5, 16, .boldFontMask),
    (.heading6, 16 * 0.9, .boldFontMask),
    (.title, 32, .boldFontMask),
    (.subtitle, 16 * 1.3, []),
  ]
  for (style, size, trait) in expectations {
    let (_, textView, commands) = insertEditor("Preset")
    textView.setSelectedRange(NSRange(location: 0, length: 6))
    #expect(commands.applyTextStyle(style))
    let font = try #require(textView.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    #expect(abs(font.pointSize - size) < 0.01)
    #expect(NSFontManager.shared.traits(of: font).intersection([.boldFontMask, .italicFontMask]) == trait)
    commands.refreshFormattingState()
    #expect(commands.currentTextStyle == style)
  }
}

@Test @MainActor func everyPresetHasADistinctSignature() {
  let signatures = EditorTextStyle.allCases.map { style -> String in
    let metrics = EditorTypography.presetParagraphMetrics(for: style, size: 16)
    let font = EditorTypography.presetFont(for: style, family: ".AppleSystemUIFont", size: 16)
    let traits = NSFontManager.shared.traits(of: font).intersection([.boldFontMask, .italicFontMask])
    return "\(font.pointSize)|\(font.isFixedPitch)|\(traits.rawValue)|\(metrics.spacingBefore)|\(metrics.spacingAfter)"
  }
  #expect(Set(signatures).count == signatures.count)
}

@Test @MainActor func sortLinesKeepsAttributesAndUndoesInOneStep() throws {
  let (_, textView, commands) = insertEditor("pear\napple\nfig\n")
  textView.textStorage?.addAttribute(
    .font, value: NSFont.boldSystemFont(ofSize: 16), range: NSRange(location: 5, length: 5)
  )
  textView.setSelectedRange(NSRange(location: 0, length: 14))
  #expect(commands.sortSelectedLines(descending: false))
  #expect(textView.string == "apple\nfig\npear\n")
  let font = try #require(textView.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
  #expect(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
  textView.undoManager?.undo()
  #expect(textView.string == "pear\napple\nfig\n")
  textView.setSelectedRange(NSRange(location: 0, length: 14))
  #expect(commands.sortSelectedLines(descending: true))
  #expect(textView.string == "pear\nfig\napple\n")
}

@Test @MainActor func dividerAndCodeBlockBecomeTheirOwnParagraphs() {
  let (_, textView, commands) = insertEditor("alpha beta")
  textView.setSelectedRange(NSRange(location: 5, length: 0))
  #expect(commands.insertDivider())
  #expect(textView.string == "alpha\n---\n beta")
  #expect(textView.selectedRange().location == 10)

  let (_, endView, endCommands) = insertEditor("alpha")
  endView.setSelectedRange(NSRange(location: 5, length: 0))
  #expect(endCommands.insertCodeBlock())
  #expect(endView.string == "alpha\n\n")
  #expect(endView.selectedRange().location == 6)
  let font = endView.textStorage?.attribute(.font, at: 6, effectiveRange: nil) as? NSFont
  #expect(font?.isFixedPitch == true)
}

@Test @MainActor func emptyCodeBlockBeforeANewlineTypesInTheCodeFace() {
  let (_, textView, commands) = insertEditor("alpha\nbeta")
  textView.setSelectedRange(NSRange(location: 5, length: 0))
  #expect(commands.insertCodeBlock())
  #expect(textView.string == "alpha\n\nbeta")
  #expect(textView.selectedRange().location == 6)
  #expect((textView.typingAttributes[.font] as? NSFont)?.isFixedPitch == true)
}

@Test @MainActor func tagPrefixesTheSelection() {
  let (_, textView, commands) = insertEditor("plan work today")
  textView.setSelectedRange(NSRange(location: 5, length: 4))
  #expect(commands.insertTag())
  #expect(textView.string == "plan #work today")
}

@Test @MainActor func codeBlockOnAnEmptyLineRestylesThatLine() throws {
  let (_, textView, commands) = insertEditor("alpha\n\nbeta")
  textView.setSelectedRange(NSRange(location: 6, length: 0))
  #expect(commands.insertCodeBlock())
  #expect(textView.string == "alpha\n\nbeta")
  #expect(textView.selectedRange().location == 6)
  let font = try #require(textView.textStorage?.attribute(.font, at: 6, effectiveRange: nil) as? NSFont)
  #expect(font.isFixedPitch)
  #expect((textView.typingAttributes[.font] as? NSFont)?.isFixedPitch == true)
}

@Test @MainActor func codeBlockOnAnEmptyCRLFLineStylesBothBreakUnitsAndUndoes() throws {
  let (_, textView, commands) = insertEditor("a\r\n\r\nb")
  textView.setSelectedRange(NSRange(location: 3, length: 0))
  #expect(commands.insertCodeBlock())
  #expect(textView.string == "a\r\n\r\nb")
  for index in [3, 4] {
    let font = try #require(textView.textStorage?.attribute(.font, at: index, effectiveRange: nil) as? NSFont)
    #expect(font.isFixedPitch)
  }
  textView.undoManager?.undo()
  for index in [3, 4] {
    let font = try #require(textView.textStorage?.attribute(.font, at: index, effectiveRange: nil) as? NSFont)
    #expect(!font.isFixedPitch)
  }
}

@Test @MainActor func codeBlockOnAnEmptyLineSeparatorLineLeavesItsNeighboursAlone() throws {
  let (_, textView, commands) = insertEditor("a\u{2028}\u{2028}b")
  textView.setSelectedRange(NSRange(location: 2, length: 0))
  #expect(commands.insertCodeBlock())
  #expect(textView.string == "a\u{2028}\u{2028}b")
  let styled = try #require(textView.textStorage?.attribute(.font, at: 2, effectiveRange: nil) as? NSFont)
  #expect(styled.isFixedPitch)
  for index in [0, 1, 3] {
    let font = try #require(textView.textStorage?.attribute(.font, at: index, effectiveRange: nil) as? NSFont)
    #expect(!font.isFixedPitch)
  }
}

@Test @MainActor func unchangedFormattingStateDoesNotNotifyObservers() {
  let (_, textView, commands) = insertEditor("alpha beta gamma\nsecond line")
  textView.setSelectedRange(NSRange(location: 2, length: 0))
  commands.refreshFormattingState()
  var notifications = 0
  let subscription = commands.objectWillChange.sink { notifications += 1 }
  defer { subscription.cancel() }
  for location in [3, 8, 14, 20] {
    textView.setSelectedRange(NSRange(location: location, length: 0))
    commands.refreshFormattingState()
  }
  #expect(notifications == 0)

  textView.setSelectedRange(NSRange(location: 0, length: 5))
  commands.refreshFormattingState()
  #expect(commands.hasSelection)
  #expect(notifications > 0)
  notifications = 0
  commands.refreshFormattingState()
  #expect(notifications == 0)

  commands.toggleBold()
  #expect(commands.isBold)
  #expect(notifications > 0)
  notifications = 0
  textView.setSelectedRange(NSRange(location: 2, length: 0))
  commands.refreshFormattingState()
  #expect(!commands.hasSelection)
  #expect(notifications > 0)

  textView.setSelectedRange(NSRange(location: 0, length: 10))
  commands.refreshFormattingState()
  #expect(commands.isBoldMixed)
  notifications = 0
  commands.refreshFormattingState()
  #expect(notifications == 0)
}

@Test @MainActor func insertionSheetTargetInsertsIntoTheNoteItWasOpenedFor() throws {
  let (_, textView, commands) = insertEditor("alpha")
  let note = Note(title: "A", body: "alpha", revision: 3)
  textView.setSelectedRange(NSRange(location: 5, length: 0))
  let target = try #require(commands.insertionTarget(note: note))
  #expect(target.isCurrent(note: note, commands: commands))
  let url = URL(fileURLWithPath: "/tmp/report.pdf")
  #expect(commands.insertFileLink(url))
  #expect(textView.string.hasPrefix("alpha") && textView.string.contains("report.pdf"))
}

@Test @MainActor func insertionSheetTargetRefusesAnotherNoteARevisedNoteOrAMovedSelection() throws {
  let (_, textView, commands) = insertEditor("alpha")
  let note = Note(title: "A", body: "alpha", revision: 3)
  textView.setSelectedRange(NSRange(location: 5, length: 0))
  let target = try #require(commands.insertionTarget(note: note))

  let other = Note(title: "B", body: "beta", revision: 3)
  #expect(!target.isCurrent(note: other, commands: commands))
  #expect(!target.isCurrent(note: nil, commands: commands))
  var revised = note
  revised.revision = 4
  #expect(!target.isCurrent(note: revised, commands: commands))
  textView.setSelectedRange(NSRange(location: 2, length: 0))
  #expect(!target.isCurrent(note: note, commands: commands))
  textView.setSelectedRange(NSRange(location: 5, length: 0))
  #expect(target.isCurrent(note: note, commands: commands))
  #expect(textView.string == "alpha")
}

@Test @MainActor func insertionSheetTargetRefusesAnEditorReboundToAnotherNote() throws {
  let (_, textView, commands) = insertEditor("alpha")
  let note = Note(title: "A", body: "alpha", revision: 1)
  textView.setSelectedRange(NSRange(location: 5, length: 0))
  let target = try #require(commands.insertionTarget(note: note))
  let (_, otherView, _) = insertEditor("beta")
  commands.textView = otherView
  #expect(!target.isCurrent(note: note, commands: commands))
  commands.textView = textView
  #expect(!target.isCurrent(note: note, commands: commands))
  #expect(otherView.string == "beta")
  #expect(textView.string == "alpha")
}

@Test @MainActor func tagAddsASpaceAfterAnEmoji() {
  let (_, textView, commands) = insertEditor("ok 😀")
  textView.setSelectedRange(NSRange(location: ("ok 😀" as NSString).length, length: 0))
  #expect(commands.insertTag())
  #expect(textView.string == "ok 😀 #")
}

@Test @MainActor func calloutWrapsTheSelectionInAQuoteParagraph() throws {
  let (_, textView, commands) = insertEditor("Remember this")
  textView.setSelectedRange(NSRange(location: 0, length: 13))
  #expect(commands.insertCallout(.warning))
  #expect(textView.string == "Warning: Remember this\n")
  let label = try #require(textView.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
  #expect(NSFontManager.shared.traits(of: label).contains(.boldFontMask))
  let body = try #require(textView.textStorage?.attribute(.font, at: 10, effectiveRange: nil) as? NSFont)
  #expect(NSFontManager.shared.traits(of: body).contains(.italicFontMask))
}

@Test @MainActor func footnoteUsesTheNextFreeNumberAndUndoesTogether() {
  let (_, textView, commands) = insertEditor("Claim[^1] and more\n\n[^1]: Source")
  textView.setSelectedRange(NSRange(location: 18, length: 0))
  #expect(commands.insertFootnote())
  #expect(textView.string == "Claim[^1] and more[^2]\n\n[^1]: Source\n[^2]: ")
  #expect(textView.selectedRange().location == (textView.string as NSString).length)
  textView.undoManager?.undo()
  #expect(textView.string == "Claim[^1] and more\n\n[^1]: Source")
}

@Test @MainActor func inlineCodeTogglesBackToTheBodyFace() throws {
  let (_, textView, commands) = insertEditor("call run() now")
  let range = NSRange(location: 5, length: 5)
  textView.setSelectedRange(range)
  #expect(commands.toggleInlineCode())
  let code = try #require(textView.textStorage?.attribute(.font, at: 5, effectiveRange: nil) as? NSFont)
  #expect(code.isFixedPitch)
  textView.setSelectedRange(range)
  #expect(commands.toggleInlineCode())
  let body = try #require(textView.textStorage?.attribute(.font, at: 5, effectiveRange: nil) as? NSFont)
  #expect(!body.isFixedPitch)
}

@Test @MainActor func characterSpacingSetsAndClearsKern() {
  let (_, textView, commands) = insertEditor("Spacing")
  textView.setSelectedRange(NSRange(location: 0, length: 7))
  #expect(commands.applyCharacterSpacing(.loose))
  #expect(commands.currentCharacterSpacing == .loose)
  #expect(commands.applyCharacterSpacing(.normal))
  #expect(textView.textStorage?.attribute(.kern, at: 0, effectiveRange: nil) == nil)
}

@Test @MainActor func characterSpacingPublishesWhenOnlyKernChanges() {
  let (_, textView, commands) = insertEditor("alpha beta")
  textView.textStorage?.addAttribute(.kern, value: EditorCharacterSpacing.loose.kern, range: NSRange(location: 6, length: 4))
  textView.setSelectedRange(NSRange(location: 1, length: 0))
  commands.refreshFormattingState()
  #expect(commands.currentCharacterSpacing == .normal)
  var notifications = 0
  let subscription = commands.objectWillChange.sink { notifications += 1 }
  defer { subscription.cancel() }

  textView.setSelectedRange(NSRange(location: 8, length: 0))
  commands.refreshFormattingState()
  #expect(!commands.hasSelection)
  #expect(commands.currentCharacterSpacing == .loose)
  #expect(notifications > 0)

  notifications = 0
  textView.typingAttributes[.kern] = EditorCharacterSpacing.tighter.kern
  commands.refreshFormattingState()
  #expect(commands.currentCharacterSpacing == .tighter)
  #expect(notifications > 0)

  notifications = 0
  commands.refreshFormattingState()
  #expect(notifications == 0)

  textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))
  textView.typingAttributes[.kern] = EditorCharacterSpacing.loose.kern
  commands.refreshFormattingState()
  #expect(commands.currentCharacterSpacing == .loose)
  #expect(commands.insertCodeBlock())
  #expect(commands.currentCharacterSpacing == .normal)
}

@Test @MainActor func wordCountCoversSelectionOrNote() {
  let (_, textView, commands) = insertEditor("One two three.\n\nFour five")
  let note = commands.wordCount()
  #expect(!note.isSelection)
  #expect(note.words == 5)
  #expect(note.paragraphs == 2)
  #expect(note.characters == 25)
  #expect(note.charactersExcludingSpaces == 20)
  textView.setSelectedRange(NSRange(location: 0, length: 7))
  let selection = commands.wordCount()
  #expect(selection.isSelection)
  #expect(selection.words == 2)
}

@Test @MainActor func outlineListsTitleAndHeadingsInOrder() {
  let (_, textView, commands) = insertEditor("Plan\nGoals\nbody text\nDetails\n")
  textView.setSelectedRange(NSRange(location: 0, length: 0))
  #expect(commands.applyTextStyle(.title))
  textView.setSelectedRange(NSRange(location: 5, length: 0))
  #expect(commands.applyTextStyle(.heading1))
  textView.setSelectedRange(NSRange(location: 21, length: 0))
  #expect(commands.applyTextStyle(.heading5))
  let outline = commands.documentOutline()
  #expect(outline.map(\.title) == ["Plan", "Goals", "Details"])
  #expect(outline.map(\.level) == [0, 1, 5])
}

@Test @MainActor func footnoteNumberingSkipsPastTheHighestMarker() {
  #expect(EditorCommands.nextFootnoteNumber(in: "no notes") == 1)
  #expect(EditorCommands.nextFootnoteNumber(in: "a[^3] b[^1]") == 4)
}

@Test @MainActor func imageInsertRunsThroughTheManagedPastePipeline() async throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("FleckInsertImage-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let bitmap = try #require(NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
  ))
  let url = root.appendingPathComponent("pixel.png")
  try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)

  let (_, textView, commands) = insertEditor("before ")
  textView.isRichText = true
  textView.inlineImageStore = InlineNoteImageStore(
    rootURL: root.appendingPathComponent("managed", isDirectory: true)
  )
  textView.setSelectedRange(NSRange(location: 7, length: 0))
  #expect(commands.canInsertImages)
  #expect(commands.insertImageFiles([url]))
  let storage = try #require(textView.textStorage)
  var imageError: String?
  textView.onInlineImageError = { imageError = $0 }
  await textView.imagePasteTask?.value
  #expect(imageError == nil)
  #expect(EditorCommands.containsAttachment(in: NSRange(location: 0, length: storage.length), storage: storage))
  #expect(InlineNoteImageStore.referenceRanges(in: InlineNoteImageProjection.expanded(storage).string).count == 1)
}
