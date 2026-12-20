import CoreGraphics
import FleckCore
import Foundation
import Testing

@testable import FleckApp

@Test @MainActor
func appearanceInputsIgnorePreferencesOwnedByOtherPanes() {
  let preferences = AppPreferences()
  var changed = preferences
  changed.automaticLists.toggle()
  changed.dictationHistoryEnabled.toggle()
  changed.showAgentUpdateBanners.toggle()

  #expect(
    SettingsAppearanceInputs(preferences: preferences, hasImage: false, backgroundIsBusy: false)
      == SettingsAppearanceInputs(preferences: changed, hasImage: false, backgroundIsBusy: false)
  )
}

@Test @MainActor
func appearanceInputsIncludeVisualAndEditableValues() {
  let preferences = AppPreferences()
  let initial = SettingsAppearanceInputs(preferences: preferences, hasImage: true, backgroundIsBusy: false)
  var changed = preferences
  changed.showScrollEdgeBlur.toggle()
  changed.reduceMotionInFleck.toggle()
  #expect(initial == SettingsAppearanceInputs(preferences: changed, hasImage: true, backgroundIsBusy: false))

  changed = preferences
  changed.scrollEdgeBlurAmount = preferences.scrollEdgeBlurAmount == 0 ? 1 : 0
  #expect(initial != SettingsAppearanceInputs(preferences: changed, hasImage: true, backgroundIsBusy: false))

  changed = preferences
  changed.notesBackgroundFade = 0.7
  #expect(initial != SettingsAppearanceInputs(preferences: changed, hasImage: true, backgroundIsBusy: false))
  #expect(initial != SettingsAppearanceInputs(preferences: preferences, hasImage: false, backgroundIsBusy: false))
  #expect(initial != SettingsAppearanceInputs(preferences: preferences, hasImage: true, backgroundIsBusy: true))
}

@Test @MainActor
func continuousAppearanceSliderAdjustmentsRetainOnePercentSteps() {
  let opacity = 0.55...1.0
  #expect(SettingsPercentSlider.adjustedValue(0.68, direction: 1, in: opacity) == 0.69)
  #expect(SettingsPercentSlider.adjustedValue(0.68, direction: -1, in: opacity) == 0.67)
  #expect(SettingsPercentSlider.adjustedValue(0.55, direction: -1, in: opacity) == 0.55)
  #expect(SettingsPercentSlider.adjustedValue(1, direction: 1, in: opacity) == 1)
  #expect(SettingsPercentSlider.adjustedValue(0.03, direction: -1, in: 0...1) == 0.02)
}

@Test @MainActor
func appearanceInputsDetectReplacedBackgroundImage() throws {
  func makeImage() throws -> CGImage {
    let context = try #require(CGContext(
      data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    return try #require(context.makeImage())
  }
  let preferences = AppPreferences()
  let first = try makeImage()
  let second = try makeImage()
  let initial = SettingsAppearanceInputs(
    preferences: preferences, hasImage: true, backgroundIsBusy: false, image: first)
  #expect(initial == SettingsAppearanceInputs(
    preferences: preferences, hasImage: true, backgroundIsBusy: false, image: first))
  #expect(initial != SettingsAppearanceInputs(
    preferences: preferences, hasImage: true, backgroundIsBusy: false, image: second))
}

@Test
func settingsRoutesEditingAndAppearanceThroughThePaneHost() throws {
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  let settings = try String(
    contentsOf: root.appendingPathComponent("Sources/FleckApp/SettingsView.swift"), encoding: .utf8)
  #expect(settings.contains("selectedSection == .editing || selectedSection == .appearance"))
  #expect(settings.contains("SettingsPaneHost(section: selectedSection)"))
  #expect(!settings.contains("prewarm"))
}
