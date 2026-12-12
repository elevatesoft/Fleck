import AppKit
import SwiftUI
import Testing

@testable import FleckApp

private struct ScrollMemoryNote: Equatable {
  let id: UUID
  var text: String
}

private struct ScrollMemoryHarness: View {
  let note: ScrollMemoryNote
  let commands: EditorCommands
  var inlineImageStore: InlineNoteImageStore? = nil

  var body: some View {
    NativeRichTextEditor(
      text: note.text,
      richTextRTF: nil,
      noteID: note.id,
      onChange: { _, _ in },
      fontFamily: "Helvetica",
      fontSize: 16,
      reduceMotion: true,
      automaticLists: false,
      commands: commands,
      inlineImageStore: inlineImageStore
    )
    .id(note.id)
  }
}

private func longScrollMemoryBody() -> String {
  (1...120)
    .map { "Paragraph \($0) makes the note taller than the editor viewport." }
    .joined(separator: "\n")
}

@MainActor
private func hostedEditorScrollView(in view: NSView) -> NativeEditorScrollView? {
  if let scrollView = view as? NativeEditorScrollView { return scrollView }
  for subview in view.subviews {
    if let scrollView = hostedEditorScrollView(in: subview) { return scrollView }
  }
  return nil
}

@MainActor
private func settleScrollMemoryHost(_ view: NSView) async {
  for _ in 0..<8 {
    view.layoutSubtreeIfNeeded()
    await Task.yield()
  }
}

@MainActor
private func makeScrollMemoryWindow(host: NSView) -> NSWindow {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  window.contentView = host
  return window
}

@MainActor
private func scrollEditor(_ scrollView: NSScrollView, to offset: CGFloat) {
  scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
  scrollView.reflectScrolledClipView(scrollView.contentView)
}

@Test @MainActor func scrollMemoryKeepsOneOffsetPerNote() {
  let memory = EditorScrollMemory()
  let first = UUID()
  let second = UUID()

  #expect(memory.offset(forNote: first) == nil)
  memory.remember(184, forNote: first)
  memory.remember(-40, forNote: second)
  memory.remember(72, forNote: nil)

  #expect(memory.offset(forNote: first) == 184)
  #expect(memory.offset(forNote: second) == 0)
  #expect(memory.offset(forNote: nil) == 72)
}

@Test @MainActor func scrolledLongNoteHoldsItsOffsetAcrossAnExternalTextChange() async throws {
  let commands = EditorCommands()
  let noteID = UUID()
  let body = longScrollMemoryBody()
  let host = NSHostingView(
    rootView: ScrollMemoryHarness(
      note: ScrollMemoryNote(id: noteID, text: body),
      commands: commands
    )
  )
  let window = makeScrollMemoryWindow(host: host)
  defer { window.orderOut(nil) }
  await settleScrollMemoryHost(host)

  let scrollView = try #require(hostedEditorScrollView(in: host))
  let documentHeight = try #require(scrollView.documentView?.bounds.height)
  #expect(documentHeight > scrollView.contentView.bounds.height * 3)

  scrollEditor(scrollView, to: 900)
  await settleScrollMemoryHost(host)
  let offsetBeforeReload = scrollView.contentView.bounds.origin.y
  #expect(abs(offsetBeforeReload - 900) < 1)

  host.rootView = ScrollMemoryHarness(
    note: ScrollMemoryNote(id: noteID, text: body + "\nAppended by the model."),
    commands: commands
  )
  await settleScrollMemoryHost(host)

  let offsetAfterReload = try #require(hostedEditorScrollView(in: host)).contentView.bounds.origin.y
  #expect(abs(offsetAfterReload - offsetBeforeReload) <= 16 * 1.6)
}

@Test @MainActor func switchingNotesAndBackRestoresTheNoteOffset() async throws {
  let commands = EditorCommands()
  let firstID = UUID()
  let secondID = UUID()
  let firstBody = longScrollMemoryBody()
  let secondBody = "Second note with one short paragraph."

  let host = NSHostingView(
    rootView: ScrollMemoryHarness(
      note: ScrollMemoryNote(id: firstID, text: firstBody),
      commands: commands
    )
  )
  let window = makeScrollMemoryWindow(host: host)
  defer { window.orderOut(nil) }
  await settleScrollMemoryHost(host)

  let firstScrollView = try #require(hostedEditorScrollView(in: host))
  scrollEditor(firstScrollView, to: 1200)
  await settleScrollMemoryHost(host)
  let rememberedOffset = firstScrollView.contentView.bounds.origin.y
  #expect(rememberedOffset > 100)

  host.rootView = ScrollMemoryHarness(
    note: ScrollMemoryNote(id: secondID, text: secondBody),
    commands: commands
  )
  await settleScrollMemoryHost(host)

  let secondScrollView = try #require(hostedEditorScrollView(in: host))
  #expect(secondScrollView !== firstScrollView)
  #expect(secondScrollView.contentView.bounds.origin.y < 1)

  host.rootView = ScrollMemoryHarness(
    note: ScrollMemoryNote(id: firstID, text: firstBody),
    commands: commands
  )
  await settleScrollMemoryHost(host)

  let restoredScrollView = try #require(hostedEditorScrollView(in: host))
  #expect(restoredScrollView !== secondScrollView)
  #expect(abs(restoredScrollView.contentView.bounds.origin.y - rememberedOffset) <= 16 * 1.6)
}

@Test @MainActor func returningToNoteRestoresOffsetOnFirstUsableLayout() async throws {
  let commands = EditorCommands()
  let first = ScrollMemoryNote(id: UUID(), text: longScrollMemoryBody())
  let second = ScrollMemoryNote(id: UUID(), text: "A short note.")
  func editor(_ note: ScrollMemoryNote, width: CGFloat? = nil) -> some View {
    ScrollMemoryHarness(note: note, commands: commands).frame(width: width)
  }
  let host = NSHostingView(rootView: editor(first))
  let window = makeScrollMemoryWindow(host: host)
  defer { window.orderOut(nil) }
  await settleScrollMemoryHost(host)

  let originalScrollView = try #require(hostedEditorScrollView(in: host))
  let editorSize = originalScrollView.frame.size
  scrollEditor(originalScrollView, to: 1200)
  let rememberedOffset = originalScrollView.contentView.bounds.origin.y
  try #require(rememberedOffset == 1200)

  host.rootView = editor(second)
  await settleScrollMemoryHost(host)
  let secondScrollView = try #require(hostedEditorScrollView(in: host))
  try #require(secondScrollView !== originalScrollView)
  #expect(secondScrollView.contentView.bounds.origin.y == 0)
  #expect(commands.scrollMemory.offset(forNote: first.id) == rememberedOffset)

  host.rootView = editor(first, width: 24)
  await settleScrollMemoryHost(host)
  let restoredScrollView = try #require(hostedEditorScrollView(in: host))
  try #require(restoredScrollView !== secondScrollView)
  try #require(restoredScrollView.contentView.bounds.width <= 24)
  #expect(commands.scrollMemory.offset(forNote: first.id) == rememberedOffset)

  restoredScrollView.setFrameSize(editorSize)
  restoredScrollView.relayoutDocument()
  try #require(restoredScrollView.contentView.bounds.width > 24)
  #expect(restoredScrollView.contentView.bounds.origin.y == rememberedOffset)
  host.rootView = editor(first)
  await settleScrollMemoryHost(host)
  try #require(hostedEditorScrollView(in: host) === restoredScrollView)
  #expect(restoredScrollView.contentView.bounds.origin.y == rememberedOffset)
}

@Test @MainActor func provisionalEditorRelayoutWaitsForUsableViewport() throws {
  let textView = ListAwareTextView(frame: .zero)
  textView.textContainerInset = NSSize(width: 12, height: 8)
  textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
  textView.font = NSFont.systemFont(ofSize: 16)
  textView.string = longScrollMemoryBody()
  let titleField = NSTextField(frame: .zero)
  let document = NativeEditorDocumentView(titleField: titleField, textView: textView)
  let scrollView = NativeEditorScrollView(frame: .zero)
  let noteID = UUID()
  let memory = EditorScrollMemory()
  memory.remember(1200, forNote: noteID)
  scrollView.noteID = noteID
  scrollView.scrollMemory = memory
  scrollView.scheduleScrollRestore(1200, revealingCaretIfNeeded: false)
  scrollView.documentView = document
  try #require(scrollView.contentView.bounds.size == .zero)

  titleField.frame = .zero
  scrollView.needsLayout = false
  scrollView.relayoutDocument()
  #expect(scrollView.needsLayout)
  #expect(titleField.frame == .zero)
  #expect(scrollView.contentView.bounds.origin == .zero)
  #expect(memory.offset(forNote: noteID) == 1200)

  scrollView.setFrameSize(NSSize(width: 420, height: 320))
  scrollView.layoutSubtreeIfNeeded()
  try #require(scrollView.contentView.bounds.width > 24)
  try #require(scrollView.contentView.bounds.height > 0)
  #expect(titleField.frame.width > 0)
  #expect(document.bounds.height > 1200 + scrollView.contentView.bounds.height)
  #expect(scrollView.contentView.bounds.origin.y == 1200)
  #expect(memory.offset(forNote: noteID) == 1200)
}

@Test @MainActor func shorterNoteClampsTheRememberedOffsetToItsContent() async throws {
  let commands = EditorCommands()
  let noteID = UUID()
  let host = NSHostingView(
    rootView: ScrollMemoryHarness(
      note: ScrollMemoryNote(id: noteID, text: longScrollMemoryBody()),
      commands: commands
    )
  )
  let window = makeScrollMemoryWindow(host: host)
  defer { window.orderOut(nil) }
  await settleScrollMemoryHost(host)

  let scrollView = try #require(hostedEditorScrollView(in: host))
  scrollEditor(scrollView, to: 1400)
  await settleScrollMemoryHost(host)
  #expect(abs(scrollView.contentView.bounds.origin.y - 1400) < 1)

  host.rootView = ScrollMemoryHarness(
    note: ScrollMemoryNote(id: noteID, text: "Short."),
    commands: commands
  )
  await settleScrollMemoryHost(host)

  let documentHeight = try #require(scrollView.documentView?.bounds.height)
  let visibleHeight = scrollView.contentView.bounds.height
  let offsetAfterReload = scrollView.contentView.bounds.origin.y
  #expect(offsetAfterReload >= 0)
  #expect(offsetAfterReload <= max(0, documentHeight - visibleHeight) + 0.5)
  #expect(offsetAfterReload < 1)
}

@Test @MainActor func reloadKeepsTheCaretVisibleWhenItWasOnScreen() async throws {
  let commands = EditorCommands()
  let noteID = UUID()
  let body = longScrollMemoryBody()
  let host = NSHostingView(
    rootView: ScrollMemoryHarness(
      note: ScrollMemoryNote(id: noteID, text: body),
      commands: commands
    )
  )
  let window = makeScrollMemoryWindow(host: host)
  defer { window.orderOut(nil) }
  await settleScrollMemoryHost(host)

  let scrollView = try #require(hostedEditorScrollView(in: host))
  let textView = try #require(scrollView.documentView.flatMap { $0 as? NativeEditorDocumentView })
    .textView
  scrollEditor(scrollView, to: 900)
  await settleScrollMemoryHost(host)

  let caretOffset = textView.layoutManager.flatMap { layoutManager -> Int? in
    guard let textContainer = textView.textContainer else { return nil }
    let point = NSPoint(x: 0, y: scrollView.contentView.bounds.origin.y + 40)
    let containerPoint = NSPoint(
      x: point.x - textView.textContainerOrigin.x,
      y: point.y - textView.textContainerOrigin.y
    )
    return layoutManager.characterIndex(
      for: containerPoint,
      in: textContainer,
      fractionOfDistanceBetweenInsertionPoints: nil
    )
  }
  let caretLocation = try #require(caretOffset)
  textView.setSelectedRange(NSRange(location: caretLocation, length: 0))
  await settleScrollMemoryHost(host)
  #expect(scrollView.isCaretVisible(in: textView))
  let offsetBeforeReload = scrollView.contentView.bounds.origin.y

  let insertedAbove = (1...40)
    .map { "Inserted \($0)" }
    .joined(separator: "\n")
  host.rootView = ScrollMemoryHarness(
    note: ScrollMemoryNote(id: noteID, text: insertedAbove + "\n" + body),
    commands: commands
  )
  await settleScrollMemoryHost(host)

  let offsetAfterReload = scrollView.contentView.bounds.origin.y
  #expect(abs(offsetAfterReload - offsetBeforeReload) > 1)
  #expect(scrollView.isCaretVisible(in: textView))
}

@Test @MainActor func caretVisibilityTracksTheTerminalEmptyLine() async throws {
  let commands = EditorCommands()
  let body = longScrollMemoryBody() + "\n"
  let host = NSHostingView(
    rootView: ScrollMemoryHarness(
      note: ScrollMemoryNote(id: UUID(), text: body),
      commands: commands
    )
  )
  let window = makeScrollMemoryWindow(host: host)
  defer { window.orderOut(nil) }
  await settleScrollMemoryHost(host)

  let scrollView = try #require(hostedEditorScrollView(in: host))
  let textView = try #require(scrollView.documentView as? NativeEditorDocumentView).textView
  textView.setSelectedRange(NSRange(location: (body as NSString).length, length: 0))
  scrollEditor(scrollView, to: 0)
  await settleScrollMemoryHost(host)
  #expect(!scrollView.isCaretVisible(in: textView))

  textView.scrollRangeToVisible(textView.selectedRange())
  await settleScrollMemoryHost(host)
  #expect(scrollView.isCaretVisible(in: textView))
}

@Test @MainActor func typingNearViewportEdgesRevealsOnlyTheNewCaret() async throws {
  let commands = EditorCommands()
  let prefix = String(repeating: "Earlier line\n", count: 30)
  let line = String(repeating: "Wrapping words ", count: 22)
  let body = prefix + line + "\n" + longScrollMemoryBody()
  let host = NSHostingView(
    rootView: ScrollMemoryHarness(
      note: ScrollMemoryNote(id: UUID(), text: body), commands: commands
    )
  )
  let window = makeScrollMemoryWindow(host: host)
  defer { window.orderOut(nil) }
  await settleScrollMemoryHost(host)
  let scrollView = try #require(hostedEditorScrollView(in: host))
  let textView = try #require(scrollView.documentView as? NativeEditorDocumentView).textView
  let clip = scrollView.contentView
  try #require(window.makeFirstResponder(textView))
  textView.setSelectedRange(NSRange(location: prefix.utf16.count + line.utf16.count - 3, length: 0))

  func caretRect() throws -> NSRect {
    try #require(scrollView.caretRect(at: textView.selectedRange().location, in: textView))
  }

  textView.scrollRangeToVisible(textView.selectedRange())
  let lineBottom = try caretRect().maxY
  scrollEditor(scrollView, to: lineBottom - clip.bounds.height - 4)
  let before = clip.bounds
  let beforeCaret = try caretRect()
  #expect(abs(beforeCaret.maxY - before.maxY) <= beforeCaret.height)
  textView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
  await settleScrollMemoryHost(host)
  let afterTyping = clip.bounds
  let typedCaret = try caretRect()
  #expect(scrollView.isCaretVisible(in: textView))
  #expect(abs(afterTyping.minY - max(before.minY, typedCaret.maxY - before.height)) <= 1)
  #expect(afterTyping.minX == before.minX)

  textView.insertNewline(nil)
  await settleScrollMemoryHost(host)
  let afterNewline = clip.bounds
  let newlineCaret = try caretRect()
  #expect(scrollView.isCaretVisible(in: textView))
  #expect(abs(afterNewline.minY - max(afterTyping.minY, newlineCaret.maxY - afterTyping.height)) <= 1)
  #expect(afterNewline.minX == afterTyping.minX)

  scrollEditor(scrollView, to: 40)
  await settleScrollMemoryHost(host)
  #expect(abs(clip.bounds.minY - 40) <= 1)
  #expect(!scrollView.isCaretVisible(in: textView))
  textView.scrollRangeToVisible(textView.selectedRange())
  #expect(scrollView.isCaretVisible(in: textView))
}

@Test @MainActor func pastedImageNearViewportBottomKeepsFollowingCaretReachable() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString, isDirectory: true
  )
  let store = InlineNoteImageStore(rootURL: root)
  defer { try? FileManager.default.removeItem(at: root) }
  let bitmap = try #require(NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 140, bitsPerSample: 8,
    samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0
  ))
  let pixelData = try #require(bitmap.bitmapData)
  pixelData.initialize(repeating: 0x70, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
  let png = try #require(bitmap.representation(using: .png, properties: [:]))
  let pasteboard = NSPasteboard.withUniqueName()
  defer { pasteboard.releaseGlobally() }
  try #require(pasteboard.setData(png, forType: .png))

  let prefix = String(repeating: "Earlier line\n", count: 35) + "before "
  let body = prefix + "after"
  let host = NSHostingView(rootView: ScrollMemoryHarness(
    note: ScrollMemoryNote(id: UUID(), text: body),
    commands: EditorCommands(), inlineImageStore: store
  ))
  let window = makeScrollMemoryWindow(host: host)
  defer { window.orderOut(nil) }
  await settleScrollMemoryHost(host)
  let scrollView = try #require(hostedEditorScrollView(in: host))
  let textView = try #require(scrollView.documentView as? NativeEditorDocumentView).textView
  try #require(window.makeFirstResponder(textView))
  let clip = scrollView.contentView
  let documentHeight = try #require(scrollView.documentView?.bounds.height)
  scrollEditor(scrollView, to: documentHeight - clip.bounds.height)
  let before = clip.bounds

  textView.setSelectedRange(NSRange(location: prefix.utf16.count, length: 0))
  try #require(textView.readSelection(from: pasteboard))
  await settleScrollMemoryHost(host)
  #expect(textView.string == prefix + "\u{fffc}after")
  #expect(textView.selectedRange() == NSRange(location: prefix.utf16.count + 1, length: 0))
  #expect(scrollView.isCaretVisible(in: textView))
  let caret = try #require(scrollView.caretRect(at: textView.selectedRange().location, in: textView))
  #expect(abs(clip.bounds.minY - max(before.minY, caret.maxY - before.height)) <= 1)
  #expect(clip.bounds.minX == before.minX)
}
