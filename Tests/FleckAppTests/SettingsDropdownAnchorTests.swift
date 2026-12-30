import AppKit
import SwiftUI
import Testing
@testable import FleckApp

@MainActor
@Test func settingsDropdownClosesWhenItsScrollViewMoves() throws {
  _ = NSApplication.shared
  let frame = NSRect(x: 60, y: 60, width: 240, height: 160)
  let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  let scroll = NSScrollView(frame: NSRect(origin: .zero, size: frame.size))
  let document = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 480))
  scroll.documentView = document
  window.contentView = scroll

  let anchor = SettingsDropdownAnchor()
  let host = NSHostingView(rootView: SettingsDropdownAnchorView(anchor: anchor))
  host.frame = NSRect(x: 8, y: 48, width: 120, height: 28)
  document.addSubview(host)
  host.layoutSubtreeIfNeeded()
  defer {
    anchor.dismiss()
    window.close()
  }

  let screen = try #require(
    window.screen ?? NSScreen.main, "the scroll-dismiss fixture window must be on a screen")
  let visible = screen.visibleFrame
  let initialAnchor = window.convertToScreen(host.convert(host.bounds, to: nil))
  window.setFrameOrigin(NSPoint(
    x: visible.minX + 60,
    y: window.frame.minY + visible.minY + 212 - initialAnchor.minY
  ))
  let anchorRect = window.convertToScreen(host.convert(host.bounds, to: nil))
  let room = anchorRect.minY - 4 - 8 - visible.minY
  try #require(
    visible.contains(anchorRect) && room >= 40,
    "the scroll-dismiss fixture needs usable room below its anchor, got \(room)")

  anchor.present([SettingsDropdownItem(title: "Option", action: {})], edge: .leading)
  try #require(anchor.isPresented)

  var origin = scroll.contentView.bounds.origin
  origin.y += origin.y > 0 ? -32 : 32
  scroll.contentView.scroll(to: origin)

  #expect(scroll.contentView.bounds.origin == origin)
  #expect(!anchor.isPresented)
}

@MainActor
private func presentDropdown(
  itemCount: Int, selected: Int?, anchorBottomInset: CGFloat? = nil,
  edge: SettingsDropdownEdge = .leading, matchesAnchorWidth: Bool = true
) throws -> (
  anchor: SettingsDropdownAnchor, window: NSWindow, anchorRect: NSRect, panel: NSWindow
) {
  _ = NSApplication.shared
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
    styleMask: [.borderless], backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  let content = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
  window.contentView = content
  let anchor = SettingsDropdownAnchor()
  let host = NSHostingView(rootView: SettingsDropdownAnchorView(anchor: anchor))
  host.frame = NSRect(x: 16, y: 140, width: 200, height: 30)
  content.addSubview(host)
  window.makeKeyAndOrderFront(nil)
  let screen = try #require(window.screen ?? NSScreen.main)
  if let anchorBottomInset {
    window.setFrameTopLeftPoint(NSPoint(
      x: screen.visibleFrame.minX + 80,
      y: screen.visibleFrame.minY + anchorBottomInset + window.frame.height - host.frame.minY
    ))
  } else {
    window.setFrameTopLeftPoint(
      NSPoint(x: screen.visibleFrame.minX + 80, y: screen.visibleFrame.maxY - 40)
    )
  }
  host.layoutSubtreeIfNeeded()
  let anchorRect = window.convertToScreen(host.convert(host.bounds, to: nil))
  let items = (0..<itemCount).map { index in
    SettingsDropdownItem(title: "Synthetic item \(index)", isSelected: index == selected, action: {})
  }
  anchor.present(items, edge: edge, matchesAnchorWidth: matchesAnchorWidth)
  try #require(anchor.isPresented)
  let panel = try #require(window.childWindows?.first)
  return (anchor, window, anchorRect, panel)
}

@MainActor
@Test func settingsDropdownCapsALongListToTheScreenBelowItsAnchorAndScrolls() throws {
  let shown = try presentDropdown(itemCount: 80, selected: 60)
  defer {
    shown.anchor.dismiss()
    shown.window.close()
  }
  let visible = try #require(shown.window.screen ?? NSScreen.main).visibleFrame
  let room = shown.anchorRect.minY - 4 - 8 - visible.minY
  #expect(room > 100)
  #expect(shown.panel.frame.height <= room + 0.5)
  #expect(abs(shown.panel.frame.maxY - (shown.anchorRect.minY - 4)) < 0.5)
  #expect(shown.panel.frame.minY >= visible.minY - 0.5)
  #expect(shown.panel.frame.height < 80 * 30)
  #expect(abs(shown.panel.frame.width - shown.anchorRect.width) < 0.5)
}

@MainActor
@Test(arguments: [nil as Int?, 170])
func settingsDropdownKeepsAShortListAtItsNaturalHeightBelowItsAnchor(bottomInset: Int?) throws {
  let shown = try presentDropdown(
    itemCount: 3, selected: 1, anchorBottomInset: bottomInset.map { CGFloat($0) })
  defer {
    shown.anchor.dismiss()
    shown.window.close()
  }
  #expect(abs(shown.panel.frame.maxY - (shown.anchorRect.minY - 4)) < 0.5)
  #expect(shown.panel.frame.height < 140)
  #expect(shown.panel.frame.height > 80)
}

@MainActor
@Test func settingsDropdownUsesTheLargerSideAboveANearBottomAnchorAndScrolls() throws {
  let shown = try presentDropdown(itemCount: 80, selected: 2, anchorBottomInset: 56)
  defer {
    shown.anchor.dismiss()
    shown.window.close()
  }
  let visible = try #require(shown.window.screen ?? NSScreen.main).visibleFrame
  #expect(abs(shown.panel.frame.minY - (shown.anchorRect.maxY + 4)) < 0.5)
  #expect(abs(shown.panel.frame.maxY - (visible.maxY - 8)) < 0.5)
  #expect(abs(shown.panel.frame.minX - shown.anchorRect.minX) < 0.5)
  #expect(abs(shown.panel.frame.width - shown.anchorRect.width) < 0.5)
  shown.panel.contentView?.layoutSubtreeIfNeeded()
  #expect(dropdownScrollView(in: shown.panel.contentView) != nil)
}

@MainActor
@Test func settingsActionDropdownFlipsAboveAndKeepsItsTrailingEdge() throws {
  let shown = try presentDropdown(
    itemCount: 3, selected: nil, anchorBottomInset: 56, edge: .trailing, matchesAnchorWidth: false)
  defer {
    shown.anchor.dismiss()
    shown.window.close()
  }
  #expect(abs(shown.panel.frame.minY - (shown.anchorRect.maxY + 4)) < 0.5)
  #expect(abs(shown.panel.frame.maxX - shown.anchorRect.maxX) < 0.5)
  #expect((80...140).contains(shown.panel.frame.height))
  #expect(dropdownScrollView(in: shown.panel.contentView) == nil)
}

@MainActor
@Test func settingsDropdownRevealsANearEndSelectionWhenItOpens() throws {
  let previousAXEnhancedUserInterface = enableHostedAccessibility()
  defer { restoreHostedAccessibility(previousAXEnhancedUserInterface) }
  let shown = try presentDropdown(itemCount: 80, selected: 76)
  defer {
    shown.anchor.dismiss()
    shown.window.close()
  }
  let visible = try #require(shown.window.screen ?? NSScreen.main).visibleFrame
  let room = shown.anchorRect.minY - 4 - 8 - visible.minY
  #expect(room > 100)
  #expect(abs(shown.panel.frame.height - room) < 0.5)
  for _ in 0..<20 {
    shown.panel.contentView?.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
  }
  let scroll = try #require(dropdownScrollView(in: shown.panel.contentView))
  let clip = scroll.contentView
  let document = try #require(scroll.documentView)
  let maxOffset = max(document.bounds.height - clip.bounds.height, 0)
  #expect(maxOffset > 100)
  let offset = clip.bounds.origin.y
  if document.isFlipped {
    #expect(offset > maxOffset * 0.5)
  } else {
    #expect(offset < maxOffset * 0.5)
  }
  let selectedRow = try #require(
    dropdownRowScreenFrame(labelled: "Synthetic item 76", in: shown.panel.contentView)
  )
  let viewport = shown.panel.convertToScreen(clip.convert(clip.bounds, to: nil))
  #expect(viewport.height > 100)
  #expect(selectedRow.intersects(viewport.insetBy(dx: 1, dy: 1)))
}

@MainActor
@Test func settingsDropdownMinimumHeightBoundStaysUnderAMeasuredPanel() throws {
  let shown = try presentDropdown(itemCount: 3, selected: 1)
  defer {
    shown.anchor.dismiss()
    shown.window.close()
  }
  let bound = SettingsDropdownMetrics.stackMinimumHeight(count: 3, typeSize: .large)
  #expect(bound > 0)
  #expect(bound <= shown.panel.frame.height + 0.5)
}

@MainActor
private func dropdownRowScreenFrame(
  labelled label: String, in view: NSView?, attempts: Int = 60
) -> CGRect? {
  guard let view else { return nil }
  for _ in 0..<attempts {
    if let element = dropdownAccessibilityElement(labelled: label, in: view),
      let frame = element.value(forKey: "accessibilityFrame") as? NSValue,
      frame.rectValue.width > 0, frame.rectValue.height > 0
    {
      return frame.rectValue
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
  }
  return nil
}

@MainActor
private func dropdownAccessibilityElement(labelled label: String, in root: NSObject) -> NSObject? {
  let children = NSSelectorFromString("accessibilityChildren")
  var seen: Set<ObjectIdentifier> = []
  func find(in element: NSObject) -> NSObject? {
    guard seen.insert(ObjectIdentifier(element)).inserted else { return nil }
    if dropdownAccessibilityLabel(element) == label { return element }
    guard element.responds(to: children),
      let items = element.perform(children)?.takeUnretainedValue() as? [NSObject]
    else { return nil }
    for item in items {
      if let match = find(in: item) { return match }
    }
    return nil
  }
  return find(in: root)
}

@MainActor
private func dropdownAccessibilityLabel(_ element: NSObject) -> String? {
  let getter = NSSelectorFromString("accessibilityLabel")
  guard element.responds(to: getter),
    let value = element.perform(getter)?.takeUnretainedValue()
  else { return nil }
  if let text = value as? String, !text.isEmpty { return text }
  if let text = value as? NSAttributedString, !text.string.isEmpty { return text.string }
  return nil
}

@MainActor
private func enableHostedAccessibility() -> Any? {
  let application = NSApplication.shared
  let attribute = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
  let previousValue = application.accessibilityAttributeValue(attribute)
  application.accessibilitySetValue(true, forAttribute: attribute)
  return previousValue
}

@MainActor
private func restoreHostedAccessibility(_ value: Any?) {
  NSApplication.shared.accessibilitySetValue(
    value,
    forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
  )
}

@MainActor
private func dropdownScrollView(in view: NSView?) -> NSScrollView? {
  guard let view else { return nil }
  if let scroll = view as? NSScrollView { return scroll }
  for subview in view.subviews {
    if let scroll = dropdownScrollView(in: subview) { return scroll }
  }
  return nil
}

@MainActor
private struct Flec573RoomFixture {
  let window: NSWindow
  let anchor: SettingsDropdownAnchor
  let field: NSTextField
  let anchorRect: NSRect
  let room: CGFloat

  func close() {
    anchor.dismiss()
    window.close()
  }
}

@MainActor
private func flec573RoomFixture(room: CGFloat) throws -> Flec573RoomFixture {
  _ = NSApplication.shared
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
    styleMask: [.titled], backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  let content = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
  window.contentView = content
  let anchor = SettingsDropdownAnchor()
  let host = NSHostingView(rootView: SettingsDropdownAnchorView(anchor: anchor))
  host.frame = NSRect(x: 16, y: 140, width: 200, height: 30)
  content.addSubview(host)
  let field = NSTextField(frame: NSRect(x: 16, y: 40, width: 200, height: 24))
  field.stringValue = "Synthetic"
  content.addSubview(field)
  window.makeKeyAndOrderFront(nil)
  let screen = try #require(window.screen ?? NSScreen.main, "the fixture window must be on a screen")
  host.layoutSubtreeIfNeeded()
  let initial = window.convertToScreen(host.convert(host.bounds, to: nil))
  window.setFrameOrigin(NSPoint(
    x: screen.visibleFrame.minX + 80,
    y: window.frame.minY + screen.visibleFrame.minY + room + 12 - initial.minY
  ))
  let anchorRect = window.convertToScreen(host.convert(host.bounds, to: nil))
  let measuredRoom = anchorRect.minY - 4 - 8 - screen.visibleFrame.minY
  return Flec573RoomFixture(
    window: window, anchor: anchor, field: field, anchorRect: anchorRect,
    room: measuredRoom)
}

@MainActor
private func flec573CaptureLiveEditor(
  _ fixture: Flec573RoomFixture
) throws -> (NSTextView, NSRange) {
  try #require(fixture.window.isKeyWindow, "the focus restoration fixture needs a key owner")
  try #require(fixture.window.makeFirstResponder(fixture.field))
  let editor = try #require(fixture.field.currentEditor() as? NSTextView)
  editor.setSelectedRange(NSRange(location: 3, length: 4))
  let selection = editor.selectedRange()
  fixture.anchor.rememberFieldForPress(fixture.field, selection: selection)
  fixture.window.makeFirstResponder(nil)
  return (editor, selection)
}

@Test(arguments: [-4, 1, 39]) @MainActor
func settingsDropdownFlipsWhenOneRowCannotFitBelowAndRestoresThePendingEditor(room: Int) throws {
  do {
    let fixture = try flec573RoomFixture(room: CGFloat(room))
    defer { fixture.close() }
    try #require(
      abs(fixture.room - CGFloat(room)) < 0.5,
      "fixture room \(fixture.room) must measure \(room)")
    let (editor, selection) = try flec573CaptureLiveEditor(fixture)
    #expect(fixture.field.currentEditor() == nil)

    fixture.anchor.present(
      [SettingsDropdownItem(title: "Option", action: {})], edge: .leading,
      matchesAnchorWidth: true)

    try #require(fixture.anchor.isPresented, "room \(room) must present above the anchor")
    let panel = try #require(fixture.window.childWindows?.first)
    #expect(abs(panel.frame.minY - (fixture.anchorRect.maxY + 4)) < 0.5)
    #expect(abs(panel.frame.width - fixture.anchorRect.width) < 0.5)

    panel.cancelOperation(nil)
    #expect(!fixture.anchor.isPresented)
    #expect(
      (fixture.window.childWindows ?? []).isEmpty,
      "Escape must not leave a child panel behind")
    let restoredEditor = try #require(
      fixture.field.currentEditor() as? NSTextView,
      "room \(room) must hand the pending editor back")
    #expect(restoredEditor === editor)
    #expect(fixture.window.firstResponder === restoredEditor)
    #expect(restoredEditor.selectedRange() == selection)
    #expect(fixture.field.stringValue == "Synthetic")
  }
}

@Test @MainActor
func settingsDropdownPresentsWithRoomForOneRow() throws {
  let fixture = try flec573RoomFixture(room: 44)
  defer { fixture.close() }
  try #require(abs(fixture.room - 44) <= 1, "fixture room \(fixture.room) must measure 44")
  let (editor, selection) = try flec573CaptureLiveEditor(fixture)

  fixture.anchor.present(
    [SettingsDropdownItem(title: "Option", isSelected: true, action: {})], edge: .leading,
    matchesAnchorWidth: true)

  try #require(fixture.anchor.isPresented, "44 pt of room must present the dropdown")
  let panel = try #require(fixture.window.childWindows?.first)
  #expect(panel.frame.height >= 40)
  #expect(panel.frame.maxY <= fixture.anchorRect.minY - 3.5)
  #expect(abs(panel.frame.width - fixture.anchorRect.width) <= 1)

  fixture.anchor.dismiss(restoringFocus: true)
  #expect(!fixture.anchor.isPresented)
  #expect((fixture.window.childWindows ?? []).isEmpty)
  let restoredEditor = try #require(fixture.field.currentEditor() as? NSTextView)
  #expect(restoredEditor === editor)
  #expect(fixture.window.firstResponder === restoredEditor)
  #expect(restoredEditor.selectedRange() == selection)
}
