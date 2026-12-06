import AppKit
import FleckCore
import Foundation
import SwiftUI
import Testing

@testable import FleckApp

@Suite("AgentsConnectGlassPalette")
struct AgentsConnectGlassPaletteTests {
  @Test func glassResolvesForEveryCatalogThemeAndAppearance() {
    #expect(NotesSolidThemeChoice.all.count == 12)
    #expect(FleckThemeAppearance.allCases.count == 2)

    for choice in NotesSolidThemeChoice.all {
      for appearance in [FleckThemeAppearance.light, .dark] {
        let theme = catalogTheme(choice, appearance: appearance)
        let solid = AgentsConnectPalette.resolve(theme: theme)
        let glass = glassPalette(theme)
        let label = "\(choice.identifier) \(appearance.rawValue)"

        #expect(glass.glass != nil, "\(label) glass")
        #expect(sameText(solid, glass), "\(label) text stays identical")
        #expect(alpha(glass.cardBackground) < 1, "\(label) card")
        #expect(alpha(glass.codeBackground) < 1, "\(label) code")
        for surface in [
          glass.cardBackground, glass.popupFill, glass.codeBackground,
          glass.buttonFill, glass.inlineCopyFill, glass.stepBadgeFill,
          glass.hoverFill, glass.destructiveFill,
        ] {
          #expect(alpha(surface) > 0.5, "\(label) surface keeps a veil")
        }
      }
    }
  }

  @Test func reduceTransparencyAndIncreaseContrastFallBackToSolid() {
    for choice in NotesSolidThemeChoice.all {
      for appearance in [FleckThemeAppearance.light, .dark] {
        let theme = catalogTheme(choice, appearance: appearance)
        let solid = AgentsConnectPalette.resolve(theme: theme)

        let reduced = AgentsConnectPalette.resolve(
          theme: theme,
          chromeAppearance: .glass,
          glassOpacity: 1,
          reduceTransparency: true,
          increasedContrast: false
        )
        #expect(reduced.glass == nil, "\(choice.identifier) reduce transparency")
        #expect(allHex(reduced) == allHex(solid), "\(choice.identifier) reduce transparency")

        let contrasted = AgentsConnectPalette.resolve(
          theme: theme,
          chromeAppearance: .glass,
          glassOpacity: 1,
          reduceTransparency: false,
          increasedContrast: true
        )
        #expect(contrasted.glass == nil, "\(choice.identifier) increase contrast")
        #expect(allHex(contrasted) == allHex(solid), "\(choice.identifier) increase contrast")
      }
    }
  }

  @Test func solidChromeDoesNotGetGlassSurfaces() {
    for choice in NotesSolidThemeChoice.all {
      let theme = catalogTheme(choice, appearance: .light)
      let solid = AgentsConnectPalette.resolve(
        theme: theme,
        chromeAppearance: .solid,
        glassOpacity: 1,
        reduceTransparency: false,
        increasedContrast: false
      )
      #expect(solid.glass == nil)
    }
  }

  /// Every text color keeps the Solid palette's exact value. Its glass surface
  /// raises its tint until the text clears the minimum contrast against that
  /// tint composited over both a white and a black backdrop.
  @Test func contrastGuardPassesOverWhiteAndBlackBackdrops() throws {
    for choice in NotesSolidThemeChoice.all {
      for appearance in [FleckThemeAppearance.light, .dark] {
        let theme = catalogTheme(choice, appearance: appearance)
        let palette = glassPalette(theme)
        let glass = try #require(palette.glass)
        let label = "\(choice.identifier) \(appearance.rawValue)"

        func check(_ text: Color, on tint: AgentsConnectGlassTint, _ minimum: Double) {
          for backdrop in [NSColor.white, NSColor.black] {
            let background = tint.composited(over: backdrop)
            let ratio = FleckColorContrast.contrastRatio(NSColor(text), against: background)
            #expect(ratio >= minimum - 0.001, "\(label) \(tint.hex) on backdrop")
          }
        }

        check(palette.primaryText, on: glass.tint(.card), 4.5)
        check(palette.secondaryText, on: glass.tint(.card), 4.5)
        check(palette.tertiaryText, on: glass.tint(.card), 3)
        check(palette.linkText, on: glass.tint(.card), 3)
        check(palette.primaryText, on: glass.tint(.popup), 4.5)
        check(palette.secondaryText, on: glass.tint(.popup), 4.5)
        check(palette.codeText, on: glass.tint(.code), 4.5)
        check(palette.primaryText, on: glass.tint(.button), 4.5)
        check(palette.secondaryText, on: glass.tint(.inlineCopy), 4.5)
        check(palette.primaryText, on: glass.tint(.stepBadge), 4.5)
        check(palette.primaryText, on: glass.tint(.hover), 4.5)
        check(palette.destructiveText, on: glass.tint(.destructiveButton), 4.5)
      }
    }
  }

  @Test func glassNudgeRecordIsDocumented() {
    var records: [String] = []
    for choice in NotesSolidThemeChoice.all {
      for appearance in [FleckThemeAppearance.light, .dark] {
        let theme = catalogTheme(choice, appearance: appearance)
        let glass = glassPalette(theme).glass!
        for nudge in glass.nudges {
          records.append(
            "\(choice.identifier) \(appearance.rawValue) \(nudge.role) "
              + "\(nudge.fromHex)@\(nudge.fromAlpha) → \(nudge.toHex)@\(nudge.toAlpha)"
          )
        }
      }
    }
    // The guard's only recorded moves. Every entry raises a surface's tint
    // alpha; the two everforest button/badge entries also pull the tint toward
    // black because a fully opaque original still missed 4.5:1.
    #expect(records.count == 61)
    #expect(records.contains("monochrome dark card #2B2B2B@0.82 → #2B2B2B@0.89"))
    #expect(records.contains("monochrome dark inlineCopy #2E2E2E@0.82 → #2E2E2E@0.855"))
    #expect(records.contains("monochrome light destructiveButton #FCEDEC@0.96 → #FCEDEC@0.985"))
    #expect(records.contains("everforest dark button #535550@0.82 → #4E504B@1.0"))
    #expect(records.contains("everforest dark stepBadge #535550@0.8 → #4E504B@1.0"))
    #expect(records.contains("everforest light stepBadge #E7E7DF@0.8 → #E8E8E0@1.0"))
    #expect(records.contains("tidal dark card #323836@0.82 → #323836@0.885"))
  }

  private func glassPalette(_ theme: FleckThemeSnapshot) -> AgentsConnectPalette {
    AgentsConnectPalette.resolve(
      theme: theme,
      chromeAppearance: .glass,
      glassOpacity: 1,
      reduceTransparency: false,
      increasedContrast: false
    )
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

  private func sameText(_ solid: AgentsConnectPalette, _ glass: AgentsConnectPalette) -> Bool {
    let solidText = [
      solid.primaryText, solid.secondaryText, solid.tertiaryText, solid.codeText,
      solid.linkText, solid.markText, solid.destructiveText,
      solid.primaryButtonText, solid.primaryButtonFill, solid.destructiveBorder,
    ].map(hex)
    let glassText = [
      glass.primaryText, glass.secondaryText, glass.tertiaryText, glass.codeText,
      glass.linkText, glass.markText, glass.destructiveText,
      glass.primaryButtonText, glass.primaryButtonFill, glass.destructiveBorder,
    ].map(hex)
    return solidText == glassText
  }

  private func allHex(_ palette: AgentsConnectPalette) -> [String] {
    [
      palette.cardBackground, palette.cardBorder, palette.rowSeparator,
      palette.primaryText, palette.secondaryText, palette.tertiaryText,
      palette.buttonFill, palette.buttonBorder, palette.primaryButtonFill,
      palette.primaryButtonText, palette.codeBackground, palette.codeBorder,
      palette.codeText, palette.inlineCopyFill, palette.inlineCopyBorder,
      palette.stepBadgeFill, palette.linkText, palette.destructiveFill,
      palette.destructiveBorder, palette.destructiveText, palette.popupFill,
      palette.popupBorder, palette.hoverFill, palette.panelSeparator, palette.markText,
    ].map(hex)
  }

  private func alpha(_ color: Color) -> CGFloat {
    NSColor(color).usingColorSpace(.sRGB)?.alphaComponent ?? 1
  }

  private func hex(_ color: Color) -> String {
    guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return "#000000" }
    return String(
      format: "#%02X%02X%02X",
      Int((converted.redComponent * 255).rounded()),
      Int((converted.greenComponent * 255).rounded()),
      Int((converted.blueComponent * 255).rounded())
    )
  }
}
