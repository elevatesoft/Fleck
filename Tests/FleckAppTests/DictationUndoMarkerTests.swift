import AppKit
import FleckCore
import Testing

@testable import FleckApp

@MainActor
private final class DictationMarkerRuntime {
  struct Call: Equatable {
    let id: UUID
    let undo: Bool
  }

  var calls: [Call] = []
  var handler: (@MainActor (UUID, Bool) -> Void)?

  func perform(id: UUID, undo: Bool) {
    calls.append(Call(id: id, undo: undo))
    handler?(id, undo)
  }
}

@MainActor
private func markerEditor(
  _ body: String,
  richTextRTF: Data? = nil,
  inlineImageStore: InlineNoteImageStore? = nil,
  commands: EditorCommands
) -> NativeRichTextEditor {
  NativeRichTextEditor(
    text: body,
    richTextRTF: richTextRTF,
    onChange: { _, _ in },
    fontFamily: "Helvetica",
    fontSize: 17,
    textColorHex: nil,
    backgroundColorHex: nil,
    accentColorHex: "#007AFF",
    reduceMotion: true,
    automaticLists: false,
    commands: commands,
    inlineImageStore: inlineImageStore
  )
}

@MainActor
private func makeMarkerEditor(
  body: String,
  richTextRTF: Data? = nil,
  inlineImageStore: InlineNoteImageStore? = nil,
  usesDictationReceiptHistory: Bool = true
) throws -> (
  view: ListAwareTextView,
  window: NSWindow,
  commands: EditorCommands,
  coordinator: NativeRichTextEditor.Coordinator,
  editor: NativeRichTextEditor
) {
  let commands = EditorCommands()
  commands.usesDictationReceiptHistory = usesDictationReceiptHistory
  let editor = markerEditor(
    body,
    richTextRTF: richTextRTF,
    inlineImageStore: inlineImageStore,
    commands: commands
  )
  let coordinator = editor.makeCoordinator()
  let frame = NSRect(x: 0, y: 0, width: 420, height: 200)
  let view = ListAwareTextView(frame: frame)
  view.isRichText = true
  view.importsGraphics = false
  view.inlineImageStore = inlineImageStore
  view.allowsUndo = true
  view.delegate = coordinator
  let window = NSWindow(
    contentRect: frame,
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  window.isReleasedWhenClosed = false
  window.contentView = view
  window.makeKeyAndOrderFront(nil)
  window.makeFirstResponder(view)
  commands.textView = view
  let storage = try #require(view.textStorage)
  if let richTextRTF, let decoded = try? NoteRichTextCodec.decode(richTextRTF) {
    let projected = inlineImageStore?.projectedContent(from: decoded) ?? decoded
    storage.setAttributedString(projected)
  } else {
    storage.setAttributedString(
      NSAttributedString(
        string: body,
        attributes: EditorTypography.defaultAttributes(family: "Helvetica", size: 17)
      )
    )
  }
  return (view, window, commands, coordinator, editor)
}

@MainActor
@discardableResult
private func publishMarkerBody(
  _ body: String,
  richTextRTF: Data? = nil,
  inlineImageStore: InlineNoteImageStore? = nil,
  to view: ListAwareTextView,
  coordinator: NativeRichTextEditor.Coordinator,
  commands: EditorCommands
) -> Bool {
  let editor = markerEditor(
    body,
    richTextRTF: richTextRTF,
    inlineImageStore: inlineImageStore,
    commands: commands
  )
  coordinator.parent = editor
  return editor.applyExternalContentIfNeeded(to: view, coordinator: coordinator)
}

@MainActor
func performMarkerTestEvent(_ view: ListAwareTextView, _ edit: () -> Void) throws {
  let manager = try #require(view.undoManager)
  try #require(manager.groupingLevel == 0)
  let groupsByEvent = manager.groupsByEvent
  manager.groupsByEvent = false
  defer { manager.groupsByEvent = groupsByEvent }
  manager.beginUndoGrouping()
  edit()
  view.breakUndoCoalescing()
  manager.endUndoGrouping()
}

@MainActor
private func installMarker(
  _ id: UUID,
  on view: ListAwareTextView,
  runtime: DictationMarkerRuntime
) {
  view.installDictationMarker(id: id) { markerID, undo in
    runtime.perform(id: markerID, undo: undo)
  }
}

@MainActor
private func dictate(
  _ text: String,
  in commands: EditorCommands
) throws {
  #expect(commands.beginFocusedDictation())
  commands.updateFocusedDictation(provisionalText: text)
  let receipt = try #require(commands.commitFocusedDictation(text: text))
  commands.finalizeCommittedFocusedDictation(receipt)
}

@Test @MainActor func dictationMarkerUndoRedoInterleavesWithTypingAndDeletion() throws {
  let (view, window, commands, coordinator, _) = try makeMarkerEditor(body: "Before  after")
  defer { closeEditorTestWindow(window) }
  view.setSelectedRange(NSRange(location: 7, length: 0))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  try dictate("D", in: commands)
  #expect(view.string == "Before D after")

  let markerID = UUID()
  let runtime = DictationMarkerRuntime()
  runtime.handler = { _, undoDirection in
    let body = undoDirection ? "Before  after" : "Before D after"
    view.expectDictationBody(body)
    _ = publishMarkerBody(
      body, to: view, coordinator: coordinator, commands: commands
    )
  }
  installMarker(markerID, on: view, runtime: runtime)
  #expect(view.hasDictationMarker(id: markerID, undo: true))
  #expect(undo.undoMenuItemTitle == "Undo Dictation")

  view.setSelectedRange(NSRange(location: 8, length: 0))
  try performMarkerTestEvent(view) {
    view.insertText("B", replacementRange: view.selectedRange())
  }
  #expect(view.string == "Before DB after")
  try performMarkerTestEvent(view) {
    view.deleteBackward(nil)
  }
  #expect(view.string == "Before D after")
  #expect(!view.hasDictationMarker(id: markerID, undo: true))

  undo.undo()
  #expect(view.string == "Before DB after")
  undo.undo()
  #expect(view.string == "Before D after")
  undo.undo()
  #expect(view.string == "Before  after")
  #expect(runtime.calls == [.init(id: markerID, undo: true)])
  #expect(view.hasDictationMarker(id: markerID, undo: false))
  #expect(undo.redoMenuItemTitle == "Redo Dictation")

  undo.redo()
  #expect(view.string == "Before D after")
  #expect(runtime.calls == [
    .init(id: markerID, undo: true),
    .init(id: markerID, undo: false),
  ])
  #expect(view.hasDictationMarker(id: markerID, undo: true))
  #expect(undo.undoMenuItemTitle == "Undo Dictation")
  undo.redo()
  #expect(view.string == "Before DB after")
  undo.redo()
  #expect(view.string == "Before D after")
  #expect(!undo.canRedo)
  #expect(undo.canUndo)
}

@Test @MainActor func dictationMarkersUndoInOrderWithTypingBetweenTwoDictations() throws {
  let (view, window, commands, coordinator, _) = try makeMarkerEditor(body: "Start")
  defer { closeEditorTestWindow(window) }
  view.setSelectedRange(NSRange(location: 5, length: 0))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  let firstID = UUID()
  let secondID = UUID()
  let runtime = DictationMarkerRuntime()
  let bodies: [UUID: (before: String, after: String)] = [
    firstID: ("Start", "Start one"),
    secondID: ("Start one X", "Start one X two"),
  ]
  runtime.handler = { id, undoDirection in
    guard let body = bodies[id] else { return }
    let target = undoDirection ? body.before : body.after
    view.expectDictationBody(target)
    _ = publishMarkerBody(
      target, to: view, coordinator: coordinator, commands: commands
    )
  }

  try dictate(" one", in: commands)
  #expect(view.string == "Start one")
  installMarker(firstID, on: view, runtime: runtime)

  view.setSelectedRange(NSRange(location: 9, length: 0))
  try performMarkerTestEvent(view) {
    view.insertText(" X", replacementRange: view.selectedRange())
  }
  #expect(view.string == "Start one X")

  try dictate(" two", in: commands)
  #expect(view.string == "Start one X two")
  installMarker(secondID, on: view, runtime: runtime)

  view.setSelectedRange(NSRange(location: 15, length: 0))
  try performMarkerTestEvent(view) {
    view.insertText(" Y", replacementRange: view.selectedRange())
  }
  #expect(view.string == "Start one X two Y")

  undo.undo()
  #expect(view.string == "Start one X two")
  undo.undo()
  #expect(view.string == "Start one X")
  #expect(runtime.calls == [.init(id: secondID, undo: true)])
  #expect(view.hasDictationMarker(id: secondID, undo: false))
  undo.undo()
  #expect(view.string == "Start one")
  undo.undo()
  #expect(view.string == "Start")
  #expect(runtime.calls == [
    .init(id: secondID, undo: true),
    .init(id: firstID, undo: true),
  ])
  #expect(view.hasDictationMarker(id: firstID, undo: false))

  undo.redo()
  #expect(view.string == "Start one")
  undo.redo()
  #expect(view.string == "Start one X")
  #expect(runtime.calls == [
    .init(id: secondID, undo: true),
    .init(id: firstID, undo: true),
    .init(id: firstID, undo: false),
  ])
  undo.redo()
  #expect(view.string == "Start one X two")
  #expect(runtime.calls.last == .init(id: secondID, undo: false))
  undo.redo()
  #expect(view.string == "Start one X two Y")
  #expect(runtime.calls == [
    .init(id: secondID, undo: true),
    .init(id: firstID, undo: true),
    .init(id: firstID, undo: false),
    .init(id: secondID, undo: false),
  ])
  #expect(!undo.canRedo)
}

@Test @MainActor func dictationMarkerUndoRedoHandleAnEmptyNote() throws {
  let (view, window, commands, coordinator, _) = try makeMarkerEditor(body: "")
  defer { closeEditorTestWindow(window) }
  view.setSelectedRange(NSRange(location: 0, length: 0))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  try dictate("Hello", in: commands)
  #expect(view.string == "Hello")

  let markerID = UUID()
  let runtime = DictationMarkerRuntime()
  runtime.handler = { _, undoDirection in
    let body = undoDirection ? "" : "Hello"
    view.expectDictationBody(body)
    _ = publishMarkerBody(
      body, to: view, coordinator: coordinator, commands: commands
    )
  }
  installMarker(markerID, on: view, runtime: runtime)

  undo.undo()
  #expect(view.string == "")
  #expect(runtime.calls == [.init(id: markerID, undo: true)])
  #expect(view.hasDictationMarker(id: markerID, undo: false))

  undo.redo()
  #expect(view.string == "Hello")
  #expect(runtime.calls == [
    .init(id: markerID, undo: true),
    .init(id: markerID, undo: false),
  ])
  #expect(view.hasDictationMarker(id: markerID, undo: true))
}

@Test @MainActor func dictationMarkerUndoRedoHandleAShortNote() throws {
  let (view, window, commands, coordinator, _) = try makeMarkerEditor(body: "A")
  defer { closeEditorTestWindow(window) }
  view.setSelectedRange(NSRange(location: 1, length: 0))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  try dictate("B", in: commands)
  #expect(view.string == "AB")

  let markerID = UUID()
  let runtime = DictationMarkerRuntime()
  runtime.handler = { _, undoDirection in
    let body = undoDirection ? "A" : "AB"
    view.expectDictationBody(body)
    _ = publishMarkerBody(
      body, to: view, coordinator: coordinator, commands: commands
    )
  }
  installMarker(markerID, on: view, runtime: runtime)

  undo.undo()
  #expect(view.string == "A")
  #expect(view.hasDictationMarker(id: markerID, undo: false))
  #expect(undo.undoActionName != "Agent Edit")

  undo.redo()
  #expect(view.string == "AB")
  #expect(view.hasDictationMarker(id: markerID, undo: true))
  #expect(undo.undoActionName != "Agent Edit")
}

@Test @MainActor func dictationMarkerUndoRedoPreserveInlineImages() throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("FleckDictationMarker-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let store = InlineNoteImageStore(rootURL: root.appendingPathComponent("managed", isDirectory: true))
  let bitmap = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: 2,
      pixelsHigh: 2,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    )
  )
  bitmap.setColor(.systemRed, atX: 0, y: 0)
  let png = try #require(bitmap.representation(using: .png, properties: [:]))
  let reference = try store.importImage(data: png).reference
  let beforeBody = "Before \(reference) after"
  let afterBody = "Before \(reference) after D"
  let beforeRTF = try NoteRichTextCodec.encode(
    NSAttributedString(
      string: beforeBody,
      attributes: EditorTypography.defaultAttributes(family: "Helvetica", size: 17)
    )
  )
  let afterRTF = try NoteRichTextCodec.encode(
    NSAttributedString(
      string: afterBody,
      attributes: EditorTypography.defaultAttributes(family: "Helvetica", size: 17)
    )
  )

  let (view, window, commands, coordinator, _) = try makeMarkerEditor(
    body: beforeBody,
    richTextRTF: beforeRTF,
    inlineImageStore: store
  )
  defer { closeEditorTestWindow(window) }
  let storage = try #require(view.textStorage)
  #expect(InlineNoteImageProjection.expanded(storage).string == beforeBody)
  #expect(hasInlineImageAttachment(in: storage))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  view.expectDictationBody(afterBody)
  #expect(
    publishMarkerBody(
      afterBody,
      richTextRTF: afterRTF,
      inlineImageStore: store,
      to: view,
      coordinator: coordinator,
      commands: commands
    )
  )
  #expect(InlineNoteImageProjection.expanded(storage).string == afterBody)
  #expect(hasInlineImageAttachment(in: storage))
  #expect(!undo.canUndo)

  let markerID = UUID()
  let runtime = DictationMarkerRuntime()
  runtime.handler = { _, undoDirection in
    let body = undoDirection ? beforeBody : afterBody
    let rtf = undoDirection ? beforeRTF : afterRTF
    view.expectDictationBody(body)
    _ = publishMarkerBody(
      body,
      richTextRTF: rtf,
      inlineImageStore: store,
      to: view,
      coordinator: coordinator,
      commands: commands
    )
  }
  installMarker(markerID, on: view, runtime: runtime)

  undo.undo()
  #expect(InlineNoteImageProjection.expanded(storage).string == beforeBody)
  #expect(hasInlineImageAttachment(in: storage))
  #expect(view.hasDictationMarker(id: markerID, undo: false))

  undo.redo()
  #expect(InlineNoteImageProjection.expanded(storage).string == afterBody)
  #expect(hasInlineImageAttachment(in: storage))
  #expect(view.hasDictationMarker(id: markerID, undo: true))
}

@MainActor
private func hasInlineImageAttachment(in storage: NSTextStorage) -> Bool {
  var found = false
  storage.enumerateAttribute(
    .attachment,
    in: NSRange(location: 0, length: storage.length)
  ) { value, _, stop in
    guard value is InlineNoteImageAttachment else { return }
    found = true
    stop.pointee = true
  }
  return found
}

@Test @MainActor func dictationMarkerUndoKeepsEarlierTypingAndMidSentencePosition() throws {
  let (view, window, commands, coordinator, _) = try makeMarkerEditor(body: "Before  after")
  defer { closeEditorTestWindow(window) }
  view.setSelectedRange(NSRange(location: 0, length: 0))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  try performMarkerTestEvent(view) {
    view.insertText("X", replacementRange: view.selectedRange())
  }
  #expect(view.string == "XBefore  after")

  view.setSelectedRange(NSRange(location: 8, length: 0))
  try dictate("D", in: commands)
  #expect(view.string == "XBefore D after")

  let markerID = UUID()
  let runtime = DictationMarkerRuntime()
  runtime.handler = { _, undoDirection in
    let body = undoDirection ? "XBefore  after" : "XBefore D after"
    view.expectDictationBody(body)
    _ = publishMarkerBody(
      body, to: view, coordinator: coordinator, commands: commands
    )
  }
  installMarker(markerID, on: view, runtime: runtime)

  undo.undo()
  #expect(view.string == "XBefore  after")
  #expect(runtime.calls == [.init(id: markerID, undo: true)])
  undo.undo()
  #expect(view.string == "Before  after")
  undo.redo()
  #expect(view.string == "XBefore  after")
  undo.redo()
  #expect(view.string == "XBefore D after")
  #expect(runtime.calls == [
    .init(id: markerID, undo: true),
    .init(id: markerID, undo: false),
  ])
}

@Test @MainActor func restoreDictationMarkerCompensatesOnlyTheTopMarkerWithoutReperforming() throws {
  let (view, window, commands, coordinator, _) = try makeMarkerEditor(body: "Before  after")
  defer { closeEditorTestWindow(window) }
  view.setSelectedRange(NSRange(location: 7, length: 0))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  try dictate("D", in: commands)
  #expect(view.string == "Before D after")

  let markerID = UUID()
  let runtime = DictationMarkerRuntime()
  installMarker(markerID, on: view, runtime: runtime)

  undo.undo()
  #expect(runtime.calls == [.init(id: markerID, undo: true)])
  #expect(view.string == "Before D after")
  #expect(view.hasDictationMarker(id: markerID, undo: false))
  #expect(!view.hasDictationMarker(id: markerID, undo: true))

  view.restoreDictationMarker(id: markerID, undo: false)
  #expect(runtime.calls.count == 1)
  #expect(view.hasDictationMarker(id: markerID, undo: false))

  view.restoreDictationMarker(id: markerID, undo: true)
  #expect(runtime.calls.count == 1)
  #expect(view.hasDictationMarker(id: markerID, undo: true))
  #expect(!view.hasDictationMarker(id: markerID, undo: false))
  #expect(view.string == "Before D after")
  #expect(undo.undoMenuItemTitle == "Undo Dictation")

  runtime.handler = { _, undoDirection in
    let body = undoDirection ? "Before  after" : "Before D after"
    view.expectDictationBody(body)
    _ = publishMarkerBody(
      body, to: view, coordinator: coordinator, commands: commands
    )
  }
  undo.undo()
  #expect(runtime.calls == [
    .init(id: markerID, undo: true),
    .init(id: markerID, undo: true),
  ])
  #expect(view.string == "Before  after")
  #expect(view.hasDictationMarker(id: markerID, undo: false))

  runtime.handler = nil
  undo.redo()
  #expect(runtime.calls == [
    .init(id: markerID, undo: true),
    .init(id: markerID, undo: true),
    .init(id: markerID, undo: false),
  ])
  #expect(view.string == "Before  after")
  #expect(view.hasDictationMarker(id: markerID, undo: true))

  view.restoreDictationMarker(id: markerID, undo: false)
  #expect(runtime.calls.count == 3)
  #expect(view.hasDictationMarker(id: markerID, undo: false))
  #expect(!view.hasDictationMarker(id: markerID, undo: true))
  #expect(undo.redoMenuItemTitle == "Redo Dictation")
}

@Test @MainActor func restoreDictationMarkerNeverMovesOlderTypingOrANeighboringMarker() throws {
  let (view, window, _, coordinator, _) = try makeMarkerEditor(body: "Start")
  defer { withExtendedLifetime(coordinator) {} }
  defer { closeEditorTestWindow(window) }
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  let firstID = UUID()
  let secondID = UUID()
  let runtime = DictationMarkerRuntime()
  installMarker(firstID, on: view, runtime: runtime)
  installMarker(secondID, on: view, runtime: runtime)
  #expect(view.hasDictationMarker(id: secondID, undo: true))
  #expect(!view.hasDictationMarker(id: firstID, undo: true))

  view.restoreDictationMarker(id: firstID, undo: true)
  #expect(view.hasDictationMarker(id: secondID, undo: true))
  #expect(runtime.calls.isEmpty)

  undo.undo()
  #expect(runtime.calls == [.init(id: secondID, undo: true)])
  #expect(view.hasDictationMarker(id: secondID, undo: false))

  view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
  view.insertText("B", replacementRange: view.selectedRange())
  view.breakUndoCoalescing()
  #expect(view.string == "StartB")
  #expect(!undo.canRedo)

  view.restoreDictationMarker(id: secondID, undo: true)
  #expect(runtime.calls.count == 1)
  #expect(!view.hasDictationMarker(id: secondID, undo: true))
  #expect(!view.hasDictationMarker(id: secondID, undo: false))
  #expect(view.string == "StartB")

  undo.undo()
  #expect(view.string == "Start")
  #expect(view.hasDictationMarker(id: firstID, undo: true))
}

@Test @MainActor func discardDictationMarkerRemovesOnlyThatMarker() throws {
  let (view, window, _, coordinator, _) = try makeMarkerEditor(body: "Start")
  defer { withExtendedLifetime(coordinator) {} }
  defer { closeEditorTestWindow(window) }
  view.setSelectedRange(NSRange(location: 5, length: 0))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  let firstID = UUID()
  let secondID = UUID()
  let runtime = DictationMarkerRuntime()
  installMarker(firstID, on: view, runtime: runtime)
  try performMarkerTestEvent(view) {
    view.insertText("A", replacementRange: view.selectedRange())
  }
  installMarker(secondID, on: view, runtime: runtime)
  try performMarkerTestEvent(view) {
    view.insertText("B", replacementRange: view.selectedRange())
  }
  #expect(view.string == "StartAB")

  view.discardDictationMarker(id: secondID)
  undo.undo()
  #expect(view.string == "StartA")
  undo.undo()
  #expect(view.string == "Start")
  undo.undo()
  #expect(view.string == "Start")
  #expect(runtime.calls == [.init(id: firstID, undo: true)])
  #expect(!runtime.calls.contains(.init(id: secondID, undo: true)))
  #expect(view.hasDictationMarker(id: firstID, undo: false))

  view.discardDictationMarker(id: firstID)
  #expect(!view.hasDictationMarker(id: firstID, undo: false))
  #expect(!undo.canUndo)
  #expect(undo.canRedo)
  undo.redo()
  #expect(view.string == "StartA")
  undo.redo()
  #expect(view.string == "StartAB")
  #expect(!undo.canRedo)

  let thirdID = UUID()
  installMarker(thirdID, on: view, runtime: runtime)
  #expect(view.hasDictationMarker(id: thirdID, undo: true))
  view.discardDictationMarker(id: thirdID)
  #expect(!view.hasDictationMarker(id: thirdID, undo: true))
  #expect(undo.canUndo)
  undo.undo()
  #expect(view.string == "StartA")
  undo.undo()
  #expect(view.string == "Start")
  #expect(!undo.canUndo)
}

@Test @MainActor func expectedDictationBodyRequiresExactMatchAndConsumesCoalescedOlderBodies() throws {
  let (view, window, commands, coordinator, _) = try makeMarkerEditor(body: "Before  after")
  defer { closeEditorTestWindow(window) }
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  let markerID = UUID()
  let runtime = DictationMarkerRuntime()
  installMarker(markerID, on: view, runtime: runtime)
  #expect(view.hasDictationMarker(id: markerID, undo: true))

  view.expectDictationBody("Before Exact after")
  #expect(
    publishMarkerBody(
      "Before Exact! after", to: view, coordinator: coordinator, commands: commands
    )
  )
  #expect(view.string == "Before Exact! after")
  #expect(undo.undoActionName == "Agent Edit")
  #expect(!view.hasDictationMarker(id: markerID, undo: true))

  undo.undo()
  #expect(view.string == "Before  after")
  #expect(view.hasDictationMarker(id: markerID, undo: true))

  #expect(
    publishMarkerBody(
      "Before Exact after", to: view, coordinator: coordinator, commands: commands
    )
  )
  #expect(view.string == "Before Exact after")
  #expect(view.hasDictationMarker(id: markerID, undo: true))
  #expect(undo.undoActionName != "Agent Edit")

  let (rollbackView, rollbackWindow, rollbackCommands, rollbackCoordinator, _) =
    try makeMarkerEditor(body: "Before Original after")
  defer { closeEditorTestWindow(rollbackWindow) }
  let rollbackUndo = try #require(rollbackView.undoManager)
  rollbackUndo.removeAllActions()
  let rollbackMarkerID = UUID()
  let rollbackRuntime = DictationMarkerRuntime()
  installMarker(rollbackMarkerID, on: rollbackView, runtime: rollbackRuntime)

  rollbackView.expectDictationBody("Before Inserted after")
  rollbackView.expectDictationBody("Before Original after")
  #expect(
    !publishMarkerBody(
      "Before Original after",
      to: rollbackView,
      coordinator: rollbackCoordinator,
      commands: rollbackCommands
    )
  )
  #expect(rollbackView.hasDictationMarker(id: rollbackMarkerID, undo: true))

  #expect(
    publishMarkerBody(
      "Before Inserted after",
      to: rollbackView,
      coordinator: rollbackCoordinator,
      commands: rollbackCommands
    )
  )
  #expect(rollbackUndo.undoActionName == "Agent Edit")
  #expect(!rollbackView.hasDictationMarker(id: rollbackMarkerID, undo: true))
}

@Test @MainActor func matchingDictationPublicationBypassesRewordStackClearAndAgentEdit() throws {
  let (view, window, commands, coordinator, _) = try makeMarkerEditor(body: "Before  after")
  defer { closeEditorTestWindow(window) }
  view.setSelectedRange(NSRange(location: 13, length: 0))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  try performMarkerTestEvent(view) {
    view.insertText("X", replacementRange: view.selectedRange())
  }
  #expect(view.string == "Before  afterX")

  let markerID = UUID()
  let runtime = DictationMarkerRuntime()
  runtime.handler = { _, undoDirection in
    let body = undoDirection ? "Before  afterX" : "Before  afterXY"
    view.expectDictationBody(body)
    _ = publishMarkerBody(
      body, to: view, coordinator: coordinator, commands: commands
    )
  }
  installMarker(markerID, on: view, runtime: runtime)
  view.rewordsNextExternalEdit = true
  view.expectDictationBody("Before  afterXY")
  #expect(
    publishMarkerBody(
      "Before  afterXY", to: view, coordinator: coordinator, commands: commands
    )
  )
  #expect(view.string == "Before  afterXY")
  #expect(!view.rewordsNextExternalEdit)
  #expect(view.hasDictationMarker(id: markerID, undo: true))
  #expect(undo.undoActionName != "Agent Edit")

  undo.undo()
  #expect(view.string == "Before  afterX")
  #expect(runtime.calls == [.init(id: markerID, undo: true)])
  #expect(view.hasDictationMarker(id: markerID, undo: false))

  undo.undo()
  #expect(view.string == "Before  after")
  #expect(runtime.calls.count == 1)

  undo.redo()
  #expect(view.string == "Before  afterX")
  undo.redo()
  #expect(view.string == "Before  afterXY")
  #expect(runtime.calls == [
    .init(id: markerID, undo: true),
    .init(id: markerID, undo: false),
  ])
}

@Test @MainActor func matchingDictationPublicationCancelsPasteOptions() throws {
  let (view, window, commands, coordinator, _) = try makeMarkerEditor(body: "Before  after")
  defer { closeEditorTestWindow(window) }
  view.setSelectedRange(NSRange(location: 13, length: 0))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  view.insertPastedTextForTesting(
    NSAttributedString(string: "Pasted"),
    plainText: "Pasted",
    hasRichFormatting: false
  )
  #expect(view.string == "Before  afterPasted")
  #expect(view.hasPasteOptions)
  undo.removeAllActions()

  let markerID = UUID()
  let runtime = DictationMarkerRuntime()
  installMarker(markerID, on: view, runtime: runtime)
  view.expectDictationBody("Before  afterPasted D")
  #expect(
    publishMarkerBody(
      "Before  afterPasted D", to: view, coordinator: coordinator, commands: commands
    )
  )
  #expect(view.string == "Before  afterPasted D")
  #expect(!view.hasPasteOptions)
  #expect(view.hasDictationMarker(id: markerID, undo: true))
  #expect(undo.undoActionName != "Agent Edit")
}

@Test @MainActor func focusedDictationWithReceiptHistoryLeavesUndoToTheMarker() throws {
  let (view, window, commands, coordinator, _) = try makeMarkerEditor(
    body: "Before  after",
    usesDictationReceiptHistory: true
  )
  defer { withExtendedLifetime(coordinator) {} }
  defer { closeEditorTestWindow(window) }
  view.setSelectedRange(NSRange(location: 7, length: 0))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  try dictate("D", in: commands)
  #expect(view.string == "Before D after")
  #expect(!undo.canUndo)
  #expect(undo.undoActionName != "Dictation")

  let markerID = UUID()
  let runtime = DictationMarkerRuntime()
  installMarker(markerID, on: view, runtime: runtime)
  #expect(view.hasDictationMarker(id: markerID, undo: true))
  #expect(undo.undoActionName != "Dictation")
  #expect(undo.undoMenuItemTitle == "Undo Dictation")
}

@Test @MainActor func focusedDictationWithReceiptHistoryCancelsPasteOptions() throws {
  let (view, window, commands, coordinator, _) = try makeMarkerEditor(
    body: "Before  after",
    usesDictationReceiptHistory: true
  )
  defer { withExtendedLifetime(coordinator) {} }
  defer { closeEditorTestWindow(window) }
  view.setSelectedRange(NSRange(location: 13, length: 0))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  view.insertPastedTextForTesting(
    NSAttributedString(string: "Pasted"),
    plainText: "Pasted",
    hasRichFormatting: false
  )
  #expect(view.hasPasteOptions)
  undo.removeAllActions()

  #expect(commands.beginFocusedDictation())
  #expect(!view.hasPasteOptions)
  commands.updateFocusedDictation(provisionalText: "D")
  let receipt = try #require(commands.commitFocusedDictation(text: "D"))
  commands.finalizeCommittedFocusedDictation(receipt)
  #expect(view.string == "Before  afterPastedD")
  #expect(!undo.canUndo)
}

@Test @MainActor func focusedDictationWithoutReceiptHistoryKeepsTheNativeFallback() throws {
  let (view, window, commands, coordinator, _) = try makeMarkerEditor(
    body: "Before  after",
    usesDictationReceiptHistory: false
  )
  defer { withExtendedLifetime(coordinator) {} }
  defer { closeEditorTestWindow(window) }
  view.setSelectedRange(NSRange(location: 7, length: 0))
  let undo = try #require(view.undoManager)
  undo.removeAllActions()

  try dictate("D", in: commands)
  #expect(view.string == "Before D after")
  #expect(undo.canUndo)
  #expect(undo.undoActionName == "Dictation")
  undo.undo()
  #expect(view.string == "Before  after")
}
