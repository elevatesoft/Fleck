import AppKit
import SwiftUI
import Testing

@testable import FleckApp

@Test(.serialized) @MainActor
func changelogWindowRendersTheInstalledRelease() async throws {
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let catalog = try #require(
    FleckChangelog.load(
      contentsOf: root.appendingPathComponent("Sources/FleckApp/Resources/FleckChangelog.json")
    )
  )
  let theme = FleckThemeSnapshot.resolve(
    colorTheme: .monochrome,
    mode: .system,
    systemAppearance: .dark,
    reduceTransparency: false,
    increasedContrast: false
  )
  let mediaRoot = root.appendingPathComponent("Sources/FleckApp/Resources/FleckChangelogMedia")
  let host = NSHostingView(
    rootView: FleckChangelogWindowView(
      catalog: catalog, installedVersion: "1.13.2", mediaRoot: mediaRoot
    )
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.fleckUIFont, .system)
      .environment(\.colorScheme, .dark)
      .frame(width: 760, height: 820)
      .background(theme.color(.window))
  )
  host.frame = NSRect(x: 0, y: 0, width: 760, height: 820)
  let window = NSWindow(
    contentRect: host.frame,
    styleMask: [.titled, .closable],
    backing: .buffered,
    defer: false
  )
  window.contentView = host
  defer {
    window.contentView = nil
    window.orderOut(nil)
  }
  for _ in 0..<20 {
    host.layoutSubtreeIfNeeded()
    await Task.yield()
  }
  let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
  host.cacheDisplay(in: host.bounds, to: image)
  #expect(image.pixelsWide >= 760)
  #expect(image.pixelsHigh >= 820)

  let environment = ProcessInfo.processInfo.environment
  if let path = environment["FLECK_CHANGELOG_CAPTURE_PATH"] {
    try write(image, to: path)
  }
  if let path = environment["FLECK_CHANGELOG_CAPTURE_BOTTOM_PATH"] {
    let scroll = try #require(findScrollView(in: host, minimumWidth: 300))
    scrollToBottom(scroll)
    for _ in 0..<5 {
      host.layoutSubtreeIfNeeded()
      await Task.yield()
    }
    let bottom = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bottom)
    try write(bottom, to: path)
  }
}

@Test(.serialized) @MainActor
func changelogMediaShowsAPlaceholderWhenTheFileIsMissing() async throws {
  let item = FleckChangelogItem(
    type: .image,
    lead: nil,
    text: nil,
    file: "missing.jpg",
    alt: "Missing release image",
    width: 400,
    height: 300,
    sha256: String(repeating: "a", count: 64),
    credit: nil
  )
  let theme = FleckThemeSnapshot.resolve(
    colorTheme: .monochrome,
    mode: .system,
    systemAppearance: .dark,
    reduceTransparency: false,
    increasedContrast: false
  )
  let host = NSHostingView(
    rootView: ChangelogMediaView(
      item: item,
      mediaRoot: FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    )
    .environment(\.fleckThemeSnapshot, theme)
    .environment(\.fleckUIFont, .system)
    .frame(width: 400, height: 300)
  )
  host.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
  let window = NSWindow(
    contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false
  )
  window.contentView = host
  let attribute = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
  let previous = NSApplication.shared.accessibilityAttributeValue(attribute)
  NSApplication.shared.accessibilitySetValue(true, forAttribute: attribute)
  defer {
    NSApplication.shared.accessibilitySetValue(previous, forAttribute: attribute)
    window.contentView = nil
    window.orderOut(nil)
  }
  for _ in 0..<30 {
    host.layoutSubtreeIfNeeded()
    await Task.yield()
  }
  #expect(accessibilityIdentifiers(in: host).contains("changelog-media-placeholder"))
}

@MainActor
private func accessibilityIdentifiers(in root: NSObject) -> [String] {
  var pending = [root]
  var visited: Set<ObjectIdentifier> = []
  var identifiers: [String] = []
  while let object = pending.popLast() {
    guard visited.insert(ObjectIdentifier(object)).inserted, visited.count <= 512 else {
      continue
    }
    let selector = NSSelectorFromString("accessibilityIdentifier")
    if object.responds(to: selector),
      let value = object.perform(selector)?.takeUnretainedValue() as? String
    {
      identifiers.append(value)
    }
    let childrenSelector = NSSelectorFromString("accessibilityChildren")
    if object.responds(to: childrenSelector),
      let children = object.perform(childrenSelector)?.takeUnretainedValue() as? [Any]
    {
      pending.append(
        contentsOf: NSAccessibility.unignoredChildren(from: children).compactMap { $0 as? NSObject }
      )
    }
  }
  return identifiers
}

@MainActor
private func write(_ image: NSBitmapImageRep, to path: String) throws {
  let url = URL(fileURLWithPath: path)
  try FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(), withIntermediateDirectories: true
  )
  let png = try #require(image.representation(using: .png, properties: [:]))
  try png.write(to: url)
}

@MainActor
private func findScrollView(in view: NSView, minimumWidth: CGFloat) -> NSScrollView? {
  if let scroll = view as? NSScrollView, scroll.frame.width >= minimumWidth {
    return scroll
  }
  for subview in view.subviews {
    if let found = findScrollView(in: subview, minimumWidth: minimumWidth) {
      return found
    }
  }
  return nil
}

@MainActor
private func scrollToBottom(_ scroll: NSScrollView) {
  guard let document = scroll.documentView else { return }
  let clip = scroll.contentView
  let offset = max(0, document.bounds.height - clip.bounds.height)
  clip.scroll(to: NSPoint(x: 0, y: document.isFlipped ? offset : 0))
  scroll.reflectScrolledClipView(clip)
}
