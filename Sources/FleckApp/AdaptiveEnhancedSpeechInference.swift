#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
import Foundation

@MainActor
final class AdaptiveEnhancedSpeechInference: EnhancedSpeechInferring {
  private enum Phase {
    case idle
    case loading
    case active
    case transcribing
    case releasing
  }

  private let inference: any EnhancedSpeechInferring
  private let profile: DictationResourceProfile
  private let policy: DictationRuntimePolicy
  private let snapshot: @MainActor () -> DictationResourceSnapshot
  private let sleeper: @MainActor (Duration) async throws -> Void
  private let loadCompleted: @MainActor (URL, Duration) -> Void
  private let pendingReplayStateChanged: @MainActor () -> Void

  private var phase: Phase = .idle
  private var isLoaded = false
  private var loadedRepositoryURL: URL?
  private var pendingForceCold = false
  private var preparationTask: Task<(any Error)?, Never>?
  private var preparationClaimed = false
  private var preparedRepositoryURL: URL?
  private var retentionTask: Task<Void, Never>?
  private var generation: UInt64 = 0
  private var coldRequestGeneration: UInt64 = 0
  private var coldWaiters: [CheckedContinuation<Void, Never>] = []
  private var notifyReplayAfterColdRelease = false
  private var holdsModelForPendingReplay = false

  private static let pendingReplayHold: Duration = .seconds(60)

  init(
    inference: any EnhancedSpeechInferring,
    profile: DictationResourceProfile,
    policy: DictationRuntimePolicy,
    snapshot: @escaping @MainActor () -> DictationResourceSnapshot,
    sleeper: @escaping @MainActor (Duration) async throws -> Void = { duration in
      try await Task.sleep(for: duration)
    },
    loadCompleted: @escaping @MainActor (URL, Duration) -> Void = { _, _ in },
    pendingReplayStateChanged: @escaping @MainActor () -> Void = {}
  ) {
    self.inference = inference
    self.profile = profile
    self.policy = policy
    self.snapshot = snapshot
    self.sleeper = sleeper
    self.loadCompleted = loadCompleted
    self.pendingReplayStateChanged = pendingReplayStateChanged
  }

  func canReplayResidentModel(from repositoryURL: URL) -> Bool {
    phase == .idle && isLoaded && loadedRepositoryURL == repositoryURL && !pendingForceCold
  }

  func prepareForPendingReplay(from repositoryURL: URL) {
    guard snapshot().memoryPressure != .critical else { return }
    if phase == .releasing {
      notifyReplayAfterColdRelease = true
      return
    }
    if preparationTask != nil, preparedRepositoryURL == repositoryURL, !preparationClaimed {
      holdsModelForPendingReplay = true
      return
    }
    guard preparationTask == nil, phase == .idle, !pendingForceCold,
      !(isLoaded && loadedRepositoryURL == repositoryURL),
      !Task.isCancelled
    else { return }
    holdsModelForPendingReplay = true
    startPreparation(from: repositoryURL, priority: .userInitiated, requiresHeadroom: false)
  }

  func residentReplayInference() -> any EnhancedSpeechInferring {
    ResidentReplay(owner: self)
  }

  private func claimResidentModel(from repositoryURL: URL) throws {
    guard canReplayResidentModel(from: repositoryURL) else { throw DictationFailure.unavailable }
    holdsModelForPendingReplay = false
    invalidateRetention()
    phase = .active
  }

  @MainActor
  private final class ResidentReplay: EnhancedSpeechInferring {
    let owner: AdaptiveEnhancedSpeechInference
    var claimed = false

    init(owner: AdaptiveEnhancedSpeechInference) { self.owner = owner }

    func loadDisposition(for repositoryURL: URL) -> DictationRuntimeMeasurements.LoadDisposition? {
      owner.canReplayResidentModel(from: repositoryURL) ? .warm : nil
    }

    func load(from repositoryURL: URL) async throws {
      try owner.claimResidentModel(from: repositoryURL)
      claimed = true
    }

    func transcribe(_ samples: [Float]) async throws -> String {
      guard claimed else { throw DictationFailure.unavailable }
      return try await owner.transcribe(samples)
    }

    func transcribeWithTimings(_ samples: [Float]) async throws -> EnhancedWindowTranscription {
      guard claimed else { throw DictationFailure.unavailable }
      return try await owner.transcribeWithTimings(samples)
    }

    func cancel() async {
      guard claimed else { return }
      claimed = false
      await owner.cancel()
    }

    func releaseResources() async {
      guard claimed else { return }
      claimed = false
      await owner.releaseResources()
    }

    func abandonPendingLoad() async { await releaseResources() }
  }

  func loadDisposition(for repositoryURL: URL) -> DictationRuntimeMeasurements.LoadDisposition? {
    guard phase == .idle else { return nil }
    if isLoaded, loadedRepositoryURL == repositoryURL { return .warm }
    return .cold
  }

  func load(from repositoryURL: URL) async throws {
    if preparationTask == nil, phase == .idle,
      !(isLoaded && loadedRepositoryURL == repositoryURL) {
      startPreparation(from: repositoryURL, priority: .userInitiated, requiresHeadroom: false)
    }
    if let preparationTask {
      guard !preparationClaimed else { throw DictationFailure.unavailable }
      let claimsPreparation = preparedRepositoryURL == repositoryURL && !preparationTask.isCancelled
      preparationClaimed = claimsPreparation
      if claimsPreparation { holdsModelForPendingReplay = false }
      let preparationFailure = await preparationTask.value
      try Task.checkCancellation()
      if claimsPreparation, let preparationFailure {
        throw preparationFailure
      }
      if claimsPreparation, phase == .active, loadedRepositoryURL == repositoryURL {
        return
      }
    }
    try await loadExclusively(from: repositoryURL)
  }

  func prepareInBackground(from repositoryURL: URL, specializeWithoutRetention: Bool = false) {
    guard preparationTask == nil, phase == .idle,
      preparedRepositoryURL != repositoryURL,
      allowsBackgroundPreparation(specializeWithoutRetention: specializeWithoutRetention)
    else { return }
    startPreparation(
      from: repositoryURL,
      priority: .utility,
      requiresHeadroom: true,
      specializeWithoutRetention: specializeWithoutRetention
    )
  }

  private func allowsBackgroundPreparation(specializeWithoutRetention: Bool) -> Bool {
    let current = snapshot()
    if policy.parakeetRetention(profile: profile, snapshot: current) > .zero { return true }
    return specializeWithoutRetention && policy.allowsSpecializationPrewarm(snapshot: current)
  }

  private func startPreparation(
    from repositoryURL: URL,
    priority: TaskPriority,
    requiresHeadroom: Bool,
    specializeWithoutRetention: Bool = false
  ) {
    preparedRepositoryURL = repositoryURL
    preparationTask = Task(priority: priority) { @MainActor [weak self] in
      guard let self else { return CancellationError() }
      var didPrepare = false
      defer {
        if !didPrepare {
          self.preparedRepositoryURL = nil
          self.holdsModelForPendingReplay = false
        }
        self.preparationTask = nil
        self.preparationClaimed = false
      }
      guard !Task.isCancelled,
        !requiresHeadroom
          || self.allowsBackgroundPreparation(specializeWithoutRetention: specializeWithoutRetention)
      else { return CancellationError() }
      do {
        try await self.loadExclusively(from: repositoryURL)
        didPrepare = true
        if !self.preparationClaimed {
          await self.releaseResources()
        }
        return nil
      } catch {
        return error
      }
    }
  }

  private func loadExclusively(from repositoryURL: URL) async throws {
    guard phase == .idle else {
      throw DictationFailure.unavailable
    }

    if isLoaded {
      guard loadedRepositoryURL != repositoryURL else {
        invalidateRetention()
        phase = .active
        return
      }
      let substitutionRequestGeneration = coldRequestGeneration
      await beginColdRelease(cancelUnderlying: false)
      guard coldRequestGeneration == substitutionRequestGeneration else {
        throw CancellationError()
      }
    }

    phase = .loading
    generation &+= 1
    let loadGeneration = generation
    let loadStartedAt = ContinuousClock.now
    do {
      try await inference.load(from: repositoryURL)
      guard phase == .loading, generation == loadGeneration else {
        throw CancellationError()
      }
      isLoaded = true
      loadedRepositoryURL = repositoryURL
      preparedRepositoryURL = repositoryURL
      phase = .active
      loadCompleted(repositoryURL, loadStartedAt.duration(to: .now))
    } catch {
      if phase == .loading, generation == loadGeneration {
        await beginColdRelease(cancelUnderlying: false)
      }
      throw error
    }
  }

  func transcribe(_ samples: [Float]) async throws -> String {
    try await perform { try await $0.transcribe(samples) }
  }

  func transcribeWithTimings(_ samples: [Float]) async throws -> EnhancedWindowTranscription {
    try await perform { try await $0.transcribeWithTimings(samples) }
  }

  private func perform<Result: Sendable>(
    _ operation: @MainActor (any EnhancedSpeechInferring) async throws -> Result
  ) async throws -> Result {
    guard phase == .active, isLoaded else {
      throw DictationFailure.unavailable
    }

    phase = .transcribing
    let transcriptionGeneration = generation
    do {
      let result = try await operation(inference)
      guard
        phase == .transcribing,
        isLoaded,
        generation == transcriptionGeneration
      else {
        throw CancellationError()
      }
      phase = .active
      return result
    } catch {
      if phase == .transcribing, generation == transcriptionGeneration {
        await beginColdRelease(cancelUnderlying: false)
      }
      throw error
    }
  }

  func cancel() async {
    preparationTask?.cancel()
    guard phase != .idle || isLoaded else { return }
    coldRequestGeneration &+= 1
    switch phase {
    case .loading, .active, .transcribing:
      await beginColdRelease(cancelUnderlying: true)
    case .idle where isLoaded:
      await beginColdRelease(cancelUnderlying: true)
    case .releasing:
      await waitForCold()
    case .idle:
      break
    }
  }

  func abandonPendingLoad() async {
    if preparationTask != nil {
      preparationClaimed = false
      return
    }
    switch phase {
    case .active:
      await releaseResources()
    case .idle, .releasing:
      return
    case .loading, .transcribing:
      await cancel()
    }
  }

  func releaseResources() async {
    switch phase {
    case .active:
      phase = .idle
      let retention = policy.parakeetRetention(
        profile: profile,
        snapshot: snapshot()
      )
      let hold = holdsModelForPendingReplay ? Self.pendingReplayHold : .zero
      if pendingForceCold || (retention == .zero && hold == .zero) {
        await beginColdRelease(cancelUnderlying: false)
      } else {
        generation &+= 1
        scheduleRetention(max(retention, hold), generation: generation)
        pendingReplayStateChanged()
      }
    case .releasing:
      await waitForCold()
    case .idle, .loading, .transcribing:
      return
    }
  }

  func forceCold() async {
    if let preparationTask {
      if !preparationClaimed {
        await cancel()
        _ = await preparationTask.value
        return
      }
      if phase == .idle {
        preparationTask.cancel()
      }
    }
    switch phase {
    case .idle where isLoaded:
      coldRequestGeneration &+= 1
      invalidateRetention()
      await beginColdRelease(cancelUnderlying: false)
    case .loading, .active, .transcribing:
      coldRequestGeneration &+= 1
      pendingForceCold = true
      await waitForCold()
    case .releasing:
      coldRequestGeneration &+= 1
      await waitForCold()
    case .idle:
      return
    }
  }

  private func scheduleRetention(_ duration: Duration, generation: UInt64) {
    let sleeper = sleeper
    retentionTask = Task { @MainActor [weak self] in
      do {
        try await sleeper(duration)
      } catch {
        return
      }
      guard !Task.isCancelled, let self else { return }
      guard
        self.phase == .idle,
        self.isLoaded,
        self.generation == generation
      else {
        return
      }
      await self.beginColdRelease(cancelUnderlying: false)
    }
  }

  private func invalidateRetention() {
    generation &+= 1
    retentionTask?.cancel()
    retentionTask = nil
  }

  private func beginColdRelease(cancelUnderlying: Bool) async {
    guard phase != .releasing else {
      await waitForCold()
      return
    }
    guard isLoaded || phase == .loading else {
      pendingForceCold = false
      resumeColdWaiters()
      return
    }

    invalidateRetention()
    phase = .releasing
    isLoaded = false
    loadedRepositoryURL = nil
    holdsModelForPendingReplay = false
    if cancelUnderlying {
      await inference.cancel()
    }
    await inference.releaseResources()
    phase = .idle
    pendingForceCold = false
    resumeColdWaiters()
    if notifyReplayAfterColdRelease {
      notifyReplayAfterColdRelease = false
      pendingReplayStateChanged()
    }
  }

  private func waitForCold() async {
    guard phase != .idle || isLoaded else { return }
    await withCheckedContinuation { continuation in
      coldWaiters.append(continuation)
    }
  }

  private func resumeColdWaiters() {
    let waiters = coldWaiters
    coldWaiters.removeAll()
    for waiter in waiters {
      waiter.resume()
    }
  }
}
#endif
