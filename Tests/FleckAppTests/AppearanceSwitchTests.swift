import Combine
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
private func appearanceTestState() async throws -> (AppState, URL) {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("FleckAppearanceSwitch-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  let state = AppState(
    store: LocalStore(rootURL: root),
    saveOperation: { _, _, _, _ in .committed }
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

private struct PickerFlipFixture: View {
  let state: AppState
  let animates: Bool
  @State var selection = AppTheme.light

  var body: some View {
    SettingsPaperSegmentPicker(
      title: "Mode", selection: $selection,
      options: AppTheme.allCases.map { ($0, $0.rawValue.capitalized, 60) },
      animatesSelection: animates
    )
    .fleckTheme(state)
    .frame(width: 320, height: 60)
    .onReceive(state.$preferences.map(\.theme).removeDuplicates()) { selection = $0 }
  }
}

@Test @MainActor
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

@MainActor
private func layoutPassesForPickerFlip(animates: Bool) async throws -> Int {
  _ = NSApplication.shared
  let application = NSApplication.shared
  let previous = application.appearance
  let (state, root) = try await appearanceTestState()
  defer {
    application.appearance = previous
    try? FileManager.default.removeItem(at: root)
  }
  state.preferences.theme = .light

  let (window, host) = hostedWindow(PickerFlipFixture(state: state, animates: animates))
  defer {
    window.contentView = nil
    window.orderOut(nil)
  }
  settleRunLoop()

  host.layoutPasses = 0
  state.updatePreferences { $0.theme = .dark }
  settleRunLoop()
  return host.layoutPasses
}

@Test @MainActor
func modePickerSelectionDoesNotAnimateWhenDisabled() async throws {
  let still = try await layoutPassesForPickerFlip(animates: false)
  let animated = try await layoutPassesForPickerFlip(animates: true)
  #expect(
    still < animated,
    "a picker that drives a window-wide appearance change must not animate (\(still) vs \(animated) layout passes)")
}
