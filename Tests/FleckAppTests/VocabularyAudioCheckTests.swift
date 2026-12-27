#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
  import CoreML
  import FleckCore
  import Foundation
  import Testing
  @testable import FleckApp

  struct VocabularyAudioCheckTests {
    @Test func theAllowanceIsHalfASecondPerMinuteWithAHalfSecondFloor() {
      #expect(VocabularyAudioCheck.defaultBudget(sampleCount: 16_000) == .milliseconds(500))
      #expect(VocabularyAudioCheck.defaultBudget(sampleCount: 16_000 * 60) == .milliseconds(500))
      #expect(VocabularyAudioCheck.defaultBudget(sampleCount: 16_000 * 300) == .milliseconds(2_500))
    }

    @Test func variantsCoverTheSpokenCasings() {
      #expect(VocabularyAudioPick.variants(of: "NovaSync")
        == ["Nova Sync", "Nova sync", "NovaSync", "nova sync", "novasync"])
    }

    @Test func aWordIsSpelledWithTheFewestPieces() {
      let pieces = ["▁": 0, "▁F": 1, "le": 2, "ck": 3, "▁Fle": 4, "c": 5, "k": 6]
      #expect(VocabularyAudioCheck.tokenize("Fleck", pieces: pieces, longest: 4) == [4, 3])
      #expect(VocabularyAudioCheck.tokenize("Zed", pieces: pieces, longest: 4) == nil)
    }
  }
#endif
