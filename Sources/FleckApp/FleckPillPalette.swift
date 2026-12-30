#if os(macOS)
import FleckCore
import SwiftUI

struct FleckPillPalette: Equatable {
  struct Stop: Equatable {
    let location: Double
    let rgb: UInt32
    let alpha: Double

    init(_ location: Double, _ rgb: UInt32, alpha: Double = 1) {
      self.location = location
      self.rgb = rgb
      self.alpha = alpha
    }
  }

  let wave: UInt32
  let glintEdge: UInt32
  let glintCore: UInt32
  let shell: [Stop]
  let rim: [Stop]

  static func resolve(family: FleckColorTheme, appearance: FleckThemeAppearance) -> Self {
    switch (family, appearance) {
      case (.monochrome, .dark):
        Self(
          wave: 0xECECF0, glintEdge: 0xE9F1FF, glintCore: 0xFBFDFF,
          shell: [Stop(0, 0x0D0D10), Stop(0.48, 0x08080A), Stop(0.76, 0x030304), Stop(0.93, 0x000000), Stop(1, 0x000000)],
          rim: [Stop(0, 0x29292B)]
        )
      case (.monochrome, .light):
        Self(
          wave: 0x303940, glintEdge: 0x52616B, glintCore: 0xFFFFFF,
          shell: [Stop(0, 0xF8F9FB), Stop(0.48, 0xEEF0F2), Stop(0.76, 0xE4E7EA), Stop(0.93, 0xE3E6E9), Stop(1, 0xE3E6E9)],
          rim: [Stop(0, 0xA2A9B0), Stop(0.52, 0xBBC1C6), Stop(1, 0xBEC4CA, alpha: 0.74)]
        )
      case (.capy, .dark):
        Self(
          wave: 0xD4D9ED, glintEdge: 0xE9F1FF, glintCore: 0xFBFDFF,
          shell: [Stop(0, 0x0F0F10), Stop(0.48, 0x070708), Stop(0.76, 0x030303), Stop(0.93, 0x000000), Stop(1, 0x000000)],
          rim: [Stop(0, 0x414142)]
        )
      case (.capy, .light):
        Self(
          wave: 0x232944, glintEdge: 0x232944, glintCore: 0xFFFFFF,
          shell: [Stop(0, 0xF5F6FA), Stop(0.48, 0xF5F5F7), Stop(0.76, 0xEBECEF), Stop(0.93, 0xE7E8EB), Stop(1, 0xE7E8EB)],
          rim: [Stop(0, 0xB2B2B4), Stop(0.52, 0xD2D2D5), Stop(1, 0xDFE0E3, alpha: 0.74)]
        )
      case (.absolutely, .dark):
        Self(
          wave: 0xFFE8DF, glintEdge: 0xE9F1FF, glintCore: 0xFBFDFF,
          shell: [Stop(0, 0x211A17), Stop(0.48, 0x161110), Stop(0.76, 0x090706), Stop(0.93, 0x000000), Stop(1, 0x000000)],
          rim: [Stop(0, 0x524742)]
        )
      case (.absolutely, .light):
        Self(
          wave: 0x301F1F, glintEdge: 0x301F1F, glintCore: 0xFFFFFF,
          shell: [Stop(0, 0xFCFAF9), Stop(0.48, 0xFFFFFF), Stop(0.76, 0xF4F5F6), Stop(0.93, 0xEFF0F1), Stop(1, 0xEFF0F1)],
          rim: [Stop(0, 0xB7B8B9), Stop(0.52, 0xD9DADB), Stop(1, 0xE7E8E9, alpha: 0.74)]
        )
      case (.oled, .dark):
        Self(
          wave: 0xEAEFF7, glintEdge: 0xE9F1FF, glintCore: 0xFBFDFF,
          shell: [Stop(0, 0x050505), Stop(0.48, 0x000000), Stop(0.76, 0x000000), Stop(0.93, 0x000000), Stop(1, 0x000000)],
          rim: [Stop(0, 0x39393B)]
        )
      case (.oled, .light):
        Self(
          wave: 0x1C2126, glintEdge: 0x1C2126, glintCore: 0xFFFFFF,
          shell: [Stop(0, 0xF9FAFA), Stop(0.48, 0xFFFFFF), Stop(0.76, 0xF4F5F6), Stop(0.93, 0xEFF0F1), Stop(1, 0xEFF0F1)],
          rim: [Stop(0, 0xB7B8B9), Stop(0.52, 0xD9DADB), Stop(1, 0xE7E8E9, alpha: 0.74)]
        )
      case (.codex, .dark):
        Self(
          wave: 0xE1F2F9, glintEdge: 0xE9F1FF, glintCore: 0xFBFDFF,
          shell: [Stop(0, 0x162028), Stop(0.48, 0x0D151B), Stop(0.76, 0x05080B), Stop(0.93, 0x000000), Stop(1, 0x000000)],
          rim: [Stop(0, 0x465258)]
        )
      case (.codex, .light):
        Self(
          wave: 0x152630, glintEdge: 0x152630, glintCore: 0xFFFFFF,
          shell: [Stop(0, 0xF8FBFC), Stop(0.48, 0xFFFFFF), Stop(0.76, 0xF4F5F6), Stop(0.93, 0xEFF0F1), Stop(1, 0xEFF0F1)],
          rim: [Stop(0, 0xB7B8B9), Stop(0.52, 0xD9DADB), Stop(1, 0xE7E8E9, alpha: 0.74)]
        )
      case (.github, .dark):
        Self(
          wave: 0xDFEEFC, glintEdge: 0xE9F1FF, glintCore: 0xFBFDFF,
          shell: [Stop(0, 0x11151C), Stop(0.48, 0x0A0D12), Stop(0.76, 0x040507), Stop(0.93, 0x000000), Stop(1, 0x000000)],
          rim: [Stop(0, 0x41454C)]
        )
      case (.github, .light):
        Self(
          wave: 0x162635, glintEdge: 0x162635, glintCore: 0xFFFFFF,
          shell: [Stop(0, 0xF8FBFD), Stop(0.48, 0xFFFFFF), Stop(0.76, 0xF4F5F6), Stop(0.93, 0xEFF0F1), Stop(1, 0xEFF0F1)],
          rim: [Stop(0, 0xB7B8B9), Stop(0.52, 0xD9DADB), Stop(1, 0xE7E8E9, alpha: 0.74)]
        )
      case (.linear, .dark):
        Self(
          wave: 0xEBEAF8, glintEdge: 0xE9F1FF, glintCore: 0xFBFDFF,
          shell: [Stop(0, 0x1C1C1F), Stop(0.48, 0x121215), Stop(0.76, 0x070708), Stop(0.93, 0x000000), Stop(1, 0x000000)],
          rim: [Stop(0, 0x4A4A4F)]
        )
      case (.linear, .light):
        Self(
          wave: 0x222135, glintEdge: 0x222135, glintCore: 0xFFFFFF,
          shell: [Stop(0, 0xFAFAFC), Stop(0.48, 0xFFFFFF), Stop(0.76, 0xF4F5F6), Stop(0.93, 0xEFF0F1), Stop(1, 0xEFF0F1)],
          rim: [Stop(0, 0xB7B8B9), Stop(0.52, 0xD9DADB), Stop(1, 0xE7E8E9, alpha: 0.74)]
        )
      case (.notion, .dark):
        Self(
          wave: 0xE5EFF4, glintEdge: 0xE9F1FF, glintCore: 0xFBFDFF,
          shell: [Stop(0, 0x1A1E1F), Stop(0.48, 0x111515), Stop(0.76, 0x070809), Stop(0.93, 0x000000), Stop(1, 0x000000)],
          rim: [Stop(0, 0x474B4C)]
        )
      case (.notion, .light):
        Self(
          wave: 0x1D252D, glintEdge: 0x1D252D, glintCore: 0xFFFFFF,
          shell: [Stop(0, 0xF9FAFB), Stop(0.48, 0xFFFFFF), Stop(0.76, 0xF4F5F6), Stop(0.93, 0xEFF0F1), Stop(1, 0xEFF0F1)],
          rim: [Stop(0, 0xB7B8B9), Stop(0.52, 0xD9DADB), Stop(1, 0xE7E8E9, alpha: 0.74)]
        )
    }
  }
}

extension Color {
  init(pillRGB rgb: UInt32, alpha: Double = 1) {
    self.init(
      .sRGB,
      red: Double((rgb >> 16) & 0xFF) / 255,
      green: Double((rgb >> 8) & 0xFF) / 255,
      blue: Double(rgb & 0xFF) / 255,
      opacity: alpha
    )
  }
}
#endif
