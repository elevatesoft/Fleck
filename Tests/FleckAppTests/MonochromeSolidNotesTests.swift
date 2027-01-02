#if os(macOS)
  import AppKit
  import CryptoKit
  import FleckCore
  import ImageIO
  import ScreenCaptureKit
  import SwiftUI
  import Testing

  @testable import FleckApp

  @MainActor
  struct MonochromeSolidNotesTests {
    private static let graphiteBody = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum."

    private static func graphiteWorkspace() throws -> (Workspace, Note) {
      let folders = try ["School", "Dev", "Test"].map { try Folder(name: $0) }
      let active = Note(title: "Test", body: graphiteBody, folderID: folders[2].id)
      let otherNotes = folders.prefix(2).enumerated().flatMap { index, folder in
        (1...(index == 0 ? 3 : 5)).map { Note(title: "Fixture \($0)", folderID: folder.id) }
      }
      return (Workspace(
        notes: otherNotes + [active], selectedNoteID: active.id, folders: folders
      ), active)
    }

    private static var graphitePreferences: AppPreferences {
      var preferences = AppPreferences()
      preferences.theme = .dark
      preferences.colorTheme = .monochrome
      preferences.chromeAppearance = .solid
      preferences.fontFamily = "Avenir Next"
      preferences.fontSize = 17
      preferences.isUnfiledCompact = true
      preferences.showFormattingBar = true
      preferences.showDictationShortcutGuide = false
      return preferences
    }

    @Test(arguments: [AppTheme.dark, AppTheme.light])
    func narrowTableOffersChartPreviewAndRecoversDamagedChart(_ appearance: AppTheme) async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let table = NoteMarkdownTable(
        headers: ["Week", "Replies"], rows: [["Nov 4", "6"], ["Nov 11", "-9"]],
        alignments: [.none, .trailing]
      )
      let markdown = try #require(table.markdown(lineEnding: "\n"))
      let broken = "<!-- fleck-table-chart v1 not-base64 -->"
      let source = markdown + "\n\n" + broken + "\n\nSummary"
      let note = Note(title: "Newsletter results", body: source)
      let store = LocalStore(rootURL: root)
      var preferences = Self.graphitePreferences
      preferences.theme = appearance
      try await store.save(
        workspace: Workspace(notes: [note], selectedNoteID: note.id, folders: []),
        preferences: preferences
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
      })
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 380, height: 485),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: appearance == .light ? .aqua : .darkAqua)
      window.contentView = host
      window.center()
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      defer {
        window.contentView = nil
        window.close()
        NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX)
      }
      try await Self.awaitKeyWindow(window)
      let editor = try await Self.waitForEditor(commands, in: window, host: host, body: source)
      let document = try #require(editor.superview as? NativeEditorDocumentView)
      let card = try await Self.waitForInlineChart(in: document, host: host, title: "Chart unavailable")
      try Self.expectChartMetadataHidden(in: editor, marker: broken, visible: [])
      #expect(window.makeFirstResponder(editor))
      editor.setSelectedRange(NSRange(location: 0, length: (source as NSString).length))
      #expect(commands.transformCase(.uppercase))
      #expect(editor.string == markdown + "\n\n" + broken + "\n\nSUMMARY")
      editor.undoManager?.undo()
      #expect(editor.string == source)
      try Self.captureIfRequested(card, name: "chart-recovery-\(appearance.rawValue)")
      try Self.press("Remove Chart", in: card)
      let removed = markdown + "\n\nSummary"
      _ = try await Self.waitForEditor(commands, in: window, host: host, body: removed)
      #expect(NoteMarkdownTable.blocks(in: try #require(state.selectedNote?.body)).first?.table == table)
      for _ in 0..<80 where !Self.hasChartAction("Chart…", in: host) {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(25))
      }
      #expect(Self.hasChartAction("Insert Column Right", in: host))
      #expect(Self.hasChartAction("Chart This Column", in: host))
      #expect(Self.hasChartAction("Delete Row", in: host))

      #expect(Self.performChartAction("Chart…", in: host))
      let panel = try await Self.visiblePopover(
        owning: window, previouslyVisible: [], contains: "Chart preview", includeOwner: false
      )
      let panelHost = try #require(panel.contentView)
      #expect(!Self.accessibilityElements(in: panelHost, label: "Row labels").isEmpty)
      #expect(!Self.accessibilityElements(in: panelHost, label: "Numbers to plot").isEmpty)
      try Self.captureIfRequested(panelHost, name: "chart-preview-\(appearance.rawValue)")
      try Self.press("Cancel", in: panelHost)
      await runtime.shutdown()
    }

    @Test(arguments: [AppTheme.dark, AppTheme.light])
    func colorSplitButtonsPaintPickReapplyDismissAndLeaveNoHighlightSeam(_ appearance: AppTheme) async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let note = Note(title: "Synthetic colours", body: "Synthetic alpha bravo charlie delta echo")
      var preferences = Self.graphitePreferences
      preferences.theme = appearance
      let store = LocalStore(rootURL: root)
      try await store.save(
        workspace: Workspace(notes: [note], selectedNoteID: note.id, folders: []), preferences: preferences
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let recentKeys = ["FleckRecentTextColors", "FleckRecentHighlightColors"]
      let savedRecents = recentKeys.map { UserDefaults.standard.object(forKey: $0) }
      recentKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
      defer {
        for (key, value) in zip(recentKeys, savedRecents) { UserDefaults.standard.set(value, forKey: key) }
      }
      let commands = EditorCommands()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
      })
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1_400, height: 436),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
      )
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: appearance == .light ? .aqua : .darkAqua)
      window.contentView = host
      window.center()
      defer {
        window.contentView = nil
        window.close()
        NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX)
      }
      try await Self.awaitKeyWindow(window)
      try await Self.settle(host)
      let editor = try #require(commands.textView)
      try #require(window.makeFirstResponder(editor))
      let text = editor.string as NSString

      func colorHex(_ key: NSAttributedString.Key, at location: Int) -> String? {
        FleckColorHex.hex(from: editor.textStorage?.attribute(key, at: location, effectiveRange: nil) as? NSColor)
      }
      func openMenu(_ options: String, expecting row: String) async throws -> (NSWindow, Double) {
        let visible = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
        let start = ContinuousClock.now
        try Self.press(options, in: host)
        var panel: NSWindow?
        while panel == nil, ContinuousClock.now - start < .seconds(2) {
          await Task.yield()
          try await Task.sleep(for: .milliseconds(1))
          panel = NSApp.windows.first { candidate in
            candidate !== window && candidate.isVisible && !visible.contains(ObjectIdentifier(candidate))
              && candidate.contentView.map { !Self.accessibilityElements(in: $0, label: row).isEmpty } == true
          }
        }
        let shown = try #require(panel, "\(options) opened no menu")
        shown.contentView?.displayIfNeeded()
        let elapsed = ContinuousClock.now - start
        return (shown, Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1_000)
      }
      func awaitDismissal(_ panel: NSWindow) async throws {
        for _ in 0..<40 where panel.isVisible { try await Task.sleep(for: .milliseconds(25)) }
        #expect(!panel.isVisible, "A pick closes the menu")
      }

      let alpha = text.range(of: "alpha")
      editor.setSelectedRange(alpha)
      let (textMenu, textOpen) = try await openMenu("Font Color options", expecting: "Automatic")
      print("[\(appearance)] text colour menu press→painted: \(textOpen) ms")
      let textMenuHost = try #require(textMenu.contentView)
      try Self.captureIfRequested(textMenuHost, name: "live-text-color-menu-\(appearance.rawValue)")
      try Self.press("Blue", in: textMenuHost)
      try await awaitDismissal(textMenu)
      #expect(colorHex(.foregroundColor, at: alpha.location) == "#0091FF")
      #expect(NSApp.keyWindow === window && window.firstResponder === editor)

      let bravo = text.range(of: "bravo")
      editor.setSelectedRange(bravo)
      try Self.press("Font Color", in: host)
      try await Self.settle(host)
      #expect(colorHex(.foregroundColor, at: bravo.location) == "#0091FF", "The main half reapplies the last colour")

      let charlie = text.range(of: "charlie")
      editor.setSelectedRange(charlie)
      let (highlightMenu, highlightOpen) = try await openMenu("Highlight options", expecting: "No Color")
      print("[\(appearance)] highlight menu press→painted: \(highlightOpen) ms")
      try Self.press("Yellow", in: try #require(highlightMenu.contentView))
      try await awaitDismissal(highlightMenu)
      #expect(colorHex(.backgroundColor, at: charlie.location) == "#FFD600")

      let tail = text.range(of: " delta")
      #expect(tail.location == NSMaxRange(charlie))
      editor.setSelectedRange(tail)
      let (lightMenu, _) = try await openMenu("Highlight options", expecting: "No Color")
      try Self.press("Light Yellow 2", in: try #require(lightMenu.contentView))
      try await awaitDismissal(lightMenu)
      #expect(colorHex(.backgroundColor, at: tail.location) == "#FFEF99")
      editor.setSelectedRange(NSRange(location: text.length, length: 0))
      try await Self.settle(host)

      let layout = try #require(editor.layoutManager)
      let container = try #require(editor.textContainer)
      let origin = editor.textContainerOrigin
      let line = layout.lineFragmentRect(
        forGlyphAt: layout.glyphIndexForCharacter(at: tail.location), effectiveRange: nil
      ).offsetBy(dx: origin.x, dy: origin.y)
      let space = layout.boundingRect(
        forGlyphRange: layout.glyphRange(forCharacterRange: NSRange(location: tail.location, length: 1), actualCharacterRange: nil),
        in: container
      ).offsetBy(dx: origin.x, dy: origin.y)
      let band = CGRect(x: space.minX - 2, y: line.minY, width: 6, height: line.height).integral
      let image = try #require(editor.bitmapImageRepForCachingDisplay(in: band))
      editor.cacheDisplay(in: band, to: image)
      let scale = CGFloat(image.pixelsWide) / band.width
      #expect(scale == window.backingScaleFactor)
      let boundary = Int(((space.minX - band.minX) * scale).rounded())
      let rows = 1..<max(2, Int(CGFloat(image.pixelsHigh) * 0.2))
      func painted(_ x: Int, _ row: Int) -> [CGFloat]? {
        guard let pixel = image.colorAt(x: x, y: row)?.usingColorSpace(.sRGB) else { return nil }
        return [pixel.redComponent, pixel.greenComponent, pixel.blueComponent]
      }
      func isHighlight(_ rgb: [CGFloat]?) -> Bool {
        guard let rgb else { return false }
        return rgb[0] >= 0.85 && rgb[1] >= 0.75 && rgb[2] <= 0.8
      }
      let first = rows.lowerBound
      let leftRun = painted(0, first)
      let rightRun = painted(image.pixelsWide - 1, first)
      #expect(isHighlight(leftRun) && isHighlight(rightRun), "Both runs paint a highlight fill")
      var gaps = 0
      var samples = 0
      for row in rows {
        for x in max(0, boundary - 2)..<min(image.pixelsWide, boundary + 3) {
          samples += 1
          let matchesRun = [leftRun, rightRun].contains { run in
            guard let run, let rgb = painted(x, row) else { return false }
            return zip(run, rgb).allSatisfy { abs($0 - $1) <= 0.02 }
          }
          if !matchesRun { gaps += 1 }
        }
      }
      #expect(samples >= 10)
      try Self.captureIfRequested(editor, name: "live-highlight-seam-\(appearance.rawValue)")
      #expect(gaps == 0, "Adjacent highlight runs paint continuously at \(scale)x")
      await runtime.shutdown()
    }

    @Test func screenSampleAppliesOnlyToTheNoteItStartedOn() async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let first = Note(title: "Synthetic first", body: "Synthetic alpha bravo")
      let second = Note(title: "Synthetic second", body: "Synthetic charlie delta")
      let store = LocalStore(rootURL: root)
      try await store.save(
        workspace: Workspace(notes: [first, second], selectedNoteID: first.id, folders: []),
        preferences: Self.graphitePreferences
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let recentKeys = ["FleckRecentTextColors", "FleckRecentHighlightColors"]
      let savedRecents = recentKeys.map { UserDefaults.standard.object(forKey: $0) }
      var pending: [(NSColor?) -> Void] = []
      FleckTextColorMenu.screenSamplerOverride = { pending.append($0) }
      defer {
        FleckTextColorMenu.screenSamplerOverride = nil
        for (key, value) in zip(recentKeys, savedRecents) { UserDefaults.standard.set(value, forKey: key) }
      }
      let commands = EditorCommands()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
      })
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1_400, height: 436),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
      )
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .darkAqua)
      window.contentView = host
      window.center()
      defer {
        window.contentView = nil
        window.close()
        NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX)
      }
      try await Self.awaitKeyWindow(window)
      try await Self.settle(host)

      func startSample(on word: String) async throws -> (NSTextView, NSRange) {
        let editor = try #require(commands.textView)
        try #require(window.makeFirstResponder(editor))
        let range = (editor.string as NSString).range(of: word)
        try #require(range.location != NSNotFound)
        editor.setSelectedRange(range)
        let visible = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
        try Self.press("Font Color options", in: host)
        var menu: NSWindow?
        for _ in 0..<80 where menu == nil {
          try await Task.sleep(for: .milliseconds(25))
          menu = NSApp.windows.first { candidate in
            candidate !== window && candidate.isVisible && !visible.contains(ObjectIdentifier(candidate))
              && candidate.contentView.map { !Self.accessibilityElements(in: $0, label: "Pick from screen").isEmpty } == true
          }
        }
        try Self.press("Pick from screen", in: try #require(menu?.contentView, "The text colour menu opened"))
        try #require(pending.count == 1, "Pick from screen started one sampler")
        return (editor, range)
      }
      func foreground(_ editor: NSTextView, at location: Int) -> String? {
        FleckColorHex.hex(from: editor.textStorage?.attribute(.foregroundColor, at: location, effectiveRange: nil) as? NSColor)
      }
      let sampled = try #require(FleckColorHex.nsColor(from: "#30D158"))

      let (firstEditor, alpha) = try await startSample(on: "alpha")
      pending.removeFirst()(sampled)
      try await Self.settle(host)
      #expect(foreground(firstEditor, at: alpha.location) == "#30D158", "A sample on the same note applies")

      let (_, bravo) = try await startSample(on: "bravo")
      let bravoBefore = foreground(firstEditor, at: bravo.location)
      state.select(second.id)
      try await Self.settle(host)
      #expect(state.selectedNote?.id == second.id)
      let secondEditor = try #require(commands.textView)
      let secondText = secondEditor.string as NSString
      try #require(secondText.range(of: "charlie").location != NSNotFound, "The editor shows the second note")
      secondEditor.setSelectedRange(NSRange(location: 0, length: secondText.length))
      let recentsBefore = FleckRecentColors(kind: .text).colors
      pending.removeFirst()(try #require(FleckColorHex.nsColor(from: "#DB34F2")))
      try await Self.settle(host)
      for location in 0..<secondText.length {
        #expect(foreground(secondEditor, at: location) != "#DB34F2", "A late sample leaves the other note alone")
      }
      #expect(FleckRecentColors(kind: .text).colors == recentsBefore, "A late sample records no recent colour")
      #expect(foreground(firstEditor, at: bravo.location) == bravoBefore)
      #expect(state.selectedNote?.body == second.body)
      await runtime.shutdown()
    }

    @Test(arguments: [AppTheme.dark, AppTheme.light])
    func notesDataToolsUseTheSameNativePathAtWideAndCompactWidths(_ appearance: AppTheme) async throws {
      let width: CGFloat = appearance == .dark ? 1_600 : 460
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let table = NoteMarkdownTable(
        headers: ["Week", "Replies"], rows: [["Nov 4", "6"], ["Nov 4", "-9"], ["Nov 18", "0"]],
        alignments: [.none, .trailing]
      )
      let chart = NoteTableChartSpec(
        kind: appearance == .dark ? .bar : .line,
        title: "Replies by week", categoryHeader: "Week", valueHeader: "Replies"
      )
      let tableMarkdown = try #require(table.markdown(lineEnding: "\n"))
      let marker = try #require(chart.markdownMarker())
      let source = ["Synthetic overview", tableMarkdown, marker, "Synthetic ending"].joined(separator: "\n\n")
      let note = Note(title: "Weekly newsletter", body: source)
      let neighbor = Note(title: "Other note", body: "Keep this note unchanged.")
      var preferences = Self.graphitePreferences
      preferences.theme = appearance
      let store = LocalStore(rootURL: root)
      try await store.save(
        workspace: Workspace(notes: [note, neighbor], selectedNoteID: note.id, folders: []),
        preferences: preferences
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
      })
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: width, height: 436),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
      )
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: appearance == .light ? .aqua : .darkAqua)
      window.contentView = host
      window.center()
      defer {
        window.contentView = nil
        window.close()
        NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX)
      }
      try await Self.awaitKeyWindow(window)
      for _ in 0..<20 {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(10))
      }
      let editor = try #require(commands.textView)
      try #require(window.makeFirstResponder(editor))

      func open(_ title: String, contains label: String) async throws -> NSWindow {
        let visible = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
        let button = String(title.dropLast())
        if appearance == .dark {
          try #require(
            !Self.accessibilityElements(in: host, label: button).isEmpty,
            "\(button) is its own toolbar button at the wide width"
          )
          try Self.press(button, in: host)
        } else {
          try await Self.chooseNoteDataCommand(title, in: host, owner: window)
        }
        let popover = try await Self.visiblePopover(
          owning: window, previouslyVisible: visible, contains: label, includeOwner: false
        )
        #expect(popover !== window, "The inline chart card must not pass for a Tools popover")
        return popover
      }

      let paragraph = (source as NSString).range(of: "Synthetic overview")
      editor.setSelectedRange(paragraph)
      let insert = try await open("Insert Table…", contains: "Insert Table")
      let insertHost = try #require(insert.contentView)
      try Self.captureIfRequested(insertHost, name: "table-insert-\(appearance.rawValue)")
      try Self.press("Increase table columns", in: insertHost)
      #expect(Self.accessibilityElements(in: insertHost, label: "Table columns").contains {
        Self.accessibilityString($0, property: "accessibilityValue") == "4"
      })
      try Self.postKey("\u{1b}", code: 53, in: insert)
      for _ in 0..<40 where !window.isKeyWindow || insert.isVisible {
        try await Task.sleep(for: .milliseconds(25))
      }
      #expect(window.isKeyWindow)
      #expect(!insert.isVisible, "The insert panel stayed open before the next menu open")
      #expect(window.firstResponder === editor)
      #expect(editor.selectedRange() == paragraph)
      #expect(state.selectedNote?.body == source)

      let tableWord = (source as NSString).range(of: "Week")
      editor.setSelectedRange(NSRange(location: tableWord.location, length: 0))
      let edit = try await open("Edit Table…", contains: "Apply")
      let editHost = try #require(edit.contentView)
      try await Self.settle(editHost)
      let firstCell = try #require(Self.accessibilityElements(in: editHost, label: "Row 1, column 1, Week").first)
      let cellFrame = try #require((firstCell.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue)
      try Self.click(at: CGPoint(x: cellFrame.midX, y: cellFrame.midY), in: edit)
      func waitForCell(_ value: String) async throws {
        for _ in 0..<40 {
          if (edit.firstResponder as? NSTextView)?.string == value { return }
          try await Task.sleep(for: .milliseconds(25))
        }
        #expect((edit.firstResponder as? NSTextView)?.string == value)
      }
      try await waitForCell("Nov 4")
      try Self.postKey("\t", code: 48, in: edit)
      try await waitForCell("6")
      try Self.postKey("\t", code: 48, modifiers: [.shift], in: edit)
      try await waitForCell("Nov 4")
      try Self.captureIfRequested(editHost, name: "table-edit-\(appearance.rawValue)")
      try Self.press("Add Row", in: editHost)
      #expect(state.selectedNote?.body == source)
      try Self.press("Apply", in: editHost)
      for _ in 0..<40 where !window.isKeyWindow || edit.isVisible {
        try await Task.sleep(for: .milliseconds(25))
      }
      #expect(window.isKeyWindow)
      #expect(!edit.isVisible, "The edit panel stayed open before the next menu open")
      let updated = try #require(state.selectedNote?.body)
      let updatedBlock = try #require(NoteMarkdownTable.blocks(in: updated).first)
      #expect(updatedBlock.table.rows.count == 4)
      #expect(updatedBlock.chart == chart)
      commands.undo()
      #expect(state.selectedNote?.body == source)
      for _ in 0..<20 {
        host.layoutSubtreeIfNeeded()
        await Task.yield()
      }
      #expect(state.selectedNote?.body == source)

      try #require(window.makeFirstResponder(editor))
      editor.setSelectedRange(NSRange(location: tableWord.location, length: 0))
      #expect(editor.selectedRange() == NSRange(location: tableWord.location, length: 0))
      let preview = try await open("Table Chart…", contains: "Show Data")
      let chartHost = try #require(preview.contentView)
      try Self.captureIfRequested(chartHost, name: "table-chart-\(appearance.rawValue)")
      try Self.press("Show Data", in: chartHost)
      for _ in 0..<20 {
        chartHost.layoutSubtreeIfNeeded()
        await Task.yield()
      }
      try Self.captureIfRequested(chartHost, name: "table-chart-data-\(appearance.rawValue)")
      #expect(!Self.accessibilityElements(in: chartHost, label: "Row 1, Replies: 6").isEmpty)
      #expect(!Self.accessibilityElements(in: chartHost, label: "Row 2, Replies: -9").isEmpty)
      #expect(!Self.accessibilityElements(in: chartHost, label: "Row 3, Replies: 0").isEmpty)
      try Self.postKey("\u{1b}", code: 53, in: preview)
      for _ in 0..<40 where !window.isKeyWindow { try await Task.sleep(for: .milliseconds(25)) }
      #expect(window.isKeyWindow)
      try await state.flushPendingPersistenceForAgent()
      let reopened = AppState(store: store)
      await reopened.waitUntilInitialLoad()
      #expect(reopened.selectedNote?.body == source)
      #expect(reopened.workspace.notes.first(where: { $0.id == neighbor.id })?.body == neighbor.body)
    }

    @Test(.serialized, arguments: [AppTheme.dark, AppTheme.light])
    func insertedTablesAppearAsEditableGridsInTheNote(_ appearance: AppTheme) async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let opening = "Synthetic overview paragraph before the inserted table."
      let closing = "Synthetic ending paragraph after the inserted table."
      let source = "\(opening)\n\n\(closing)"
      let note = Note(title: "Inline table fixture", body: source)
      let neighbor = Note(title: "Neighbor note", body: "Keep this note unchanged.")
      let neighborBytes = Data(neighbor.body.utf8)
      let insertedTable = NoteMarkdownTable(
        headers: (1...4).map { "Column \($0)" },
        rows: [["", "", "", ""], ["", "", "", ""]],
        alignments: Array(repeating: NoteMarkdownTable.Alignment.none, count: 4)
      )
      let tableMarkdown = try #require(insertedTable.markdown(lineEnding: "\n"))
      let expectedBody = "\(opening)\n\(tableMarkdown)\n\n\(closing)"
      let expectedBytes = Data(expectedBody.utf8)
      var preferences = Self.graphitePreferences
      preferences.theme = appearance
      let store = LocalStore(rootURL: root)
      try await store.save(
        workspace: Workspace(notes: [note, neighbor], selectedNoteID: note.id, folders: []),
        preferences: preferences
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
      })
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 460, height: 436),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
      )
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: appearance == .light ? .aqua : .darkAqua)
      window.contentView = host
      window.center()
      defer {
        window.contentView = nil
        window.close()
        NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX)
      }
      try await Self.awaitKeyWindow(window)
      for _ in 0..<20 {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(10))
      }
      let editor = try #require(commands.textView)
      try #require(window.makeFirstResponder(editor))
      let prose = NSRange(location: 0, length: (opening as NSString).length)
      editor.setSelectedRange(NSRange(location: NSMaxRange(prose), length: 0))
      #expect(editor.selectedRange() == NSRange(location: NSMaxRange(prose), length: 0))

      let visible = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
      try await Self.chooseNoteDataCommand("Insert Table…", in: host, owner: window)
      let insert = try await Self.visiblePopover(
        owning: window, previouslyVisible: visible, contains: "Insert Table", includeOwner: false
      )
      let insertHost = try #require(insert.contentView)
      try Self.press("Increase table columns", in: insertHost)
      try await Task.sleep(for: .milliseconds(160))
      try Self.press("Insert", in: insertHost)
      for _ in 0..<40 where state.selectedNote?.body != expectedBody || insert.isVisible {
        try await Task.sleep(for: .milliseconds(25))
      }
      #expect(!insert.isVisible, "The Insert Table panel stayed open after Insert")
      #expect(
        Data((state.selectedNote?.body ?? "").utf8) == expectedBytes,
        "Insert Table did not write four columns and two empty rows directly after the caret paragraph"
      )
      let persisted = try #require(state.selectedNote?.body)
      let blocks = NoteMarkdownTable.blocks(in: persisted)
      #expect(blocks.count == 1)
      let parsed = try #require(blocks.first, "The persisted note has no Markdown table block")
      #expect(parsed.table.headers == ["Column 1", "Column 2", "Column 3", "Column 4"])
      #expect(parsed.table.rows.count == 2)
      #expect(parsed.table.rows.allSatisfy { row in row.count == 4 && row.allSatisfy { $0.isEmpty } })
      #expect(parsed.table.alignments == Array(repeating: NoteMarkdownTable.Alignment.none, count: 4))
      #expect(parsed.chart == nil)
      #expect(
        parsed.sourceRange == NSRange(location: NSMaxRange(prose) + 1, length: tableMarkdown.utf16.count),
        "The table must sit directly after the caret paragraph"
      )
      #expect(
        Data((state.workspace.notes.first { $0.id == neighbor.id }?.body ?? "").utf8) == neighborBytes,
        "Inserting a table changed its neighboring note"
      )

      let document = try #require(editor.superview as? NativeEditorDocumentView)
      func tableGrids(in view: NSView) -> [NSView] {
        let identifier = Self.accessibilityString(view, property: "accessibilityIdentifier")
          ?? view.accessibilityAttributeValue(NSAccessibility.Attribute(rawValue: "AXIdentifier")) as? String
        let own = identifier == "FleckInlineNoteTable" ? [view] : []
        return own + view.subviews.flatMap { tableGrids(in: $0) }
      }
      func waitForGrid(in document: NativeEditorDocumentView, host: NSView) async throws -> NSView {
        var grid: NSView?
        for _ in 0..<40 where grid == nil {
          host.layoutSubtreeIfNeeded()
          grid = tableGrids(in: document).first {
            !$0.isHidden && $0.frame.width > 0 && $0.frame.height > 0
          }
          if grid == nil { try await Task.sleep(for: .milliseconds(25)) }
        }
        return try #require(grid, "No visible FleckInlineNoteTable grid mounted in the note")
      }
      func axValue(_ element: NSObject) -> String? {
        Self.accessibilityString(element, property: "accessibilityValue")
      }
      func axBool(_ value: Any?) -> Bool? {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        if let value = value as? NSString { return value.boolValue }
        return nil
      }
      func axEnabled(_ element: NSObject) -> Bool? {
        if let accessible = element as? NSAccessibilityProtocol,
          let enabled = axBool(accessible.isAccessibilityEnabled())
        {
          return enabled
        }
        let attribute = NSSelectorFromString("accessibilityAttributeValue:")
        if element.responds(to: attribute),
          let enabled = axBool(element.accessibilityAttributeValue(
            NSAccessibility.Attribute(rawValue: "AXEnabled")))
        {
          return enabled
        }
        for key in ["accessibilityEnabled", "isAccessibilityEnabled"] {
          guard element.responds(to: NSSelectorFromString(key)) else { continue }
          if let enabled = axBool(element.value(forKey: key)) { return enabled }
        }
        return nil
      }
      func axFrame(_ element: NSObject) -> CGRect {
        (element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .zero
      }
      func cellElement(in grid: NSView, row: Int, column: Int) -> NSObject? {
        let prefix = "row \(row + 1), column \(column + 1)"
        return Self.accessibilityElements(in: grid).first {
          Self.accessibilityString($0, property: "accessibilityLabel")?
            .lowercased().hasPrefix(prefix) == true
        }
      }
      func headerField(in grid: NSView, column: Int) -> NSObject? {
        let prefix = "header \(column),"
        return Self.accessibilityElements(in: grid).first {
          (Self.accessibilityString($0, property: "accessibilityLabel") ?? "")
            .lowercased().hasPrefix(prefix) && axFrame($0).width > 0 && axFrame($0).height > 0
        }
      }
      func cellShows(_ text: String, in grid: NSView, row: Int, column: Int) -> Bool {
        guard let element = cellElement(in: grid, row: row, column: column) else { return false }
        if axValue(element) == text { return true }
        return (Self.accessibilityString(element, property: "accessibilityLabel") ?? "")
          .hasSuffix(text)
      }
      func waitForCell(_ text: String, in grid: NSView, row: Int, column: Int) async throws {
        for _ in 0..<40 where !cellShows(text, in: grid, row: row, column: column) {
          try await Task.sleep(for: .milliseconds(25))
        }
        #expect(
          cellShows(text, in: grid, row: row, column: column),
          "Row \(row + 1), column \(column + 1) should show \(text)"
        )
      }
      func lineRect(_ text: String, in editor: NSTextView, of document: NSView) throws -> CGRect {
        let range = (editor.string as NSString).range(of: text)
        try #require(range.location != NSNotFound, "The editor never showed the expected prose")
        let manager = try #require(editor.layoutManager)
        manager.ensureLayout(for: try #require(editor.textContainer))
        let glyph = manager.glyphIndexForCharacter(at: range.location)
        let fragment = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return editor.convert(
          fragment.offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y),
          to: document
        )
      }
      func expectGridBoundedBeforeLaterProse(
        _ grid: NSView, in editor: NSTextView, of document: NSView
      ) throws {
        let laterProse = try lineRect(closing, in: editor, of: document)
        #expect(grid.frame.minY >= 0, "The table grid must sit inside the note document")
        #expect(
          grid.frame.maxY <= laterProse.minY + 1,
          "The table grid must be bounded before the later prose"
        )
      }
      func waitForBody(_ expected: String, in appState: AppState) async throws {
        for _ in 0..<40 where appState.selectedNote?.body != expected {
          try await Task.sleep(for: .milliseconds(25))
        }
        #expect(Data((appState.selectedNote?.body ?? "").utf8) == Data(expected.utf8))
      }

      let tableRange = (editor.string as NSString).range(of: tableMarkdown)
      try #require(tableRange.location != NSNotFound)
      var tableLineStarts: [Int] = []
      var lineCursor = tableRange.location
      for line in tableMarkdown.split(separator: "\n", omittingEmptySubsequences: false) {
        tableLineStarts.append(lineCursor)
        lineCursor += line.utf16.count + 1
      }
      try #require(tableLineStarts.count == 4)
      func usedLineHeight(at location: Int) throws -> CGFloat {
        let manager = try #require(editor.layoutManager)
        manager.ensureLayout(for: try #require(editor.textContainer))
        let glyph = manager.glyphIndexForCharacter(at: location)
        return manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).height
      }
      func expectGridModeLayout(_ grid: NSView) throws {
        let header = try usedLineHeight(at: tableLineStarts[0])
        #expect(header >= grid.frame.height, "The grid line must occupy the mounted table's height")
        for line in tableLineStarts.dropFirst() {
          let height = try usedLineHeight(at: line)
          #expect(height <= 1.5, "Hidden Markdown rows must collapse to one point")
        }
      }
      func expectRawModeLayout() throws {
        for line in tableLineStarts {
          let height = try usedLineHeight(at: line)
          #expect(height > 8, "The raw Markdown line must be laid out at text height")
        }
      }

      let mountedGrid = try await waitForGrid(in: document, host: host)
      #expect(mountedGrid.isDescendant(of: document) && mountedGrid !== document)
      try await Self.settle(host)
      try Self.captureIfRequested(
        try #require(window.contentView), name: "inline-table-inserted-\(appearance.rawValue)"
      )
      let scrollView = try #require(editor.enclosingScrollView)
      #expect(
        scrollView.documentVisibleRect.intersects(mountedGrid.frame),
        "The mounted table grid is outside the editor's visible rect"
      )
      var headerElements: [NSObject] = []
      for column in 1...4 {
        let header = try #require(
          headerField(in: mountedGrid, column: column),
          "The mounted grid exposes no laid-out AX header field for column \(column)"
        )
        headerElements.append(header)
      }
      #expect(
        Set(headerElements.map(ObjectIdentifier.init)).count == 4,
        "All four headers need their own accessible field"
      )
      try expectGridModeLayout(mountedGrid)
      #expect(Self.performChartAction("Edit Markdown", in: mountedGrid))
      try await Self.settle(host)
      try expectRawModeLayout()
      #expect(Data((state.selectedNote?.body ?? "").utf8) == expectedBytes,
        "Showing the table source must not change the note")
      try Self.captureIfRequested(
        try #require(window.contentView), name: "inline-table-markdown-\(appearance.rawValue)"
      )
      try Self.press("Show Grid", in: mountedGrid)
      try await Self.settle(host)
      try expectGridModeLayout(mountedGrid)
      #expect(Data((state.selectedNote?.body ?? "").utf8) == expectedBytes,
        "Returning to the grid must not change the note")
      let gridHost = try await waitForGrid(in: document, host: host)
      try expectGridBoundedBeforeLaterProse(gridHost, in: editor, of: document)
      #expect(
        Self.accessibilityElements(in: gridHost, label: "Apply").isEmpty,
        "The inline table grid must not expose an Apply button"
      )

      func fieldEditor(
        show text: String, in window: NSWindow, line: Int = #line
      ) async throws -> NSTextView {
        for _ in 0..<40 {
          if let field = window.firstResponder as? NSTextView, field !== editor,
            field.string == text
          {
            return field
          }
          try await Task.sleep(for: .milliseconds(25))
        }
        let responder = window.firstResponder
        let showing = (responder as? NSTextView)?.string ?? "nil"
        let responderText = String(describing: responder)
        func fieldsIn(_ view: NSView) -> Int {
          (view is NSTextField ? 1 : 0) + view.subviews.reduce(0) { $0 + fieldsIn($1) }
        }
        var fieldCount = 0
        if let contentView = window.contentView { fieldCount = fieldsIn(contentView) }
        var cells = 0
        var editingCount = 0
        let root: NSObject = window.contentView ?? window
        for element in Self.accessibilityElements(in: root) {
          let label = (Self.accessibilityString(element, property: "accessibilityLabel") ?? "")
            .lowercased()
          if label.hasPrefix("row ") { cells += 1 }
          if label.hasPrefix("editing ") { editingCount += 1 }
        }
        var detail = "Cell field editor missing for “\(text)” at line \(line)"
        detail += "; responder=\(responderText) string=\(showing)"
        detail += " cells=\(cells) fields=\(fieldCount) editing=\(editingCount)"
        detail += " key=\(window.isKeyWindow)"
        Issue.record(Comment(rawValue: detail))
        throw CocoaError(.featureUnsupported)
      }
      func append(_ text: String, to field: NSTextView) {
        let end = NSRange(location: field.string.utf16.count, length: 0)
        field.setSelectedRange(end)
        field.insertText(text, replacementRange: end)
      }
      func clickCell(row: Int, column: Int, in grid: NSView? = nil) throws {
        let frame = axFrame(try #require(cellElement(in: grid ?? gridHost, row: row, column: column)))
        try Self.click(at: CGPoint(x: frame.midX, y: frame.midY), in: window)
      }
      let committedTable = NoteMarkdownTable(
        headers: ["Column 1", "Column 2", "Column 3", "Column 4"],
        rows: [["42", "", "", ""], ["", "", "", ""]],
        alignments: Array(repeating: NoteMarkdownTable.Alignment.none, count: 4)
      )
      let committedMarkdown = try #require(committedTable.markdown(lineEnding: "\n"))
      let body42 = "\(opening)\n\(committedMarkdown)\n\n\(closing)"
      let proseRange = (editor.string as NSString).range(of: closing)
      editor.setSelectedRange(proseRange)
      #expect(editor.selectedRange() == proseRange)
      try clickCell(row: 0, column: 0)
      _ = try await fieldEditor(show: "", in: window)
      try #require(window.makeFirstResponder(editor))
      #expect(
        editor.selectedRange() == proseRange,
        "Focusing the grid must not disturb the editor's prose selection"
      )
      try clickCell(row: 0, column: 0)
      let firstField = try await fieldEditor(show: "", in: window)
      try expectGridBoundedBeforeLaterProse(gridHost, in: editor, of: document)
      try Self.captureIfRequested(
        try #require(window.contentView), name: "inline-table-focused-footer-\(appearance.rawValue)"
      )
      append("42", to: firstField)
      #expect(firstField.string == "42")
      try #require(window.makeFirstResponder(editor))
      try await waitForBody(body42, in: state)

      enum CellExit { case escape, tab, clickAway }
      for exit in [CellExit.escape, .tab, .clickAway] {
        try #require(window.makeFirstResponder(editor))
        try await Self.settle(host)
        commands.undo()
        try await waitForBody(expectedBody, in: state)
        if exit == .tab {
          commands.redo()
          try await waitForBody(body42, in: state)
          try await Self.settle(host)
          commands.undo()
          try await waitForBody(expectedBody, in: state)
        }
        try await Self.settle(host)
        let revision = try #require(state.selectedNote?.revision)
        try clickCell(row: 0, column: 0)
        let repeated = try await fieldEditor(show: "", in: window)
        append("42", to: repeated)
        switch exit {
        case .escape:
          try Self.postKey("\u{1B}", code: 53, in: window)
        case .tab:
          try Self.postKey("\t", code: 48, in: window)
          _ = try await fieldEditor(show: "", in: window)
          #expect(state.selectedNote?.revision == revision)
          try #require(window.makeFirstResponder(editor))
        case .clickAway:
          let line = try lineRect(opening, in: editor, of: document)
          let target = CGPoint(x: line.midX, y: line.midY)
          _ = document.scrollToVisible(line)
          try await Self.settle(host)
          try #require(scrollView.documentVisibleRect.contains(target))
          let point = document.convert(target, to: nil)
          try Self.click(at: window.convertPoint(toScreen: point), in: window)
        }
        try await waitForBody(body42, in: state)
        try await Self.settle(host)
        #expect(window.firstResponder === editor)
        try await Task.sleep(for: .milliseconds(1_300))
        #expect(state.selectedNote?.revision == revision + 1)
        #expect(editor.string == body42)
      }

      editor.setSelectedRange(NSRange(location: 0, length: 0))
      try #require(commands.beginFocusedDictation())
      commands.updateFocusedDictation(provisionalText: "Temporary dictation")
      commands.cancelFocusedDictation()
      try await waitForBody(body42, in: state)
      let restoredDraftGrid = try await waitForGrid(in: document, host: host)
      #expect(restoredDraftGrid === gridHost)
      try await waitForCell("42", in: restoredDraftGrid, row: 0, column: 0)
      let prefix = "Prefix "
      try #require(window.makeFirstResponder(editor))
      editor.setSelectedRange(NSRange(location: 0, length: 0))
      editor.insertText(prefix, replacementRange: NSRange(location: 0, length: 0))
      try await waitForBody(prefix + body42, in: state)
      #expect(
        tableGrids(in: document).contains { $0 === gridHost },
        "A prose edit before the table must keep the mounted grid host"
      )
      try await waitForCell("42", in: gridHost, row: 0, column: 0)
      commands.undo()
      try await waitForBody(body42, in: state)
      #expect(
        tableGrids(in: document).contains { $0 === gridHost },
        "Restoring the prose must keep the mounted grid host"
      )
      try await waitForCell("42", in: gridHost, row: 0, column: 0)

      let table42Range = (body42 as NSString).range(of: committedMarkdown)
      try #require(table42Range.location != NSNotFound)
      let tableStart = table42Range.location
      let tableEnd = NSMaxRange(table42Range)
      let bodyText = body42 as NSString
      let duplicateBefore = bodyText.replacingCharacters(
        in: NSRange(location: tableStart, length: 0), with: tableMarkdown + "\n\n")
      let duplicateAfter = bodyText.replacingCharacters(
        in: NSRange(location: tableEnd, length: 0), with: "\n\n" + tableMarkdown)
      func mountedGrids(in document: NativeEditorDocumentView) -> [NSView] {
        tableGrids(in: document).filter { !$0.isHidden && $0.frame.width > 0 && $0.frame.height > 0 }
      }
      func waitForTwoGrids(
        in document: NativeEditorDocumentView, host: NSView
      ) async throws -> (dirty: NSView, copy: NSView) {
        for _ in 0..<40 {
          host.layoutSubtreeIfNeeded()
          let grids = mountedGrids(in: document)
          if let dirty = grids.first(where: { $0 === gridHost }),
            let copy = grids.first(where: { $0 !== dirty })
          {
            return (dirty, copy)
          }
          try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("The duplicate table never mounted alongside the original grid")
        throw CocoaError(.featureUnsupported)
      }
      func waitForSingleGrid(
        in document: NativeEditorDocumentView, host: NSView
      ) async throws -> NSView {
        for _ in 0..<40 {
          host.layoutSubtreeIfNeeded()
          let grids = mountedGrids(in: document)
          if grids.count == 1, let only = grids.first { return only }
          try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("The duplicate table's grid never unmounted")
        throw CocoaError(.featureUnsupported)
      }
      func expectDuplicateGrid(copyAbove: Bool) async throws {
        let grids = try await waitForTwoGrids(in: document, host: host)
        _ = grids.dirty.scrollToVisible(grids.dirty.bounds)
        try await waitForCell("42", in: grids.dirty, row: 0, column: 0)
        if copyAbove {
          #expect(
            grids.copy.frame.minY < grids.dirty.frame.minY,
            "The dirty grid followed the inserted copy instead of the original table"
          )
        } else {
          #expect(
            grids.dirty.frame.minY < grids.copy.frame.minY,
            "The dirty grid left the original table"
          )
        }
        _ = grids.copy.scrollToVisible(grids.copy.bounds)
        try await Self.settle(host)
        try clickCell(row: 0, column: 0, in: grids.copy)
        _ = try await fieldEditor(show: "", in: window)
      }
      func pasteCopy(_ markdown: String, at location: Int) throws {
        try #require(window.makeFirstResponder(editor))
        editor.breakUndoCoalescing()
        let insertion = NSRange(location: location, length: 0)
        editor.setSelectedRange(insertion)
        try #require(editor.selectedRange() == insertion)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        try #require(pasteboard.setString(markdown, forType: .string))
        try #require(editor.readSelection(from: pasteboard))
        editor.breakUndoCoalescing()
      }
      func undoCopy() throws {
        try #require(window.makeFirstResponder(editor))
        try #require(commands.canPerformEditorHistoryCommand)
        let manager = try #require(editor.undoManager)
        try #require(commands.activeUndoManager === manager && manager.canUndo)
        commands.undo()
        try #require(editor.string == body42, "Native Undo must remove only the duplicate table")
      }

      try pasteCopy(tableMarkdown + "\n\n", at: tableStart)
      try await waitForBody(duplicateBefore, in: state)
      try await expectDuplicateGrid(copyAbove: true)
      #expect(state.selectedNote?.body == duplicateBefore)
      try undoCopy()
      try await waitForBody(body42, in: state)
      let afterLeadingCopyUndo = try await waitForSingleGrid(in: document, host: host)
      #expect(afterLeadingCopyUndo === gridHost)
      _ = gridHost.scrollToVisible(gridHost.bounds)
      try await waitForCell("42", in: gridHost, row: 0, column: 0)

      try pasteCopy("\n\n" + tableMarkdown, at: tableEnd)
      try await waitForBody(duplicateAfter, in: state)
      try await expectDuplicateGrid(copyAbove: false)
      #expect(state.selectedNote?.body == duplicateAfter)
      try undoCopy()
      try await waitForBody(body42, in: state)
      let afterTrailingCopyUndo = try await waitForSingleGrid(in: document, host: host)
      #expect(afterTrailingCopyUndo === gridHost)
      _ = gridHost.scrollToVisible(gridHost.bounds)
      try await waitForCell("42", in: gridHost, row: 0, column: 0)

      let editedTable = NoteMarkdownTable(
        headers: ["Column 1", "Column 2", "Column 3", "Column 4"],
        rows: [["42!", "7", "", ""], ["", "", "", ""]],
        alignments: Array(repeating: NoteMarkdownTable.Alignment.none, count: 4)
      )
      let editedMarkdown = try #require(editedTable.markdown(lineEnding: "\n"))
      let editedBody = "\(opening)\n\(editedMarkdown)\n\n\(closing)"

      try clickCell(row: 0, column: 0)
      let resumedField = try await fieldEditor(show: "42", in: window)
      #expect(resumedField.string == "42")
      try Self.postKey("\t", code: 48, in: window)
      let secondField = try await fieldEditor(show: "", in: window)
      append("7", to: secondField)
      #expect(secondField.string == "7")
      try Self.postKey("\t", code: 48, modifiers: [.shift], in: window)
      let returnedField = try await fieldEditor(show: "42", in: window)
      try await Self.settle(host)
      #expect(
        Data((state.selectedNote?.body ?? "").utf8) == Data(body42.utf8),
        "Switching cells inside one edit session must not write the note"
      )
      append("!", to: returnedField)
      #expect(returnedField.string == "42!")
      try Self.postKey("\r", code: 36, in: window)
      _ = try await fieldEditor(show: "", in: window)
      try await Self.settle(host)
      #expect(
        Data((state.selectedNote?.body ?? "").utf8) == Data(body42.utf8),
        "Moving to the next row must not write the note"
      )
      try #require(window.makeFirstResponder(editor))
      try await waitForBody(editedBody, in: state)
      #expect(
        Data((state.workspace.notes.first { $0.id == neighbor.id }?.body ?? "").utf8) == neighborBytes,
        "Editing the table changed its neighboring note"
      )
      let appliedGrid = try await waitForGrid(in: document, host: host)
      try await waitForCell("42!", in: appliedGrid, row: 0, column: 0)
      try await waitForCell("7", in: appliedGrid, row: 0, column: 1)
      for column in 1...4 {
        #expect(headerField(in: appliedGrid, column: column) != nil,
          "Committing the table lost header field \(column)")
      }

      try #require(window.makeFirstResponder(editor))
      commands.undo()
      try await waitForBody(body42, in: state)
      commands.redo()
      try await waitForBody(editedBody, in: state)

      let gridBeforeAdd = try await waitForGrid(in: document, host: host)
      try #require(Self.performChartAction("Add Column", in: gridBeforeAdd))
      let expanded = try #require(InlineNoteTableEdit.insertingColumn(
        in: editedTable, at: 4, title: "Column 5"))
      let expandedMarkdown = try #require(expanded.markdown(lineEnding: "\n"))
      try await waitForBody("\(opening)\n\(expandedMarkdown)\n\n\(closing)", in: state)
      let gridAfterAdd = try await waitForGrid(in: document, host: host)
      try await waitForCell("", in: gridAfterAdd, row: 0, column: 4)
      #expect(headerField(in: gridAfterAdd, column: 5) != nil)
      commands.undo()
      try await waitForBody(editedBody, in: state)

      try await state.flushPendingPersistenceForAgent()
      let reopened = AppState(store: store)
      await reopened.waitUntilInitialLoad()
      let reopenedBody = try #require(reopened.selectedNote?.body)
      #expect(Data(reopenedBody.utf8) == Data(editedBody.utf8))
      let reopenedTable = try #require(
        NoteMarkdownTable.blocks(in: reopenedBody).first,
        "The reopened note lost its Markdown table block"
      )
      #expect(reopenedTable.table.headers.count == 4)
      #expect(reopenedTable.table.rows.count == 2)
      #expect(reopenedTable.table.rows.first == ["42!", "7", "", ""])
      #expect(reopenedTable.table.rows.last == ["", "", "", ""])
      #expect(
        Data((reopened.workspace.notes.first { $0.id == neighbor.id }?.body ?? "").utf8) == neighborBytes
      )

      let reopenedRuntime = DictationRuntime(
        appState: reopened, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let reopenedCommands = EditorCommands()
      let reopenedHost = NSHostingView(rootView: FleckThemeTestRoot(state: reopened) {
        NotesPanel(dictationRuntime: reopenedRuntime, sizing: .container, editorCommands: reopenedCommands)
      })
      let reopenedWindow = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 460, height: 436),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
      )
      reopenedWindow.isReleasedWhenClosed = false
      reopenedWindow.appearance = NSAppearance(named: appearance == .light ? .aqua : .darkAqua)
      reopenedWindow.contentView = reopenedHost
      reopenedWindow.center()
      defer {
        reopenedWindow.contentView = nil
        reopenedWindow.close()
      }
      try await Self.awaitKeyWindow(reopenedWindow)
      for _ in 0..<20 {
        reopenedHost.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(10))
      }
      var restoredEditor: NSTextView?
      for _ in 0..<40 where restoredEditor == nil {
        reopenedHost.layoutSubtreeIfNeeded()
        if let textView = reopenedCommands.textView, textView.window === reopenedWindow,
          !textView.string.isEmpty
        {
          restoredEditor = textView
        } else {
          try await Task.sleep(for: .milliseconds(25))
        }
      }
      let reopenedEditor = try #require(
        restoredEditor, "The reopened NotesPanel never showed its editor"
      )
      let reopenedDocument = try #require(reopenedEditor.superview as? NativeEditorDocumentView)
      let restoredGrid = try await waitForGrid(in: reopenedDocument, host: reopenedHost)
      try await Self.settle(reopenedHost)
      try Self.captureIfRequested(
        try #require(reopenedWindow.contentView), name: "inline-table-reopened-\(appearance.rawValue)"
      )
      let restoredScroll = try #require(reopenedEditor.enclosingScrollView)
      #expect(
        restoredScroll.documentVisibleRect.intersects(restoredGrid.frame),
        "The reopened grid must be inside the editor viewport"
      )
      for column in 1...4 {
        #expect(headerField(in: restoredGrid, column: column) != nil,
          "The reopened grid lost header field \(column)")
      }
      try await waitForCell("42!", in: restoredGrid, row: 0, column: 0)
      try await waitForCell("7", in: restoredGrid, row: 0, column: 1)
      try expectGridBoundedBeforeLaterProse(restoredGrid, in: reopenedEditor, of: reopenedDocument)
      #expect(Data((reopened.selectedNote?.body ?? "").utf8) == Data(editedBody.utf8))
      await reopenedRuntime.shutdown()
      await runtime.shutdown()
    }

    enum AgentTableSave: String, CaseIterable, Sendable {
      case lineAboveAndRow, bothSides, removedRow, insertedRow, otherRow, otherRowInPlace
      case sameCell, sameRow, lineAbove, untouchedCell
    }

    @Test(.serialized, arguments: AgentTableSave.allCases, [false, true])
    func agentSavesKeepTheCellBeingEdited(_ save: AgentTableSave, afterTab: Bool) async throws {
      if save == .untouchedCell, afterTab { return }
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let source = [
        "Plans for the autumn meetup", "",
        "| Task | Owner |", "| --- | --- |",
        "| Draft the outline | Ana |", "| Review the budget | Ben |",
        "| Book the venue | Cam |", "| Send invitations | Dee |",
        "", "Everything after the table",
      ]
      let note = Note(title: "Agent table", body: source.joined(separator: "\n"))
      var preferences = Self.graphitePreferences
      preferences.theme = .dark
      let store = LocalStore(rootURL: root)
      try await store.save(
        workspace: Workspace(notes: [note], selectedNoteID: note.id, folders: []),
        preferences: preferences
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
      })
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 686, height: 436),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
      )
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .darkAqua)
      window.contentView = host
      window.center()
      defer {
        window.contentView = nil
        window.close()
        NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX)
      }
      try await Self.awaitKeyWindow(window)
      let editor = try await Self.waitForEditor(commands, in: window, host: host, body: note.body)
      try await Self.settle(host)

      func cellField(showing text: String) async throws -> NSTextView {
        for _ in 0..<40 {
          if let field = window.firstResponder as? NSTextView, field !== editor, field.string == text {
            return field
          }
          try await Task.sleep(for: .milliseconds(25))
        }
        let shown = (window.firstResponder as? NSTextView)?.string ?? "nothing"
        Issue.record("\(save.rawValue): expected an open cell showing \(text), found \(shown)")
        throw CocoaError(.featureUnsupported)
      }
      func type(_ text: String, in field: NSTextView) {
        let end = NSRange(location: field.string.utf16.count, length: 0)
        field.setSelectedRange(end)
        field.insertText(text, replacementRange: end)
      }

      let original = "Review the budget"
      var cell: NSObject?
      for _ in 0..<40 where cell == nil {
        cell = Self.accessibilityElements(in: host).first {
          Self.accessibilityString($0, property: "accessibilityLabel")?
            .lowercased().hasPrefix("row 2, column 1") == true
        }
        if cell == nil { try await Task.sleep(for: .milliseconds(25)) }
      }
      let shownCell = try #require(cell)
      let frameValue = shownCell.value(forKey: "accessibilityFrame") as? NSValue
      let frame = try #require(frameValue?.rectValue)
      try Self.click(at: CGPoint(x: frame.midX, y: frame.midY), in: window)
      let field = try await cellField(showing: original)
      if save != .untouchedCell { type("!", in: field) }
      if afterTab {
        try Self.postKey("\t", code: 48, in: window)
        _ = try await cellField(showing: "Ben")
        try #require(state.selectedNote?.body == note.body)
      }

      var saved = source
      switch save {
      case .otherRow, .otherRowInPlace: saved[6] = "| Agent venue | Cam |"
      case .sameCell, .untouchedCell: saved[5] = "| Agent budget | Ben |"
      case .sameRow: saved[5] = "| Review the budget | Agent owner |"
      case .lineAbove: saved[0] = "Agent plans"
      case .lineAboveAndRow:
        saved[0] = "Agent plans"
        saved[6] = "| Agent venue | Cam |"
      case .bothSides:
        saved[0] = "Agent plans"
        saved[9] = "Agent ending"
      case .removedRow: saved.remove(at: 5)
      case .insertedRow: saved.insert("| Agent task | Eve |", at: 5)
      }
      let savedBody = saved.joined(separator: "\n")
      try await state.flushPendingPersistenceForAgentWrite()
      let current = try #require(state.selectedNote)
      try #require(current.body == note.body)
      var next = state.workspace
      if save == .otherRowInPlace {
        try #require(next.updateContent(id: note.id, body: savedBody, rtf: nil) == .changed)
      } else {
        let currentLines = current.body.components(separatedBy: "\n")
        let draft = try AgentNoteMutationEngine.replaceLines(
          in: current.body, startLine: 1, endLine: currentLines.count,
          expectedTextSHA256: SHA256.hash(data: Data(current.body.utf8))
            .map { String(format: "%02x", $0) }.joined(),
          replacement: savedBody
        )
        let changed = try AgentRichTextMutator.applying(
          draft, operation: .replaceLines, to: current, preferences: state.preferences)
        try #require(
          next.updateContent(id: note.id, body: changed.body, rtf: changed.richTextRTF) == .changed)
      }
      let revision = try #require(next.notes.first { $0.id == note.id }?.revision)
      try state.commitAgentWorkspace(
        next, expectedGeneration: state.persistenceGeneration,
        commitProof: AgentWorkspaceCommitProof(
          changeID: UUID(), noteID: note.id, resultingRevision: revision,
          bodySHA256: SHA256.hash(data: Data(savedBody.utf8))
            .map { String(format: "%02x", $0) }.joined(),
          actor: .localUser, operationID: UUID(), expiresAt: Date().addingTimeInterval(600)
        )
      )

      let typed = afterTab ? "Review the budget!" : "Review the budget!?"
      if save == .untouchedCell {
        _ = try await cellField(showing: "Agent budget")
      } else if afterTab {
        _ = try await cellField(showing: save == .sameRow ? "Agent owner" : "Ben")
      } else {
        try await Self.settle(host)
        type("?", in: try await cellField(showing: "Review the budget!"))
      }
      try Self.postKey("\u{1B}", code: 53, in: window)

      var expected = saved
      switch save {
      case .untouchedCell: break
      case .sameRow: expected[5] = "| \(typed) | Agent owner |"
      case .removedRow: expected.insert("| \(typed) | Ben |", at: 5)
      case .insertedRow: expected[6] = "| \(typed) | Ben |"
      default: expected[5] = "| \(typed) | Ben |"
      }
      let expectedBody = expected.joined(separator: "\n")
      for _ in 0..<60 where state.selectedNote?.body != expectedBody {
        try await Task.sleep(for: .milliseconds(25))
      }
      #expect(state.selectedNote?.body == expectedBody)
      try await Task.sleep(for: .milliseconds(1_300))
      #expect(state.selectedNote?.body == expectedBody)
      #expect(editor.string == expectedBody)
      try await state.flushPendingPersistenceForAgentWrite()
      let stored = try await store.loadSnapshot().workspace.notes.first { $0.id == note.id }
      #expect(stored?.body == expectedBody)
      if save != .untouchedCell, save != .removedRow || afterTab {
        #expect(state.selectedNote?.revision == revision + 1)
        commands.undo()
        for _ in 0..<40 where state.selectedNote?.body != savedBody {
          try await Task.sleep(for: .milliseconds(25))
        }
        #expect(state.selectedNote?.body == savedBody)
      }
      await runtime.shutdown()
    }

    @Test(arguments: [AppTheme.dark, AppTheme.light])
    func savedInlineChartStaysInItsOwnNoteWithoutTools(_ appearance: AppTheme) async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let table = NoteMarkdownTable(
        headers: ["Week", "Replies"], rows: [["Nov 4", "6"], ["Nov 4", "-9"], ["Nov 18", "0"]],
        alignments: [.none, .trailing]
      )
      let chart = NoteTableChartSpec(
        kind: appearance == .dark ? .bar : .line,
        title: "Replies by week", categoryHeader: "Week", valueHeader: "Replies"
      )
      let marker = try #require(chart.markdownMarker())
      let source = "Synthetic overview\n\n" + (try #require(table.markdown(lineEnding: "\n")))
        + "\n\n" + marker + "\n\nSynthetic ending\n\n<!-- synthetic unrelated comment -->\n\n```\n"
        + marker + "\n```"
      let visibleText = ["Synthetic ending", "<!-- synthetic unrelated comment -->", marker]
      let bytes = Data(source.utf8)
      let note = Note(title: "Weekly newsletter", body: source)
      let neighbor = Note(title: "Other note", body: "Keep this note unchanged.")
      var preferences = Self.graphitePreferences
      preferences.theme = appearance
      let store = LocalStore(rootURL: root)
      try await store.save(
        workspace: Workspace(notes: [note, neighbor], selectedNoteID: note.id, folders: []),
        preferences: preferences
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      defer { NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX) }

      func openNotes(
        width: CGFloat, state: AppState, runtime: DictationRuntime, commands: EditorCommands
      ) async throws -> (NSWindow, NSView) {
        let window = NSWindow(
          contentRect: NSRect(x: 0, y: 0, width: width, height: 436),
          styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance == .light ? .aqua : .darkAqua)
        let host = NSHostingView(rootView: AnyView(FleckThemeTestRoot(state: state) {
          NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
        }))
        window.contentView = host
        window.center()
        try await Self.awaitKeyWindow(window)
        for _ in 0..<20 {
          host.layoutSubtreeIfNeeded()
          try await Task.sleep(for: .milliseconds(10))
        }
        return (window, host)
      }

      func bodyBytes(_ note: Note?) -> Data { Data((note?.body ?? "").utf8) }

      func lineRect(_ range: NSRange, in editor: NSTextView, of document: NSView) throws -> CGRect {
        try #require(range.location != NSNotFound)
        let manager = try #require(editor.layoutManager)
        manager.ensureLayout(for: try #require(editor.textContainer))
        let glyph = manager.glyphIndexForCharacter(at: range.location)
        let fragment = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return editor.convert(
          fragment.offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y),
          to: document
        )
      }

      for width in [CGFloat(686), CGFloat(460)] {
        let (window, host) = try await openNotes(
          width: width, state: state, runtime: runtime, commands: commands
        )
        defer {
          window.contentView = nil
          window.close()
        }
        let editor = try await Self.waitForEditor(
          commands, in: window, host: host, body: source
        )
        let document = try #require(editor.superview as? NativeEditorDocumentView)
        #expect(window.childWindows?.isEmpty ?? true)
        let card = try await Self.waitForInlineChart(in: document, host: host)
        #expect(Self.inlineChartHosts(in: document).count == 1)
        #expect(card.isDescendant(of: document) && card !== document)
        #expect(card.frame.height >= 120)
        #expect(card.frame.width <= document.bounds.width + 0.5)
        #expect(!Self.accessibilityElements(in: card, label: chart.title).isEmpty)
        #expect(Self.hasChartAction("Show Data", in: card))
        #expect(!Self.hasChartAction("Hide Data", in: card))
        #expect(Self.hasChartAction("Edit Chart…", in: card))

        let text = source as NSString
        let tableRect = try lineRect(text.range(of: "| Nov 18 | 0 |"), in: editor, of: document)
        let markerRect = try lineRect(text.range(of: marker), in: editor, of: document)
        let proseRect = try lineRect(text.range(of: "Synthetic ending"), in: editor, of: document)
        #expect(card.frame.minY > tableRect.minY, "The saved chart should sit below its table")
        #expect(card.frame.minY >= markerRect.minY - 1 && card.frame.maxY <= markerRect.maxY + 1)
        #expect(card.frame.maxY <= proseRect.minY + 1, "The saved chart should precede the prose")
        try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: visibleText)

        _ = card.scrollToVisible(card.bounds)
        try await Self.settle(host)
        let scrollView = try #require(editor.enclosingScrollView)
        #expect(scrollView.documentVisibleRect.intersects(card.frame))
        if width == 686, try Self.evidenceDirectory() != nil {
          try await Self.captureCompositedWindow(
            window, name: "inline-chart-window-\(appearance.rawValue)-\(Int(width))"
          )
        }
        try Self.captureIfRequested(card, name: "inline-chart-\(appearance.rawValue)-\(Int(width))")
        try #require(Self.performChartAction("Show Data", in: card))
        try await Self.settle(host)
        #expect(Self.hasChartAction("Hide Data", in: card))
        #expect(!Self.hasChartAction("Show Data", in: card))
        #expect(!Self.accessibilityElements(in: card, label: "Row 1, Replies: 6").isEmpty)
        #expect(!Self.accessibilityElements(in: card, label: "Row 2, Replies: -9").isEmpty)
        #expect(!Self.accessibilityElements(in: card, label: "Row 3, Replies: 0").isEmpty)
        try Self.captureIfRequested(
          card, name: "inline-chart-\(appearance.rawValue)-\(Int(width))-data"
        )
        #expect(bodyBytes(state.selectedNote) == bytes)
        try #require(Self.performChartAction("Hide Data", in: card))
        try await Self.settle(host)
        #expect(Self.hasChartAction("Show Data", in: card))
        #expect(Self.accessibilityElements(in: card, label: "Row 1, Replies: 6").isEmpty)
        #expect(bodyBytes(state.selectedNote) == bytes)

        state.select(neighbor.id)
        let switchedEditor = try await Self.waitForEditor(
          commands, in: window, host: host, body: neighbor.body
        )
        let switchedDocument = try #require(switchedEditor.superview as? NativeEditorDocumentView)
        for _ in 0..<40 where !Self.inlineChartHosts(in: switchedDocument).isEmpty {
          host.layoutSubtreeIfNeeded()
          try await Task.sleep(for: .milliseconds(20))
        }
        #expect(Self.inlineChartHosts(in: switchedDocument).isEmpty,
          "The neighbor note kept the other note's chart card")
        #expect(Self.accessibilityElements(in: switchedDocument, label: chart.title).isEmpty)
        #expect(!Self.hasChartAction("Show Data", in: switchedDocument))
        #expect(!Self.hasChartAction("Edit Chart…", in: switchedDocument))
        let neighborNote = state.workspace.notes.first { $0.id == neighbor.id }
        let storedNote = state.workspace.notes.first { $0.id == note.id }
        #expect(neighborNote?.body == neighbor.body)
        #expect(bodyBytes(storedNote) == bytes)

        state.select(note.id)
        let restoredEditor = try await Self.waitForEditor(
          commands, in: window, host: host, body: source
        )
        let restoredDocument = try #require(restoredEditor.superview as? NativeEditorDocumentView)
        let restoredCard = try await Self.waitForInlineChart(in: restoredDocument, host: host)
        #expect(!Self.accessibilityElements(in: restoredCard, label: chart.title).isEmpty)
        #expect(Self.hasChartAction("Show Data", in: restoredCard))
        #expect(!Self.hasChartAction("Hide Data", in: restoredCard))
        #expect(window.childWindows?.isEmpty ?? true)
        #expect(bodyBytes(state.selectedNote) == bytes)
      }

      try await state.flushPendingPersistenceForAgent()
      let reopened = AppState(store: store)
      await reopened.waitUntilInitialLoad()
      #expect(reopened.selectedNote?.id == note.id)
      #expect(bodyBytes(reopened.selectedNote) == bytes)
      let reopenedRuntime = DictationRuntime(
        appState: reopened, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let reopenedCommands = EditorCommands()
      let (window, host) = try await openNotes(
        width: 460, state: reopened, runtime: reopenedRuntime, commands: reopenedCommands
      )
      defer {
        window.contentView = nil
        window.close()
      }
      let editor = try await Self.waitForEditor(
        reopenedCommands, in: window, host: host, body: source
      )
      let document = try #require(editor.superview as? NativeEditorDocumentView)
      let card = try await Self.waitForInlineChart(in: document, host: host)
      #expect(!Self.accessibilityElements(in: card, label: chart.title).isEmpty)
      #expect(Self.hasChartAction("Show Data", in: card))
      #expect(!Self.hasChartAction("Hide Data", in: card))
      #expect(Self.accessibilityElements(in: card, label: "Row 1, Replies: 6").isEmpty)
      #expect(window.childWindows?.isEmpty ?? true)
      #expect(bodyBytes(reopened.selectedNote) == bytes)
      try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: visibleText)
      await reopenedRuntime.shutdown()
      await runtime.shutdown()
    }

    @Test func insertedInlineChartHidesItsMetadataThroughTypingUndoAndReopen() async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let table = NoteMarkdownTable(
        headers: ["Week", "Replies"], rows: [["Nov 4", "6"], ["Nov 11", "-9"], ["Nov 18", "0"]],
        alignments: [.none, .trailing]
      )
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies by week", categoryHeader: "Week", valueHeader: "Replies"
      )
      let marker = try #require(chart.markdownMarker())
      let source = "Synthetic overview\n\n" + (try #require(table.markdown(lineEnding: "\n")))
      let charted = source + "\n\n" + marker
      let typed = charted + "\nNext"
      let note = Note(title: "Weekly newsletter", body: source)
      let store = LocalStore(rootURL: root)
      try await store.save(
        workspace: Workspace(notes: [note], selectedNoteID: note.id, folders: []),
        preferences: Self.graphitePreferences
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      defer { NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX) }

      func openNotes(_ state: AppState, _ runtime: DictationRuntime, _ commands: EditorCommands)
        async throws -> (NSWindow, NSView)
      {
        let host = NSHostingView(rootView: AnyView(FleckThemeTestRoot(state: state) {
          NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
        }))
        let window = NSWindow(
          contentRect: NSRect(x: 0, y: 0, width: 686, height: 436),
          styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.center()
        try await Self.awaitKeyWindow(window)
        for _ in 0..<20 {
          host.layoutSubtreeIfNeeded()
          try await Task.sleep(for: .milliseconds(10))
        }
        return (window, host)
      }

      func waitForText(_ expected: String, in editor: NSTextView, host: NSView) async throws {
        for _ in 0..<40 where !(editor.string == expected && state.selectedNote?.body == expected) {
          host.layoutSubtreeIfNeeded()
          try await Task.sleep(for: .milliseconds(20))
        }
        #expect(Data(editor.string.utf8) == Data(expected.utf8))
        let storedBody = state.selectedNote?.body ?? ""
        #expect(Data(storedBody.utf8) == Data(expected.utf8))
      }

      do {
        let (window, host) = try await openNotes(state, runtime, commands)
        defer {
          window.contentView = nil
          window.close()
        }
        let editor = try await Self.waitForEditor(commands, in: window, host: host, body: source)
        let document = try #require(editor.superview as? NativeEditorDocumentView)
        try await Self.settle(host)
        try #require(window.makeFirstResponder(editor))
        editor.setSelectedRange(NSRange(location: (source as NSString).range(of: "Week").location, length: 0))
        try await Self.settle(host)
        let selected = try #require(state.selectedNote)
        let target = try #require(
          EditorNoteDataTarget(action: .chart, note: selected, commands: commands)
        )
        #expect(target.applyChart(chart, note: state.selectedNote, commands: commands))
        let history = try #require(editor.undoManager)
        let boundary = try #require(NSEvent.otherEvent(
          with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
          windowNumber: window.windowNumber, context: nil, subtype: 0, data1: 0, data2: 0
        ))
        NSApp.postEvent(boundary, atStart: false)
        for _ in 0..<40 where history.groupingLevel > 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(history.groupingLevel == 0, "The insertion's event should close its undo group")
        try await Self.settle(host)
        try await waitForText(charted, in: editor, host: host)
        _ = try await Self.waitForInlineChart(in: document, host: host)
        try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: ["Synthetic overview"])

        let markerRange = (charted as NSString).range(of: marker)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.setSelectedRange(NSRange(location: markerRange.location, length: 0))
        #expect(editor.selectedRange() == NSRange(location: NSMaxRange(markerRange), length: 0))
        editor.setSelectedRange(NSRange(location: markerRange.location + 4, length: 0))
        #expect(editor.selectedRange() == NSRange(location: markerRange.location - 2, length: 0))

        editor.setSelectedRange(NSRange(location: NSMaxRange(markerRange), length: 0))
        for character in "Next" {
          try Self.postKey(String(character), code: 0, in: window)
        }
        try await waitForText(typed, in: editor, host: host)
        _ = try await Self.waitForInlineChart(in: document, host: host)
        #expect(Self.inlineChartHosts(in: document).count == 1)
        #expect(NoteMarkdownTable.blocks(in: editor.string).first?.chart == chart)
        try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: ["Synthetic overview", "Next"])

        history.undo()
        try await waitForText(charted, in: editor, host: host)
        _ = try await Self.waitForInlineChart(in: document, host: host)
        try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: ["Synthetic overview"])
        #expect(history.undoActionName == "Insert Chart")
        history.undo()
        try await waitForText(source, in: editor, host: host)
        for _ in 0..<40 where !Self.inlineChartHosts(in: document).isEmpty {
          host.layoutSubtreeIfNeeded()
          try await Task.sleep(for: .milliseconds(20))
        }
        #expect(Self.inlineChartHosts(in: document).isEmpty)
        history.redo()
        try await waitForText(charted, in: editor, host: host)
        _ = try await Self.waitForInlineChart(in: document, host: host)
        try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: ["Synthetic overview"])
        if try Self.evidenceDirectory() != nil {
          try await Self.captureCompositedWindow(window, name: "inline-chart-metadata-hidden-inserted")
        }

        let markerEnd = NSMaxRange(markerRange)
        editor.setSelectedRange(NSRange(location: markerEnd - 1, length: 1))
        #expect(editor.selectedRange() == NSRange(location: markerEnd, length: 0))
        editor.deleteBackward(nil)
        #expect(Data(editor.string.utf8) == Data(charted.utf8), "Backspace below the chart must not edit its metadata")
        editor.insertText("X", replacementRange: NSRange(location: markerRange.location, length: 0))
        #expect(Data(editor.string.utf8) == Data(charted.utf8), "Text joined before the marker must be refused")

        let storage = try #require(editor.textStorage)
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: charted)
        try await Self.settle(host)
        try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: ["Synthetic overview"])

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("FleckChartMetadata-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let pasteEditor = try #require(editor as? ListAwareTextView)
        editor.setSelectedRange(NSRange(location: markerEnd, length: 0))
        let priorUndo = history.undoActionName
        pasteboard.clearContents()
        pasteboard.setData(Data([0]), forType: .png)
        pasteEditor.pasteMatchedStyle(from: pasteboard)
        #expect(Data(editor.string.utf8) == Data(charted.utf8))
        #expect(history.undoActionName == priorUndo)
        pasteboard.clearContents()
        pasteboard.setString("Pasted", forType: .string)
        pasteEditor.pasteMatchedStyle(from: pasteboard)
        try await waitForText(charted + "\nPasted", in: editor, host: host)
        _ = try await Self.waitForInlineChart(in: document, host: host)
        try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: ["Synthetic overview", "Pasted"])
        NSApp.postEvent(boundary, atStart: false)
        for _ in 0..<40 where history.groupingLevel > 0 { try await Task.sleep(for: .milliseconds(20)) }
        history.undo()
        try await waitForText(charted, in: editor, host: host)

        _ = try await Self.waitForInlineChart(in: document, host: host)
        let richPaste = NSAttributedString(string: "Rich", attributes: [.underlineStyle: 1])
        let richData = try richPaste.data(
          from: NSRange(location: 0, length: richPaste.length),
          documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        pasteboard.declareTypes([.string, .rtf], owner: nil)
        try #require(pasteboard.setString("Pasted", forType: .string))
        try #require(pasteboard.setData(richData, forType: .rtf))
        editor.setSelectedRange(NSRange(location: markerEnd, length: 0))
        #expect(pasteEditor.readSelection(from: pasteboard, type: .string))
        try await waitForText(charted + "\nPasted", in: editor, host: host)
        NSApp.postEvent(boundary, atStart: false)
        for _ in 0..<40 where history.groupingLevel > 0 { try await Task.sleep(for: .milliseconds(20)) }
        history.undo()
        try await waitForText(charted, in: editor, host: host)

        _ = try await Self.waitForInlineChart(in: document, host: host)
        editor.setSelectedRange(NSRange(location: markerEnd, length: 0))
        #expect(pasteEditor.readSelection(from: pasteboard, type: .rtf))
        try await waitForText(charted + "\nRich", in: editor, host: host)
        #expect(storage.attribute(.underlineStyle, at: markerEnd + 1, effectiveRange: nil) as? Int == 1)
        NSApp.postEvent(boundary, atStart: false)
        for _ in 0..<40 where history.groupingLevel > 0 { try await Task.sleep(for: .milliseconds(20)) }
        history.undo()
        try await waitForText(charted, in: editor, host: host)

        _ = try await Self.waitForInlineChart(in: document, host: host)
        let pixel = try #require(Data(
          base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNgAAAAAgABSK+kcQAAAABJRU5ErkJggg=="
        ))
        let wrapper = FileWrapper(regularFileWithContents: pixel)
        wrapper.preferredFilename = "pixel.png"
        let attachment = NSTextAttachment()
        attachment.fileWrapper = wrapper
        let attached = NSAttributedString(attachment: attachment)
        let rtfd = NSAttributedString.DocumentType.rtfd
        let attachmentData = try attached.data(
          from: NSRange(location: 0, length: attached.length), documentAttributes: [.documentType: rtfd]
        )
        let decoded = try NSAttributedString(
          data: attachmentData, options: [.documentType: rtfd], documentAttributes: nil
        )
        try #require(decoded.length == 1)
        try #require(decoded.attribute(.attachment, at: 0, effectiveRange: nil) is NSTextAttachment)
        pasteboard.declareTypes([.rtfd], owner: nil)
        try #require(pasteboard.setData(attachmentData, forType: .rtfd))
        editor.setSelectedRange(NSRange(location: markerEnd, length: 0))
        _ = pasteEditor.readSelection(from: pasteboard, type: .rtfd)
        try await waitForText(charted, in: editor, host: host)

        _ = try await Self.waitForInlineChart(in: document, host: host)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        try #require(commands.beginFocusedDictation())
        commands.updateFocusedDictation(provisionalText: "Draft ")
        #expect(editor.string == "Draft " + charted)
        try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: ["Synthetic overview"])
        commands.cancelFocusedDictation()
        try await waitForText(charted, in: editor, host: host)
        _ = try await Self.waitForInlineChart(in: document, host: host)
        editor.setSelectedRange(NSRange(location: markerEnd, length: 0))
        try #require(commands.beginFocusedDictation())
        commands.updateFocusedDictation(provisionalText: "Spok")
        try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: ["Spok"])
        let captureID = UUID()
        let commit = try #require(runtime.coordinator.commitFocusedDictation(captureID, commands, "Spoken"))
        let persisted = try await state.flushFocusedDictationSave(captureID: captureID)
        let didPersist = try #require(runtime.coordinator.focusedDictationDidPersist)
        didPersist(persisted.captureID)
        commands.finalizeCommittedFocusedDictation(commit)
        #expect(pasteEditor.hasDictationMarker(id: captureID, undo: true))
        try await waitForText(charted + "\nSpoken", in: editor, host: host)
        _ = try await Self.waitForInlineChart(in: document, host: host)
        try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: ["Synthetic overview", "Spoken"])
        history.undo()
        try await waitForText(charted, in: editor, host: host)
        _ = try await Self.waitForInlineChart(in: document, host: host)
        try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: ["Synthetic overview"])
      }

      try await state.flushPendingPersistenceForAgent()
      let reopened = AppState(store: store)
      await reopened.waitUntilInitialLoad()
      let reopenedBody = reopened.selectedNote?.body ?? ""
      #expect(Data(reopenedBody.utf8) == Data(charted.utf8))
      let reopenedRuntime = DictationRuntime(
        appState: reopened, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let reopenedCommands = EditorCommands()
      let (window, host) = try await openNotes(reopened, reopenedRuntime, reopenedCommands)
      defer {
        window.contentView = nil
        window.close()
      }
      let editor = try await Self.waitForEditor(reopenedCommands, in: window, host: host, body: charted)
      let document = try #require(editor.superview as? NativeEditorDocumentView)
      let reopenedCard = try await Self.waitForInlineChart(in: document, host: host)
      try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: ["Synthetic overview"])
      if try Self.evidenceDirectory() != nil {
        _ = reopenedCard.scrollToVisible(reopenedCard.bounds)
        try await Self.settle(host)
        try await Self.captureCompositedWindow(window, name: "inline-chart-metadata-hidden-reopened")
      }

      let reopenedMarker = (charted as NSString).range(of: marker)
      let reopenedHistory = try #require(editor.undoManager)
      #expect(window.makeFirstResponder(editor))
      let separator = NSRange(location: reopenedMarker.location - 1, length: 0)
      let hiddenPartial = NSRange(location: reopenedMarker.location + 2, length: 1)
      editor.setSelectedRange(NSRange(location: 0, length: 0))
      editor.setSelectedRange(separator)
      #expect(editor.selectedRange() == NSRange(location: NSMaxRange(reopenedMarker), length: 0))
      editor.setSelectedRange(separator)
      #expect(editor.selectedRange() == NSRange(location: reopenedMarker.location - 2, length: 0))
      #expect(!editor.shouldChangeText(in: separator, replacementString: "x"))
      #expect(!editor.shouldChangeText(
        inRanges: [NSValue(range: hiddenPartial)], replacementStrings: ["x"]
      ))
      try await Self.settle(host)
      #expect(Data(editor.string.utf8) == Data(charted.utf8), "Edits to the blank line above a chart must be refused")
      #expect(!reopenedHistory.canUndo)
      reopenedHistory.undo()
      try await Self.settle(host)
      #expect(Data(editor.string.utf8) == Data(charted.utf8))
      #expect(Self.inlineChartHosts(in: document).count == 1)
      #expect(NoteMarkdownTable.blocks(in: editor.string).first?.chart == chart)
      #expect(NoteMarkdownTable.blocks(in: editor.string).first?.table == table)
      try Self.expectChartMetadataHidden(in: editor, marker: marker, visible: ["Synthetic overview"])
      try await reopened.flushPendingPersistenceForAgent()
      let reopenedAgain = AppState(store: store)
      await reopenedAgain.waitUntilInitialLoad()
      let reopenedAgainBody = reopenedAgain.selectedNote?.body ?? ""
      #expect(Data(reopenedAgainBody.utf8) == Data(charted.utf8))
      await reopenedRuntime.shutdown()
      await runtime.shutdown()
    }

    @Test func savedInlineChartRenamesThroughItsOwnCardAndUndoesOnce() async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let table = NoteMarkdownTable(
        headers: ["Week", "Replies"], rows: [["Nov 4", "6"], ["Nov 4", "-9"], ["Nov 18", "0"]],
        alignments: [.none, .trailing]
      )
      let chart = NoteTableChartSpec(
        kind: .bar, title: "Replies by week", categoryHeader: "Week", valueHeader: "Replies"
      )
      let tableMarkdown = try #require(table.markdown(lineEnding: "\n"))
      let marker = try #require(chart.markdownMarker())
      let source = ["Synthetic overview", tableMarkdown, marker, "Synthetic ending"].joined(separator: "\n\n")
      let bytes = Data(source.utf8)
      let note = Note(title: "Weekly newsletter", body: source)
      let store = LocalStore(rootURL: root)
      try await store.save(
        workspace: Workspace(notes: [note], selectedNoteID: note.id, folders: []),
        preferences: Self.graphitePreferences
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      defer { NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX) }
      let host = NSHostingView(rootView: AnyView(FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
      }))
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 686, height: 436),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .darkAqua)
      window.contentView = host
      window.center()
      defer {
        window.contentView = nil
        window.close()
      }
      try await Self.awaitKeyWindow(window)
      for _ in 0..<20 {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(10))
      }
      let editor = try await Self.waitForEditor(commands, in: window, host: host, body: source)
      let document = try #require(editor.superview as? NativeEditorDocumentView)
      let card = try await Self.waitForInlineChart(in: document, host: host)
      let prose = (source as NSString).range(of: "Synthetic overview")
      try #require(window.makeFirstResponder(editor))
      editor.setSelectedRange(prose)

      let visible = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
      try #require(Self.performChartAction("Edit Chart…", in: card))
      let panel = try await Self.visiblePopover(
        owning: window, previouslyVisible: visible, contains: "Chart title", includeOwner: false
      )
      #expect(panel !== window && panel.parent === window)
      let panelContent = try #require(panel.contentView)
      #expect(!Self.accessibilityElements(in: panelContent, label: "Edit Chart").isEmpty)
      for _ in 0..<40 where !panel.isKeyWindow {
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(panel.isKeyWindow)
      let field = try #require(
        Self.accessibilityElements(in: panelContent, label: "Chart title").first
      )
      let fieldFrame = try #require(
        (field.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue
      )
      try Self.click(at: CGPoint(x: fieldFrame.midX, y: fieldFrame.midY), in: panel)
      for _ in 0..<100 where NSApp.nextEvent(
        matching: [.leftMouseDown, .leftMouseUp], until: .distantPast, inMode: .default, dequeue: false
      ) != nil {
        try await Task.sleep(for: .milliseconds(20))
      }
      var fieldEditor: NSTextView?
      for _ in 0..<40 {
        if let current = panel.firstResponder as? NSTextView, current.isFieldEditor,
          current.string == chart.title
        {
          fieldEditor = current
          break
        }
        try await Task.sleep(for: .milliseconds(20))
      }
      let titleEditor = try #require(fieldEditor, "The card's chart title field never took focus")
      titleEditor.selectAll(nil)
      let newTitle = "Weekly replies"
      for character in newTitle {
        try Self.postKey(String(character), code: 0, in: panel)
      }
      for _ in 0..<40 where (panel.firstResponder as? NSTextView)?.string != newTitle {
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect((panel.firstResponder as? NSTextView)?.string == newTitle)
      try await Self.settle(panelContent)
      try Self.press("Apply", in: panelContent)

      let renamed = NoteTableChartSpec(
        kind: .bar, title: newTitle, categoryHeader: "Week", valueHeader: "Replies"
      )
      let renamedMarker = try #require(renamed.markdownMarker())
      let expected = ["Synthetic overview", tableMarkdown, renamedMarker, "Synthetic ending"].joined(separator: "\n\n")
      for _ in 0..<60 where state.selectedNote?.body != expected {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
      }
      let updated = try #require(
        state.selectedNote?.body, "The chart rename never reached the note"
      )
      #expect(Data(updated.utf8) == Data(expected.utf8))
      let block = try #require(NoteMarkdownTable.blocks(in: updated).first)
      #expect(block.table == table)
      #expect(block.chart == renamed)
      let markerRange = try #require(block.chartRange)
      #expect(
        (updated as NSString).substring(with: markerRange)
          == (try #require(renamed.markdownMarker()))
      )
      for _ in 0..<40 where !(window.childWindows ?? []).isEmpty || panel.isVisible {
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(window.childWindows?.isEmpty ?? true)
      #expect(!panel.isVisible)
      for _ in 0..<40 where !window.isKeyWindow {
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(window.isKeyWindow)
      let renamedEditor = try await Self.waitForEditor(
        commands, in: window, host: host, body: expected
      )
      #expect(renamedEditor.selectedRange() == prose)
      let renamedDocument = try #require(renamedEditor.superview as? NativeEditorDocumentView)
      let renamedCard = try await Self.waitForInlineChart(
        in: renamedDocument, host: host, title: newTitle
      )
      #expect(Self.accessibilityElements(in: renamedCard, label: chart.title).isEmpty)
      #expect(Self.hasChartAction("Show Data", in: renamedCard))

      try #require(window.makeFirstResponder(renamedEditor))
      commands.undo()
      for _ in 0..<60 where state.selectedNote?.body != source {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
      }
      #expect(Data((state.selectedNote?.body ?? "").utf8) == bytes)
      let undoneEditor = try await Self.waitForEditor(
        commands, in: window, host: host, body: source
      )
      #expect(undoneEditor.selectedRange() == prose)
      let undoneDocument = try #require(undoneEditor.superview as? NativeEditorDocumentView)
      let undoneCard = try await Self.waitForInlineChart(
        in: undoneDocument, host: host, title: chart.title
      )
      #expect(Self.accessibilityElements(in: undoneCard, label: newTitle).isEmpty)
      let grid = try #require(undoneDocument.subviews.first {
        $0.accessibilityIdentifier() == "FleckInlineNoteTable"
      })
      _ = grid.scrollToVisible(grid.bounds)
      try await Self.settle(host)
      let header = try #require(Self.accessibilityElements(in: grid, label: "Header 2, Replies").first)
      let headerFrame = try #require((header.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue)
      try Self.click(at: CGPoint(x: headerFrame.midX, y: headerFrame.midY), in: window)
      for _ in 0..<40 where (window.firstResponder as? NSTextView)?.isFieldEditor != true {
        try await Task.sleep(for: .milliseconds(20))
      }
      let cellEditor = try #require(window.firstResponder as? NSTextView)
      try #require(cellEditor.isFieldEditor)
      cellEditor.insertText("Responses", replacementRange: NSRange(location: 0, length: cellEditor.string.utf16.count))
      try #require(Self.performChartAction("Add Column", in: grid))
      for _ in 0..<40 where NoteMarkdownTable.blocks(in: state.selectedNote?.body ?? "")
        .first?.table.headers.count != 3 {
        try await Task.sleep(for: .milliseconds(25))
      }
      let expandedBlocks = NoteMarkdownTable.blocks(in: state.selectedNote?.body ?? "")
      let expanded = try #require(expandedBlocks.first)
      #expect(expanded.table.headers == ["Week", "Responses", "Column 3"])
      #expect(expanded.chart?.valueHeader == "Responses")
      await runtime.shutdown()
    }

    @Test func updateBannerUsesOneSessionAcrossNativeNotesAndSettings() async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let (workspace, note) = try Self.graphiteWorkspace()
      let store = LocalStore(rootURL: root)
      try await store.save(workspace: workspace, preferences: Self.graphitePreferences)
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let suite = "FleckTests.UpdateSurfaces.\(UUID())"
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      defaults.set("1.5.8", forKey: InstalledReleaseNotesHistory.key)
      let info = stableUpdateFixtureInfo()
      let identity = BuildIdentity(infoDictionary: info, bundleIdentifier: "com.harryjin.fleck")
      let checker = MockUpdateChecker()
      let updates = AppUpdateController(
        infoDictionary: info, bundleIdentifier: "com.harryjin.fleck",
        checkerFactory: { _, _ in checker },
        releaseNotes: {
          BundledReleaseNotes(version: $0, title: "A test release", bullets: [
            "Review what changed from the installed app.",
            "Release summaries are available offline.",
            "Nothing here fetches a new update.",
          ])
        }, defaults: defaults
      )
      let commands = EditorCommands()
      let notes = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
          .environment(\.appUpdateController, updates)
      })
      let settings = NSHostingView(rootView: SettingsView(
        runtime: runtime, buildIdentity: identity, updateController: updates
      )
      .environmentObject(state)
      .fleckTheme(state)
      .environment(\.openURL, OpenURLAction { _ in .discarded }))
      let notesWindow = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 686, height: 436),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
      )
      let settingsWindow = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 900, height: 628),
        styleMask: [.titled, .fullSizeContentView, .closable], backing: .buffered, defer: false
      )
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      notesWindow.contentView = notes
      settingsWindow.contentView = settings
      for window in [notesWindow, settingsWindow] {
        window.isReleasedWhenClosed = false
        window.center()
      }
      defer {
        NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX)
        for window in [notesWindow, settingsWindow] {
          window.contentView = nil
          window.close()
        }
      }
      func capture(_ view: NSView, _ name: String) throws {
        guard let folder = try Self.evidenceDirectory() else { return }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = try #require(bitmap.cgImage)
        try Self.writeCapture(image, in: folder, name: name)
      }

      try await Self.awaitKeyWindow(notesWindow)
      try await Self.settle(notes)
      let whatsNew = try await Self.visiblePopover(
        owning: notesWindow, previouslyVisible: [], contains: "What’s new in Fleck"
      )
      #expect(whatsNew === notesWindow)
      #expect(notesWindow.attachedSheet == nil)
      let whatsNewView = try #require(whatsNew.contentView)
      try capture(whatsNewView, "update-whats-new-offline")
      #expect(defaults.string(forKey: InstalledReleaseNotesHistory.key) == "1.5.9")
      #expect(checker.startCount == 0)
      try Self.press("Done", in: whatsNewView)
      try await Self.settle(notes)
      #expect(notesWindow.isVisible)
      #expect(notesWindow.attachedSheet == nil)
      #expect(Self.accessibilityElements(in: notes, label: "What’s new in Fleck").isEmpty)
      notesWindow.orderOut(nil)
      try await Self.awaitKeyWindow(notesWindow)
      try await Self.settle(notes)
      #expect(notesWindow.attachedSheet == nil)
      #expect(Self.accessibilityElements(in: notes, label: "What’s new in Fleck").isEmpty)
      let editor = try #require(commands.textView)
      #expect(editor.string.contains(note.body))
      try #require(notesWindow.makeFirstResponder(editor))
      updates.checkForUpdates()
      let summary = BundledReleaseNotes(version: "1.6.0", title: "A test release", bullets: ["This content is synthetic."])
      var choices: [Bool] = []
      checker.emit(.available(AppUpdateInformation(
        productVersion: "1.6.0", bundleVersion: "2.2.4", notes: summary
      )) { choices.append($0) })
      try await Self.settle(notes)
      #expect(notesWindow.firstResponder === editor)
      #expect(!Self.accessibilityElements(in: notes, label: "Review update").isEmpty)
      try capture(notes, "update-notes-dark-solid")
      state.updatePreferences { $0.theme = .light }
      try await Self.settle(notes)
      try capture(notes, "update-notes-light-solid")
      state.updatePreferences { $0.theme = .dark }

      try await Self.awaitKeyWindow(settingsWindow)
      try await Self.settle(settings)
      #expect(settingsWindow.attachedSheet == nil)
      #expect(!Self.accessibilityElements(in: settings, label: "Review update").isEmpty)
      try capture(settings, "update-settings-footer")
      settingsWindow.setContentSize(NSSize(width: 900, height: 760))
      runtime.requestSettings(.about)
      try await Self.settle(settings)
      for label in ["Review update", "Contact Support", "Send Feedback"] {
        #expect(!Self.accessibilityElements(in: settings, label: label).isEmpty, "\(label)")
      }
      try capture(settings, "update-settings-about")
      try Self.press("Read What’s New", in: settings)
      let aboutNotes = try await Self.visiblePopover(
        owning: settingsWindow, previouslyVisible: [], contains: "What’s new in Fleck", includeOwner: false
      )
      try Self.press("Done", in: try #require(aboutNotes.contentView))
      try await Self.settle(settings)
      #expect(settingsWindow.isVisible)
      #expect(settingsWindow.attachedSheet == nil)
      try Self.press("Review update", in: settings)
      let reviewWindow = try await Self.visiblePopover(
        owning: settingsWindow, previouslyVisible: [], contains: "Install Update", includeOwner: false
      )
      let sheet = try #require(reviewWindow.contentView)
      #expect(choices.isEmpty)
      try capture(sheet, "update-review")
      try #require(NSApp.keyWindow === reviewWindow)
      try Self.postKey("\u{1b}", code: 53, in: reviewWindow)
      try await Self.settle(settings)
      try await Self.settle(notes)
      #expect(choices == [false])
      #expect(checker.startCount == 1)
      #expect(Self.accessibilityElements(in: notes, label: "Review update").isEmpty)
      #expect(Self.accessibilityElements(in: settings, label: "Review update").isEmpty)
      #expect(settingsWindow.attachedSheet == nil)
    }

    @Test func whatsNewKeepsDoneReachableAtMinimumNotesSize() async throws {
      let size = MenuPanelResizeGeometry.minimumContentSize
      let summary = try #require(BundledReleaseNotes(version: "1.13.2", title: "Make Notes your own", bullets: [
        "Choose a local background for Notes and set its opacity independently of the window style.",
        "Paste a copied image from Finder into a note instead of getting its file icon.",
        "Usage reporting is optional and off by default. Find the toggle in Settings → General → Privacy.",
      ]))
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      defer { NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX) }
      for pointSize in [AppPreferences.defaultUIFontSize, AppPreferences.uiFontSizeRange.upperBound] {
        var dismissals = 0
        let host = NSHostingView(rootView: AppWhatsNewPanelOverlay(notes: summary) {
          dismissals += 1
        }
        .frame(width: size.width, height: size.height)
        .fleckUIFontFamily(nil, size: pointSize))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.center()
        defer { window.close() }
        try await Self.awaitKeyWindow(window)
        try await Self.settle(host)
        if let folder = try Self.evidenceDirectory() {
          let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
          host.cacheDisplay(in: host.bounds, to: bitmap)
          let image = try #require(bitmap.cgImage)
          try Self.writeCapture(image, in: folder, name: "update-whats-new-minimum-\(Int(pointSize))pt")
        }
        let button = try #require(Self.accessibilityElements(in: host, label: "Done").first)
        let frame = try #require((button.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue)
        let visible = window.convertToScreen(host.convert(host.bounds, to: nil)).insetBy(dx: -1, dy: -1)
        #expect(!frame.isEmpty && visible.contains(frame), "\(pointSize) pt: Done \(frame) in \(visible)")
        try Self.press("Done", in: host)
        #expect(dismissals == 1)
      }
    }


    @Test func darkNotesTabCapsulesLeaveTheTabStripLayoutIntact() async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      defer { NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX) }
      let folders = try ["School", "Dev", "Test"].map { try Folder(name: $0) }
      let notes = ["Study schedule", "Working notes", "Reading list", "Open questions", "Weekly review",
        "Project ideas", "Release checklist"]
        .enumerated().map { index, title in
          Note(title: title, body: "Synthetic notes",
            tabColorHex: index < 2 ? "#763F64" : nil, folderID: folders[2].id)
        }
      let selected = try #require(notes.first)
      let store = LocalStore(rootURL: root)
      try await store.save(workspace: Workspace(notes: notes, selectedNoteID: selected.id, folders: folders),
        preferences: Self.graphitePreferences, trashedNotes: [])
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      func tabDestination(in view: NSView) -> FluidTabDestinationView? {
        if let destination = view as? FluidTabDestinationView { return destination }
        return view.subviews.lazy.compactMap { tabDestination(in: $0) }.first
      }
      for (width, shouldOverflow) in [(686, false), (380, true)] {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 436),
          styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.hasShadow = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
          NotesPanel(dictationRuntime: runtime, sizing: .container)
            .frame(width: CGFloat(width), height: 436)
        })
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Self.awaitKeyWindow(window)
        for _ in 0..<20 {
          host.layoutSubtreeIfNeeded()
          try await Task.sleep(for: .milliseconds(10))
        }
        let destination = try #require(tabDestination(in: host))
        let source = try #require(destination.sourceView(for: selected.id))
        let backdrop = try #require(destination.dropRegion)
        let labelFrame = backdrop.convert(source.labelCapsuleRect, from: source)
        let highlight = destination.selectionHighlightLayer
        #expect(highlight.superlayer === backdrop.layer)
        #expect(highlight.bounds.size == labelFrame.size)
        #expect(highlight.position == CGPoint(x: labelFrame.midX, y: labelFrame.midY))
        #expect(labelFrame.height == NoteTabCompression.tabHeight)
        #expect(!Self.accessibilityElements(in: host, label: "School").isEmpty)
        if !shouldOverflow {
          #expect(!Self.accessibilityElements(in: host, label: "Dev").isEmpty)
        }
        #expect(!Self.accessibilityElements(in: host, label: "Show open notes").isEmpty == shouldOverflow)
        #expect(state.workspace.selectedNoteID == selected.id)
        let frames = destination.sourceFrames().values.sorted { $0.minX < $1.minX }
        #expect((frames.count < notes.count) == shouldOverflow)
        #expect(frames.allSatisfy { destination.bounds.insetBy(dx: -1, dy: -1).contains($0) })
        let inactive = try #require(destination.sourceView(for: notes[1].id))
        let hover = destination.hoverHighlightLayer
        let expectedHover = destination.convert(inactive.labelCapsuleRect, from: inactive)
        func movePointer(to point: NSPoint, in view: NSView) async throws {
          let windowPoint = view.convert(point, to: nil)
          let screenPoint = window.convertPoint(toScreen: windowPoint)
          try Self.movePointer(in: window, to: CGRect(origin: screenPoint, size: .zero))
          try await Task.sleep(for: .milliseconds(30))
        }
        try await movePointer(to: NSPoint(x: 3, y: inactive.bounds.midY), in: inactive)
        #expect(!hover.isHidden)
        #expect(hover.frame == expectedHover)
        try await movePointer(to: NSPoint(x: inactive.bounds.midX, y: inactive.bounds.midY), in: inactive)
        #expect(!hover.isHidden)
        #expect(hover.frame == expectedHover)
        #expect(state.workspace.selectedNoteID == selected.id)
        try await movePointer(to: NSPoint(x: source.bounds.midX, y: source.bounds.midY), in: source)
        #expect(hover.isHidden)
        try await movePointer(to: NSPoint(x: inactive.bounds.midX, y: inactive.bounds.midY), in: inactive)
        #expect(!hover.isHidden)
        try await movePointer(to: NSPoint(x: 50, y: 55), in: host)
        #expect(hover.isHidden)
        print("NOTE_TAB_LAYOUT width=\(width) frames=\(frames) capsule=\(highlight.frame) overflow=\(shouldOverflow)")
        if try Self.evidenceDirectory() != nil {
          try await Self.captureCompositedWindow(window, name: "dark-note-tabs-\(width)")
        }
      }
      await runtime.shutdown()
    }

    @Test func notesChromeUsesCurrentComponentsIndependentOfWindowMaterial() {
      for family in FleckColorTheme.allCases {
        for mode: AppTheme in [.light, .dark] {
          let theme = FleckThemeSnapshot.resolve(
            colorTheme: family, mode: mode, systemAppearance: .dark,
            reduceTransparency: true, increasedContrast: true
          )
          let solid = NotesSolidChrome(theme: theme, appearance: .solid)
          let glass = NotesSolidChrome(theme: theme, appearance: .glass)
          #expect(solid.isActive)
          #expect(glass.isActive)
          #expect((solid.paint == nil) == (family == .monochrome && mode == .dark))
          #expect(glass.paint == solid.paint)
        }
      }
    }

    @Test(arguments: FleckNotesSolidTheme.allCases, [AppTheme.light, .dark])
    func supplementalNotesPalettesKeepSolidControlsAndReadableAccent(
      _ family: FleckNotesSolidTheme, _ mode: AppTheme
    ) throws {
      var theme = FleckThemeSnapshot.resolve(
        colorTheme: .monochrome, mode: mode, systemAppearance: .dark,
        reduceTransparency: false, increasedContrast: false
      )
      theme.notesSolidTheme = family
      let solid = NotesSolidChrome(theme: theme, appearance: .solid)
      #expect(solid.isActive)
      let palette = try #require(solid.paint).apply(to: theme)
      #expect(FleckColorContrast.contrastRatio(
        palette.nsColor(.accentText), against: palette.nsColor(.accent)
      ) >= 4.5)
      let glass = NotesSolidChrome(theme: theme, appearance: .glass)
      #expect(glass.isActive && glass.paint == solid.paint)
    }

    @Test func toolsMenuPrefersItsAnchorAndFitsTheUsableDisplay() {
      let size = CGSize(width: 236, height: 199)
      let screen = CGRect(x: -800, y: 24, width: 800, height: 720)
      let anchor = CGRect(x: -440, y: 500, width: 28, height: 28)
      #expect(NotesMenuPlacement.belowTrailing.frame(anchor: anchor, menuSize: size, screen: screen)
        == CGRect(x: -648, y: 297, width: 236, height: 199))
      let lowLeft = CGRect(x: -788, y: 40, width: 28, height: 29)
      #expect(NotesMenuPlacement.belowTrailing.frame(anchor: lowLeft, menuSize: size, screen: screen)
        == CGRect(x: -788, y: 73, width: 236, height: 199))
      #expect(NotesMenuPlacement.alongside.frame(anchor: lowLeft, menuSize: size, screen: screen)
        == CGRect(x: -756, y: 24, width: 236, height: 199))
      let highRight = CGRect(x: -236, y: 713, width: 224, height: 29)
      #expect(NotesMenuPlacement.alongside.frame(anchor: highRight, menuSize: size, screen: screen)
        == CGRect(x: -476, y: 543, width: 236, height: 199))
      #expect(NotesMenuPlacement.alongside.frame(anchor: anchor, menuSize: size, screen: screen)
        == CGRect(x: -408, y: 329, width: 236, height: 199))
      let row = CGRect(x: -525, y: 500, width: 238, height: 29)
      let child = NotesMenuPlacement.alongside.frame(
        anchor: row, menuSize: size, screen: screen, firstRowInset: 7
      )
      #expect(child.minX == row.maxX + 4 && child.maxY - 7 == row.maxY)
      let leftChild = NotesMenuPlacement.alongside.frame(
        anchor: row, menuSize: size, screen: screen, firstRowInset: 7, prefersLeft: true
      )
      #expect(leftChild.maxX == row.minX - 4 && leftChild.maxY - 7 == row.maxY)
      let clamped = NotesMenuPlacement.alongside.frame(
        anchor: lowLeft, menuSize: size, screen: screen, firstRowInset: 7
      )
      #expect(clamped.minY == screen.minY && screen.contains(clamped))
    }

    @Test func populatedHeaderIconsKeepPaperSizesAndCenterlines() {
      let bell = NotesPaperIcon.Glyph.bell
      let backlinks = NotesPaperIcon.Glyph.backlinks
      let pin = NotesPaperIcon.Glyph.pin

      #expect([bell, backlinks, pin].map(\.size) == [18, 18, 18])
      #expect([bell, backlinks, pin].map(\.viewBox) == [20, 24, 24])
      #expect([bell, backlinks, pin].map(\.strokeWidth) == [1.3, 2, 2])
      #expect([bell, backlinks, pin].map(\.ink) == ["#C4C7CA", "#C4C7CA", "#C4C7CA"])

      // Measure the native Path, without starting the app or relying on a font.
      for (glyph, expected): (NotesPaperIcon.Glyph, CGRect) in [
        (bell, CGRect(x: 3, y: 3, width: 14, height: 14)),
        (backlinks, CGRect(x: 2.06, y: 2.07, width: 19.89, height: 19.87)),
        (pin, CGRect(x: 5, y: 2, width: 14, height: 20)),
      ] {
        let actual = glyph.outline.cgPath.boundingBoxOfPath
        #expect(abs(actual.minX - expected.minX) < 0.05)
        #expect(abs(actual.minY - expected.minY) < 0.05)
        #expect(abs(actual.maxX - expected.maxX) < 0.05)
        #expect(abs(actual.maxY - expected.maxY) < 0.05)
      }
    }

    @Test func darkSolidFormattingAndFolderVectorsKeepPaperGeometry() {
      let expected: [(NotesPaperIcon.Glyph, CGFloat, CGRect)] = [
        (.newFolder, 18, CGRect(x: 2, y: 3, width: 20, height: 17)),
        (.bold, 17, CGRect(x: 6, y: 4, width: 13, height: 16)),
        (.italic, 17, CGRect(x: 5, y: 4, width: 14, height: 16)),
        (.underline, 17, CGRect(x: 4, y: 4, width: 16, height: 16)),
        (.strikethrough, 17, CGRect(x: 4, y: 4, width: 16, height: 16)),
      ]
      for (glyph, size, bounds) in expected {
        #expect(glyph.size == size)
        #expect(glyph.viewBox == 24)
        #expect(glyph.strokeWidth == 2)
        let actual = glyph.outline.cgPath.boundingBoxOfPath
        #expect(abs(actual.minX - bounds.minX) < 0.05)
        #expect(abs(actual.minY - bounds.minY) < 0.05)
        #expect(abs(actual.maxX - bounds.maxX) < 0.05)
        #expect(abs(actual.maxY - bounds.maxY) < 0.05)
      }
    }

    @Test func darkSolidChromeInsetsKeepTheWindowEdgeDistanceThroughResizeSideChanges() throws {
      let theme = FleckThemeSnapshot.resolve(
        colorTheme: .monochrome, mode: .dark, systemAppearance: .dark,
        reduceTransparency: false, increasedContrast: false
      )
      let chrome = NotesSolidChrome(theme: theme, appearance: .solid)
      let bounds = CGRect(x: 0, y: 0, width: 686, height: 436)
      for side: MenuPanelFixedSide in [.left, .right] {
        let layout = try #require(MenuPanelResizeGeometry.layout(in: bounds, fixedSide: side))
        let reserve = layout.swiftUIBodyInsets
        let bar = chrome.windowEdgePadding(horizontal: 11, after: reserve)
        let error = chrome.windowEdgePadding(horizontal: 11, bottom: 12, after: reserve)
        #expect(bar.leading + reserve.leading == 11)
        #expect(bar.trailing + reserve.trailing == 11)
        #expect(error.leading + reserve.leading == 11)
        #expect(error.trailing + reserve.trailing == 11)
        #expect(error.bottom + reserve.bottom == 12)
      }
    }

    @Test func markdownExportWritesExactBytesThroughTheNotesDocumentBoundary() throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("synthetic-export-" + UUID().uuidString, isDirectory: true)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
      defer { try? FileManager.default.removeItem(at: root) }
      let body = "# Handoff\n\n- Preserve café, 中文, and 👋.\n"
      let export = PreparedNoteFileExport(note: Note(title: "Release/Review", body: body), format: .markdown)
      #expect(export.filename == "Release-Review.md")
      #expect(export.type == NoteFileDocument.markdownContentType)

      let output = root.appendingPathComponent(export.filename)
      try export.document.exportFileWrapper().write(to: output, options: .atomic, originalContentsURL: nil)
      #expect(try Data(contentsOf: output) == Data(body.utf8))
      #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Release-Review.md"])
    }

    @Test func populatedNotesEditorRetainsBoldItalicAndFontAcrossReopening() async throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("synthetic-notes-" + UUID().uuidString, isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let store = LocalStore(rootURL: root)
      let (workspace, note) = try Self.graphiteWorkspace()
      let discarded = (1...9).map { Note(title: "Discarded fixture \($0)") }
      try await store.save(
        workspace: workspace, preferences: Self.graphitePreferences, trashedNotes: discarded
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      state.agentActivityIndicator.receive(.began(requestID: UUID(), profileID: UUID()))

      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
          .frame(width: 686, height: 436)
      })
      let liveCapture = ProcessInfo.processInfo.environment["FLECK_TOOLBAR_WINDOW_CAPTURE"] == "1"
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let previousAX = liveCapture ? NSApp.accessibilityAttributeValue(enhancedAX) : nil
      if liveCapture { NSApp.accessibilitySetValue(true, forAttribute: enhancedAX) }
      defer { if liveCapture { NSApp.accessibilitySetValue(previousAX, forAttribute: enhancedAX) } }
      let window = NotesEvidenceWindow(
        contentRect: NSRect(x: -10_000, y: -10_000, width: 686, height: 436),
        styleMask: .borderless, backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .darkAqua)
      window.backgroundColor = .clear
      window.isOpaque = false
      window.contentView = host
      if liveCapture {
        window.hasShadow = false
        window.center()
        window.makeKeyAndOrderFront(nil)
      } else {
        window.orderBack(nil)
      }
      defer {
        window.contentView = nil
        window.close()
      }
      for _ in 0..<40 {
        host.layoutSubtreeIfNeeded()
        await Task.yield()
      }
      do {
        let editor = try #require(commands.textView)
        #expect(editor.string == Self.graphiteBody)
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        #expect(window.makeFirstResponder(editor))
        window.displayIfNeeded()
        if liveCapture {
          try await Self.captureCompositedWindow(window, name: "main-before-format")
        }
        let referenceFamily = NSFont(name: "Times", size: 28) != nil ? "Times" : "Times New Roman"
        commands.applyFontFamily(referenceFamily)
        #expect(commands.applyFontSize(28))
        if !commands.isBold { commands.toggleBold() }
        for _ in 0..<8 {
          host.layoutSubtreeIfNeeded()
          await Task.yield()
        }
        try Self.captureIfRequested(host, name: "76R-0")
        #expect(state.selectedNote?.body == Self.graphiteBody)
        #expect(commands.currentFontFamily == referenceFamily)
        #expect(commands.currentFontSize == 28 && commands.isBold && !commands.isItalic)
        if liveCapture {
          try await Self.captureCompositedWindow(window, name: "main-after-format")
          let fonts = Self.accessibilityElements(in: host, label: "Font")
          #expect(fonts.count == 1)
          let font = try #require(fonts.first)
          #expect(Self.accessibilityString(font, property: "accessibilityValue") == referenceFamily)
          let bodyFont = try #require(editor.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
          #expect(bodyFont.familyName == "Avenir Next")
          #expect(!NSFontManager.shared.traits(of: bodyFont).contains(.boldFontMask))
        }
        let tab = try #require(Self.selectedTabSource(in: host, noteID: note.id))
        let label = try Self.bitmap(of: tab)
        let hasLightInk = (0..<label.pixelsHigh).contains { y in
          (0..<label.pixelsWide).contains { x in
            guard let color = label.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
            return color.alphaComponent > 0.7
              && min(color.redComponent, color.greenComponent, color.blueComponent) > 0.65
          }
        }
        #expect(hasLightInk, "The native selected tab label must paint light ink")
        try Self.captureIfRequested(tab, name: "selected-tab-host")

        let selection = NSRange(location: 0, length: 5)
        editor.setSelectedRange(selection)
        let currentNote = try #require(state.selectedNote)
        let target = try #require(FontPickerTarget(note: currentNote, isTitle: false, commands: commands))
        #expect(target.apply(
          "Georgia", note: state.selectedNote, isEditorVisible: true,
          commands: commands, titleMutation: { _ in Issue.record("Changed the title instead of the body") }
        ))
        commands.toggleBold()
        commands.toggleItalic()
        #expect(editor.selectedRange() == selection)
        #expect(commands.isBold && commands.isItalic)
        try await state.saveNow().value

        let reopened = try await store.loadSnapshot()
        let saved = try #require(reopened.workspace.notes.first { $0.id == note.id })
        #expect(saved.body == Self.graphiteBody)
        let data = try #require(saved.richTextRTF)
        let decoded = try NoteRichTextCodec.decode(data)
        let font = try #require(decoded.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(font.familyName == "Georgia")
        #expect(NSFontManager.shared.traits(of: font).contains([.boldFontMask, .italicFontMask]))
      } catch {
        await runtime.shutdown()
        throw error
      }
      await runtime.shutdown()
    }

    private nonisolated static let notesInteractionPalettes: [(FleckNotesSolidTheme?, AppTheme)] = [
      (nil, .dark), (.everforest, .dark), (.tidal, .light),
    ]

    @Test(arguments: notesInteractionPalettes, [380, 920])
    func darkWorkspaceSearchCloseEscapeAndOutsideClickRestoreTheEditor(
      _ palette: (FleckNotesSolidTheme?, AppTheme), width: Int
    ) async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let (workspace, active) = try Self.graphiteWorkspace()
      let store = LocalStore(rootURL: root)
      let (family, mode) = palette
      let captureSuffix = (family.map { "-\($0.rawValue)-\(mode.rawValue)" } ?? "") + "-\(width)"
      var preferences = Self.graphitePreferences
      preferences.theme = mode
      preferences.notesSolidTheme = family
      try await store.save(workspace: workspace, preferences: preferences)
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let search = WorkspaceSearchController()
      let commands = EditorCommands()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands, searchController: search)
      })
      let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: CGFloat(width), height: 436),
        styleMask: [.titled, .closable], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: mode == .light ? .aqua : .darkAqua)
      window.contentView = host
      window.center()
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      defer {
        window.contentView = nil
        window.close()
        NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX)
      }
      func settle(_ step: String, until ready: () -> Bool) async throws {
        for _ in 0..<80 {
          host.layoutSubtreeIfNeeded()
          if ready() { return }
          try await Task.sleep(for: .milliseconds(25))
        }
        try #require(ready(), "Search step: \(step); first responder: \(String(describing: window.firstResponder)); query: \(search.query); results: \(search.results.count)")
      }
      do {
        try await Self.awaitKeyWindow(window)
        try await settle("mount editor") { commands.textView != nil }
        let editor = try #require(commands.textView)
        try #require(window.makeFirstResponder(editor))
        search.present(for: active.id)
        let presentation = search.presentationID
        try await settle("focus query") { (window.firstResponder as? NSTextView)?.isFieldEditor == true }
        #expect(Self.accessibilityElements(in: host, label: "Close search").count == 1)
        #expect(search.presentationID == presentation)
        try Self.postKey("F", code: 3, modifiers: [.shift], in: window)
        try await settle("initial results") { search.query == "F" && search.resultsAreCurrent && !search.results.isEmpty }
        let close = try #require(Self.accessibilityElements(in: host, label: "Close search").first)
        let closeFrame = try #require(close.value(forKey: "accessibilityFrame") as? NSValue).rectValue
        #expect(closeFrame.width >= 24 && closeFrame.height >= 24)
        if try Self.evidenceDirectory() != nil {
          try await Self.captureCompositedWindow(window, name: "search-results" + captureSuffix)
        }
        try Self.postKey("\u{1b}", code: 53, in: window)
        try await settle("Escape dismisses and restores editor") {
          !search.isPresented && window.firstResponder === editor
            && Self.accessibilityElements(in: host, label: "Close search").isEmpty
        }
        try Self.postKey("f", code: 3, modifiers: [.command], in: window)
        try await settle("reopen empty search card") {
          (window.firstResponder as? NSTextView)?.isFieldEditor == true
            && Self.accessibilityElements(in: host, label: "Close search").count == 1
        }
        try Self.postKey("\t", code: 48, in: window)
        try await settle("Tab to Close on empty search") { (window.firstResponder as? NSTextView)?.isFieldEditor != true }
        try Self.postKey("\r", code: 36, in: window)
        try await settle("Close with Return restores editor") { !search.isPresented && window.firstResponder === editor }
        try Self.postKey("f", code: 3, modifiers: [.command], in: window)
        try await settle("reopen with edit focus") { (window.firstResponder as? NSTextView)?.isFieldEditor == true }
        try Self.postKey("F", code: 3, modifiers: [.shift], in: window)
        try await settle("reopen with populated query") { search.query == "F" && !search.results.isEmpty }
        let activeClose = try #require(Self.accessibilityElements(in: host, label: "Close search").first)
        let activeCloseFrame = try #require(activeClose.value(forKey: "accessibilityFrame") as? NSValue).rectValue
        try Self.click(at: CGPoint(x: activeCloseFrame.maxX - 2, y: activeCloseFrame.midY), in: window)
        try await settle("Close with pointer restores editor") {
          !search.isPresented && search.query.isEmpty && search.results.isEmpty && window.firstResponder === editor
        }
        try Self.postKey("f", code: 3, modifiers: [.command], in: window)
        try await settle("reopen search card for click outside") { search.isPresented }
        try Self.click(at: CGPoint(x: window.frame.midX, y: window.frame.minY + 8), in: window)
        try await settle("click outside dismisses") { !search.isPresented }
        #expect(state.selectedNote?.id == active.id)
      } catch {
        await runtime.shutdown()
        throw error
      }
      await runtime.shutdown()
    }

    @Test func darkWorkspaceSearchAndNoteLinkPickerUseTheNotesWindow() async throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("synthetic-notes-search-" + UUID().uuidString, isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let store = LocalStore(rootURL: root)
      var (workspace, active) = try Self.graphiteWorkspace()
      let dev = try #require(workspace.folders.first { $0.name == "Dev" })
      let referenceNotes = [
        ("Release checklist", "Finish release notes and check the signed build."),
        ("Product brief", "A calmer place for notes, dictation and useful tools."),
        ("Weekly journal", "Release the first beta, then collect early feedback."),
      ].enumerated().map { index, reference in
        Note(title: reference.0, body: reference.1,
          modifiedAt: Date(timeIntervalSince1970: Double(30 - index)), folderID: dev.id)
      }
      workspace = Workspace(notes: referenceNotes + [active], selectedNoteID: active.id, folders: workspace.folders)
      try await store.save(workspace: workspace, preferences: Self.graphitePreferences)
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let noMatch = "no matching fixture"
      let search = WorkspaceSearchController { query, notes, limit in
        if query == noMatch {
          do { try await Task.sleep(for: .milliseconds(300)) }
          catch { return [] }
        }
        return await WorkspaceSearchEngine().search(query: query, in: notes, limit: limit)
      }
      let links = NoteLinkPickerController()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(
          dictationRuntime: runtime, sizing: .container,
          searchController: search, noteLinkPickerController: links
        )
        .frame(width: 686, height: 436)
      })
      let window = NSWindow(
        contentRect: .init(x: -10_000, y: -10_000, width: 686, height: 436),
        styleMask: .borderless, backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .darkAqua)
      window.contentView = host
      window.orderBack(nil)
      defer {
        window.contentView = nil
        window.close()
      }
      func settle(until ready: () -> Bool = { true }) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(2))
        repeat {
          host.layoutSubtreeIfNeeded()
          try await Task.sleep(for: .milliseconds(25))
          host.layoutSubtreeIfNeeded()
          if ready() { return }
        } while clock.now < deadline
        try #require(ready())
      }
      do {
        try await settle()
        search.present(for: active.id)
        try await settle { search.isPresented && search.results.isEmpty }
        try Self.captureIfRequested(host, name: "workspace-search-ready")
        search.query = "release"
        try await settle { search.resultsAreCurrent && search.results.count == 2 }
        #expect(search.results.map(\.noteID) == [referenceNotes[0].id, referenceNotes[2].id])
        try Self.captureIfRequested(host, name: "workspace-search-results")
        search.query = noMatch
        try await settle { !search.resultsAreCurrent && search.results.count == 2 }
        try Self.captureIfRequested(host, name: "workspace-search-updating")
        try await settle { search.resultsAreCurrent && search.results.isEmpty }
        try Self.captureIfRequested(host, name: "workspace-search-no-matches")
        search.dismiss()
        try await settle { !search.isPresented }

        let source = try #require(state.selectedNote)
        links.present(
          sourceNoteID: source.id, replacementRange: NSRange(location: 0, length: 0),
          sourceRevision: source.revision
        )
        try await settle { links.isShowingRecentNotes && links.results.count == referenceNotes.count }
        #expect(links.results.map(\.noteID) == referenceNotes.map(\.id))
        try Self.captureIfRequested(host, name: "note-link-recent")
        links.query = "release"
        try await settle { links.resultsAreCurrent && links.results.count == 2 }
        try Self.captureIfRequested(host, name: "note-link-results")
        links.query = noMatch
        try await settle { links.resultsAreCurrent && links.results.isEmpty }
        try Self.captureIfRequested(host, name: "note-link-no-matches")
        links.dismiss()
        try await settle()
        state.workspace = Workspace(notes: [source], selectedNoteID: source.id, folders: workspace.folders)
        links.present(
          sourceNoteID: source.id, replacementRange: NSRange(location: 0, length: 0),
          sourceRevision: source.revision
        )
        try await settle { links.isShowingRecentNotes && links.resultsAreCurrent && links.results.isEmpty }
        try Self.captureIfRequested(host, name: "note-link-only-this-note")
        links.dismiss()
        #expect(state.selectedNote?.id == source.id)
        #expect(state.selectedNote?.body == Self.graphiteBody)
      } catch {
        await runtime.shutdown()
        throw error
      }
      await runtime.shutdown()
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLECK_TOOLBAR_WINDOW_CAPTURE"] == "1"))
    func darkNotesFeedbackCapturesAnActualDelayedWriteAndBannerPresentation() async throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("synthetic-notes-feedback-" + UUID().uuidString, isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let store = LocalStore(rootURL: root)
      let (workspace, note) = try Self.graphiteWorkspace()
      try await store.save(workspace: workspace, preferences: Self.graphitePreferences,
        trashedNotes: (1...9).map { Note(title: "Discarded fixture \($0)") })
      let state = AppState(store: store, saveOperation: { workspace, preferences, trashedNotes, generation in
        try await Task.sleep(for: .seconds(2))
        return try await store.save(workspace: workspace, preferences: preferences,
          trashedNotes: trashedNotes, generation: generation)
      })
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let controller = NSHostingController(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
          .frame(width: 686, height: 436)
      })
      let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 686, height: 436),
        styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let previousAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .darkAqua)
      window.titleVisibility = .hidden
      window.titlebarAppearsTransparent = true
      window.hasShadow = false
      window.contentViewController = controller
      window.center()
      window.makeKeyAndOrderFront(nil)
      defer {
        window.close()
        NSApp.accessibilitySetValue(previousAX, forAttribute: enhancedAX)
      }
      let host = controller.view
      func settle(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !condition(), ContinuousClock.now < deadline {
          try await Task.sleep(for: .milliseconds(25))
        }
        try #require(condition())
      }
      do {
        try await Self.awaitKeyWindow(window)
        try await settle { commands.textView != nil }
        let editor = try #require(commands.textView)
        editor.isContinuousSpellCheckingEnabled = false
        #expect(window.makeFirstResponder(editor))
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        commands.applyFontFamily(NSFont(name: "Times", size: 28) == nil ? "Times New Roman" : "Times")
        #expect(commands.applyFontSize(28))
        if !commands.isBold { commands.toggleBold() }
        #expect(window.makeFirstResponder(nil))

        let updatedBody = note.body + " X"
        state.updateSelected(body: updatedBody)
        #expect(state.saveFeedback.state == .pending)
        try await settle { state.saveFeedback.state == .saving }
        try await Self.captureCompositedWindow(window, name: "notes-feedback-saving")
        try await settle { state.saveFeedback.showsSavedConfirmation }
        let persisted = root.appendingPathComponent(note.id.uuidString.lowercased() + ".md")
        #expect(try Data(contentsOf: persisted) == Data(updatedBody.utf8))
        try await Self.captureCompositedWindow(window, name: "notes-feedback-saved")

        let profile = UUID()
        func publishBanner() {
          state.publishAgentFeedback(AgentChangeFeedback(changeID: UUID(), noteID: note.id,
            noteTitle: note.title, actor: .integration(profileID: profile, displayName: "Codex"),
            resultingRevision: note.revision, createdAt: Date()))
        }
        for _ in 0..<3 { publishBanner() }
        let dismiss = "Dismiss Agent Activity update"
        let mute = "Do not show agent update banners again"
        try await settle { !Self.accessibilityElements(in: host, label: dismiss).isEmpty }
        #expect(state.agentBannerPresentation?.count == 3)
        try await Self.captureCompositedWindow(window, name: "notes-feedback-agent")
        for (label, file) in [("Undo", "undo"), (mute, "opt-out"), (dismiss, "dismiss")] {
          let frames = Self.accessibilityElements(in: host, label: label).compactMap { element -> CGRect? in
            guard element.responds(to: NSSelectorFromString("accessibilityPerformPress")) else { return nil }
            return (element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue
          }
          let frame = try #require(frames.min { $0.midY < $1.midY })
          try Self.movePointer(in: window, to: frame)
          try await Self.captureCompositedWindow(window, name: "notes-feedback-agent-hover-" + file)
        }
        try Self.press(dismiss, in: host)
        try await settle { Self.accessibilityElements(in: host, label: dismiss).isEmpty }
        publishBanner()
        try await settle { !Self.accessibilityElements(in: host, label: mute).isEmpty }
        try Self.press(mute, in: host)
        try await settle { !state.preferences.showAgentUpdateBanners }
        #expect(state.latestAgentFeedback?.noteID == note.id)
        try await state.saveNow().value
        let preferences = root.appendingPathComponent("preferences.json")
        let persistedPreferences = try JSONDecoder().decode(AppPreferences.self, from: Data(contentsOf: preferences))
        #expect(!persistedPreferences.showAgentUpdateBanners)
      } catch {
        await runtime.shutdown()
        throw error
      }
      await runtime.shutdown()
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLECK_TOOLBAR_WINDOW_CAPTURE"] == "1"))
    func darkNotesMenusExposeNativeCommandsInTheOwningWindow() async throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("synthetic-notes-menus-" + UUID().uuidString, isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let store = LocalStore(rootURL: root)
      let (workspace, note) = try Self.graphiteWorkspace()
      try await store.save(workspace: workspace, preferences: Self.graphitePreferences,
        trashedNotes: (1...9).map { Note(title: "Discarded fixture \($0)") })
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      state.agentActivityIndicator.receive(.began(requestID: UUID(), profileID: UUID()))
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let controller = NSHostingController(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
          .frame(width: 686, height: 436)
      })
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 686, height: 436),
        styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false
      )
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .darkAqua)
      window.hasShadow = false
      window.titleVisibility = .hidden
      window.titlebarAppearsTransparent = true
      window.contentViewController = controller
      let host = controller.view
      window.center()
      window.makeKeyAndOrderFront(nil)
      defer {
        window.contentViewController = nil
        window.close()
        NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX)
      }
      do {
        try await Self.awaitKeyWindow(window)
        for _ in 0..<20 {
          host.layoutSubtreeIfNeeded()
          try await Task.sleep(for: .milliseconds(10))
        }
        let editor = try #require(commands.textView)
        editor.isContinuousSpellCheckingEnabled = false
        #expect(window.makeFirstResponder(editor))
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        commands.applyFontFamily(NSFont(name: "Times", size: 28) == nil ? "Times New Roman" : "Times")
        #expect(commands.applyFontSize(28))
        if !commands.isBold { commands.toggleBold() }
        let storage = try #require(editor.textStorage)
        let bodyFont = try #require(storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        let bodyParagraph = try #require(
          storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        )
        #expect(bodyFont.fontName == "AvenirNext-Regular")
        #expect(bodyFont.pointSize == 17)
        #expect(bodyParagraph.minimumLineHeight == 27 && bodyParagraph.maximumLineHeight == 27)
        let titleFont = try #require(Self.titleField(in: host, title: note.title)?.font)
        #expect(titleFont.fontName == "AvenirNext-DemiBold")
        #expect(titleFont.pointSize == 20)
        #expect(window.makeFirstResponder(nil))
        let originalSelection = editor.selectedRange()
        let originalBody = editor.string
        try await Self.captureCompositedWindow(window, name: "more-matched-editor")
        let more = try await Self.trackNativeNotesMenu("More formatting", matchingItem: "Paragraph",
          in: host, owner: window, choosing: nil) { menu in
          let paragraph = try #require(menu.items.first { $0.title == "Paragraph" }?.submenu)
          paragraph.update()
          let paragraphActions = paragraph.items.filter { !$0.isHidden && !$0.isSeparatorItem }
          let paragraphTitles = paragraphActions.map(\.title)
          #expect(paragraphTitles.contains("Increase Indent"))
          #expect(paragraphTitles.contains("Decrease Indent"))
          let alignment = try #require(paragraphActions.first { $0.title.hasPrefix("Alignment") }?.submenu)
          alignment.update()
          #expect(alignment.items.filter { !$0.isHidden }.map(\.title) == ["Left", "Center", "Right", "Justified"])
          for title in ["Line Spacing", "Space Before", "Space After"] {
            #expect(paragraphActions.first { $0.title.hasPrefix(title) }?.submenu != nil)
          }
          let items = menu.items.filter { !$0.isHidden && !$0.isSeparatorItem }
          #expect(Array(items.map(\.title).suffix(21)) == [
            "Web Link…", "Link to Note…", "Insert Table…", "Edit Table…", "Table Chart…",
            "Image…", "Attachment…", "Divider", "Code Block", "Callout", "Math", "Footnote",
            "Date and Time", "Tag", "Emoji and Symbols",
            "Find in Note", "Replace in Note", "Find Next", "Find Previous", "Word Count", "Document Outline",
          ])
          #expect(Array(items.dropLast(2).suffix(4)).map(\.keyEquivalent) == ["f", "f", "g", "g"])
          for title in ["Callout", "Math", "Date and Time", "Word Count", "Document Outline"] {
            #expect(items.first { $0.title == title }?.submenu != nil, "\(title) submenu")
          }
        }
        #expect(!more.items.contains { $0.title == "Tools / Insert" })
        #expect(NSApp.keyWindow === window)
        #expect(editor.selectedRange() == originalSelection && editor.string == originalBody)
        try await Self.verifyNotesOptions(in: host, owner: window)
        func verifyBacklinks(containing label: String, capture name: String) async throws -> [String] {
          let visible = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
          let button = try #require(Self.accessibilityElements(in: host, label: "Backlinks").first)
          let anchor = try #require(button.value(forKey: "accessibilityFrame") as? NSValue).rectValue
          try Self.press("Backlinks", in: host)
          let popover = try await Self.visiblePopover(owning: window, previouslyVisible: visible, contains: label)
          #expect(popover.frame.midY < anchor.midY, "Backlinks \(popover.frame) should open below \(anchor)")
          try await Task.sleep(for: .milliseconds(280))
          try await Self.captureCompositedWindow(window, name: name)
          let content = try #require(popover.contentView)
          let labels = Self.accessibilityElements(in: content).compactMap { Self.accessibilityName($0) }
          try Self.press("Backlinks", in: host)
          for _ in 0..<80 where popover.isVisible { try await Task.sleep(for: .milliseconds(25)) }
          #expect(!popover.isVisible)
          return labels
        }
        let emptyLabels = try await verifyBacklinks(containing: "No notes link here", capture: "backlinks-empty-window")
        #expect(emptyLabels.contains("Linked from 0"))
        let development = workspace.folders[1].id
        let sources = workspace.notes.filter { $0.folderID == development }.prefix(3)
        let drafts = [
          ("Release checklist", "Check the final copy against ", "this note", ".", 3),
          ("Product brief", "Keep the ", "first release", " focused and quiet.", 1),
          ("Weekly journal", "A useful place to collect the ", "next steps", ".", 1),
        ]
        var withBacklinks = state.workspace
        for (index, pair) in zip(sources, drafts).enumerated() {
          let (source, (title, prefix, label, suffix, count)) = pair
          let link = NoteLinkFormatter.markdown(label: label, targetNoteID: note.id)
          let body = prefix + link + suffix + String(repeating: "\n" + link, count: count - 1)
          withBacklinks.updateNote(
            id: source.id, title: title, body: body, now: Date(timeIntervalSince1970: Double(300 - index))
          )
        }
        state.workspace = withBacklinks
        let populatedLabels = try await verifyBacklinks(containing: "Linked from 3", capture: "backlinks-populated-window")
        #expect(populatedLabels.contains { $0.contains("Release checklist") && $0.contains("3 references") })
        #expect(populatedLabels.contains { $0.contains("Product brief") && $0.contains("1 reference") })
        #expect(populatedLabels.contains { $0.contains("Weekly journal") && $0.contains("1 reference") })
        #expect(state.selectedNote?.id == note.id)
        #expect(state.selectedNote?.body == Self.graphiteBody)
        #expect(state.trashedNotes.count == 9)
        do {
          try await Self.verifyNotesHistory(window: window, host: host, runtime: runtime, note: note)
        } catch {
          Issue.record("Native Notes History verification failed: \(error)")
        }
      } catch {
        await runtime.shutdown()
        throw error
      }
      await runtime.shutdown()
    }

    @Test(arguments: notesInteractionPalettes)
    func darkToolsShortcutReturnsTypingToOwningWindow(_ palette: (FleckNotesSolidTheme?, AppTheme)) async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let (workspace, _) = try Self.graphiteWorkspace()
      let store = LocalStore(rootURL: root)
      let (family, mode) = palette
      let captureSuffix = family.map { "-\($0.rawValue)-\(mode.rawValue)" } ?? ""
      var preferences = Self.graphitePreferences
      preferences.theme = mode
      preferences.notesSolidTheme = family
      try await store.save(workspace: workspace, preferences: preferences)
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
      })
      let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1_600, height: 436),
        styleMask: [.titled, .closable], backing: .buffered, defer: false)
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let originalAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: mode == .light ? .aqua : .darkAqua)
      window.contentView = host
      window.center()
      defer {
        window.contentView = nil
        window.close()
        NSApp.accessibilitySetValue(originalAX, forAttribute: enhancedAX)
      }
      do {
        try await Self.awaitKeyWindow(window)
        for _ in 0..<20 {
          host.layoutSubtreeIfNeeded()
          try await Task.sleep(for: .milliseconds(10))
        }
        let editor = try #require(commands.textView)
        let scroll = try #require(editor.enclosingScrollView)
        try #require(window.makeFirstResponder(editor))
        let toolButtons = [
          "Web Link", "Link to Note", "Insert Table", "Edit Table", "Table Chart",
          "Image", "Attachment", "Divider", "Code Block", "Callout", "Math", "Footnote",
          "Date and Time", "Tag", "Emoji and Symbols",
          "Find in Note", "Replace in Note", "Find Next", "Find Previous", "Word Count", "Document Outline",
        ]
        let captures = try Self.evidenceDirectory() != nil
        let pointerBefore = captures ? CGEvent(source: nil)?.location : nil
        defer { if let pointerBefore { _ = CGWarpMouseCursorPosition(pointerBefore) } }
        try #require(Self.accessibilityElements(in: host, label: "More formatting").isEmpty)
        for label in toolButtons {
          let frame = try #require(
            Self.accessibilityElements(in: host, label: label).first?.value(forKey: "accessibilityFrame") as? NSValue
          ).rectValue
          #expect(abs(frame.height - 28) <= 0.5, "\(label) button height")
        }
        #expect(Self.accessibilityElements(in: host, label: "Tools").isEmpty)
        for (label, matchingItem) in [("Text", "Clear Text Formatting"), ("Paragraph", "Increase Indent")] {
          let trigger = try #require(Self.accessibilityElements(in: host, label: label).first)
          let frame = try #require(trigger.value(forKey: "accessibilityFrame") as? NSValue).rectValue
          #expect(abs(frame.height - 28) <= 0.5)
          let away = CGRect(x: window.frame.midX, y: window.frame.midY, width: 0, height: 0)
          func hover(at target: CGRect) async throws {
            if captures {
              try await Self.moveDesktopPointer(to: CGPoint(x: target.midX, y: target.midY), in: window)
            }
          }
          try await hover(at: away)
          if captures { try await Self.captureCompositedWindow(window, name: "wide-\(label)-rest" + captureSuffix) }
          try await hover(at: frame)
          if captures { try await Self.captureCompositedWindow(window, name: "wide-\(label)-hover" + captureSuffix) }
          _ = try await Self.trackNativeNotesMenu(
            label, matchingItem: matchingItem, in: host, owner: window, choosing: nil
          ) { _ in
            try Self.captureIfRequested(host, name: "wide-\(label)-open" + captureSuffix)
          }
          try await hover(at: away)
          if captures { try await Self.captureCompositedWindow(window, name: "wide-\(label)-dismissed" + captureSuffix) }
          #expect(NSApp.keyWindow === window)
          #expect(window.firstResponder === editor)
          let deadline = ContinuousClock.now + .milliseconds(500)
          while (trigger.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue != frame
            && ContinuousClock.now < deadline
          {
            try await Task.sleep(for: .milliseconds(20))
          }
          #expect((trigger.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue == frame)
        }
        try #require(!scroll.isFindBarVisible)
        let findKey = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
          modifierFlags: [.command, .option], timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: window.windowNumber, context: nil, characters: "f",
          charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
        try #require(window.performKeyEquivalent(with: findKey))
        for _ in 0..<80 where !scroll.isFindBarVisible {
          try await Task.sleep(for: .milliseconds(25))
        }
        try #require(scroll.isFindBarVisible && NSApp.keyWindow === window)
        let fieldEditor = try #require(window.firstResponder as? NSTextView)
        try #require(fieldEditor.isFieldEditor)
        try Self.postKey("q", code: 12, in: window)
        for _ in 0..<80 where !fieldEditor.string.hasSuffix("q") {
          try await Task.sleep(for: .milliseconds(25))
        }
        #expect(fieldEditor.string.hasSuffix("q"))
        scroll.isFindBarVisible = false
        try #require(window.makeFirstResponder(editor))
        try Self.press("Find in Note", in: host)
        for _ in 0..<80 where !scroll.isFindBarVisible {
          try await Task.sleep(for: .milliseconds(25))
        }
        #expect(scroll.isFindBarVisible)
      } catch {
        await runtime.shutdown()
        throw error
      }
      await runtime.shutdown()
    }

    @Test func darkPinnedCommandWClosesOnlyItsWindowWithoutTrashingTheNote() async throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("synthetic-notes-command-w-" + UUID().uuidString, isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let store = LocalStore(rootURL: root)
      let (workspace, note) = try Self.graphiteWorkspace()
      var preferences = Self.graphitePreferences
      preferences.confirmBeforeMovingNotesToTrash = false
      try await store.save(workspace: workspace, preferences: preferences)
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      func host(pinned: Bool) -> (NSWindow, EditorCommands) {
        let commands = EditorCommands()
        let view = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
          NotesPanel(dictationRuntime: runtime, isPinned: pinned, sizing: .container, editorCommands: commands)
            .frame(width: 686, height: 436)
        })
        let window = NSWindow(
          contentRect: .init(x: 60, y: pinned ? 90 : 140, width: 686, height: 436),
          styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        view.layoutSubtreeIfNeeded()
        return (window, commands)
      }
      let (unpinned, _) = host(pinned: false)
      let (pinned, pinnedCommands) = host(pinned: true)
      defer {
        for window in [pinned, unpinned] {
          window.contentView = nil
          window.close()
        }
      }
      do {
        try await Self.awaitKeyWindow(pinned)
        let pinnedHost = try #require(pinned.contentView)
        let pinnedEditor = try await Self.waitForEditor(
          pinnedCommands, in: pinned, host: pinnedHost, body: note.body
        )
        try #require(pinned.isKeyWindow && pinned.isVisible && unpinned.isVisible)
        try #require(pinned.makeFirstResponder(pinnedEditor))
        let command = try #require(NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [.command],
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: pinned.windowNumber, context: nil,
          characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13
      ))
        NSApp.postEvent(command, atStart: true)
        for _ in 0..<60 where pinned.isVisible {
          try await Task.sleep(for: .milliseconds(25))
        }
        #expect(!pinned.isVisible)
        #expect(unpinned.isVisible)
        #expect(state.selectedNote?.id == note.id)
        #expect(state.workspace.notes.count == workspace.notes.count)
        #expect(state.trashedNotes.isEmpty)
        let reopened = try await store.loadSnapshot()
        let reopenedTrash = try await store.loadTrash()
        #expect(reopened.workspace.selectedNoteID == note.id)
        #expect(reopenedTrash.isEmpty)
      } catch {
        await runtime.shutdown()
        throw error
      }
      await runtime.shutdown()
    }

    @Test(arguments: [686, 460, 380])
    func darkNotesCaptureBannerKeepsCompleteSettingsActionsBelowCopy(width: Int) async throws {
      var activated: [String] = []
      let message = "Standard — Apple Speech needs Microphone access. Open System Settings to allow Fleck."
      let microphone = "Open Microphone Settings"
      let speech = "Open Speech Recognition Settings"
      let dismiss = "Dismiss dictation capture failure"
      let contents = NotesBannerNotice(
        icon: .system("mic"), message: message,
        actions: [.init(title: microphone) { activated.append(microphone) },
                  .init(title: speech) { activated.append(speech) }],
        onDismiss: .init(title: dismiss) { activated.append(dismiss) }
      )
      let size = NSSize(width: CGFloat(width), height: 236)
      let host = NSHostingView(rootView: VStack(spacing: 0) {
        contents.accessibilityLabel("Capture warning")
        Color.clear.frame(maxHeight: .infinity).layoutPriority(1)
      }
      .padding(11)
      .frame(width: size.width, height: size.height))
      let window = NSWindow(contentRect: .init(origin: .zero, size: size),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = host
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let previousAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      defer {
        window.close()
        NSApp.accessibilitySetValue(previousAX, forAttribute: enhancedAX)
      }
      try await Self.awaitKeyWindow(window)
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(120))
      func frame(_ element: NSObject) throws -> CGRect {
        try #require((element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue)
      }
      let copy = try #require(Self.accessibilityElements(in: host, label: message).first)
      let copyFrame = try frame(copy)
      let banner = try #require(Self.accessibilityElements(in: host, label: "Capture warning").first)
      let bannerFrame = try frame(banner)
      #expect(bannerFrame.contains(copyFrame))
      let buttonPress = NSSelectorFromString("accessibilityPerformPress")
      for label in [microphone, speech] {
        let button = try #require(Self.accessibilityElements(in: host, label: label)
          .first { $0.responds(to: buttonPress) })
        let rect = try frame(button)
        #expect(rect.maxY <= copyFrame.minY + 2)
        #expect(bannerFrame.contains(rect))
        #expect(window.frame.insetBy(dx: 10, dy: 0).contains(rect))
        #expect(rect.height >= 28)
        #expect(rect.width >= (label as NSString).size(withAttributes: [
          .font: NSFont.systemFont(ofSize: 12, weight: .medium)
        ]).width)
        _ = button.perform(buttonPress)
      }
      try Self.press(dismiss, in: host)
      #expect(activated == [microphone, speech, dismiss])
    }

    @Test(arguments: [460, 380])
    func dualDictationPermissionsUseOneRowAtDefaultAndFullRowsAtLargeType(width: Int) async throws {
      let title = "Dictation needs permission"
      let microphone = "Microphone Settings"
      let speech = "Speech Recognition Settings"
      let dismiss = "Dismiss dictation capture failure"
      let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let previousAX = NSApp.accessibilityAttributeValue(enhancedAX)
      NSApp.accessibilitySetValue(true, forAttribute: enhancedAX)
      defer { NSApp.accessibilitySetValue(previousAX, forAttribute: enhancedAX) }

      let scenarios: [(DynamicTypeSize, CGFloat?)] = [
        (.large, nil), (.accessibility5, nil), (.large, 24), (.large, 30),
      ]
      for (textSize, sharedPointSize) in scenarios {
        var activated: [String] = []
        let size = NSSize(width: CGFloat(width), height: 420)
        let host = NSHostingView(rootView: VStack(spacing: 0) {
          NotesDictationPermissionsBanner(
            openMicrophone: { activated.append(microphone) },
            openSpeechRecognition: { activated.append(speech) },
            dismiss: { activated.append(dismiss) }
          )
          .accessibilityLabel("Dual permission banner")
          Color.clear.frame(maxHeight: .infinity).layoutPriority(1)
        }
        .padding(.horizontal, 11)
        .frame(width: size.width, height: size.height)
        .font(sharedPointSize.map { .system(size: $0) })
        .dynamicTypeSize(textSize))
        let window = NSWindow(contentRect: .init(origin: .zero, size: size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        try await Self.awaitKeyWindow(window)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))

        let press = NSSelectorFromString("accessibilityPerformPress")
        func element(_ label: String, action: Bool = false) throws -> NSObject {
          try #require(Self.accessibilityElements(in: host, label: label).first {
            !action || $0.responds(to: press)
          })
        }
        func frame(_ element: NSObject) throws -> CGRect {
          try #require((element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue)
        }
        let bannerFrame = try frame(element("Dual permission banner"))
        let headingFrame = try frame(element(title))
        let closeFrame = try frame(element(dismiss, action: true))
        let mic = try element(microphone, action: true)
        let recognition = try element(speech, action: true)
        let micFrame = try frame(mic)
        let speechFrame = try frame(recognition)

        #expect(abs(bannerFrame.width - (size.width - 22)) <= 1)
        #expect(bannerFrame.contains(headingFrame) && bannerFrame.contains(closeFrame))
        #expect(bannerFrame.contains(micFrame) && bannerFrame.contains(speechFrame))
        #expect(headingFrame.maxX <= closeFrame.minX)
        #expect(micFrame.maxY <= headingFrame.minY)
        #expect(!micFrame.intersects(speechFrame))
        #expect(micFrame.height >= 28 && speechFrame.height >= 28)
        #expect(closeFrame.width >= 28 && closeFrame.height >= 28)
        if sharedPointSize == nil {
          #expect(abs(bannerFrame.height - 64) <= 1)
          #expect(micFrame.minY == speechFrame.minY)
          #expect(micFrame.maxX < speechFrame.minX)
        } else {
          #expect(micFrame.height > 28 && speechFrame.height > 28)
          #expect(micFrame.minY > speechFrame.maxY)
          #expect(micFrame.minX == speechFrame.minX)
          #expect(abs(micFrame.width - (bannerFrame.width - 20)) <= 1)
          #expect(micFrame.width == speechFrame.width)
          #expect(bannerFrame.height > 64)
        }

        _ = mic.perform(press)
        _ = recognition.perform(press)
        try Self.press(dismiss, in: host)
        #expect(activated == [microphone, speech, dismiss])
      }
    }

    @Test func darkFontPickerFiltersWithoutCommittingAndUsesNativeReturnAndEscape() throws {
      let theme = FleckThemeSnapshot.resolve(
        colorTheme: .monochrome, mode: .dark, systemAppearance: .dark,
        reduceTransparency: false, increasedContrast: false
      )
      let chrome = NotesSolidChrome(theme: theme, appearance: .solid)
      for (node, query, mixed) in [
        ("7PM-0", "", false), ("8I3-0", "times", false),
        ("8IL-0", "zzzz", false), ("8J0-0", "", true),
      ] {
        var commits: [String] = []
        var cancels = 0
        let picker = FontFamilyPickerController(
          currentFamily: "Times", isMixed: mixed, targetLabel: "Selected text",
          notesChrome: chrome, onCommit: { commits.append($0) }, onCancel: { cancels += 1 }
        )
        let height: CGFloat = query.isEmpty && !mixed ? 266 : 244
        let window = NSWindow(
          contentRect: .init(x: -10_000, y: -10_000, width: 280, height: height),
          styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = picker.view
        defer {
          window.contentView = nil
          window.close()
        }
        picker.searchField.stringValue = query
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        #expect(picker.preferredContentSize == NSSize(width: 280, height: height))
        window.setContentSize(picker.preferredContentSize)
        picker.view.layoutSubtreeIfNeeded()
        #expect(picker.view.bounds.size == NSSize(width: 280, height: height))
        if node == "7PM-0" {
          let scroll = try #require(picker.view.subviews.flatMap(\.subviews).compactMap { $0 as? NSScrollView }.first)
          let table = try #require(scroll.documentView as? NSTableView)
          #expect(table.rows(in: scroll.documentVisibleRect).location == 0)
          #expect(table.rows(in: scroll.documentVisibleRect).length >= 6)
          let bar = try #require(scroll.verticalScroller)
          let lastOrigin = table.bounds.height - scroll.contentView.bounds.height
          try #require(lastOrigin > 0)
          #expect(scroll.scrollerStyle == .overlay)
          for origin in [lastOrigin / 2, lastOrigin, 0] {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: origin))
            scroll.reflectScrolledClipView(scroll.contentView)
            #expect(abs(scroll.documentVisibleRect.minY - origin) <= 1)
            #expect(abs(scroll.contentView.frame.maxX - scroll.bounds.maxX) <= 1)
            #expect(scroll.contentView.frame.maxX > bar.frame.maxX)
            #expect(abs(table.frame.width - scroll.contentView.bounds.width) <= 1)
            let knob = bar.rect(for: .knob)
            #expect(knob.width >= 8)
            #expect(bar.visibleRect.insetBy(dx: 2, dy: 1).contains(knob))
            #expect(scroll.bounds.maxX - bar.frame.maxX == 4)
          }
        }
        try Self.captureIfRequested(picker.view, name: node)
        #expect(commits.isEmpty)
        let keyResponder = NSTextView()
        if query == "times" {
          #expect(picker.control(
            picker.searchField, textView: keyResponder, doCommandBy: #selector(NSResponder.moveDown(_:))
          ))
          #expect(commits.isEmpty)
          #expect(picker.control(
            picker.searchField, textView: keyResponder, doCommandBy: #selector(NSResponder.insertNewline(_:))
          ))
          #expect(commits == ["Times New Roman"])
        } else if query == "zzzz" {
          #expect(picker.control(
            picker.searchField, textView: keyResponder, doCommandBy: #selector(NSResponder.insertNewline(_:))
          ))
          #expect(commits.isEmpty)
        }
        #expect(picker.control(
          picker.searchField, textView: keyResponder, doCommandBy: #selector(NSResponder.cancelOperation(_:))
        ))
        #expect(cancels == 1)
      }
    }

    @Test func darkFontSearchKeepsItsFieldEditorInsideTheNativeSearchTextRect() throws {
      let theme = FleckThemeSnapshot.resolve(
        colorTheme: .monochrome, mode: .dark, systemAppearance: .dark,
        reduceTransparency: false, increasedContrast: false
      )
      let picker = FontFamilyPickerController(
        currentFamily: "Times", isMixed: false, targetLabel: "Selected text",
        notesChrome: NotesSolidChrome(theme: theme, appearance: .solid),
        onCommit: { _ in }, onCancel: {}
      )
      let window = NSWindow(
        contentRect: .init(x: -10_000, y: -10_000, width: 280, height: 244),
        styleMask: .borderless, backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      window.contentView = picker.view
      defer {
        window.contentView = nil
        window.close()
      }
      let field = picker.searchField
      let sharedEditor = try #require(window.fieldEditor(true, for: nil) as? NSTextView)
      let previousCaretColor = sharedEditor.insertionPointColor
      field.stringValue = "times"
      picker.view.layoutSubtreeIfNeeded()
      let idleOutline = field.layer?.borderColor
      #expect(window.makeFirstResponder(field))
      let cell = try #require(field.cell as? NSSearchFieldCell)
      let editor = try #require(field.currentEditor() as? NSTextView)
      #expect(field.convert(editor.bounds, from: editor) == cell.searchTextRect(forBounds: field.bounds))
      #expect(editor.insertionPointColor == .white)
      #expect(field.layer?.borderColor != idleOutline)
      #expect(window.makeFirstResponder(nil))
      #expect(field.layer?.borderColor == idleOutline)
      #expect(sharedEditor.insertionPointColor == previousCaretColor)
    }

    @Test func restoringFromTrashKeepsTheActiveNoteInMemoryAndOnDisk() async throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("synthetic-trash-" + UUID().uuidString, isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let store = LocalStore(rootURL: root)
      let active = Note(title: "Editing")
      let discarded = Note(title: "Recovery fixture")
      _ = try await store.save(
        workspace: Workspace(notes: [active], selectedNoteID: active.id),
        preferences: AppPreferences(), trashedNotes: [discarded]
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let entry = try #require(state.trashedNotes.first)
      let restore = try #require(state.restore(entry, selectsRestoredNote: false))
      await restore.value
      #expect(state.workspace.selectedNoteID == active.id)
      #expect(state.workspace.notes.contains { $0.id == discarded.id })
      #expect(state.trashedNotes.isEmpty)
      let reopened = try await store.loadSnapshot()
      #expect(reopened.workspace.selectedNoteID == active.id)
      #expect(reopened.workspace.notes.contains { $0.id == discarded.id })
      #expect(try await store.loadTrash().isEmpty)
    }

    @Test func refinedTrashUsesNativeOverlayAndKeepsTheActiveNote() async throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("synthetic-trash-overlay-" + UUID().uuidString, isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let calendar = Calendar(identifier: .gregorian)
      let rows = [
        ("Early ideas", 10, 20, 8, 5),
        ("Reading notes", 11, 12, 16, 18),
        ("Launch plan", 11, 18, 9, 41),
      ]
      let now = try #require(calendar.date(from: DateComponents(
        year: 2026, month: 11, day: 18, hour: 23, minute: 55
      )))
      let (workspace, active) = try Self.graphiteWorkspace()
      for (index, (title, month, day, hour, minute)) in rows.enumerated() {
        let date = try #require(calendar.date(from: DateComponents(
          year: 2026, month: month, day: day, hour: hour, minute: minute
        )))
        try await LocalStore(rootURL: root, now: { date }).save(
          workspace: workspace, preferences: Self.graphitePreferences,
          trashedNotes: [Note(title: title, folderID: workspace.folders[0].id)],
          generation: UInt64(index + 1)
        )
      }
      let store = LocalStore(rootURL: root, now: { now })
      let failure = FirstRestoreFailure()
      let state = AppState(store: store, restoreOperation: { row, workspace, preferences, generation in
        try await failure.check()
        return try await store.restore(row, into: workspace, preferences: preferences, generation: generation)
      })
      await state.waitUntilInitialLoad()
      state.agentActivityIndicator.receive(.began(requestID: UUID(), profileID: UUID()))
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        ZStack {
          NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
            .disabled(true)
            .accessibilityHidden(true)
          TrashPanelOverlay(onDone: {}, now: { now })
        }
        .frame(width: 686, height: 436)
        .environment(\.locale, Locale(identifier: "en_US"))
      })
      let window = NSWindow(
        contentRect: .init(x: -10_000, y: -10_000, width: 686, height: 436),
        styleMask: .borderless, backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .darkAqua)
      window.contentView = host
      window.orderBack(nil)
      defer {
        window.contentView = nil
        window.close()
      }
      func settle() async {
        for _ in 0..<40 {
          host.layoutSubtreeIfNeeded()
          await Task.yield()
        }
      }
      do {
        await settle()
        #expect(state.trashedNotes.map(\.note.title) == rows.reversed().map { $0.0 })
        try Self.captureIfRequested(host, name: "9OD-0")
        state.saveError = "Unrelated editor error"
        await state.refreshTrash()
        #expect(state.saveError == "Unrelated editor error")
        #expect(state.trashUpdateError == nil)
        let first = try #require(state.trashedNotes.first)
        let failed = try #require(state.restore(first, selectsRestoredNote: false))
        await failed.value
        #expect(state.trashUpdateError == "The file couldn’t be saved.")
        #expect(state.trashedNotes.contains { $0.id == first.id })
        await settle()
        try Self.captureIfRequested(host, name: "A7N-0")
        for (index, entry) in state.trashedNotes.enumerated() {
          let task = try #require(state.restore(entry, selectsRestoredNote: false))
          await task.value
          await settle()
          if index == 0 { try Self.captureIfRequested(host, name: "9UZ-0") }
        }
        #expect(state.trashedNotes.isEmpty)
        #expect(state.trashUpdateError == nil)
        #expect(state.workspace.selectedNoteID == active.id)
        try Self.captureIfRequested(host, name: "A1F-0")
      } catch {
        await runtime.shutdown()
        throw error
      }
      await runtime.shutdown()
    }

    private actor FirstRestoreFailure {
      private var shouldFail = true

      func check() throws {
        guard shouldFail else { return }
        shouldFail = false
        throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
          NSLocalizedDescriptionKey: "The file couldn’t be saved."
        ])
      }
    }

    private static func selectedTabSource(in view: NSView, noteID: UUID) -> ReorderSourceHostingView? {
      if let source = view as? ReorderSourceHostingView, source.noteID == noteID { return source }
      return view.subviews.lazy.compactMap { selectedTabSource(in: $0, noteID: noteID) }.first
    }

    private static func bitmap(of view: NSView) throws -> NSBitmapImageRep {
      let bitmap = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width), pixelsHigh: Int(view.bounds.height),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
      ))
      bitmap.size = view.bounds.size
      view.displayIfNeeded()
      view.cacheDisplay(in: view.bounds, to: bitmap)
      return bitmap
    }

    private static func evidenceDirectory() throws -> URL? {
      let environment = ProcessInfo.processInfo.environment
      guard environment["FLECK_NATIVE_CAPTURE_QA"] == "1",
        let path = environment["FLECK_EDITOR_EVIDENCE_DIR"]
      else { return nil }
      let folder = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
      let run = folder.deletingLastPathComponent()
      try #require(folder.lastPathComponent == "evidence")
      for (key, leaf) in [("HOME", "home"), ("TMPDIR", "tmp")] {
        let value = try #require(environment[key])
        let directory = URL(fileURLWithPath: value, isDirectory: true).standardizedFileURL
        try #require(directory.path == run.appendingPathComponent(leaf).path)
      }
      for directory in [run, folder, run.appendingPathComponent("home"), run.appendingPathComponent("tmp")] {
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        try #require(values.isDirectory == true && values.isSymbolicLink == false)
        let mode = try #require(FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber)
        try #require(mode.intValue & 0o777 == 0o700)
      }
      return folder
    }

    private static func captureIfRequested(_ view: NSView, name: String) throws {
      guard let folder = try evidenceDirectory() else { return }
      try writeBitmap(bitmap(of: view), in: folder, name: name)
    }

    private static func writeBitmap(_ bitmap: NSBitmapImageRep, in folder: URL, name: String) throws {
      let png = try #require(bitmap.representation(using: .png, properties: [:]))
      try png.write(to: folder.appendingPathComponent(name + ".png"), options: .withoutOverwriting)
    }

    private static func captureCompositedWindow(_ window: NSWindow, name: String) async throws {
      guard let destination = try evidenceDirectory() else { return }
      try await captureCompositedWindow(
        number: CGWindowID(window.windowNumber), size: window.frame.size,
        folder: destination, name: name
      )
    }

    private nonisolated static func captureCompositedWindow(
      number: CGWindowID, size: CGSize, folder: URL, name: String
    ) async throws {
      guard #available(macOS 14.4, *) else { throw CocoaError(.featureUnsupported) }
      let clock = ContinuousClock()
      let deadline = clock.now.advanced(by: .seconds(3))
      repeat {
        try await Task.sleep(for: .milliseconds(70))
        let content = try await SCShareableContent.currentProcess
        if let own = content.windows.first(where: {
          $0.windowID == number && $0.isOnScreen
            && $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
        }) {
          let filter = SCContentFilter(desktopIndependentWindow: own)
          let image: CGImage
          if #available(macOS 26, *) {
            let config = SCScreenshotConfiguration()
            config.showsCursor = false
            config.ignoreShadows = true
            let output = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
            image = try #require(output.sdrImage)
            if name.hasPrefix("native-") {
              config.includeChildWindows = false
              let control = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
              try writeCapture(try #require(control.sdrImage), in: folder, name: name + "-control")
            }
          } else {
            let config = SCStreamConfiguration()
            config.width = Int(size.width)
            config.height = Int(size.height)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
          }
          let frames = content.windows.filter {
            $0.isOnScreen && $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
          }.map { "\($0.windowID):\($0.frame)" }
          print("COMPOSITOR \(name): bounds=\(filter.contentRect), scale=\(filter.pointPixelScale), output=\(image.width)×\(image.height), windows=\(frames)")
          try writeCapture(image, in: folder, name: name)
          if #available(macOS 26, *), filter.pointPixelScale > 1 {
            let config = SCScreenshotConfiguration()
            config.width = Int((Double(image.width) / Double(filter.pointPixelScale)).rounded(.up))
            config.height = Int((Double(image.height) / Double(filter.pointPixelScale)).rounded(.up))
            config.showsCursor = false
            config.ignoreShadows = true
            let output = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
            try writeCapture(try #require(output.sdrImage), in: folder, name: name + "-1x")
          }
          return
        }
      } while clock.now < deadline
      throw CocoaError(.featureUnsupported)
    }

    private nonisolated static func writeCapture(_ image: CGImage, in folder: URL, name: String) throws {
      let buffer = NSMutableData()
      guard let destination = CGImageDestinationCreateWithData(buffer, "public.png" as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
      }
      CGImageDestinationAddImage(destination, image, nil)
      guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
      try (buffer as Data).write(to: folder.appendingPathComponent(name + ".png"), options: .withoutOverwriting)
    }

    private static func accessibilityString(_ element: NSObject, property: String) -> String? {
      let getter = NSSelectorFromString(property)
      guard element.responds(to: getter) else { return nil }
      return element.perform(getter)?.takeUnretainedValue() as? String
    }

    private static func accessibilityElements(in root: NSObject, label: String? = nil) -> [NSObject] {
      let children = NSSelectorFromString("accessibilityChildren")
      var seen: Set<ObjectIdentifier> = []
      func find(in element: NSObject) -> [NSObject] {
        guard seen.insert(ObjectIdentifier(element)).inserted else { return [] }
        let name = accessibilityName(element)
        let match = name != nil && (label == nil || name == label) ? [element] : []
        guard element.responds(to: children),
          let items = element.perform(children)?.takeUnretainedValue() as? [NSObject]
        else { return match }
        return match + items.flatMap { find(in: $0) }
      }
      return find(in: root)
    }

    private static func accessibilityName(_ element: NSObject) -> String? {
      let isStaticText = accessibilityString(element, property: "accessibilityRole")
        == NSAccessibility.Role.staticText.rawValue
      for property in isStaticText ? ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"]
        : ["accessibilityLabel", "accessibilityTitle"]
      {
        let getter = NSSelectorFromString(property)
        guard element.responds(to: getter),
          let value = element.perform(getter)?.takeUnretainedValue() else { continue }
        if let text = value as? String, !text.isEmpty { return text }
        if let text = value as? NSAttributedString, !text.string.isEmpty { return text.string }
      }
      return nil
    }

    private static func expectChartMetadataHidden(
      in editor: NSTextView, marker: String, visible: [String]
    ) throws {
      let manager = try #require(editor.layoutManager)
      manager.ensureLayout(for: try #require(editor.textContainer))
      let text = editor.string as NSString
      let markerRange = text.range(of: marker)
      try #require(markerRange.location != NSNotFound)
      let glyphs = manager.glyphRange(forCharacterRange: markerRange, actualCharacterRange: nil)
      try #require(glyphs.length > 0)
      #expect((glyphs.location..<NSMaxRange(glyphs)).allSatisfy {
        manager.propertyForGlyph(at: $0) == .controlCharacter
      }, "The saved chart metadata should not draw in the note")
      let start = manager.location(forGlyphAt: glyphs.location).x
      let end = manager.location(forGlyphAt: NSMaxRange(glyphs) - 1).x
      #expect(abs(end - start) < 0.5, "The saved chart metadata should take no width")
      let value = try #require(editor.accessibilityValue()) as NSString
      #expect(value.length == text.length)
      #expect(value.substring(with: markerRange).trimmingCharacters(in: .whitespaces).isEmpty)
      #expect(
        editor.accessibilityString(for: markerRange)?.trimmingCharacters(in: .whitespaces).isEmpty == true
      )
      #expect(!value.contains("fleck-table-chart v1") || visible.contains(marker))
      for phrase in visible {
        let range = text.range(of: phrase, options: .backwards)
        try #require(range.location != NSNotFound && range != markerRange)
        let phraseGlyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        #expect((phraseGlyphs.location..<NSMaxRange(phraseGlyphs)).allSatisfy {
          manager.propertyForGlyph(at: $0) != .controlCharacter
        }, "\(phrase) should stay visible")
        #expect(value.substring(with: range) == phrase)
      }
    }

    private static func inlineChartHosts(in view: NSView) -> [NSView] {
      let identifier = accessibilityString(view, property: "accessibilityIdentifier")
        ?? view.accessibilityAttributeValue(NSAccessibility.Attribute(rawValue: "AXIdentifier")) as? String
      let own = identifier == "FleckInlineNoteChart" ? [view] : []
      return own + view.subviews.flatMap { inlineChartHosts(in: $0) }
    }

    private static func waitForInlineChart(
      in document: NativeEditorDocumentView, host: NSView, title: String? = nil
    ) async throws -> NSView {
      for _ in 0..<40 {
        host.layoutSubtreeIfNeeded()
        for card in inlineChartHosts(in: document) where !card.isHidden && card.frame.height > 0 {
          if let title, accessibilityElements(in: card, label: title).isEmpty { continue }
          return card
        }
        try await Task.sleep(for: .milliseconds(20))
      }
      Issue.record("No FleckInlineNoteChart host laid out in the editor document")
      throw CocoaError(.featureUnsupported)
    }

    private static func waitForEditor(
      _ commands: EditorCommands, in window: NSWindow, host: NSView, body: String
    ) async throws -> NSTextView {
      for _ in 0..<40 {
        host.layoutSubtreeIfNeeded()
        if let editor = commands.textView, editor.window === window, editor.string == body {
          return editor
        }
        try await Task.sleep(for: .milliseconds(20))
      }
      Issue.record("The fixture window never showed the expected note body")
      throw CocoaError(.featureUnsupported)
    }

    private static func settle(_ view: NSView) async throws {
      for _ in 0..<20 {
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
      }
    }

    private static func awaitKeyWindow(_ window: NSWindow) async throws {
      NSApp.activate()
      window.makeKeyAndOrderFront(nil)
      for _ in 0..<60 {
        if window.isKeyWindow { return }
        try await Task.sleep(for: .milliseconds(25))
      }
      try #require(window.isKeyWindow, "Fixture has no key window (app active: \(NSApp.isActive))")
    }

    private static func titleField(in view: NSView, title: String) -> NSTextField? {
      if let field = view as? NSTextField, field.stringValue == title, field.isEditable { return field }
      return view.subviews.lazy.compactMap { titleField(in: $0, title: title) }.first
    }

    private static func movePointer(in window: NSWindow, to screenFrame: CGRect) throws {
      let point = window.convertPoint(fromScreen: CGPoint(x: screenFrame.midX, y: screenFrame.midY))
      let event = try #require(NSEvent.mouseEvent(
        with: .mouseMoved, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 0, pressure: 0
      ))
      window.acceptsMouseMovedEvents = true
      NSApp.postEvent(event, atStart: true)
    }

    private static func moveDesktopPointer(to screenPoint: CGPoint, in window: NSWindow) async throws {
      let display = try #require(window.screen)
      let displayID = try #require(display.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
      let bounds = CGDisplayBounds(displayID.uint32Value)
      try #require(window.isKeyWindow && window.frame.contains(screenPoint) && display.frame.contains(screenPoint))
      try #require(CGDisplayMoveCursorToPoint(displayID.uint32Value, CGPoint(
        x: (screenPoint.x - display.frame.minX) * bounds.width / display.frame.width,
        y: (display.frame.maxY - screenPoint.y) * bounds.height / display.frame.height
      )) == .success)
      window.acceptsMouseMovedEvents = true
      let event = try #require(NSEvent.mouseEvent(with: .mouseMoved,
        location: window.convertPoint(fromScreen: screenPoint), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
      NSApp.postEvent(event, atStart: false)
      try await Task.sleep(for: .milliseconds(120))
      #expect(hypot(NSEvent.mouseLocation.x - screenPoint.x, NSEvent.mouseLocation.y - screenPoint.y) <= 2)
    }

    private static func click(at screenPoint: CGPoint, in window: NSWindow) throws {
      try #require(window.isKeyWindow && window.frame.contains(screenPoint))
      for kind: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(with: kind,
          location: window.convertPoint(fromScreen: screenPoint), modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        NSApp.postEvent(event, atStart: false)
      }
    }

    private static func postKey(
      _ key: String, code: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow
    ) throws {
      let event = try #require(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: modifiers,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code
      ))
      NSApp.postEvent(event, atStart: false)
    }

    private static func chartAccessibilityActions(in root: NSObject) -> [NSAccessibilityCustomAction] {
      let actionsSelector = NSSelectorFromString("accessibilityCustomActions")
      let childrenSelector = NSSelectorFromString("accessibilityChildren")
      var result: [NSAccessibilityCustomAction] = []
      var seen: Set<ObjectIdentifier> = []
      func visit(_ element: NSObject) {
        guard seen.insert(ObjectIdentifier(element)).inserted else { return }
        if element.responds(to: actionsSelector),
          let actions = element.perform(actionsSelector)?.takeUnretainedValue()
            as? [NSAccessibilityCustomAction]
        {
          result.append(contentsOf: actions)
        }
        guard element.responds(to: childrenSelector),
          let items = element.perform(childrenSelector)?.takeUnretainedValue() as? [NSObject]
        else { return }
        items.forEach(visit)
      }
      visit(root)
      return result
    }

    private static func hasChartAction(_ name: String, in root: NSObject) -> Bool {
      chartAccessibilityActions(in: root).contains { $0.name == name }
    }

    @discardableResult
    private static func performChartAction(_ name: String, in root: NSObject) -> Bool {
      guard let action = chartAccessibilityActions(in: root).first(where: { $0.name == name }),
        let handler = action.handler
      else { return false }
      return handler()
    }

    private static func press(_ label: String, in root: NSObject) throws {
      let element = try #require(accessibilityElements(in: root, label: label).first)
      let action = NSSelectorFromString("accessibilityPerformPress")
      try #require(element.responds(to: action))
      _ = element.perform(action)
    }

    private static func visiblePopover(
      owning window: NSWindow, previouslyVisible: Set<ObjectIdentifier>, contains label: String,
      includeOwner: Bool = true
    ) async throws -> NSWindow {
      func candidates() -> [NSWindow] {
        ((window.childWindows ?? []) + NSApp.windows).filter {
          $0 !== window && $0.isVisible && !previouslyVisible.contains(ObjectIdentifier($0))
        }
      }
      let clock = ContinuousClock()
      let deadline = clock.now.advanced(by: .seconds(2))
      repeat {
        if let child = (candidates() + (includeOwner ? [window] : [])).first(where: { child in
          guard let view = child.contentView else { return false }
          return !accessibilityElements(in: view, label: label).isEmpty
        }) { return child }
        try await Task.sleep(for: .milliseconds(25))
      } while clock.now < deadline
      let labels = candidates().compactMap(\.contentView).flatMap { accessibilityElements(in: $0) }
        .compactMap { accessibilityName($0) }
      Issue.record("No new visible window contains \(label); found \(labels)")
      throw CocoaError(.featureUnsupported)
    }

    private static func verifyNotesOptions(in root: NSObject, owner: NSWindow) async throws {
      let actions = [
        "Add File Shortcut…", "Import Text or Markdown…", "Export Markdown…", "Export Plain Text…",
        "Export Rich Text…", "Trash…", "Dictation History", "Agent Activity",
      ]
      let responder = owner.firstResponder
      for _ in 0..<3 {
        let menu = try await trackNativeNotesOptions(in: root, owner: owner)
        let visibleItems = menu.items.filter { !$0.isHidden }
        #expect(visibleItems.filter { !$0.isSeparatorItem }.map(\.title) == actions)
        #expect(visibleItems.filter(\.isSeparatorItem).count == 3)
        #expect(NSApp.keyWindow === owner)
        #expect(owner.firstResponder === responder)
      }
    }

    enum NativeMenuTrackingExpectation {
      case dismisses
      case staysOpen
    }

    @MainActor private final class NativeOptionsProbe: NSObject {
      let owner: NSWindow
      let matchingItem: String
      let action: String?
      let duringTracking: ((NSMenu) throws -> Void)?
      let expectation: NativeMenuTrackingExpectation?
      var menu: NSMenu?
      var beginNotifications = 0
      var endNotifications = 0
      var didEndTracking = false
      var didDriveMenu = false
      var cancelledForCleanup = false
      var observedMenuStillTracking = false
      var captureError: (any Error)?

      init(owner: NSWindow, matchingItem: String, action: String?, expectation: NativeMenuTrackingExpectation?,
        duringTracking: ((NSMenu) throws -> Void)?
      ) {
        self.owner = owner
        self.matchingItem = matchingItem
        self.action = action
        self.expectation = expectation
        self.duringTracking = duringTracking
      }

      func cancelForCleanup() {
        guard !didEndTracking, let menu else { return }
        cancelledForCleanup = true
        menu.cancelTracking()
      }

      @objc func beginTracking(_ notification: Notification) {
        beginNotifications += 1
        guard owner.isKeyWindow,
          let menu = notification.object as? NSMenu,
          menu.items.contains(where: { $0.title == matchingItem })
        else { return }
        self.menu = menu
        let drive = Timer(timeInterval: 0.05, repeats: false) { [weak self] _ in
          MainActor.assumeIsolated {
            guard let self, let menu = self.menu, !self.didEndTracking else { return }
            self.didDriveMenu = true
            do { try self.duringTracking?(menu) } catch { self.captureError = error }
            if let action = self.action,
              let index = menu.items.firstIndex(where: {
                $0.isEnabled && ($0.title == action || $0.title.hasPrefix(action + " — "))
              })
            {
              menu.performActionForItem(at: index)
            } else if let action = self.action {
              Issue.record("Native menu does not expose enabled action \(action)")
            }
            switch self.expectation {
            case .dismisses:
              break
            case .staysOpen:
              let inspect = Timer(timeInterval: 0.25, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                  guard let self, !self.didEndTracking else { return }
                  self.observedMenuStillTracking = true
                  self.cancelForCleanup()
                }
              }
              RunLoop.main.add(inspect, forMode: .eventTracking)
              RunLoop.main.add(inspect, forMode: .common)
            case nil:
              self.cancelForCleanup()
            }
          }
        }
        RunLoop.main.add(drive, forMode: .eventTracking)
        RunLoop.main.add(drive, forMode: .common)
      }

      @objc func endTracking(_ notification: Notification) {
        endNotifications += 1
        if let menu = notification.object as? NSMenu, self.menu === menu {
          didEndTracking = true
        }
      }
    }

    private static func trackNativeNotesOptions(
      in root: NSObject, owner: NSWindow, choosing action: String? = nil
    ) async throws -> NSMenu {
      try await trackNativeNotesMenu("Options", matchingItem: "Import Text or Markdown…",
        in: root, owner: owner, choosing: action)
    }

    private static func chooseNoteDataCommand(_ title: String, in root: NSObject, owner: NSWindow) async throws {
      _ = try await trackNativeNotesMenu(
        "More formatting", matchingItem: title, in: root, owner: owner,
        openWithAccessibility: true
      ) { menu in
        let index = try #require(menu.items.firstIndex { $0.title == title && $0.isEnabled })
        menu.performActionForItem(at: index)
      }
    }

    static func trackNativeNotesMenu(
      _ label: String, matchingItem: String, in root: NSObject, owner: NSWindow, choosing action: String? = nil,
      expecting expectation: NativeMenuTrackingExpectation? = nil,
      openWithAccessibility: Bool = false,
      pointerLeadingInset: CGFloat? = nil,
      duringTracking: ((NSMenu) throws -> Void)? = nil
    ) async throws -> NSMenu {
      let probe = NativeOptionsProbe(owner: owner, matchingItem: matchingItem, action: action, expectation: expectation,
        duringTracking: duringTracking)
      let center = NotificationCenter.default
      center.addObserver(probe, selector: #selector(NativeOptionsProbe.beginTracking(_:)),
        name: NSMenu.didBeginTrackingNotification, object: nil)
      center.addObserver(probe, selector: #selector(NativeOptionsProbe.endTracking(_:)),
        name: NSMenu.didEndTrackingNotification, object: nil)
      let watchdog = Timer(timeInterval: 1, repeats: false) { _ in
        MainActor.assumeIsolated {
          guard !probe.didEndTracking, owner.isKeyWindow else { return }
          if probe.menu != nil { probe.cancelForCleanup() }
          else if let escape = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: owner.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53
          ) {
            NSApp.postEvent(escape, atStart: true)
          }
        }
      }
      RunLoop.main.add(watchdog, forMode: .eventTracking)
      RunLoop.main.add(watchdog, forMode: .common)
      defer {
        watchdog.invalidate()
        center.removeObserver(probe)
      }
      if openWithAccessibility {
        try press(label, in: root)
      } else {
        let screenFrame = try #require(hostedNotesAccessibilityFrame(labeled: label, in: root))
        let frame = owner.convertFromScreen(screenFrame)
        let x = pointerLeadingInset.map { frame.minX + $0 } ?? frame.midX
        try clickHostedNotesControl(atWindowPoint: NSPoint(x: x, y: frame.midY), in: owner)
      }
      let deadline = ContinuousClock.now + .seconds(2)
      while !probe.didEndTracking && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(25))
      }
      try #require(
        probe.menu != nil,
        """
        The native Notes \(label) menu did not begin matching tracking \
        (begin notifications: \(probe.beginNotifications), end: \(probe.endNotifications), \
        owning window key: \(owner.isKeyWindow), active app: \(NSApp.isActive))
        """
      )
      try #require(
        probe.didEndTracking,
        """
        The native Notes \(label) menu began tracking but did not end \
        (drive ran: \(probe.didDriveMenu), cleanup requested: \(probe.cancelledForCleanup), \
        end notifications: \(probe.endNotifications))
        """
      )
      try #require(probe.didDriveMenu, "The native Notes \(label) menu closed before the test drove it")
      switch expectation {
      case .dismisses:
        #expect(!probe.cancelledForCleanup, "The native Notes \(label) menu did not dismiss on its own")
      case .staysOpen:
        #expect(probe.observedMenuStillTracking, "The native Notes \(label) menu dismissed early")
      case nil:
        break
      }
      if let error = probe.captureError { throw error }
      return try #require(probe.menu)
    }

    private static func verifyNotesHistory(
      window: NSWindow, host: NSObject, runtime: DictationRuntime, note: Note
    ) async throws {
      let history = runtime.historyController
      let timestamp = Date()
      let saved = DictationHistoryRecord(
        id: UUID(), mode: .smartCapture, engine: .standard,
        startedAt: timestamp.addingTimeInterval(-10), completedAt: timestamp,
        rawTranscript: "um ship the first beta on friday check the notes before sharing",
        cleanedTranscript: "Ship the first beta on Friday. Check the notes before sharing.",
        cleanupOutcome: .cleaned, destination: .init(noteID: note.id, title: note.title),
        insertionOutcome: .saved
      )
      let fallback = DictationHistoryRecord(
        id: UUID(), mode: .smartCapture, engine: .standard,
        startedAt: timestamp.addingTimeInterval(-100), completedAt: timestamp.addingTimeInterval(-90),
        rawTranscript: "Check the launch notes and make sure the download link is correct.",
        cleanupOutcome: .usedRaw, insertionOutcome: .unsaved
      )
      try #require(await history.save(saved))
      try #require(await history.save(fallback))
      _ = try await trackNativeNotesOptions(in: host, owner: window, choosing: "Dictation History")
      let content = try #require(window.contentView)
      defer { try? press("Close", in: content) }
      func escape() async throws {
        let event = try #require(NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
          windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
          charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        NSApp.sendEvent(event)
        try await settle(content)
      }
      try await settle(content)
      try #require(window.attachedSheet == nil)
      let close = try #require(accessibilityElements(in: content, label: "Close").first)
      let closeFrame = try #require((close.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue)
      let labelWidth = ("Close" as NSString).size(withAttributes: [
        .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
      ]).width
      #expect(closeFrame.width >= labelWidth + 14)
      try #require(close.responds(to: NSSelectorFromString("isAccessibilityFocused")))
      #expect((close.value(forKey: "accessibilityFocused") as? Bool) == false)
      try await captureCompositedWindow(window, name: "history-saved-and-raw")
      #expect(!accessibilityElements(in: content, label: "Not saved to a note").isEmpty)
      #expect(!accessibilityElements(in: content, label: note.title).isEmpty)
      #expect(accessibilityElements(in: content, label: "You said").isEmpty)
      try press("Clear History…", in: content)
      try await captureCompositedWindow(window, name: "history-clear-confirmation")
      #expect(window.attachedSheet == nil)
      #expect(!accessibilityElements(in: content, label: "Clear all dictation history?").isEmpty)
      try press("Cancel", in: content)
      #expect(history.records.count == 2)
      try await settle(content)
      try press("Clear History…", in: content)
      try await settle(content)
      try await escape()
      #expect(window.isVisible)
      #expect(accessibilityElements(in: content, label: "Clear all dictation history?").isEmpty)
      try #require(!accessibilityElements(in: content, label: "Close").isEmpty)
      try await escape()
      #expect(window.isVisible)
      #expect(accessibilityElements(in: content, label: "Close").isEmpty)
      _ = try await trackNativeNotesOptions(in: host, owner: window, choosing: "Dictation History")
      try await settle(content)
      try press("Clear History…", in: content)
      try await Task.sleep(for: .milliseconds(120))
      try press("Clear History", in: content)
      let deadline = ContinuousClock.now + .seconds(2)
      while !history.records.isEmpty, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(25))
      }
      #expect(history.records.isEmpty)
      try await captureCompositedWindow(window, name: "history-empty")
      #expect(!accessibilityElements(in: content, label: "No dictations yet").isEmpty)
      #expect(accessibilityElements(in: content, label: "Clear History…").isEmpty)
      try press("Close", in: content)
      try await settle(content)
      #expect(window.isVisible)
      #expect(accessibilityElements(in: content, label: "No dictations yet").isEmpty)
    }

    @Test(.serialized)
    func offscreenInlineHostsAreCulledAndRevealedByScrollFindAndOutput() async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let table = NoteMarkdownTable(
        headers: ["Week", "Replies"], rows: (1...8).map { ["Row \($0)", "\($0)"] },
        alignments: [.none, .trailing]
      )
      let spec = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")
      let markdown = try #require(table.markdown(lineEnding: "\n"))
      let marker = try #require(spec.markdownMarker())
      var source = "Opening paragraph.\n\n"
      for index in 1...10 { source += "Section \(index)\n\n\(markdown)\n\n\(marker)\n\n" }
      source += "Closing paragraph."
      let note = Note(title: "Culling fixture", body: source)
      let store = LocalStore(rootURL: root)
      try await store.save(
        workspace: Workspace(notes: [note], selectedNoteID: note.id, folders: []),
        preferences: Self.graphitePreferences
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
      })
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 460, height: 436),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .darkAqua)
      window.contentView = host
      window.center()
      defer {
        window.contentView = nil
        window.close()
      }
      try await Self.awaitKeyWindow(window)
      let editor = try await Self.waitForEditor(commands, in: window, host: host, body: source)
      let document = try #require(editor.superview as? NativeEditorDocumentView)
      let scrollView = try #require(editor.enclosingScrollView)
      try await Self.settle(host)

      func hosts() -> [any InlineCullableHost] {
        document.subviews.compactMap { $0 as? any InlineCullableHost }.filter(\.isLaidOut)
      }
      func visibleHosts() -> [any InlineCullableHost] {
        hosts().filter { !$0.isHidden }
      }
      func scroll(to offset: CGFloat) async throws {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        try await Self.settle(host)
      }

      let laidOut = hosts()
      try #require(laidOut.count >= 20)
      let viewport = scrollView.documentVisibleRect
      let margin = viewport.height * InlineHostCulling.marginInViewports
      let reach = viewport.insetBy(dx: 0, dy: -margin)
      for entry in laidOut {
        #expect(entry.isHidden == !reach.intersects(entry.frame), "host at \(entry.frame) at top")
      }
      #expect(laidOut.contains { $0.isHidden })
      #expect(laidOut.contains { !$0.isHidden })

      func expectVisibleHostsRevealed(_ label: String) {
        let onScreen = scrollView.documentVisibleRect
        for entry in hosts() where onScreen.intersects(entry.frame) {
          #expect(!entry.isHidden, "\(label): host at \(entry.frame) is on screen but hidden")
        }
      }
      for offset in [900, 3000, 200, 6000, 0, 1500] as [CGFloat] {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        expectVisibleHostsRevealed("synchronously after jumping to \(offset)")
      }
      try await scroll(to: 0)

      let section = (source as NSString).range(of: "Section 8")
      editor.scrollRangeToVisible(section)
      try await Self.settle(host)
      let moved = scrollView.documentVisibleRect
      #expect(moved.minY > viewport.minY)
      let nearby = moved.insetBy(dx: 0, dy: -moved.height * InlineHostCulling.marginInViewports)
      for entry in hosts() {
        #expect(entry.isHidden == !nearby.intersects(entry.frame), "host at \(entry.frame) after scrolling to a match")
      }
      #expect(hosts().contains { !$0.isHidden && moved.intersects($0.frame) })

      try await scroll(to: 0)
      #expect(hosts().contains { $0.isHidden })
      _ = document.dataWithPDF(inside: document.bounds)
      #expect(hosts().allSatisfy { !$0.isHidden })

      try await scroll(to: moved.minY)
      try await scroll(to: 0)
      #expect(hosts().contains { $0.isHidden })
      document.beginDocument()
      #expect(hosts().allSatisfy { !$0.isHidden })
    }

    @Test(.serialized)
    func shiftedInlineHostsKeepFreshLayoutAfterTypingAndUndo() async throws {
      let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: root) }
      let table = NoteMarkdownTable(
        headers: ["Week", "Replies"], rows: (1...8).map { ["Row \($0)", "\($0)"] },
        alignments: [.none, .trailing]
      )
      let spec = NoteTableChartSpec(
        kind: .bar, title: "Replies", categoryHeader: "Week", valueHeader: "Replies")
      let markdown = try #require(table.markdown(lineEnding: "\n"))
      let marker = try #require(spec.markdownMarker())
      var source = "Opening paragraph.\n\n"
      for index in 1...10 { source += "Section \(index)\n\n\(markdown)\n\n\(marker)\n\n" }
      source += "Closing paragraph."
      let note = Note(title: "Culling fixture", body: source)
      let store = LocalStore(rootURL: root)
      try await store.save(
        workspace: Workspace(notes: [note], selectedNoteID: note.id, folders: []),
        preferences: Self.graphitePreferences
      )
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      let runtime = DictationRuntime(
        appState: state, applicationSupportURL: root, modifierMonitor: ReadyNotesFixtureMonitor()
      )
      let commands = EditorCommands()
      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        NotesPanel(dictationRuntime: runtime, sizing: .container, editorCommands: commands)
      })
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 460, height: 436),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .darkAqua)
      window.contentView = host
      window.center()
      defer {
        window.contentView = nil
        window.close()
      }
      try await Self.awaitKeyWindow(window)
      let editor = try await Self.waitForEditor(commands, in: window, host: host, body: source)
      let document = try #require(editor.superview as? NativeEditorDocumentView)
      let scrollView = try #require(editor.enclosingScrollView)
      try await Self.settle(host)

      func geometry() -> [String] {
        document.subviews.compactMap { $0 as? any InlineCullableHost }.filter(\.isLaidOut)
          .map { "\(Int($0.frame.minX)),\(Int($0.frame.minY)),\(Int($0.frame.width)),\(Int($0.frame.height))" }
          .sorted()
      }
      func settleFully() async throws {
        try await Self.settle(host)
        editor.layoutManager?.ensureLayout(for: editor.textContainer!)
        try await Self.settle(host)
      }
      struct Snapshot: Equatable {
        var hosts: [String]
        var tallLines: [String]
      }
      func tallLines() -> [String] {
        guard let manager = editor.layoutManager, let container = editor.textContainer else { return [] }
        manager.ensureLayout(for: container)
        let text = editor.string as NSString
        var lines: [String] = []
        var ordinal = 0
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byParagraphs) {
          _, range, _, _ in
          defer { ordinal += 1 }
          guard range.location < text.length,
            manager.glyphIndexForCharacter(at: range.location) < manager.numberOfGlyphs
          else { return }
          let fragment = manager.lineFragmentRect(
            forGlyphAt: manager.glyphIndexForCharacter(at: range.location), effectiveRange: nil)
          guard fragment.height > 40 else { return }
          lines.append("\(ordinal):\(Int(fragment.height.rounded()))@\(Int(fragment.minY.rounded()))")
        }
        return lines
      }
      func snapshot() -> Snapshot { Snapshot(hosts: geometry(), tallLines: tallLines()) }
      func fresh() async throws -> Snapshot {
        let all = NSRange(location: 0, length: (editor.string as NSString).length)
        editor.layoutManager?.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
        editor.layoutManager?.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        (scrollView as? NativeEditorScrollView)?.relayoutDocument()
        try await settleFully()
        return snapshot()
      }
      func expectLiveMatchesFresh(_ step: String) async throws {
        try await settleFully()
        let live = snapshot()
        let reference = try await fresh()
        #expect(live == reference, "live layout after \(step) differs from a fresh one")
      }
      try #require(window.makeFirstResponder(editor))
      let undo = try #require(editor.undoManager)
      let groupsByEvent = undo.groupsByEvent
      undo.groupsByEvent = false
      defer { undo.groupsByEvent = groupsByEvent }
      undo.removeAllActions()
      func insert(_ text: String, in range: NSRange) {
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
        editor.breakUndoCoalescing()
        editor.insertText(text, replacementRange: range)
        editor.breakUndoCoalescing()
      }
      editor.setSelectedRange(NSRange(location: 0, length: 0))
      try await settleFully()
      let initial = snapshot()
      try #require(initial.hosts.count >= 20)
      #expect(initial.tallLines.count >= initial.hosts.count, "every inline host needs its own tall line")
      for typed in ["x", "y", "z"] {
        insert(typed, in: editor.selectedRange())
        try await expectLiveMatchesFresh("typing \(typed)")
      }
      let base = "xyz" + source
      #expect(editor.string == base)
      let baseSnapshot = snapshot()
      var undone = 0
      while editor.string != source, undone < 3 {
        try #require(undo.canUndo, "typing left the document in a state history cannot rewind")
        undo.undo()
        undone += 1
        try await expectLiveMatchesFresh("undoing typed characters")
      }
      #expect(undone >= 1, "typing registered no undo group")
      #expect(editor.string == source)
      #expect(snapshot().hosts == initial.hosts)
      var redone = 0
      while editor.string != base, redone < 3 {
        try #require(undo.canRedo, "undoing left the document in a state history cannot replay")
        undo.redo()
        redone += 1
        try await expectLiveMatchesFresh("redoing typed characters")
      }
      #expect(redone >= 1, "typing registered no redo group")
      #expect(editor.string == base)

      let steps = [
        (name: "return before the first table", anchor: markdown, relative: 0, span: 0,
         replacement: "\n"),
        (name: "multi-paragraph paste", anchor: "Opening paragraph.",
         relative: "Opening paragraph.".count, span: 0,
         replacement: "alpha beta gamma\n\nsecond paragraph"),
        (name: "whole section cut", anchor: "Section 4\n\n\(markdown)\n\n\(marker)\n\n",
         relative: 0, span: -1, replacement: ""),
      ]
      var expected = base
      var texts: [String] = []
      var forward: [Snapshot] = []
      for step in steps {
        let anchor = (editor.string as NSString).range(of: step.anchor)
        try #require(anchor.location != NSNotFound, "the fixture lost its \(step.name) anchor")
        let range = NSRange(
          location: anchor.location + step.relative, length: step.span < 0 ? anchor.length : step.span)
        insert(step.replacement, in: range)
        expected = (expected as NSString).replacingCharacters(in: range, with: step.replacement)
        try await settleFully()
        #expect(editor.string == expected, "\(step.name) landed in the wrong place")
        texts.append(expected)
        forward.append(snapshot())
      }
      try await expectLiveMatchesFresh("the live structural sequence")

      let stageTexts = [base] + texts
      let stageSnapshots = [baseSnapshot] + forward
      var stage = stageTexts.count - 1
      var rewind = 0
      while stage > 0, rewind < steps.count {
        try #require(undo.canUndo, "a structural edit left history with nothing to undo")
        undo.undo()
        rewind += 1
        try await settleFully()
        let reached = try #require(stageTexts.firstIndex(of: editor.string), "undo produced text no stage had")
        #expect(reached < stage, "undo moved the document forward")
        #expect(snapshot() == stageSnapshots[reached], "undoing to stage \(reached) left a stale layout")
        stage = reached
      }
      #expect(stage == 0, "undo did not rewind every structural edit")
      var replay = 0
      while stage < stageTexts.count - 1, replay < steps.count {
        try #require(undo.canRedo, "a structural edit left history with nothing to redo")
        undo.redo()
        replay += 1
        try await settleFully()
        let reached = try #require(stageTexts.firstIndex(of: editor.string), "redo produced text no stage had")
        #expect(reached > stage, "redo moved the document backward")
        #expect(snapshot() == stageSnapshots[reached], "redoing to stage \(reached) left a stale layout")
        stage = reached
      }
      #expect(stage == stageTexts.count - 1, "redo did not replay every structural edit")
      try await expectLiveMatchesFresh("the end of the undo history")
      #expect(snapshot().hosts == forward[forward.count - 1].hosts)
    }

  }

  private final class NotesEvidenceWindow: NSWindow {
    override var canBecomeKey: Bool { true }
  }

  @MainActor
  final class ReadyNotesFixtureMonitor: ModifierKeyMonitoring {
    var transitionHandler: ((ModifierKeyTransition) -> Void)?
    var stateHandler: ((ModifierMonitorState) -> Void)?
    var accessGranted: Bool { true }

    func start() throws { stateHandler?(.running) }
    func stop() { stateHandler?(.stopped) }
    func requestAccess() -> Bool { true }
  }
#endif
