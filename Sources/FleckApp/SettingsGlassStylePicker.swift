#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  extension FleckMonochromeGlassStyle {
    var settingsDescription: String {
      switch self {
      case .neutral: "Clear glass with a light tint."
      case .smoke: "Gray glass that dims what’s behind it."
      case .pearl: "Milky white with a faint sheen."
      case .frosted: "Heavy blur with a fine matte grain."
      }
    }
  }

  struct SettingsGlassStylePicker: View {
    @Binding var selection: FleckMonochromeGlassStyle

    var body: some View {
      SettingsPaperMenuSelector(
        title: "Glass style",
        selection: $selection,
        options: FleckMonochromeGlassStyle.allCases.map { ($0, $0.rawValue.capitalized) },
        menuEdge: .trailing
      )
      .accessibilityIdentifier("settings-glass-style-picker")
    }
  }
#endif
