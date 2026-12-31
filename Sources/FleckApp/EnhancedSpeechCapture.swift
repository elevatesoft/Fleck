#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
  @preconcurrency import AVFAudio
  import AppKit
  import FleckEnhancedCandidateDependencies
  import Foundation
  import FleckCore

  struct EnhancedAudioConfiguration: Equatable {
    let sampleRate: Double
    let channelCount: Int
    let isFloat32: Bool

    static let inference = Self(
      sampleRate: 16_000,
      channelCount: 1,
      isFloat32: true
    )
  }

  @MainActor
  protocol EnhancedSpeechInferring: AnyObject, Sendable {
    func loadDisposition(for repositoryURL: URL) -> DictationRuntimeMeasurements.LoadDisposition?
    func load(from repositoryURL: URL) async throws
    func transcribe(_ samples: [Float]) async throws -> String
    func transcribeWithTimings(_ samples: [Float]) async throws -> EnhancedWindowTranscription
    func cancel() async
    func releaseResources() async
    func abandonPendingLoad() async
  }

  @MainActor
  protocol EnhancedAudioCapturing: AnyObject {
    var firstInputBufferAt: ContinuousClock.Instant? { get }
    func selectMicrophone(savedUID: String?) -> MicrophoneSelection
    func start(level: @escaping @MainActor (Float) -> Void) throws
    func start(
      level: @escaping @MainActor (Float) -> Void,
      failure: @escaping @MainActor (Error) -> Void
    ) throws
    func stopAndTakeSamples() throws -> [Float]
    var recordedSampleCount: Int { get }
    func copySamples(in range: Range<Int>) -> [Float]?
    func cancel()
    func releaseResources()
  }

  extension EnhancedAudioCapturing {
    var firstInputBufferAt: ContinuousClock.Instant? { nil }

    var recordedSampleCount: Int { 0 }

    func copySamples(in range: Range<Int>) -> [Float]? {
      _ = range
      return nil
    }

    func selectMicrophone(savedUID _: String?) -> MicrophoneSelection {
      .automatic
    }

    func start(
      level: @escaping @MainActor (Float) -> Void,
      failure _: @escaping @MainActor (Error) -> Void
    ) throws {
      try start(level: level)
    }
  }

  enum EnhancedSpeechCaptureError: Error, Equatable, LocalizedError {
    case missingInput
    case sampleLimitExceeded

    var errorDescription: String? {
      switch self {
      case .missingInput:
        "No usable microphone input is available."
      case .sampleLimitExceeded:
        "Enhanced dictation exceeded the thirty-minute recording limit."
      }
    }
  }

  extension EnhancedSpeechInferring {
    func abandonPendingLoad() async {
      await cancel()
      await releaseResources()
    }

    func loadDisposition(for repositoryURL: URL) -> DictationRuntimeMeasurements.LoadDisposition? {
      _ = repositoryURL
      return nil
    }

    func transcribeWithTimings(_ samples: [Float]) async throws -> EnhancedWindowTranscription {
      EnhancedWindowTranscription(text: try await transcribe(samples), words: nil)
    }
  }

  @MainActor
  final class EnhancedSpeechCapture: SpeechEngine {
    let kind: DictationSpeechEngine = .enhancedLocal

    static var isFluidAudioOffline: Bool {
      ModelHub.offlineMode
    }

    @MainActor
    private final class Resources {
      let inference: any EnhancedSpeechInferring
      let repositoryURL: URL
      var failureCallback: (@MainActor (Error) -> Void)?
      var permissionTask: Task<DictationPermissionResult, Never>?
      var audio: (any EnhancedAudioCapturing)?
      var loadTask: Task<Void, Never>?
      var transcriptionTask: Task<String, Error>?
      var windowTask: Task<Void, Never>?
      var releaseTask: Task<Void, Never>?
      var failure: Error?
      var frozenSamples: [Float]?
      var modelReady = false
      var modelLoadFailed = false
      var modelRetired = false
      var useAppleFallback = false
      var audioStopped = false
      var cancelRequested = false
      var inferenceCancellationRequested = false
      var backgroundDecodingStopped = false
      var retryCount = 0
      var retryUnavailable = false
      var releaseCompleted = false
      var retryInferenceActive = false
      var session: EnhancedWindowSession
      var measurements = DictationRuntimeMeasurements.empty

      init(
        inference: any EnhancedSpeechInferring,
        repositoryURL: URL,
        policy: EnhancedAudioWindowPolicy,
        failure: @escaping @MainActor (Error) -> Void
      ) {
        self.inference = inference
        self.repositoryURL = repositoryURL
        session = EnhancedWindowSession(policy: policy)
        failureCallback = failure
      }
    }

    private let verifiedLoadState: @MainActor () -> EnhancedModelVerifiedLoadState
    private let requestPermission: @MainActor (
      DictationSpeechEngine
    ) async -> DictationPermissionResult
    private let microphoneUID: String?
    private let microphoneSelectionChanged: @MainActor (MicrophoneSelection) -> Void
    private let makeInference: @MainActor () -> any EnhancedSpeechInferring
    private let makeAudio: @MainActor (
      EnhancedAudioConfiguration
    ) throws -> any EnhancedAudioCapturing
    private let markRepairRequired: @MainActor (String, URL) -> Void
    private let recommendStandard: @MainActor () -> Void
    private let startupNow: @Sendable () -> ContinuousClock.Instant
    private let readinessTimeout: Duration
    private let appleFallbackReadinessBound: Duration
    private let replayWithApple: @MainActor ([Float], Int) async throws -> String?
    private let canReplayWithApple: @MainActor (Int, Int) -> Bool
    private let defersColdRecording: Bool
    private let windowPolicy: EnhancedAudioWindowPolicy
    private let windowPartial: @MainActor (EnhancedWindowPartial) -> Void

    private var resources: Resources?
    private var latestMeasurements = DictationRuntimeMeasurements.empty
    private(set) var fallbackRecognitionDuration: Duration = .zero
    private(set) var latestWindowReport: EnhancedWindowTranscriptReport?
    private var recognitionRetry: DictationRecognitionRetry?
    var allowsRetainedRetry = false
    var isUsingStoredAudio = false
    var checkpointColdRecording: (@MainActor (UntranscribedDictationRecording) async -> Bool)?
    var requiresCheckpoint: (@MainActor () -> Bool)?
    var shouldDeferRecording: (@MainActor () async -> Bool)?

    func checkpointForQuit() async {
      guard let checkpointColdRecording, let samples = resources?.frozenSamples, !samples.isEmpty
      else { return }
      _ = await checkpointColdRecording(
        UntranscribedDictationRecording(
          samples: samples, sampleRate: Int(EnhancedAudioConfiguration.inference.sampleRate)))
    }

    func takeRecognitionRetry() -> DictationRecognitionRetry? {
      if recognitionRetry == nil, let resources {
        retainRecognitionRetry(from: resources)
      }
      defer { recognitionRetry = nil }
      return recognitionRetry
    }

    private func retainRecognitionRetry(from candidate: Resources) {
      guard allowsRetainedRetry, recoverableWindowDraft == nil,
        recognitionRetry == nil, !candidate.retryUnavailable, !candidate.modelRetired,
        let samples = candidate.frozenSamples,
        !samples.isEmpty, !candidate.cancelRequested
      else { return }
      candidate.retryUnavailable = true
      let retryAudio = DictationAudioRetry(samples: samples)
      let repositoryURL = candidate.repositoryURL
      let verifiedLoadState = verifiedLoadState
      let makeInference = makeInference
      recognitionRetry = DictationRecognitionRetry(
        audio: retryAudio,
        isReady: { candidate.releaseCompleted }
      ) { [candidate] audio in
        try Task.checkCancellation()
        guard case .ready(let currentURL) = verifiedLoadState(), currentURL == repositoryURL,
          let samples = audio.take()
        else { return nil }
        let inference = makeInference()
        candidate.retryInferenceActive = true
        defer { candidate.retryInferenceActive = false }
        return try await withTaskCancellationHandler {
          let text: String
          do {
            try await inference.load(from: repositoryURL)
            try Task.checkCancellation()
            text = try await inference.transcribe(samples)
          } catch {
            await inference.releaseResources()
            throw error
          }
          await inference.releaseResources()
          try Task.checkCancellation()
          return text.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        } onCancel: {
          Task { @MainActor in
            guard candidate.retryInferenceActive else { return }
            await inference.cancel()
          }
        }
      }
    }

    var recoverableWindowDraft: String? {
      latestWindowReport?.recoverableText ?? resources?.session.transcript.nilIfEmpty
    }

    var hasActiveResources: Bool {
      resources != nil
    }

    var runtimeMeasurements: DictationRuntimeMeasurements {
      guard let resources else { return latestMeasurements }
      return snapshot(resources)
    }

    init(
      verifiedLoadState: @escaping @MainActor () -> EnhancedModelVerifiedLoadState,
      requestPermission: @escaping @MainActor (
        DictationSpeechEngine
      ) async -> DictationPermissionResult = { _ in .granted },
      microphoneUID: String? = nil,
      microphoneSelectionChanged: @escaping @MainActor (MicrophoneSelection) -> Void = { _ in },
      makeInference: @escaping @MainActor () -> any EnhancedSpeechInferring = {
        FluidEnhancedSpeechInference()
      },
      makeAudio: @escaping @MainActor (
        EnhancedAudioConfiguration
      ) throws -> any EnhancedAudioCapturing = {
        try EnhancedSystemAudioCapture(configuration: $0)
      },
      markRepairRequired: @escaping @MainActor (String, URL) -> Void = { _, _ in },
      recommendStandard: @escaping @MainActor () -> Void = {},
      startupNow: @escaping @Sendable () -> ContinuousClock.Instant = {
        ContinuousClock().now
      },
      readinessTimeout: Duration = .seconds(45),
      appleFallbackReadinessBound: Duration = .milliseconds(1_500),
      replayWithApple: @escaping @MainActor ([Float], Int) async throws -> String? = { _, _ in nil },
      canReplayWithApple: @escaping @MainActor (Int, Int) -> Bool = { _, _ in false },
      defersColdRecording: Bool = false,
      windowPolicy: EnhancedAudioWindowPolicy = .default,
      windowPartial: @escaping @MainActor (EnhancedWindowPartial) -> Void = { _ in }
    ) {
      ModelHub.offlineMode = true
      self.verifiedLoadState = verifiedLoadState
      self.requestPermission = requestPermission
      self.microphoneUID = microphoneUID
      self.microphoneSelectionChanged = microphoneSelectionChanged
      self.makeInference = makeInference
      self.makeAudio = makeAudio
      self.markRepairRequired = markRepairRequired
      self.recommendStandard = recommendStandard
      self.startupNow = startupNow
      self.readinessTimeout = readinessTimeout
      self.appleFallbackReadinessBound = appleFallbackReadinessBound
      self.replayWithApple = replayWithApple
      self.canReplayWithApple = canReplayWithApple
      self.defersColdRecording = defersColdRecording
      self.windowPolicy = windowPolicy
      self.windowPartial = windowPartial
    }

    convenience init(
      modelManager: EnhancedModelManager,
      permissions: DictationPermissionController = .init(),
      microphoneUID: String? = nil,
      microphoneSelectionChanged: @escaping @MainActor (MicrophoneSelection) -> Void = { _ in },
      makeInference: @escaping @MainActor () -> any EnhancedSpeechInferring = {
        FluidEnhancedSpeechInference()
      },
      makeAudio: @escaping @MainActor (
        EnhancedAudioConfiguration
      ) throws -> any EnhancedAudioCapturing = {
        try EnhancedSystemAudioCapture(configuration: $0)
      },
      recommendStandard: @escaping @MainActor () -> Void = {},
      replayWithApple: @escaping @MainActor ([Float], Int) async throws -> String? = { _, _ in nil },
      canReplayWithApple: @escaping @MainActor (Int, Int) -> Bool = { _, _ in false },
      defersColdRecording: Bool = false,
      windowPolicy: EnhancedAudioWindowPolicy = .default,
      windowPartial: @escaping @MainActor (EnhancedWindowPartial) -> Void = { _ in }
    ) {
      self.init(
        verifiedLoadState: { [weak modelManager] in
          modelManager?.verifiedLoadState ?? .unavailable
        },
        requestPermission: { engine in
          await permissions.requestAccess(for: engine, after: .toolbarMicrophone)
        },
        microphoneUID: microphoneUID,
        microphoneSelectionChanged: microphoneSelectionChanged,
        makeInference: makeInference,
        makeAudio: makeAudio,
        markRepairRequired: { [weak modelManager] message, repositoryURL in
          modelManager?.markInferenceLoadFailure(
            message: message,
            failedRepositoryURL: repositoryURL
          )
        },
        recommendStandard: recommendStandard,
        replayWithApple: replayWithApple,
        canReplayWithApple: canReplayWithApple,
        defersColdRecording: defersColdRecording,
        windowPolicy: windowPolicy,
        windowPartial: windowPartial
      )
    }

    func start(
      provisional: @escaping @MainActor (String) -> Void,
      level: @escaping @MainActor (Float) -> Void
    ) async throws {
      try await start(provisional: provisional, level: level, failure: { _ in })
    }

    func start(
      provisional _: @escaping @MainActor (String) -> Void,
      level: @escaping @MainActor (Float) -> Void,
      failure: @escaping @MainActor (Error) -> Void
    ) async throws {
      guard !hasActiveResources else {
        throw DictationFailure.unavailable
      }
      latestMeasurements = .empty
      fallbackRecognitionDuration = .zero
      latestWindowReport = nil
      recognitionRetry?.audio.discard()
      recognitionRetry = nil
      ModelHub.offlineMode = true
      guard case .ready(let repositoryURL) = verifiedLoadState() else {
        latestMeasurements = latestMeasurements
          .recording(outcome: .failed)
          .recording(failure: .modelUnavailable)
        recommendStandard()
        throw DictationFailure.unavailable
      }

      let candidate = Resources(
        inference: makeInference(),
        repositoryURL: repositoryURL,
        policy: windowPolicy,
        failure: failure
      )
      resources = candidate
      let permissionTask = Task { @MainActor [requestPermission] in
        await requestPermission(.enhancedLocal)
      }
      candidate.permissionTask = permissionTask
      let permission = await permissionTask.value
      guard resources === candidate, !candidate.cancelRequested, !Task.isCancelled else {
        await release(candidate, cancelling: true)
        throw CancellationError()
      }
      guard case .granted = permission else {
        candidate.measurements = candidate.measurements
          .recording(outcome: .failed)
          .recording(failure: .permissionDenied)
        await release(candidate, cancelling: false)
        throw DictationFailure.permissionDenied
      }
      guard
        case .ready(let currentRepositoryURL) = verifiedLoadState(),
        currentRepositoryURL == repositoryURL
      else {
        candidate.measurements = candidate.measurements
          .recording(outcome: .failed)
          .recording(failure: .modelUnavailable)
        await release(candidate, cancelling: false)
        recommendStandard()
        throw DictationFailure.unavailable
      }

      do {
        let audio = try makeAudio(.inference)
        candidate.audio = audio
        microphoneSelectionChanged(audio.selectMicrophone(savedUID: microphoneUID))
        candidate.measurements = candidate.measurements.recording(
          .audioStartRequested,
          at: startupNow()
        )
        try audio.start(
          level: { [weak self, weak candidate] value in
            guard let self, let candidate,
              self.resources === candidate,
              !candidate.audioStopped,
              !candidate.cancelRequested,
              candidate.failure == nil
            else { return }
            level(value)
            self.pumpWindows(candidate)
          },
          failure: { [weak self, weak candidate] error in
            guard let candidate else { return }
            self?.recordFailure(candidate, error: error, marksModelRepair: false)
          }
        )
      } catch {
        recordKnownFailure(candidate, error: error, defaultFailure: .sourceStartupFailure)
        let wasCancelled = error is CancellationError || Task.isCancelled
        stopAudio(candidate)
        await release(candidate, cancelling: true)
        if !wasCancelled {
          recommendStandard()
        }
        throw error
      }

      guard resources === candidate, !candidate.cancelRequested, !Task.isCancelled else {
        stopAudio(candidate)
        await release(candidate, cancelling: true)
        throw CancellationError()
      }
      candidate.loadTask = Task { @MainActor [weak self, candidate] in
        guard let self,
          self.resources === candidate,
          !candidate.cancelRequested,
          candidate.failure == nil,
          !Task.isCancelled
        else { return }
        do {
          ModelHub.offlineMode = true
          if let disposition = candidate.inference.loadDisposition(for: repositoryURL) {
            candidate.measurements = candidate.measurements.recording(loadDisposition: disposition)
          }
          candidate.measurements = candidate.measurements.recording(
            .modelLoadRequested,
            at: self.startupNow()
          )
          try await candidate.inference.load(from: repositoryURL)
          self.completeLoad(candidate)
        } catch {
          guard !candidate.cancelRequested, !candidate.modelRetired,
            candidate.failure == nil
          else { return }
          candidate.modelLoadFailed = true
          if !(error is CancellationError), (error as? DictationFailure) != .unavailable {
            self.markRepairRequired(error.localizedDescription, repositoryURL)
          }
        }
      }
    }

    func prepareToFinish() async throws -> Duration {
      guard let resources else {
        throw DictationFailure.unavailable
      }
      if let failure = resources.failure {
        await release(resources, cancelling: true)
        throw failure
      }
      guard !resources.cancelRequested else { throw CancellationError() }

      if !resources.audioStopped {
        do {
          resources.audioStopped = true
          resources.frozenSamples = try resources.audio?.stopAndTakeSamples() ?? []
        } catch {
          let wasCancelled = error is CancellationError || Task.isCancelled
          if wasCancelled {
            resources.cancelRequested = true
            stopAudio(resources)
            await release(resources, cancelling: true)
            throw CancellationError()
          }
          recordKnownFailure(resources, error: error, defaultFailure: .sourceFailure)
          recordFailure(resources, error: error, marksModelRepair: false)
          await release(resources, cancelling: true)
          throw error
        }
        let defersRecording: Bool
        if resources.frozenSamples?.isEmpty == false, let shouldDeferRecording {
          defersRecording = await shouldDeferRecording()
        } else {
          defersRecording = false
        }
        if !resources.modelReady || requiresCheckpoint?() == true || defersRecording,
          let checkpointColdRecording, let samples = resources.frozenSamples, !samples.isEmpty
        {
          let recording = UntranscribedDictationRecording(
            samples: samples, sampleRate: Int(EnhancedAudioConfiguration.inference.sampleRate)
          )
          let stored = await checkpointColdRecording(recording)
          if stored ? defersRecording : !resources.modelReady {
            if !resources.modelReady { retireModel(resources) }
            await release(resources, cancelling: false)
            throw recording
          }
        }
      }
      try Task.checkCancellation()
      guard resources.frozenSamples?.isEmpty == false, !resources.modelReady,
        !resources.useAppleFallback
      else {
        return .zero
      }
      let waitStartedAt = startupNow()
      if !resources.modelLoadFailed, let loadTask = resources.loadTask {
        let sampleCount = resources.frozenSamples?.count ?? 0
        let sampleRate = Int(EnhancedAudioConfiguration.inference.sampleRate)
        if defersColdRecording, !canReplayWithApple(sampleCount, sampleRate) {
          resources.useAppleFallback = true
        } else {
          let readinessBound = canReplayWithApple(sampleCount, sampleRate)
            ? min(appleFallbackReadinessBound, readinessTimeout)
            : readinessTimeout
          do {
            try await runWithinDictationDeadline(after: readinessBound, finishOnCancellation: true) {
              await loadTask.value
            }
          } catch DictationDeadlineExceeded.expired {
            resources.useAppleFallback = true
          }
        }
      }
      if let failure = resources.failure {
        await release(resources, cancelling: true)
        throw failure
      }
      guard !resources.cancelRequested, !Task.isCancelled else {
        await release(resources, cancelling: true)
        throw CancellationError()
      }
      if resources.useAppleFallback || !resources.modelReady {
        resources.useAppleFallback = true
        retireModel(resources)
      }
      return max(.zero, waitStartedAt.duration(to: startupNow()))
    }

    func finish() async throws -> String? {
      guard let resources else { throw DictationFailure.unavailable }
      _ = try await prepareToFinish()
      guard !resources.cancelRequested, !Task.isCancelled else {
        await release(resources, cancelling: true)
        throw CancellationError()
      }
      let samples = resources.frozenSamples ?? []
      guard !samples.isEmpty else {
        if !resources.modelReady { retireModel(resources) }
        await release(resources, cancelling: false)
        guard !resources.cancelRequested, resources.failure == nil else {
          throw CancellationError()
        }
        return nil
      }
      if
        !resources.useAppleFallback,
        resources.modelReady,
        case .ready(let currentRepositoryURL) = verifiedLoadState(),
        currentRepositoryURL == resources.repositoryURL
      {
        return try await finishEnhanced(resources, samples: samples)
      }

      retireModel(resources)
      let sampleRate = Int(EnhancedAudioConfiguration.inference.sampleRate)
      if isUsingStoredAudio {
        await release(resources, cancelling: false)
        try Task.checkCancellation()
        guard !resources.cancelRequested else { throw CancellationError() }
        throw PendingDictationReplayModelUnavailable()
      }
      let fallbackStartedAt = startupNow()
      let fallbackText: String?
      if !defersColdRecording || canReplayWithApple(samples.count, sampleRate) {
        fallbackText = try? await runWithinDictationDeadline(after: .seconds(15), finishOnCancellation: true) { [self] in
          try await replayWithApple(samples, sampleRate)
        }
      } else {
        fallbackText = nil
      }
      let text = fallbackText?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
      if text == nil, !defersColdRecording, !resources.cancelRequested, !Task.isCancelled {
        resources.measurements = resources.measurements
          .recording(outcome: .failed)
          .recording(failure: resources.modelLoadFailed ? .modelLoadFailure : .startupTimeout)
      }
      await release(resources, cancelling: false)
      try Task.checkCancellation()
      guard !resources.cancelRequested else { throw CancellationError() }
      if let text {
        fallbackRecognitionDuration = max(.zero, fallbackStartedAt.duration(to: startupNow()))
        return text
      }
      throw UntranscribedDictationRecording(samples: samples, sampleRate: sampleRate)
    }

    private func finishEnhanced(_ resources: Resources, samples: [Float]) async throws -> String? {
      let task = Task { @MainActor [self] in
        try await transcribeRecording(resources, samples: samples)
      }
      resources.transcriptionTask = task
      do {
        let text = try await task.value
        guard self.resources === resources,
          !resources.cancelRequested,
          resources.failure == nil
        else {
          throw CancellationError()
        }
        await release(resources, cancelling: false)
        guard !resources.cancelRequested, resources.failure == nil else {
          throw CancellationError()
        }
        return text
          .trimmingCharacters(in: .whitespacesAndNewlines)
          .nilIfEmpty
      } catch {
        // One failed transcription says nothing about the model files. Keep the audio and the engine.
        if !(error is CancellationError || Task.isCancelled) {
          retainRecognitionRetry(from: resources)
        }
        await release(resources, cancelling: true)
        throw error
      }
    }

    func cancel() async {
      recognitionRetry?.audio.discard()
      recognitionRetry = nil
      guard let resources else { return }
      resources.cancelRequested = true
      if resources.audioStopped, !resources.modelReady { retireModel(resources) }
      stopAudio(resources)
      await release(resources, cancelling: true)
    }

    func releaseResources() async {
      await cancel()
    }

    private func completeLoad(_ candidate: Resources) {
      guard resources === candidate, !candidate.cancelRequested, !candidate.modelRetired,
        candidate.failure == nil
      else { return }
      guard
        case .ready(let currentRepositoryURL) = verifiedLoadState(),
        currentRepositoryURL == candidate.repositoryURL
      else {
        candidate.modelLoadFailed = true
        return
      }
      candidate.modelReady = true
      candidate.measurements = candidate.measurements.recording(.modelReady, at: startupNow())
      pumpWindows(candidate)
    }

    private func isLive(_ candidate: Resources) -> Bool {
      resources === candidate && !candidate.cancelRequested && !candidate.modelRetired
        && candidate.failure == nil
    }

    private func pumpWindows(_ candidate: Resources) {
      guard
        windowPolicy.isWindowed,
        candidate.windowTask == nil,
        candidate.modelReady,
        !candidate.audioStopped,
        !candidate.backgroundDecodingStopped,
        isLive(candidate),
        let audio = candidate.audio,
        candidate.session.nextRange(
          recordedSampleCount: audio.recordedSampleCount,
          isFinal: false
        ) != nil
      else { return }
      candidate.windowTask = Task { @MainActor [weak self, candidate] in
        await self?.runBackgroundWindows(candidate)
      }
    }

    private func runBackgroundWindows(_ candidate: Resources) async {
      defer { candidate.windowTask = nil }
      while isLive(candidate),
        !Task.isCancelled,
        !candidate.audioStopped,
        !candidate.backgroundDecodingStopped,
        let audio = candidate.audio,
        let range = candidate.session.nextRange(
          recordedSampleCount: audio.recordedSampleCount,
          isFinal: false
        ),
        let window = audio.copySamples(in: range)
      {
        do {
          let transcription = try await decodeWithRetry(candidate) {
            try await candidate.inference.transcribeWithTimings(window)
          }
          guard isLive(candidate), !Task.isCancelled else { return }
          switch candidate.session.accept(transcription, range: range) {
          case .accepted:
            windowPartial(
              EnhancedWindowPartial(
                text: candidate.session.transcript,
                coveredSampleCount: candidate.session.coveredSampleCount,
                windowCount: candidate.session.windowCount
              )
            )
          case .timingsUnavailable:
            candidate.backgroundDecodingStopped = true
          }
        } catch {
          candidate.backgroundDecodingStopped = true
          return
        }
      }
    }

    private func decodeWithRetry<T>(
      _ candidate: Resources,
      _ operation: @MainActor () async throws -> T
    ) async throws -> T {
      var attempt = 1
      while true {
        do {
          return try await operation()
        } catch {
          guard
            !(error is CancellationError),
            !Task.isCancelled,
            isLive(candidate),
            attempt < windowPolicy.maximumDecodeAttempts
          else { throw error }
          attempt += 1
          candidate.retryCount += 1
          try? await candidate.inference.load(from: candidate.repositoryURL)
        }
      }
    }

    private func transcribeRecording(
      _ candidate: Resources,
      samples: [Float]
    ) async throws -> String {
      await candidate.windowTask?.value
      guard isLive(candidate), !Task.isCancelled else { throw CancellationError() }
      let policy = windowPolicy
      guard
        policy.isWindowed,
        candidate.session.windowCount > 0 || samples.count > policy.windowSampleCount
      else {
        let text = try await decodeSinglePass(candidate, samples: samples)
        latestWindowReport = report(candidate, path: .singlePass)
        return text
      }

      if candidate.session.timingsUnavailable {
        return try await recoverBySinglePass(candidate, samples: samples, reason: .timingsUnavailable)
      }
      do {
        if let range = candidate.session.nextRange(
          recordedSampleCount: samples.count,
          isFinal: true
        ) {
          if range.upperBound < samples.count {
            return try await recoverBySinglePass(candidate, samples: samples, reason: .backgroundBacklog)
          }
          let window = Array(samples[range])
          let transcription = try await decodeWithRetry(candidate) {
            try await candidate.inference.transcribeWithTimings(window)
          }
          guard isLive(candidate), !Task.isCancelled else { throw CancellationError() }
          if candidate.session.accept(transcription, range: range) == .timingsUnavailable {
            return try await recoverBySinglePass(
              candidate,
              samples: samples,
              reason: .timingsUnavailable
            )
          }
        }
      } catch {
        if !(error is CancellationError) {
          var incomplete = report(candidate, path: .overlapWindows)
          incomplete.isComplete = false
          incomplete.recoverableText = candidate.session.transcript.nilIfEmpty
          latestWindowReport = incomplete
        }
        throw error
      }

      if !candidate.session.unverifiedSeams.isEmpty,
        samples.count <= policy.singlePassRecoverySampleLimit
      {
        return try await recoverBySinglePass(candidate, samples: samples, reason: .unverifiedJoin)
      }
      var result = report(candidate, path: .overlapWindows)
      if !result.unverifiedSeamSeconds.isEmpty {
        result.isComplete = false
        result.recoverableText = candidate.session.transcript.nilIfEmpty
      }
      latestWindowReport = result
      return candidate.session.transcript
    }

    private func decodeSinglePass(_ candidate: Resources, samples: [Float]) async throws -> String {
      try await decodeWithRetry(candidate) {
        try await candidate.inference.transcribe(samples)
      }
    }

    private func recoverBySinglePass(
      _ candidate: Resources,
      samples: [Float],
      reason: EnhancedWindowTranscriptReport.Recovery
    ) async throws -> String {
      guard samples.count <= windowPolicy.singlePassRecoverySampleLimit else {
        var incomplete = report(candidate, path: .singlePassRecovery(reason))
        incomplete.isComplete = false
        incomplete.recoverableText = candidate.session.transcript.nilIfEmpty
        latestWindowReport = incomplete
        return candidate.session.transcript
      }
      do {
        let text = try await decodeSinglePass(candidate, samples: samples)
        var recovered = report(candidate, path: .singlePassRecovery(reason))
        recovered.unverifiedSeamSeconds = []
        latestWindowReport = recovered
        return text
      } catch {
        if !(error is CancellationError) {
          var incomplete = report(candidate, path: .singlePassRecovery(reason))
          incomplete.isComplete = false
          incomplete.recoverableText = candidate.session.transcript.nilIfEmpty
          latestWindowReport = incomplete
        }
        throw error
      }
    }

    private func report(
      _ candidate: Resources,
      path: EnhancedWindowTranscriptReport.Path
    ) -> EnhancedWindowTranscriptReport {
      EnhancedWindowTranscriptReport(
        path: path,
        windowCount: candidate.session.windowCount,
        retryCount: candidate.retryCount,
        unverifiedSeamSeconds: candidate.session.unverifiedSeams.map(\.atSeconds),
        isComplete: true,
        recoverableText: nil
      )
    }

    private func recordFailure(
      _ candidate: Resources,
      error: Error,
      marksModelRepair: Bool
    ) {
      guard resources === candidate, !candidate.cancelRequested, candidate.failure == nil else { return }
      recordKnownFailure(candidate, error: error, defaultFailure: .sourceFailure)
      candidate.failure = error
      if allowsRetainedRetry, !candidate.audioStopped, candidate.modelReady {
        candidate.frozenSamples = try? candidate.audio?.stopAndTakeSamples()
        candidate.audioStopped = true
      }
      if marksModelRepair {
        candidate.retryUnavailable = true
      } else {
        retainRecognitionRetry(from: candidate)
      }
      stopAudio(candidate)
      if marksModelRepair {
        markRepairRequired(error.localizedDescription, candidate.repositoryURL)
      }
      recommendStandard()
      candidate.failureCallback?(error)
      Task { @MainActor [weak self, candidate] in
        await self?.release(candidate, cancelling: true)
      }
    }

    private func stopAudio(_ candidate: Resources) {
      preserveSnapshot(candidate)
      candidate.frozenSamples = nil
      guard !candidate.audioStopped else { return }
      candidate.audioStopped = true
      candidate.audio?.cancel()
    }

    private func retireModel(_ candidate: Resources) {
      guard !candidate.modelRetired else { return }
      candidate.modelRetired = true
      candidate.loadTask?.cancel()
      candidate.loadTask = nil
      candidate.windowTask?.cancel()
      candidate.windowTask = nil
      let inference = candidate.inference
      Task { @MainActor in await inference.abandonPendingLoad() }
    }

    private func release(_ candidate: Resources, cancelling: Bool) async {
      preserveSnapshot(candidate)
      if let releaseTask = candidate.releaseTask {
        if cancelling {
          await requestInferenceCancellation(candidate)
        }
        await releaseTask.value
        return
      }
      let task = Task { @MainActor [weak self, candidate] in
        candidate.permissionTask?.cancel()
        candidate.loadTask?.cancel()
        candidate.transcriptionTask?.cancel()
        candidate.windowTask?.cancel()
        if cancelling {
          await self?.requestInferenceCancellation(candidate)
        }
        _ = await candidate.permissionTask?.result
        _ = await candidate.loadTask?.result
        _ = await candidate.windowTask?.result
        _ = await candidate.transcriptionTask?.result
        candidate.audio?.releaseResources()
        if !candidate.modelRetired { await candidate.inference.releaseResources() }
        candidate.failureCallback = nil
        candidate.permissionTask = nil
        candidate.loadTask = nil
        candidate.transcriptionTask = nil
        candidate.windowTask = nil
        candidate.frozenSamples = nil
        candidate.audio = nil
        if self?.resources === candidate {
          self?.resources = nil
        }
        candidate.releaseCompleted = true
      }
      candidate.releaseTask = task
      await task.value
    }

    private func snapshot(_ candidate: Resources) -> DictationRuntimeMeasurements {
      guard let firstInputBufferAt = candidate.audio?.firstInputBufferAt else {
        return candidate.measurements
      }
      return candidate.measurements.recording(.firstInputBuffer, at: firstInputBufferAt)
    }

    private func preserveSnapshot(_ candidate: Resources) {
      candidate.measurements = snapshot(candidate)
      if resources === candidate {
        latestMeasurements = candidate.measurements
      }
    }

    private func recordKnownFailure(
      _ candidate: Resources,
      error: Error,
      defaultFailure: DictationRuntimeMeasurements.Failure
    ) {
      guard !(error is CancellationError) else { return }
      let failure: DictationRuntimeMeasurements.Failure
      if let enhancedError = error as? EnhancedSpeechCaptureError {
        switch enhancedError {
        case .missingInput: failure = .missingInput
        case .sampleLimitExceeded: failure = .bufferLimit
        }
      } else if let dictationError = error as? DictationFailure {
        switch dictationError {
        case .permissionDenied: failure = .permissionDenied
        default: failure = defaultFailure
        }
      } else {
        failure = defaultFailure
      }
      candidate.measurements = candidate.measurements
        .recording(outcome: .failed)
        .recording(failure: failure)
    }

    private func requestInferenceCancellation(_ candidate: Resources) async {
      guard !candidate.inferenceCancellationRequested, !candidate.modelRetired else { return }
      candidate.inferenceCancellationRequested = true
      await candidate.inference.cancel()
    }
  }

  @MainActor
  protocol FluidEnhancedSpeechResources: AnyObject, Sendable {
    func prepare() async throws
    func transcribe(_ samples: [Float]) async throws -> String
    func transcribeWithTimings(_ samples: [Float]) async throws -> EnhancedWindowTranscription
    func cleanup() async
  }

  extension FluidEnhancedSpeechResources {
    func transcribeWithTimings(_ samples: [Float]) async throws -> EnhancedWindowTranscription {
      EnhancedWindowTranscription(text: try await transcribe(samples), words: nil)
    }
  }

  private final class FluidInferenceLifecycle: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var cancelled = false

    func begin() -> UInt64 {
      lock.withLock {
        generation &+= 1
        cancelled = false
        return generation
      }
    }

    func cancel() {
      lock.withLock {
        cancelled = true
        generation &+= 1
      }
    }

    func isCurrent(_ candidate: UInt64) -> Bool {
      lock.withLock {
        !cancelled && generation == candidate
      }
    }
  }

  @MainActor
  private final class FluidPinnedSpeechResources:
    FluidEnhancedSpeechResources,
    @unchecked Sendable
  {
    private var models: AsrModels?
    private var manager: AsrManager?
    private var cleaned = false
    private let vocabularyCheck: VocabularyAudioCheck?

    init(models: AsrModels, vocabularyCheck: VocabularyAudioCheck?) {
      self.models = models
      self.vocabularyCheck = vocabularyCheck
    }

    func prepare() async throws {
      guard let models, !cleaned else {
        throw CancellationError()
      }
      let manager = AsrManager(config: .default)
      do {
        try await manager.loadModels(models)
      } catch {
        await manager.cleanup()
        throw error
      }
      self.manager = manager
    }

    /// Parakeet rejects less than 300 ms of audio, which is a brief press with nothing said.
    private static let minimumSampleCount = 4_800

    func transcribe(_ samples: [Float]) async throws -> String {
      guard let manager, !cleaned else {
        throw DictationFailure.unavailable
      }
      guard samples.count >= Self.minimumSampleCount else { return "" }
      var decoderState = TdtDecoderState.make(
        decoderLayers: await manager.decoderLayerCount
      )
      let result = try await manager.transcribe(
        try await ParakeetRecognitionAudio.prepare(samples),
        decoderState: &decoderState
      )
      let swaps = await vocabularySwaps(samples, result: result)
      return swaps.isEmpty ? result.text : VocabularyAudioPick.apply(swaps, to: result.text)
    }

    private func vocabularySwaps(
      _ samples: [Float], result: ASRResult, records: Bool = true
    ) async -> [VocabularyAudioPick.Swap] {
      guard let vocabularyCheck, let models, let encoder = models.encoder,
        let timings = result.tokenTimings
      else { return [] }
      return await vocabularyCheck.swaps(
        samples: samples,
        text: result.text,
        tokens: timings.map {
          VocabularyHeardToken(id: $0.tokenId, startTime: $0.startTime, endTime: $0.endTime)
        },
        models: VocabularyAudioModels(
          preprocessor: models.preprocessor, encoder: encoder,
          decoder: models.decoder, vocabulary: models.vocabulary
        ),
        records: records
      )
    }

    func transcribeWithTimings(_ samples: [Float]) async throws -> EnhancedWindowTranscription {
      guard let manager, !cleaned else {
        throw DictationFailure.unavailable
      }
      guard samples.count >= Self.minimumSampleCount else {
        return EnhancedWindowTranscription(text: "", words: [])
      }
      var decoderState = TdtDecoderState.make(
        decoderLayers: await manager.decoderLayerCount
      )
      let result = try await manager.transcribe(
        samples,
        decoderState: &decoderState
      )
      let pieces = result.tokenTimings?.map {
        EnhancedWordGrouping.Piece(text: $0.token, start: $0.startTime, end: $0.endTime)
      }
      let words: [EnhancedTimedWord]?
      if let pieces {
        words = EnhancedWordGrouping.words(
          from: pieces,
          transcript: result.text,
          durationSeconds: TimeInterval(samples.count) / 16_000
        )
      } else {
        words = result.text.allSatisfy(\.isWhitespace) ? [] : nil
      }
      let swaps = await vocabularySwaps(samples, result: result, records: false)
      guard !swaps.isEmpty else {
        return EnhancedWindowTranscription(text: result.text, words: words)
      }
      guard let words else {
        return EnhancedWindowTranscription(
          text: VocabularyAudioPick.apply(swaps, to: result.text), words: nil
        )
      }
      // Timed words and text must change together or not at all.
      guard words.map(\.text) == result.text.components(separatedBy: " ") else {
        return EnhancedWindowTranscription(text: result.text, words: words)
      }
      var swapped = words
      for swap in swaps.reversed() {
        let range = swap.start..<swap.start + swap.count
        let text = VocabularyAudioPick.apply(
          [.init(start: 0, count: swap.count, term: swap.term)],
          to: swapped[range].map(\.text).joined(separator: " ")
        )
        swapped.replaceSubrange(range, with: [EnhancedTimedWord(
          text: text, start: swapped[range.lowerBound].start, end: swapped[range.upperBound - 1].end
        )])
      }
      return EnhancedWindowTranscription(
        text: VocabularyAudioPick.apply(swaps, to: result.text), words: swapped
      )
    }

    func cleanup() async {
      guard !cleaned else { return }
      cleaned = true
      await manager?.cleanup()
      manager = nil
      models = nil
    }
  }

  @MainActor
  final class FluidEnhancedSpeechInference: EnhancedSpeechInferring {
    typealias ResourcesLoader = @MainActor @Sendable (
      URL
    ) async throws -> any FluidEnhancedSpeechResources

    private let lifecycle = FluidInferenceLifecycle()
    private let loadResources: ResourcesLoader
    private var resources: (any FluidEnhancedSpeechResources)?
    private var loadTask: Task<any FluidEnhancedSpeechResources, Error>?
    private var loadedGeneration: UInt64?

    var hasLoadedResources: Bool {
      resources != nil
    }

    func loadDisposition(for _: URL) -> DictationRuntimeMeasurements.LoadDisposition? {
      loadTask == nil && resources == nil ? .cold : nil
    }

    init(
      vocabularyCheck: VocabularyAudioCheck? = nil,
      loadResources: ResourcesLoader? = nil
    ) {
      self.loadResources = loadResources ?? { repositoryURL in
        ModelHub.offlineMode = true
        let models = try await AsrModels.load(
          from: repositoryURL,
          configuration: AsrModels.defaultConfiguration(),
          version: .v2
        )
        return FluidPinnedSpeechResources(models: models, vocabularyCheck: vocabularyCheck)
      }
    }

    func load(from repositoryURL: URL) async throws {
      guard loadTask == nil, resources == nil else {
        throw DictationFailure.unavailable
      }
      ModelHub.offlineMode = true
      let generation = lifecycle.begin()
      let lifecycle = lifecycle
      let loadResources = loadResources
      let task = Task { @MainActor in
        let candidate = try await loadResources(repositoryURL)
        guard lifecycle.isCurrent(generation) else {
          await candidate.cleanup()
          throw CancellationError()
        }
        do {
          try await candidate.prepare()
        } catch {
          await candidate.cleanup()
          throw error
        }
        guard lifecycle.isCurrent(generation) else {
          await candidate.cleanup()
          throw CancellationError()
        }
        return candidate
      }
      loadTask = task

      do {
        let candidate = try await task.value
        guard lifecycle.isCurrent(generation) else {
          await candidate.cleanup()
          throw CancellationError()
        }
        resources = candidate
        loadedGeneration = generation
        loadTask = nil
      } catch {
        loadTask = nil
        throw error
      }
    }

    func transcribe(_ samples: [Float]) async throws -> String {
      guard
        let resources,
        let loadedGeneration,
        lifecycle.isCurrent(loadedGeneration)
      else {
        throw DictationFailure.unavailable
      }
      let text = try await resources.transcribe(samples)
      guard lifecycle.isCurrent(loadedGeneration) else {
        throw CancellationError()
      }
      return text
    }

    func transcribeWithTimings(_ samples: [Float]) async throws -> EnhancedWindowTranscription {
      guard
        let resources,
        let loadedGeneration,
        lifecycle.isCurrent(loadedGeneration)
      else {
        throw DictationFailure.unavailable
      }
      let transcription = try await resources.transcribeWithTimings(samples)
      guard lifecycle.isCurrent(loadedGeneration) else {
        throw CancellationError()
      }
      return transcription
    }

    func cancel() async {
      lifecycle.cancel()
      loadTask?.cancel()
    }

    func releaseResources() async {
      lifecycle.cancel()
      let task = loadTask
      task?.cancel()
      _ = await task?.result
      loadTask = nil
      guard let resources else { return }
      self.resources = nil
      loadedGeneration = nil
      await resources.cleanup()
    }
  }

  final class EnhancedAudioStreamConverter: @unchecked Sendable {
    static let maximumSampleCount = 28_800_000

    private final class InputSupply: @unchecked Sendable {
      var wasSupplied = false
    }

    private let lock = NSLock()
    private var converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private var samples: [Float] = []
    private var error: Error?
    private var level: (@MainActor (Float) -> Void)?
    private var failure: (@MainActor (Error) -> Void)?
    private var failureReported = false
    private var finished = false
    private var observedFirstInputBufferAt: ContinuousClock.Instant?
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sampleLimit: Int

    init(
      inputFormat: AVAudioFormat,
      outputFormat: AVAudioFormat,
      level: @escaping @MainActor (Float) -> Void,
      failure: @escaping @MainActor (Error) -> Void = { _ in },
      now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock().now },
      maximumSampleCount: Int = EnhancedAudioStreamConverter.maximumSampleCount
    ) throws {
      guard let converter = AVAudioConverter(
        from: inputFormat,
        to: outputFormat
      ) else {
        throw DictationFailure.unavailable
      }
      self.converter = converter
      self.outputFormat = outputFormat
      self.level = level
      self.failure = failure
      self.now = now
      sampleLimit = maximumSampleCount
    }

    var firstInputBufferAt: ContinuousClock.Instant? {
      lock.withLock { observedFirstInputBufferAt }
    }

    var recordedSampleCount: Int {
      lock.withLock { samples.count }
    }

    func copySamples(in range: Range<Int>) -> [Float]? {
      lock.withLock {
        guard !finished, range.lowerBound >= 0, range.upperBound <= samples.count else {
          return nil
        }
        return Array(samples[range])
      }
    }

    func append(_ buffer: AVAudioPCMBuffer) throws {
      let levels: [Float]
      do {
        levels = try lock.withLock {
          guard !finished else { throw CancellationError() }
          if let error { throw error }
          guard
            buffer.format.sampleRate == converter.inputFormat.sampleRate,
            buffer.format.channelCount == converter.inputFormat.channelCount
          else { return [] }
          if buffer.frameLength > 0, observedFirstInputBufferAt == nil {
            observedFirstInputBufferAt = now()
          }
          do {
            let supply = InputSupply()
            var emittedLevels: [Float] = []
            while true {
              let output = try makeOutputBuffer(inputFrameCount: buffer.frameLength)
              var conversionError: NSError?
              let status = converter.convert(
                to: output,
                error: &conversionError
              ) { _, inputStatus in
                guard !supply.wasSupplied else {
                  inputStatus.pointee = .noDataNow
                  return nil
                }
                supply.wasSupplied = true
                inputStatus.pointee = .haveData
                return buffer
              }
              if let conversionError { throw conversionError }
              try appendOutput(output)
              if output.frameLength > 0 {
                emittedLevels.append(AudioBufferTools.normalizedRMS(output))
              }
              switch status {
              case .haveData:
                continue
              case .inputRanDry, .endOfStream:
                return emittedLevels
              case .error:
                throw AudioBufferTools.BufferError.conversionFailed
              @unknown default:
                throw AudioBufferTools.BufferError.conversionFailed
              }
            }
          } catch {
            self.error = self.error ?? error
            throw error
          }
        }
      } catch {
        reportFailure(error)
        throw error
      }
      for value in levels {
        Task { @MainActor [weak self] in
          self?.emit(value)
        }
      }
    }

    func finishAndTakeSamples() throws -> [Float] {
      do {
        let result: [Float] = try lock.withLock {
          defer {
            samples.removeAll(keepingCapacity: false)
            error = nil
            level = nil
            finished = true
          }
          if let error { throw error }
          guard !finished else { return [] }
          try drainConverter()
          let result = samples
          failure = nil
          return result
        }
        return result
      } catch {
        reportFailure(error)
        throw error
      }
    }

    func switchInputFormat(to inputFormat: AVAudioFormat) throws {
      try lock.withLock {
        guard !finished else { throw CancellationError() }
        if let error { throw error }
        guard
          inputFormat.sampleRate != converter.inputFormat.sampleRate
            || inputFormat.channelCount != converter.inputFormat.channelCount
        else { return }
        guard let next = AVAudioConverter(from: inputFormat, to: outputFormat) else {
          throw DictationFailure.unavailable
        }
        try drainConverter()
        converter = next
      }
    }

    private func drainConverter() throws {
      while true {
        let output = try makeOutputBuffer(inputFrameCount: 0)
        var conversionError: NSError?
        let status = converter.convert(
          to: output,
          error: &conversionError
        ) { _, inputStatus in
          inputStatus.pointee = .endOfStream
          return nil
        }
        if let conversionError { throw conversionError }
        try appendOutput(output)
        switch status {
        case .haveData, .inputRanDry:
          continue
        case .endOfStream:
          return
        case .error:
          throw AudioBufferTools.BufferError.conversionFailed
        @unknown default:
          throw AudioBufferTools.BufferError.conversionFailed
        }
      }
    }

    func cancel() {
      lock.withLock {
        finished = true
        converter.reset()
        samples.removeAll(keepingCapacity: false)
        error = nil
        level = nil
        failure = nil
      }
    }

    private func makeOutputBuffer(
      inputFrameCount: AVAudioFrameCount
    ) throws -> AVAudioPCMBuffer {
      let ratio = outputFormat.sampleRate / converter.inputFormat.sampleRate
      let convertedFrames = Int(ceil(Double(inputFrameCount) * ratio))
      let capacity = AVAudioFrameCount(max(convertedFrames + 64, 1_024))
      guard let output = AVAudioPCMBuffer(
        pcmFormat: outputFormat,
        frameCapacity: capacity
      ) else {
        throw AudioBufferTools.BufferError.allocationFailed
      }
      return output
    }

    private func appendOutput(_ buffer: AVAudioPCMBuffer) throws {
      guard
        buffer.format.commonFormat == .pcmFormatFloat32,
        buffer.format.channelCount == 1,
        let channel = buffer.floatChannelData?[0]
      else {
        throw DictationFailure.transcriptionFailed
      }
      let frameCount = Int(buffer.frameLength)
      guard frameCount <= sampleLimit - samples.count else {
        throw EnhancedSpeechCaptureError.sampleLimitExceeded
      }
      samples.append(
        contentsOf: UnsafeBufferPointer(
          start: channel,
          count: frameCount
        )
      )
    }

    @MainActor
    private func emit(_ value: Float) {
      let callback = lock.withLock { level }
      callback?(value)
    }

    private func reportFailure(_ error: Error) {
      let callback: (@MainActor (Error) -> Void)? = lock.withLock {
        guard !failureReported else { return nil }
        failureReported = true
        let callback = failure
        failure = nil
        return callback
      }
      guard let callback else { return }
      Task { @MainActor in callback(error) }
    }
  }

  enum EnhancedSpeechAudioTapHandler {
    nonisolated static func makeHandler(
      for streamConverter: EnhancedAudioStreamConverter
    ) -> AVAudioNodeTapBlock {
      { buffer, _ in
        try? streamConverter.append(buffer)
      }
    }
  }

  @MainActor
  protocol EnhancedAudioInputEngine: AnyObject {
    var configurationChangeSender: AnyObject { get }
    var usableInputFormat: AVAudioFormat? { get }
    func installTap(format: AVAudioFormat, block: @escaping AVAudioNodeTapBlock)
    func removeTap()
    func start() throws
    func stop()
  }

  @MainActor
  private final class SystemEnhancedAudioInputEngine: EnhancedAudioInputEngine {
    private let engine = AVAudioEngine()

    var configurationChangeSender: AnyObject { engine }

    var usableInputFormat: AVAudioFormat? {
      let format = engine.inputNode.inputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0 else { return nil }
      return format
    }

    func installTap(format: AVAudioFormat, block: @escaping AVAudioNodeTapBlock) {
      engine.inputNode.installTap(onBus: 0, bufferSize: 1_024, format: format, block: block)
    }

    func removeTap() {
      engine.inputNode.removeTap(onBus: 0)
    }

    func start() throws {
      engine.prepare()
      try engine.start()
    }

    func stop() {
      if engine.isRunning {
        engine.stop()
      }
    }
  }

  @MainActor
  private final class ChosenMicrophoneInputEngine: EnhancedAudioInputEngine {
    private let input: any ChosenMicrophoneInput
    private let notificationCenter: NotificationCenter
    private var tap: AVAudioNodeTapBlock?
    private var isLost = false

    init(input: any ChosenMicrophoneInput, notificationCenter: NotificationCenter) {
      self.input = input
      self.notificationCenter = notificationCenter
    }

    var configurationChangeSender: AnyObject { self }

    var usableInputFormat: AVAudioFormat? { isLost ? nil : input.format }

    func installTap(format _: AVAudioFormat, block: @escaping AVAudioNodeTapBlock) {
      tap = block
    }

    func removeTap() {}

    func start() throws {
      guard let tap else { throw EnhancedSpeechCaptureError.missingInput }
      try input.start(tap: tap) { [weak self] in
        Task { @MainActor in self?.microphoneLost() }
      }
    }

    func stop() {
      input.stop()
      tap = nil
    }

    private func microphoneLost() {
      isLost = true
      notificationCenter.post(name: .AVAudioEngineConfigurationChange, object: self)
    }
  }

  @MainActor
  final class EnhancedSystemAudioCapture: EnhancedAudioCapturing {
    private var engine: (any EnhancedAudioInputEngine)?
    /// The Mac's own input, kept for when the chosen microphone can't record.
    private var automaticEngine: (any EnhancedAudioInputEngine)?
    private let openMicrophone: @Sendable (String) -> (any ChosenMicrophoneInput)?
    private var streamConverter: EnhancedAudioStreamConverter?
    private var tapInstalled = false
    private var interruptionObservations: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private let notificationCenter: NotificationCenter
    private let workspaceCenter: NotificationCenter

    convenience init(configuration: EnhancedAudioConfiguration) throws {
      try self.init(
        configuration: configuration,
        engine: SystemEnhancedAudioInputEngine(),
        notificationCenter: .default,
        workspaceCenter: NSWorkspace.shared.notificationCenter
      )
    }

    init(
      configuration: EnhancedAudioConfiguration,
      engine: any EnhancedAudioInputEngine,
      notificationCenter: NotificationCenter,
      workspaceCenter: NotificationCenter,
      openMicrophone: @escaping @Sendable (String) -> (any ChosenMicrophoneInput)? =
        CoreAudioMicrophone.open
    ) throws {
      guard configuration == .inference else {
        throw DictationFailure.unavailable
      }
      self.openMicrophone = openMicrophone
      self.engine = engine
      self.notificationCenter = notificationCenter
      self.workspaceCenter = workspaceCenter
    }

    func selectMicrophone(savedUID: String?) -> MicrophoneSelection {
      guard let engine else { return .automatic }
      let microphone = CoreAudioMicrophone.select(savedUID: savedUID, open: openMicrophone)
      if let input = microphone.input {
        automaticEngine = engine
        self.engine = ChosenMicrophoneInputEngine(
          input: input, notificationCenter: notificationCenter
        )
      }
      return microphone.selection
    }

    func start(level: @escaping @MainActor (Float) -> Void) throws {
      try start(level: level, failure: { _ in })
    }

    func start(
      level: @escaping @MainActor (Float) -> Void,
      failure: @escaping @MainActor (Error) -> Void
    ) throws {
      guard let engine else {
        throw DictationFailure.unavailable
      }
      do {
        try start(engine, level: level, failure: failure)
      } catch {
        guard let automaticEngine = switchToAutomatic() else { throw error }
        try start(automaticEngine, level: level, failure: failure)
      }
    }

    private func start(
      _ engine: any EnhancedAudioInputEngine,
      level: @escaping @MainActor (Float) -> Void,
      failure: @escaping @MainActor (Error) -> Void
    ) throws {
      guard let inputFormat = engine.usableInputFormat else {
        throw EnhancedSpeechCaptureError.missingInput
      }
      guard
        let outputFormat = AVAudioFormat(
          commonFormat: .pcmFormatFloat32,
          sampleRate: EnhancedAudioConfiguration.inference.sampleRate,
          channels: AVAudioChannelCount(EnhancedAudioConfiguration.inference.channelCount),
          interleaved: false
        )
      else {
        throw DictationFailure.unavailable
      }

      let streamConverter = try EnhancedAudioStreamConverter(
        inputFormat: inputFormat,
        outputFormat: outputFormat,
        level: level,
        failure: failure
      )
      self.streamConverter = streamConverter
      installTap(on: engine, format: inputFormat, converter: streamConverter)
      observeInterruptions(of: engine)
      do {
        try engine.start()
      } catch {
        stopAudio()
        streamConverter.cancel()
        self.streamConverter = nil
        throw error
      }
    }

    private func installTap(
      on engine: any EnhancedAudioInputEngine,
      format: AVAudioFormat,
      converter: EnhancedAudioStreamConverter
    ) {
      engine.installTap(
        format: format,
        block: EnhancedSpeechAudioTapHandler.makeHandler(for: converter)
      )
      tapInstalled = true
    }

    private func observeInterruptions(of engine: any EnhancedAudioInputEngine) {
      let routeChanged: @Sendable () -> Void = { [weak self] in
        Task { @MainActor in self?.restartOnCurrentRoute() }
      }
      let sleeping: @Sendable () -> Void = { [weak self] in
        Task { @MainActor in self?.endCaptureAfterInterruption() }
      }
      interruptionObservations = [
        (
          notificationCenter,
          notificationCenter.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine.configurationChangeSender,
            queue: nil
          ) { _ in routeChanged() }
        ),
        (
          workspaceCenter,
          workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: nil
          ) { _ in sleeping() }
        ),
      ]
    }

    private func restartOnCurrentRoute() {
      guard !interruptionObservations.isEmpty, let engine, let streamConverter else { return }
      removeTapAndStop(engine)
      do {
        if let automaticEngine = switchToAutomatic() {
          removeInterruptionObservations()
          observeInterruptions(of: automaticEngine)
          try resume(automaticEngine, into: streamConverter)
        } else {
          try resume(engine, into: streamConverter)
        }
      } catch {
        endCaptureAfterInterruption()
      }
    }

    private func resume(
      _ engine: any EnhancedAudioInputEngine,
      into streamConverter: EnhancedAudioStreamConverter
    ) throws {
      guard let inputFormat = engine.usableInputFormat else {
        throw EnhancedSpeechCaptureError.missingInput
      }
      try streamConverter.switchInputFormat(to: inputFormat)
      installTap(on: engine, format: inputFormat, converter: streamConverter)
      try engine.start()
    }

    private func switchToAutomatic() -> (any EnhancedAudioInputEngine)? {
      guard let automaticEngine else { return nil }
      engine = automaticEngine
      self.automaticEngine = nil
      return automaticEngine
    }

    private func endCaptureAfterInterruption() {
      guard !interruptionObservations.isEmpty else { return }
      stopAudio()
      notificationCenter.post(name: .fleckDictationAudioInputInterrupted, object: nil)
    }

    func stopAndTakeSamples() throws -> [Float] {
      stopAudio()
      return try streamConverter?.finishAndTakeSamples() ?? []
    }

    var recordedSampleCount: Int {
      streamConverter?.recordedSampleCount ?? 0
    }

    func copySamples(in range: Range<Int>) -> [Float]? {
      streamConverter?.copySamples(in: range)
    }

    var firstInputBufferAt: ContinuousClock.Instant? {
      streamConverter?.firstInputBufferAt
    }

    func cancel() {
      stopAudio()
      streamConverter?.cancel()
    }

    func releaseResources() {
      stopAudio()
      streamConverter?.cancel()
      streamConverter = nil
      engine = nil
      automaticEngine = nil
    }

    private func stopAudio() {
      removeInterruptionObservations()
      guard let engine else { return }
      removeTapAndStop(engine)
    }

    private func removeInterruptionObservations() {
      for observation in interruptionObservations {
        observation.center.removeObserver(observation.token)
      }
      interruptionObservations = []
    }

    private func removeTapAndStop(_ engine: any EnhancedAudioInputEngine) {
      if tapInstalled {
        engine.removeTap()
        tapInstalled = false
      }
      engine.stop()
    }
  }

  private extension String {
    var nilIfEmpty: String? {
      isEmpty ? nil : self
    }
  }
#endif
