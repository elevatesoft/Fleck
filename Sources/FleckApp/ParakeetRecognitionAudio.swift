#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
  import FleckEnhancedCandidateDependencies

  enum ParakeetRecognitionAudio {
    static func prepare(_ samples: [Float]) async throws -> [Float] {
      guard samples.count > ASRConstants.maxModelSamples else { return samples }
      return try await appendingSilentTail(to: samples)
    }

    @concurrent nonisolated private static func appendingSilentTail(
      to samples: [Float]
    ) async throws -> [Float] {
      try Task.checkCancellation()
      var padded: [Float] = []
      padded.reserveCapacity(samples.count + ASRConstants.sampleRate)
      padded.append(contentsOf: samples)
      padded.append(contentsOf: repeatElement(Float.zero, count: ASRConstants.sampleRate))
      try Task.checkCancellation()
      return padded
    }
  }
#endif
