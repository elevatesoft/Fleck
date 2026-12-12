#if os(macOS)
import AppKit
import FleckCore
import Testing
@testable import FleckApp

@Test(arguments: FleckColorTheme.allCases, FleckThemeAppearance.allCases)
@MainActor func UpdateSurfacesRemainReadableInEachTheme(
  family: FleckColorTheme, appearance: FleckThemeAppearance
) {
  for mode in [AppTheme.system, .light, .dark] {
    for increasedContrast in [false, true] {
      for reduceTransparency in [false, true] {
        let theme = FleckThemeSnapshot.resolve(
          colorTheme: family, mode: mode, systemAppearance: appearance,
          reduceTransparency: reduceTransparency, increasedContrast: increasedContrast
        )
        checkUpdateContrast(theme)
        let paint = NotesSolidPaint.resolve(family: family.rawValue, appearance: theme.appearance)
        if let paint {
          checkUpdateContrast(paint.apply(to: theme))
          checkUpdateContrast(paint.applyToSettings(theme))
        }
      }
    }
  }
}

@Test(arguments: FleckNotesSolidTheme.allCases, FleckThemeAppearance.allCases)
@MainActor func UpdateSurfacesRemainReadableInEveryNamedNotesTheme(
  family: FleckNotesSolidTheme, appearance: FleckThemeAppearance
) throws {
  let paint = try #require(NotesSolidPaint.resolve(family: family.rawValue, appearance: appearance))
  var theme = FleckThemeSnapshot.resolve(
    colorTheme: .monochrome, mode: .system, systemAppearance: appearance,
    reduceTransparency: false, increasedContrast: true
  )
  theme.notesSolidTheme = family
  checkUpdateContrast(paint.apply(to: theme))
  checkUpdateContrast(paint.applyToSettings(theme))
}

@Test(arguments: FleckThemeAppearance.allCases, [false, true])
@MainActor func capyUpdateAndChangelogKeepTheBrandBlueReadable(
  appearance: FleckThemeAppearance, increasedContrast: Bool
) throws {
  let base = FleckThemeSnapshot.resolve(
    colorTheme: .capy, mode: .system, systemAppearance: appearance,
    reduceTransparency: false, increasedContrast: increasedContrast
  )
  let paint = try #require(NotesSolidPaint.resolve(family: "capy", appearance: appearance))
  for theme in [base, paint.apply(to: base), paint.applyToSettings(base)] {
    let update = UpdateSurfacePalette(theme: theme, role: .sheet)
    #expect(update.accent == base.nsColor(.accent))
    #expect(update.accentText == base.nsColor(.accentText))
    let changelog = FleckChangelogPalette.resolve(theme)
    #expect(changelog.link == base.color(.link))
    #expect(FleckColorContrast.contrastRatio(NSColor(changelog.link), against: NSColor(changelog.window)) >= 4.5)
  }
}

@MainActor private func checkUpdateContrast(_ theme: FleckThemeSnapshot) {
  let palette = UpdateSurfacePalette(theme: theme)
  for text in [palette.title, palette.detail, palette.error] {
    #expect(FleckColorContrast.contrastRatio(text, against: palette.surface) >= 4.5)
  }
  #expect(FleckColorContrast.contrastRatio(palette.accentText, against: palette.accent) >= 4.5)
  let pressedFill = UpdateSurfaceButtonStyle.primaryFill(palette, pressed: true)
  #expect(FleckColorContrast.contrastRatio(palette.accentText, against: pressedFill) >= 4.5)
  for fill in [palette.accent, pressedFill] {
    let label = UpdateSurfaceButtonStyle.primaryForeground(palette, against: fill)
    #expect(FleckColorContrast.contrastRatio(label, against: fill) >= 4.5)
  }
  #expect(FleckColorContrast.contrastRatio(palette.focus, against: palette.surface) >= 3)
  if theme.increasedContrast {
    #expect(FleckColorContrast.contrastRatio(palette.border, against: palette.surface) >= 3)
  }
}

@Test @MainActor func UpdatePrimaryButtonPrefersReadableWhiteOverDarkInkOnBlue() throws {
  let theme = FleckThemeSnapshot(
    revision: 0, colorTheme: .capy, mode: .dark, appearance: .dark,
    palette: FleckThemePalette.resolve(family: .capy, appearance: .dark).replacing([.accentText: "#000000"]),
    reduceTransparency: false, increasedContrast: false
  )
  let palette = UpdateSurfacePalette(theme: theme, role: .sheet)
  let label = UpdateSurfaceButtonStyle.primaryForeground(palette, against: palette.accent)
  #expect(FleckColorHex.hex(from: label) == "#FFFFFF")
}
#endif
