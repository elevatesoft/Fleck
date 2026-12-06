#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  struct AgentsConnectPalette {
    let cardBackground: Color
    let cardBorder: Color
    let rowSeparator: Color
    let primaryText: Color
    let secondaryText: Color
    let tertiaryText: Color
    let buttonFill: Color
    let buttonBorder: Color
    let primaryButtonFill: Color
    let primaryButtonText: Color
    let codeBackground: Color
    let codeBorder: Color
    let codeText: Color
    let inlineCopyFill: Color
    let inlineCopyBorder: Color
    let stepBadgeFill: Color
    let linkText: Color
    let destructiveFill: Color
    let destructiveBorder: Color
    let destructiveText: Color
    let popupFill: Color
    let popupBorder: Color
    let hoverFill: Color
    let panelSeparator: Color
    let markText: Color

    static func resolve(theme: FleckThemeSnapshot) -> AgentsConnectPalette {
      guard theme.colorTheme == .monochrome, theme.notesSolidTheme == nil else {
        return derived(theme)
      }
      return theme.appearance == .dark ? .monochromeDark : .monochromeLight
    }

    static let monochromeDark = AgentsConnectPalette(
      cardBackground: color("#2B2B2B"),
      cardBorder: color("#404040"),
      rowSeparator: color("#3C3C3C"),
      primaryText: color("#ECECEA"),
      secondaryText: color("#BDBDBC"),
      tertiaryText: color("#8E8E8C"),
      buttonFill: color("#3A3A3A"),
      buttonBorder: color("#505050"),
      primaryButtonFill: color("#ECECEA"),
      primaryButtonText: color("#1E1E1E"),
      codeBackground: color("#1F1F1F"),
      codeBorder: color("#3A3A3A"),
      codeText: color("#D8D8D6"),
      inlineCopyFill: color("#2E2E2E"),
      inlineCopyBorder: color("#454545"),
      stepBadgeFill: color("#3A3A3A"),
      linkText: color("#9CC3FF"),
      destructiveFill: color("#3A2726"),
      destructiveBorder: color("#6A3A37"),
      destructiveText: color("#F59A92"),
      popupFill: color("#333333"),
      popupBorder: color("#4A4A4A"),
      hoverFill: color("#3D3D3D"),
      panelSeparator: color("#353535"),
      markText: color("#F4F4F4")
    )

    static let monochromeLight = AgentsConnectPalette(
      cardBackground: color("#FFFFFF"),
      cardBorder: color("#D1D5DA"),
      rowSeparator: color("#E0E3E6"),
      primaryText: color("#17191C"),
      secondaryText: color("#515960"),
      tertiaryText: color("#6B737B"),
      buttonFill: color("#FFFFFF"),
      buttonBorder: color("#BEC5CB"),
      primaryButtonFill: color("#17191C"),
      primaryButtonText: color("#FFFFFF"),
      codeBackground: color("#F2F4F6"),
      codeBorder: color("#D1D5DA"),
      codeText: color("#17191C"),
      inlineCopyFill: color("#FFFFFF"),
      inlineCopyBorder: color("#BEC5CB"),
      stepBadgeFill: color("#E8EBEE"),
      linkText: color("#2F6FD6"),
      destructiveFill: color("#FCEDEC"),
      destructiveBorder: color("#E7B4AF"),
      destructiveText: color("#C4372C"),
      popupFill: color("#FFFFFF"),
      popupBorder: color("#BEC5CB"),
      hoverFill: color("#F0F2F4"),
      panelSeparator: color("#E0E3E6"),
      markText: color("#17191C")
    )

    private static func derived(_ theme: FleckThemeSnapshot) -> AgentsConnectPalette {
      AgentsConnectPalette(
        cardBackground: theme.color(.card),
        cardBorder: theme.color(.border),
        rowSeparator: theme.color(.border).opacity(0.55),
        primaryText: theme.color(.textPrimary),
        secondaryText: theme.color(.textSecondary),
        tertiaryText: theme.color(.caption),
        buttonFill: theme.color(.raised),
        buttonBorder: theme.color(.border).opacity(0.75),
        primaryButtonFill: theme.color(.textPrimary),
        primaryButtonText: theme.color(.window),
        codeBackground: theme.color(.window),
        codeBorder: theme.color(.border).opacity(0.6),
        codeText: theme.color(.textPrimary),
        inlineCopyFill: theme.color(.raised),
        inlineCopyBorder: theme.color(.border).opacity(0.75),
        stepBadgeFill: theme.color(.raised),
        linkText: theme.color(.link),
        destructiveFill: theme.color(.error).opacity(0.14),
        destructiveBorder: theme.color(.error).opacity(0.5),
        destructiveText: theme.color(.error),
        popupFill: theme.color(.raised),
        popupBorder: theme.color(.border).opacity(0.8),
        hoverFill: theme.color(.hoverFill),
        panelSeparator: theme.color(.border).opacity(0.55),
        markText: theme.color(.textPrimary)
      )
    }

    private static func color(_ hex: String) -> Color {
      Color(nsColor: NSColor(hex: hex)!)
    }
  }
#endif
