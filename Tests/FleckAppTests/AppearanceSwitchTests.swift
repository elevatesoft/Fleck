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
        .background(ColorSchemeProbe(recorder: recorder))
        .fleckTheme(state)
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
  func selectionAnimationIsOffForPickersThatDriveWindowWideAppearance() {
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
}
