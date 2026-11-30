#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI
  import Testing

  @testable import FleckApp

  @MainActor
  struct NotesEditorPointerTests {
    private static func descendant<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
      if let match = view as? T { return match }
      return view.subviews.lazy.compactMap { descendant(type, in: $0) }.first
    }

    final class MenuPanel: NSPanel {
      override var canBecomeKey: Bool { true }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLECK_NATIVE_CAPTURE_QA"] == "1"),
      arguments: [true, false], [false, true])
    func notesBodyShowsTextPointerOverGlyphsBlankBodyAndAfterReentry(dark: Bool, menuPanel: Bool) async throws {
      let previousPointer = try #require(CGEvent(source: nil)?.location)
      defer { _ = CGWarpMouseCursorPosition(previousPointer) }
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let folder = try Folder(name: "Test")
      let note = Note(title: "Pointer", body: "Short synthetic line.", folderID: folder.id)
      var preferences = AppPreferences()
      preferences.theme = dark ? .dark : .light
      preferences.colorTheme = .monochrome
      preferences.chromeAppearance = .solid
      preferences.showFormattingBar = true
      preferences.showDictationShortcutGuide = false
      let store = LocalStore(rootURL: root)
      try await store.save(
        workspace: Workspace(notes: [note], selectedNoteID: note.id, folders: [folder]),
        preferences: preferences, trashedNotes: [])
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor())
      do {
        let window: NSWindow = menuPanel
          ? MenuPanel(contentRect: CGRect(x: 0, y: 0, width: 560, height: 436),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
          : NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 436),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
          NotesPanel(dictationRuntime: runtime, sizing: .container).frame(width: 560, height: 436)
        })
        window.contentView = host
        window.center()
        if menuPanel { window.level = .popUpMenu }
        let primary = try #require(NSScreen.screens.first)
        let parked = NSPoint(x: window.frame.minX - 48, y: window.frame.midY)
        try #require(CGWarpMouseCursorPosition(CGPoint(x: parked.x, y: primary.frame.maxY - parked.y)) == .success)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        var textView: ListAwareTextView?
        for _ in 0..<120 where textView?.window !== window || window.isKeyWindow == false {
          host.layoutSubtreeIfNeeded()
          textView = Self.descendant(ListAwareTextView.self, in: host)
          try await Task.sleep(for: .milliseconds(25))
        }
        let body = try #require(textView)
        try #require(window.isKeyWindow && body.window === window)
        try #require(body.enclosingScrollView != nil)
        let layout = try #require(body.layoutManager)
        let container = try #require(body.textContainer)
        let glyph = layout.boundingRect(forGlyphRange: NSRange(location: 0, length: 1), in: container)
          .offsetBy(dx: body.textContainerOrigin.x, dy: body.textContainerOrigin.y)
        let used = layout.usedRect(for: container)
        let visibleBody = body.visibleRect
        let blank = NSPoint(x: visibleBody.midX, y: min(visibleBody.maxY - 24, used.maxY + 90))
        try #require(blank.y > used.maxY + body.textContainerOrigin.y + 20)
        let outside = NSPoint(x: window.frame.minX - 48, y: window.frame.midY)
        func sample(_ point: NSPoint, in view: NSView?) async throws -> Bool {
          guard let view else {
            try await SettingsSearchGeometryTests.moveDesktopPointer(to: point, in: window, insideWindow: false)
            return SettingsSearchGeometryTests.isIBeam(NSCursor.currentSystem)
          }
          return try await SettingsSearchGeometryTests.systemCursorIsIBeam(at: point, in: view)
        }
        var samples: [String] = []
        for (label, point, view, expected) in [
          ("glyph", NSPoint(x: glyph.midX, y: glyph.midY), body as NSView?, true),
          ("blank", blank, body, true),
          ("outside", outside, nil, false),
          ("reentry-blank", blank, body, true),
          ("outside-again", outside, nil, false),
          ("reentry-glyph", NSPoint(x: glyph.midX, y: glyph.midY), body, true),
        ] {
          let isIBeam = try await sample(point, in: view)
          samples.append("\(label)=\(isIBeam)")
          #expect(isIBeam == expected, "\(label) pointer")
        }
        #expect(window.makeFirstResponder(body))
        try await Task.sleep(for: .milliseconds(120))
        for (label, point) in [("focused-glyph", NSPoint(x: glyph.midX, y: glyph.midY)), ("focused-blank", blank)] {
          let isIBeam = try await sample(point, in: body)
          samples.append("\(label)=\(isIBeam)")
          #expect(isIBeam, "\(label) pointer")
        }
        print("NOTES_EDITOR_POINTER dark=\(dark) menuPanel=\(menuPanel) " + samples.joined(separator: " "))
      } catch {
        await runtime.shutdown()
        throw error
      }
      await runtime.shutdown()
    }
  }
#endif
