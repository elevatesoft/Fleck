import Testing

@testable import FleckApp

@Test
func indexedSearchPreservesExactRankingAndFolding() {
  let cases = [
    ("ＧＬＡＳＳ ÓＰＡＣＩＴＹ", "glass opacity"),
    ("Pérmission ＲＥＣＯＶＥＲＹ", "permission recovery"),
    ("ＢＵＩＬＤ", "build"),
    ("  hístory   ", "history"),
  ]
  for (variant, canonical) in cases {
    let results = SettingsSearchIndex.results(for: canonical)
    #expect(!results.isEmpty)
    #expect(SettingsSearchQuery(variant).results == results)
  }
}

@Test
func eachSettingsSearchQueryCarriesItsOwnRankedSnapshot() {
  let previous = SettingsSearchQuery("glass")
  let next = SettingsSearchQuery("glass opacity")
  #expect(previous.text == "glass")
  #expect(next.text == "glass opacity")
  #expect(previous.results.first?.target == .appearanceChromeAppearance)
  #expect(next.results.first?.target == .appearanceGlassOpacity)
  #expect(SettingsSearchQuery().results.isEmpty)
}
