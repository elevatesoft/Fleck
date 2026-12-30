@MainActor
final class AppleSpeechStreamingAdapter: StreamingSpeechSource {
  private let engine: any SpeechEngine

  init(engine: any SpeechEngine, holdAuthorization: DictationHoldAuthorization? = nil) {
    self.engine = engine
    (engine as? AppleSpeechCapture)?.holdAuthorization = holdAuthorization
    #if CLEAN_DICTATION_ENHANCED_CANDIDATE
      (engine as? EnhancedSpeechCapture)?.allowsRetainedRetry = true
    #endif
  }

  func takeRecognitionRetry() -> DictationRecognitionRetry? {
    #if CLEAN_DICTATION_ENHANCED_CANDIDATE
      (engine as? EnhancedSpeechCapture)?.takeRecognitionRetry()
    #else
      nil
    #endif
  }

  var recoverableTranscript: String? {
    #if CLEAN_DICTATION_ENHANCED_CANDIDATE
      (engine as? EnhancedSpeechCapture)?.recoverableWindowDraft
    #else
      nil
    #endif
  }

  var runtimeMeasurements: DictationRuntimeMeasurements {
    engine.runtimeMeasurements
  }

  var fallbackRecognitionDuration: Duration {
    #if CLEAN_DICTATION_ENHANCED_CANDIDATE
      (engine as? EnhancedSpeechCapture)?.fallbackRecognitionDuration ?? .zero
    #else
      .zero
    #endif
  }

  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws {
    try await engine.start(provisional: provisional, level: level)
  }

  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void,
    failure: @escaping @MainActor @Sendable (Error) -> Void
  ) async throws {
    try await engine.start(
      provisional: provisional,
      level: level,
      failure: failure
    )
  }

  func finish() async throws -> String? {
    try await engine.finish()
  }

  func prepareToFinish() async throws -> Duration {
    #if CLEAN_DICTATION_ENHANCED_CANDIDATE
      if let capture = engine as? EnhancedSpeechCapture {
        return try await capture.prepareToFinish()
      }
    #endif
    return .zero
  }

  func finish(stopOrigin: DictationStopOrigin) async throws -> String? {
    let text = try await engine.finish(stopOrigin: stopOrigin)
    #if CLEAN_DICTATION_ENHANCED_CANDIDATE
      if let report = (engine as? EnhancedSpeechCapture)?.latestWindowReport,
        !report.isComplete
      {
        throw StreamingDictationProcessorError.incompleteTranscript
      }
    #endif
    return text
  }

  func cancel() async {
    await engine.cancel()
  }

  // Used only for start-failure cleanup. AppleSpeechCapture.finish/cancel
  // already release their AppleSpeechSession before returning.
  func releaseResources() async {
    await engine.releaseResources()
  }
}
