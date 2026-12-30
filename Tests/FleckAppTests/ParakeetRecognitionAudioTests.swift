#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
  import FleckEnhancedCandidateDependencies
  import Testing

  @testable import FleckApp

  @Suite struct ParakeetRecognitionAudioTests {
    private static func samples(count: Int) -> [Float] {
      let values: [Float] = [-0.0, 0.25, -1, 1, .leastNonzeroMagnitude, -0.5, 0]
      return (0..<count).map { values[$0 % values.count] }
    }

    @Test(arguments: [0, 1, ASRConstants.maxModelSamples - 1, ASRConstants.maxModelSamples])
    func audioWithinOneModelWindowIsUnchanged(count: Int) async throws {
      let original = Self.samples(count: count)

      let prepared = try await ParakeetRecognitionAudio.prepare(original)

      #expect(prepared.map(\.bitPattern) == original.map(\.bitPattern))
    }

    @Test(arguments: [ASRConstants.maxModelSamples + 1, ASRConstants.maxModelSamples * 2])
    func longAudioKeepsItsPrefixAndGainsOneSecondOfPositiveZero(count: Int) async throws {
      let original = Self.samples(count: count)

      let prepared = try await ParakeetRecognitionAudio.prepare(original)

      try #require(prepared.count == count + ASRConstants.sampleRate)
      #expect(prepared.prefix(count).map(\.bitPattern) == original.map(\.bitPattern))
      #expect(prepared.suffix(ASRConstants.sampleRate).allSatisfy { $0.bitPattern == 0 })
    }
  }
#endif
