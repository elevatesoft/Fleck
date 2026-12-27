import AppKit
import FleckCore
import SwiftUI
import Testing

@testable import FleckApp

@MainActor
private struct ThemeCombination {
  static let all: [ThemeCombination] = [FleckThemeAppearance.dark, .light].flatMap { appearance in
    [false, true].flatMap { increased in
      FleckColorTheme.allCases.map {
        ThemeCombination(colorTheme: $0, notesTheme: nil, appearance: appearance, increased: increased)
      } + FleckNotesSolidTheme.allCases.map {
        ThemeCombination(
          colorTheme: .monochrome, notesTheme: $0, appearance: appearance, increased: increased
        )
      }
    }
  }

  let colorTheme: FleckColorTheme
  let notesTheme: FleckNotesSolidTheme?
  let appearance: FleckThemeAppearance
  let increased: Bool

  var name: String {
    "\(notesTheme?.rawValue ?? colorTheme.rawValue)-\(appearance == .dark ? "dark" : "light")"
      + (increased ? "-increased" : "")
  }

  private var base: FleckThemeSnapshot {
    FleckThemeSnapshot.resolve(
      colorTheme: colorTheme, mode: appearance == .dark ? .dark : .light,
      systemAppearance: appearance, reduceTransparency: false, increasedContrast: increased
    )
  }

  var notesSnapshot: FleckThemeSnapshot {
    var theme = base
    theme.notesSolidTheme = notesTheme
    let paint = NotesSolidPaint.resolve(
      family: notesTheme?.rawValue ?? colorTheme.rawValue, appearance: appearance
    )
    return paint?.apply(to: theme) ?? theme
  }

  var settingsSnapshot: FleckThemeSnapshot {
    var preferences = AppPreferences()
    preferences.colorTheme = colorTheme
    preferences.notesSolidTheme = notesTheme
    return SettingsPaperStyle.snapshot(base, preferences: preferences)
  }
}

private func layer(_ color: Color, over background: NSColor) -> NSColor {
  FleckColorContrast.composite(NSColor(color), over: background)
}

private func ratio(_ color: Color, on background: NSColor) -> Double {
  FleckColorContrast.contrastRatio(layer(color, over: background), against: background)
}

private func components(_ color: NSColor) -> (hue: Double, chroma: Double) {
  let value = color.usingColorSpace(.sRGB)!
  let channels = [value.redComponent, value.greenComponent, value.blueComponent]
  return (Double(value.hueComponent) * 360, Double(channels.max()! - channels.min()!))
}

private func hueDistance(_ first: Double, _ second: Double) -> Double {
  let distance = abs(first - second)
  return min(distance, 360 - distance)
}

private func painted(_ theme: FleckThemeSnapshot) -> FleckThemeSnapshot {
  NotesSolidPaint.resolve(
    family: theme.notesSolidTheme?.rawValue ?? theme.colorTheme.rawValue,
    appearance: theme.appearance
  )?.apply(to: theme) ?? theme
}

@MainActor
private func expectThemeHues(
  _ palette: NotesPanelPalette, theme: FleckThemeSnapshot, name: String
) {
  let usesDesignColors = NotesPanelPalette.usesDesignColors(theme)
  let theme = painted(theme)
  let selectionFill = components(
    FleckColorContrast.composite(theme.nsColor(.selectionFill), over: theme.nsColor(.window))
  )
  if selectionFill.chroma >= 8.0 / 255, !usesDesignColors {
    let page = components(NSColor(palette.pageSelection))
    #expect(
      hueDistance(page.hue, selectionFill.hue) <= 10 && page.chroma >= selectionFill.chroma * 0.5,
      "\(name) page selection \(page) from \(selectionFill)"
    )
  }
  let removed = components(NSColor(palette.removed))
  #expect(
    removed.chroma >= 0.2 && hueDistance(removed.hue, 0) <= 20
      && hueDistance(removed.hue, components(theme.nsColor(.error)).hue) <= 12,
    "\(name) removed is not red \(removed)"
  )
  let added = components(NSColor(palette.added))
  #expect(
    added.chroma >= 0.2 && (90...180).contains(added.hue)
      && hueDistance(added.hue, components(theme.nsColor(.success)).hue) <= 12,
    "\(name) added is not green \(added)"
  )
}

@Test @MainActor
func notesPanelPaletteKeepsTextAndEdgesReadableInEveryTheme() {
  #expect(ThemeCombination.all.count == 48)
  for combination in ThemeCombination.all {
    let palette = NotesPanelPalette.resolve(combination.notesSnapshot)
    let name = combination.name
    let surface = NSColor(palette.surface)
    let selection = layer(palette.selection, over: surface)
    let keyCap = layer(palette.keyFill, over: surface)
    var text: [(String, Color, NSColor)] = [
      ("primary", palette.primary, surface), ("row title", palette.rowTitle, surface),
      ("secondary", palette.secondary, surface), ("caption", palette.caption, surface),
      ("warning", palette.warning, surface), ("removed", palette.removed, surface),
      ("added", palette.added, surface), ("selected title", palette.selectedPrimary, selection),
      ("selected secondary", palette.selectedSecondary, selection),
      ("selected caption", palette.selectedCaption, selection),
      ("selected warning", palette.selectedWarning, selection),
      ("key cap", palette.secondary, keyCap),
      ("button", palette.primary, layer(palette.buttonFill, over: surface)),
      ("selected button", palette.primary, layer(palette.buttonFill, over: selection)),
    ]
    for (row, background) in [("panel", surface), ("open row", selection)] {
      text.append(("\(row) removed diff", palette.removed, layer(palette.removedFill, over: background)))
      text.append(("\(row) added diff", palette.added, layer(palette.addedFill, over: background)))
    }
    for (role, ink, background) in text {
      let value = ratio(ink, on: background)
      #expect(value >= 4.49, "\(name) \(role) \(value)")
    }
    let title = ratio(palette.primary, on: surface)
    let secondary = ratio(palette.secondary, on: surface)
    let caption = ratio(palette.caption, on: surface)
    #expect(title > secondary && secondary > caption, "\(name) \(title) \(secondary) \(caption)")
    let selectionStep = FleckColorContrast.contrastRatio(selection, against: surface)
    #expect(selectionStep >= 1.15 && selectionStep <= 1.6, "\(name) selection \(selectionStep)")
    let window = combination.notesSnapshot.nsColor(.window)
    let scrimmed = layer(palette.scrim, over: window)
    let edge = max(
      FleckColorContrast.contrastRatio(surface, against: scrimmed),
      FleckColorContrast.contrastRatio(layer(palette.outline, over: surface), against: scrimmed)
    )
    #expect(edge >= 1.3, "\(name) panel edge \(edge)")
    expectThemeHues(palette, theme: combination.notesSnapshot, name: name)
  }
}

@Test @MainActor
func vocabularyPaletteKeepsTextInputsAndButtonsReadableInEveryTheme() {
  for combination in ThemeCombination.all {
    let theme = combination.settingsSnapshot
    let palette = VocabularyPalette.resolve(theme)
    let ink = palette.shared
    let name = combination.name
    let page = theme.nsColor(.window)
    let selection = layer(palette.selection, over: page)
    let editor = layer(palette.editorSurface, over: page)
    let field = layer(palette.fieldSurface, over: editor)
    let accent = layer(palette.accent, over: editor)
    let text: [(String, Color, NSColor)] = [
      ("title", ink.primary, page), ("description", ink.secondary, page),
      ("column heading", ink.caption, page), ("error", ink.removed, page),
      ("selected word", ink.selectedPrimary, selection), ("selected row", ink.secondary, selection),
      ("selected replaces", ink.selectedSecondary, selection),
      ("selected count", ink.selectedCaption, selection),
      ("row button", ink.primary, layer(ink.buttonFill, over: selection)),
      ("editor label", ink.secondary, editor), ("editor help", ink.caption, editor),
      ("delete", ink.removed, editor), ("field text", ink.primary, field),
      ("accent button", palette.accentInk, accent),
    ]
    for (role, color, background) in text {
      let value = ratio(color, on: background)
      #expect(value >= 4.49, "\(name) \(role) \(value)")
    }
    for (role, background) in [("field", field), ("editor", editor)] {
      let focus = ratio(palette.fieldFocus, on: background)
      #expect(focus >= 2.99, "\(name) focus ring on \(role) \(focus)")
    }
    let outline = ratio(palette.fieldOutline, on: editor)
    #expect(outline >= (combination.increased ? 2.99 : 1.4), "\(name) input outline \(outline)")
    let search = ratio(ink.outline, on: page)
    #expect(search >= (combination.increased ? 2.99 : 1.3), "\(name) search outline \(search)")
    let editorStep = FleckColorContrast.contrastRatio(editor, against: page)
    #expect(editorStep >= 1.12, "\(name) editor \(editorStep)")
    let selectionStep = FleckColorContrast.contrastRatio(selection, against: page)
    #expect(selectionStep >= 1.25 && selectionStep <= 1.7, "\(name) page selection \(selectionStep)")
    expectThemeHues(ink, theme: theme, name: name)
  }
}
