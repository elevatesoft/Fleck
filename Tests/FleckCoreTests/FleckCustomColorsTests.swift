import FleckCore
import Foundation
import Testing

@Test func customColorsAreOptionalInExistingPreferences() throws {
  let legacy = Data(##"{"accentHex":"#123456"}"##.utf8)
  let preferences = try JSONDecoder().decode(AppPreferences.self, from: legacy)
  #expect(preferences.customColors == nil)
  #expect(preferences.accentHex == "#123456")
  let encoded = try JSONEncoder().encode(preferences)
  let fields = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
  #expect(fields["customColors"] == nil)
}

@Test func customColorsRoundTripSeparateAppearancesWithFiveUniqueRecents() throws {
  var colors = FleckCustomColors()
  colors.set("#123abc", for: .accent, in: .light)
  colors.set("#303030", for: .accent, in: .dark)
  for hex in ["#CAFE00", "#FAFAFA", "#000000", "#CCCCCC", "#cafe00"] {
    colors.set(hex, for: .editorOpaque, in: .light)
  }
  colors.set("#CAFG00", for: .accent, in: .dark)
  colors.set(nil, for: .editorOpaque, in: .light)
  #expect(colors.values(in: .light) == ["accent": "#123ABC"])
  #expect(colors.values(in: .dark) == ["accent": "#303030"])
  #expect(colors.recents == ["#CAFE00", "#CCCCCC", "#000000", "#FAFAFA", "#303030"])
  var preferences = AppPreferences()
  preferences.customColors = colors
  let encoded = try JSONEncoder().encode(preferences)
  #expect(try JSONDecoder().decode(AppPreferences.self, from: encoded).customColors == colors)
}
