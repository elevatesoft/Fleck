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
  itemCount: Int, selected: Int?, anchorBottomInset: CGFloat? = nil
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
  anchor.present(items, edge: .leading, matchesAnchorWidth: true)
  try #require(anchor.isPresented)
  let panel = try #require(window.childWindows?.first)
  return (anchor, window, anchorRect, panel)
}

@MainActor
@Test func settingsDropdownCapsALongListToTheScreenBelowItsAnchorAndScrolls() throws {
  let shown = try presentDropdown(itemCount: 80, selected: 60, anchorBottomInset: 372)
  defer {
    shown.anchor.dismiss()
    shown.window.close()
  }
  let visible = try #require(shown.window.screen ?? NSScreen.main).visibleFrame
  let room = shown.anchorRect.minY - 4 - 8 - visible.minY
  #expect((354...366).contains(room))
  #expect(shown.panel.frame.height <= room + 0.5)
  #expect(abs(shown.panel.frame.maxY - (shown.anchorRect.minY - 4)) < 0.5)
  #expect(shown.panel.frame.minY >= visible.minY - 0.5)
  #expect(shown.panel.frame.height < 80 * 30)
  #expect(abs(shown.panel.frame.width - shown.anchorRect.width) < 0.5)
}

@MainActor
@Test func settingsDropdownKeepsAShortListAtItsNaturalHeightBelowItsAnchor() throws {
  let shown = try presentDropdown(itemCount: 3, selected: 1)
  defer {
    shown.anchor.dismiss()
    shown.window.close()
  }
  #expect(abs(shown.panel.frame.maxY - (shown.anchorRect.minY - 4)) < 0.5)
  #expect(shown.panel.frame.height < 140)
  #expect(shown.panel.frame.height > 80)
}

@MainActor
@Test func settingsDropdownCapsToTheActualRoomBelowANearBottomAnchor() throws {
  let shown = try presentDropdown(itemCount: 40, selected: 2, anchorBottomInset: 56)
  defer {
    shown.anchor.dismiss()
    shown.window.close()
  }
  let visible = try #require(shown.window.screen ?? NSScreen.main).visibleFrame
  let room = shown.anchorRect.minY - 4 - 8 - visible.minY
  #expect((36...52).contains(room))
  #expect(shown.panel.frame.height <= room + 0.5)
  #expect(abs(shown.panel.frame.maxY - (shown.anchorRect.minY - 4)) < 0.5)
  #expect(abs(shown.panel.frame.minY - (visible.minY + 8)) < 0.5)
  #expect(abs(shown.panel.frame.width - shown.anchorRect.width) < 0.5)
}

@MainActor
@Test func settingsDropdownRevealsANearEndSelectionWhenItOpens() throws {
  let previousAXEnhancedUserInterface = enableHostedAccessibility()
  defer { restoreHostedAccessibility(previousAXEnhancedUserInterface) }
  let shown = try presentDropdown(itemCount: 80, selected: 76, anchorBottomInset: 372)
  defer {
    shown.anchor.dismiss()
    shown.window.close()
  }
  let visible = try #require(shown.window.screen ?? NSScreen.main).visibleFrame
  let room = shown.anchorRect.minY - 4 - 8 - visible.minY
  #expect((354...366).contains(room))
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
