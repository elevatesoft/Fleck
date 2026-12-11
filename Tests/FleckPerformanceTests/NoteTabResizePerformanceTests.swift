#if os(macOS)
  import AppKit
  import FleckCore
  import OSLog
  import QuartzCore
  import SwiftUI
  import Testing

  @testable import FleckApp

  private let tabResizeEnabled = ProcessInfo.processInfo.environment["FLECK_TAB_RESIZE_PERF"] == "1"

  @Test(.enabled(if: tabResizeEnabled), arguments: [6, 24, 100])
  @MainActor
  func notesTabHostedResize(noteCount: Int) async throws {
    let environment = ProcessInfo.processInfo.environment
    let baseline = environment["FLECK_TAB_RESIZE_BASELINE"] == "1"
    let captureFolder = environment["FLECK_TAB_RESIZE_CAPTURES"].map { URL(fileURLWithPath: $0) }
    let profilePipe = environment["FLECK_TAB_RESIZE_PROFILE_PIPE"].map { URL(fileURLWithPath: $0) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let state = AppState(store: LocalStore(rootURL: root), saveOperation: { _, _, _, _ in .committed })
    await state.waitUntilInitialLoad()
    let titles = ["Weekly review", "Roadmap", "Launch checklist", "Ideas", "Reading list", "Release notes"]
    let notes = (0..<noteCount).map { index in
      Note(title: index < titles.count ? titles[index] : "Project update \(index + 1) and next steps",
        body: "Synthetic content for Notes resize timing.\n")
    }
    let selected = notes[noteCount == 6 ? 2 : noteCount / 2]
    state.workspace = Workspace(notes: notes, selectedNoteID: selected.id)
    state.preferences.chromeAppearance = .solid
    let runtime = DictationRuntime(appState: state, applicationSupportURL: root)
    let theme = FleckThemeSnapshot.resolve(
      colorTheme: .oled, mode: .dark, systemAppearance: .dark,
      reduceTransparency: false, increasedContrast: false
    )
    let host = NSHostingView(rootView: NotesPanel(dictationRuntime: runtime, isPinned: true, sizing: .container)
      .environmentObject(state)
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.colorScheme, theme.colorScheme)
      .frame(maxWidth: .infinity, maxHeight: .infinity))
    host.sizingOptions = []
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 440),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    window.center()
    window.orderFront(nil)
    defer { window.close() }
    for _ in 0..<8 {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(12))
    }

    func destination(in view: NSView) -> FluidTabDestinationView? {
      if let destination = view as? FluidTabDestinationView { return destination }
      return view.subviews.lazy.compactMap { destination(in: $0) }.first
    }

    let descending = Array(stride(from: 900, through: 380, by: -8))
    let widths = descending + descending.reversed().dropFirst()
    if let profilePipe, noteCount == 24 {
      let signposter = FleckPerformanceSignposts.signposter
      window.makeKeyAndOrderFront(nil)
      let handle = try FileHandle(forWritingTo: profilePipe)
      try handle.write(contentsOf: Data("\(ProcessInfo.processInfo.processIdentifier)\n".utf8))
      try handle.close()
      try await Task.sleep(for: .seconds(8))
      let cadence = TabResizeDisplayCadence()
      let link = host.displayLink(target: cadence, selector: #selector(TabResizeDisplayCadence.tick(_:)))
      link.add(to: .main, forMode: .common)
      defer { link.invalidate() }
      let sweep = signposter.beginInterval("note-tab-paced-resize", id: signposter.makeSignpostID())
      for width in widths {
        let step = signposter.beginInterval("note-tab-resize-step", id: signposter.makeSignpostID())
        window.setContentSize(NSSize(width: width, height: 440))
        host.layoutSubtreeIfNeeded()
        signposter.endInterval("note-tab-resize-step", step)
        try await Task.sleep(for: .milliseconds(12))
      }
      signposter.endInterval("note-tab-paced-resize", sweep)
      link.invalidate()
      cadence.report()
    }
    var samples: [Double] = []
    var changedLayouts = 0
    var previousDestinationWidth: CGFloat = -1
    let clock = ContinuousClock()
    for sweep in 0...5 {
      for width in widths {
        let start = clock.now
        window.setContentSize(NSSize(width: width, height: 440))
        host.layoutSubtreeIfNeeded()
        let elapsed = start.duration(to: clock.now).components
        if sweep > 0 {
          samples.append(Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15)
        }
        let strip = try #require(destination(in: host))
        let destinationWidth = strip.enclosingScrollView?.contentView.bounds.width ?? strip.bounds.width
        if sweep > 0, destinationWidth != previousDestinationWidth { changedLayouts += 1 }
        previousDestinationWidth = destinationWidth
        #expect(abs(host.bounds.width - CGFloat(width)) < 1)
        if !baseline {
          let active = try #require(strip.sourceFrames()[selected.id])
          #expect(active.width > 0 && strip.bounds.insetBy(dx: -1, dy: -1).contains(active))
        }
        await Task.yield()
      }
    }
    #expect(samples.count == widths.count * 5)
    #expect(changedLayouts >= samples.count * 9 / 10)
    #expect(state.workspace.selectedNoteID == selected.id)
    printTabResizeSamples(samples, scope: baseline ? "baseline-window" : "candidate-window",
      noteCount: noteCount, changedLayouts: changedLayouts)

    if !baseline {
      let strip = try #require(destination(in: host))
      let originalSize = strip.frame.size
      var tabSamples: [Double] = []
      var changed = 0
      var lastFrames = strip.sourceFrames()
      for sweep in 0...5 {
        for width in widths {
          let start = clock.now
          strip.setFrameSize(NSSize(width: CGFloat(width), height: originalSize.height))
          strip.layoutSubtreeIfNeeded()
          let elapsed = start.duration(to: clock.now).components
          if sweep > 0 {
            tabSamples.append(Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15)
          }
          let frames = strip.sourceFrames()
          if sweep > 0, frames != lastFrames { changed += 1 }
          lastFrames = frames
          let active = try #require(frames[selected.id])
          #expect(strip.bounds.insetBy(dx: -1, dy: -1).contains(active))
        }
      }
      strip.setFrameSize(originalSize)
      host.layoutSubtreeIfNeeded()
      #expect(tabSamples.count == widths.count * 5)
      #expect(changed >= tabSamples.count / 2)
      printTabResizeSamples(tabSamples, scope: "candidate-strip", noteCount: noteCount, changedLayouts: changed)
    }

    if let captureFolder, noteCount == 6, !baseline {
      try FileManager.default.createDirectory(at: captureFolder, withIntermediateDirectories: true)
      for width in [768, 568, 416, 380] {
        window.setContentSize(NSSize(width: width, height: 440))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        host.layoutSubtreeIfNeeded()
        #expect(abs(host.bounds.width - CGFloat(width)) < 1)
        let strip = try #require(destination(in: host))
        let region = strip.convert(strip.bounds, to: host)
        let rect = NSRect(x: 0, y: region.minY - 2, width: host.bounds.width, height: region.height + 4)
          .intersection(host.bounds)
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: rect))
        host.cacheDisplay(in: rect, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:]))
          .write(to: captureFolder.appendingPathComponent("tab-strip-\(width).png"))
      }
    }
    await runtime.shutdown()
  }

  @MainActor
  private final class TabResizeDisplayCadence: NSObject {
    private var previous: CFTimeInterval?
    private var gaps: [Double] = []
    private var delayedCallbacks = 0

    @objc func tick(_ link: CADisplayLink) {
      defer { previous = link.timestamp }
      let interval = link.targetTimestamp - link.timestamp
      guard let previous, interval > 0 else { return }
      let gap = link.timestamp - previous
      gaps.append(gap * 1_000)
      if gap > interval * 1.5 { delayedCallbacks += 1 }
    }

    func report() {
      guard let longest = gaps.max() else {
        print("FLECK_TAB_DISPLAY_LINK callbacks=0")
        return
      }
      print("FLECK_TAB_DISPLAY_LINK callbacks=\(gaps.count) delayed=\(delayedCallbacks)"
        + String(format: " max_gap_ms=%.3f", longest))
    }
  }

  private func printTabResizeSamples(
    _ samples: [Double], scope: String, noteCount: Int, changedLayouts: Int
  ) {
    let sorted = samples.sorted()
    func percentile(_ quantile: Double) -> Double {
      sorted[Int((Double(sorted.count) * quantile).rounded(.up)) - 1]
    }
    print("FLECK_TAB_RESIZE \(scope) notes=\(noteCount)"
      + " samples=\(samples.count) changed=\(changedLayouts)"
      + String(format: " p50_ms=%.3f p95_ms=%.3f p99_ms=%.3f max_ms=%.3f",
        percentile(0.5), percentile(0.95), percentile(0.99), sorted.last!))
  }
#endif
