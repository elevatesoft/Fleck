import AppKit
import FleckCore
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

@Test(arguments: [true, false]) @MainActor
func groupedNativeTypingHistoryPublishesEveryChangeAndRestoresInk(directUndo: Bool) throws {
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

  undo.beginUndoGrouping()
  view.insertText("A", replacementRange: view.selectedRange())
  view.breakUndoCoalescing()
  view.setSelectedRange(NSRange(location: storage.length, length: 0))
  view.insertText("Z", replacementRange: view.selectedRange())
  undo.endUndoGrouping()
  view.breakUndoCoalescing()
  let finalSelection = view.selectedRange()
  let finalBody = "A" + body + "Z"
  try #require(view.string == finalBody)
  let finalRTF = try #require(changes.last?.1)

  changes.removeAll()
  if directUndo { undo.undo() } else { commands.undo() }
  #expect(view.string == body)
  #expect(view.selectedRange() == initialSelection)
  #expect(changes.map { $0.0 } == ["A" + body, body])
  #expect(!undo.canUndo && undo.canRedo)
  let layout = try #require(view.layoutManager)
  let originalLink = try #require(NoteLinkParser.links(in: body).first)
  #expect(layout.temporaryAttribute(
    .underlineStyle, atCharacterIndex: originalLink.labelRange.location, effectiveRange: nil
  ) as? Int == NSUnderlineStyle.single.rawValue)

  changes.removeAll()
  if directUndo { commands.redo() } else { undo.redo() }
  #expect(view.string == finalBody)
  #expect(view.selectedRange() == finalSelection)
  #expect(changes.map { $0.0 } == ["A" + body, finalBody])
  #expect(changes.last?.1 == finalRTF)
  #expect(undo.canUndo && !undo.canRedo)
  let finalLink = try #require(NoteLinkParser.links(in: finalBody).first)
  #expect(layout.temporaryAttribute(
    .underlineStyle, atCharacterIndex: finalLink.labelRange.location, effectiveRange: nil
  ) as? Int == NSUnderlineStyle.single.rawValue)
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
