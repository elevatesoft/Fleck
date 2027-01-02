#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  enum FleckGlassSurface: Equatable {
    case monochrome(FleckThemeAppearance)
    case palette(FleckThemePalette)

    static func resolve(
      theme: FleckThemeSnapshot,
      appearance: FleckChromeAppearance,
      material: FleckChromeMaterialPolicy
    ) -> Self? {
      guard appearance == .glass, material != .opaque else { return nil }
      if theme.colorTheme == .monochrome, theme.notesSolidTheme == nil {
        return .monochrome(theme.appearance)
      }
      return .palette(theme.palette)
    }

    var isDark: Bool {
      switch self {
      case .monochrome(let appearance): appearance == .dark
      case .palette(let palette): palette.appearance == .dark
      }
    }

    var isMonochrome: Bool {
      if case .monochrome = self { return true }
      return false
    }

    func rim(for style: FleckMonochromeGlassStyle) -> LinearGradient {
      let alphas: (UInt8, UInt8) = switch style {
      case .neutral: isDark ? (0x3B, 0x1F) : (0xD9, 0x73)
      case .smoke: isDark ? (0x40, 0x12) : (0xB3, 0x4D)
      case .pearl: isDark ? (0x4D, 0x2E) : (0xFF, 0xD9)
      case .frosted: isDark ? (0x1C, 0x1C) : (0x66, 0x66)
      }
      return LinearGradient(
        colors: [paint(0xFFFFFF, alphas.0), paint(0xFFFFFF, alphas.1)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
    }

    func panelTint(for style: FleckMonochromeGlassStyle) -> NSColor {
      let reference: String = switch style {
      case .neutral: isDark ? "#191C1F" : "#CBDDE1"
      case .smoke: isDark ? "#0B0C0D" : "#96999D"
      case .pearl: isDark ? "#39383B" : "#FFFCF8"
      case .frosted: isDark ? "#1F1F1F" : "#F7F7F7"
      }
      let referenceTint = NSColor(hex: reference)!
      switch self {
      case .monochrome:
        return referenceTint
      case .palette(let palette):
        let base = NSColor(hex: palette[.window])!
        if style == .frosted { return base }
        let hover = NSColor(hex: palette[.hoverFill])!
        let neutral = base.blended(withFraction: 0.16, of: hover) ?? base
        if style == .neutral { return neutral }
        if palette.family == .capy {
          let gray = style == .smoke ? (isDark ? "#242424" : "#C5C5C5")
            : (isDark ? "#333333" : "#EDEDED")
          let grayTint = NSColor(hex: gray)!
          return neutral.blended(withFraction: 0.42, of: grayTint) ?? neutral
        }
        return neutral.blended(withFraction: 0.42, of: referenceTint) ?? neutral
      }
    }

    func notesTheme(_ theme: FleckThemeSnapshot, style: FleckMonochromeGlassStyle) -> FleckThemeSnapshot {
      let ink: String
      switch (self, style) {
      case (.monochrome(.light), .smoke): ink = "#0A0A0A"
      case (.monochrome(.dark), .pearl): ink = "#F8F8F8"
      default: return theme
      }
      return FleckThemeSnapshot(
        revision: theme.revision,
        colorTheme: theme.colorTheme,
        mode: theme.mode,
        appearance: theme.appearance,
        palette: theme.palette.replacing([.textPrimary: ink]),
        reduceTransparency: theme.reduceTransparency,
        increasedContrast: theme.increasedContrast,
        notesSolidTheme: theme.notesSolidTheme
      )
    }

    func lightSmokeInk(_ role: FleckThemeColor, theme: FleckThemeSnapshot, style: FleckMonochromeGlassStyle) -> Color? {
      guard self == .monochrome(.light), style == .smoke,
        role == .caption || role == .textSecondary,
        theme.customColorRoles.isDisjoint(with: [.window, role])
      else { return nil }
      return Color(nsColor: NSColor(hex: "#27292B")!)
    }

    func toolbarFieldOpacity(theme: FleckThemeSnapshot, style: FleckMonochromeGlassStyle) -> Double {
      guard self == .monochrome(.light), style == .smoke,
        theme.customColorRoles.isDisjoint(with: [.window, .raised, .textPrimary])
      else { return 1 }
      return 0.42
    }

    func panel(style: FleckMonochromeGlassStyle, opacity: Double, cornerRadius: CGFloat, customTint: NSColor? = nil) -> some View {
      let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .circular)
      return backdrop(style: style, in: shape)
        .background {
          if let customTint { shape.fill(Color(nsColor: customTint).opacity(0.24)) }
        }
        .overlay {
          let alpha = density(for: style, opacity: opacity)
          if let customTint {
            let original = panelTint(for: style)
            let tint = original.blended(withFraction: 0.58, of: customTint) ?? customTint
            shape.fill(Color(nsColor: tint).opacity(alpha))
          } else if style == .frosted, isMonochrome {
            shape.fill(Color(white: isDark ? 0.12 : 0.97).opacity(alpha))
              .blendMode(.luminosity)
          } else {
            shape.fill(Color(nsColor: panelTint(for: style)).opacity(alpha))
          }
        }
        .overlay { finish(style: style).clipShape(shape) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    func density(for style: FleckMonochromeGlassStyle, opacity: Double) -> Double {
      let range: (Double, Double) = switch style {
      case .neutral: isDark ? (0.20, 0.66) : (0, 0.44)
      case .smoke: isDark ? (0.50, 0.84) : (0.30, 0.66)
      case .pearl: isDark ? (0.60, 0.84) : (0.46, 0.86)
      case .frosted:
        isMonochrome ? (isDark ? (0.2325, 0.445) : (0.315, 0.54))
          : (isDark ? (0.30, 0.76) : (0.06, 0.54))
      }
      let lowerBound = 0.55
      let upperBound = 1.0
      if opacity <= lowerBound { return range.0 }
      if opacity >= upperBound { return range.1 }
      let level = (opacity - lowerBound) / (upperBound - lowerBound)
      return range.0 + (range.1 - range.0) * level
    }

    @ViewBuilder
    private func backdrop(style: FleckMonochromeGlassStyle, in shape: RoundedRectangle) -> some View {
      if #available(macOS 26, *), style == .neutral || style == .smoke {
        Color.clear.glassEffect(style == .smoke ? .clear : .regular, in: shape)
      } else {
        let material: Material = switch style {
        case .neutral: isDark ? .regularMaterial : .thinMaterial
        case .smoke: .ultraThinMaterial
        case .pearl: isDark ? .regularMaterial : .ultraThinMaterial
        case .frosted: .thickMaterial
        }
        shape.fill(material)
      }
    }

    @ViewBuilder
    private func finish(style: FleckMonochromeGlassStyle) -> some View {
      switch style {
      case .neutral:
        EmptyView()
      case .smoke:
        LinearGradient(
          stops: [white(isDark ? 0x12 : 0x2E, 0), white(0, 0.38)],
          startPoint: .topLeading, endPoint: .bottomTrailing
        )
      case .pearl:
        LinearGradient(
          stops: [
            .init(color: paint(0xFFD9E4, isDark ? 0x1F : 0x5C), location: 0),
            .init(color: paint(0xFFF6E2, isDark ? 0x0F : 0x33), location: 0.36),
            .init(color: paint(0xD6F1EE, isDark ? 0x1A : 0x57), location: 0.70),
            .init(color: paint(0xDEDCFF, isDark ? 0x21 : 0x5C), location: 1),
          ],
          startPoint: .topLeading, endPoint: .bottomTrailing
        )
      case .frosted:
        if let tile = Self.fineSandTile {
          Image(decorative: tile, scale: 1)
            .resizable(resizingMode: .tile)
            .interpolation(.none)
            .blendMode(.overlay)
            .opacity(0.11)
        }
      }
    }

    private static let fineSandTile: CGImage? = {
      let side = 1024
      var bytes = Data(count: side * side)
      bytes.withUnsafeMutableBytes { buffer in
        var state: UInt32 = 0x717eca29
        for index in buffer.indices {
          state ^= state << 13
          state ^= state >> 17
          state ^= state << 5
          buffer[index] = UInt8(truncatingIfNeeded: state >> 24)
        }
      }
      guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
        let provider = CGDataProvider(data: bytes as CFData)
      else { return nil }
      return CGImage(
        width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8,
        bytesPerRow: side, space: space,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
      )
    }()

    var editorWash: some View {
      let color: UInt32 = isDark ? 0x090C0F : 0xF9FCFC
      let top: UInt8 = isDark ? 0x0A : 0x0D
      let bottom: UInt8 = isDark ? 0x24 : 0x40
      return LinearGradient(
        colors: [
          palettePaint(.editorOpaque, alpha: top) ?? paint(color, top),
          palettePaint(.editorOpaque, alpha: bottom) ?? paint(color, bottom),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      .overlay(alignment: .top) {
        Rectangle()
          .fill(
            palettePaint(.textPrimary, alpha: isDark ? 0x0A : 0x17)
              ?? (isDark ? paint(0xFFFFFF, 0x0A) : paint(0x374650, 0x17))
          )
          .frame(height: 1)
      }
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }

    var formattingBar: some View {
      let shape = RoundedRectangle(cornerRadius: 9, style: .circular)
      return shape.fill(palettePaint(.card, alpha: 0xAD) ?? paint(0x222426, 0xAD))
        .overlay { shape.strokeBorder(paint(0xFFFFFF, 0x24), lineWidth: 1) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    var fontPopover: some View {
      FleckBehindWindowBlur(isDark: isDark)
        .overlay {
          palettePaint(.card, alpha: isDark ? 0xF5 : 0xA3)
            ?? (isDark ? paint(0x242628, 0xF5) : paint(0xEDF7F9, 0xA3))
        }
        .overlay {
          LinearGradient(
            stops: isDark
              ? [white(0x06, 0), white(0, 1)]
              : [white(0x61, 0), white(0x0D, 0.60), white(0x2E, 1)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
        }
        .accessibilityHidden(true)
    }

    private func palettePaint(_ role: FleckThemeColor, alpha: UInt8) -> Color? {
      guard case .palette(let palette) = self else { return nil }
      return Color(nsColor: NSColor(hex: palette[role])!).opacity(Double(alpha) / 255)
    }

    private func paint(_ rgb: UInt32, _ alpha: UInt8) -> Color {
      Color(
        .sRGB,
        red: Double((rgb >> 16) & 0xFF) / 255,
        green: Double((rgb >> 8) & 0xFF) / 255,
        blue: Double(rgb & 0xFF) / 255,
        opacity: Double(alpha) / 255
      )
    }

    private func white(_ alpha: UInt8, _ location: CGFloat) -> Gradient.Stop {
      .init(color: paint(0xFFFFFF, alpha), location: location)
    }
  }

  struct FleckBehindWindowBlur: NSViewRepresentable {
    let isDark: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
      let view = NSVisualEffectView()
      view.blendingMode = .behindWindow
      view.material = .popover
      view.state = .active
      view.appearance = NSAppearance(named: appearanceName)
      return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
      guard view.appearance?.name != appearanceName else { return }
      view.appearance = NSAppearance(named: appearanceName)
    }

    private var appearanceName: NSAppearance.Name {
      isDark ? .darkAqua : .aqua
    }
  }
#endif
