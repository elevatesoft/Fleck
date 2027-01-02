import AppKit
import FleckCore
import SwiftUI
import Testing

@testable import FleckApp

@MainActor
private func incrementalEditor(
  _ body: String,
  richTextRTF: Data? = nil,
  commands: EditorCommands,
  liveNoteIDs: Set<UUID> = [],
  onChange: @escaping (String, Data?) -> Void
) -> NativeRichTextEditor {
  NativeRichTextEditor(
    text: body,
    richTextRTF: richTextRTF,
    onChange: onChange,
    fontFamily: "Helvetica",
    fontSize: 17,
    reduceMotion: true,
    automaticLists: false,
    commands: commands,
    liveNoteIDs: liveNoteIDs
  )
}

@MainActor
private final class NativeTextChangeCounter: NSObject {
  private(set) var count = 0

  @objc func didChangeText(_ notification: Notification) {
    count += 1
  }
}

@Test(arguments: [true, false], [true, false]) @MainActor
func groupedNativeTypingHistoryPublishesOnceAndRestoresInk(
  directUndo: Bool, nestedGroup: Bool
) throws {
  let id = UUID()
  let link = NoteLinkFormatter.markdown(label: "Línk", targetNoteID: id)
  let body = "Before\n\n\(link)\n\nAfter"
  let commands = EditorCommands()
  var changes: [(String, Data?)] = []
  let editor = incrementalEditor(body, commands: commands, liveNoteIDs: [id]) {
    changes.append(($0, $1))
  }
  let view = ListAwareTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 200))
  let coordinator = editor.makeCoordinator()
  let window = NSWindow(
    contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  defer { closeEditorTestWindow(window) }
  let storage = try #require(view.textStorage)
  storage.setAttributedString(NSAttributedString(string: body, attributes: view.typingAttributes))
  view.delegate = coordinator
  view.allowsUndo = true
  commands.textView = view
  window.contentView = view
  try #require(window.makeFirstResponder(view))
  let undo = try #require(view.undoManager)
  undo.groupsByEvent = false
  undo.removeAllActions()
  let initialSelection = NSRange(location: 0, length: 0)
  view.setSelectedRange(initialSelection)
  let initialRTF = try NoteRichTextCodec.encode(storage)
  let nativeChanges = NativeTextChangeCounter()
  NotificationCenter.default.addObserver(
    nativeChanges, selector: #selector(NativeTextChangeCounter.didChangeText(_:)),
    name: NSText.didChangeNotification, object: view
  )
  defer { NotificationCenter.default.removeObserver(nativeChanges) }

  undo.beginUndoGrouping()
  view.insertText("A", replacementRange: view.selectedRange())
  view.breakUndoCoalescing()
  if nestedGroup { undo.beginUndoGrouping() }
  view.setSelectedRange(NSRange(location: storage.length, length: 0))
  view.insertText("Z", replacementRange: view.selectedRange())
  if nestedGroup { undo.endUndoGrouping() }
  undo.endUndoGrouping()
  view.breakUndoCoalescing()
  let finalSelection = view.selectedRange()
  let finalBody = "A" + body + "Z"
  try #require(view.string == finalBody)
  let finalRTF = try #require(changes.last?.1)

  changes.removeAll()
  let beforeUndo = nativeChanges.count
  if directUndo {
    if nestedGroup { undo.undoNestedGroup() } else { undo.undo() }
  } else {
    commands.undo()
  }
  #expect(view.string == body)
  #expect(view.selectedRange() == initialSelection)
  #expect(nativeChanges.count - beforeUndo > 1)
  #expect(changes.map { $0.0 } == [body])
  #expect(changes.last?.1 == initialRTF)
  #expect(!undo.canUndo && undo.canRedo)
  let layout = try #require(view.layoutManager)
  let originalLink = try #require(NoteLinkParser.links(in: body).first)
  #expect(layout.temporaryAttribute(
    .underlineStyle, atCharacterIndex: originalLink.labelRange.location, effectiveRange: nil
  ) as? Int == NSUnderlineStyle.single.rawValue)

  changes.removeAll()
  let beforeRedo = nativeChanges.count
  if directUndo { commands.redo() } else { undo.redo() }
  #expect(view.string == finalBody)
  #expect(view.selectedRange() == finalSelection)
  #expect(nativeChanges.count - beforeRedo > 1)
  #expect(changes.map { $0.0 } == [finalBody])
  #expect(changes.last?.1 == finalRTF)
  #expect(undo.canUndo && !undo.canRedo)
  let finalLink = try #require(NoteLinkParser.links(in: finalBody).first)
  #expect(layout.temporaryAttribute(
    .underlineStyle, atCharacterIndex: finalLink.labelRange.location, effectiveRange: nil
  ) as? Int == NSUnderlineStyle.single.rawValue)
}

@Test(arguments: ["\n", "\n\n"]) @MainActor
func groupedHistoryPreservesProjectedImageAndReconcilesChartedTable(_ chartGap: String) async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString, isDirectory: true
  )
  defer { try? FileManager.default.removeItem(at: root) }
  let store = InlineNoteImageStore(rootURL: root)
  let bitmap = try #require(NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8,
    samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0
  ))
  try #require(bitmap.bitmapData)
    .initialize(repeating: 0x70, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
  let png = try #require(bitmap.representation(using: .png, properties: [:]))
  let reference = try store.importImage(data: png).reference
  let table = "| Week | Total |\n| --- | ---: |\n| North | 40 |"
  let chart = NoteTableChartSpec(
    kind: .bar, title: "Total", categoryHeader: "Week", valueHeader: "Total")
  let marker = try #require(chart.markdownMarker())
  let body = "Opening\n\n\(reference)\n\n\(table)\(chartGap)\(marker)\n\nEnd"
  var note = Note(title: "Grouped fixture", body: body)
  var changes: [(String, Data?)] = []
  let commands = EditorCommands()
  let host = NSHostingView(rootView: NativeRichTextEditor(
    text: body, richTextRTF: nil, noteID: note.id, title: note.title,
    onChange: { body, data in
      note.body = body
      changes.append((body, data))
    }, fontFamily: "Helvetica", fontSize: 14, reduceMotion: true,
    automaticLists: false, commands: commands, inlineImageStore: store, noteDataContext: { note }
  ))
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 550, height: 400),
    styleMask: [.titled], backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  window.contentView = host
  defer { closeEditorTestWindow(window) }
  window.orderFront(nil)
  for _ in 0..<40 {
    host.layoutSubtreeIfNeeded()
    if let view = commands.textView as? ListAwareTextView, !view.inlineChartHeights.isEmpty { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  let view = try #require(commands.textView as? ListAwareTextView)
  try #require(window.makeFirstResponder(view))
  let storage = try #require(view.textStorage)
  let imageIndex = (view.string as NSString).range(of: "\u{fffc}").location
  try #require(imageIndex != NSNotFound)
  let originalMarker = (view.string as NSString).range(of: marker).location
  try #require(Set(view.inlineChartHeights.keys) == [originalMarker])
  let lastCell = (view.string as NSString).range(of: "40")
  try #require(lastCell.location != NSNotFound)
  let lastRowCaret = NSRange(location: lastCell.location + 1, length: 0)
  view.setSelectedRange(lastRowCaret)
  #expect(view.selectedRange() == lastRowCaret)
  let initialRTF = try NoteRichTextCodec.encode(InlineNoteImageProjection.expanded(storage))
  let undo = try #require(view.undoManager)
  undo.groupsByEvent = false
  undo.removeAllActions()
  view.setSelectedRange(NSRange(location: 0, length: 0))
  undo.beginUndoGrouping()
  view.insertText("A", replacementRange: view.selectedRange())
  view.breakUndoCoalescing()
  let block = try #require(NoteMarkdownTable.blocks(in: note.body).first)
  let target = try #require(EditorNoteDataTarget(
    action: .edit, note: note, commands: commands, sourceBlock: block
  ))
  var revised = block.table
  revised.rows[0][1] = "425"
  try #require(target.applyTable(revised, note: note, commands: commands))
  undo.endUndoGrouping()
  let finalRTF = try #require(changes.last?.1)
  let finalBody = note.body
  let finalMarker = (view.string as NSString).range(of: marker).location
  #expect(NoteMarkdownTable.blocks(in: finalBody).first?.table == revised)
  #expect(Set(view.inlineChartHeights.keys) == [finalMarker])

  changes.removeAll()
  undo.undoNestedGroup()
  #expect(changes.map(\.0) == [body])
  #expect(changes.last?.1 == initialRTF)
  #expect(storage.attribute(.attachment, at: imageIndex, effectiveRange: nil) is InlineNoteImageAttachment)
  #expect(Set(view.inlineChartHeights.keys) == [originalMarker])
  #expect(view.selectedRange() == NSRange(location: 0, length: 0))

  changes.removeAll()
  commands.redo()
  #expect(changes.map(\.0) == [finalBody])
  #expect(changes.last?.1 == finalRTF)
  #expect(storage.attribute(.attachment, at: imageIndex + 1, effectiveRange: nil) is InlineNoteImageAttachment)
  #expect(Set(view.inlineChartHeights.keys) == [finalMarker])

  if chartGap == "\n\n" {
    let tableEnd = NSRange(location: finalMarker - 2, length: 0)
    view.setSelectedRange(tableEnd)
    try #require(view.selectedRange() == tableEnd)
    let blankLine = NSRange(location: finalMarker - 1, length: 1)
    try #require(view.applyProgrammaticEdit(
      range: blankLine, replacement: NSAttributedString(string: ""), actionName: "Delete Blank Line"))
    #expect(note.body == finalBody.replacingOccurrences(of: "\n\n" + marker, with: "\n" + marker))
    #expect(Set(view.inlineChartHeights.keys) == [finalMarker - 1])
    #expect(view.selectedRange() == tableEnd)
    commands.undo()
    #expect(note.body == finalBody)
    #expect(Set(view.inlineChartHeights.keys) == [finalMarker])
  }
}

@Test @MainActor
func localTextEditUpdatesDefaultInkWithoutClearingDistantTemporaryInk() throws {
  let body = "Editor 🧑🏽‍🚀 text\n\nDistant text"
  let commands = EditorCommands()
  var saved: (String, Data?)?
  let editor = incrementalEditor(body, commands: commands) { saved = ($0, $1) }
  let coordinator = editor.makeCoordinator()
  let view = ListAwareTextView(frame: .zero)
  let storage = try #require(view.textStorage)
  storage.setAttributedString(NSAttributedString(string: body))
  view.delegate = coordinator
  commands.textView = view
  coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
  saved = nil
  let initialLength = storage.length
  let layout = try #require(view.layoutManager)
  let originalDistant = (body as NSString).range(of: "Distant")
  layout.addTemporaryAttribute(
    .foregroundColor, value: NSColor.systemPink, forCharacterRange: originalDistant
  )

  storage.replaceCharacters(in: NSRange(location: 0, length: 6), with: "New")
  view.didChangeText()

  let newDistant = (view.string as NSString).range(of: "Distant")
  #expect(storage.length == initialLength - 3)
  #expect(layout.temporaryAttribute(
    .foregroundColor, atCharacterIndex: newDistant.location, effectiveRange: nil
  ) as? NSColor == .systemPink)
  #expect(layout.temporaryAttribute(
    .foregroundColor, atCharacterIndex: 0, effectiveRange: nil
  ) as? NSColor == view.defaultInkColor)
  #expect(storage.attribute(.foregroundColor, at: newDistant.location, effectiveRange: nil) == nil)
  #expect(saved?.0 == view.string)
  let expectedRTF = try NoteRichTextCodec.encode(storage)
  #expect(saved?.1 == expectedRTF)
}

@Test(arguments: [false, true], [false, true]) @MainActor
func changesAboveLinksAndChecklistDoNotLeaveRebasedInkBehind(
  nativeTyping: Bool, nativeChecklist: Bool
) throws {
  let id = UUID()
  let link = NoteLinkFormatter.markdown(label: "Linked", targetNoteID: id)
  let body = nativeChecklist
    ? "Above 👩🏽‍💻\n\n○ Open \(link)\n    ● Done\n\n\(link) tail"
    : "Above\n\n- [ ] Item\n\n\(link) tail"
  func mount(_ body: String) -> (ListAwareTextView, NativeRichTextEditor.Coordinator) {
    let commands = EditorCommands()
    let editor = incrementalEditor(body, commands: commands, liveNoteIDs: [id]) { _, _ in }
    let coordinator = editor.makeCoordinator()
    let view = ListAwareTextView(frame: .zero)
    view.textStorage?.setAttributedString(NSAttributedString(string: body))
    view.delegate = coordinator
    commands.textView = view
    coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
    return (view, coordinator)
  }
  let (view, coordinator) = mount(body)
  let storage = try #require(view.textStorage)
  let layout = try #require(view.layoutManager)

  for replacement in ["Q", ""] {
    if nativeTyping {
      if replacement.isEmpty {
        view.setSelectedRange(NSRange(location: 2, length: 0))
        view.deleteBackward(nil)
      } else {
        view.setSelectedRange(NSRange(location: 1, length: 0))
        view.insertText(replacement, replacementRange: view.selectedRange())
      }
    } else {
      storage.replaceCharacters(
        in: NSRange(location: 1, length: replacement.isEmpty ? 1 : 0), with: replacement)
      coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
    }
    let (control, _) = mount(view.string)
    let controlLayout = try #require(control.layoutManager)
    let mismatchedIndices = (0..<storage.length).filter { index in
      let editedInk = layout.temporaryAttribute(
        .foregroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor
      let rebuiltInk = controlLayout.temporaryAttribute(
        .foregroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor
      return editedInk != rebuiltInk
    }
    #expect(mismatchedIndices.isEmpty)
    if nativeChecklist {
      let updated = view.string as NSString
      for marker in ["○", "●"] {
        let location = updated.range(of: marker).location
        try #require(location != NSNotFound)
        #expect(layout.temporaryAttribute(
          .foregroundColor, atCharacterIndex: location, effectiveRange: nil
        ) as? NSColor == .clear)
      }
    }
    let links = NoteLinkParser.links(in: view.string)
    #expect(links.count == (nativeChecklist ? 2 : 1))
    for link in links {
      #expect(layout.temporaryAttribute(
        .underlineStyle, atCharacterIndex: link.labelRange.location, effectiveRange: nil
      ) as? Int == NSUnderlineStyle.single.rawValue)
    }
  }
  #expect(view.string == body)
}

@Test @MainActor
func richLoadBatchesLegacyMigrationAndListRepairWithoutChangingTheResult() throws {
  let text = "Old body\n• list item\n"
  let family = "Helvetica"
  let size: CGFloat = 17
  let paragraph = NSMutableParagraphStyle()
  paragraph.minimumLineHeight = EditorTypography.lineHeight(fontSize: size)
  paragraph.maximumLineHeight = paragraph.minimumLineHeight
  let source = NSMutableAttributedString(string: text, attributes: [
    .font: EditorTypography.bodyFont(family: family, size: size),
    .paragraphStyle: paragraph,
  ])
  source.addAttribute(
    .font, value: NSFont.systemFont(ofSize: 24),
    range: (text as NSString).range(of: "•")
  )
  let rtf = try NoteRichTextCodec.encode(source)
  let decoded = try NoteRichTextCodec.decode(rtf)
  let previousOrder = ListAwareTextView(frame: .zero)
  let previousStorage = try #require(previousOrder.textStorage)
  previousStorage.setAttributedString(decoded)
  previousOrder.configuredBodyFontFamily = family
  previousOrder.configuredBodyFontSize = size
  previousOrder.typingAttributes = EditorTypography.defaultAttributes(family: family, size: size)
  #expect(previousOrder.normalizeListMarkerFonts() == 1)
  _ = previousOrder.migrateLegacyTypography(family: family, size: size)

  let commands = EditorCommands()
  let unexpectedPublication: (String, Data?) -> Void = { _, _ in
    Issue.record("Opening the note must not publish a migrated snapshot")
  }
  let editor = incrementalEditor(
    decoded.string, richTextRTF: rtf, commands: commands, onChange: unexpectedPublication
  )
  let view = ListAwareTextView(frame: .zero)
  let coordinator = incrementalEditor(
    decoded.string, commands: commands, onChange: unexpectedPublication
  ).makeCoordinator()
  view.textStorage?.setAttributedString(NSAttributedString(string: decoded.string))
  view.delegate = coordinator
  #expect(editor.applyExternalContentIfNeeded(to: view, coordinator: coordinator))
  let loaded = try #require(view.textStorage)
  #expect(loaded.isEqual(to: previousStorage))
  let loadedRTF = try NoteRichTextCodec.encode(loaded)
  let previousRTF = try NoteRichTextCodec.encode(previousStorage)
  #expect(loadedRTF == previousRTF)
}

@Test @MainActor func relativeTailIndentMetadataOnlyReadsParagraphStarts() throws {
  let text = "Unchanged\nShifted\nThird"
  let plain = NSParagraphStyle.default
  let relative = NSMutableParagraphStyle()
  relative.tailIndent = -24
  let string = NSMutableAttributedString(string: text, attributes: [.paragraphStyle: plain])
  let second = (text as NSString).range(of: "Shifted\n")
  string.addAttribute(
    .paragraphStyle, value: relative,
    range: NSRange(location: 2, length: NSMaxRange(second) - 2)
  )
  let raw = try string.data(
    from: NSRange(location: 0, length: string.length),
    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
  )
  let rawDecoded = try NoteRichTextCodec.decode(raw)
  let restored = try NoteRichTextCodec.decode(NoteRichTextCodec.encode(string))
  func tail(_ attributed: NSAttributedString, _ location: Int) -> CGFloat? {
    (attributed.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle)?
      .tailIndent
  }
  #expect(tail(restored, 0) == tail(rawDecoded, 0))
  #expect(tail(restored, second.location) == -24)
  #expect(tail(restored, NSMaxRange(second)) == tail(rawDecoded, NSMaxRange(second)))
}
