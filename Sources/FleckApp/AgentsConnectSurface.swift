#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  enum AgentsConnectSurfaceRole {
    case card
    case popup
    case code
    case button
    case inlineCopy
    case stepBadge
    case hover
    case destructiveButton
  }

  enum AgentsConnectGlassMaterial {
    case regular
    case thin
    case none

    var material: Material? {
      switch self {
      case .regular: .regularMaterial
      case .thin: .thinMaterial
      case .none: nil
      }
    }
  }

  struct AgentsConnectGlassTint {
    let hex: String
    let alpha: Double
    let material: AgentsConnectGlassMaterial

    var nsColor: NSColor {
      (NSColor(hex: hex) ?? .black).withAlphaComponent(alpha)
    }

    var color: Color {
      Color(nsColor: nsColor)
    }

    func composited(over backdrop: NSColor) -> NSColor {
      FleckColorContrast.composite(nsColor, over: backdrop)
    }
  }

  struct AgentsConnectGlassNudge: Equatable {
    let role: AgentsConnectSurfaceRole
    let fromAlpha: Double
    let toAlpha: Double
    let fromHex: String
    let toHex: String
  }

  struct AgentsConnectGlass {
    let isDark: Bool
    let backdropOpacity: Double
    let rim: Color
    let rimStrong: Color
    let separator: Color
    let nudges: [AgentsConnectGlassNudge]
    private let tints: [AgentsConnectSurfaceRole: AgentsConnectGlassTint]

    func tint(_ role: AgentsConnectSurfaceRole) -> AgentsConnectGlassTint {
      tints[role]!
    }

    func fill<S: Shape>(_ role: AgentsConnectSurfaceRole, in shape: S) -> some View {
      let tint = tint(role)
      return ZStack {
        if let material = tint.material.material {
          shape.fill(material).opacity(backdropOpacity)
        }
        shape.fill(tint.color)
        shape.fill(highlight)
      }
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }

    private var highlight: LinearGradient {
      LinearGradient(
        stops: isDark
          ? [white(0x0B, 0), white(0x01, 0.40), white(0, 0.70), white(0x06, 1)]
          : [white(0x66, 0), white(0x14, 0.26), white(0x03, 0.58), white(0x3D, 1)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
    }

    private func white(_ alpha: UInt8, _ location: CGFloat) -> Gradient.Stop {
      .init(
        color: Color(
          .sRGB, red: 1, green: 1, blue: 1, opacity: Double(alpha) / 255
        ),
        location: location
      )
    }
  }

  struct AgentsConnectGlassContext: Equatable {
    let isDark: Bool
    let backdropOpacity: Double

    static func resolve(
      theme: FleckThemeSnapshot,
      chromeAppearance: FleckChromeAppearance,
      reduceTransparency: Bool,
      increasedContrast: Bool,
      glassOpacity: Double
    ) -> Self? {
      guard chromeAppearance == .glass, !reduceTransparency, !increasedContrast else {
        return nil
      }
      return Self(
        isDark: theme.appearance == .dark,
        backdropOpacity: min(max(glassOpacity, 0), 1)
      )
    }
  }

  extension AgentsConnectPalette {
    func applyingGlass(
      theme: FleckThemeSnapshot,
      context: AgentsConnectGlassContext?
    ) -> AgentsConnectPalette {
      guard let context else { return self }
      let glass = AgentsConnectGlass.resolve(context: context, palette: self)
      var palette = self
      palette.glass = glass
      palette.cardBackground = glass.tint(.card).color
      palette.popupFill = glass.tint(.popup).color
      palette.codeBackground = glass.tint(.code).color
      palette.buttonFill = glass.tint(.button).color
      palette.inlineCopyFill = glass.tint(.inlineCopy).color
      palette.stepBadgeFill = glass.tint(.stepBadge).color
      palette.hoverFill = glass.tint(.hover).color
      palette.destructiveFill = glass.tint(.destructiveButton).color
      palette.cardBorder = glass.rim
      palette.popupBorder = glass.rimStrong
      palette.codeBorder = glass.rim
      palette.buttonBorder = glass.rimStrong
      palette.inlineCopyBorder = glass.rimStrong
      palette.rowSeparator = glass.separator
      palette.panelSeparator = glass.separator
      return palette
    }

    @ViewBuilder
    func surfaceFill(
      _ role: AgentsConnectSurfaceRole, cornerRadius: CGFloat
    ) -> some View {
      let shape = RoundedRectangle(cornerRadius: cornerRadius)
      if let glass {
        glass.fill(role, in: shape)
      } else {
        shape.fill(surfaceColor(role))
      }
    }

    private func surfaceColor(_ role: AgentsConnectSurfaceRole) -> Color {
      switch role {
      case .card: cardBackground
      case .popup: popupFill
      case .code: codeBackground
      case .button: buttonFill
      case .inlineCopy: inlineCopyFill
      case .stepBadge: stepBadgeFill
      case .hover: hoverFill
      case .destructiveButton: destructiveFill
      }
    }
  }

  extension AgentsConnectGlass {
    fileprivate static let minimumTextContrast = 4.5
    fileprivate static let minimumTertiaryContrast = 3.0

    fileprivate static func resolve(
      context: AgentsConnectGlassContext,
      palette: AgentsConnectPalette
    ) -> AgentsConnectGlass {
      func tintHex(_ color: Color) -> String {
        hexString(NSColor(color))
      }

      var nudges: [AgentsConnectGlassNudge] = []
      func surface(
        _ role: AgentsConnectSurfaceRole,
        hex: String,
        alpha: Double,
        material: AgentsConnectGlassMaterial,
        texts: [(Color, Double)]
      ) -> AgentsConnectGlassTint {
        let resolved = nudgedTint(
          hex: hex, baseAlpha: alpha, isDark: context.isDark, texts: texts
        )
        if resolved.hex != hex || resolved.alpha > alpha + 0.0001 {
          nudges.append(
            .init(
              role: role, fromAlpha: alpha, toAlpha: resolved.alpha,
              fromHex: hex, toHex: resolved.hex
            )
          )
        }
        return AgentsConnectGlassTint(
          hex: resolved.hex, alpha: resolved.alpha, material: material
        )
      }

      let card = surface(
        .card,
        hex: tintHex(palette.cardBackground),
        alpha: 0.82,
        material: context.isDark ? .regular : .thin,
        texts: [
          (palette.primaryText, minimumTextContrast),
          (palette.secondaryText, minimumTextContrast),
          (palette.tertiaryText, minimumTertiaryContrast),
          (palette.linkText, minimumTertiaryContrast),
        ]
      )
      let popup = surface(
        .popup,
        hex: tintHex(palette.popupFill),
        alpha: 0.88,
        material: .regular,
        texts: [
          (palette.primaryText, minimumTextContrast),
          (palette.secondaryText, minimumTextContrast),
        ]
      )
      let code = surface(
        .code,
        hex: tintHex(palette.codeBackground),
        alpha: 0.72,
        material: .thin,
        texts: [(palette.codeText, minimumTextContrast)]
      )
      let button = surface(
        .button,
        hex: tintHex(palette.buttonFill),
        alpha: 0.82,
        material: .thin,
        texts: [(palette.primaryText, minimumTextContrast)]
      )
      let inlineCopy = surface(
        .inlineCopy,
        hex: tintHex(palette.inlineCopyFill),
        alpha: 0.82,
        material: .thin,
        texts: [(palette.secondaryText, minimumTextContrast)]
      )
      let stepBadge = surface(
        .stepBadge,
        hex: tintHex(palette.stepBadgeFill),
        alpha: 0.80,
        material: .none,
        texts: [(palette.primaryText, minimumTextContrast)]
      )
      let destructiveButton = surface(
        .destructiveButton,
        hex: tintHex(palette.destructiveFill),
        alpha: 0.96,
        material: .thin,
        texts: [(palette.destructiveText, minimumTextContrast)]
      )
      let hover = AgentsConnectGlassTint(
        hex: button.hex,
        alpha: min(button.alpha + 0.04, 1),
        material: .none
      )

      let tints: [AgentsConnectSurfaceRole: AgentsConnectGlassTint] = [
        .card: card,
        .popup: popup,
        .code: code,
        .button: button,
        .inlineCopy: inlineCopy,
        .stepBadge: stepBadge,
        .hover: hover,
        .destructiveButton: destructiveButton,
      ]
      let dark = context.isDark
      return AgentsConnectGlass(
        isDark: dark,
        backdropOpacity: context.backdropOpacity,
        rim: dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12),
        rimStrong: dark ? Color.white.opacity(0.26) : Color.black.opacity(0.18),
        separator: dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08),
        nudges: nudges,
        tints: tints
      )
    }

    /// Raise a surface's tint until every text color that sits on it clears its
    /// minimum contrast against the tint composited over both a white and a
    /// black backdrop. Raise the tint's alpha first; if a fully opaque tint
    /// still fails, pull the tint toward black (dark themes) or white (light
    /// themes). Text colors stay exactly the Solid palette's.
    private static func nudgedTint(
      hex: String, baseAlpha: Double, isDark: Bool, texts: [(Color, Double)]
    ) -> (hex: String, alpha: Double) {
      var alpha = baseAlpha
      while alpha < 0.995 {
        if passes(hex: hex, alpha: alpha, texts: texts) {
          return (hex, rounded(alpha))
        }
        alpha += 0.005
      }
      if passes(hex: hex, alpha: 1, texts: texts) { return (hex, 1) }
      guard let base = NSColor(hex: hex)?.usingColorSpace(.sRGB) else {
        return (hex, 1)
      }
      let target = isDark ? NSColor.black : NSColor.white
      var fraction = 0.0
      while fraction <= 0.9 {
        let candidate = blend(base, with: target, fraction: fraction)
        let candidateHex = hexString(candidate)
        if passes(hex: candidateHex, alpha: 1, texts: texts) {
          return (candidateHex, 1)
        }
        fraction += 0.01
      }
      return (isDark ? "#000000" : "#FFFFFF", 1)
    }

    private static func passes(
      hex: String, alpha: Double, texts: [(Color, Double)]
    ) -> Bool {
      let tint = AgentsConnectGlassTint(hex: hex, alpha: alpha, material: .none)
      for (color, minimum) in texts {
        let foreground = NSColor(color)
        for backdrop in [NSColor.white, NSColor.black] {
          if FleckColorContrast.contrastRatio(
            foreground, against: tint.composited(over: backdrop)
          ) < minimum {
            return false
          }
        }
      }
      return true
    }

    private static func blend(
      _ color: NSColor, with target: NSColor, fraction: Double
    ) -> NSColor {
      let color = color.usingColorSpace(.sRGB) ?? .black
      let target = target.usingColorSpace(.sRGB) ?? .white
      let fraction = CGFloat(fraction)
      return NSColor(
        srgbRed: color.redComponent + (target.redComponent - color.redComponent) * fraction,
        green: color.greenComponent + (target.greenComponent - color.greenComponent) * fraction,
        blue: color.blueComponent + (target.blueComponent - color.blueComponent) * fraction,
        alpha: 1
      )
    }

    private static func rounded(_ value: Double) -> Double {
      (value * 1000).rounded() / 1000
    }

    private static func hexString(_ color: NSColor) -> String {
      guard let converted = color.usingColorSpace(.sRGB) else { return "#000000" }
      return String(
        format: "#%02X%02X%02X",
        Int((converted.redComponent * 255).rounded()),
        Int((converted.greenComponent * 255).rounded()),
        Int((converted.blueComponent * 255).rounded())
      )
    }
  }

  extension AgentsConnectPalette {
    static func resolve(
      theme: FleckThemeSnapshot,
      chromeAppearance: FleckChromeAppearance,
      glassOpacity: Double,
      reduceTransparency: Bool,
      increasedContrast: Bool
    ) -> AgentsConnectPalette {
      resolve(theme: theme).applyingGlass(
        theme: theme,
        context: AgentsConnectGlassContext.resolve(
          theme: theme,
          chromeAppearance: chromeAppearance,
          reduceTransparency: reduceTransparency,
          increasedContrast: increasedContrast,
          glassOpacity: glassOpacity
        )
      )
    }
  }

  private struct AgentsConnectGlassOpacityKey: EnvironmentKey {
    static let defaultValue: Double = 1
  }

  extension EnvironmentValues {
    var agentsConnectGlassOpacity: Double {
      get { self[AgentsConnectGlassOpacityKey.self] }
      set { self[AgentsConnectGlassOpacityKey.self] = newValue }
    }
  }
#endif
