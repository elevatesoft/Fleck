import FleckCore
import Foundation
import Testing
@testable import FleckApp

// Opt-in text lane for the technical-term corpus. No ASR, model,
// store, UI or network: rawHypothesis -> compiled dictionary -> bounded
// deterministic cleanup, plus fabricated validator challenges.
@Test
func technicalTermTextReplay() async throws {
  let env = ProcessInfo.processInfo.environment
  guard env["FLECK_TERM_REPLAY"] == "1" else { return }
  let path = try #require(env["FLECK_TERM_REPLAY_INPUT"])
  let input = try JSONDecoder().decode(
    TermReplayInput.self, from: Data(contentsOf: URL(fileURLWithPath: path))
  )
  try #require(input.schemaVersion == 1)
  var profiles: [String: CompiledPersonalDictionary] = [:]
  for (name, entries) in input.dictionaryProfiles {
    profiles[name] = try CompiledPersonalDictionary.compile(.init(
      revision: 1,
      entries: entries.map { .init(preferredForm: $0.preferredForm, aliases: $0.aliases) }
    ))
  }
  for item in input.cases {
    let compiled = try #require(profiles[item.dictionaryProfile])
    let resolution = PersonalDictionaryResolver.resolve(item.rawHypothesis, compiled: compiled)
    let cleaner = BoundedDictationCleanup(
      cleaner: IncrementalTranscriptCleaner(generator: TermReplayNoModel(), clock: .live),
      clock: .live
    )
    let decision = try await cleaner.clean(.init(
      baseline: resolution.baseline, protectedForms: resolution.protectedForms,
      replacements: resolution.replacements, deadline: ContinuousClock.now + .seconds(8)
    ))
    var row = [
      "lane": "text", "case": item.id, "raw": item.rawHypothesis,
      "dictionaryBaseline": resolution.baseline,
      "dictionaryReplacements": "\(resolution.replacements)",
      "protectedForms": resolution.protectedForms.joined(separator: "\u{1F}"),
    ]
    switch decision {
    case .accepted(let text):
      row["clean"] = text
      row["cleanup"] = "accepted"
    case .baseline(let reason):
      row["clean"] = resolution.baseline
      row["cleanup"] = "baseline:\(reason)"
    case .serviceFallback:
      row["clean"] = resolution.baseline
      row["cleanup"] = "service-fallback"
    }
    try emitTermReplay(row)
  }
  let validator = FaithfulCleanupValidator()
  for challenge in input.validatorChallenges {
    let compiled = try #require(profiles[challenge.dictionaryProfile])
    let resolution = PersonalDictionaryResolver.resolve(challenge.baseline, compiled: compiled)
    let verdict: String
    switch validator.validate(candidate: challenge.candidate, against: resolution) {
    case .accepted: verdict = "accepted"
    case .rejected(let failure): verdict = "rejected:\(failure)"
    }
    try emitTermReplay([
      "lane": "validator", "case": challenge.id, "dictionaryBaseline": resolution.baseline,
      "candidate": challenge.candidate, "validator": verdict,
    ])
  }
}

private struct TermReplayInput: Decodable {
  struct Entry: Decodable {
    let preferredForm: String
    let aliases: [String]
  }
  struct Case: Decodable {
    let id: String
    let dictionaryProfile: String
    let rawHypothesis: String
  }
  struct Challenge: Decodable {
    let id: String
    let dictionaryProfile: String
    let baseline: String
    let candidate: String
  }
  let schemaVersion: Int
  let dictionaryProfiles: [String: [Entry]]
  let cases: [Case]
  let validatorChallenges: [Challenge]
}

private struct TermReplayNoModel: BoundedCleanupGenerating {
  enum Unavailable: Error { case notConfigured }

  func start(
    _ request: IncrementalCleanupRequest, maximumOutputTokens: Int
  ) throws -> any CleanupGenerationSession {
    throw Unavailable.notConfigured
  }
}

private func emitTermReplay(_ row: [String: String]) throws {
  let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
  print("FLECK_TERM_REPLAY \(String(decoding: data, as: UTF8.self))")
}
