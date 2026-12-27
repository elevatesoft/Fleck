import Foundation

@MainActor
final class CleanupModelAutoInstaller {
  static let modelID = "mlx-community/gemma-3-4b-it-qat-4bit"
  static let settleDelay: Duration = .seconds(20)
  static let busyRecheck: Duration = .seconds(30)
  static let maximumBusyRechecks = 20
  static let maximumAttemptsPerLaunch = 2

  enum Outcome: Equatable {
    case started
    case skipped(Reason)
  }

  enum Reason: Equatable {
    case dictationOff
    case declined
    case notMissing
    case otherModel
    case busy
    case alreadyRunning
    case attemptsExhausted
    case cancelled
  }

  struct Dependencies {
    var phase: @MainActor () -> AdmittedModelInstallPhase
    var identity: @MainActor () -> String?
    var install: @MainActor () -> Void
    var isDictationOn: @MainActor () -> Bool
    var isDictationBusy: @MainActor () -> Bool
    var isDeclined: @MainActor () -> Bool
    var setDeclined: @MainActor (Bool) -> Void
    var sleep: @Sendable (Duration) async -> Void
  }

  private let dependencies: Dependencies
  private var isEvaluating = false
  private(set) var attempts = 0
  private var attemptInFlight = false
  private var lastReceived: Int64?
  private var attemptProgressBytes: Int64 = 0
  private var highestReceivedThisAttempt: Int64 = 0
  private var bestReceivedAcrossAttempts: Int64 = 0
  static let maximumStepBytes: Int64 = 64 * 1_048_576
  static let creditedProgressBytes: Int64 = 1_048_576

  init(dependencies: Dependencies) {
    self.dependencies = dependencies
  }

  static func userDefaultsDeclined(_ defaults: UserDefaults = .standard) -> (get: @MainActor () -> Bool, set: @MainActor (Bool) -> Void) {
    let key = "fleck.cleanupModelAutoInstall.declined"
    return ({ @MainActor in defaults.bool(forKey: key) }, { @MainActor in defaults.set($0, forKey: key) })
  }

  func observe(_ phase: AdmittedModelInstallPhase) {
    switch phase {
    case .downloading(let received, _):
      if attemptInFlight, let last = lastReceived, received > last, received - last <= Self.maximumStepBytes {
        attemptProgressBytes += received - last
      }
      lastReceived = received
      if attemptInFlight { highestReceivedThisAttempt = max(highestReceivedThisAttempt, received) }
    case .failed:
      if attemptInFlight, attemptProgressBytes >= Self.creditedProgressBytes,
        highestReceivedThisAttempt >= bestReceivedAcrossAttempts + Self.creditedProgressBytes
      {
        attempts = max(0, attempts - 1)
      }
      if attemptInFlight {
        bestReceivedAcrossAttempts = max(bestReceivedAcrossAttempts, highestReceivedThisAttempt)
      }
      attemptInFlight = false
    case .cancelled, .removing:
      attemptInFlight = false
      dependencies.setDeclined(true)
    case .installed:
      attemptInFlight = false
      dependencies.setDeclined(false)
    default:
      break
    }
  }

  @discardableResult
  func evaluate() async -> Outcome {
    guard !isEvaluating else { return .skipped(.alreadyRunning) }
    isEvaluating = true
    defer { isEvaluating = false }

    if let reason = skipReason() { return .skipped(reason) }
    await dependencies.sleep(Self.settleDelay)
    var rechecks = 0
    while true {
      if Task.isCancelled { return .skipped(.cancelled) }
      if let reason = skipReason() { return .skipped(reason) }
      if !dependencies.isDictationBusy() { break }
      guard rechecks < Self.maximumBusyRechecks else { return .skipped(.busy) }
      rechecks += 1
      await dependencies.sleep(Self.busyRecheck)
    }
    attempts += 1
    attemptInFlight = true
    lastReceived = nil
    attemptProgressBytes = 0
    highestReceivedThisAttempt = 0
    dependencies.install()
    return .started
  }

  private func skipReason() -> Reason? {
    guard dependencies.isDictationOn() else { return .dictationOff }
    guard !dependencies.isDeclined() else { return .declined }
    guard attempts < Self.maximumAttemptsPerLaunch else { return .attemptsExhausted }
    guard dependencies.identity() == Self.modelID else { return .otherModel }
    switch dependencies.phase() {
    case .notInstalled, .failed:
      return nil
    default:
      return .notMissing
    }
  }
}
