#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI
  import Testing

  @testable import FleckApp

  @MainActor
  @Suite(.serialized)
  struct CompactInlineTableLayoutTests {
    @Test(arguments: ["light", "dark", "narrow"])
    func compactTableRendersBetweenAdjacentParagraphs(_ variant: String) throws {
      _ = NSApplication.shared
      let dark = variant != "light"
      let size = NSSize(width: variant == "narrow" ? 302 : 520, height: 370)
      let body = """
        Keep the inbox small.
        | Area | Notes | Next step |
        | --- | ---: | --- |
        | Incoming requests | 12 | Route new items |
        | Current projects | 6 | Review this week |
        Review both groups Friday.
        """
      let theme = FleckThemeSnapshot.resolve(
        colorTheme: .monochrome, mode: dark ? .dark : .light,
        systemAppearance: dark ? .dark : .light, reduceTransparency: false, increasedContrast: false
      )
      let note = Note(title: "Organizing notes", body: body)
      let commands = EditorCommands()
      let host = NSHostingView(rootView: NativeRichTextEditor(
        text: body, richTextRTF: nil, noteID: note.id, title: note.title,
        onChange: { _, _ in }, fontFamily: EditorTypography.systemFamily, fontSize: 17,
        reduceMotion: true, automaticLists: false, commands: commands, noteDataContext: { note }
      )
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.colorScheme, theme.colorScheme))
      let frame = NSRect(origin: .zero, size: size)
      host.frame = frame
      let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      host.appearance = window.appearance
      window.contentView = host
      defer { closeEditorTestWindow(window) }
      host.layoutSubtreeIfNeeded()
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
      host.layoutSubtreeIfNeeded()

      let editor = try #require(commands.textView)
      let document = try #require(editor.superview as? NativeEditorDocumentView)
      let tableHost = try #require(document.subviews.compactMap { $0 as? InlineNoteTableHostingView }.first)
      let manager = try #require(editor.layoutManager)
      func fragment(containing text: String) throws -> NSRect {
        let range = (editor.string as NSString).range(of: text)
        try #require(range.location != NSNotFound)
        return manager.lineFragmentRect(
          forGlyphAt: manager.glyphIndexForCharacter(at: range.location), effectiveRange: nil
        )
      }
      let above = try fragment(containing: "Keep the inbox small.")
      let table = try fragment(containing: "| Area | Notes | Next step |")
      let below = try fragment(containing: "Review both groups Friday.")
      let gridBottom = table.minY + 12 + 32 + 2 * 38
      #expect(tableHost.isLaidOut && !tableHost.isHidden && !tableHost.chromeVisible)
      #expect(editor.string == body)
      #expect(table.minY + 12 - above.maxY == 12)
      #expect(below.minY - gridBottom == (variant == "narrow" ? 57 : 35))
      let origin = editor.textContainerOrigin
      #expect(tableHost.frame.minY == editor.frame.minY + origin.y + table.minY)
      #expect(tableHost.frame.height == table.height)
      let following = NSPoint(
        x: editor.frame.minX + origin.x + below.minX + 12,
        y: editor.frame.minY + origin.y + below.midY
      )
      tableHost.chromeVisible = true
      #expect(tableHost.hitTest(following) == nil)
      tableHost.chromeVisible = false

      if let path = ProcessInfo.processInfo.environment["FLECK_LAYOUT_EVIDENCE_DIR"] {
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        let data = try #require(image.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: path, isDirectory: true)
          .appendingPathComponent("compact-table-native-\(variant).png"))
      }
    }
  }
#endif
