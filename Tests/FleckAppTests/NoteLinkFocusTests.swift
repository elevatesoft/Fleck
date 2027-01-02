#if os(macOS)
  import AppKit
  import Combine
  import FleckCore
  import Testing

  @testable import FleckApp

  @MainActor
  struct NoteLinkFocusTests {
    @Test func quickLinksWaitForOnlyTheLastEditorToAttach() async throws {
      let fixture = try Fixture()
      defer { fixture.close() }
      try fixture.click(0)
      try fixture.click(1)
      let last = fixture.editor(for: 1)
      fixture.commands.textView = last.view
      await nextTurn()
      let first = fixture.editor(for: 0)
      fixture.attach(first)
      await nextTurn()
      #expect(fixture.window.firstResponder !== first.view)
      fixture.attach(last)
      await nextTurn()
      #expect(fixture.window.firstResponder === last.view)
    }

    enum Interruption: CaseIterable { case click, typing, navigation }

    @Test(arguments: Interruption.allCases)
    func interruptionCancelsFocusBeforeAttachment(_ interruption: Interruption) async throws {
      let fixture = try Fixture()
      defer { fixture.close() }
      try fixture.click(0)
      let target = fixture.editor(for: 0)
      fixture.commands.textView = target.view
      switch interruption {
      case .click:
        let event = try #require(NSEvent.mouseEvent(
          with: .leftMouseDown, location: NSPoint(x: 20, y: 20), modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.window.windowNumber,
          context: nil, eventNumber: 3, clickCount: 1, pressure: 1
        ))
        NSApp.sendEvent(event)
        #expect(fixture.outside.clicked)
      case .typing:
        try #require(fixture.window.makeFirstResponder(fixture.outside))
        let event = try #require(NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.window.windowNumber,
          context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0
        ))
        NSApp.sendEvent(event)
        #expect(fixture.outside.typed)
        _ = fixture.window.makeFirstResponder(nil)
      case .navigation:
        fixture.select(1)
        fixture.select(0)
      }
      fixture.attach(target)
      await nextTurn()
      #expect(fixture.window.firstResponder !== target.view)
    }

    private func nextTurn() async {
      await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
      }
    }

    private final class Outside: NSView {
      var clicked = false
      var typed = false
      override var acceptsFirstResponder: Bool { true }
      override func mouseDown(with event: NSEvent) { clicked = true }
      override func keyDown(with event: NSEvent) { typed = true }
    }

    @MainActor private final class Fixture {
      let commands = EditorCommands()
      let targets = [Note(title: "One", body: "First"), Note(title: "Two", body: "Second")]
      let window = NSWindow(
        contentRect: NSRect(x: 120, y: 100, width: 520, height: 350),
        styleMask: [.titled], backing: .buffered, defer: false
      )
      let outside = Outside(frame: NSRect(x: 0, y: 0, width: 60, height: 60))
      let source = ListAwareTextView(frame: NSRect(x: 0, y: 200, width: 520, height: 150))
      let workspace = CurrentValueSubject<Workspace, Never>(Workspace())
      var coordinators: [NativeRichTextEditor.Coordinator] = []

      init() throws {
        source.string = targets.map { NoteLinkFormatter.markdown(label: $0.title, targetNoteID: $0.id) }
          .joined(separator: "\n")
        source.liveNoteIDs = Set(targets.map(\.id))
        source.onOpenNoteLink = { [weak self] id in
          guard let self else { return }
          workspace.send(Workspace(notes: targets, selectedNoteID: id))
          commands.requestNoteLinkFocus(id, workspace: workspace.eraseToAnyPublisher())
        }
        window.contentView?.addSubview(source)
        window.contentView?.addSubview(outside)
        window.makeKeyAndOrderFront(nil)
        commands.textView = source
        try #require(window.makeFirstResponder(source))
        try #require(window.isKeyWindow)
      }

      func select(_ index: Int) {
        workspace.send(Workspace(notes: targets, selectedNoteID: targets[index].id))
      }

      func click(_ index: Int) throws {
        let link = NoteLinkParser.links(in: source.string)[index]
        let manager = try #require(source.layoutManager)
        let container = try #require(source.textContainer)
        manager.ensureLayout(for: container)
        let glyph = manager.glyphIndexForCharacter(at: link.labelRange.location)
        let rect = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        let point = NSPoint(x: rect.midX + source.textContainerOrigin.x, y: rect.midY + source.textContainerOrigin.y)
        let event = try #require(NSEvent.mouseEvent(
          with: .leftMouseDown, location: source.convert(point, to: nil), modifierFlags: [.command],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: index + 1, clickCount: 1, pressure: 1
        ))
        try #require(source.noteLinkTarget(atViewPoint: point) == targets[index].id)
        NSApp.sendEvent(event)
        try #require(workspace.value.selectedNoteID == targets[index].id)
      }

      typealias Editor = (view: ListAwareTextView, scroll: NativeEditorScrollView)

      func editor(for index: Int) -> Editor {
        let note = targets[index]
        let coordinator = NativeRichTextEditor(
          text: note.body, richTextRTF: nil, noteID: note.id, onChange: { _, _ in },
          fontFamily: "Helvetica", fontSize: 14, reduceMotion: true, automaticLists: false, commands: commands
        ).makeCoordinator()
        coordinators.append(coordinator)
        let scroll = NativeEditorScrollView(frame: NSRect(x: 80, y: index * 90, width: 420, height: 80))
        let view = ListAwareTextView(frame: scroll.bounds)
        view.string = note.body
        view.delegate = coordinator
        scroll.noteID = note.id
        scroll.documentView = view
        return (view, scroll)
      }

      func attach(_ editor: Editor) {
        window.contentView?.addSubview(editor.scroll)
      }

      func close() {
        window.orderOut(nil)
        window.contentView = nil
      }
    }
  }
#endif
