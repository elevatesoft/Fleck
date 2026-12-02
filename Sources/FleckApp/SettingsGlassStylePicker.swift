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

  struct SettingsGlassStylePicker: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    @Binding var selection: FleckMonochromeGlassStyle

    func makeNSView(context: Context) -> NSPopUpButton {
      let picker = NSPopUpButton(frame: .zero, pullsDown: false)
      picker.controlSize = .small
      picker.setAccessibilityElement(true)
      picker.setAccessibilityRole(.popUpButton)
      picker.setAccessibilityLabel("Glass style")
      picker.setAccessibilityIdentifier("settings-glass-style-picker")
      for style in FleckMonochromeGlassStyle.allCases {
        picker.addItem(withTitle: style.rawValue.capitalized)
        picker.lastItem?.representedObject = style.rawValue
      }
      picker.target = context.coordinator
      picker.action = #selector(Coordinator.selectStyle(_:))
      return picker
    }

    func updateNSView(_ picker: NSPopUpButton, context: Context) {
      context.coordinator.selection = $selection
      if picker.isEnabled != isEnabled { picker.isEnabled = isEnabled }
      if picker.selectedItem?.representedObject as? String != selection.rawValue,
        let item = picker.itemArray.first(where: { $0.representedObject as? String == selection.rawValue })
      {
        picker.select(item)
      }
    }

    func makeCoordinator() -> Coordinator {
      Coordinator(selection: $selection)
    }

    @MainActor
    final class Coordinator: NSObject {
      var selection: Binding<FleckMonochromeGlassStyle>

      init(selection: Binding<FleckMonochromeGlassStyle>) {
        self.selection = selection
      }

      @objc func selectStyle(_ picker: NSPopUpButton) {
        guard picker.isEnabled,
          let value = picker.selectedItem?.representedObject as? String,
          let style = FleckMonochromeGlassStyle(rawValue: value),
          selection.wrappedValue != style
        else { return }
        selection.wrappedValue = style
      }
    }
  }
#endif
