#if os(macOS)
import AppKit
import FleckCore
import SwiftUI
import Testing
@testable import FleckApp

@Test(arguments: FleckColorTheme.allCases, FleckThemeAppearance.allCases)
@MainActor func FilledButtonLabelsKeepContrast(family: FleckColorTheme, appearance: FleckThemeAppearance) {
  for increasedContrast in [false, true] {
    let theme = FleckThemeSnapshot.resolve(
      colorTheme: family, mode: .system, systemAppearance: appearance,
      reduceTransparency: false, increasedContrast: increasedContrast
    )
    let paint = NotesSolidPaint.resolve(family: family.rawValue, appearance: appearance)
    checkNotesPrimaryContrast(paint?.apply(to: theme) ?? theme)
    checkRevokeContrast(SettingsPaperStyle.snapshot(theme, preferences: AppPreferences()))
  }
}

@Test(arguments: FleckNotesSolidTheme.allCases, FleckThemeAppearance.allCases)
@MainActor func FilledNotesButtonsKeepContrastInNamedThemes(
  family: FleckNotesSolidTheme, appearance: FleckThemeAppearance
) throws {
  let paint = try #require(NotesSolidPaint.resolve(family: family.rawValue, appearance: appearance))
  for increasedContrast in [false, true] {
    var theme = FleckThemeSnapshot.resolve(
      colorTheme: .monochrome, mode: .system, systemAppearance: appearance,
      reduceTransparency: false, increasedContrast: increasedContrast
    )
    theme.notesSolidTheme = family
    checkNotesPrimaryContrast(paint.apply(to: theme))
    var preferences = AppPreferences()
    preferences.notesSolidTheme = family
    checkRevokeContrast(SettingsPaperStyle.snapshot(theme, preferences: preferences))
  }
}

@MainActor private func checkRevokeContrast(_ theme: FleckThemeSnapshot) {
  for glassWindow in [false, true] {
    let palette = AgentsConnectPalette.resolve(
      theme: theme, glassWindow: glassWindow, increasedContrast: theme.increasedContrast
    )
    for pressed in [false, true] {
      let colors = AgentSettingsPaperButton.colors(
        palette, primary: false, destructive: true, pressed: pressed, hovered: false
      )
      #expect(FleckColorContrast.contrastRatio(NSColor(colors.ink), against: NSColor(colors.fill)) >= 4.5)
      if pressed {
        #expect(colors.fill == palette.primaryButtonFill)
        #expect(colors.ink == palette.primaryButtonText)
      }
    }
  }
}

@MainActor private func checkNotesPrimaryContrast(_ theme: FleckThemeSnapshot) {
  let fill = theme.nsColor(.accent)
  for (pressed, hovered) in [(false, false), (false, true), (true, false), (true, true)] {
    let colors = NotesSolidActionStyle.prominentColors(
      ink: theme.nsColor(.accentText), fill: fill, pressed: pressed, hovered: hovered,
      increasedContrast: theme.increasedContrast
    )
    #expect(FleckColorContrast.contrastRatio(colors.ink, against: colors.fill) >= 4.5)
    if !pressed && !hovered {
      #expect(colors.fill == fill)
    }
  }
}
#endif
