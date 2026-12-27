import Foundation
import Testing

@testable import FleckApp

@Test
func fleckCleanupChallengeCapturesUnscoredDecisionsWhenRequested() async throws {
  guard let path = ProcessInfo.processInfo.environment["FLECK_CLEANUP_CHALLENGE_INPUT"] else { return }
  let input = URL(fileURLWithPath: path).standardizedFileURL
  try #require(path.hasPrefix("/") && input.path == input.resolvingSymlinksInPath().path)
  let attributes = try FileManager.default.attributesOfItem(atPath: input.path)
  try #require(attributes[.type] as? FileAttributeType == .typeRegular)
  try #require(((attributes[.size] as? NSNumber)?.intValue ?? Int.max) <= 256 * 1_024)
  let cases = try JSONDecoder().decode([CleanupChallengeCase].self, from: Data(contentsOf: input))
  try #require((1...128).contains(cases.count))
  try #require(Set(cases.map(\.id)).count == cases.count)
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  for item in cases {
    try #require(!item.id.isEmpty && item.id.utf8.count <= 128 && item.input.utf8.count <= 8_192)
    let generator = CleanupChallengeGenerator()
    let cleaner = BoundedDictationCleanup(
      cleaner: IncrementalTranscriptCleaner(generator: generator, clock: .live), clock: .live
    )
    let result = try await cleaner.clean(.init(
      baseline: item.input,
      protectedForms: [],
      replacements: 0,
      deadline: ContinuousClock.now + .seconds(3)
    ))
    let output: String
    let decision: String
    switch result {
    case .accepted(let text):
      output = text
      decision = "accepted"
    case .baseline(let reason):
      output = item.input
      decision = "baseline:\(reason)"
    case .serviceFallback:
      output = item.input
      decision = "service-fallback"
    }
    let row = CleanupChallengeRow(
      id: item.id, baseline: item.input, output: output, decision: decision,
      generatorInvoked: generator.invoked, modelInvoked: false
    )
    print("FLECK_CLEANUP_CHALLENGE \(String(decoding: try encoder.encode(row), as: UTF8.self))")
  }
}

private struct CleanupChallengeCase: Decodable {
  let id: String
  let input: String
}

private struct CleanupChallengeRow: Encodable {
  let id: String
  let baseline: String
  let output: String
  let decision: String
  let generatorInvoked: Bool
  let modelInvoked: Bool
}

private final class CleanupChallengeGenerator: BoundedCleanupGenerating, @unchecked Sendable {
  private let lock = NSLock()
  private var didStart = false

  var invoked: Bool { lock.withLock { didStart } }

  func start(
    _ request: IncrementalCleanupRequest, maximumOutputTokens: Int
  ) throws -> any CleanupGenerationSession {
    lock.withLock { didStart = true }
    return CleanupChallengeSession()
  }
}

private struct CleanupChallengeSession: CleanupGenerationSession {
  func result() async throws -> GeneratedCleanupCandidate {
    return .init(cleaned: "", cleanupServiceUnavailableReason: .backend)
  }

  func acknowledgement() async {}
  func requestCancellation() {}
  func forceTerminate() {}
}
