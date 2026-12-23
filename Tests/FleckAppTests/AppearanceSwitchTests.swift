import AppKit
import FleckCore
import SwiftUI
import Testing

@testable import FleckApp

@MainActor
private final class ColorSchemeRecorder {
  var scheme: ColorScheme = .light
}

private struct ColorSchemeProbe: View {
  let recorder: ColorSchemeRecorder
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    Color.clear
      .frame(width: 0, height: 0)
      .onAppear { recorder.scheme = colorScheme }
      .onChange(of: colorScheme) { _, new in recorder.scheme = new }
  }
}

@MainActor
private func settleRunLoop() {
  for _ in 0..<5 {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
  }
}

@MainActor
private func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 1) async {
  let deadline = Date(timeIntervalSinceNow: timeout)
  while !condition(), Date() < deadline {
    try? await Task.sleep(for: .milliseconds(20))
  }
}

@MainActor
private func appearanceTestWindow() -> (NSWindow, NSView) {
  let content = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 220))
  content.wantsLayer = true
  content.layer?.backgroundColor = NSColor.white.cgColor
  let window = NSWindow(
    contentRect: content.frame,
    styleMask: [.titled, .closable],
    backing: .buffered,
    defer: false
  )
  window.isReleasedWhenClosed = false
  window.contentView = content
  window.orderFront(nil)
  settleRunLoop()
  return (window, content)
}

@MainActor
private func overlays(in host: NSView) -> [AppearanceSnapshotView] {
  host.subviews.compactMap { $0 as? AppearanceSnapshotView }
}

@Suite(.serialized) @MainActor
struct AppearanceSwitchTests {
  @Test
  func modeFlipSettlesThemeSnapshotAndColorSchemeTogether() async throws {
    let application = NSApplication.shared
    let previousApplicationAppearance = application.appearance
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("FleckAppearanceSwitch-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let state = AppState(
      store: LocalStore(rootURL: root),
      saveOperation: { _, _, _, _ in .committed }
    )
    await state.waitUntilInitialLoad()
    state.preferences.theme = .dark

    let recorder = ColorSchemeRecorder()
    let host = NSHostingView(
      rootView: Color.clear
        .frame(width: 1, height: 1)
        .fleckTheme(state)
        .background(ColorSchemeProbe(recorder: recorder))
    )
    host.sizingOptions = []
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 320),
      styleMask: [.titled],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    defer {
      window.contentView = nil
      window.close()
      application.appearance = previousApplicationAppearance
      try? FileManager.default.removeItem(at: root)
    }
    settleRunLoop()

    #expect(state.themeSnapshot.appearance == .dark)
    #expect(recorder.scheme == .dark)

    state.updatePreferences { $0.theme = .light }
    settleRunLoop()

    #expect(state.themeSnapshot.appearance == .light)
    #expect(recorder.scheme == .light)
  }

  @Test
  func selectionAnimationRespectsReduceMotionAndDisabledFlag() {
    #expect(
      SettingsPaperSegmentPicker<AppTheme>.selectionAnimation(
        reduceMotion: false, animatesSelection: false) == nil)
    #expect(
      SettingsPaperSegmentPicker<AppTheme>.selectionAnimation(
        reduceMotion: true, animatesSelection: true) == nil)
    #expect(
      SettingsPaperSegmentPicker<AppTheme>.selectionAnimation(
        reduceMotion: false, animatesSelection: true) != nil)
  }

  @Test
  func appearanceCrossfadeCoversVisibleWindowsAndRemovesTheOverlay() async throws {
    let (window, content) = appearanceTestWindow()
    defer {
      window.contentView = nil
      window.close()
    }
    let host = try #require(content.superview)
    #expect(overlays(in: host).isEmpty)

    var changed = false
    FleckAppearanceTransition.crossfade(
      reduceMotion: false, windows: [window], duration: 0.05
    ) {
      changed = true
      content.layer?.backgroundColor = NSColor.black.cgColor
    }

    #expect(changed)
    let overlay = try #require(overlays(in: host).first)
    #expect(overlay.frame.equalTo(host.convert(content.bounds, from: content)))
    #expect(overlay.hitTest(NSPoint(x: 10, y: 10)) == nil)
    let representation = try #require(overlay.image?.representations.first as? NSBitmapImageRep)
    let center = try #require(
      representation.colorAt(
        x: representation.pixelsWide / 2, y: representation.pixelsHigh / 2
      )?.usingColorSpace(.sRGB)
    )
    #expect(center.redComponent > 0.9 && center.greenComponent > 0.9 && center.blueComponent > 0.9)

    await waitUntil { overlays(in: host).isEmpty }
    #expect(overlays(in: host).isEmpty)
  }

  @Test
  func appearanceCrossfadeSkipsOverlaysUnderReduceMotion() {
    let (window, content) = appearanceTestWindow()
    defer {
      window.contentView = nil
      window.close()
    }
    let host = content.superview ?? content
    var changed = false
    FleckAppearanceTransition.crossfade(
      reduceMotion: true, windows: [window], duration: 0.05
    ) {
      changed = true
    }
    #expect(changed)
    #expect(overlays(in: host).isEmpty)
  }

  @Test
  func modeAndWindowAppearanceChangesCrossfadeVisibleWindows() async throws {
    let application = NSApplication.shared
    let previousApplicationAppearance = application.appearance
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("FleckAppearanceCrossfade-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let state = AppState(
      store: LocalStore(rootURL: root),
      saveOperation: { _, _, _, _ in .committed },
      reduceMotionProvider: { false }
    )
    await state.waitUntilInitialLoad()
    state.preferences.theme = .light
    state.preferences.chromeAppearance = .solid
    let (window, content) = appearanceTestWindow()
    defer {
      window.contentView = nil
      window.close()
      application.appearance = previousApplicationAppearance
      try? FileManager.default.removeItem(at: root)
    }
    let host = try #require(content.superview)
    #expect(overlays(in: host).isEmpty)

    state.updatePreferences { $0.theme = .dark }
    #expect(!overlays(in: host).isEmpty)
    await waitUntil { overlays(in: host).isEmpty }
    #expect(overlays(in: host).isEmpty)

    state.updatePreferences { $0.chromeAppearance = .glass }
    #expect(!overlays(in: host).isEmpty)
    await waitUntil { overlays(in: host).isEmpty }
    #expect(overlays(in: host).isEmpty)
  }
}
