#if CLEAN_DICTATION_ENHANCED_CANDIDATE
import AVFoundation
import CryptoKit
import FleckCore
import Foundation
import Testing
@testable import FleckApp

@Test
@MainActor
func headlessDictationAudioReplay() async throws {
  try await runHeadlessAudioReplay(measurementOnly: false)
}

@Test
@MainActor
func headlessDictationMeasurementReplay() async throws {
  try await runHeadlessAudioReplay(measurementOnly: true)
}

@MainActor
private func runHeadlessAudioReplay(measurementOnly: Bool) async throws {
  let env = ProcessInfo.processInfo.environment
  guard env["FLECK_AUDIO_REPLAY"] == "1" else { return }
  let rootPath = try #require(env["FLECK_AUDIO_REPLAY_ROOT"])
  try #require(rootPath.hasPrefix("/") && rootPath != "/")
  let root = URL(fileURLWithPath: rootPath).standardizedFileURL
  try #require(root.path == root.resolvingSymlinksInPath().path)
  let configURL = root.appendingPathComponent("replay.json")
  try #require(configURL.path == configURL.resolvingSymlinksInPath().path)
  let config = try JSONDecoder().decode(
    AudioReplayManifest.self, from: Data(contentsOf: configURL)
  )
  let parakeet = try verifiedAudioReplayModel(
    root: root, directory: "parakeet", manifest: "EnhancedModelManifest.json",
    digest: "8254c84d164a52e862f86fb684acdb0093b9f7c7d766be4fa0fa638f1beae591"
  )
  let generator: AudioReplayGemma?
  if let helperDigest = config.gemmaHelperSHA256 {
    let gemma = try verifiedAudioReplayModel(
      root: root, directory: "gemma", manifest: "GemmaCleanupModelManifest.json",
      digest: "518cd0ad801bc96cec6ee51b457311166ba20fd45e2b2ab0c8d80d0699ff7f51"
    )
    let helper = root.appendingPathComponent("helper/gemma-cleanup-helper")
    try verifyAudioReplayFile(helper, sha256: helperDigest)
    generator = AudioReplayGemma(generator: GemmaCleanupGenerator(transportFactory: {
      GemmaCleanupProcessTransport(helperExecutableURL: helper, modelDirectoryURL: gemma)
    }))
  } else {
    generator = nil
  }
  let iterationCount = config.iterations
  try #require((1...10).contains(iterationCount))
  let cases = config.cases
  try #require(!cases.isEmpty && cases.count <= 12)
  for iteration in 0..<iterationCount {
    for fixture in cases {
      let samples = try audioReplaySamples(fixture, root: root)
      let modes: [EnhancedAudioWindowPolicy] = iteration.isMultiple(of: 2)
        ? [.singlePass, .verifiedOverlapWindows] : [.verifiedOverlapWindows, .singlePass]
      for policy in modes {
        try await runAudioReplay(
          fixture, samples: samples, policy: policy, iteration: iteration,
          root: root, model: parakeet, generator: generator, measurementOnly: measurementOnly
        )
      }
    }
  }
}

private struct AudioReplayManifest: Decodable {
  let iterations: Int
  let gemmaHelperSHA256: String?
  let cases: [Fixture]

  struct Fixture: Decodable {
    let id: String
    let wav: String?
    let sha256: String?
    let reference: String
    let requiredPhrases: [String]
    let expectedDestinations: [String]
    let expectedProtectedForm: String?
    let dictionary: [DictionaryEntry]?
    let action: Action
  }

  struct DictionaryEntry: Decodable {
    let preferredForm: String
    let aliases: [String]
  }

  enum Action: String, Decodable {
    case normal, silence, cancel, retry
  }
}

private struct AudioReplayModelManifest: Decodable {
  struct Entry: Decodable {
    let path: String
    let byteCount: Int64
    let sha256: String
  }
  let files: [Entry]
}

private func verifyAudioReplayFile(
  _ url: URL, sha256: String, byteCount: Int64? = nil
) throws {
  try #require(url.path == url.resolvingSymlinksInPath().path)
  let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
  try #require(attributes[.type] as? FileAttributeType == .typeRegular)
  if let byteCount {
    try #require((attributes[.size] as? NSNumber)?.int64Value == byteCount)
  }
  let handle = try FileHandle(forReadingFrom: url)
  defer { try? handle.close() }
  var hash = SHA256()
  while let bytes = try handle.read(upToCount: 1_048_576), !bytes.isEmpty {
    hash.update(data: bytes)
  }
  let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
  try #require(actual == sha256)
}

private func verifiedAudioReplayModel(
  root: URL, directory: String, manifest: String, digest: String
) throws -> URL {
  let manifestURL = root.appendingPathComponent(manifest)
  try verifyAudioReplayFile(manifestURL, sha256: digest)
  let model = root.appendingPathComponent(directory, isDirectory: true)
  let entries = try JSONDecoder().decode(
    AudioReplayModelManifest.self, from: Data(contentsOf: manifestURL)
  ).files
  for entry in entries {
    try verifyAudioReplayFile(
      model.appendingPathComponent(entry.path), sha256: entry.sha256, byteCount: entry.byteCount
    )
  }
  return model
}

private func audioReplaySamples(
  _ fixture: AudioReplayManifest.Fixture, root: URL
) throws -> [Float] {
  if fixture.action == .silence, fixture.wav == nil {
    return Array(repeating: 0, count: 32_000)
  }
  let name = try #require(fixture.wav)
  try #require(!name.isEmpty && !name.contains("/") && !name.contains("\\") && name.hasSuffix(".wav"))
  let url = root.appendingPathComponent("clips").appendingPathComponent(name)
  try verifyAudioReplayFile(url, sha256: try #require(fixture.sha256))
  let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
  try #require(file.processingFormat.sampleRate == 16_000 && file.processingFormat.channelCount == 1)
  try #require((1...4_800_000).contains(file.length))
  let buffer = try #require(AVAudioPCMBuffer(
    pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)
  ))
  try file.read(into: buffer)
  try #require(Int64(buffer.frameLength) == file.length)
  let channel = try #require(buffer.floatChannelData)
  let samples = Array(UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
  try #require(samples.allSatisfy { $0.isFinite })
  return samples
}

@MainActor
private func runAudioReplay(
  _ fixture: AudioReplayManifest.Fixture,
  samples: [Float],
  policy: EnhancedAudioWindowPolicy,
  iteration: Int,
  root: URL,
  model: URL,
  generator: AudioReplayGemma?,
  measurementOnly: Bool
) async throws {
  let notes = [
    Note(title: "Inbox", body: "Synthetic inbox"),
    Note(title: "Math Homework", body: "Calculus problem set worksheet integral derivatives deadline Friday"),
    Note(title: "Fleck Dev", body: "Dictation router release compiler regression tests Swift editor"),
  ]
  let persistence: (store: LocalStore, state: AppState, before: Workspace)?
  if measurementOnly {
    persistence = nil
  } else {
    let scratch = root.appendingPathComponent("run-\(UUID().uuidString)", isDirectory: true)
    let store = LocalStore(rootURL: scratch)
    try await store.save(workspace: Workspace(notes: notes, selectedNoteID: notes[0].id), preferences: .init())
    let state = AppState(store: store)
    let fixtureDeadline = ContinuousClock.now + .seconds(5)
    while state.workspace.notes.map(\.id) != notes.map(\.id), ContinuousClock.now < fixtureDeadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(state.workspace.notes.map(\.id) == notes.map(\.id))
    persistence = (store, state, try await store.loadWorkspace())
  }
  let audio = AudioReplayPCM(samples: samples)
  let inference = AudioReplayInference(injectRetry: fixture.action == .retry)
  var backgroundWindows = 0
  let capture = EnhancedSpeechCapture(
    verifiedLoadState: { .ready(repositoryURL: model) },
    makeInference: { inference },
    makeAudio: { _ in audio },
    windowPolicy: policy,
    windowPartial: { backgroundWindows = $0.windowCount }
  )
  let started = ContinuousClock.now
  try await capture.start(provisional: { _ in }, level: { _ in })

  var row: [String: String] = [
    "case": fixture.id, "iteration": "\(iteration)", "requestedPolicy": "\(policy.mode)",
    "audioSeconds": "\(Double(samples.count) / 16_000)", "reference": fixture.reference,
    "persistence": measurementOnly ? "not-attempted-measurement-only" : "local-store",
  ]
  if fixture.action == .cancel {
    let requested = ContinuousClock.now
    await capture.cancel()
    row["cancelDrainMs"] = audioReplayMS(requested, .now)
    do {
      _ = try await capture.finish()
      Issue.record("Cancelled PCM replay accepted a finish")
    } catch {}
    if let persistence {
      #expect(try await persistence.store.loadWorkspace() == persistence.before)
    }
    row["outcome"] = "cancelled-before-decode"
    try emitAudioReplay(row)
    return
  }

  audio.exposeSamples()
  if policy.isWindowed, samples.count > policy.windowSampleCount {
    let stride = policy.windowSampleCount - policy.overlapSampleCount
    let expected = 1 + (samples.count - policy.windowSampleCount) / stride
    let deadline = ContinuousClock.now + .seconds(60)
    while backgroundWindows < expected, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(20))
    }
    row["backgroundTarget"] = "\(expected)"
  }
  let stopped = ContinuousClock.now
  let raw: String
  do {
    raw = try await capture.finish() ?? ""
  } catch {
    row["outcome"] = "decode-error:\(type(of: error))"
    try emitAudioReplay(row)
    throw error
  }
  let decoded = ContinuousClock.now
  let report = capture.latestWindowReport
  row["raw"] = raw
  row["asr"] = "parakeet-tdt-v2"
  row["loadDisposition"] = capture.runtimeMeasurements.loadDisposition.map { "\($0)" }
  row["path"] = report.map { "\($0.path)" } ?? "no-report"
  row["backgroundWindows"] = "\(backgroundWindows)"
  row["retryCount"] = report.map { "\($0.retryCount)" }
  row["unverifiedSeams"] = report.map { "\($0.unverifiedSeamSeconds)" }
  row["startToStopMs"] = audioReplayMS(started, stopped)
  row["stopToRawMs"] = audioReplayMS(stopped, decoded)
  if let requested = capture.runtimeMeasurements.modelLoadRequestedAt,
     let ready = capture.runtimeMeasurements.modelReadyAt {
    row["modelLoadMs"] = audioReplayMS(requested, ready)
  }
  if fixture.action == .retry { #expect((report?.retryCount ?? 0) == 1) }
  if fixture.action == .silence {
    #expect(raw.isEmpty)
    if let persistence {
      #expect(try await persistence.store.loadWorkspace() == persistence.before)
    }
    row["outcome"] = raw.isEmpty ? "silence" : "silence-hallucination-no-write"
    try emitAudioReplay(row)
    return
  }
  guard !raw.isEmpty, report?.isComplete == true else {
    row["outcome"] = "empty-or-incomplete-no-write"
    try emitAudioReplay(row)
    Issue.record("Speech replay produced no complete transcript")
    return
  }

  let resolveStarted = ContinuousClock.now
  let entries: [PersonalDictionaryEntry] = fixture.dictionary.map { configured in
    configured.map { .init(preferredForm: $0.preferredForm, aliases: $0.aliases) }
  } ?? (fixture.expectedProtectedForm == nil
    ? [] : [.init(preferredForm: "QuartzLine", aliases: ["quartz line"])])
  let compiledDictionary = try CompiledPersonalDictionary.compile(.init(revision: 1, entries: entries))
  let resolution = PersonalDictionaryResolver.resolve(raw, compiled: compiledDictionary)
  row["dictionaryEntries"] = "\(entries.count)"
  row["dictionaryBaseline"] = resolution.baseline
  row["dictionaryReplacements"] = "\(resolution.replacements)"
  row["dictionaryMs"] = audioReplayMS(resolveStarted, ContinuousClock.now)
  if let protectedForm = fixture.expectedProtectedForm {
    #expect(resolution.protectedForms.contains(protectedForm))
  }

  let cleanStarted = ContinuousClock.now
  let previousGemmaResults = await generator?.completions.count ?? 0
  let cleanupGenerator: any BoundedCleanupGenerating
  if let generator {
    cleanupGenerator = generator
  } else {
    cleanupGenerator = AudioReplayUnavailableGeneration()
  }
  let cleaner = BoundedDictationCleanup(
    cleaner: IncrementalTranscriptCleaner(generator: cleanupGenerator, clock: .live), clock: .live
  )
  let decision = try await cleaner.clean(.init(
    baseline: resolution.baseline, protectedForms: resolution.protectedForms,
    replacements: resolution.replacements, deadline: cleanStarted + .seconds(8)
  ))
  let cleaned: String
  switch decision {
  case .accepted(let text):
    cleaned = text
    row["cleanup"] = "accepted"
  case .baseline(let reason):
    cleaned = resolution.baseline
    row["cleanup"] = "baseline:\(reason)"
  case .serviceFallback:
    cleaned = resolution.baseline
    row["cleanup"] = "service-fallback"
  }
  #expect(PersonalDictionaryResolver.cleanupPreserves(resolution.protectedForms, in: cleaned))
  if let protectedForm = fixture.expectedProtectedForm {
    #expect(cleaned.contains(protectedForm))
  }
  let cleanEnded = ContinuousClock.now
  let cleanGemmaResults = await generator?.completions.count ?? 0
  row["gemmaCleanupReplies"] = "\(cleanGemmaResults - previousGemmaResults)"
  row["clean"] = cleaned
  row["cleanupMs"] = audioReplayMS(cleanStarted, cleanEnded)
  let missingRaw = fixture.requiredPhrases.filter { !raw.localizedCaseInsensitiveContains($0) }
  let missingClean = fixture.requiredPhrases.filter { !cleaned.localizedCaseInsensitiveContains($0) }
  row["missingRaw"] = missingRaw.joined(separator: " | ")
  row["missingClean"] = missingClean.joined(separator: " | ")
  #expect(missingRaw.isEmpty)
  #expect(missingClean.isEmpty)

  guard let (store, state, _) = persistence else {
    row["outcome"] = "asr-cleanup-measured"
    try emitAudioReplay(row)
    return
  }
  let router = TopicAwareDictationRouter()
  let inboxID = notes[0].id
  let candidates = state.activeDestinations()
  let routingStarted = ContinuousClock.now
  let analysis = await router.analyze(transcript: cleaned, candidates: candidates, inboxID: inboxID)
  let routeEnded = ContinuousClock.now
  let routeGemmaResults = await generator?.completions.count ?? 0
  #expect(routeGemmaResults == cleanGemmaResults)
  #expect(analysis.modelCalls == 0)
  row["gemmaRouteReplies"] = "\(routeGemmaResults - cleanGemmaResults)"
  row["routingMs"] = audioReplayMS(routingStarted, routeEnded)
  row["routingModelCalls"] = "\(analysis.modelCalls)"
  row["abstention"] = analysis.abstention.map { "\($0)" }
  let assignments: [UUID]
  let captureID = UUID()
  let saved: DictationInsertionReceipt
  let saveStarted = ContinuousClock.now
  switch analysis.decision {
  case .filing(let plan):
    assignments = plan.outputs.map(\.destinationID)
    saved = try await state.saveSmartFiling(plan, captureID: captureID)
  case .resolved(let id):
    assignments = [id]
    saved = try await state.saveSmartCapture(text: cleaned, captureID: captureID, destinationID: id)
  case .ambiguous, .inbox:
    assignments = []
    saved = try await state.saveSmartCapture(text: cleaned, captureID: captureID, destinationID: inboxID)
  }
  let saveReturned = ContinuousClock.now
  let persisted = try await store.loadWorkspace()
  let reread = ContinuousClock.now
  row["saveReturnMs"] = audioReplayMS(saveStarted, saveReturned)
  row["durableRereadMs"] = audioReplayMS(saveStarted, reread)
  row["stopToRereadMs"] = audioReplayMS(stopped, reread)
  let titlesByID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0.title) })
  let titles = assignments.compactMap { titlesByID[$0] }
  if !assignments.isEmpty {
    #expect(Set(titles) == Set(fixture.expectedDestinations))
  }
  row["expectedDestinations"] = fixture.expectedDestinations.sorted().joined(separator: " | ")
  row["actualDestinations"] = titles.sorted().joined(separator: " | ")
  row["outcome"] = assignments.isEmpty ? "inbox-abstention"
    : Set(titles) == Set(fixture.expectedDestinations) ? "correct-destination-set" : "wrong-destination-set"
  let modified = Set(persisted.notes.filter { updated in
    notes.first(where: { $0.id == updated.id })?.body != updated.body
  }.map(\.id))
  #expect(modified == Set(assignments.isEmpty ? [inboxID] : assignments))
  if case .filing(let plan) = analysis.decision {
    for output in plan.outputs {
      #expect(persisted.notes.first(where: { $0.id == output.destinationID })?.body.contains(output.text) == true)
    }
    let retry = try await state.saveSmartFiling(plan, captureID: captureID)
    #expect(retry == saved)
    #expect(try await store.loadWorkspace() == persisted)
    row["sameCaptureFilingRetry"] = "checked"
  } else {
    let id = assignments.first ?? inboxID
    #expect(persisted.notes.first(where: { $0.id == id })?.body.contains(cleaned) == true)
  }
  try emitAudioReplay(row)
}

private func audioReplayMS(_ start: ContinuousClock.Instant, _ end: ContinuousClock.Instant) -> String {
  let duration = start.duration(to: end).components
  return String(Double(duration.seconds) * 1_000 + Double(duration.attoseconds) / 1e15)
}

private func emitAudioReplay(_ row: [String: String]) throws {
  let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
  print("FLECK_AUDIO_REPLAY \(String(decoding: data, as: UTF8.self))")
}

private struct AudioReplayUnavailableGeneration: BoundedCleanupGenerating {
  enum Unavailable: Error { case notConfigured }

  func start(
    _ request: IncrementalCleanupRequest, maximumOutputTokens: Int
  ) throws -> any CleanupGenerationSession {
    throw Unavailable.notConfigured
  }
}

private actor AudioReplayGemmaCompletions {
  private(set) var count = 0
  func record() { count += 1 }
}

private struct AudioReplayGemma: BoundedCleanupGenerating, GemmaRouteGenerating {
  let generator: GemmaCleanupGenerator
  let completions = AudioReplayGemmaCompletions()

  func start(
    _ request: IncrementalCleanupRequest, maximumOutputTokens: Int
  ) throws -> any CleanupGenerationSession {
    let session = try generator.start(request, maximumOutputTokens: maximumOutputTokens)
    return AudioReplayGemmaSession(session: session, completions: completions)
  }

  func startRoute(
    baseline: String, plainPrompt: String, deadline: ContinuousClock.Instant, maximumOutputTokens: Int
  ) throws -> any CleanupGenerationSession {
    let session = try generator.startRoute(
      baseline: baseline, plainPrompt: plainPrompt, deadline: deadline, maximumOutputTokens: maximumOutputTokens
    )
    return AudioReplayGemmaSession(session: session, completions: completions)
  }
}

private struct AudioReplayGemmaSession: CleanupGenerationSession {
  let session: any CleanupGenerationSession
  let completions: AudioReplayGemmaCompletions

  func result() async throws -> GeneratedCleanupCandidate {
    let result = try await session.result()
    await completions.record()
    return result
  }

  func acknowledgement() async { await session.acknowledgement() }
  func requestCancellation() { session.requestCancellation() }
  func forceTerminate() { session.forceTerminate() }
}

@MainActor
private final class AudioReplayPCM: EnhancedAudioCapturing {
  let samples: [Float]
  private var callback: (@MainActor (Float) -> Void)?
  private var exposed = false
  private(set) var firstInputBufferAt: ContinuousClock.Instant?

  init(samples: [Float]) { self.samples = samples }
  var recordedSampleCount: Int { exposed ? samples.count : 0 }

  func start(level: @escaping @MainActor (Float) -> Void) throws {
    firstInputBufferAt = .now
    callback = level
  }

  func exposeSamples() {
    exposed = true
    callback?(0)
  }

  func copySamples(in range: Range<Int>) -> [Float]? {
    guard exposed, range.lowerBound >= 0, range.upperBound <= samples.count else { return nil }
    return Array(samples[range])
  }

  func stopAndTakeSamples() throws -> [Float] { exposed ? samples : [] }
  func cancel() { callback = nil }
  func releaseResources() { callback = nil }
}

@MainActor
private final class AudioReplayInference: EnhancedSpeechInferring {
  private let inference = FluidEnhancedSpeechInference()
  private var injectRetry: Bool

  init(injectRetry: Bool) { self.injectRetry = injectRetry }
  func load(from url: URL) async throws { try await inference.load(from: url) }
  func loadDisposition(for url: URL) -> DictationRuntimeMeasurements.LoadDisposition? {
    inference.loadDisposition(for: url)
  }

  private func maybeFailOnce() throws {
    guard injectRetry else { return }
    injectRetry = false
    throw CocoaError(.fileReadUnknown)
  }

  func transcribe(_ samples: [Float]) async throws -> String {
    try maybeFailOnce()
    return try await inference.transcribe(samples)
  }

  func transcribeWithTimings(_ samples: [Float]) async throws -> EnhancedWindowTranscription {
    try maybeFailOnce()
    return try await inference.transcribeWithTimings(samples)
  }

  func cancel() async { await inference.cancel() }
  func releaseResources() async { await inference.releaseResources() }
}
#endif
