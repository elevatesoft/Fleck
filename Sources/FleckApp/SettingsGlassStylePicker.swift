#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  extension FleckMonochromeGlassStyle {
    var settingsDescription: String {
      switch self {
      case .neutral: "Subtle blue-gray tint."
      case .smoke: "Cool slate tint."
      case .pearl: "Warm ivory tint."
      case .frosted: "More blur and less transparency."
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
