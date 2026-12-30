import Foundation

#if CLEAN_DICTATION_ENHANCED_CANDIDATE
import Combine
#endif

enum AdmittedModelInstallPhase: Equatable, Sendable {
  case builtIn
  case notInstalled
  case downloading(receivedBytes: Int64, totalBytes: Int64)
  case verifying
  case installing
  case ready
  case starting
  case calibrating
  case installed
  case updateAvailable
  case repairRequired(message: String)
  case removing
  case cancelled
  case failed(message: String)
  case unsupported(summary: String, message: String)
}

enum AdmittedModelInstallationOperation: Equatable, Sendable {
  case install
  case repair
  case update
  case remove
}

struct AdmittedModelInstallationSnapshot: Equatable, Sendable {
  let recommendation: AdmittedModelRecommendation
  let phase: AdmittedModelInstallPhase
  let lastError: String?
  let activeOperation: AdmittedModelInstallationOperation?

  init(
    recommendation: AdmittedModelRecommendation,
    phase: AdmittedModelInstallPhase,
    lastError: String?,
    activeOperation: AdmittedModelInstallationOperation? = nil
  ) {
    self.recommendation = recommendation
    self.phase = phase
    self.lastError = lastError
    self.activeOperation = activeOperation
  }
}

@MainActor
protocol AdmittedModelInstalling: AnyObject {
  var snapshot: AdmittedModelInstallationSnapshot { get }
  var updates: AsyncStream<AdmittedModelInstallationSnapshot> { get }
  func refresh() async
  func install() async
  func cancel()
  func repair() async
  func update() async
  func remove() async
}

@MainActor
final class BuiltInAdmittedModelInstaller: AdmittedModelInstalling {
  private(set) var snapshot: AdmittedModelInstallationSnapshot
  let updates: AsyncStream<AdmittedModelInstallationSnapshot>
  private let continuation: AsyncStream<AdmittedModelInstallationSnapshot>.Continuation

  init() {
    var continuation: AsyncStream<AdmittedModelInstallationSnapshot>.Continuation!
    updates = AsyncStream { continuation = $0 }
    self.continuation = continuation
    snapshot = .init(
      recommendation: .builtIn,
      phase: .builtIn,
      lastError: nil
    )
    continuation.yield(snapshot)
  }

  func refresh() async {}
  func install() async {}
  func cancel() {}
  func repair() async {}
  func update() async {}
  func remove() async {}
}

@MainActor
final class FailedAdmittedModelInstaller: AdmittedModelInstalling {
  let recommendation: AdmittedModelRecommendation
  let snapshot: AdmittedModelInstallationSnapshot
  let updates: AsyncStream<AdmittedModelInstallationSnapshot>

  init(
    recommendation: AdmittedModelRecommendation,
    message: String,
    unsupportedSummary: String? = nil
  ) {
    self.recommendation = recommendation
    let initial = AdmittedModelInstallationSnapshot(
      recommendation: recommendation,
      phase: unsupportedSummary.map { .unsupported(summary: $0, message: message) }
        ?? .failed(message: message),
      lastError: message
    )
    snapshot = initial
    updates = AsyncStream { continuation in continuation.yield(initial) }
  }

  func refresh() async {}
  func install() async {}
  func cancel() {}
  func repair() async {}
  func update() async {}
  func remove() async {}
}

#if CLEAN_DICTATION_ENHANCED_CANDIDATE
struct EnhancedModelArtifactIdentity: Equatable, Sendable {
  let role: AdmittedModelRole
  let sourceRepository: URL
  let modelID: String
  let revision: String
  let license: String
  let runtimeABI: String
  let conversion: String
  let quantization: String
  let files: [AdmittedModelFile]
  let downloadBytes: Int64
  let installedBytes: Int64
  let requiredCapacityBytes: Int64

  init(
    role: AdmittedModelRole = .asr,
    sourceRepository: URL,
    modelID: String,
    revision: String,
    license: String,
    runtimeABI: String,
    conversion: String,
    quantization: String,
    files: [AdmittedModelFile],
    downloadBytes: Int64,
    installedBytes: Int64,
    requiredCapacityBytes: Int64
  ) {
    self.role = role
    self.sourceRepository = sourceRepository
    self.modelID = modelID
    self.revision = revision
    self.license = license
    self.runtimeABI = runtimeABI
    self.conversion = conversion
    self.quantization = quantization
    self.files = files
    self.downloadBytes = downloadBytes
    self.installedBytes = installedBytes
    self.requiredCapacityBytes = requiredCapacityBytes
  }

  var immutableIdentity: AdmittedModelImmutableIdentity {
    .init(
      role: role,
      sourceRepository: sourceRepository,
      modelID: modelID,
      revision: revision,
      license: license,
      runtimeABI: runtimeABI,
      conversion: conversion,
      quantization: quantization,
      files: files,
      downloadBytes: downloadBytes,
      installedBytes: installedBytes,
      requiredCapacityBytes: requiredCapacityBytes
    )
  }

  var manifestIdentity: EnhancedModelManifestIdentity {
    .init(
      schemaVersion: 1,
      modelID: modelID,
      revision: revision,
      files: files,
      totalByteCount: downloadBytes
    )
  }
}

struct EnhancedModelManifestIdentity: Equatable, Sendable {
  let schemaVersion: Int
  let modelID: String
  let revision: String
  let files: [AdmittedModelFile]
  let totalByteCount: Int64

  init(
    schemaVersion: Int,
    modelID: String,
    revision: String,
    files: [AdmittedModelFile],
    totalByteCount: Int64
  ) {
    self.schemaVersion = schemaVersion
    self.modelID = modelID
    self.revision = revision
    self.files = files
    self.totalByteCount = totalByteCount
  }

  init(manifest: EnhancedModelManifest) {
    schemaVersion = manifest.schemaVersion
    modelID = manifest.modelID
    revision = manifest.revision
    files = manifest.files.map {
      AdmittedModelFile(
        path: $0.path,
        byteCount: $0.byteCount,
        sha256: $0.sha256
      )
    }
    totalByteCount = manifest.totalByteCount
  }
}

enum AdmittedModelArtifactMismatch: Error, Equatable {
  case descriptorArtifactMismatch
  case artifactManifestMismatch
}

enum AdmittedModelArtifactBinding {
  static func validate(
    descriptor: AdmittedModelDescriptor,
    artifact: EnhancedModelArtifactIdentity,
    manifest: EnhancedModelManifest
  ) throws {
    guard descriptor.immutableIdentity == artifact.immutableIdentity else {
      throw AdmittedModelArtifactMismatch.descriptorArtifactMismatch
    }
    guard artifact.manifestIdentity == EnhancedModelManifestIdentity(
      manifest: manifest
    ) else {
      throw AdmittedModelArtifactMismatch.artifactManifestMismatch
    }
  }
}

@MainActor
final class EnhancedModelManagerInstaller: AdmittedModelInstalling {
  let manager: EnhancedModelManager
  let descriptor: AdmittedModelDescriptor
  private let startup: @MainActor () async throws -> Void
  private let calibrate: @MainActor () async throws -> Void
  private let refreshRunsStartupAndCalibration: Bool
  private let companion: (any AdmittedModelCompanion)?
  private(set) var snapshot: AdmittedModelInstallationSnapshot
  private(set) var phaseHistory: [AdmittedModelInstallPhase] = []
  let updates: AsyncStream<AdmittedModelInstallationSnapshot>
  private let continuation: AsyncStream<AdmittedModelInstallationSnapshot>.Continuation
  private var progressSubscription: AnyCancellable?
  private var stateSubscription: AnyCancellable?
  private var healthSubscription: AnyCancellable?
  private var operationTask: Task<Void, Never>?
  private var operationID: UUID?
  private var activeOperation: AdmittedModelInstallationOperation?
  private var lastReceivedBytes: Int64 = 0
  private var managerReady = false
  private var cancellationRequested = false

  init(
    manager: EnhancedModelManager,
    descriptor: AdmittedModelDescriptor,
    expectedRole: AdmittedModelRole = .asr,
    startup: @escaping @MainActor () async throws -> Void,
    calibrate: @escaping @MainActor () async throws -> Void,
    refreshRunsStartupAndCalibration: Bool = true,
    companion: (any AdmittedModelCompanion)? = nil
  ) throws {
    guard descriptor.role == expectedRole,
          manager.admittedArtifactIdentity.role == expectedRole else {
      throw AdmittedModelArtifactMismatch.descriptorArtifactMismatch
    }
    try AdmittedModelArtifactBinding.validate(
      descriptor: descriptor,
      artifact: manager.admittedArtifactIdentity,
      manifest: manager.admittedManifest
    )
    try AdmittedModelStorageNamespace.validate(
      managerRootURL: manager.modelRootURL,
      selected: manager.selectedAdmittedStorageNamespace,
      descriptor: descriptor
    )
    var continuation: AsyncStream<AdmittedModelInstallationSnapshot>.Continuation!
    updates = AsyncStream { continuation = $0 }
    self.continuation = continuation
    self.manager = manager
    self.descriptor = descriptor
    self.startup = startup
    self.calibrate = calibrate
    self.refreshRunsStartupAndCalibration = refreshRunsStartupAndCalibration
    self.companion = companion
    self.snapshot = .init(
      recommendation: .recommended(descriptor),
      phase: .notInstalled,
      lastError: nil
    )
    continuation.yield(snapshot)
    healthSubscription = manager.$state
      .dropFirst()
      .sink { [weak self] state in
        guard case .repairRequired = state,
              self?.operationID == nil else { return }
        self?.publishManagerState(state, allowOutsideOperation: true)
      }
  }

  private func publish(_ next: AdmittedModelInstallationSnapshot) {
    let snapshot = AdmittedModelInstallationSnapshot(
      recommendation: next.recommendation,
      phase: next.phase,
      lastError: next.lastError,
      activeOperation: activeOperation
    )
    self.snapshot = snapshot
    phaseHistory.append(snapshot.phase)
    continuation.yield(snapshot)
  }

  /// The voice model's download plus whatever comes with it, which is what progress counts.
  private var totalDownloadBytes: Int64 {
    descriptor.downloadBytes + (companion?.downloadBytes ?? 0)
  }

  private func publishReceived(_ received: Int64) {
    guard operationID != nil, !cancellationRequested,
          received <= totalDownloadBytes, received > lastReceivedBytes else { return }
    lastReceivedBytes = received
    publish(.init(
      recommendation: .recommended(descriptor),
      phase: .downloading(receivedBytes: received, totalBytes: totalDownloadBytes),
      lastError: nil
    ))
  }

  /// Runs before the voice model so that dictation is ready the moment this operation ends. A failure
  /// other than cancellation leaves the companion to its own retries and lets the voice model install.
  private func installCompanion() async throws {
    guard let companion else { return }
    let operation = operationID
    do {
      try await companion.install(reserve: descriptor.requiredCapacityBytes) { [weak self] received in
        Task { @MainActor in
          guard let self, self.operationID == operation else { return }
          self.publishReceived(received)
        }
      }
      publishReceived(companion.downloadBytes)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      try Task.checkCancellation()
    }
  }

  private func beginOperationSubscriptions() {
    operationID = UUID()
    managerReady = false
    cancellationRequested = false
    lastReceivedBytes = 0
    progressSubscription = manager.$byteProgress
      .compactMap { $0 }
      .sink { [weak self] progress in
        guard let self,
              progress.totalBytes == self.descriptor.downloadBytes,
              progress.receivedBytes >= 0,
              progress.receivedBytes <= progress.totalBytes else { return }
        self.publishReceived((self.companion?.downloadBytes ?? 0) + progress.receivedBytes)
      }
    stateSubscription = manager.$state
      .sink { [weak self] state in
        self?.publishManagerState(state)
      }
  }

  private func publishManagerState(
    _ state: EnhancedModelState,
    allowOutsideOperation: Bool = false
  ) {
    guard allowOutsideOperation
      || (operationID != nil && !cancellationRequested) else { return }
    switch state {
    case .notInstalled:
      publish(.init(
        recommendation: .recommended(descriptor),
        phase: .notInstalled,
        lastError: nil
      ))
    case .downloading(_):
      break // byteProgress is the authoritative live download phase.
    case .verifying:
      publish(.init(
        recommendation: .recommended(descriptor),
        phase: .verifying,
        lastError: nil
      ))
    case .installing:
      publish(.init(
        recommendation: .recommended(descriptor),
        phase: .installing,
        lastError: nil
      ))
    case .ready:
      managerReady = true
      guard activeOperation != nil || snapshot.phase != .installed else { return }
      publish(.init(
        recommendation: .recommended(descriptor),
        phase: .ready,
        lastError: nil
      ))
    case .updateAvailable:
      publish(.init(
        recommendation: .recommended(descriptor),
        phase: .updateAvailable,
        lastError: nil
      ))
    case .repairRequired(let message):
      publish(.init(
        recommendation: .recommended(descriptor),
        phase: .repairRequired(message: message),
        lastError: message
      ))
    case .removing:
      publish(.init(
        recommendation: .recommended(descriptor),
        phase: .removing,
        lastError: nil
      ))
    }
  }

  private func endOperation() {
    operationID = nil
    activeOperation = nil
    progressSubscription?.cancel()
    progressSubscription = nil
    stateSubscription?.cancel()
    stateSubscription = nil
  }

  private func checkCancellation() -> Bool {
    guard !Task.isCancelled, !cancellationRequested else {
      activeOperation = nil
      publish(.init(
        recommendation: .recommended(descriptor),
        phase: .cancelled,
        lastError: "Model operation cancelled."
      ))
      return false
    }
    return true
  }

  private func runStartupAndCalibration() async throws -> Bool {
    guard checkCancellation() else { return false }
    publish(.init(
      recommendation: .recommended(descriptor),
      phase: .starting,
      lastError: nil
    ))
    try await startup()
    guard checkCancellation() else { return false }
    publish(.init(
      recommendation: .recommended(descriptor),
      phase: .calibrating,
      lastError: nil
    ))
    try await calibrate()
    guard checkCancellation() else { return false }
    publishInstalled()
    return true
  }

  private func publishInstalled() {
    activeOperation = nil
    publish(.init(
      recommendation: .recommended(descriptor),
      phase: .installed,
      lastError: nil
    ))
  }

  private func runManagerOperation(
    operationKind: AdmittedModelInstallationOperation,
    initialPhase: AdmittedModelInstallPhase,
    runsStartupAndCalibration: Bool,
    requiresTransferCapacityPreflight: Bool,
    _ operation: @escaping @MainActor () async throws -> Void
  ) async {
    guard operationTask == nil else {
      publish(.init(
        recommendation: .recommended(descriptor),
        phase: .failed(message: "Another model operation is already running."),
        lastError: "Another model operation is already running."
      ))
      return
    }
    if requiresTransferCapacityPreflight {
      do {
        try manager.preflightTransferCapacity()
      } catch {
        publish(.init(
          recommendation: .recommended(descriptor),
          phase: .failed(message: error.localizedDescription),
          lastError: error.localizedDescription
        ))
        return
      }
    }
    activeOperation = operationKind
    companion?.setInstallerActive(true)
    defer { companion?.setInstallerActive(false) }
    beginOperationSubscriptions()
    publish(.init(
      recommendation: .recommended(descriptor),
      phase: initialPhase,
      lastError: nil
    ))
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.endOperation() }
      do {
        try await operation()
        guard !Task.isCancelled, !self.cancellationRequested else {
          self.activeOperation = nil
          self.publish(.init(
            recommendation: .recommended(self.descriptor),
            phase: .cancelled,
            lastError: "Model operation cancelled."
          ))
          return
        }
        guard !runsStartupAndCalibration || self.managerReady || self.manager.state == .ready else {
          self.activeOperation = nil
          self.publish(.init(
            recommendation: .recommended(self.descriptor),
            phase: .failed(message: "The model did not reach ready state."),
            lastError: "The model did not reach ready state."
          ))
          return
        }
        guard runsStartupAndCalibration else {
          self.activeOperation = nil
          self.publishManagerState(self.manager.state)
          return
        }
        _ = try await self.runStartupAndCalibration()
      } catch is CancellationError {
        self.activeOperation = nil
        self.publish(.init(
          recommendation: .recommended(self.descriptor),
          phase: .cancelled,
          lastError: "Model operation cancelled."
        ))
      } catch {
        self.activeOperation = nil
        if self.cancellationRequested || Task.isCancelled {
          self.publish(.init(
            recommendation: .recommended(self.descriptor),
            phase: .cancelled,
            lastError: "Model operation cancelled."
          ))
        } else if case .repairRequired(let message) = self.manager.state {
          self.publish(.init(
            recommendation: .recommended(self.descriptor),
            phase: .repairRequired(message: message),
            lastError: message
          ))
        } else {
          self.publish(.init(
            recommendation: .recommended(self.descriptor),
            phase: .failed(message: error.localizedDescription),
            lastError: error.localizedDescription
          ))
        }
      }
    }
    operationTask = task
    await task.value
    operationTask = nil
  }

  func install() async {
    await runManagerOperation(
      operationKind: .install,
      initialPhase: .downloading(
        receivedBytes: 0,
        totalBytes: totalDownloadBytes
      ),
      runsStartupAndCalibration: true,
      requiresTransferCapacityPreflight: true
    ) {
      try await self.installCompanion()
      try await self.manager.download()
    }
  }

  func repair() async {
    await runManagerOperation(
      operationKind: .repair,
      initialPhase: .downloading(
        receivedBytes: 0,
        totalBytes: totalDownloadBytes
      ),
      runsStartupAndCalibration: true,
      requiresTransferCapacityPreflight: true
    ) {
      try await self.installCompanion()
      try await self.manager.repair()
    }
  }

  func update() async {
    await runManagerOperation(
      operationKind: .update,
      initialPhase: .downloading(
        receivedBytes: 0,
        totalBytes: totalDownloadBytes
      ),
      runsStartupAndCalibration: true,
      requiresTransferCapacityPreflight: true
    ) {
      try await self.installCompanion()
      try await self.manager.update()
    }
  }

  func refresh() async {
    guard operationTask == nil else { return }
    beginOperationSubscriptions()
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.endOperation() }
      await self.manager.refreshState()
      guard self.checkCancellation() else { return }
      guard self.manager.state == .ready, self.snapshot.phase != .installed else { return }
      guard self.refreshRunsStartupAndCalibration else {
        self.publishInstalled()
        return
      }
      do {
        _ = try await self.runStartupAndCalibration()
      } catch is CancellationError {
        _ = self.checkCancellation()
      } catch {
        if self.cancellationRequested || Task.isCancelled {
          _ = self.checkCancellation()
        } else if case .repairRequired(let message) = self.manager.state {
          self.publish(.init(
            recommendation: .recommended(self.descriptor),
            phase: .repairRequired(message: message),
            lastError: message
          ))
        } else {
          self.publish(.init(
            recommendation: .recommended(self.descriptor),
            phase: .failed(message: error.localizedDescription),
            lastError: error.localizedDescription
          ))
        }
      }
    }
    operationTask = task
    await task.value
    operationTask = nil
  }

  func cancel() {
    guard let operationTask else { return }
    cancellationRequested = true
    operationTask.cancel()
  }

  func remove() async {
    await runManagerOperation(
      operationKind: .remove,
      initialPhase: .removing,
      runsStartupAndCalibration: false,
      requiresTransferCapacityPreflight: false
    ) {
      try await self.manager.deleteModel()
      await self.companion?.remove()
    }
  }
}
#endif
