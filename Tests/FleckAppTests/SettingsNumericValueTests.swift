#if os(macOS)
  import Foundation
  import Testing
  @testable import FleckApp

  @Test @MainActor
  func settingsNumericValuesRejectIncompleteAndOutOfRangeInput() {
    let locale = Locale(identifier: "en_US")
    for invalid in ["", ".", "10 pts", "380junk", "380 5", "380.2.1", "nan", "379.99", "1001"] {
      #expect(SettingsNumericValue.parse(invalid, range: 380...1000, percent: false, locale: locale) == nil)
    }
    #expect(SettingsNumericValue.parse(" 380 ", range: 380...1000, percent: false, locale: locale) == 380)
    #expect(SettingsNumericValue.parse("1000", range: 380...1000, percent: false, locale: locale) == 1000)
  }

  @Test @MainActor
  func settingsNumericValuesConvertPercentInTheCurrentLocale() {
    let locale = Locale(identifier: "de_DE")
    #expect(SettingsNumericValue.parse("62,5", range: 0.55...1, percent: true, locale: locale) == 0.625)
    #expect(SettingsNumericValue.parse("54,99", range: 0.55...1, percent: true, locale: locale) == nil)
    #expect(SettingsNumericValue.parse("100", range: 0.55...1, percent: true, locale: locale) == 1)
  }
#endif
