import AppKit
import FleckCore
import SwiftUI
import Testing

@testable import FleckApp

@Suite("FleckChangelogPalette")
@MainActor
struct FleckChangelogPaletteTests {
  @Test func everyCatalogThemeKeepsTheChangelogNeutralAndReadable() {
    for choice in NotesSolidThemeChoice.all {
      for appearance in [FleckThemeAppearance.light, .dark] {
        let palette = FleckChangelogPalette.resolve(catalogTheme(choice, appearance: appearance))
        let label = "\(choice.identifier) \(appearance.rawValue)"
        for (name, color) in [
          ("window", palette.window), ("sidebar", palette.sidebar), ("group", palette.group),
          ("selected", palette.selected), ("title", palette.title), ("button", palette.buttonFill),
        ] {
          #expect(chroma(color) <= 0.012, "\(label) \(name)")
        }
        #expect(contrast(palette.title, palette.window) >= 4.5, "\(label) title")
        #expect(contrast(palette.secondary, palette.window) >= 4.5, "\(label) secondary")
        #expect(contrast(palette.buttonText, palette.buttonFill) >= 4.5, "\(label) Done")
        #expect(contrast(palette.link, palette.window) >= 3, "\(label) link")
      }
    }
  }

  @Test func capturesTheChangelogAcrossThemesWhenRequested() async throws {
    guard let directory = ProcessInfo.processInfo.environment["FLECK_CHANGELOG_THEME_CAPTURE_DIR"]
    else { return }
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let catalog = try #require(FleckChangelog.load(
      contentsOf: root.appendingPathComponent("Sources/FleckApp/Resources/FleckChangelog.json")))
    let media = root.appendingPathComponent("Sources/FleckApp/Resources/FleckChangelogMedia")
    let cases: [(NotesSolidThemeChoice, FleckThemeAppearance)] = [
      (.standard(.capy), .dark), (.standard(.capy), .light), (.notes(.tidal), .light),
      (.notes(.tidal), .dark), (.notes(.everforest), .dark), (.standard(.monochrome), .dark),
    ]
    for (choice, appearance) in cases {
      let theme = catalogTheme(choice, appearance: appearance)
      let host = NSHostingView(
        rootView: FleckChangelogWindowView(catalog: catalog, installedVersion: "1.13.3", mediaRoot: media)
          .environment(\.fleckThemeSnapshot, theme)
          .environment(\.fleckUIFont, .system)
          .environment(\.colorScheme, theme.colorScheme)
          .frame(width: 760, height: 820)
      )
      host.frame = NSRect(x: 0, y: 0, width: 760, height: 820)
      let window = NSWindow(
        contentRect: host.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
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
      let data = try #require(image.representation(using: .png, properties: [:]))
      try data.write(to: URL(fileURLWithPath: directory)
        .appendingPathComponent("\(choice.identifier)-\(appearance.rawValue).png"))
    }
  }

  private func catalogTheme(
    _ choice: NotesSolidThemeChoice, appearance: FleckThemeAppearance
  ) -> FleckThemeSnapshot {
    var preferences = AppPreferences()
    choice.select(in: &preferences)
    preferences.theme = appearance == .dark ? .dark : .light
    let base = FleckThemeSnapshot.resolve(
      colorTheme: preferences.colorTheme,
      mode: preferences.theme,
      systemAppearance: appearance,
      reduceTransparency: false,
      increasedContrast: false
    )
    return SettingsPaperStyle.snapshot(base, preferences: preferences)
  }

  private func chroma(_ color: Color) -> Double {
    let value = NSColor(color).usingColorSpace(.sRGB) ?? .black
    let hex = String(
      format: "#%02X%02X%02X",
      Int((value.redComponent * 255).rounded()),
      Int((value.greenComponent * 255).rounded()),
      Int((value.blueComponent * 255).rounded()))
    return AgentsPaperTone(hex: hex).chroma
  }

  private func contrast(_ first: Color, _ second: Color) -> Double {
    FleckColorContrast.contrastRatio(NSColor(first), against: NSColor(second))
  }
}
