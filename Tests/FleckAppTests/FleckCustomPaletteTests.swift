#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI
  import Testing

  @testable import FleckApp

  @MainActor
  @Test func customAccentDrivesControlsForEveryThemeInBothAppearances() throws {
    for appearance in FleckThemeAppearance.allCases {
      var colors = FleckCustomColors()
      colors.set("#A246BD", for: .accent, in: appearance)
      let themes = FleckColorTheme.allCases.map { base($0, appearance) }
      let solid = try FleckNotesSolidTheme.allCases.map { family in
        var theme = base(.monochrome, appearance)
        theme.notesSolidTheme = family
        return try #require(NotesSolidPaint.resolve(family: family.rawValue, appearance: appearance)).apply(to: theme)
      }
      for theme in themes + solid {
        for settings in [false, true] {
          #expect(FleckCustomPalette.applying(nil, to: theme, settings: settings) == theme)
          let resolved = FleckCustomPalette.applying(colors, to: theme, settings: settings)
          #expect(resolved.palette[.accent] == "#A246BD")
          #expect(resolved.palette[.link] == "#A246BD")
          #expect(resolved.palette[.focusRing] == "#A246BD")
          #expect(resolved.noteLinkInkHex == "#A246BD")
          #expect(resolved.customColorRoles.isSuperset(of: [.selectionFill, .selectionText]))
          #expect(resolved.palette[.editorOpaque] == theme.palette[.editorOpaque])
          if SettingsPaperStyle.isMonochrome(theme) {
            #expect(SettingsPaperStyle.switchTint(resolved) == SettingsPaperStyle.switchTint(theme))
          }
        }
      }
    }
  }

  @MainActor
  @Test func explicitRolesWinAndNoteCanvasDoesNotRecolorSettings() {
    let light = base(.monochrome, .light)
    let dark = base(.monochrome, .dark, increasedContrast: true)
    var colors = FleckCustomColors()
    colors.set("#A246BD", for: .accent, in: .dark)
    colors.set("#307020", for: .link, in: .dark)
    colors.set("#123456", for: .focusRing, in: .dark)
    colors.set("#E0E0E0", for: .editorOpaque, in: .dark)
    colors.set("#101010", for: .textPrimary, in: .dark)
    colors.set("#B1D1B1", for: .selectionFill, in: .dark)
    colors.set("#151515", for: .selectionText, in: .dark)
    let notes = FleckCustomPalette.applying(colors, to: dark)
    let settings = FleckCustomPalette.applying(colors, to: dark, settings: true)
    #expect(FleckCustomPalette.applying(colors, to: light) == light)
    #expect(notes.palette[.editorOpaque] == "#E0E0E0")
    #expect(notes.palette[.textPrimary] == "#101010")
    #expect(notes.palette[.selectionFill] == "#B1D1B1")
    #expect(notes.palette[.selectionText] == "#151515")
    #expect(notes.noteLinkInkHex == "#307020")
    #expect(settings.palette[.link] == "#307020")
    #expect(settings.palette[.focusRing] == "#123456")
    #expect(settings.palette[.editorOpaque] == dark.palette[.editorOpaque])
    #expect(settings.palette[.textPrimary] == dark.palette[.textPrimary])
    #expect(SettingsPaperStyle.switchTint(settings) == SettingsPaperStyle.switchTint(dark))
    colors.set(nil, for: .link, in: .dark)
    #expect(FleckCustomPalette.applying(colors, to: dark).noteLinkInkHex == "#A246BD")
    colors.set(nil, for: .accent, in: .dark)
    #expect(FleckCustomPalette.applying(colors, to: dark).noteLinkInkHex == dark.palette[.accent])
  }

  @MainActor
  @Test func noteControlsKeepReadableInkOnCustomizedChrome() throws {
    for appearance in FleckThemeAppearance.allCases {
      let theme = base(.monochrome, appearance)
      var colors = FleckCustomColors()
      colors.set(appearance == .dark ? "#E0E0E0" : "#181818", for: .editorOpaque, in: appearance)
      colors.set(appearance == .dark ? "#101010" : "#EEEEEE", for: .textPrimary, in: appearance)
      let resolved = FleckCustomPalette.applying(colors, to: theme)
      let chrome = NotesSolidChrome(theme: resolved, appearance: .solid)
      let toolbar = try #require(chrome.customIconInk(on: .toolbar))
      #expect(FleckColorContrast.contrastRatio(toolbar, against: NSColor(chrome.toolbarSurface)) >= 4.49)
      let popup = chrome.readablePopoverTheme(resolved)
      for role in [FleckThemeColor.textPrimary, .textSecondary, .caption] {
        #expect(FleckColorContrast.contrastRatio(popup.nsColor(role), against: NSColor(chrome.popoverSurface)) >= 4.45)
      }
      let unchanged = NotesSolidChrome(theme: theme, appearance: .solid)
      #expect(unchanged.customIconInk(on: .toolbar) == nil)
      #expect(unchanged.readablePopoverTheme(theme) == theme)
      #expect(!chrome.customColorsMatch(unchanged))
    }
  }

  @MainActor
  @Test func lightSidebarDoesNotChangeDarkWindowIconInk() throws {
    let dark = base(.monochrome, .dark)
    var colors = FleckCustomColors()
    colors.set("#EEEEEE", for: .sidebar, in: .dark)
    let theme = FleckCustomPalette.applying(colors, to: dark)
    let chrome = NotesSolidChrome(theme: theme, appearance: .solid)
    #expect(chrome.customIconInk(on: .canvas) == nil)
    let header = NotesPaperIcon.ink(theme: theme, appearance: .solid, surface: .canvas)
    #expect(FleckColorContrast.contrastRatio(NSColor(header), against: theme.nsColor(.editorOpaque)) >= 4.5)
    let toolbar = NotesPaperIcon.ink(theme: theme, appearance: .solid, surface: .toolbar)
    #expect(FleckColorContrast.contrastRatio(NSColor(toolbar), against: NSColor(chrome.toolbarSurface)) >= 4.49)
  }

  @MainActor
  @Test func lightFontFieldAndActiveButtonUseTheirOwnReadableInks() throws {
    let dark = base(.monochrome, .dark)
    let inherited = NotesSolidChrome(theme: dark, appearance: .solid)
    #expect(inherited.toolbarFieldInk == dark.color(.textPrimary))
    #expect(inherited.customSelectedIconInk == nil)
    var colors = FleckCustomColors()
    colors.set("#EEEEEE", for: .raised, in: .dark)
    colors.set("#FFFF00", for: .selectionFill, in: .dark)
    let theme = FleckCustomPalette.applying(colors, to: dark)
    let chrome = NotesSolidChrome(theme: theme, appearance: .solid)
    let selectionInk = try #require(chrome.customSelectedIconInk)
    #expect(FleckColorContrast.contrastRatio(NSColor(chrome.toolbarFieldInk), against: NSColor(chrome.toolbarField)) >= 4.49)
    #expect(FleckColorContrast.contrastRatio(NSColor(selectionInk), against: theme.nsColor(.selectionFill)) >= 4.49)
  }

  @MainActor
  @Test func brightSearchSelectionKeepsNormalAndSelectedRowsLegible() {
    let dark = base(.monochrome, .dark)
    var colors = FleckCustomColors()
    colors.set("#FFFF00", for: .selectionFill, in: .dark)
    let palette = NotesPanelPalette.resolve(FleckCustomPalette.applying(colors, to: dark))
    func contrast(_ ink: Color, _ surface: Color) -> Double {
      FleckColorContrast.contrastRatio(NSColor(ink), against: NSColor(surface))
    }
    #expect(contrast(palette.primary, palette.surface) >= 4.5)
    #expect(contrast(palette.secondary, palette.surface) >= 4.5)
    #expect(contrast(palette.selectedPrimary, palette.selection) >= 4.5)
    #expect(contrast(palette.selectedSecondary, palette.selection) >= 4.5)
    for (ink, fill) in [(palette.added, palette.addedFill), (palette.removed, palette.removedFill)] {
      let row = FleckColorContrast.composite(NSColor(fill), over: NSColor(palette.surface))
      #expect(FleckColorContrast.contrastRatio(NSColor(ink), against: row) >= 4.59)
    }
  }

  @MainActor
  @Test func photoVeilDoesNotSacrificeTheImageForAnAccent() throws {
    let dark = base(.monochrome, .dark)
    var colors = FleckCustomColors()
    colors.set(dark.palette[.textPrimary], for: .link, in: .dark)
    let original = try #require(NotesBackgroundPhoto.CustomContrast(FleckCustomPalette.applying(colors, to: dark)))
    colors.set(nil, for: .link, in: .dark)
    colors.set("#888888", for: .accent, in: .dark)
    let accented = try #require(NotesBackgroundPhoto.CustomContrast(FleckCustomPalette.applying(colors, to: dark)))
    let before = original.veil(low: 0.15, high: 0.42, opacity: 0.7)
    let after = accented.veil(low: 0.15, high: 0.42, opacity: 0.7)
    #expect(after.dark == before.dark)
    #expect(after.amount <= before.amount + 0.121)
    #expect(after.amount < NotesBackgroundPhoto.maximumVeil)
  }

  @MainActor
  @Test func photoVeilUsesCustomInkAndLeavesAnUncustomizedPhotoAlone() throws {
    let light = base(.monochrome, .light)
    #expect(NotesBackgroundPhoto.CustomContrast(light) == nil)
    var colors = FleckCustomColors()
    colors.set("#FFFFFF", for: .textPrimary, in: .light)
    colors.set("#FFFFFF", for: .link, in: .light)
    colors.set("#000000", for: .editorOpaque, in: .light)
    let whiteInk = try #require(NotesBackgroundPhoto.CustomContrast(FleckCustomPalette.applying(colors, to: light)))
    let bright = whiteInk.veil(low: 0.3, high: 0.9, opacity: 0.8)
    #expect(bright.dark)
    #expect(bright.amount > whiteInk.veil(low: 0.03, high: 0.08, opacity: 0.8).amount)
    colors.set("#FFFFFF", for: .editorOpaque, in: .light)
    colors.set("#000000", for: .textPrimary, in: .light)
    colors.set("#000000", for: .link, in: .light)
    let blackInk = try #require(NotesBackgroundPhoto.CustomContrast(FleckCustomPalette.applying(colors, to: light)))
    #expect(!blackInk.veil(low: 0.02, high: 0.8, opacity: 1).dark)
  }

  private func base(
    _ family: FleckColorTheme, _ appearance: FleckThemeAppearance, increasedContrast: Bool = false
  ) -> FleckThemeSnapshot {
    FleckThemeSnapshot.resolve(
      colorTheme: family, mode: .system, systemAppearance: appearance,
      reduceTransparency: false, increasedContrast: increasedContrast
    )
  }
#endif
