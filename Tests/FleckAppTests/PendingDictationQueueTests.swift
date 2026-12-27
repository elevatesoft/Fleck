import Foundation
import FleckCore
import Testing

@testable import FleckApp

@Test
func pendingDictationStoreSurvivesAReopenWithPrivateFilesInCaptureOrder() throws {
  let root = pendingDictationTemporaryRoot()
  let first = UUID()
  let second = UUID()
  let base = Date(timeIntervalSince1970: 1_800_000_000)
  let writer = PendingDictationStore(rootURL: root, now: { base.addingTimeInterval(60) })
  try writer.persist(id: second, samples: [0.5], sampleRate: 16_000, capturedAt: base.addingTimeInterval(10))
  try writer.persist(id: first, samples: [0.25, -0.5], sampleRate: 16_000, capturedAt: base)

  let reopened = PendingDictationStore(rootURL: root, now: { base.addingTimeInterval(60) })
  #expect(reopened.pending().map(\.id) == [first, second])
  #expect(try reopened.samples(for: first) == [0.25, -0.5])

  let fileManager = FileManager.default
  let directoryMode = try fileManager.attributesOfItem(atPath: reopened.directoryURL.path)[.posixPermissions] as? NSNumber
  #expect(directoryMode?.intValue == 0o700)
  for name in try fileManager.contentsOfDirectory(atPath: reopened.directoryURL.path) {
    let mode = try fileManager.attributesOfItem(
      atPath: reopened.directoryURL.appendingPathComponent(name).path
    )[.posixPermissions] as? NSNumber
    #expect(mode?.intValue == 0o600)
  }
}

@Test
func pendingDictationStoreKeepsTheOriginalCaptureTimeWhenAReplayPersistsAgain() throws {
  let root = pendingDictationTemporaryRoot()
  let id = UUID()
  let base = Date(timeIntervalSince1970: 1_800_000_000)
  let store = PendingDictationStore(rootURL: root, now: { base.addingTimeInterval(120) })
  try store.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: base)
  try store.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: base.addingTimeInterval(100))

  #expect(store.pending().map(\.capturedAt) == [base])
}

@Test
func pendingDictationStoreRejectsCapacityWithoutEvictingAndKeepsExpiredAudio() throws {
  let root = pendingDictationTemporaryRoot()
  let base = Date(timeIntervalSince1970: 1_800_000_000)
  let now = base.addingTimeInterval(10 * 24 * 60 * 60)
  let limits = PendingDictationLimits(maximumCount: 2, maximumBytes: 3 * 4, maximumAge: 7 * 24 * 60 * 60)
  let store = PendingDictationStore(rootURL: root, limits: limits, now: { now })
  let expired = UUID()
  let newer = UUID()

  try store.persist(id: expired, samples: [0.1], sampleRate: 16_000, capturedAt: base)
  #expect(store.pending().first?.exportReason == .expired)
  #expect(throws: PendingDictationStoreError.capacity) {
    try store.persist(id: UUID(), samples: [0.1, 0.2, 0.3], sampleRate: 16_000, capturedAt: now)
  }
  try store.persist(id: newer, samples: [0.1], sampleRate: 16_000, capturedAt: now)
  #expect(throws: PendingDictationStoreError.capacity) {
    try store.persist(id: UUID(), samples: [0.2], sampleRate: 16_000, capturedAt: now)
  }
  let reopened = PendingDictationStore(rootURL: root, limits: limits, now: { now })
  #expect(reopened.pending().map(\.id) == [expired, newer])
  #expect(try reopened.samples(for: expired) == [0.1])
}

@Test
func pendingDictationStoreNeverEvictsACaptureThatIsBeingReplayed() throws {
  let root = pendingDictationTemporaryRoot()
  let base = Date(timeIntervalSince1970: 1_800_000_000)
  let limits = PendingDictationLimits(maximumCount: 1, maximumBytes: 1_000, maximumAge: 60)
  let store = PendingDictationStore(rootURL: root, limits: limits, now: { base })
  let replaying = UUID()
  let incoming = UUID()
  try store.persist(id: replaying, samples: [0.1], sampleRate: 16_000, capturedAt: base.addingTimeInterval(-10))
  store.beginReplay(replaying)

  #expect(throws: PendingDictationStoreError.capacity) {
    try store.persist(id: incoming, samples: [0.2], sampleRate: 16_000, capturedAt: base)
  }
  #expect(!store.remove(id: replaying))
  #expect(store.pending().map(\.id).contains(replaying))
  store.endReplay(replaying)
}

@Test
func pendingDictationStoreRecoversAudioWhoseManifestWasNeverWritten() throws {
  let root = pendingDictationTemporaryRoot()
  let store = PendingDictationStore(rootURL: root)
  let id = UUID()
  try FileManager.default.createDirectory(at: store.directoryURL, withIntermediateDirectories: true)
  let samples: [Float] = [0.25, -0.25, 0.5]
  try samples.withUnsafeBufferPointer { Data(buffer: $0) }
    .write(to: store.directoryURL.appendingPathComponent("\(id.uuidString).f32"))

  let entries = store.pending()
  #expect(entries.map(\.id) == [id])
  #expect(entries.first?.sampleCount == 3)
  #expect(entries.first?.sampleRate == 16_000)
  #expect(entries.first?.automaticallyFiles == false)
  #expect(try store.samples(for: id) == samples)
}

@Test @MainActor
func pendingDictationQueueReplaysInCaptureOrderAndDeletesOnlyAfterFiling() async throws {
  let base = Date(timeIntervalSince1970: 1_800_000_000)
  let store = PendingDictationStore(rootURL: pendingDictationTemporaryRoot(), now: { base })
  let first = UUID()
  let second = UUID()
  try store.persist(id: second, samples: [0.5], sampleRate: 16_000, capturedAt: base.addingTimeInterval(5))
  try store.persist(id: first, samples: [0.25], sampleRate: 16_000, capturedAt: base)
  let replayer = PendingReplaySpy()
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { replayer.filed.contains($0) },
    canReplay: { true },
    publish: { _ in }
  )
  queue.replayer = replayer
  replayer.onReplay = { id in
    #expect(store.pending().map(\.id).contains(id))
    #expect(queue.takeReplaySamples() == (id == first ? [0.25] : [0.5]))
    replayer.filed.insert(id)
    return .saved(mode: .smartCapture, cleanup: .cleaned, destination: nil)
  }

  await queue.drain()

  #expect(replayer.replayed == [first, second])
  #expect(store.pending().isEmpty)
}

@Test @MainActor
func pendingDictationQueueKeepsACancelledReplayAudioAndStillDrainsTheRest() async throws {
  let base = Date(timeIntervalSince1970: 1_800_000_000)
  let store = PendingDictationStore(rootURL: pendingDictationTemporaryRoot(), now: { base })
  let first = UUID()
  let second = UUID()
  try store.persist(id: first, samples: [0.25], sampleRate: 16_000, capturedAt: base)
  try store.persist(id: second, samples: [0.5], sampleRate: 16_000, capturedAt: base.addingTimeInterval(5))
  let replayer = PendingReplaySpy()
  replayer.onReplay = { id in
    id == first ? .cancelled : .saved(mode: .smartCapture, cleanup: .cleaned, destination: nil)
  }
  let queue = PendingDictationQueue(store: store, isFiled: { _ in false }, canReplay: { true }, publish: { _ in })
  queue.replayer = replayer

  await queue.drain()

  #expect(replayer.replayed == [first, second])
  #expect(store.pending().map(\.id) == [first])
}

@Test @MainActor
func pendingDictationQueueDrainsPastAnEngineFailureAndStopsRetryingIt() async throws {
  let base = Date(timeIntervalSince1970: 1_800_000_000)
  let store = PendingDictationStore(rootURL: pendingDictationTemporaryRoot(), now: { base })
  let first = UUID()
  let second = UUID()
  try store.persist(id: first, samples: [0.25], sampleRate: 16_000, capturedAt: base)
  try store.persist(id: second, samples: [0.5], sampleRate: 16_000, capturedAt: base.addingTimeInterval(5))
  let replayer = PendingReplaySpy()
  replayer.onReplay = { id in
    id == first ? .failed("engine") : .saved(mode: .smartCapture, cleanup: .cleaned, destination: nil)
  }
  let queue = PendingDictationQueue(store: store, isFiled: { _ in false }, canReplay: { true }, publish: { _ in })
  queue.replayer = replayer

  for _ in 0..<6 { await queue.drain() }

  #expect(replayer.replayed.filter { $0 == first }.count == 3)
  #expect(replayer.replayed.filter { $0 == second }.count == 1)
  #expect(store.pending().map(\.id) == [first])

  queue.resetReplayFailures()
  await queue.drain()

  #expect(replayer.replayed.filter { $0 == first }.count == 4)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func pendingDictationQueueKeepsRetryingAFailedReplayUntilItsAttemptsRunOut() async throws {
  let base = Date(timeIntervalSince1970: 1_800_000_000)
  let store = PendingDictationStore(rootURL: pendingDictationTemporaryRoot(), now: { base })
  let id = UUID()
  try store.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: base)
  let replayer = PendingReplaySpy()
  replayer.onReplay = { _ in .failed("engine") }
  let wakes = PendingWakeCounter()
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { _ in false },
    canReplay: { true },
    waitForResources: {
      wakes.count += 1
      try await Task.sleep(for: .milliseconds(1))
    },
    publish: { _ in }
  )
  queue.replayer = replayer

  await queue.drain()
  while replayer.replayed.count < 3 { try await Task.sleep(for: .milliseconds(5)) }
  try await Task.sleep(for: .milliseconds(50))

  #expect(replayer.replayed == [id, id, id])
  #expect(wakes.count >= 2)
  #expect(!queue.hasWaitingWork)
  #expect(store.pending().map(\.id) == [id])
}

@MainActor
private final class PendingWakeCounter {
  var count = 0
}

@Test @MainActor
func pendingDictationQueueDoesNotFileTwiceAfterACrashBetweenFilingAndDeletion() async throws {
  let store = PendingDictationStore(rootURL: pendingDictationTemporaryRoot())
  let id = UUID()
  try store.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  let replayer = PendingReplaySpy()
  replayer.onReplay = { _ in .saved(mode: .smartCapture, cleanup: .cleaned, destination: nil) }
  let filed: Set<UUID> = [id]
  let queue = PendingDictationQueue(store: store, isFiled: { filed.contains($0) }, canReplay: { true }, publish: { _ in })
  queue.replayer = replayer

  await queue.drain()

  #expect(replayer.replayed.isEmpty)
  #expect(store.pending().isEmpty)
}

@Test @MainActor
func pendingDictationQueueWaitsWhileTheModelCannotReplay() async throws {
  let store = PendingDictationStore(rootURL: pendingDictationTemporaryRoot())
  let id = UUID()
  try store.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  let replayer = PendingReplaySpy()
  replayer.onReplay = { _ in .saved(mode: .smartCapture, cleanup: .cleaned, destination: nil) }
  var ready = false
  var preparationRequests = 0
  var published: [[UUID]] = []
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { _ in false },
    canReplay: { ready },
    requestModelLoad: { preparationRequests += 1 },
    publish: { published.append($0.map(\.id)) }
  )
  queue.replayer = replayer

  await queue.drain()
  #expect(replayer.replayed.isEmpty)
  #expect(preparationRequests == 1)
  #expect(published.last == [id])

  ready = true
  await queue.drain()
  #expect(replayer.replayed == [id])
  #expect(published.last == [])
}

@Test @MainActor
func pendingDictationQueueDoesNotRedirectFocusedAudioAndUsesStoredDuration() async throws {
  let root = pendingDictationTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PendingDictationStore(rootURL: root)
  let focused = UUID()
  let smart = UUID()
  try store.persist(
    id: focused, samples: [0.25], sampleRate: 16_000,
    capturedAt: Date().addingTimeInterval(-1), automaticallyFiles: false
  )
  try store.persist(
    id: smart, samples: Array(repeating: 0.25, count: 32_000),
    sampleRate: 16_000, capturedAt: Date()
  )
  let replayer = PendingReplaySpy()
  replayer.onReplay = { _ in .saved(mode: .smartCapture, cleanup: .cleaned, destination: nil) }
  let queue = PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { true }, publish: { _ in }
  )
  queue.replayer = replayer

  await queue.drain()

  #expect(replayer.replayed == [smart])
  #expect(replayer.durations == [.seconds(2)])
  #expect(store.pending().map(\.id) == [focused])
}

@Test @MainActor
func pendingDictationQueueSkipsUnreadableAndNoSpeechButPreservesTheirFiles() async throws {
  let root = pendingDictationTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PendingDictationStore(rootURL: root)
  let bad = UUID()
  let invalidMetadata = UUID()
  let empty = UUID()
  let valid = UUID()
  let start = Date()
  for (offset, id) in [bad, invalidMetadata, empty, valid].enumerated() {
    try store.persist(
      id: id, samples: [0.25], sampleRate: 16_000,
      capturedAt: start.addingTimeInterval(Double(offset)), automaticallyFiles: id != bad
    )
  }
  let malformed = Data([42])
  try malformed.write(to: store.directoryURL.appendingPathComponent("\(bad.uuidString).f32"))
  try JSONEncoder().encode(PendingDictation(
    id: invalidMetadata, capturedAt: start.addingTimeInterval(1),
    sampleRate: 0, sampleCount: Int.max, automaticallyFiles: true
  )).write(to: store.directoryURL.appendingPathComponent("\(invalidMetadata.uuidString).json"))
  let replayer = PendingReplaySpy()
  replayer.onReplay = {
    $0 == empty ? .noSpeech : .saved(mode: .smartCapture, cleanup: .cleaned, destination: nil)
  }
  let queue = PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { true }, publish: { _ in }
  )
  queue.replayer = replayer

  await queue.drain()

  #expect(replayer.replayed == [empty, valid])
  #expect(store.pending().map(\.id) == [bad, invalidMetadata, empty])
  #expect(store.pending().map(\.exportReason) == [.unreadable, .unreadable, .noSpeech])
  #expect(await queue.rawRecording(for: bad) == malformed)
  #expect(try store.samples(for: empty) == [0.25])
}

@Test @MainActor
func pendingDictationQueueRetriesAStaleClaimThroughPreparationNotCapture() async throws {
  let root = pendingDictationTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PendingDictationStore(rootURL: root)
  let id = UUID()
  try store.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  let replayer = PendingReplaySpy()
  replayer.awaitsModelOnce = true
  replayer.onReplay = { _ in .saved(mode: .smartCapture, cleanup: .cleaned, destination: nil) }
  var prepRequests = 0
  let queue = PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { true },
    requestModelLoad: { prepRequests += 1 },
    publish: { _ in }
  )
  defer { queue.stop() }
  queue.replayer = replayer

  await queue.drain()
  #expect(prepRequests == 1)
  #expect(replayer.replayed == [id])
  #expect(store.pending().map(\.id) == [id])

  await queue.drain()
  #expect(replayer.replayed == [id, id])
  #expect(store.pending().isEmpty)
}

@MainActor
private final class PendingReplaySpy: PendingDictationReplaying {
  var replayed: [UUID] = []
  var durations: [Duration] = []
  var awaitsModelOnce = false
  var beforeReturn: Gate?
  var filed = Set<UUID>()
  var onReplay: (UUID) -> DictationTerminalOutcome? = { _ in nil }

  func replayPendingDictation(id: UUID, audioDuration: Duration) async -> PendingDictationReplayResult {
    replayed.append(id)
    durations.append(audioDuration)
    if let beforeReturn { await beforeReturn.wait() }
    if awaitsModelOnce {
      awaitsModelOnce = false
      return .awaitingModel
    }
    if let outcome = onReplay(id) { return .finished(outcome) }
    return .notStarted
  }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func pendingDictationQueueStopDuringPreparationPreventsLedgerDiscardAndPublication() async throws {
  let root = pendingDictationTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PendingDictationStore(rootURL: root)
  let id = UUID()
  try store.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  let preparation = Gate()
  let replayer = PendingReplaySpy()
  var checkedIDs: [UUID] = []
  var publicationCount = 0
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { checkedIDs.append($0); return $0 == id },
    canReplay: { true },
    prepare: { await preparation.wait() },
    publish: { _ in publicationCount += 1 }
  )
  queue.replayer = replayer
  let drain = Task { await queue.drain() }
  await preparation.waitUntilWaiting()
  await queue.drain()
  queue.stop()
  await preparation.openGate()
  await drain.value
  await queue.drain()
  await queue.refresh()

  #expect(checkedIDs.isEmpty)
  #expect(replayer.replayed.isEmpty)
  #expect(publicationCount == 0)
  #expect(store.pending().map(\.id) == [id])
  #expect(try store.samples(for: id) == [0.25])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func pendingDictationQueueStopDuringEnumerationPreservesLedgerMatchedAudio() async throws {
  let root = pendingDictationTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let storeBefore = PendingDictationStore(rootURL: root)
  let id = UUID()
  try storeBefore.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  let (entered, receipt) = AsyncStream<Void>.makeStream()
  let resume = DispatchSemaphore(value: 0)
  let store = PendingDictationStore(rootURL: root, now: {
    receipt.yield(())
    receipt.finish()
    _ = resume.wait(timeout: .now() + 5)
    return Date()
  })
  var publicationCount = 0
  let queue = PendingDictationQueue(
    store: store, isFiled: { $0 == id }, canReplay: { true },
    publish: { _ in publicationCount += 1 }
  )
  let replayer = PendingReplaySpy()
  queue.replayer = replayer
  let drain = Task { await queue.drain() }
  for await _ in entered { break }
  queue.stop()
  resume.signal()
  await drain.value

  #expect(publicationCount == 0)
  #expect(replayer.replayed.isEmpty)
  #expect(storeBefore.pending().map(\.id) == [id])
  #expect(try storeBefore.samples(for: id) == [0.25])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func pendingDictationQueueStopDuringReplayReleasesPinWithoutDiscardOrPublication() async throws {
  let root = pendingDictationTemporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PendingDictationStore(rootURL: root)
  let id = UUID()
  try store.persist(id: id, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
  let replayer = PendingReplaySpy()
  let completion = Gate()
  replayer.beforeReturn = completion
  replayer.onReplay = { _ in .saved(mode: .smartCapture, cleanup: .cleaned, destination: nil) }
  var publicationCount = 0
  let queue = PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { true },
    publish: { _ in publicationCount += 1 }
  )
  queue.replayer = replayer
  let drain = Task { await queue.drain() }
  await completion.waitUntilWaiting()
  #expect(!store.remove(id: id))
  let beforeStop = publicationCount
  queue.stop()
  await completion.openGate()
  await drain.value

  #expect(publicationCount == beforeStop)
  #expect(store.pending().map(\.id) == [id])
  #expect(try store.samples(for: id) == [0.25])
  #expect(store.remove(id: id))
}

private func pendingDictationTemporaryRoot() -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
}

@Test @MainActor
func pendingDictationQueueDoesNotAnnounceWaitingWorkForRecordingsCarriedOverFromAnEarlierLaunch() async throws {
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  let store = PendingDictationStore(rootURL: pendingDictationTemporaryRoot(), now: { now })
  let carried = UUID()
  let current = UUID()
  try store.persist(
    id: carried, samples: [0.25], sampleRate: 16_000, capturedAt: now)
  var announcements: [Bool] = []
  let queue = PendingDictationQueue(
    store: store,
    isFiled: { _ in false },
    canReplay: { false },
    publish: { _ in }
  )
  queue.onWaitingWorkChanged = { announcements.append($0) }

  await queue.refresh()
  #expect(queue.hasPending)
  #expect(!queue.hasWaitingWork)
  #expect(announcements.isEmpty)

  #expect(await queue.persist(
    UntranscribedDictationRecording(samples: [0.25], sampleRate: 16_000),
    id: current, capturedAt: now, automaticallyFiles: true
  ))
  #expect(queue.hasWaitingWork)
  #expect(announcements == [true])
}

@Test @MainActor
func pendingDictationQueueStillReplaysACarriedOverRecordingWhenTheModelBecomesReady() async throws {
  let launch = Date(timeIntervalSince1970: 1_800_000_000)
  let store = PendingDictationStore(rootURL: pendingDictationTemporaryRoot(), now: { launch })
  let id = UUID()
  try store.persist(
    id: id, samples: [0.25], sampleRate: 16_000, capturedAt: launch.addingTimeInterval(-3_600))
  let replayer = PendingReplaySpy()
  replayer.onReplay = { _ in .saved(mode: .smartCapture, cleanup: .cleaned, destination: nil) }
  var ready = false
  var loadRequests = 0
  let queue = PendingDictationQueue(
    store: store, isFiled: { _ in false }, canReplay: { ready },
    requestModelLoad: { loadRequests += 1 },
    publish: { _ in })
  queue.replayer = replayer

  await queue.drain()
  #expect(loadRequests == 1)
  #expect(replayer.replayed.isEmpty)
  #expect(!queue.hasWaitingWork)

  ready = true
  await queue.drain()

  #expect(replayer.replayed == [id])
  #expect(!queue.hasWaitingWork)
  #expect(store.pending().isEmpty)
}
