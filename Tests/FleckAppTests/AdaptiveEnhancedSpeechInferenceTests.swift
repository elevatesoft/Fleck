#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
import Foundation
import Testing

@testable import FleckApp

private enum AdaptiveInferenceTestError: Error, Equatable {
  case load
  case transcribe
}

private enum AdaptiveSubstitutionOutcome: Equatable {
  case succeeded
  case cancellation
  case unavailable
  case other
}

@MainActor
private final class AdaptiveInferenceProbe: EnhancedSpeechInferring {
  var loadError: AdaptiveInferenceTestError?
  var transcribeError: AdaptiveInferenceTestError?
  var loadGate: AdaptiveGate?
  var transcribeGate: AdaptiveGate?
  var releaseGate: AdaptiveGate?
  private(set) var events: [String] = []
  private(set) var loadedRepositories: [URL] = []
  private(set) var transcribedSamples: [[Float]] = []
  private(set) var cancelCount = 0
  private(set) var releaseCount = 0
  private(set) var completedReleaseCount = 0

  func load(from repositoryURL: URL) async throws {
    events.append("load:\(repositoryURL.lastPathComponent)")
    loadedRepositories.append(repositoryURL)
    if let loadGate {
      await loadGate.wait()
    }
    if let loadError {
      throw loadError
    }
  }

  func transcribe(_ samples: [Float]) async throws -> String {
    events.append("transcribe")
    transcribedSamples.append(samples)
    if let transcribeGate {
      await transcribeGate.wait()
    }
    if let transcribeError {
      throw transcribeError
    }
    return "transcript"
  }

  func cancel() async {
    events.append("cancel")
    cancelCount += 1
  }

  func releaseResources() async {
    events.append("release")
    releaseCount += 1
    if let releaseGate {
      await releaseGate.wait()
    }
    completedReleaseCount += 1
  }
}

@MainActor
private final class AdaptiveGate {
  private var isOpen = false
  private var continuation: CheckedContinuation<Void, Never>?

  func wait() async {
    guard !isOpen else { return }
    await withCheckedContinuation { continuation in
      self.continuation = continuation
    }
  }

  func open() {
    isOpen = true
    continuation?.resume()
    continuation = nil
  }
}

@MainActor
private final class AdaptiveCompletionProbe {
  private(set) var count = 0

  func record() {
    count += 1
  }
}

@MainActor
private final class AdaptiveManualSleeper {
  private var continuations: [CheckedContinuation<Void, Error>?] = []
  private var isFinished = false
  private(set) var requestedDurations: [Duration] = []

  var pendingCount: Int {
    continuations.compactMap { $0 }.count
  }

  func sleep(for duration: Duration) async throws {
    guard !isFinished else { throw CancellationError() }
    requestedDurations.append(duration)
    try await withCheckedThrowingContinuation { continuation in
      continuations.append(continuation)
    }
  }

  func resume(at index: Int) {
    guard continuations.indices.contains(index), let continuation = continuations[index] else {
      return
    }
    continuations[index] = nil
    continuation.resume()
  }

  func resumeAll() {
    for index in continuations.indices {
      resume(at: index)
    }
  }

  func finish() {
    isFinished = true
    for index in continuations.indices {
      guard let continuation = continuations[index] else { continue }
      continuations[index] = nil
      continuation.resume(throwing: CancellationError())
    }
  }
}

@MainActor
private struct AdaptiveInferenceFixture {
  let inference: AdaptiveInferenceProbe
  let sleeper: AdaptiveManualSleeper
  let wrapper: AdaptiveEnhancedSpeechInference
}

@MainActor
private func makeFixture(
  installedMemoryGiB: UInt64 = 8,
  activeProcessorCount: Int = 8,
  reclaimableMemoryGiB: UInt64? = 6
) -> AdaptiveInferenceFixture {
  let inference = AdaptiveInferenceProbe()
  let sleeper = AdaptiveManualSleeper()
  let profile = DictationResourceProfile(
    installedMemoryBytes: installedMemoryGiB * gib,
    activeProcessorCount: activeProcessorCount
  )
  let snapshot = DictationResourceSnapshot(
    reclaimableMemoryBytes: reclaimableMemoryGiB.map { $0 * gib }
  )
  let wrapper = AdaptiveEnhancedSpeechInference(
    inference: inference,
    profile: profile,
    policy: .policy(memoryBytes: profile.installedMemoryBytes),
    snapshot: { snapshot },
    sleeper: { duration in
      try await sleeper.sleep(for: duration)
    }
  )
  return AdaptiveInferenceFixture(
    inference: inference,
    sleeper: sleeper,
    wrapper: wrapper
  )
}

@MainActor
private func drainAdaptiveTasks() async {
  for _ in 0..<8 {
    await Task.yield()
  }
}

private let gib: UInt64 = 1_024 * 1_024 * 1_024

private let adaptiveRepository = URL(fileURLWithPath: "/models/parakeet-a")
private let replacementRepository = URL(fileURLWithPath: "/models/parakeet-b")

@Test(.timeLimit(.minutes(1))) @MainActor
func backgroundPreparationDoesNotBlockAndCaptureJoinsTheOnlyLoad() async throws {
  let fixture = makeFixture()
  let loadGate = AdaptiveGate()
  fixture.inference.loadGate = loadGate
  fixture.wrapper.prepareInBackground(from: adaptiveRepository)
  #expect(fixture.inference.loadedRepositories.isEmpty)
  while fixture.inference.loadedRepositories.isEmpty { await Task.yield() }
  fixture.wrapper.prepareInBackground(from: adaptiveRepository)

  let capture = Task { @MainActor in
    try await fixture.wrapper.load(from: adaptiveRepository)
    return try await fixture.wrapper.transcribe([0.25])
  }
  await drainAdaptiveTasks()
  #expect(fixture.inference.transcribedSamples.isEmpty)
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])

  loadGate.open()
  #expect(try await capture.value == "transcript")
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])
  await fixture.wrapper.releaseResources()
  await fixture.wrapper.forceCold()
  fixture.sleeper.finish()
}

@Test(.timeLimit(.minutes(1))) @MainActor
func backgroundPreparationIsCancelledAndDrainedByForceCold() async {
  let fixture = makeFixture()
  let loadGate = AdaptiveGate()
  fixture.inference.loadGate = loadGate
  fixture.wrapper.prepareInBackground(from: adaptiveRepository)
  while fixture.inference.loadedRepositories.isEmpty { await Task.yield() }
  let pressure = Task { @MainActor in await fixture.wrapper.forceCold() }
  while fixture.inference.cancelCount == 0 { await Task.yield() }

  loadGate.open()
  await pressure.value
  #expect(fixture.inference.cancelCount == 1)
  #expect(fixture.inference.releaseCount == 1)
  #expect(fixture.wrapper.loadDisposition(for: adaptiveRepository) == .cold)
  #expect(fixture.sleeper.requestedDurations.isEmpty)
}

enum PendingReplayPressure: CaseIterable, Sendable {
  case lowPowerMode, lowReclaimableMemory, seriousThermalPressure

  var snapshot: DictationResourceSnapshot {
    switch self {
    case .lowPowerMode:
      DictationResourceSnapshot(reclaimableMemoryBytes: 6 * gib, lowPowerMode: true)
    case .lowReclaimableMemory:
      DictationResourceSnapshot(reclaimableMemoryBytes: 1 * gib)
    case .seriousThermalPressure:
      DictationResourceSnapshot(reclaimableMemoryBytes: 6 * gib, thermalPressure: .serious)
    }
  }
}

@MainActor
private struct PendingReplayFixture {
  let root: URL
  let inference: AdaptiveInferenceProbe
  let sleeper: AdaptiveManualSleeper
  let wrapper: AdaptiveEnhancedSpeechInference
  let store: PendingDictationStore
  let queue: PendingDictationQueue
  let replayer: ResidentPendingReplayProbe
}

@MainActor
private func makePendingReplayFixture(
  snapshot: @escaping @MainActor () -> DictationResourceSnapshot
) -> PendingReplayFixture {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let inference = AdaptiveInferenceProbe()
  let sleeper = AdaptiveManualSleeper()
  let signal = PendingDictationReadySignal()
  let neverRecovers = AdaptiveGate()
  let profile = DictationResourceProfile(installedMemoryBytes: 8 * gib, activeProcessorCount: 8)
  let wrapper = AdaptiveEnhancedSpeechInference(
    inference: inference,
    profile: profile,
    policy: .policy(memoryBytes: profile.installedMemoryBytes),
    snapshot: snapshot,
    sleeper: { try await sleeper.sleep(for: $0) },
    pendingReplayStateChanged: { signal.notify() }
  )
  let store = PendingDictationStore(rootURL: root)
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { _ in false },
    canReplay: { wrapper.canReplayResidentModel(from: adaptiveRepository) },
    requestModelLoad: { wrapper.prepareForPendingReplay(from: adaptiveRepository) },
    waitForResources: {
      await neverRecovers.wait()
      try Task.checkCancellation()
    },
    publish: { _ in }
  )
  let replayer = ResidentPendingReplayProbe(wrapper: wrapper, queue: queue)
  queue.replayer = replayer
  signal.handler = { [weak queue] in
    guard let queue, queue.hasPending else { return }
    Task { @MainActor in await queue.drain() }
  }
  return PendingReplayFixture(
    root: root, inference: inference, sleeper: sleeper, wrapper: wrapper,
    store: store, queue: queue, replayer: replayer
  )
}

@Test(.timeLimit(.minutes(1)), arguments: PendingReplayPressure.allCases) @MainActor
func pendingDictationsReplayAndReleaseColdUnderEveryRetentionLimit(
  _ pressure: PendingReplayPressure
) async throws {
  let fixture = makePendingReplayFixture(snapshot: { pressure.snapshot })
  defer {
    fixture.queue.stop()
    fixture.sleeper.finish()
    try? FileManager.default.removeItem(at: fixture.root)
  }
  let first = UUID()
  let second = UUID()
  let now = Date()
  try fixture.store.persist(id: first, samples: [0.25], sampleRate: 16_000, capturedAt: now)
  try fixture.store.persist(
    id: second, samples: [0.5], sampleRate: 16_000, capturedAt: now.addingTimeInterval(1)
  )
  await fixture.queue.refresh()

  await fixture.queue.drain()
  try await waitForPendingResidentReplay { fixture.store.pending().isEmpty }

  #expect(fixture.replayer.replayed == [first, second])
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository, adaptiveRepository])
  #expect(fixture.inference.transcribedSamples == [[0.25], [0.5]])
  #expect(fixture.sleeper.requestedDurations == [.seconds(60), .seconds(60)])
  try await waitForPendingResidentReplay { fixture.inference.releaseCount == 2 }
  #expect(fixture.wrapper.loadDisposition(for: adaptiveRepository) == .cold)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func pendingDictationsWaitOutCriticalMemoryPressureThenReplay() async throws {
  var critical = true
  let fixture = makePendingReplayFixture(snapshot: {
    DictationResourceSnapshot(
      reclaimableMemoryBytes: 6 * gib, memoryPressure: critical ? .critical : .normal
    )
  })
  defer {
    fixture.queue.stop()
    fixture.sleeper.finish()
    try? FileManager.default.removeItem(at: fixture.root)
  }
  let id = UUID()
  try fixture.store.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  await fixture.queue.refresh()

  await fixture.queue.drain()
  for _ in 0..<20 { await Task.yield() }
  #expect(fixture.inference.loadedRepositories.isEmpty)
  #expect(fixture.store.pending().map(\.id) == [id])

  critical = false
  await fixture.queue.drain()
  try await waitForPendingResidentReplay { fixture.store.pending().isEmpty }
  #expect(fixture.replayer.replayed == [id])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func modelHeldForAPendingReplayIsReleasedWhenNobodyClaimsIt() async throws {
  let fixture = makePendingReplayFixture(snapshot: { PendingReplayPressure.lowPowerMode.snapshot })
  defer {
    fixture.queue.stop()
    fixture.sleeper.finish()
    try? FileManager.default.removeItem(at: fixture.root)
  }
  fixture.wrapper.prepareForPendingReplay(from: adaptiveRepository)
  try await waitForPendingResidentReplay {
    fixture.wrapper.canReplayResidentModel(from: adaptiveRepository)
  }
  #expect(fixture.sleeper.requestedDurations == [.seconds(60)])

  fixture.sleeper.resumeAll()
  try await waitForPendingResidentReplay { fixture.inference.releaseCount == 1 }
  #expect(!fixture.wrapper.canReplayResidentModel(from: adaptiveRepository))
  #expect(fixture.wrapper.loadDisposition(for: adaptiveRepository) == .cold)

  fixture.wrapper.prepareForPendingReplay(from: adaptiveRepository)
  try await waitForPendingResidentReplay {
    fixture.wrapper.canReplayResidentModel(from: adaptiveRepository)
  }
  await fixture.wrapper.forceCold()
  #expect(!fixture.wrapper.canReplayResidentModel(from: adaptiveRepository))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func pendingReplayJoinsARunningBackgroundPreparationAndHoldsItsModel() async throws {
  let fixture = makePendingReplayFixture(snapshot: { DictationResourceSnapshot(reclaimableMemoryBytes: 6 * gib) })
  defer {
    fixture.queue.stop()
    fixture.sleeper.finish()
    try? FileManager.default.removeItem(at: fixture.root)
  }
  let gate = AdaptiveGate()
  fixture.inference.loadGate = gate
  fixture.wrapper.prepareInBackground(from: adaptiveRepository)
  while fixture.inference.loadedRepositories.isEmpty { await Task.yield() }

  fixture.wrapper.prepareForPendingReplay(from: adaptiveRepository)
  gate.open()
  try await waitForPendingResidentReplay {
    fixture.wrapper.canReplayResidentModel(from: adaptiveRepository)
  }
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])
  #expect(fixture.sleeper.requestedDurations == [.seconds(60)])
}

@MainActor
private func waitForPendingResidentReplay(_ condition: @MainActor () -> Bool) async throws {
  let deadline = ContinuousClock.now + .seconds(2)
  while !condition(), ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(10))
  }
  try #require(condition())
}

@MainActor
private final class ResidentPendingReplayProbe: PendingDictationReplaying {
  let wrapper: AdaptiveEnhancedSpeechInference
  let queue: PendingDictationQueue
  private(set) var replayed: [UUID] = []

  init(wrapper: AdaptiveEnhancedSpeechInference, queue: PendingDictationQueue) {
    self.wrapper = wrapper
    self.queue = queue
  }

  func replayPendingDictation(id: UUID, audioDuration: Duration) async -> PendingDictationReplayResult {
    guard let samples = queue.takeReplaySamples() else { return .notStarted }
    replayed.append(id)
    let inference = wrapper.residentReplayInference()
    do {
      try await inference.load(from: adaptiveRepository)
      _ = try await inference.transcribe(samples)
      await inference.releaseResources()
      return .finished(.saved(mode: .smartCapture, cleanup: .cleaned, destination: nil))
    } catch {
      await inference.cancel()
      return .awaitingModel
    }
  }
}

@Test @MainActor
func pendingDictationModelCanPrepareAgainAfterAnInterruptedLoad() async {
  let fixture = makeFixture()
  let gate = AdaptiveGate()
  fixture.inference.loadGate = gate
  fixture.wrapper.prepareInBackground(from: adaptiveRepository)
  await drainAdaptiveTasks()
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])

  let pressure = Task { @MainActor in await fixture.wrapper.forceCold() }
  await drainAdaptiveTasks()
  gate.open()
  await pressure.value

  fixture.inference.loadGate = nil
  fixture.wrapper.prepareInBackground(from: adaptiveRepository)
  await drainAdaptiveTasks()
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository, adaptiveRepository])
  await fixture.wrapper.forceCold()
  fixture.sleeper.finish()
}

@Test @MainActor
func adaptiveManualSleeperFinishRejectsFutureRegistrations() async {
  let sleeper = AdaptiveManualSleeper()
  sleeper.finish()

  await #expect(throws: CancellationError.self) {
    try await sleeper.sleep(for: .seconds(15))
  }
}

@Test @MainActor
func healthyEightGiBReleaseSchedulesAtMostFifteenSecondsAndWarmLoadReusesRepository() async throws {
  let fixture = makeFixture()

  try await fixture.wrapper.load(from: adaptiveRepository)
  await fixture.wrapper.releaseResources()
  await drainAdaptiveTasks()

  #expect(fixture.sleeper.requestedDurations == [.seconds(15)])
  try await fixture.wrapper.load(from: adaptiveRepository)
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])

  await fixture.wrapper.releaseResources()
  await fixture.wrapper.forceCold()
  fixture.sleeper.resumeAll()
}

@Test @MainActor
func healthyTwentyFourGiBReleaseSchedulesOneHundredTwentySeconds() async throws {
  let fixture = makeFixture(
    installedMemoryGiB: 24,
    activeProcessorCount: 10,
    reclaimableMemoryGiB: 18
  )

  try await fixture.wrapper.load(from: adaptiveRepository)
  await fixture.wrapper.releaseResources()
  await drainAdaptiveTasks()

  #expect(fixture.sleeper.requestedDurations == [.seconds(120)])
  await fixture.wrapper.forceCold()
  fixture.sleeper.resumeAll()
}

@Test @MainActor
func lowReclaimableMemoryReleasesImmediatelyWithoutRetentionTimer() async throws {
  let fixture = makeFixture(reclaimableMemoryGiB: 1)

  try await fixture.wrapper.load(from: adaptiveRepository)
  await fixture.wrapper.releaseResources()

  #expect(fixture.inference.releaseCount == 1)
  #expect(fixture.sleeper.requestedDurations.isEmpty)
}

@Test @MainActor
func reacquisitionCancelsOldGenerationAndLateTimerCannotUnloadActiveUse() async throws {
  let fixture = makeFixture()

  try await fixture.wrapper.load(from: adaptiveRepository)
  await fixture.wrapper.releaseResources()
  await drainAdaptiveTasks()
  #expect(fixture.sleeper.pendingCount == 1)

  try await fixture.wrapper.load(from: adaptiveRepository)
  fixture.sleeper.resume(at: 0)
  await drainAdaptiveTasks()

  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])
  #expect(fixture.inference.releaseCount == 0)

  await fixture.wrapper.releaseResources()
  await drainAdaptiveTasks()
  fixture.sleeper.resume(at: 1)
  await drainAdaptiveTasks()
  #expect(fixture.inference.releaseCount == 1)
}

@Test @MainActor
func retentionExpiryUnloadsExactlyOnce() async throws {
  let fixture = makeFixture()

  try await fixture.wrapper.load(from: adaptiveRepository)
  await fixture.wrapper.releaseResources()
  await drainAdaptiveTasks()
  fixture.sleeper.resume(at: 0)
  await drainAdaptiveTasks()

  await fixture.wrapper.releaseResources()
  #expect(fixture.inference.releaseCount == 1)
}

@Test @MainActor
func idleForceColdCancelsRetentionAndAwaitsColdRelease() async throws {
  let fixture = makeFixture()
  let releaseGate = AdaptiveGate()
  let completion = AdaptiveCompletionProbe()
  fixture.inference.releaseGate = releaseGate

  try await fixture.wrapper.load(from: adaptiveRepository)
  await fixture.wrapper.releaseResources()
  await drainAdaptiveTasks()
  #expect(fixture.inference.releaseCount == 0)

  let forceCold = Task { @MainActor in
    await fixture.wrapper.forceCold()
    completion.record()
  }
  await drainAdaptiveTasks()

  #expect(fixture.inference.releaseCount == 1)
  #expect(completion.count == 0)
  releaseGate.open()
  await forceCold.value

  #expect(completion.count == 1)
  fixture.sleeper.resumeAll()
}

@Test @MainActor
func activeForceColdWaitsForReleaseAndAllWaitersReturnCold() async throws {
  let fixture = makeFixture()
  let releaseGate = AdaptiveGate()
  let completion = AdaptiveCompletionProbe()
  fixture.inference.releaseGate = releaseGate

  try await fixture.wrapper.load(from: adaptiveRepository)
  let firstForceCold = Task { @MainActor in
    await fixture.wrapper.forceCold()
    completion.record()
  }
  let secondForceCold = Task { @MainActor in
    await fixture.wrapper.forceCold()
    completion.record()
  }
  await drainAdaptiveTasks()

  #expect(fixture.inference.releaseCount == 0)
  let release = Task { @MainActor in
    await fixture.wrapper.releaseResources()
  }
  await drainAdaptiveTasks()
  #expect(fixture.inference.releaseCount == 1)
  #expect(completion.count == 0)
  releaseGate.open()
  await release.value
  await firstForceCold.value
  await secondForceCold.value

  #expect(fixture.inference.releaseCount == 1)
  #expect(completion.count == 2)
}

@Test @MainActor
func forceColdDuringLoadWaitsForOuterReleaseBoundary() async throws {
  let fixture = makeFixture()
  let loadGate = AdaptiveGate()
  let completion = AdaptiveCompletionProbe()
  fixture.inference.loadGate = loadGate

  let loading = Task { @MainActor in
    try await fixture.wrapper.load(from: adaptiveRepository)
  }
  await drainAdaptiveTasks()
  let forceCold = Task { @MainActor in
    await fixture.wrapper.forceCold()
    completion.record()
  }
  await drainAdaptiveTasks()

  loadGate.open()
  try await loading.value

  #expect(fixture.inference.releaseCount == 0)
  #expect(completion.count == 0)
  await fixture.wrapper.releaseResources()
  await forceCold.value

  #expect(fixture.inference.releaseCount == 1)
  #expect(completion.count == 1)
}

@Test @MainActor
func forceColdDuringTranscriptionWaitsForOuterReleaseBoundary() async throws {
  let fixture = makeFixture()
  let transcribeGate = AdaptiveGate()
  let completion = AdaptiveCompletionProbe()
  fixture.inference.transcribeGate = transcribeGate

  try await fixture.wrapper.load(from: adaptiveRepository)
  let transcribing = Task { @MainActor in
    try await fixture.wrapper.transcribe([0.75])
  }
  await drainAdaptiveTasks()
  let forceCold = Task { @MainActor in
    await fixture.wrapper.forceCold()
    completion.record()
  }
  await drainAdaptiveTasks()

  transcribeGate.open()
  #expect(try await transcribing.value == "transcript")
  #expect(fixture.inference.releaseCount == 0)
  #expect(completion.count == 0)
  await fixture.wrapper.releaseResources()
  await forceCold.value

  #expect(fixture.inference.releaseCount == 1)
  #expect(completion.count == 1)
}

@Test @MainActor
func forceColdDuringRepositorySubstitutionAbortsRewarmBeforeReplacementLoad() async throws {
  let fixture = makeFixture()
  let releaseGate = AdaptiveGate()
  let completion = AdaptiveCompletionProbe()
  fixture.inference.releaseGate = releaseGate

  try await fixture.wrapper.load(from: adaptiveRepository)
  await fixture.wrapper.releaseResources()
  await drainAdaptiveTasks()

  let substitution = Task { @MainActor in
    do {
      try await fixture.wrapper.load(from: replacementRepository)
      return AdaptiveSubstitutionOutcome.succeeded
    } catch is CancellationError {
      return AdaptiveSubstitutionOutcome.cancellation
    } catch let error as DictationFailure where error == .unavailable {
      return AdaptiveSubstitutionOutcome.unavailable
    } catch {
      return AdaptiveSubstitutionOutcome.other
    }
  }
  await drainAdaptiveTasks()
  #expect(fixture.inference.events == ["load:parakeet-a", "release"])

  let forceCold = Task { @MainActor in
    await fixture.wrapper.forceCold()
    completion.record()
  }
  await drainAdaptiveTasks()
  releaseGate.open()

  let outcome = await substitution.value
  await forceCold.value
  #expect(outcome == .cancellation || outcome == .unavailable)
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])
  #expect(fixture.inference.releaseCount == 1)
  #expect(completion.count == 1)

  try await fixture.wrapper.load(from: replacementRepository)
  #expect(fixture.inference.loadedRepositories == [
    adaptiveRepository,
    replacementRepository,
  ])
  await fixture.wrapper.cancel()
  fixture.sleeper.resumeAll()
}

@Test @MainActor
func cancelDuringRepositorySubstitutionAbortsRewarmBeforeReplacementLoad() async throws {
  let fixture = makeFixture()
  let releaseGate = AdaptiveGate()
  let completion = AdaptiveCompletionProbe()
  fixture.inference.releaseGate = releaseGate

  try await fixture.wrapper.load(from: adaptiveRepository)
  await fixture.wrapper.releaseResources()
  await drainAdaptiveTasks()

  let substitution = Task { @MainActor in
    do {
      try await fixture.wrapper.load(from: replacementRepository)
      return AdaptiveSubstitutionOutcome.succeeded
    } catch is CancellationError {
      return AdaptiveSubstitutionOutcome.cancellation
    } catch let error as DictationFailure where error == .unavailable {
      return AdaptiveSubstitutionOutcome.unavailable
    } catch {
      return AdaptiveSubstitutionOutcome.other
    }
  }
  await drainAdaptiveTasks()
  #expect(fixture.inference.events == ["load:parakeet-a", "release"])

  let cancel = Task { @MainActor in
    await fixture.wrapper.cancel()
    completion.record()
  }
  await drainAdaptiveTasks()
  releaseGate.open()

  let outcome = await substitution.value
  await cancel.value
  #expect(outcome == .cancellation || outcome == .unavailable)
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])
  #expect(fixture.inference.cancelCount == 0)
  #expect(fixture.inference.releaseCount == 1)
  #expect(completion.count == 1)

  try await fixture.wrapper.load(from: replacementRepository)
  #expect(fixture.inference.loadedRepositories == [
    adaptiveRepository,
    replacementRepository,
  ])
  await fixture.wrapper.cancel()
  fixture.sleeper.resumeAll()
}

@Test @MainActor
func cancelPerformsOneCancelAndReleaseAndNextLoadStartsCold() async throws {
  let fixture = makeFixture()

  try await fixture.wrapper.load(from: adaptiveRepository)
  await fixture.wrapper.cancel()
  await fixture.wrapper.cancel()
  await fixture.wrapper.releaseResources()

  #expect(fixture.inference.cancelCount == 1)
  #expect(fixture.inference.releaseCount == 1)

  try await fixture.wrapper.load(from: adaptiveRepository)
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository, adaptiveRepository])
  await fixture.wrapper.cancel()
}

@Test @MainActor
func loadFailureReleasesBeforeRethrowingExactError() async {
  let fixture = makeFixture()
  fixture.inference.loadError = .load

  await #expect(throws: AdaptiveInferenceTestError.load) {
    try await fixture.wrapper.load(from: adaptiveRepository)
  }

  #expect(fixture.inference.events == ["load:parakeet-a", "release"])
}

@Test @MainActor
func transcribeFailureReleasesBeforeRethrowingExactError() async throws {
  let fixture = makeFixture()
  fixture.inference.transcribeError = .transcribe
  try await fixture.wrapper.load(from: adaptiveRepository)

  await #expect(throws: AdaptiveInferenceTestError.transcribe) {
    try await fixture.wrapper.transcribe([0.25])
  }

  #expect(fixture.inference.events == ["load:parakeet-a", "transcribe", "release"])
}

@Test @MainActor
func repositorySubstitutionReleasesOldRepositoryBeforeLoadingNewOne() async throws {
  let fixture = makeFixture()

  try await fixture.wrapper.load(from: adaptiveRepository)
  await fixture.wrapper.releaseResources()
  await drainAdaptiveTasks()
  try await fixture.wrapper.load(from: replacementRepository)

  #expect(fixture.inference.events == [
    "load:parakeet-a",
    "release",
    "load:parakeet-b",
  ])
  await fixture.wrapper.cancel()
  fixture.sleeper.resumeAll()
}

@Test @MainActor
func repeatedReleaseDoesNotExtendTimerOrDoubleRelease() async throws {
  let fixture = makeFixture()
  defer { fixture.sleeper.finish() }

  try await fixture.wrapper.load(from: adaptiveRepository)
  await fixture.wrapper.releaseResources()
  await fixture.wrapper.releaseResources()
  let clock = ContinuousClock()
  let timerDeadline = clock.now.advanced(by: .seconds(2))
  while fixture.sleeper.pendingCount != 1, clock.now < timerDeadline {
    try Task.checkCancellation()
    let remaining = clock.now.duration(to: timerDeadline)
    try await Task.sleep(for: min(.milliseconds(1), remaining))
  }
  try #require(
    fixture.sleeper.pendingCount == 1,
    "Timed out waiting for retention timer registration"
  )
  #expect(fixture.sleeper.requestedDurations == [.seconds(15)])
  #expect(fixture.inference.releaseCount == 0)

  fixture.sleeper.resume(at: 0)
  let releaseDeadline = clock.now.advanced(by: .seconds(2))
  while fixture.inference.completedReleaseCount == 0, clock.now < releaseDeadline {
    try Task.checkCancellation()
    let remaining = clock.now.duration(to: releaseDeadline)
    try await Task.sleep(for: min(.milliseconds(1), remaining))
  }
  try #require(
    fixture.inference.completedReleaseCount > 0,
    "Timed out waiting for backend release completion"
  )
  await fixture.wrapper.releaseResources()

  #expect(fixture.inference.releaseCount == 1)
  #expect(fixture.sleeper.requestedDurations == [.seconds(15)])
}

@Test @MainActor
func overlappingLoadsFailClosedWithoutStartingSecondUnderlyingLoad() async throws {
  let fixture = makeFixture()
  let gate = AdaptiveGate()
  fixture.inference.loadGate = gate

  let firstLoad = Task { @MainActor in
    try await fixture.wrapper.load(from: adaptiveRepository)
  }
  await drainAdaptiveTasks()

  await #expect(throws: DictationFailure.unavailable) {
    try await fixture.wrapper.load(from: replacementRepository)
  }
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])

  gate.open()
  try await firstLoad.value
  await fixture.wrapper.cancel()
}

@Test @MainActor
func transcribeRequiresAnActiveLoadedUse() async {
  let fixture = makeFixture()

  await #expect(throws: DictationFailure.unavailable) {
    try await fixture.wrapper.transcribe([0.5])
  }

  #expect(fixture.inference.transcribedSamples.isEmpty)
}

@Test @MainActor
func dictationDiagnosticsAdaptiveLoadDispositionIsColdWarmOrUnavailableFromObservedState() async throws {
  let fixture = makeFixture()

  #expect(fixture.wrapper.loadDisposition(for: adaptiveRepository) == .cold)
  try await fixture.wrapper.load(from: adaptiveRepository)
  #expect(fixture.wrapper.loadDisposition(for: adaptiveRepository) == nil)
  await fixture.wrapper.releaseResources()
  #expect(fixture.wrapper.loadDisposition(for: adaptiveRepository) == .warm)
  #expect(fixture.wrapper.loadDisposition(for: replacementRepository) == .cold)

  await fixture.wrapper.forceCold()
  fixture.sleeper.resumeAll()
}

@Test(.timeLimit(.minutes(1))) @MainActor
func abandonedCaptureLoadKeepsCompilingAndParksTheModelUnderRetention() async throws {
  let fixture = makeFixture()
  let loadGate = AdaptiveGate()
  fixture.inference.loadGate = loadGate

  let capture = Task { @MainActor in
    try await fixture.wrapper.load(from: adaptiveRepository)
  }
  while fixture.inference.loadedRepositories.isEmpty { await Task.yield() }
  capture.cancel()
  await fixture.wrapper.abandonPendingLoad()
  #expect(fixture.inference.cancelCount == 0)

  loadGate.open()
  await #expect(throws: CancellationError.self) { try await capture.value }
  await drainAdaptiveTasks()

  #expect(fixture.inference.cancelCount == 0)
  #expect(fixture.inference.releaseCount == 0)
  #expect(fixture.sleeper.requestedDurations == [.seconds(15)])
  #expect(fixture.wrapper.loadDisposition(for: adaptiveRepository) == .warm)

  try await fixture.wrapper.load(from: adaptiveRepository)
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])
  await fixture.wrapper.releaseResources()
  await fixture.wrapper.forceCold()
  fixture.sleeper.finish()
}

@Test(.timeLimit(.minutes(1))) @MainActor
func laterPressJoinsAnAbandonedLoadInsteadOfStartingAnotherCompile() async throws {
  let fixture = makeFixture()
  let loadGate = AdaptiveGate()
  fixture.inference.loadGate = loadGate

  let first = Task { @MainActor in
    try await fixture.wrapper.load(from: adaptiveRepository)
  }
  while fixture.inference.loadedRepositories.isEmpty { await Task.yield() }
  first.cancel()
  await fixture.wrapper.abandonPendingLoad()

  let second = Task { @MainActor in
    try await fixture.wrapper.load(from: adaptiveRepository)
    return try await fixture.wrapper.transcribe([0.5])
  }
  await drainAdaptiveTasks()
  loadGate.open()

  #expect(try await second.value == "transcript")
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])
  #expect(fixture.inference.cancelCount == 0)
  _ = await first.result
  await fixture.wrapper.releaseResources()
  await fixture.wrapper.forceCold()
  fixture.sleeper.finish()
}

@Test(.timeLimit(.minutes(1))) @MainActor
func joinedPressReceivesTheSharedLoadFailureAfterARetiredPressAbandonsIt() async {
  let fixture = makeFixture()
  let loadGate = AdaptiveGate()
  fixture.inference.loadGate = loadGate
  fixture.inference.loadError = .load

  let retired = Task { @MainActor in
    try await fixture.wrapper.load(from: adaptiveRepository)
  }
  while fixture.inference.loadedRepositories.isEmpty { await Task.yield() }
  retired.cancel()
  await fixture.wrapper.abandonPendingLoad()

  let joined = Task { @MainActor in
    try await fixture.wrapper.load(from: adaptiveRepository)
  }
  await drainAdaptiveTasks()
  loadGate.open()

  await #expect(throws: CancellationError.self) { try await retired.value }
  await #expect(throws: AdaptiveInferenceTestError.load) { try await joined.value }
  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])
  #expect(fixture.wrapper.loadDisposition(for: adaptiveRepository) == .cold)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func zeroRetentionPrewarmRunsOnlyToSpecializeAnUnrecordedModel() async {
  let fixture = makeFixture(reclaimableMemoryGiB: 1)

  fixture.wrapper.prepareInBackground(from: adaptiveRepository)
  await drainAdaptiveTasks()
  #expect(fixture.inference.loadedRepositories.isEmpty)

  fixture.wrapper.prepareInBackground(from: adaptiveRepository, specializeWithoutRetention: true)
  while fixture.inference.releaseCount == 0 { await Task.yield() }
  await drainAdaptiveTasks()

  #expect(fixture.inference.loadedRepositories == [adaptiveRepository])
  #expect(fixture.inference.releaseCount == 1)
  #expect(fixture.sleeper.requestedDurations.isEmpty)
  #expect(fixture.wrapper.loadDisposition(for: adaptiveRepository) == .cold)
}

@Test @MainActor
func completedLoadsReportTheirRepositoryForTheSpecializationRecord() async throws {
  let inference = AdaptiveInferenceProbe()
  var completed: [URL] = []
  let profile = DictationResourceProfile(installedMemoryBytes: 8 * gib, activeProcessorCount: 8)
  let wrapper = AdaptiveEnhancedSpeechInference(
    inference: inference,
    profile: profile,
    policy: .policy(memoryBytes: profile.installedMemoryBytes),
    snapshot: { DictationResourceSnapshot(reclaimableMemoryBytes: 6 * gib) },
    sleeper: { _ in throw CancellationError() },
    loadCompleted: { url, _ in completed.append(url) }
  )

  try await wrapper.load(from: adaptiveRepository)
  #expect(completed == [adaptiveRepository])

  await wrapper.releaseResources()
  await wrapper.forceCold()
  inference.loadError = .load
  await #expect(throws: AdaptiveInferenceTestError.load) {
    try await wrapper.load(from: replacementRepository)
  }
  #expect(completed == [adaptiveRepository])
}
#endif
