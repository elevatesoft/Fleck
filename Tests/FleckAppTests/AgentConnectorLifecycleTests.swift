import FleckCore
import Foundation
import Testing

@testable import FleckApp

@Suite("AgentConnectorLifecycle")
struct AgentConnectorLifecycleTests {
  @Test func prepareInstallsOnceThenReusesTheVerifiedHelperWithoutWriting() throws {
    let fileSystem = RecordingInstallerFileSystem()
    let bundle = URL(fileURLWithPath: "/bundle/fleck-agent")
    let support = URL(fileURLWithPath: "/support")
    let unrelated = support.appendingPathComponent("AgentIntegrations/profiles.json")
    fileSystem.files[bundle.path] = Data("helper".utf8)
    fileSystem.files[unrelated.path] = Data("profiles".utf8)
    let installer = AgentBridgeInstaller(
      bundledHelperURL: bundle,
      applicationSupportURL: support,
      fileSystem: fileSystem,
      processRunner: SilentAgentProcessRunner(),
      installedVersion: "1.2.3"
    )

    let first = try installer.prepare()
    #expect(first == installer.installedHelperURL)
    #expect(fileSystem.writes > 0)
    fileSystem.resetMutations()

    let second = try installer.prepare()

    #expect(second == first)
    #expect(fileSystem.writes == 0)
    #expect(fileSystem.replacements == 0)
    #expect(fileSystem.directories == 0)
    #expect(fileSystem.files[unrelated.path] == Data("profiles".utf8))
  }

  @Test func prepareReplacesTheOwnedHelperWhenTheBundledBytesChange() throws {
    let fileSystem = RecordingInstallerFileSystem()
    let bundle = URL(fileURLWithPath: "/bundle/fleck-agent")
    let support = URL(fileURLWithPath: "/support")
    fileSystem.files[bundle.path] = Data("helper v1".utf8)
    let installer = AgentBridgeInstaller(
      bundledHelperURL: bundle,
      applicationSupportURL: support,
      fileSystem: fileSystem,
      processRunner: SilentAgentProcessRunner(),
      installedVersion: "1.2.3"
    )

    _ = try installer.prepare()
    let firstReceipt = try installer.receipt()
    fileSystem.files[bundle.path] = Data("helper v2".utf8)
    fileSystem.resetMutations()

    _ = try installer.prepare()

    #expect(fileSystem.files[installer.installedHelperURL.path] == Data("helper v2".utf8))
    #expect(fileSystem.writes > 0)
    #expect(try installer.receipt().sha256 != firstReceipt.sha256)
  }

  @Test func prepareUpdatesTheReceiptWhenTheBridgeVersionChanges() throws {
    let fileSystem = RecordingInstallerFileSystem()
    let bundle = URL(fileURLWithPath: "/bundle/fleck-agent")
    let support = URL(fileURLWithPath: "/support")
    fileSystem.files[bundle.path] = Data("helper".utf8)
    let installer = AgentBridgeInstaller(
      bundledHelperURL: bundle,
      applicationSupportURL: support,
      fileSystem: fileSystem,
      processRunner: SilentAgentProcessRunner(),
      installedVersion: "1.2.3"
    )
    _ = try installer.prepare()

    let updatedInstaller = AgentBridgeInstaller(
      bundledHelperURL: bundle,
      applicationSupportURL: support,
      fileSystem: fileSystem,
      processRunner: SilentAgentProcessRunner(),
      installedVersion: "1.2.4"
    )

    _ = try updatedInstaller.prepare()

    #expect(try updatedInstaller.receipt().installedVersion == "1.2.4")
    #expect(updatedInstaller.verifiedInstalledHelperURL() == updatedInstaller.installedHelperURL)
  }

  @Test func prepareRejectsAnUnownedDestinationWithoutChangingIt() throws {
    let fileSystem = RecordingInstallerFileSystem()
    let bundle = URL(fileURLWithPath: "/bundle/fleck-agent")
    let support = URL(fileURLWithPath: "/support")
    fileSystem.files[bundle.path] = Data("helper".utf8)
    let installer = AgentBridgeInstaller(
      bundledHelperURL: bundle,
      applicationSupportURL: support,
      fileSystem: fileSystem,
      processRunner: SilentAgentProcessRunner(),
      installedVersion: "1.2.3"
    )
    fileSystem.files[installer.installedHelperURL.path] = Data("external".utf8)

    #expect(throws: AgentBridgeInstallerError.destinationNotOwned) {
      try installer.prepare()
    }
    #expect(fileSystem.files[installer.installedHelperURL.path] == Data("external".utf8))
    #expect(fileSystem.writes == 0)
  }

  @Test func prepareFailsClosedWithoutThePackagedHelper() throws {
    let installer = AgentBridgeInstaller(
      bundledHelperURL: URL(fileURLWithPath: "/bundle/fleck-agent"),
      applicationSupportURL: URL(fileURLWithPath: "/support"),
      fileSystem: RecordingInstallerFileSystem(),
      processRunner: SilentAgentProcessRunner(),
      installedVersion: "1.2.3"
    )

    #expect(throws: AgentBridgeInstallerError.bundledHelperMissing) {
      try installer.prepare()
    }
  }

  @Test func asynchronousPreparationStaysOffMainThread() async throws {
    let fileSystem = RecordingInstallerFileSystem()
    let bundle = URL(fileURLWithPath: "/bundle/fleck-agent")
    fileSystem.files[bundle.path] = Data("helper".utf8)
    let installer = AgentBridgeInstaller(
      bundledHelperURL: bundle,
      applicationSupportURL: URL(fileURLWithPath: "/support"),
      fileSystem: fileSystem,
      processRunner: SilentAgentProcessRunner(),
      installedVersion: "1.2.3"
    )
    fileSystem.observedMainThread.removeAll()

    _ = try await installer.prepareAsync()

    #expect(!fileSystem.observedMainThread.isEmpty)
    #expect(fileSystem.observedMainThread.allSatisfy { !$0 })
  }

  @Test @MainActor func fixtureCreationDoesNotPrepareTheConnectorEagerly() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let probe = PreparationProbe()

    let state = AppState(
      store: LocalStore(rootURL: root),
      prepareAgentConnector: { try await probe.prepare() }
    )
    await state.waitUntilInitialLoad()

    #expect(probe.calls == 0)
    #expect(state.agentConnectorLifecycleStatus == .pending)
    #expect(state.isAgentConnectorInstalled == false)
  }

  @Test @MainActor func concurrentReadinessRequestsShareOnePreparation() async {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let gate = PreparationGate()
    let state = AppState(
      store: LocalStore(rootURL: root),
      prepareAgentConnector: { try await gate.prepare() }
    )
    await state.waitUntilInitialLoad()
    state.agentCleanupError = "Unrelated revoke failure"

    let first = Task { await state.prepareAgentConnector() }
    await gate.waitUntilEntered()
    #expect(state.agentConnectorLifecycleStatus == .preparing)
    #expect(state.isAgentConnectorPreparing)
    let second = Task { await state.prepareAgentConnector() }
    await Task.yield()
    await gate.release()
    await first.value
    await second.value

    #expect(gate.calls == 1)
    #expect(state.agentConnectorLifecycleStatus == .ready)
    #expect(state.isAgentConnectorReady)
    #expect(state.isAgentConnectorInstalled)
    #expect(state.agentCleanupError == "Unrelated revoke failure")
  }

  @Test @MainActor func failedReadinessReportsFailureAndExplicitRetrySucceeds() async {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let probe = PreparationProbe(failingAttempts: 1)
    let state = AppState(
      store: LocalStore(rootURL: root),
      prepareAgentConnector: { try await probe.prepare() }
    )
    await state.waitUntilInitialLoad()
    state.agentCleanupError = "Unrelated revoke failure"

    await state.prepareAgentConnector()

    #expect(state.agentConnectorLifecycleStatus == .failed("Connector unavailable"))
    #expect(state.agentConnectorLifecycleMessage == "Connector unavailable")
    #expect(state.isAgentConnectorInstalled == false)
    #expect(state.agentCleanupError == "Unrelated revoke failure")

    await state.installAgentBridge()

    #expect(probe.calls == 2)
    #expect(state.agentConnectorLifecycleStatus == .ready)
    #expect(state.isAgentConnectorInstalled)
    #expect(state.agentCleanupError == "Unrelated revoke failure")
  }

  @Test @MainActor func automaticPreparationLeavesUnrelatedAgentErrorsAlone() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let gate = PreparationGate()
    let state = AppState(
      store: LocalStore(rootURL: root),
      prepareAgentConnector: { try await gate.prepare() },
      automaticallyPreparesAgentConnector: true
    )
    await gate.waitUntilEntered()
    await state.waitUntilInitialLoad()
    state.agentCleanupError = "Unrelated provisioning failure"
    await gate.release()

    let deadline = ContinuousClock.now + .seconds(2)
    while state.agentConnectorLifecycleStatus != .ready, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }

    #expect(state.agentConnectorLifecycleStatus == .ready)
    #expect(state.agentCleanupError == "Unrelated provisioning failure")
    #expect(gate.calls == 1)
  }
}

private func temporaryRoot() -> URL {
  FileManager.default.temporaryDirectory
    .appendingPathComponent("AgentConnectorLifecycle-\(UUID().uuidString)", isDirectory: true)
}

private enum PreparationFailure: LocalizedError {
  case unavailable

  var errorDescription: String? { "Connector unavailable" }
}

@MainActor
private final class PreparationProbe {
  private var remainingFailures: Int
  private(set) var calls = 0

  init(failingAttempts: Int = 0) {
    remainingFailures = failingAttempts
  }

  func prepare() async throws -> URL {
    calls += 1
    if remainingFailures > 0 {
      remainingFailures -= 1
      throw PreparationFailure.unavailable
    }
    return URL(fileURLWithPath: "/tmp/fleck")
  }
}

@MainActor
private final class PreparationGate {
  private(set) var calls = 0
  private var entered: [CheckedContinuation<Void, Never>] = []
  private var released: [CheckedContinuation<Void, Never>] = []

  func prepare() async throws -> URL {
    calls += 1
    entered.forEach { $0.resume() }
    entered.removeAll()
    await withCheckedContinuation { released.append($0) }
    return URL(fileURLWithPath: "/tmp/fleck")
  }

  func waitUntilEntered() async {
    if calls > 0 { return }
    await withCheckedContinuation { entered.append($0) }
  }

  func release() {
    released.forEach { $0.resume() }
    released.removeAll()
  }
}

private final class RecordingInstallerFileSystem: AgentBridgeInstallerFileSystem,
  @unchecked Sendable
{
  var files: [String: Data] = [:]
  private(set) var writes = 0
  private(set) var replacements = 0
  private(set) var directories = 0
  var observedMainThread: [Bool] = []

  func resetMutations() {
    writes = 0
    replacements = 0
    directories = 0
  }

  func data(at url: URL) throws -> Data {
    observedMainThread.append(Thread.isMainThread)
    guard let data = files[url.path] else { throw CocoaError(.fileNoSuchFile) }
    return data
  }

  func fileExists(at url: URL) -> Bool {
    observedMainThread.append(Thread.isMainThread)
    return files[url.path] != nil
  }

  func createDirectory(at url: URL) throws {
    observedMainThread.append(Thread.isMainThread)
    directories += 1
  }

  func write(_ data: Data, to url: URL) throws {
    observedMainThread.append(Thread.isMainThread)
    writes += 1
    files[url.path] = data
  }

  func replaceItem(at destination: URL, with staging: URL) throws {
    observedMainThread.append(Thread.isMainThread)
    replacements += 1
    files[destination.path] = files.removeValue(forKey: staging.path)
  }

  func removeItem(at url: URL) throws {
    observedMainThread.append(Thread.isMainThread)
    files.removeValue(forKey: url.path)
  }

  func makeExecutable(at url: URL) throws {
    observedMainThread.append(Thread.isMainThread)
  }
}

private struct SilentAgentProcessRunner: AgentBridgeProcessRunning {
  func run(executable: URL, arguments: [String], stdin: Data?) throws {}
}
