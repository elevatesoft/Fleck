import AppKit
import FleckCore
import Foundation
import SwiftUI
import Testing

@testable import FleckApp

@Suite("AgentsConnectPalette")
struct AgentsConnectPaletteTests {
  @Test func monochromeDarkUsesThePaperValues() {
    let palette = AgentsConnectPalette.resolve(theme: theme(.monochrome, mode: .dark))

    #expect(hex(palette.cardBackground) == "#2B2B2B")
    #expect(hex(palette.cardBorder) == "#404040")
    #expect(hex(palette.rowSeparator) == "#3C3C3C")
    #expect(hex(palette.panelSeparator) == "#353535")
    #expect(hex(palette.primaryText) == "#ECECEA")
    #expect(hex(palette.secondaryText) == "#BDBDBC")
    #expect(hex(palette.tertiaryText) == "#8E8E8C")
    #expect(hex(palette.buttonFill) == "#3A3A3A")
    #expect(hex(palette.buttonBorder) == "#505050")
    #expect(hex(palette.primaryButtonFill) == "#ECECEA")
    #expect(hex(palette.primaryButtonText) == "#1E1E1E")
    #expect(hex(palette.codeBackground) == "#1F1F1F")
    #expect(hex(palette.codeBorder) == "#3A3A3A")
    #expect(hex(palette.codeText) == "#D8D8D6")
    #expect(hex(palette.inlineCopyFill) == "#2E2E2E")
    #expect(hex(palette.inlineCopyBorder) == "#454545")
    #expect(hex(palette.stepBadgeFill) == "#3A3A3A")
    #expect(hex(palette.linkText) == "#9CC3FF")
    #expect(hex(palette.destructiveFill) == "#3A2726")
    #expect(hex(palette.destructiveBorder) == "#6A3A37")
    #expect(hex(palette.destructiveText) == "#F59A92")
    #expect(hex(palette.popupFill) == "#333333")
    #expect(hex(palette.popupBorder) == "#4A4A4A")
    #expect(hex(palette.markText) == "#F4F4F4")
  }

  @Test func monochromeLightUsesThePaperValues() {
    let palette = AgentsConnectPalette.resolve(theme: theme(.monochrome, mode: .light))

    #expect(hex(palette.cardBackground) == "#FFFFFF")
    #expect(hex(palette.cardBorder) == "#D1D5DA")
    #expect(hex(palette.rowSeparator) == "#E0E3E6")
    #expect(hex(palette.panelSeparator) == "#E0E3E6")
    #expect(hex(palette.primaryText) == "#17191C")
    #expect(hex(palette.secondaryText) == "#515960")
    #expect(hex(palette.tertiaryText) == "#6B737B")
    #expect(hex(palette.buttonFill) == "#FFFFFF")
    #expect(hex(palette.buttonBorder) == "#BEC5CB")
    #expect(hex(palette.primaryButtonFill) == "#17191C")
    #expect(hex(palette.primaryButtonText) == "#FFFFFF")
    #expect(hex(palette.codeBackground) == "#F2F4F6")
    #expect(hex(palette.stepBadgeFill) == "#E8EBEE")
    #expect(hex(palette.linkText) == "#2F6FD6")
    #expect(hex(palette.destructiveFill) == "#FCEDEC")
    #expect(hex(palette.destructiveBorder) == "#E7B4AF")
    #expect(hex(palette.destructiveText) == "#C4372C")
    #expect(hex(palette.markText) == "#17191C")
  }

  @Test(arguments: FleckColorTheme.allCases)
  func everyOtherThemeDerivesItsPaletteFromSemanticTokens(_ family: FleckColorTheme) {
    guard family != .monochrome else { return }
    let theme = theme(family, mode: .dark)
    let palette = AgentsConnectPalette.resolve(theme: theme)

    #expect(hex(palette.cardBackground) == hex(theme.color(.card)))
    #expect(hex(palette.cardBorder) == hex(theme.color(.border)))
    #expect(hex(palette.primaryText) == hex(theme.color(.textPrimary)))
    #expect(hex(palette.secondaryText) == hex(theme.color(.textSecondary)))
    #expect(hex(palette.tertiaryText) == hex(theme.color(.caption)))
    #expect(hex(palette.buttonFill) == hex(theme.color(.raised)))
    #expect(hex(palette.primaryButtonFill) == hex(theme.color(.textPrimary)))
    #expect(hex(palette.codeBackground) == hex(theme.color(.window)))
    #expect(hex(palette.linkText) == hex(theme.color(.link)))
    #expect(hex(palette.markText) == hex(theme.color(.textPrimary)))
  }

  @Test func solidNotesThemesDoNotUseTheMonochromePaperPalette() {
    var theme = theme(.monochrome, mode: .dark)
    theme.notesSolidTheme = .firecrawl
    let palette = AgentsConnectPalette.resolve(theme: theme)

    #expect(hex(palette.cardBackground) != "#2B2B2B")
    #expect(hex(palette.cardBackground) == hex(theme.color(.card)))
  }

  private func theme(_ family: FleckColorTheme, mode: AppTheme) -> FleckThemeSnapshot {
    FleckThemeSnapshot.resolve(
      colorTheme: family,
      mode: mode,
      systemAppearance: mode == .dark ? .dark : .light,
      reduceTransparency: false,
      increasedContrast: false
    )
  }

  private func hex(_ color: Color) -> String {
    guard
      let converted = NSColor(color).usingColorSpace(.sRGB)
    else { return "#000000" }
    return String(
      format: "#%02X%02X%02X",
      Int((converted.redComponent * 255).rounded()),
      Int((converted.greenComponent * 255).rounded()),
      Int((converted.blueComponent * 255).rounded())
    )
  }
}
