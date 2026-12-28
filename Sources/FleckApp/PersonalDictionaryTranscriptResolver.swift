import Foundation
import FleckCore

struct PersonalDictionaryTranscriptResolver: TranscriptDictionaryResolving {
  private let entries: (@Sendable () async throws -> [PersonalDictionaryEntry])?
  private var noteTitles: (@Sendable () async -> [String])?
  private var audioDecision: (@Sendable (String) async -> VocabularyAudioDecision?)?
  private var editLearning: (@Sendable () async -> VocabularyEditLearningState)?
  private let resolveEntries:
    @Sendable (String, [PersonalDictionaryEntry]) throws
      -> PersonalDictionaryResolution

  init() {
    entries = nil
    resolveEntries = { raw, entries in
      try PersonalDictionaryResolver.resolve(raw, entries: entries)
    }
  }

  init(
    entries: @escaping @Sendable () async throws -> [PersonalDictionaryEntry],
    resolveEntries: @escaping @Sendable (String, [PersonalDictionaryEntry])
      throws -> PersonalDictionaryResolution =
      { raw, entries in try PersonalDictionaryResolver.resolve(
        raw, entries: entries
      ) }
  ) {
    self.entries = entries
    self.resolveEntries = resolveEntries
  }

  func withNoteTitles(_ titles: @escaping @Sendable () async -> [String]) -> Self {
    var copy = self
    copy.noteTitles = titles
    return copy
  }

  func withAudioDecision(
    _ decision: @escaping @Sendable (String) async -> VocabularyAudioDecision?
  ) -> Self {
    var copy = self
    copy.audioDecision = decision
    return copy
  }

  func withEditLearning(
    _ load: @escaping @Sendable () async -> VocabularyEditLearningState
  ) -> Self {
    var copy = self
    copy.editLearning = load
    return copy
  }

  func resolve(_ rawTranscript: String) async throws
    -> PersonalDictionaryResolution {
    try resolveEntries(rawTranscript, try await entries?() ?? [])
  }

  func resolve(
    _ rawTranscript: String,
    context: LocalWritingCaptureContext
  ) async throws -> PersonalDictionaryResolution {
    let titles = await noteTitles?()
    return PersonalDictionaryResolver.resolve(
      rawTranscript,
      compiled: context.compiledDictionary,
      noteTitles: titles,
      audioDecision: await audioDecision?(rawTranscript),
      editLearning: await editLearning?()
    )
  }
}
