import AppKit
import FleckCore
import Foundation
import SwiftUI
import Testing

@testable import FleckApp

@Suite("AgentsConnectPalette")
struct AgentsConnectPaletteTests {
  /// The calibrated Paper values. `AgentsConnectPalette` derives every field
  /// from the theme's semantic tokens; applied to the Monochrome palette those
  /// relationships must land on these exact values.
  @Test func monochromeDarkMatchesThePaperCalibration() {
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
    #expect(hex(palette.hoverFill) == "#3D3D3D")
    #expect(hex(palette.markText) == "#F4F4F4")
  }

  @Test func monochromeLightMatchesThePaperCalibration() {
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
    #expect(hex(palette.codeBorder) == "#D1D5DA")
    #expect(hex(palette.codeText) == "#17191C")
    #expect(hex(palette.inlineCopyFill) == "#FFFFFF")
    #expect(hex(palette.inlineCopyBorder) == "#BEC5CB")
    #expect(hex(palette.stepBadgeFill) == "#E8EBEE")
    #expect(hex(palette.linkText) == "#2F6FD6")
    #expect(hex(palette.destructiveFill) == "#FCEDEC")
    #expect(hex(palette.destructiveBorder) == "#E7B4AF")
    #expect(hex(palette.destructiveText) == "#C4372C")
    #expect(hex(palette.popupFill) == "#FFFFFF")
    #expect(hex(palette.popupBorder) == "#BEC5CB")
    #expect(hex(palette.hoverFill) == "#F0F2F4")
    #expect(hex(palette.markText) == "#17191C")
  }

  @Test func everyCatalogThemeResolvesAnOpaquePalette() {
    for choice in NotesSolidThemeChoice.all {
      for appearance in [FleckThemeAppearance.light, .dark] {
        let theme = catalogTheme(choice, appearance: appearance)
        let palette = AgentsConnectPalette.resolve(theme: theme)
        for color in palette.allColors {
          let resolved = NSColor(color).usingColorSpace(.sRGB)
          #expect(resolved != nil, "\(choice.identifier) \(appearance.rawValue)")
          #expect(resolved?.alphaComponent == 1, "\(choice.identifier) \(appearance.rawValue)")
        }
        #expect(hex(palette.cardBackground) != hex(palette.primaryText))
      }
    }
  }

  /// Contrast guard: primary and secondary text on the card ≥ 4.5:1, tertiary
  /// ≥ 3:1, primary button text on its fill ≥ 4.5:1, and button/popup borders
  /// ≥ 1.5:1 against the card.
  ///
  /// Recorded guard nudges (the only catalog palettes whose derived lightness
  /// had to move):
  /// - OLED dark popupBorder → #353535
  /// - Evernight dark popupBorder → #3B3B3B
  @Test func contrastGuardHoldsForEveryCatalogTheme() {
    for choice in NotesSolidThemeChoice.all {
      for appearance in [FleckThemeAppearance.light, .dark] {
        let theme = catalogTheme(choice, appearance: appearance)
        let palette = AgentsConnectPalette.resolve(theme: theme)
        let label = "\(choice.identifier) \(appearance.rawValue)"
        let card = palette.cardBackground

        #expect(contrast(palette.primaryText, card) >= 4.5, "\(label) primary text")
        #expect(contrast(palette.secondaryText, card) >= 4.5, "\(label) secondary text")
        #expect(contrast(palette.tertiaryText, card) >= 3, "\(label) tertiary text")
        #expect(
          contrast(palette.primaryButtonText, palette.primaryButtonFill) >= 4.5,
          "\(label) primary button")
        #expect(contrast(palette.buttonBorder, card) >= 1.5, "\(label) button border")
        #expect(contrast(palette.popupBorder, card) >= 1.5, "\(label) popup border")
      }
    }

    let oled = AgentsConnectPalette.resolve(
      theme: catalogTheme(.standard(.oled), appearance: .dark))
    #expect(hex(oled.popupBorder) == "#353535")
    let evernight = AgentsConnectPalette.resolve(
      theme: catalogTheme(.notes(.evernight), appearance: .dark))
    #expect(hex(evernight.popupBorder) == "#3B3B3B")
  }

  @Test func linksFollowTheThemeAccent() {
    let accentFamilies: [NotesSolidThemeChoice] = [
      .standard(.capy), .standard(.absolutely), .standard(.oled), .standard(.codex),
      .standard(.github), .standard(.linear), .standard(.notion),
      .notes(.everforest), .notes(.evernight), .notes(.firecrawl), .notes(.tidal),
    ]
    for choice in accentFamilies {
      for appearance in [FleckThemeAppearance.light, .dark] {
        let theme = catalogTheme(choice, appearance: appearance)
        let palette = AgentsConnectPalette.resolve(theme: theme)
        #expect(
          isClose(hex(palette.linkText), to: theme.palette[.accent]),
          "\(choice.identifier) \(appearance.rawValue)")
      }
    }
  }

  @Test func darkCardsStayNeutralUnderColourfulAccents() {
    let families: [NotesSolidThemeChoice] = [
      .standard(.capy), .standard(.absolutely), .standard(.oled), .standard(.codex),
      .standard(.github), .standard(.linear), .standard(.notion),
      .notes(.everforest), .notes(.evernight), .notes(.firecrawl), .notes(.tidal),
    ]
    for choice in families {
      let palette = AgentsConnectPalette.resolve(
        theme: catalogTheme(choice, appearance: .dark))
      for (name, color) in [
        ("card", palette.cardBackground), ("border", palette.cardBorder),
        ("separator", palette.rowSeparator), ("button", palette.buttonFill),
        ("popup", palette.popupFill), ("hover", palette.hoverFill),
      ] {
        let value = hex(color)
        let channels = [1, 3, 5].map { value.dropFirst($0).prefix(2) }
        #expect(Set(channels).count == 1, "\(choice.identifier) \(name) \(value)")
      }
    }
  }

  @Test func solidNotesThemesDoNotUseTheMonochromePaperPalette() {
    let firecrawl = AgentsConnectPalette.resolve(
      theme: catalogTheme(.notes(.firecrawl), appearance: .dark))
    let monochrome = AgentsConnectPalette.resolve(theme: theme(.monochrome, mode: .dark))

    #expect(hex(firecrawl.cardBackground) != hex(monochrome.cardBackground))
    #expect(hex(firecrawl.cardBackground) != "#2B2B2B")
  }

  private func catalogTheme(
    _ choice: NotesSolidThemeChoice, appearance: FleckThemeAppearance
  ) -> FleckThemeSnapshot {
    var preferences = AppPreferences()
    choice.select(in: &preferences)
    preferences.theme = appearance == .dark ? .dark : .light
    let base = FleckThemeSnapshot.resolve(
      colorTheme: preferences.colorTheme,
      mode: preferences.theme,
      systemAppearance: appearance,
      reduceTransparency: false,
      increasedContrast: false
    )
    return SettingsPaperStyle.snapshot(base, preferences: preferences)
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

  private func contrast(_ first: Color, _ second: Color) -> Double {
    FleckColorContrast.contrastRatio(NSColor(first), against: NSColor(second))
  }

  private func isClose(_ value: String, to expected: String) -> Bool {
    guard
      let first = FleckColorHex.nsColor(from: value),
      let second = FleckColorHex.nsColor(from: expected)
    else { return false }
    return channelClose(first.redComponent, second.redComponent)
      && channelClose(first.greenComponent, second.greenComponent)
      && channelClose(first.blueComponent, second.blueComponent)
  }

  private func channelClose(_ first: CGFloat, _ second: CGFloat) -> Bool {
    abs((first * 255).rounded() - (second * 255).rounded()) <= 1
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

extension AgentsConnectPalette {
  fileprivate var allColors: [Color] {
    [
      cardBackground, cardBorder, rowSeparator, primaryText, secondaryText, tertiaryText,
      buttonFill, buttonBorder, primaryButtonFill, primaryButtonText, codeBackground,
      codeBorder, codeText, inlineCopyFill, inlineCopyBorder, stepBadgeFill, linkText,
      destructiveFill, destructiveBorder, destructiveText, popupFill, popupBorder,
      hoverFill, panelSeparator, markText,
    ]
  }
}
