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
private final class LayoutCountingHostingView<Content: View>: NSHostingView<Content> {
  var layoutPasses = 0

  override func layout() {
    layoutPasses += 1
    super.layout()
  }
}

@MainActor
private func appearanceTestState(
  reduceMotionProvider: @escaping @MainActor () -> Bool = {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }
) async throws -> (AppState, URL) {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("FleckAppearanceSwitch-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  let state = AppState(
    store: LocalStore(rootURL: root),
    saveOperation: { _, _, _, _ in .committed },
    reduceMotionProvider: reduceMotionProvider
  )
  await state.waitUntilInitialLoad()
  return (state, root)
}

@MainActor
private func hostedWindow<Content: View>(_ root: Content) -> (NSWindow, LayoutCountingHostingView<Content>) {
  let host = LayoutCountingHostingView(rootView: root)
  host.sizingOptions = []
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 520, height: 620),
    styleMask: [.titled, .resizable],
    backing: .buffered,
    defer: false
  )
  window.isReleasedWhenClosed = false
  window.contentView = host
  window.orderFront(nil)
  settleRunLoop()
  return (window, host)
}

@MainActor
private func settleRunLoop() {
  for _ in 0..<5 {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
  }
}

@MainActor
private func waitUntil(_ condition: () -> Bool, timeout: TimeInterval = 5) async {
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

@MainActor
private func appearancePane(_ state: AppState) -> some View {
  SettingsAppearancePane(
    appState: state,
    inputs: SettingsAppearanceInputs(
      preferences: state.preferences,
      hasImage: false,
      backgroundIsBusy: false
    ),
    glassSurface: nil,
    shellAppearance: .solid,
    searchRequest: nil,
    onChooseBackground: {},
    onCropBackground: {},
    onBackgroundRemovalError: {}
  )
  .equatable()
  .fleckTheme(state)
  .frame(width: 640, height: 900)
}

@Suite(.serialized) @MainActor
struct AppearanceSwitchTests {
  @Test
  func settingsModeFlipSettlesThemeSnapshotAndColorSchemeTogether() async throws {
    let application = NSApplication.shared
    let previousApplicationAppearance = application.appearance
    let (state, root) = try await appearanceTestState()
    defer {
      application.appearance = previousApplicationAppearance
      if let window = NSApp.windows.first(where: { $0.contentView is LayoutCountingHostingView<AnyView> }) {
        window.contentView = nil
        window.orderOut(nil)
      }
      try? FileManager.default.removeItem(at: root)
    }
    state.preferences.theme = .dark

    let recorder = ColorSchemeRecorder()
    let host = LayoutCountingHostingView(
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
    settleRunLoop()
    defer {
      window.contentView = nil
      window.orderOut(nil)
    }

    #expect(state.themeSnapshot.appearance == .dark)
    #expect(recorder.scheme == .dark)

    state.updatePreferences { $0.theme = .light }
    settleRunLoop()

    #expect(state.themeSnapshot.appearance == .light)
    #expect(recorder.scheme == .light)
    state.updatePreferences { $0.theme = .dark }
  }

  @Test
  func settingsModeFlipCrossfadesTheHostedAppearancePane() async throws {
    let application = NSApplication.shared
    let previousApplicationAppearance = application.appearance
    let (state, root) = try await appearanceTestState(reduceMotionProvider: { false })
    defer {
      application.appearance = previousApplicationAppearance
      try? FileManager.default.removeItem(at: root)
    }
    state.preferences.theme = .light
    let (window, host) = hostedWindow(appearancePane(state))
    defer {
      window.contentView = nil
      window.orderOut(nil)
    }
    settleRunLoop()
    let overlayHost = try #require(host.superview)
    #expect(overlays(in: overlayHost).isEmpty)

    state.updatePreferences { $0.theme = .dark }
    #expect(state.themeSnapshot.appearance == .dark)
    #expect(!overlays(in: overlayHost).isEmpty)
    await waitUntil { overlays(in: overlayHost).isEmpty }
    #expect(overlays(in: overlayHost).isEmpty)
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
  func appearanceCrossfadeSkipsOverlaysUnderReduceMotion() async throws {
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
    let (state, root) = try await appearanceTestState(reduceMotionProvider: { false })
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

  @Test
  func loadingSavedAppearanceAppliesTheThemeWithoutACrossfade() async throws {
    let application = NSApplication.shared
    let previousApplicationAppearance = application.appearance
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("FleckAppearanceLoad-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
      application.appearance = previousApplicationAppearance
      try? FileManager.default.removeItem(at: root)
    }
    let store = LocalStore(rootURL: root)
    var saved = AppPreferences()
    saved.theme = .dark
    saved.chromeAppearance = .glass
    try await store.save(workspace: Workspace(), preferences: saved)

    let (window, content) = appearanceTestWindow()
    defer {
      window.contentView = nil
      window.close()
    }
    let host = try #require(content.superview)
    let state = AppState(
      store: store,
      saveOperation: { _, _, _, _ in .committed },
      reduceMotionProvider: { false }
    )
    var sawOverlay = !overlays(in: host).isEmpty
    let deadline = Date(timeIntervalSinceNow: 5)
    while !state.hasFinishedInitialLoad, Date() < deadline {
      if !overlays(in: host).isEmpty { sawOverlay = true }
      try? await Task.sleep(for: .milliseconds(5))
    }
    if !overlays(in: host).isEmpty { sawOverlay = true }
    #expect(state.hasFinishedInitialLoad)
    #expect(!sawOverlay)
    #expect(state.preferences.theme == .dark)
    #expect(state.preferences.chromeAppearance == .glass)
    #expect(state.themeSnapshot.appearance == .dark)
  }

  @Test
  func onboardingThemeToggleSuppressesTheApplicationCrossfade() async throws {
    let application = NSApplication.shared
    let previousApplicationAppearance = application.appearance
    let (state, root) = try await appearanceTestState(reduceMotionProvider: { false })
    defer {
      application.appearance = previousApplicationAppearance
      try? FileManager.default.removeItem(at: root)
    }
    state.preferences.theme = .dark
    let (window, content) = appearanceTestWindow()
    defer {
      window.contentView = nil
      window.close()
    }
    let host = try #require(content.superview)
    let themeSwitch = OnboardingThemeSwitch()
    themeSwitch.window = window
    themeSwitch.toggle(appState: state, reduceMotion: false)
    #expect(state.preferences.theme == .light)
    #expect(overlays(in: host).isEmpty)
  }
}
