import AppKit
import FleckCore
import SwiftUI
import Testing

@testable import FleckApp

@Suite(.serialized) @MainActor
struct WhatsNewRenderingTests {
  private static let resources = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Sources/FleckApp/Resources", isDirectory: true)
  private static let catalogURL = resources.appendingPathComponent("FleckChangelog.json")
  private static let mediaRoot = resources.appendingPathComponent("FleckChangelogMedia", isDirectory: true)

  private static let notes = BundledReleaseNotes(
    version: "1.15.0", title: "Edit tables, make charts, and keep more notes in view", bullets: [
      "Type straight into a table, move between cells with Tab or Return, and turn the table into a chart in one click.",
      "Open-note tabs start at the same width and shrink together as space runs out. Use the +N menu to jump to a hidden note without reordering.",
      "Background photos get blur, dimming, fade, and grain controls, and dark-theme buttons are easier to read.",
    ])
  private static let noImageNotes = BundledReleaseNotes(
    version: "1.13.1", title: "Custom Notes backgrounds and better image paste", bullets: [
      "Give Notes a background of your own.",
      "Copy an image in Finder and paste the picture itself into a note.",
      "Settings tidies update messages and lets you opt in to sharing limited usage data.",
    ])

  @Test func whatsNewOffscreenFixtures() async throws {
    let enhancedAX = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app = NSApplication.shared
    let previousAX = app.accessibilityAttributeValue(enhancedAX)
    app.accessibilitySetValue(true, forAttribute: enhancedAX)
    defer { app.accessibilitySetValue(previousAX, forAttribute: enhancedAX) }
    let environment = ProcessInfo.processInfo.environment
    let folder = environment["FLECK_WHATS_NEW_RENDER_DIR"].map {
      URL(fileURLWithPath: $0, isDirectory: true)
    }
    if let folder {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let catalog = try #require(FleckChangelog.load(contentsOf: Self.catalogURL))
    for notes in [try #require(Self.notes), try #require(Self.noImageNotes)] {
      let release = try #require(catalog.release(version: notes.version))
      let expectsImage = notes.version == "1.15.0"
      #expect(release.sections.flatMap(\.items).contains { $0.type == .image } == expectsImage)
      for colorTheme in [FleckColorTheme.monochrome, .capy] {
        for appearance in FleckThemeAppearance.allCases {
          for text in [DynamicTypeSize.large, .accessibility5] {
            let theme = FleckThemeSnapshot.resolve(
              colorTheme: colorTheme, mode: .system, systemAppearance: appearance,
              reduceTransparency: false, increasedContrast: false
            )
            let measure = environment["FLECK_WHATS_NEW_BASELINE"] == "1"
            let before = measure ? physicalFootprint() : 0
            let start = ContinuousClock.now
            var opened = 0
            let host = NSHostingView(rootView:
              AppWhatsNewSheet(
                notes: notes, onShowChangelog: { opened += 1 }, changelogURL: Self.catalogURL,
                mediaRoot: Self.mediaRoot, onDone: {}
              )
              .environment(\.fleckThemeSnapshot, theme)
              .environment(\.colorScheme, appearance == .dark ? .dark : .light)
              .environment(\.dynamicTypeSize, text)
              .environment(\.displayScale, 2)
              .fleckUIFontFamily(nil, size: text == .accessibility5
                ? AppPreferences.uiFontSizeRange.upperBound : AppPreferences.defaultUIFontSize)
              .fixedSize()
            )
            let window = NSWindow(
              contentRect: CGRect(x: 0, y: 0, width: 500, height: 440),
              styleMask: [.titled], backing: .buffered, defer: false
            )
            window.contentView = host
            defer { window.contentView = nil }
            let initialSize = host.fittingSize
            host.frame.size = initialSize
            host.layoutSubtreeIfNeeded()
            if expectsImage {
              let preview = try await waitForPreview(in: host)
              if text == .large {
                #expect(host.fittingSize.height - initialSize.height >= 140)
                #expect(host.fittingSize.height < 465)
              }
              try press(preview)
            } else {
              #expect(host.fittingSize == initialSize)
              #expect(element("app-whats-new-media", in: host) == nil)
            }
            try press(#require(element("app-whats-new-changelog", in: host)))
            #expect(opened == (expectsImage ? 2 : 1))
            if let folder {
              let size = text == .large ? "default" : "ax5"
              let name = "\(notes.version)-\(colorTheme.rawValue)-\(appearance.rawValue)-\(size)"
              host.frame.size = host.fittingSize
              host.layoutSubtreeIfNeeded()
              let bitmap = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(ceil(host.bounds.width * 2)),
                pixelsHigh: Int(ceil(host.bounds.height * 2)), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0
              ))
              bitmap.size = host.bounds.size
              host.cacheDisplay(in: host.bounds, to: bitmap)
              if measure && expectsImage {
                print("WHATS_NEW_READY \(name) \(start.duration(to: .now)) \(physicalFootprint() - before)")
              }
              let data = try #require(bitmap.representation(using: .png, properties: [:]))
              try data.write(to: folder.appendingPathComponent(name + ".png"))
              if expectsImage, text == .accessibility5, let scroll = summaryScroll(in: host),
                let document = scroll.documentView, document.bounds.height > scroll.contentView.bounds.height
              {
                let clip = scroll.contentView
                let end = document.bounds.height - clip.bounds.height
                clip.scroll(to: CGPoint(x: 0, y: document.isFlipped ? end : 0))
                scroll.reflectScrolledClipView(clip)
                host.layoutSubtreeIfNeeded()
                await Task.yield()
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let endData = try #require(bitmap.representation(using: .png, properties: [:]))
                try endData.write(to: folder.appendingPathComponent(name + "-scrolled.png"))
              }
            }
          }
        }
      }
    }
  }

  @Test func whatsNewThumbnailDecodesAtDisplaySize() throws {
    let url = Self.mediaRoot.appendingPathComponent("1500f57b791e2b02.jpg")
    let samples = ProcessInfo.processInfo.environment["FLECK_WHATS_NEW_BASELINE"] == "1" ? 11 : 1
    for trial in 0..<samples {
      let bannerStart = ContinuousClock.now
      let banner = try #require(WhatsNewBannerImage.decode(
        at: url, pixelSize: CGSize(width: 920, height: 280), sourceAspectRatio: 1
      ))
      let bannerElapsed = bannerStart.duration(to: .now)
      #expect(banner.width == 920 && banner.height == 280)
      if samples > 1 {
        print("WHATS_NEW_BANNER \(trial) \(bannerElapsed) \(banner.bytesPerRow * banner.height)")
      }
      for edge in [192, nil] as [Int?] {
        let start = ContinuousClock.now
        let image = try #require(ChangelogMediaArtwork.decode(at: url, maximumPixelEdge: edge))
        let elapsed = start.duration(to: .now)
        let expected = edge ?? 1400
        #expect(image.width == expected && image.height == expected)
        if samples > 1 {
          print("WHATS_NEW_DECODE \(trial) \(expected) \(elapsed) \(image.bytesPerRow * image.height)")
        }
      }
    }
  }

  @Test func whatsNewOpenBaseline() throws {
    guard ProcessInfo.processInfo.environment["FLECK_WHATS_NEW_BASELINE"] == "1" else { return }
    let notes = try #require(Self.notes)
    for trial in 0..<11 {
      try autoreleasepool {
        let before = physicalFootprint()
        let start = ContinuousClock.now
        let host = NSHostingView(rootView: AppWhatsNewSheet(
          notes: notes, onShowChangelog: {}, changelogURL: Self.catalogURL,
          mediaRoot: Self.mediaRoot, onDone: {}
        ))
        let size = host.fittingSize
        host.frame.size = size
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let elapsed = start.duration(to: .now)
        let after = physicalFootprint()
        #expect(size.width == 500 && size.height > 0)
        print("WHATS_NEW_OPEN \(trial) \(elapsed) \(after - before)")
      }
    }
  }

  private func waitForPreview<Content>(in host: NSHostingView<Content>) async throws -> NSObject {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    repeat {
      host.frame.size = host.fittingSize
      host.layoutSubtreeIfNeeded()
      if let preview = element("app-whats-new-media", in: host) { return preview }
      try await Task.sleep(for: .milliseconds(10))
    } while ContinuousClock.now < deadline
    return try #require(element("app-whats-new-media", in: host))
  }

  private func summaryScroll(in view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    for child in view.subviews {
      if let scroll = summaryScroll(in: child) { return scroll }
    }
    return nil
  }

  private func press(_ object: NSObject) throws {
    let action = NSSelectorFromString("accessibilityPerformPress")
    try #require(object.responds(to: action))
    _ = object.perform(action)
  }

  private func element(_ identifier: String, in host: NSView) -> NSObject? {
    let id = NSSelectorFromString("accessibilityIdentifier")
    let children = NSSelectorFromString("accessibilityChildren")
    var pending: [NSObject] = [host]
    var visited: Set<ObjectIdentifier> = []
    while let object = pending.popLast() {
      guard visited.insert(ObjectIdentifier(object)).inserted else { continue }
      if object.responds(to: id), object.perform(id)?.takeUnretainedValue() as? String == identifier {
        return object
      }
      if object.responds(to: children),
        let items = object.perform(children)?.takeUnretainedValue() as? [NSObject]
      {
        pending.append(contentsOf: items)
      }
    }
    return nil
  }

  private func physicalFootprint() -> Int64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    #expect(status == KERN_SUCCESS)
    return Int64(info.phys_footprint)
  }
}
