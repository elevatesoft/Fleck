#if os(macOS)
  import Foundation
  import SwiftUI
  import Testing

  @testable import FleckApp

  @Test @MainActor
  func interfaceFontCatalogCachesUnchangedSelectionsAndDoesNotEnumerateForSystem() {
    var enumerations = 0
    var resolutions = 0
    let catalog = FleckUIFontCatalog(
      installedFamilies: {
        enumerations += 1
        return ["Fixture UI", "Fixture Unresolvable UI"]
      },
      fontNameForFamily: { family in
        resolutions += 1
        return family == "Fixture UI" ? "FixtureUI-Regular" : nil
      }
    )
    for _ in 0..<20 {
      #expect(catalog.typography(for: nil) == .system)
    }
    #expect(enumerations == 0)
    for _ in 0..<20 {
      #expect(catalog.typography(for: "Fixture UI").fontName == "FixtureUI-Regular")
    }
    #expect(enumerations == 1)
    #expect(resolutions == 1)
    for _ in 0..<20 {
      #expect(catalog.typography(for: "Fixture Missing UI") == .system)
    }
    #expect(enumerations == 2)
    #expect(resolutions == 1)
    #expect(catalog.typography(for: "Fixture Unresolvable UI") == .system)
    #expect(enumerations == 3)
    #expect(resolutions == 2)
    #expect(catalog.typography(for: nil) == .system)
    #expect(enumerations == 3)
    #expect(catalog.typography(for: "Fixture UI").fontName == "FixtureUI-Regular")
    #expect(enumerations == 4)
    #expect(resolutions == 3)
  }

  @Test @MainActor
  func interfaceFontCatalogRefreshesAPreviouslyMissingFamilyOnFontSetChange() {
    var installed: [String] = []
    let catalog = FleckUIFontCatalog(installedFamilies: { installed }, fontNameForFamily: { _ in "AvenirNext-Regular" })
    #expect(catalog.typography(for: "Avenir Next") == .system)
    installed.append("Avenir Next")
    catalog.invalidate()
    #expect(catalog.typography(for: "Avenir Next").fontName == "AvenirNext-Regular")
  }

  @Test func interfaceFontMetricsFollowTheIndependentBaseSizeAndFallBack() {
    let defaultFont = FleckUIFont.system
    let larger = FleckUIFont(fontName: "Fixture-Missing", basePointSize: 19)
    #expect(larger.pointSize(13) == 19)
    #expect(larger.lineHeight("Search settings", size: 13) > defaultFont.lineHeight("Search settings", size: 13))
  }

  @Test(arguments: [Font.TextStyle.body, .headline, .title2, .callout, .caption, .caption2, .footnote])
  func interfaceFontSystemFallbackPreservesSemanticStyles(_ style: Font.TextStyle) {
    #expect(FleckUIFont.system.font(style) == Font.system(style))
    #expect(FleckUIFont.system.font(style, weight: .semibold) == Font.system(style).weight(.semibold))
    #expect(FleckUIFont.system.font(size: 16) == Font.system(size: 16, weight: .regular))
  }

  @Test func interfaceFontCustomStylesRemainRelativeAndScaledSizeValuesAreNotRescaled() {
    let typography = FleckUIFont(fontName: "FixtureUI-Regular")
    #expect(typography.font(.body) == Font.custom("FixtureUI-Regular", size: 13, relativeTo: .body).weight(.regular))
    #expect(typography.font(.caption) == Font.custom("FixtureUI-Regular", size: 11, relativeTo: .caption).weight(.regular))
    #expect(typography.font(.headline) == Font.custom("FixtureUI-Regular", size: 13, relativeTo: .headline).weight(.semibold))
    #expect(typography.font(size: 16, weight: .medium) == Font.custom("FixtureUI-Regular", fixedSize: 16).weight(.medium))
    var environment = EnvironmentValues()
    #expect(environment.fleckUIFont == .system)
    environment.fleckUIFont = typography
    #expect(environment.fleckUIFont == typography)
  }

  @Test(arguments: [Font.Weight.regular, .medium, .semibold, .bold])
  func interfaceFontFixedTextPreservesWeightsAndSystemDesign(_ weight: Font.Weight) {
    #expect(
      FleckUIFont.system.font(size: 10, weight: weight, design: .rounded)
        == Font.system(size: 10, weight: weight, design: .rounded)
    )
    #expect(
      FleckUIFont(fontName: "FixtureUI-Regular").font(size: 10, weight: weight, design: .rounded)
        == Font.custom("FixtureUI-Regular", fixedSize: 10).weight(weight)
    )
    #expect(
      FleckUIFont.system.font(.caption).monospacedDigit()
        == Font.system(.caption).monospacedDigit()
    )
  }

  @Test func interfaceFontExplicitTextStylesKeepTheSelectedFamilyAndPreserveStyleExceptions() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let settings = try String(contentsOf: root.appendingPathComponent("Sources/FleckApp/SettingsView.swift"), encoding: .utf8)
    let notes = try String(contentsOf: root.appendingPathComponent("Sources/FleckApp/NotesPanel.swift"), encoding: .utf8)
    let vocabulary = try String(contentsOf: root.appendingPathComponent("Sources/FleckApp/VocabularySettingsPage.swift"), encoding: .utf8)

    let modifierLines = (settings + "\n" + vocabulary).split(separator: "\n").map {
      String($0).trimmingCharacters(in: .whitespaces)
    }
    for style in ["body", "caption", "caption2", "callout", "headline", "footnote", "title2"] {
      #expect(!modifierLines.contains { $0.hasPrefix(".font(.\(style)") })
    }
    #expect(settings.contains(".fleckUIFont(.callout, weight: .medium)"))
    #expect(vocabulary.contains(".font(uiFont.font(size: SettingsPaperStyle.scaled(12.5, for: dynamicTypeSize), weight: .medium))"))
    #expect(vocabulary.contains("uiFont.font(size: SettingsPaperStyle.scaled(size, for: dynamicTypeSize), weight: weight)"))
    #expect(vocabulary.contains(".fleckUIFont(.title2, weight: .semibold)"))
    #expect(settings.contains(".font(uiFont.font(size: SettingsPaperStyle.scaled(13, for: typeSize),"))
    #expect(settings.contains("weight: isSelected ? .semibold : .regular))"))
    #expect(settings.contains(".font(uiFont.font(size: captionSize, weight: isSelected ? .semibold : .regular))"))
    #expect(vocabulary.contains("Text(detail).fleckUIFont(.caption)"))

    let notesWithoutIndentation = notes.split(separator: "\n").map {
      $0.trimmingCharacters(in: .whitespaces)
    }.joined(separator: "\n")
    #expect(notesWithoutIndentation.contains("Text(\"Could not save: \\(error)\")\n.fleckUIFont(.caption)"))
    #expect(notesWithoutIndentation.contains("Text(error)\n.fleckUIFont(.caption)"))
    #expect(notes.contains("Text(\"Fleck needs your help\")\n          .fleckUIFont(.headline)"))
    let composerStart = try #require(notes.range(of: "private var folderComposer: some View"))
    let composerEnd = try #require(notes.range(
      of: "private struct NativeFolderNameField: NSViewRepresentable",
      range: composerStart.upperBound..<notes.endIndex
    ))
    let composer = notes[composerStart.lowerBound..<composerEnd.lowerBound]
    for (action, symbol, label) in [
      ("commitFolderEditing", "checkmark", "Create folder"),
      ("cancelFolderEditing", "xmark", "Cancel new folder"),
    ] {
      let buttonStart = try #require(composer.range(
        of: "Button {\n              \(action)(source: currentInteractionSource)"
      ))
      let buttonEnd = composer.range(
        of: "\n            Button {", range: buttonStart.upperBound..<composer.endIndex
      )?.lowerBound ?? composer.endIndex
      let button = composer[buttonStart.lowerBound..<buttonEnd]
      #expect(button.contains("Image(systemName: \"\(symbol)\")\n                .frame(width: 24, height: 24)"))
      #expect(button.contains(".accessibilityLabel(\"\(label)\")"))
    }
    let editorStart = try #require(notes.range(of: "private func folderEditor("))
    let editorEnd = try #require(notes.range(
      of: "private func rowLabel(", range: editorStart.upperBound..<notes.endIndex
    ))
    let editor = notes[editorStart.lowerBound..<editorEnd.lowerBound]
    #expect(editor.contains("NativeFolderNameField("))
    #expect(editor.contains("onSubmit: { commitFolderEditing() }"))
    #expect(editor.contains("onCancel: { cancelFolderEditing() }"))
    #expect(notes.contains("Text(presentation.statusCopy)\n            .fleckUIFont(.caption)"))
    #expect(notes.contains("Text(\"Smart Capture\")\n                    .fleckUIFont(.headline)"))
    #expect(notes.contains(".font(uiFont.font(.caption).monospacedDigit())"))
    #expect(notes.contains(".font(.caption2.monospaced())"))
    #expect(notesWithoutIndentation.contains("if note.isPinned {\nImage(systemName: \"pin.fill\")\n.font(.caption2)"))
    #expect(notes.contains("Image(systemName: \"externaldrive.badge.exclamationmark\")\n          .font(.system(size: 28))"))
    #expect(
      vocabulary.filter { !$0.isWhitespace }
        .contains("Image(systemName:\"xmark\").font(.system(size:10,weight:.semibold))")
    )
  }

  @Test func interfaceFontUsesExistingSceneAndPickerSeamsWithoutEditorMutation() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let theme = try String(contentsOf: root.appendingPathComponent("Sources/FleckApp/FleckThemeSnapshot.swift"), encoding: .utf8)
    let settings = try String(contentsOf: root.appendingPathComponent("Sources/FleckApp/SettingsView.swift"), encoding: .utf8)
    let typography = try String(contentsOf: root.appendingPathComponent("Sources/FleckApp/FleckUIFont.swift"), encoding: .utf8)
    let appearance = try String(contentsOf: root.appendingPathComponent("Sources/FleckApp/SettingsAppearancePane.swift"), encoding: .utf8)
    let rowStart = try #require(appearance.range(of: "    private var appearanceFont: some View"))
    let suffix = appearance[rowStart.lowerBound...]
    let rowEnd = try #require(suffix.range(of: "    private var appearanceWindow: some View"))
    let row = suffix[..<rowEnd.lowerBound]
    #expect(theme.contains(".fleckUIFontFamily(appState.preferences.uiFontFamily, size: appState.preferences.uiFontSize)"))
    #expect(row.contains("FontFamilyPicker("))
    #expect(row.contains("appState.updatePreferences { $0.uiFontFamily = family }"))
    #expect(row.contains("currentFamily: appState.preferences.uiFontFamily ?? \".AppleSystemUIFont\""))
    #expect(row.contains("SettingsNumericValue(label: \"Interface font size\", value: preferenceBinding(\\.uiFontSize)"))
    #expect(!row.contains("$0.fontFamily"))
    #expect(!row.contains("commands."))
    #expect(appearance.contains("(unavailable — using System)"))
    #expect(settings.contains("@ScaledMetric(relativeTo: .body) private var generalTitleSize"))
    #expect(settings.contains("uiFont.font(size: generalTitleSize"))
    #expect(typography.contains(".transformEnvironment(\\.font)"))
    #expect(typography.contains("guard typography != .system else { return }"))
    #expect(typography.contains("relativeTo: style"))
  }
#endif
