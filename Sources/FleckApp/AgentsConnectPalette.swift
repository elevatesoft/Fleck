#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  struct AgentsConnectPalette {
    var cardBackground: Color
    var cardBorder: Color
    var rowSeparator: Color
    var primaryText: Color
    var secondaryText: Color
    var tertiaryText: Color
    var buttonFill: Color
    var buttonBorder: Color
    var primaryButtonFill: Color
    var primaryButtonText: Color
    var codeBackground: Color
    var codeBorder: Color
    var codeText: Color
    var inlineCopyFill: Color
    var inlineCopyBorder: Color
    var stepBadgeFill: Color
    var linkText: Color
    var destructiveFill: Color
    var destructiveBorder: Color
    var destructiveText: Color
    var popupFill: Color
    var popupBorder: Color
    var hoverFill: Color
    var panelSeparator: Color
    var markText: Color

    static func resolve(theme: FleckThemeSnapshot) -> AgentsConnectPalette {
      AgentsConnectPaletteRecipe.palette(for: theme)
    }

    /// Under the glass window the pane surface comes from the Settings chrome,
    /// so the Agents page takes those tokens instead of the paper derivation.
    /// The glass window styles the titlebar, sidebar and backing exactly like
    /// every other pane; inside the pane there is nothing translucent to build.
    static func resolve(
      theme: FleckThemeSnapshot, glassWindow: Bool, increasedContrast: Bool
    ) -> AgentsConnectPalette {
      guard glassWindow else { return resolve(theme: theme) }
      return settingsPane(theme: theme, increasedContrast: increasedContrast)
    }
  }

  /// Every surface and ink the Settings panes draw in the glass window, so the
  /// Agents cards, separators, buttons, popups, code blocks and text read the
  /// same as General, Appearance and About.
  extension AgentsConnectPalette {
    fileprivate static func settingsPane(
      theme: FleckThemeSnapshot, increasedContrast: Bool
    ) -> AgentsConnectPalette {
      func paper(_ ink: String, _ fallback: FleckThemeColor) -> Color {
        SettingsPaperStyle.color(
          Color(nsColor: NSColor(hex: ink) ?? .black), fallback: fallback, theme: theme)
      }
      func paint(_ hex: String) -> Color {
        Color(nsColor: NSColor(hex: hex) ?? .black)
      }
      let lightGlass =
        theme.colorTheme == .monochrome && theme.notesSolidTheme == nil
        && theme.appearance == .light
      let cardBorder = increasedContrast
        ? theme.color(.border)
        : lightGlass ? paint("#D2D5D9") : SettingsPaperStyle.groupEdge(theme)
      let separator = lightGlass ? paint("#E1E3E6") : SettingsPaperStyle.seam(theme)
      let buttonFill = paper("#3A3A3A", .raised)
      let buttonBorder = increasedContrast ? theme.color(.border) : paper("#505050", .border)
      return AgentsConnectPalette(
        cardBackground: SettingsPaperStyle.group(theme),
        cardBorder: cardBorder,
        rowSeparator: separator,
        primaryText: SettingsPaperStyle.title(theme),
        secondaryText: SettingsPaperStyle.secondary(theme),
        tertiaryText: SettingsPaperStyle.groupLabel(theme),
        buttonFill: buttonFill,
        buttonBorder: buttonBorder,
        primaryButtonFill: SettingsPaperStyle.title(theme),
        primaryButtonText: SettingsPaperStyle.window(theme),
        codeBackground: SettingsPaperStyle.activeSearch(theme),
        codeBorder: SettingsPaperStyle.seam(theme),
        codeText: SettingsPaperStyle.secondary(theme),
        inlineCopyFill: SettingsPaperStyle.hovered(theme),
        inlineCopyBorder: buttonBorder,
        stepBadgeFill: buttonFill,
        linkText: theme.color(.link),
        destructiveFill: paper("#3A2726", .card),
        destructiveBorder: increasedContrast ? theme.color(.border) : paper("#6A3A37", .border),
        destructiveText: theme.color(.error),
        popupFill: SettingsPaperStyle.searchPanel(theme),
        popupBorder: SettingsPaperStyle.searchPanelEdge(theme),
        hoverFill: SettingsPaperStyle.hovered(theme),
        panelSeparator: separator,
        markText: SettingsPaperStyle.title(theme)
      )
    }
  }

  private struct AgentsConnectPaletteKey: EnvironmentKey {
    static let defaultValue: AgentsConnectPalette? = nil
  }

  extension EnvironmentValues {
    var agentsConnectPalette: AgentsConnectPalette? {
      get { self[AgentsConnectPaletteKey.self] }
      set { self[AgentsConnectPaletteKey.self] = newValue }
    }
  }

  /// An opaque OKLCH tone. The Agents paper is expressed as fixed lightness
  /// steps and chroma fractions of the theme's semantic tokens so the same
  /// relationships hold on every theme, while Monochrome resolves to the
  /// Paper values exactly.
  private struct AgentsPaperTone {
    var lightness: Double
    var chroma: Double
    var hue: Double

    init(lightness: Double, chroma: Double, hue: Double) {
      self.lightness = lightness
      self.chroma = chroma
      self.hue = hue
    }

    init(hex: String) {
      let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
      let value = UInt64(digits.prefix(6), radix: 16) ?? 0
      let red = Self.linear(Double((value >> 16) & 0xFF) / 255)
      let green = Self.linear(Double((value >> 8) & 0xFF) / 255)
      let blue = Self.linear(Double(value & 0xFF) / 255)
      let l = cbrt(0.412_221_470_8 * red + 0.536_332_536_3 * green + 0.051_445_992_9 * blue)
      let m = cbrt(0.211_903_498_2 * red + 0.680_699_545_1 * green + 0.107_396_956_6 * blue)
      let s = cbrt(0.088_302_461_9 * red + 0.281_718_837_6 * green + 0.629_978_700_5 * blue)
      let lightness = 0.210_454_255_3 * l + 0.793_617_785 * m - 0.004_072_046_8 * s
      let a = 1.977_998_495_1 * l - 2.428_592_205 * m + 0.450_593_709_9 * s
      let b = 0.025_904_037_1 * l + 0.782_771_766_2 * m - 0.808_675_766 * s
      self.init(
        lightness: lightness,
        chroma: (a * a + b * b).squareRoot(),
        hue: (atan2(b, a) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
      )
    }

    var hex: String {
      let radians = hue * .pi / 180
      let a = chroma * cos(radians)
      let b = chroma * sin(radians)
      let l = pow(lightness + 0.396_337_777_4 * a + 0.215_803_757_3 * b, 3)
      let m = pow(lightness - 0.105_561_345_8 * a - 0.063_854_172_8 * b, 3)
      let s = pow(lightness - 0.089_484_177_5 * a - 1.291_485_548 * b, 3)
      let red = 4.076_741_662_1 * l - 3.307_711_591_3 * m + 0.230_969_929_2 * s
      let green = -1.268_438_004_6 * l + 2.609_757_401_1 * m - 0.341_319_396_5 * s
      let blue = -0.004_196_086_3 * l - 0.703_418_614_7 * m + 1.707_614_701 * s
      return String(
        format: "#%02X%02X%02X",
        Self.channel(red), Self.channel(green), Self.channel(blue)
      )
    }

    func with(lightness: Double? = nil, chroma: Double? = nil, hue: Double? = nil) -> Self {
      Self(
        lightness: lightness ?? self.lightness,
        chroma: chroma ?? self.chroma,
        hue: hue ?? self.hue
      )
    }

    func nudged(forContrast minimum: Double, against background: Self) -> Self {
      guard contrast(against: background) < minimum else { return self }
      let direction: Double = lightness >= background.lightness ? 1 : -1
      var result = self
      while result.contrast(against: background) < minimum,
        result.lightness > 0, result.lightness < 1
      {
        result.lightness += direction * 0.002
      }
      return result
    }

    func contrast(against other: Self) -> Double {
      let first = Self.luminance(hex)
      let second = Self.luminance(other.hex)
      return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    func asColor() -> Color {
      Color(nsColor: NSColor(hex: hex) ?? .black)
    }

    private static func linear(_ value: Double) -> Double {
      value <= 0.040_45 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func channel(_ value: Double) -> Int {
      let encoded =
        value <= 0.003_130_8 ? 12.92 * value : 1.055 * pow(max(value, 0), 1 / 2.4) - 0.055
      return Int((min(max(encoded, 0), 1) * 255).rounded())
    }

    private static func luminance(_ hex: String) -> Double {
      let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
      let value = UInt64(digits.prefix(6), radix: 16) ?? 0
      let red = linear(Double((value >> 16) & 0xFF) / 255)
      let green = linear(Double((value >> 8) & 0xFF) / 255)
      let blue = linear(Double(value & 0xFF) / 255)
      return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }
  }

  private enum AgentsConnectPaletteRecipe {
    static let minimumTextContrast = 4.5
    static let minimumTertiaryContrast = 3.0
    static let minimumBorderContrast = 1.5

    static func palette(for theme: FleckThemeSnapshot) -> AgentsConnectPalette {
      let tokens = theme.palette
      let accent = AgentsPaperTone(hex: tokens[.accent])
      let error = AgentsPaperTone(hex: tokens[.error])
      var tones =
        theme.appearance == .dark
        ? darkTones(theme: theme, accent: accent, error: error)
        : lightTones(theme: theme, accent: accent, error: error)

      tones.primaryText = tones.primaryText.nudged(
        forContrast: minimumTextContrast, against: tones.cardBackground)
      tones.secondaryText = tones.secondaryText.nudged(
        forContrast: minimumTextContrast, against: tones.cardBackground)
      tones.tertiaryText = tones.tertiaryText.nudged(
        forContrast: minimumTertiaryContrast, against: tones.cardBackground)
      tones.primaryButtonText = tones.primaryButtonText.nudged(
        forContrast: minimumTextContrast, against: tones.primaryButtonFill)
      tones.buttonBorder = tones.buttonBorder.nudged(
        forContrast: minimumBorderContrast, against: tones.cardBackground)
      tones.popupBorder = tones.popupBorder.nudged(
        forContrast: minimumBorderContrast, against: tones.cardBackground)

      return AgentsConnectPalette(
        cardBackground: tones.cardBackground.asColor(),
        cardBorder: tones.cardBorder.asColor(),
        rowSeparator: tones.rowSeparator.asColor(),
        primaryText: tones.primaryText.asColor(),
        secondaryText: tones.secondaryText.asColor(),
        tertiaryText: tones.tertiaryText.asColor(),
        buttonFill: tones.buttonFill.asColor(),
        buttonBorder: tones.buttonBorder.asColor(),
        primaryButtonFill: tones.primaryButtonFill.asColor(),
        primaryButtonText: tones.primaryButtonText.asColor(),
        codeBackground: tones.codeBackground.asColor(),
        codeBorder: tones.codeBorder.asColor(),
        codeText: tones.codeText.asColor(),
        inlineCopyFill: tones.inlineCopyFill.asColor(),
        inlineCopyBorder: tones.inlineCopyBorder.asColor(),
        stepBadgeFill: tones.stepBadgeFill.asColor(),
        linkText: tones.linkText.asColor(),
        destructiveFill: tones.destructiveFill.asColor(),
        destructiveBorder: tones.destructiveBorder.asColor(),
        destructiveText: tones.destructiveText.asColor(),
        popupFill: tones.popupFill.asColor(),
        popupBorder: tones.popupBorder.asColor(),
        hoverFill: tones.hoverFill.asColor(),
        panelSeparator: tones.panelSeparator.asColor(),
        markText: tones.markText.asColor()
      )
    }

    private struct Tones {
      var cardBackground: AgentsPaperTone
      var cardBorder: AgentsPaperTone
      var rowSeparator: AgentsPaperTone
      var primaryText: AgentsPaperTone
      var secondaryText: AgentsPaperTone
      var tertiaryText: AgentsPaperTone
      var buttonFill: AgentsPaperTone
      var buttonBorder: AgentsPaperTone
      var primaryButtonFill: AgentsPaperTone
      var primaryButtonText: AgentsPaperTone
      var codeBackground: AgentsPaperTone
      var codeBorder: AgentsPaperTone
      var codeText: AgentsPaperTone
      var inlineCopyFill: AgentsPaperTone
      var inlineCopyBorder: AgentsPaperTone
      var stepBadgeFill: AgentsPaperTone
      var linkText: AgentsPaperTone
      var destructiveFill: AgentsPaperTone
      var destructiveBorder: AgentsPaperTone
      var destructiveText: AgentsPaperTone
      var popupFill: AgentsPaperTone
      var popupBorder: AgentsPaperTone
      var hoverFill: AgentsPaperTone
      var panelSeparator: AgentsPaperTone
      var markText: AgentsPaperTone
    }

    /// Paper's solid dark paper is neutral, so its surfaces take a tenth of the
    /// accent's chroma: vivid themes keep a tint, Monochrome stays gray. Every
    /// surface is a fixed lightness step from the card, whose lightness is the
    /// theme's raised surface.
    private static func darkTones(
      theme: FleckThemeSnapshot, accent: AgentsPaperTone, error: AgentsPaperTone
    ) -> Tones {
      let object = AgentsPaperTone(hex: theme.palette[.raised])
      let card = AgentsPaperTone(
        lightness: object.lightness - 0.00725,
        chroma: accent.chroma * 0.10,
        hue: accent.hue
      )
      func surface(_ delta: Double) -> AgentsPaperTone {
        card.with(lightness: card.lightness + delta)
      }
      func destructive(_ delta: Double, chroma: Double, hueOffset: Double) -> AgentsPaperTone {
        AgentsPaperTone(
          lightness: card.lightness + delta,
          chroma: error.chroma * chroma,
          hue: error.hue + hueOffset
        )
      }

      let ink = AgentsPaperTone(hex: theme.palette[.textPrimary])
      let secondary = AgentsPaperTone(hex: theme.palette[.textSecondary])
      let caption = AgentsPaperTone(hex: theme.palette[.caption])
      let window = AgentsPaperTone(hex: theme.palette[.window])
      let primaryText = ink.with(lightness: ink.lightness - 0.0184)
      let buttonFill = surface(0.0588)

      return Tones(
        cardBackground: card,
        cardBorder: surface(0.0815),
        rowSeparator: surface(0.0674),
        primaryText: primaryText,
        secondaryText: secondary.with(
          lightness: secondary.lightness - 0.00893,
          chroma: ink.chroma * 0.377,
          hue: ink.hue
        ),
        tertiaryText: caption.with(
          lightness: caption.lightness - 0.119,
          chroma: ink.chroma * 0.67,
          hue: ink.hue
        ),
        buttonFill: buttonFill,
        buttonBorder: surface(0.1415),
        primaryButtonFill: primaryText,
        primaryButtonText: window.with(lightness: window.lightness + 0.0221, chroma: 0, hue: 0),
        codeBackground: surface(-0.0504),
        codeBorder: buttonFill,
        codeText: ink.with(lightness: ink.lightness - 0.0796),
        inlineCopyFill: surface(0.0118),
        inlineCopyBorder: surface(0.1010),
        stepBadgeFill: buttonFill,
        linkText: link(accent: accent, lightness: 0.811, chroma: 0.095, hue: 258.8),
        destructiveFill: destructive(0.0060, chroma: 0.1944, hueOffset: -1.3),
        destructiveBorder: destructive(0.1180, chroma: 0.4600, hueOffset: 0.6),
        destructiveText: destructive(0.4879, chroma: 0.7380, hueOffset: 1.6),
        popupFill: surface(0.0314),
        popupBorder: surface(0.1200),
        hoverFill: surface(0.0707),
        panelSeparator: surface(0.0399),
        markText: ink.with(lightness: ink.lightness + 0.0054, chroma: 0, hue: 0)
      )
    }

    /// Paper's light paper keeps the cool cast of the theme's line and fill
    /// tokens. Lines and fills are lightness steps from the card, with the
    /// theme's border or sidebar chroma at fixed fractions.
    private static func lightTones(
      theme: FleckThemeSnapshot, accent: AgentsPaperTone, error: AgentsPaperTone
    ) -> Tones {
      let card = AgentsPaperTone(hex: theme.palette[.card])
      let border = AgentsPaperTone(hex: theme.palette[.border])
      let sidebar = AgentsPaperTone(hex: theme.palette[.sidebar])
      func surface(
        _ delta: Double, chroma: Double = 0, hue: Double = 0
      ) -> AgentsPaperTone {
        AgentsPaperTone(lightness: card.lightness + delta, chroma: chroma, hue: hue)
      }
      func destructive(_ delta: Double, chroma: Double, hueOffset: Double) -> AgentsPaperTone {
        AgentsPaperTone(
          lightness: card.lightness + delta,
          chroma: error.chroma * chroma,
          hue: error.hue + hueOffset
        )
      }

      let cardBorder = surface(-0.1286, chroma: border.chroma * 0.70, hue: border.hue)
      let buttonBorder = surface(-0.1802, chroma: border.chroma * 0.973, hue: border.hue)
      let raised = AgentsPaperTone(hex: theme.palette[.raised])
      let ink = AgentsPaperTone(hex: theme.palette[.textPrimary])
      let caption = AgentsPaperTone(hex: theme.palette[.caption])
      let separator = surface(-0.0856, chroma: border.chroma * 0.44, hue: border.hue)

      return Tones(
        cardBackground: card,
        cardBorder: cardBorder,
        rowSeparator: separator,
        primaryText: ink,
        secondaryText: AgentsPaperTone(hex: theme.palette[.textSecondary]),
        tertiaryText: caption.with(
          lightness: caption.lightness + 0.08443,
          chroma: caption.chroma * 1.0206
        ),
        buttonFill: raised,
        buttonBorder: buttonBorder,
        primaryButtonFill: ink,
        primaryButtonText: AgentsPaperTone(hex: theme.palette[.window]),
        codeBackground: sidebar,
        codeBorder: cardBorder,
        codeText: ink,
        inlineCopyFill: raised,
        inlineCopyBorder: buttonBorder,
        stepBadgeFill: surface(-0.0614, chroma: border.chroma * 0.44, hue: border.hue),
        linkText: link(accent: accent, lightness: 0.557, chroma: 0.172, hue: 259.65),
        destructiveFill: destructive(-0.0435, chroma: 0.0904, hueOffset: -10.6),
        destructiveBorder: destructive(-0.186, chroma: 0.330, hueOffset: -5.2),
        destructiveText: destructive(-0.452, chroma: 0.988, hueOffset: -0.7),
        popupFill: raised,
        popupBorder: buttonBorder,
        hoverFill: surface(-0.0398, chroma: sidebar.chroma, hue: sidebar.hue),
        panelSeparator: separator,
        markText: ink
      )
    }

    /// Links follow the theme accent. Monochrome's accent is achromatic, so it
    /// takes the Paper system-link blue at the calibrated lightness instead.
    private static func link(
      accent: AgentsPaperTone, lightness: Double, chroma: Double, hue: Double
    ) -> AgentsPaperTone {
      guard accent.chroma < 0.02 else { return accent }
      return AgentsPaperTone(lightness: lightness, chroma: chroma, hue: hue)
    }
  }
#endif
