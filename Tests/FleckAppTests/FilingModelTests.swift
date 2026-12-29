#if CLEAN_DICTATION_ENHANCED_CANDIDATE
import Combine
import CryptoKit
import FleckFiling
import Foundation
import Testing
import os

@testable import FleckApp

private func sha(_ data: Data) -> String {
  SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// Two small "publisher files" and a recipe that rebuilds weights out of slices of them.
private struct Fixture {
  static let publisher = ["e5": Data("header-ALPHA-BETA".utf8), "ce": Data("header-GAMMA".utf8)]
  static let graph = Data("graph".utf8)
  let base = FileManager.default.temporaryDirectory.appendingPathComponent("filing-" + UUID().uuidString)
  var skeleton: URL { base.appendingPathComponent("skeleton") }
  var root: URL { base.appendingPathComponent("installed") }
  let recipe: FilingModelRecipe

  init(revision: String = "1") throws {
    var sources: [[String: Any]] = []
    var files: [[String: Any]] = []
    for (index, name) in ["e5", "ce"].enumerated() {
      let data = Self.publisher[name]!
      let literal = Data("layout\(revision)".utf8)
      let weight = literal + data.dropFirst(7)
      sources.append(["url": "https://huggingface.co/test/\(name)/resolve/pin/model.safetensors",
        "bytes": data.count, "sha256": sha(data)])
      files.append(["path": "\(name).mlmodelc/weights/weight.bin", "bytes": weight.count, "sha256": sha(weight),
        "source": index, "segments": [literal.base64EncodedString(), [7, data.count - 7]] as [Any]])
    }
    files.append(["path": "vocab.txt", "bytes": Self.graph.count, "sha256": sha(Self.graph)])
    let json = try JSONSerialization.data(withJSONObject: ["sources": sources, "files": files])
    try FileManager.default.createDirectory(at: base.appendingPathComponent("skeleton"), withIntermediateDirectories: true)
    try json.write(to: base.appendingPathComponent("skeleton/recipe.json"))
    try Self.graph.write(to: base.appendingPathComponent("skeleton/vocab.txt"))
    recipe = try FilingModelRecipe.load(from: base.appendingPathComponent("skeleton/recipe.json"))
  }

  func store(_ transport: FakePublisher, free: Int64 = .max) -> FilingModelStore {
    FilingModelStore(recipe: recipe, skeleton: skeleton, root: root, capacity: { free },
      transport: { quiet in
        transport.quiet.withLock { $0.append(quiet) }
        return transport
      })
  }

  func cleanup() { try? FileManager.default.removeItem(at: base) }
}

private final class FakePublisher: ModelDownloading {
  enum Answer: Sendable { case serve, offline, damaged, hang }
  let answers = OSAllocatedUnfairLock<[String: Answer]>(initialState: [:])
  let requested = OSAllocatedUnfairLock<[String]>(initialState: [])
  let quiet = OSAllocatedUnfairLock<[Bool]>(initialState: [])

  func sessionProducedResumeToken(for data: Data, remoteURL: URL) -> ModelResumeToken? { nil }

  func download(
    from remoteURL: URL, resumeToken: ModelResumeToken?,
    progress: @escaping @Sendable (Int64, Int64) -> Void
  ) async throws -> ModelDownloadResult {
    let name = remoteURL.pathComponents[2]
    requested.withLock { $0.append(name) }
    var data = Fixture.publisher[name]!
    switch answers.withLock({ $0[name] ?? .serve }) {
    case .serve: break
    case .offline: throw ModelDownloadError.failed("Offline.")
    case .damaged: data[data.startIndex] ^= 1
    case .hang:
      try? await Task.sleep(for: .seconds(60))
      throw ModelDownloadError.cancelled(resumeData: nil)
    }
    progress(Int64(data.count), Int64(data.count))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try data.write(to: url)
    return ModelDownloadResult(temporaryURL: url, resumeData: nil)
  }
}

private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
  for _ in 0..<500 {
    if await condition() { return }
    try? await Task.sleep(for: .milliseconds(10))
  }
  Issue.record("timed out")
}

@Test func filingModelsAssembleFromThePublishersFilesAndLeaveNoDownloads() async throws {
  let fixture = try Fixture()
  defer { fixture.cleanup() }
  let store = fixture.store(FakePublisher())
  let received = OSAllocatedUnfairLock<[Int64]>(initialState: [])
  try await store.install(quiet: false) { bytes in received.withLock { $0.append(bytes) } }
  #expect(store.isInstalled)
  #expect(await store.verifyInstalled())
  #expect(received.withLock { $0.last } == fixture.recipe.downloadBytes)
  #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.path) == [fixture.recipe.identifier])
}

@Test(arguments: [FakePublisher.Answer.offline, .damaged])
private func aFailedFilingDownloadInstallsNothingAndARetryKeepsVerifiedParts(_ answer: FakePublisher.Answer) async throws {
  let fixture = try Fixture()
  defer { fixture.cleanup() }
  let publisher = FakePublisher()
  publisher.answers.withLock { $0["ce"] = answer }
  let store = fixture.store(publisher)
  await #expect(throws: (any Error).self) { try await store.install(quiet: true) { _ in } }
  #expect(!store.isInstalled)
  #expect(!FileManager.default.fileExists(atPath: store.directory.path))

  publisher.answers.withLock { $0 = [:] }
  try await store.install(quiet: true) { _ in }
  #expect(store.isInstalled)
  #expect(publisher.requested.withLock { $0 } == ["e5", "ce", "ce"])
}

@Test func anInterruptedFilingDownloadResumesWithoutRepeatingFinishedParts() async throws {
  let fixture = try Fixture()
  defer { fixture.cleanup() }
  let publisher = FakePublisher()
  publisher.answers.withLock { $0["ce"] = .hang }
  let store = fixture.store(publisher)
  let first = Task { try await store.install(quiet: false) { _ in } }
  await waitUntil { publisher.requested.withLock { $0.count } == 2 }
  first.cancel()
  await #expect(throws: CancellationError.self) { try await first.value }
  #expect(!store.isInstalled)
  publisher.answers.withLock { $0 = [:] }
  try await store.install(quiet: false) { _ in }
  #expect(publisher.requested.withLock { $0 } == ["e5", "ce", "ce"])
}

@Test func aDamagedInstalledFilingModelIsDeletedAndFetchedAgain() async throws {
  let fixture = try Fixture()
  defer { fixture.cleanup() }
  let publisher = FakePublisher()
  let store = fixture.store(publisher)
  try await store.install(quiet: false) { _ in }
  let weight = store.directory.appendingPathComponent("e5.mlmodelc/weights/weight.bin")
  var bytes = try Data(contentsOf: weight)
  bytes[0] ^= 1
  try bytes.write(to: weight)
  #expect(await store.verifyInstalled() == false)
  #expect(!store.isInstalled)
  try await store.install(quiet: false) { _ in }
  #expect(await store.verifyInstalled())
}

@Test func anUpgradeWithNewFilingModelsReplacesTheOldOnesAndRemovalLeavesNothing() async throws {
  let old = try Fixture(revision: "1")
  let new = try Fixture(revision: "2")
  defer { old.cleanup(); new.cleanup() }
  try await old.store(FakePublisher()).install(quiet: false) { _ in }
  let upgraded = FilingModelStore(recipe: new.recipe, skeleton: new.skeleton, root: old.root,
    capacity: { .max }, transport: { _ in FakePublisher() })
  #expect(!upgraded.isInstalled)
  try await upgraded.install(quiet: true) { _ in }
  #expect(try FileManager.default.contentsOfDirectory(atPath: old.root.path) == [new.recipe.identifier])
  await upgraded.remove()
  #expect(!FileManager.default.fileExists(atPath: old.root.path))
}

@Test func filingModelsAreNotFetchedWithoutRoomForThemAndWhatFollows() async throws {
  let fixture = try Fixture()
  defer { fixture.cleanup() }
  let publisher = FakePublisher()
  let needed = fixture.recipe.downloadBytes + fixture.recipe.installedBytes
  let store = fixture.store(publisher, free: needed + 99)
  await #expect(throws: FilingModelError.insufficientSpace) {
    try await store.install(quiet: false, reserve: 100) { _ in }
  }
  #expect(publisher.requested.withLock { $0 }.isEmpty)
}

@Test func theQuietFilingDownloadRefusesMeteredAndLowDataConnections() throws {
  let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../Sources/FleckApp/FilingModelStore.swift"), encoding: .utf8)
  #expect(source.contains("configuration.allowsExpensiveNetworkAccess = !quiet"))
  #expect(source.contains("configuration.allowsConstrainedNetworkAccess = !quiet"))
}

private struct NoEngine: FilingDeciding {
  var state: FilingEngineState { .ready }
  func index(_ notes: [FilingNote]) {}
  func decide(_ capture: String, history: [FilingFeedback]) async -> FilingDecision { .hold(.unavailable, lead: nil) }
  func secondTopicCheck(_ text: String, destination: String, byRules: Bool) async -> SecondTopicResult { .file }
  func judge(_ capture: String, held: FilingJudgeReason?) async -> String? { nil }
  func judgeMayReopen(_ text: String, destination: String, held: SecondTopicHold) async -> Bool { false }
  func hasStrayPiece(_ text: String, destination: String) async -> Bool { false }
}

@MainActor
private final class Clock {
  var now = ContinuousClock().now
  var busy = false
  var pauses: [Duration] = []
}

@Test @MainActor
func theQuietFetchWaitsForVoiceAndDictationBacksOffAndReturnsWithTheNetwork() async throws {
  let fixture = try Fixture()
  defer { fixture.cleanup() }
  let publisher = FakePublisher()
  publisher.answers.withLock { $0["e5"] = .offline }
  let clock = Clock()
  let instant = OSAllocatedUnfairLock(initialState: ContinuousClock().now)
  let pauses = OSAllocatedUnfairLock<[Duration]>(initialState: [])
  let fetcher = FilingModelFetcher(
    store: fixture.store(publisher),
    now: { instant.withLock { $0 } },
    sleep: { delay in
      if let delay {
        pauses.withLock { $0.append(delay) }
        // Each pause passes at once until the longest has been seen twice.
        if pauses.withLock({ $0.filter { $0 == FilingModelFetcher.retryDelays[2] }.count }) < 2,
          delay != FilingModelFetcher.busyRecheck {
          instant.withLock { $0 = $0.advanced(by: delay) }
          return
        }
      }
      try? await Task.sleep(for: .seconds(60))
    },
    watchesNetwork: false,
    makeEngine: { _ in NoEngine() })
  defer { fetcher.stop() }
  let voice = CurrentValueSubject<Bool, Never>(false)
  var changes = 0
  fetcher.start(voice: voice, isDictationBusy: { clock.busy }, onChange: { changes += 1 })
  try await Task.sleep(for: .milliseconds(50))
  #expect(publisher.requested.withLock { $0 }.isEmpty)
  #expect(fetcher.engine.state == .missing([]))

  clock.busy = true
  voice.send(true)
  await waitUntil { pauses.withLock { $0.last } == FilingModelFetcher.busyRecheck }
  #expect(publisher.requested.withLock { $0 }.isEmpty)

  clock.busy = false
  fetcher.kick()
  await waitUntil { pauses.withLock { $0.filter { $0 == FilingModelFetcher.retryDelays[2] }.count } == 2 }
  let delays = FilingModelFetcher.retryDelays
  #expect(pauses.withLock { $0.filter { $0 != FilingModelFetcher.busyRecheck } } == delays + [delays[2]])
  #expect(publisher.quiet.withLock { $0.allSatisfy { $0 } })

  publisher.answers.withLock { $0 = [:] }
  fetcher.networkChanged(online: false)
  fetcher.networkChanged(online: true)
  await waitUntil { fetcher.isInstalled }
  await waitUntil { changes == 1 }
  #expect(fetcher.engine.state == .ready)

  await fetcher.remove()
  #expect(fetcher.engine.state == .missing([]))
}

@Test @MainActor
func aDictationStartingDuringAQuietFetchStopsItUntilIdle() async throws {
  let fixture = try Fixture()
  defer { fixture.cleanup() }
  let publisher = FakePublisher()
  publisher.answers.withLock { $0["e5"] = .hang }
  let clock = Clock()
  let pauses = OSAllocatedUnfairLock<[Duration?]>(initialState: [])
  let fetcher = FilingModelFetcher(
    store: fixture.store(publisher),
    sleep: { delay in
      pauses.withLock { $0.append(delay) }
      try? await Task.sleep(for: .seconds(60))
    },
    watchesNetwork: false,
    makeEngine: { _ in NoEngine() })
  defer { fetcher.stop() }
  fetcher.start(voice: CurrentValueSubject<Bool, Never>(true), isDictationBusy: { clock.busy }, onChange: {})
  await waitUntil { !publisher.requested.withLock { $0 }.isEmpty }

  clock.busy = true
  await waitUntil { pauses.withLock { $0.last } == FilingModelFetcher.busyRecheck }
  #expect(!fetcher.isInstalled)

  publisher.answers.withLock { $0 = [:] }
  clock.busy = false
  fetcher.kick()
  await waitUntil { fetcher.isInstalled }
  await waitUntil { fetcher.engine.state == .ready }
}

@Test @MainActor
func aDamagedInstallationFoundAtLaunchIsFetchedAgain() async throws {
  let fixture = try Fixture()
  defer { fixture.cleanup() }
  let publisher = FakePublisher()
  let store = fixture.store(publisher)
  try await store.install(quiet: false) { _ in }
  let files = try #require(FileManager.default.enumerator(at: store.directory, includingPropertiesForKeys: nil))
  let file = try #require(files.compactMap { $0 as? URL }.first { $0.lastPathComponent == "weight.bin" })
  var bytes = try Data(contentsOf: file)
  bytes[bytes.startIndex] ^= 1
  try bytes.write(to: file)
  publisher.requested.withLock { $0 = [] }

  let fetcher = FilingModelFetcher(store: fixture.store(publisher), makeEngine: { _ in NoEngine() })
  defer { fetcher.stop() }
  fetcher.start(voice: CurrentValueSubject<Bool, Never>(true), isDictationBusy: { false }, onChange: {})
  await waitUntil { !publisher.requested.withLock { $0 }.isEmpty }
  await waitUntil { fetcher.engine.state == .ready }
}

@MainActor
private final class Companion: AdmittedModelCompanion {
  enum Outcome { case succeeds, fails, cancels }
  var outcome = Outcome.succeeds
  var downloadBytes: Int64 { 100 }
  var isInstalled = false
  var events: [String] = []

  func setInstallerActive(_ active: Bool) { events.append(active ? "active" : "idle") }

  func install(reserve: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws {
    events.append("install")
    switch outcome {
    case .succeeds:
      progress(100)
      isInstalled = true
    case .fails: throw URLError(.notConnectedToInternet)
    case .cancels: throw CancellationError()
    }
  }

  func remove() async {
    events.append("remove")
    isInstalled = false
  }
}

@Test(arguments: [Companion.Outcome.succeeds, .fails]) @MainActor
private func theVoiceInstallBringsFilingAlongOnOneProgressBar(_ outcome: Companion.Outcome) async throws {
  let descriptor = TestDescriptors.tinyAdmittedASR
  let fixture = try TestManagers.manager(
    descriptor: descriptor, artifactIdentity: TestArtifacts.identity(matching: descriptor),
    manifest: TestManifests.tiny, transport: ModelDownloadingProbe(bytes: TestFixtures.tinyBytes))
  defer { fixture.cleanup() }
  let companion = Companion()
  companion.outcome = outcome
  let installer = try EnhancedModelManagerInstaller(
    manager: fixture.manager, descriptor: descriptor, startup: {}, calibrate: {}, companion: companion)

  await installer.install()

  #expect(installer.snapshot.phase == .installed)
  #expect(companion.events == ["active", "install", "idle"])
  let downloads = installer.phaseHistory.compactMap { phase -> [Int64]? in
    if case .downloading(let received, let total) = phase { [received, total] } else { nil }
  }
  #expect(downloads.first == [0, 108])
  #expect(downloads.last == [108, 108])
  #expect(downloads.allSatisfy { $0[1] == 108 })

  await installer.remove()
  #expect(companion.events.suffix(3) == ["active", "remove", "idle"])
}

@Test @MainActor
func pausingDuringTheFilingPartCancelsTheWholeInstall() async throws {
  let descriptor = TestDescriptors.tinyAdmittedASR
  let transport = ModelDownloadingProbe(bytes: TestFixtures.tinyBytes)
  let fixture = try TestManagers.manager(
    descriptor: descriptor, artifactIdentity: TestArtifacts.identity(matching: descriptor),
    manifest: TestManifests.tiny, transport: transport)
  defer { fixture.cleanup() }
  let companion = Companion()
  companion.outcome = .cancels
  let installer = try EnhancedModelManagerInstaller(
    manager: fixture.manager, descriptor: descriptor, startup: {}, calibrate: {}, companion: companion)
  await installer.install()
  #expect(installer.snapshot.phase == .cancelled)
  #expect(fixture.manager.state == .notInstalled)
}

@Test func thePackagedRecipeRebuildsThePinnedFilingModels() async throws {
  // Needs the publishers' two files, so it runs only where they are on disk.
  guard let downloads = ProcessInfo.processInfo.environment["FILING_PUBLISHER_FILES"],
    let models = ProcessInfo.processInfo.environment["CONTENT_MODELS"]
  else { return }
  let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..")
  let recipe = try FilingModelRecipe.load(from: repository.appendingPathComponent("Scripts/filing-model-recipe.json"))
  let pins = try String(contentsOf: repository.appendingPathComponent("Scripts/filing-models.SHA256SUMS"), encoding: .utf8)
  #expect(recipe.files.map { "\($0.sha256)  ./\($0.path)" } == pins.split(separator: "\n").map(String.init))

  struct Local: ModelDownloading {
    let directory: URL
    func sessionProducedResumeToken(for data: Data, remoteURL: URL) -> ModelResumeToken? { nil }
    func download(
      from remoteURL: URL, resumeToken: ModelResumeToken?,
      progress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> ModelDownloadResult {
      let name = remoteURL.path.contains("e5-small") ? "e5" : "ce"
      let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try FileManager.default.copyItem(
        at: directory.appendingPathComponent("\(name)/model.safetensors"), to: copy)
      return ModelDownloadResult(temporaryURL: copy, resumeData: nil)
    }
  }
  let root = FileManager.default.temporaryDirectory.appendingPathComponent("filing-" + UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let store = FilingModelStore(recipe: recipe, skeleton: URL(fileURLWithPath: models), root: root,
    transport: { _ in Local(directory: URL(fileURLWithPath: downloads)) })
  let started = ContinuousClock().now
  try await store.install(quiet: false) { _ in }
  print("filing assembly seconds: \(started.duration(to: ContinuousClock().now))")
  let verified = ContinuousClock().now
  #expect(await store.verifyInstalled())
  print("filing verify seconds: \(verified.duration(to: ContinuousClock().now))")
}
#endif
