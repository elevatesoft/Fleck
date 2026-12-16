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
