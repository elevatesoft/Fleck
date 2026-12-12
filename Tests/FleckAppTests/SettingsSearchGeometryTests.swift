#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI
  import Testing

  @testable import FleckApp

  @MainActor
  struct SettingsSearchGeometryTests {
    private struct Ink: Equatable {
      var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min
      var isEmpty: Bool { minX > maxX }
      mutating func add(_ x: Int, _ y: Int) {
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
      }
    }

    private struct Frame {
      let rep: NSBitmapImageRep
      let scale: CGFloat

      func pixel(_ x: Int, _ y: Int) -> [Int] {
        var raw = [Int](repeating: 0, count: 4)
        rep.getPixel(&raw, atX: x, y: y)
        return raw
      }

      func ink(columns: Range<CGFloat>, background: [Int]) -> Ink {
        var ink = Ink()
        let x0 = Int((columns.lowerBound * scale).rounded(.down))
        let x1 = min(rep.pixelsWide, Int((columns.upperBound * scale).rounded(.up)))
        for y in 0..<rep.pixelsHigh {
          for x in max(0, x0)..<x1 {
            let p = pixel(x, y)
            if zip(p, background).contains(where: { abs($0 - $1) > 48 }) { ink.add(x, y) }
          }
        }
        return ink
      }

      func bytes(columns: Range<CGFloat>) -> [[Int]] {
        let x1 = min(rep.pixelsWide, Int((columns.upperBound * scale).rounded(.down)))
        var rows: [[Int]] = []
        for y in 0..<rep.pixelsHigh {
          rows.append((0..<x1).flatMap { pixel($0, y) })
        }
        return rows
      }
    }

    private struct Host: View {
      @State private var query = ""

      var body: some View {
        SettingsSearchField(
          query: $query, onMove: { _ in }, onSubmit: {}, onBeginEditing: {}, onFocusChange: { _ in }
        )
        .frame(width: 220, height: 32)
        .padding(16)
      }
    }

    private static func searchField(in view: NSView) -> NSSearchField? {
      if let field = view as? NSSearchField, field.accessibilityIdentifier() == "settings-search-field" {
        return field
      }
      return view.subviews.lazy.compactMap { searchField(in: $0) }.first
    }

    private static func wait(_ condition: () -> Bool) async throws -> Bool {
      for _ in 0..<120 {
        if condition() { return true }
        try await Task.sleep(for: .milliseconds(25))
      }
      return condition()
    }

    private final class ResultSelection: ObservableObject {
      @Published var target: SettingsSearchTarget?

      init(_ target: SettingsSearchTarget) { self.target = target }
    }

    private struct ResultHost: View {
      @ObservedObject var selection: ResultSelection
      let results: [SettingsSearchResult]
      let accent: SettingsAccentPresentation

      var body: some View {
        SettingsSearchResultsView(
          results: results, highlightedTarget: selection.target, accentPresentation: accent,
          onHighlight: { selection.target = $0 }, onActivate: { _ in }, onCancel: {},
          fromIconRail: true
        )
      }
    }

    @Test(arguments: [DynamicTypeSize.large, .accessibility3])
    func resultRowsFitTheViewportAndKeepOffscreenTargetsReachable(size: DynamicTypeSize) async throws {
      _ = NSApplication.shared
      let results = SettingsSearchIndex.catalog
      let first = try #require(results.first)
      let last = try #require(results.last)
      let selection = ResultSelection(first.target)
      let theme = FleckThemeSnapshot.resolve(
        colorTheme: .monochrome, mode: .dark, systemAppearance: .dark,
        reduceTransparency: false, increasedContrast: false
      )
      let host = NSHostingView(rootView: ResultHost(
        selection: selection, results: results, accent: SettingsAccentPresentation(theme: theme)
      )
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.fleckChromeAppearance, .solid)
      .environment(\.dynamicTypeSize, size))
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 262, height: 144), styleMask: [.borderless],
        backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      window.contentView = host
      window.orderBack(nil)
      defer {
        window.orderOut(nil)
        window.contentView = nil
      }

      func descendants(in view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
      }
      func visibleHighlight(_ target: SettingsSearchTarget) -> SettingsSearchProbe.ProbeView? {
        host.layoutSubtreeIfNeeded()
        return descendants(in: host).compactMap { $0 as? SettingsSearchProbe.ProbeView }.first {
          $0.probeIdentifier == "settings-search-highlight-\(target.identifier)" && !$0.visibleRect.isEmpty
        }
      }

      try #require(try await Self.wait { visibleHighlight(first.target) != nil })
      let table = try #require(descendants(in: host).compactMap { $0 as? NSTableView }.first)
      #expect(table.numberOfRows == results.count)
      let visibleRows = table.rows(in: table.visibleRect)
      #expect(visibleRows.location == 0)
      let rows = descendants(in: table).compactMap { $0 as? SettingsSearchProbe.ProbeView }.filter {
        $0.probeIdentifier.hasPrefix("settings-search-result-") && !$0.bounds.isEmpty
      }
      let height = try #require(rows.first).bounds.height
      if size == .large {
        #expect(height == 44)
      } else {
        #expect(height >= 76.56)
      }
      #expect(rows.allSatisfy { abs($0.bounds.height - height) <= 1 })
      let preparedRows = table.rows(in: table.preparedContentRect)
      try #require(preparedRows.location != NSNotFound)
      #expect(NSIntersectionRange(visibleRows, preparedRows) == visibleRows)
      #expect(preparedRows.length < results.count)
      var nativePreparedIDs: Set<String> = []
      table.enumerateAvailableRowViews { _, index in
        if NSLocationInRange(index, preparedRows), results.indices.contains(index) {
          nativePreparedIDs.insert("settings-search-result-\(results[index].target.identifier)")
        }
      }
      let probeIDs = Set(rows.map(\.probeIdentifier))
      #expect(probeIDs.count == rows.count)
      #expect(probeIDs.isSubset(of: nativePreparedIDs),
        "Expected no attached result rows beyond AppKit's prepared scrolling region")
      #expect(visibleHighlight(last.target) == nil)

      selection.target = last.target
      try #require(try await Self.wait { visibleHighlight(last.target) != nil })
      let middleIndex = results.count / 2
      let middle = results[middleIndex]
      selection.target = middle.target
      try #require(try await Self.wait {
        visibleHighlight(middle.target) != nil
          && abs(table.rect(ofRow: middleIndex).midY - table.visibleRect.midY) <= 4
      })
      selection.target = first.target
      try #require(try await Self.wait { visibleHighlight(first.target) != nil })
    }

    private static func render(_ field: NSSearchField) throws -> Frame {
      field.superview?.layoutSubtreeIfNeeded()
      field.displayIfNeeded()
      let rep = try #require(field.bitmapImageRepForCachingDisplay(in: field.bounds))
      field.cacheDisplay(in: field.bounds, to: rep)
      return Frame(rep: rep, scale: CGFloat(rep.pixelsWide) / field.bounds.width)
    }

    static func isIBeam(_ cursor: NSCursor?) -> Bool {
      guard let cursor else { return false }
      return cursor.hotSpot == NSCursor.iBeam.hotSpot && cursor.image.size == NSCursor.iBeam.image.size
    }

    static func moveDesktopPointer(
      to screenPoint: CGPoint, in window: NSWindow, insideWindow: Bool = true
    ) async throws {
      let display = try #require(window.screen)
      let displayID = try #require(
        display.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
      let bounds = CGDisplayBounds(displayID.uint32Value)
      try #require(window.isKeyWindow && window.frame.contains(screenPoint) == insideWindow && display.frame.contains(screenPoint))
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
      try await Task.sleep(for: .milliseconds(160))
      try #require(hypot(NSEvent.mouseLocation.x - screenPoint.x, NSEvent.mouseLocation.y - screenPoint.y) <= 2)
    }

    static func systemCursorIsIBeam(at point: NSPoint, in view: NSView) async throws -> Bool {
      let window = try #require(view.window)
      let screenPoint = window.convertPoint(toScreen: view.convert(point, to: nil))
      try await moveDesktopPointer(to: screenPoint, in: window)
      return isIBeam(NSCursor.currentSystem)
    }

    @Test(arguments: [true, false])
    func searchKeepsOneStationaryMagnifierAndAlignsCaretWithPlaceholder(dark: Bool) async throws {
      let application = NSApplication.shared
      let checksDesktopPointer = ProcessInfo.processInfo.environment["FLECK_NATIVE_CAPTURE_QA"] == "1"
      let previousPointer = checksDesktopPointer ? CGEvent(source: nil)?.location : nil
      defer { if let previousPointer { _ = CGWarpMouseCursorPosition(previousPointer) } }
      let previousPolicy = application.activationPolicy()
      if previousPolicy != .regular { #expect(application.setActivationPolicy(.regular)) }
      defer { _ = application.setActivationPolicy(previousPolicy) }
      let theme = FleckThemeSnapshot.resolve(
        colorTheme: .monochrome, mode: dark ? .dark : .light,
        systemAppearance: dark ? .dark : .light, reduceTransparency: false, increasedContrast: false
      )
      let host = NSHostingView(rootView: Host()
        .environment(\.fleckThemeSnapshot, theme)
        .environment(\.colorScheme, theme.colorScheme))
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 252, height: 64), styleMask: [.titled],
        backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      window.appearance = appearance
      window.contentView = host
      window.center()
      NSApp.activate(ignoringOtherApps: true)
      window.makeKeyAndOrderFront(nil)
      defer {
        window.contentView = nil
        window.orderOut(nil)
      }
      try #require(try await Self.wait {
        window.isKeyWindow && Self.searchField(in: host).map { $0.bounds.width > 100 } == true
      })
      let field = try #require(Self.searchField(in: host))
      let cell = try #require(field.cell as? NSSearchFieldCell)
      let textRect = cell.searchTextRect(forBounds: field.bounds)
      let buttonRect = cell.searchButtonRect(forBounds: field.bounds)
      let gutter: Range<CGFloat> = 0..<min(textRect.minX, 24)
      let text: Range<CGFloat> = 24..<(field.bounds.width - 40)

      let idle = try Self.render(field)
      let background = idle.pixel(Int((field.bounds.width - 48) * idle.scale), idle.rep.pixelsHigh / 2)
      let icon = idle.ink(columns: gutter, background: background)
      let placeholder = idle.ink(columns: text, background: background)
      try #require(!icon.isEmpty && !placeholder.isEmpty)
      let iconPixels = idle.bytes(columns: gutter)

      var observations = ["idle icon=\(icon) placeholderX=\(placeholder.minX) textRect=\(textRect) button=\(buttonRect)"]
      func expectStationaryIcon(_ frame: Frame, _ label: String) {
        let current = frame.ink(columns: gutter, background: background)
        observations.append("\(label) icon=\(current)")
        #expect(current == icon, "magnifier moved or doubled: \(label)")
        #expect(frame.bytes(columns: gutter) == iconPixels, "magnifier pixels changed: \(label)")
      }

      #expect(window.makeFirstResponder(field))
      let editor = try #require(field.currentEditor() as? NSTextView)
      editor.insertionPointColor = .clear
      try #require(try await Self.wait { window.firstResponder === editor })
      try await Task.sleep(for: .milliseconds(450))
      let focused = try Self.render(field)
      expectStationaryIcon(focused, "focused")
      #expect(focused.ink(columns: text, background: background) == placeholder, "placeholder moved on focus")

      let caretScreen = editor.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: nil)
      let caretX = field.convert(window.convertFromScreen(caretScreen).origin, from: nil).x

      editor.insertText("S", replacementRange: editor.selectedRange())
      try #require(try await Self.wait { field.stringValue == "S" })
      try await Task.sleep(for: .milliseconds(120))
      let typed = try Self.render(field)
      expectStationaryIcon(typed, "typed")
      let typedInk = typed.ink(columns: text, background: background)
      let layout = try #require(editor.layoutManager)
      let glyphX = field.convert(NSPoint(
        x: layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).minX
          + layout.location(forGlyphAt: 0).x + editor.textContainerOrigin.x, y: 0), from: editor).x
      observations.append("caretX=\(caretX) glyphX=\(glyphX) typedInkX=\(typedInk.minX)")
      #expect(abs(caretX - glyphX) <= 0.5, "caret is not at the first typed glyph")
      #expect(abs(typedInk.minX - placeholder.minX) <= 1, "typed text does not start where the placeholder starts")

      if checksDesktopPointer {
        #expect(try await Self.systemCursorIsIBeam(
          at: NSPoint(x: glyphX + 30, y: field.bounds.midY), in: field), "focused text is not an I-beam")
        #expect(!(try await Self.systemCursorIsIBeam(
          at: NSPoint(x: 13, y: field.bounds.midY), in: field)), "magnifier shows an I-beam")
      }

      #expect(window.makeFirstResponder(nil))
      try await Task.sleep(for: .milliseconds(120))
      let blurredQuery = try Self.render(field)
      expectStationaryIcon(blurredQuery, "blurred-query")
      #expect(abs(blurredQuery.ink(columns: text, background: background).minX - typedInk.minX) <= 1)

      field.stringValue = ""
      (field.delegate as? NSSearchFieldDelegate)?.controlTextDidChange?(
        Notification(name: NSControl.textDidChangeNotification, object: field))
      window.appearance = NSAppearance(named: dark ? .aqua : .darkAqua)
      host.layoutSubtreeIfNeeded()
      field.displayIfNeeded()
      window.appearance = appearance
      try await Task.sleep(for: .milliseconds(200))
      let reappeared = try Self.render(field)
      expectStationaryIcon(reappeared, "after-appearance-change")
      #expect(reappeared.ink(columns: text, background: background) == placeholder)

      if checksDesktopPointer {
        #expect(try await Self.systemCursorIsIBeam(
          at: NSPoint(x: CGFloat(placeholder.minX) / idle.scale + 20, y: field.bounds.midY), in: field),
          "unfocused text is not an I-beam")
        #expect(!(try await Self.systemCursorIsIBeam(
          at: NSPoint(x: 13, y: field.bounds.midY), in: field)), "magnifier shows an I-beam after blur")
      }
      field.controlSize = .regular
      #expect(window.makeFirstResponder(field))
      let regularEditor = try #require(field.currentEditor() as? NSTextView)
      try await Task.sleep(for: .milliseconds(200))
      let regularCaret = field.convert(window.convertFromScreen(regularEditor.firstRect(
        forCharacterRange: NSRange(location: 0, length: 0), actualRange: nil)).origin, from: nil).x
      observations.append("regular-metrics caretX=\(regularCaret)")
      #expect(abs(regularCaret - caretX) <= 0.5, "caret depends on native control metrics")
      expectStationaryIcon(try Self.render(field), "regular-metrics-focused")
      #expect(window.makeFirstResponder(nil))
      print("SETTINGS_SEARCH_GEOMETRY dark=\(dark) scale=\(idle.scale) " + observations.joined(separator: " | "))
    }
  }
#endif
