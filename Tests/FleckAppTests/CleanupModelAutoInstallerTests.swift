import Foundation
import Testing

@testable import FleckApp

@MainActor
private final class Harness {
  var phase = AdmittedModelInstallPhase.notInstalled
  var identity: String? = CleanupModelAutoInstaller.modelID
  var dictationOn = true
  var busyChecks: [Bool] = []
  var declined = false
  var installs = 0
  var sleeps: [Duration] = []
  var onSleep: (() -> Void)?

  func make() -> CleanupModelAutoInstaller {
    CleanupModelAutoInstaller(dependencies: .init(
      phase: { self.phase },
      identity: { self.identity },
      install: { self.installs += 1 },
      isDictationOn: { self.dictationOn },
      isDictationBusy: { self.busyChecks.isEmpty ? false : self.busyChecks.removeFirst() },
      isDeclined: { self.declined },
      setDeclined: { self.declined = $0 },
      sleep: { duration in await self.record(duration) }
    ))
  }

  func record(_ duration: Duration) {
    sleeps.append(duration)
    onSleep?()
  }

  func declineWhileSleeping() { declined = true }
}

@Test @MainActor
func missingCleanupModelStartsOnceAfterTheSettleDelay() async {
  let harness = Harness()
  let installer = harness.make()

  #expect(await installer.evaluate() == .started)

  #expect(harness.installs == 1)
  #expect(harness.sleeps == [CleanupModelAutoInstaller.settleDelay])
}

@Test @MainActor
func autoInstallWaitsForDictationToBeIdle() async {
  let harness = Harness()
  harness.busyChecks = [true, true, false]
  let installer = harness.make()

  #expect(await installer.evaluate() == .started)

  #expect(harness.installs == 1)
  #expect(harness.sleeps == [
    CleanupModelAutoInstaller.settleDelay,
    CleanupModelAutoInstaller.busyRecheck,
    CleanupModelAutoInstaller.busyRecheck,
  ])
}

@Test @MainActor
func autoInstallGivesUpWhenDictationStaysBusy() async {
  let harness = Harness()
  harness.busyChecks = Array(repeating: true, count: 100)
  let installer = harness.make()

  #expect(await installer.evaluate() == .skipped(.busy))
  #expect(harness.installs == 0)
}

@Test @MainActor
func autoInstallSkipsWhenItShouldNotStart() async {
  for (name, configure, expected) in [
    ("dictation off", { (h: Harness) in h.dictationOn = false }, CleanupModelAutoInstaller.Reason.dictationOff),
    ("declined", { (h: Harness) in h.declined = true }, .declined),
    ("other model", { (h: Harness) in h.identity = "mlx-community/gemma-3-1b-it-8bit" }, .otherModel),
    ("installed", { (h: Harness) in h.phase = .installed }, .notMissing),
    ("downloading", { (h: Harness) in h.phase = .downloading(receivedBytes: 1, totalBytes: 2) }, .notMissing),
    ("cancelled", { (h: Harness) in h.phase = .cancelled }, .notMissing),
    ("not enough disk", { (h: Harness) in h.phase = .unsupported(summary: "Needs 6.07 GB free disk space", message: "") }, .notMissing),
  ] as [(String, (Harness) -> Void, CleanupModelAutoInstaller.Reason)] {
    let harness = Harness()
    configure(harness)
    let installer = harness.make()

    #expect(await installer.evaluate() == .skipped(expected), Comment(rawValue: name))
    #expect(harness.installs == 0, Comment(rawValue: name))
    #expect(harness.sleeps.isEmpty, Comment(rawValue: name))
  }
}

@Test @MainActor
func failedInstallRetriesOnceMoreThenStops() async {
  let harness = Harness()
  harness.phase = .failed(message: "network")
  let installer = harness.make()

  #expect(await installer.evaluate() == .started)
  #expect(await installer.evaluate() == .started)
  #expect(await installer.evaluate() == .skipped(.attemptsExhausted))
  #expect(harness.installs == 2)
}

@Test @MainActor
func reevaluatesPreconditionsAfterWaiting() async {
  let harness = Harness()
  let installer = CleanupModelAutoInstaller(dependencies: .init(
    phase: { harness.phase },
    identity: { harness.identity },
    install: { harness.installs += 1 },
    isDictationOn: { harness.dictationOn },
    isDictationBusy: { false },
    isDeclined: { harness.declined },
    setDeclined: { harness.declined = $0 },
    sleep: { _ in await harness.declineWhileSleeping() }
  ))

  #expect(await installer.evaluate() == .skipped(.declined))
  #expect(harness.installs == 0)
}

@Test @MainActor
func installedOrDictationOffWhileWaitingStopsTheInstall() async {
  let harness = Harness()
  harness.busyChecks = [true]
  harness.onSleep = { harness.phase = .installed }
  let installer = harness.make()

  #expect(await installer.evaluate() == .skipped(.notMissing))
  #expect(harness.installs == 0)
}

@Test @MainActor
func cancelledEvaluationDoesNotInstall() async {
  let harness = Harness()
  let installer = harness.make()
  let task = Task { @MainActor in await installer.evaluate() }
  task.cancel()

  #expect(await task.value == .skipped(.cancelled))
  #expect(harness.installs == 0)
}

@Test @MainActor
func userCancelOrRemoveSuppressesAndInstallClearsIt() {
  let harness = Harness()
  let installer = harness.make()

  installer.observe(.cancelled)
  #expect(harness.declined)
  installer.observe(.installed)
  #expect(!harness.declined)
  installer.observe(.removing)
  #expect(harness.declined)
  installer.observe(.downloading(receivedBytes: 1, totalBytes: 2))
  #expect(harness.declined)
}

@Test @MainActor
func failedAttemptThatMovedBytesDoesNotUseUpTheAttemptBudget() async {
  let harness = Harness()
  let installer = harness.make()

  for round in 0..<5 {
    harness.phase = .notInstalled
    #expect(await installer.evaluate() == .started, Comment(rawValue: "round \(round)"))
    installer.observe(.downloading(receivedBytes: Int64(round) * 10_000_000, totalBytes: 3_000_000_000))
    installer.observe(.downloading(receivedBytes: Int64(round + 1) * 10_000_000, totalBytes: 3_000_000_000))
    harness.phase = .failed(message: "network")
    installer.observe(harness.phase)
  }

  #expect(harness.installs == 5)
  #expect(installer.attempts == 0)
}

@Test @MainActor
func failedAttemptsWithoutBytesStillRunOutOfAttempts() async {
  let harness = Harness()
  let installer = harness.make()

  for _ in 0..<2 {
    harness.phase = .notInstalled
    #expect(await installer.evaluate() == .started)
    installer.observe(.downloading(receivedBytes: 500, totalBytes: 3_000_000_000))
    harness.phase = .failed(message: "network")
    installer.observe(harness.phase)
  }

  #expect(await installer.evaluate() == .skipped(.attemptsExhausted))
}


@Test @MainActor
func jumpingOverAlreadyDownloadedBytesIsNotCreditedAsProgress() async {
  let harness = Harness()
  let installer = harness.make()

  for _ in 0..<2 {
    harness.phase = .notInstalled
    #expect(await installer.evaluate() == .started)
    installer.observe(.downloading(receivedBytes: 10_000, totalBytes: 3_000_000_000))
    installer.observe(.downloading(receivedBytes: 2_000_000_000, totalBytes: 3_000_000_000))
    harness.phase = .failed(message: "offline")
    installer.observe(harness.phase)
  }

  #expect(await installer.evaluate() == .skipped(.attemptsExhausted))
}

@Test @MainActor
func skippingAlreadyStagedFilesAfterAFailureIsNotCreditedAsProgress() async {
  let harness = Harness()
  let installer = harness.make()

  harness.phase = .notInstalled
  #expect(await installer.evaluate() == .started)
  for bytes in stride(from: Int64(0), through: 40_000_000, by: 4_000_000) {
    installer.observe(.downloading(receivedBytes: bytes, totalBytes: 3_100_000_000))
  }
  harness.phase = .failed(message: "HTTP 503")
  installer.observe(harness.phase)
  #expect(installer.attempts == 0)

  for _ in 0..<2 {
    harness.phase = .notInstalled
    #expect(await installer.evaluate() == .started)
    installer.observe(.downloading(receivedBytes: 5_000, totalBytes: 3_100_000_000))
    installer.observe(.downloading(receivedBytes: 4_700_000, totalBytes: 3_100_000_000))
    installer.observe(.downloading(receivedBytes: 38_000_000, totalBytes: 3_100_000_000))
    harness.phase = .failed(message: "HTTP 503")
    installer.observe(harness.phase)
  }

  #expect(await installer.evaluate() == .skipped(.attemptsExhausted))
}

