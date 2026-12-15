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

    var usesMonochromeLightPaint: Bool { isMonochrome && !isDark }

    var rim: LinearGradient {
      LinearGradient(
        colors: isDark
          ? [paint(0xFFFFFF, 0x3B), paint(0xFFFFFF, 0x26)]
          : [paint(0xFFFFFF, 0xF2), paint(0xFFFFFF, 0xC2)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
    }

    func panelTint(for style: FleckMonochromeGlassStyle) -> NSColor {
      let reference: String = switch style {
      case .neutral: isDark ? "#191C1F" : "#CBDDE1"
      case .smoke: isDark ? "#102438" : "#AAC7E0"
      case .pearl: isDark ? "#382B22" : "#FFF0D1"
      case .frosted: isDark ? "#292929" : "#F1F1F0"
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

    func panel(style: FleckMonochromeGlassStyle, opacity: Double, cornerRadius: CGFloat) -> some View {
      let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .circular)
      let frosted = style == .frosted
      let material: Material = frosted ? .thickMaterial : (isDark ? .regularMaterial : .thinMaterial)
      let backdropOpacity = frosted ? 1 - (1 - opacity) * 0.3 : opacity
      let tint = Color(nsColor: panelTint(for: style)).opacity(Double(isDark ? 0x75 : 0x3D) / 255)
      return shape
        .fill(material)
        .overlay { shape.fill(tint) }
        .opacity(backdropOpacity)
        .overlay {
          shape.fill(LinearGradient(
            stops: isDark
              ? [white(0x0B, 0), white(0x01, 0.40), white(0, 0.70), white(0x06, 1)]
              : [white(0x66, 0), white(0x14, 0.26), white(0x03, 0.58), white(0x3D, 1)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          ))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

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

    func popover(surface: Color) -> some View {
      FleckBehindWindowBlur(isDark: isDark)
        .overlay {
          if isMonochrome {
            paint(isDark ? 0x282B2D : 0xFFFFFF, isDark ? 0xF5 : 0xE0)
          } else {
            surface.opacity(Double(isDark ? 0xF5 : 0xE0) / 255)
          }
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
