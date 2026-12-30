import Foundation

struct PendingDictation: Codable, Equatable, Sendable {
  let id: UUID
  let capturedAt: Date
  let sampleRate: Int
  let sampleCount: Int
  let automaticallyFiles: Bool
  var exportReason: PendingDictationExportReason? = nil

  var canReplay: Bool { automaticallyFiles && exportReason == nil }
}

enum PendingDictationExportReason: String, Codable, Sendable {
  case expired, noSpeech, unreadable, cancelled
}

enum PendingDictationStoreError: Error, Equatable {
  case capacity
}

struct PendingDictationLimits: Equatable, Sendable {
  var maximumCount: Int
  var maximumBytes: Int
  var maximumAge: TimeInterval

  static let standard = PendingDictationLimits(
    maximumCount: 20,
    maximumBytes: 200 * 1_024 * 1_024,
    maximumAge: 7 * 24 * 60 * 60
  )
}

final class PendingDictationStore: @unchecked Sendable {
  static let defaultSampleRate = 16_000

  let directoryURL: URL
  private let limits: PendingDictationLimits
  private let now: @Sendable () -> Date
  private let lock = NSLock()
  private var replaying = Set<UUID>()

  init(
    rootURL: URL,
    limits: PendingDictationLimits = .standard,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    directoryURL = rootURL.appendingPathComponent("PendingDictations", isDirectory: true)
    self.limits = limits
    self.now = now
  }

  func persist(
    id: UUID,
    samples: [Float],
    sampleRate: Int,
    capturedAt: Date,
    automaticallyFiles: Bool = true
  ) throws {
    try lock.withLock {
      guard sampleRate == Self.defaultSampleRate, !samples.isEmpty else {
        throw CocoaError(.fileWriteUnknown)
      }
      try prepareDirectory()
      if FileManager.default.fileExists(atPath: audioURL(id).path) { return }
      let existing = entries()
      let bytes = samples.count * MemoryLayout<Float>.size
      guard existing.count < limits.maximumCount, bytes <= limits.maximumBytes else {
        throw PendingDictationStoreError.capacity
      }
      var available = limits.maximumBytes - bytes
      for entry in existing {
        let storedBytes = try audioFileSize(entry.id)
        guard storedBytes <= available else { throw PendingDictationStoreError.capacity }
        available -= storedBytes
      }
      let entry = PendingDictation(
        id: id,
        capturedAt: capturedAt,
        sampleRate: sampleRate,
        sampleCount: samples.count,
        automaticallyFiles: automaticallyFiles
      )
      let audio = samples.withUnsafeBufferPointer { Data(buffer: $0) }
      try writePrivately(try JSONEncoder().encode(entry), to: manifestURL(id))
      try writePrivately(audio, to: audioURL(id))
    }
  }

  func pending() -> [PendingDictation] {
    lock.withLock {
      let cutoff = now().addingTimeInterval(-limits.maximumAge)
      return entries().map { entry in
        guard entry.canReplay, entry.capturedAt < cutoff else { return entry }
        var expired = entry
        expired.exportReason = .expired
        return expired
      }
    }
  }

  func samples(for id: UUID) throws -> [Float] {
    try lock.withLock {
      let entry = try readEntry(id)
      let width = MemoryLayout<Float>.size
      guard entry.exportReason != .unreadable, entry.sampleCount > 0,
        entry.sampleCount <= limits.maximumBytes / width
      else { throw CocoaError(.fileReadCorruptFile) }
      let data = try Data(contentsOf: audioURL(id))
      guard data.count == entry.sampleCount * width else { throw CocoaError(.fileReadCorruptFile) }
      var samples = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
      _ = samples.withUnsafeMutableBytes { data.copyBytes(to: $0) }
      return samples
    }
  }

  @discardableResult
  func remove(id: UUID) -> Bool {
    lock.withLock {
      guard !replaying.contains(id) else { return false }
      removeFiles(id)
      return !FileManager.default.fileExists(atPath: audioURL(id).path)
    }
  }

  func removeAll() {
    lock.withLock {
      for entry in entries() where !replaying.contains(entry.id) {
        removeFiles(entry.id)
      }
    }
  }

  func beginReplay(_ id: UUID) {
    _ = lock.withLock { replaying.insert(id) }
  }

  func endReplay(_ id: UUID) {
    _ = lock.withLock { replaying.remove(id) }
  }

  func retainForExport(_ id: UUID, reason: PendingDictationExportReason) throws {
    try lock.withLock {
      let url = manifestURL(id)
      var entry = try readManifest(url)
      entry.exportReason = reason
      try writePrivately(try JSONEncoder().encode(entry), to: url)
    }
  }

  func rawAudio(for id: UUID) throws -> Data {
    try lock.withLock {
      guard try audioFileSize(id) <= limits.maximumBytes else { throw CocoaError(.fileReadTooLarge) }
      return try Data(contentsOf: audioURL(id))
    }
  }

  private func audioURL(_ id: UUID) -> URL {
    directoryURL.appendingPathComponent("\(id.uuidString).f32")
  }

  private func manifestURL(_ id: UUID) -> URL {
    directoryURL.appendingPathComponent("\(id.uuidString).json")
  }

  private func prepareDirectory() throws {
    let fileManager = FileManager.default
    try fileManager.createDirectory(
      at: directoryURL,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
    try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)
  }

  private func writePrivately(_ data: Data, to url: URL) throws {
    try data.write(to: url, options: [.atomic])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  private func readManifest(_ url: URL) throws -> PendingDictation {
    try JSONDecoder().decode(PendingDictation.self, from: Data(contentsOf: url))
  }

  private func audioFileAttributes(_ id: UUID) throws -> [FileAttributeKey: Any] {
    let attributes = try FileManager.default.attributesOfItem(atPath: audioURL(id).path)
    guard attributes[.type] as? FileAttributeType == .typeRegular else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return attributes
  }

  private func audioFileSize(_ id: UUID) throws -> Int {
    guard let size = (try audioFileAttributes(id)[.size] as? NSNumber)?.intValue, size >= 0 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return size
  }

  private func readEntry(_ id: UUID) throws -> PendingDictation {
    let attributes = try audioFileAttributes(id)
    let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
    let count = max(0, size / MemoryLayout<Float>.size)
    let validAudioSize = size > 0 && size.isMultiple(of: MemoryLayout<Float>.size)
    let manifest = manifestURL(id)
    let decoded = try? readManifest(manifest)
    if let entry = decoded,
      entry.id == id, entry.sampleRate == Self.defaultSampleRate,
      entry.sampleCount == count, validAudioSize
    {
      return entry
    }
    return PendingDictation(
      id: id,
      capturedAt: (decoded?.id == id ? decoded?.capturedAt : nil)
        ?? (attributes[.modificationDate] as? Date) ?? now(),
      sampleRate: Self.defaultSampleRate,
      sampleCount: count,
      automaticallyFiles: false,
      exportReason: validAudioSize && !FileManager.default.fileExists(atPath: manifest.path)
        ? nil : .unreadable
    )
  }

  private func removeFiles(_ id: UUID) {
    try? FileManager.default.removeItem(at: audioURL(id))
    try? FileManager.default.removeItem(at: manifestURL(id))
  }

  private func entries() -> [PendingDictation] {
    let fileManager = FileManager.default
    guard let names = try? fileManager.contentsOfDirectory(atPath: directoryURL.path) else {
      return []
    }
    var result: [PendingDictation] = []
    for name in names {
      let url = directoryURL.appendingPathComponent(name)
      guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else {
        continue
      }
      if url.pathExtension == "f32", let entry = try? readEntry(id) {
        result.append(entry)
      } else if url.pathExtension == "json", !fileManager.fileExists(atPath: audioURL(id).path) {
        try? fileManager.removeItem(at: url)
      }
    }
    return result.sorted {
      $0.capturedAt == $1.capturedAt
        ? $0.id.uuidString < $1.id.uuidString
        : $0.capturedAt < $1.capturedAt
    }
  }

}

@MainActor
protocol PendingDictationReplaying: AnyObject {
  func replayPendingDictation(id: UUID, audioDuration: Duration) async -> PendingDictationReplayResult
}

enum PendingDictationReplayResult {
  case finished(DictationTerminalOutcome)
  case awaitingModel
  case notStarted
}

struct PendingDictationReplayModelUnavailable: Error {}

@MainActor
final class PendingDictationQueue {
  let store: PendingDictationStore
  weak var replayer: (any PendingDictationReplaying)?
  private let isFiled: @MainActor (UUID) -> Bool
  private let canReplay: @MainActor () -> Bool
  private let prepare: @MainActor () async -> Void
  private let requestModelLoad: @MainActor () -> Void
  private let canRequestModelLoad: @MainActor () -> Bool
  private let waitForResources: @MainActor () async throws -> Void
  private let publish: @MainActor ([PendingDictation]) -> Void
  private var replaySamples: (id: UUID, samples: [Float])?
  var requiresCheckpoint = false
  var checkpointActiveRecording: (@MainActor () async -> Void)?
  private var liveCheckpoints = Set<UUID>()
  private var checkpointWrites: [UUID: Task<Bool, Never>] = [:]
  private var isPrepared = false
  private var isDraining = false
  private var isStopped = false
  private var drainRequested = false
  private var failedReplays: [UUID: Int] = [:]
  private static let maxFailedReplays = 3
  private var resourceWake: Task<Void, Never>?
  private(set) var hasPending = false
  private var visibleEntries: [PendingDictation] = []
  private var hasPublishedPending = false
  private var currentRunRecordingIDs = Set<UUID>()
  private(set) var hasWaitingWork = false
  var onWaitingWorkChanged: (@MainActor (Bool) -> Void)?

  init(
    store: PendingDictationStore,
    isFiled: @escaping @MainActor (UUID) -> Bool,
    canReplay: @escaping @MainActor () -> Bool,
    prepare: @escaping @MainActor () async -> Void = {},
    requestModelLoad: @escaping @MainActor () -> Void = {},
    canRequestModelLoad: @escaping @MainActor () -> Bool = { true },
    waitForResources: @escaping @MainActor () async throws -> Void = {
      try await Task.sleep(for: .seconds(15))
    },
    publish: @escaping @MainActor ([PendingDictation]) -> Void
  ) {
    self.store = store
    self.isFiled = isFiled
    self.canReplay = canReplay
    self.prepare = prepare
    self.requestModelLoad = requestModelLoad
    self.canRequestModelLoad = canRequestModelLoad
    self.waitForResources = waitForResources
    self.publish = publish
  }

  var hasUnconsumedReplayAudio: Bool { replaySamples != nil }

  func isCheckpointed(_ id: UUID) -> Bool { liveCheckpoints.contains(id) }

  func wasRecordedThisRun(_ id: UUID) -> Bool { currentRunRecordingIDs.contains(id) }

  func isSafeOnDisk(_ id: UUID) -> Bool { liveCheckpoints.contains(id) && checkpointWrites[id] == nil }

  @discardableResult
  func checkpoint(
    _ recording: UntranscribedDictationRecording, id: UUID, automaticallyFiles: Bool
  ) async -> Bool {
    guard liveCheckpoints.insert(id).inserted else { return false }
    let capturedAt = Date()
    let write = Task.detached(priority: .userInitiated) { [store] in
      store.beginReplay(id)
      do {
        try store.persist(
          id: id, samples: recording.samples, sampleRate: recording.sampleRate,
          capturedAt: capturedAt, automaticallyFiles: automaticallyFiles
        )
        return true
      } catch {
        store.endReplay(id)
        return false
      }
    }
    checkpointWrites[id] = write
    let stored = await write.value
    checkpointWrites[id] = nil
    if !stored { liveCheckpoints.remove(id) }
    return stored
  }

  func releaseCheckpoint(_ id: UUID, outcome: DictationTerminalOutcome?) async {
    guard liveCheckpoints.contains(id) else { return }
    if let write = checkpointWrites[id], !(await write.value) { return }
    await Task.detached(priority: .utility) { [store] in
      switch outcome {
      case .saved?:
        store.endReplay(id)
        store.remove(id: id)
        return
      case .noSpeech?:
        try? store.retainForExport(id, reason: .noSpeech)
      case .cancelled?:
        try? store.retainForExport(id, reason: .cancelled)
      case .failed?, nil:
        break
      }
      store.endReplay(id)
    }.value
    liveCheckpoints.remove(id)
    switch outcome {
    case .failed?, nil:
      currentRunRecordingIDs.insert(id)
    default:
      break
    }
    await refresh()
  }

  func persist(
    _ recording: UntranscribedDictationRecording, id: UUID, capturedAt: Date, automaticallyFiles: Bool
  ) async -> Bool {
    do {
      try await Task.detached(priority: .userInitiated) { [store] in
        try store.persist(
          id: id,
          samples: recording.samples,
          sampleRate: recording.sampleRate,
          capturedAt: capturedAt,
          automaticallyFiles: automaticallyFiles
        )
      }.value
    } catch {
      return false
    }
    if automaticallyFiles { currentRunRecordingIDs.insert(id) }
    await refresh()
    return true
  }

  func refresh() async {
    guard !isStopped else { return }
    let entries = await Task.detached(priority: .utility) { [store] in store.pending() }.value
    guard !isStopped else { return }
    publishPending(entries)
  }

  private func publishPending(_ entries: [PendingDictation]) {
    let visible = entries.filter { !liveCheckpoints.contains($0.id) }
    hasPublishedPending = true
    hasPending = !visible.isEmpty
    visibleEntries = visible
    publish(visible)
    updateWaitingWork()
  }

  func hasEarlierReplayableAutomaticWork(excluding id: UUID) async -> Bool {
    if hasPublishedPending {
      return visibleEntries.contains {
        $0.id != id && !liveCheckpoints.contains($0.id) && isWaiting($0) && !isFiled($0.id)
      }
    }
    let entries = await Task.detached(priority: .utility) { [store] in store.pending() }.value
    return entries.contains { entry in
      entry.id != id && !liveCheckpoints.contains(entry.id) && isWaiting(entry)
        && !isFiled(entry.id)
    }
  }

  private func isWaiting(_ entry: PendingDictation) -> Bool {
    entry.canReplay && failedReplays[entry.id, default: 0] < Self.maxFailedReplays
  }

  private func updateWaitingWork() {
    let waiting = canRequestModelLoad()
      && visibleEntries.contains { currentRunRecordingIDs.contains($0.id) && isWaiting($0) }
    guard waiting != hasWaitingWork else { return }
    hasWaitingWork = waiting
    onWaitingWorkChanged?(waiting)
  }

  func takeReplaySamples(for id: UUID) -> [Float]? {
    guard let staged = replaySamples, staged.id == id else { return nil }
    replaySamples = nil
    return staged.samples
  }

  func takeReplaySamples() -> [Float]? {
    defer { replaySamples = nil }
    return replaySamples?.samples
  }

  func recording(for id: UUID) async -> UntranscribedDictationRecording? {
    await Task.detached(priority: .userInitiated) { [store] in
      guard
        let entry = store.pending().first(where: { $0.id == id }),
        let samples = try? store.samples(for: id)
      else { return nil as UntranscribedDictationRecording? }
      return UntranscribedDictationRecording(samples: samples, sampleRate: entry.sampleRate)
    }.value
  }

  func rawRecording(for id: UUID) async -> Data? {
    try? await Task.detached(priority: .utility) { [store] in try store.rawAudio(for: id) }.value
  }

  func discard(_ id: UUID) async -> Bool {
    let removed = await Task.detached(priority: .utility) { [store] in store.remove(id: id) }.value
    if removed { currentRunRecordingIDs.remove(id) }
    await refresh()
    return removed
  }

  func discardAll() async {
    let existingIDs = currentRunRecordingIDs
    await Task.detached(priority: .utility) { [store] in store.removeAll() }.value
    await refresh()
    currentRunRecordingIDs.subtract(existingIDs.subtracting(visibleEntries.map(\.id)))
  }

  func drain() async {
    guard canDrain else { return }
    guard !isDraining else {
      drainRequested = true
      return
    }
    isDraining = true
    defer { isDraining = false }
    if !isPrepared {
      await prepare()
      guard canDrain else { return }
      isPrepared = true
    }
    repeat {
      drainRequested = false
      await drainOnce()
      guard canDrain else { return }
      await refresh()
    } while canDrain && drainRequested
  }

  func resetReplayFailures() {
    failedReplays.removeAll()
    updateWaitingWork()
  }

  func stop() {
    isStopped = true
    drainRequested = false
    resourceWake?.cancel()
    resourceWake = nil
    replayer = nil
  }

  private var canDrain: Bool { !isStopped && !Task.isCancelled }

  private func requestReplayReadiness() {
    guard canDrain, replayer != nil else { return }
    if canRequestModelLoad() { requestModelLoad() }
    armResourceWake()
  }

  private func armResourceWake() {
    guard canDrain, replayer != nil, resourceWake == nil else { return }
    let wait = waitForResources
    resourceWake = Task { @MainActor [weak self] in
      do { try await wait() } catch { return }
      guard !Task.isCancelled, let self else { return }
      self.resourceWake = nil
      await self.drain()
    }
  }

  private func drainOnce() async {
    var unavailable = Set<UUID>()
    while canDrain {
      let entries = await Task.detached(priority: .utility) { [store] in store.pending() }.value
      guard canDrain else { return }
      if !hasPending { publishPending(entries) }
      guard canDrain else { return }
      guard
        let next = entries.first(where: {
          !unavailable.contains($0.id) && $0.canReplay
            && failedReplays[$0.id, default: 0] < Self.maxFailedReplays
        }),
        !liveCheckpoints.contains(next.id)
      else {
        resourceWake?.cancel()
        resourceWake = nil
        if canRequestModelLoad(), entries.contains(where: { isWaiting($0) }) { armResourceWake() }
        return
      }
      let alreadyFiled = isFiled(next.id)
      guard canDrain else { return }
      if alreadyFiled {
        guard await discard(next.id) else { return }
        continue
      }
      guard let replayer else { return }
      guard canReplay() else {
        requestReplayReadiness()
        return
      }
      let samples = try? await Task.detached(priority: .userInitiated) { [store] in
        store.beginReplay(next.id)
        do {
          return try store.samples(for: next.id)
        } catch {
          store.endReplay(next.id)
          throw error
        }
      }.value
      guard canDrain else {
        if samples != nil {
          await Task.detached { [store] in store.endReplay(next.id) }.value
        }
        return
      }
      guard let samples, !samples.isEmpty else {
        unavailable.insert(next.id)
        await Task.detached { [store] in
          try? store.retainForExport(next.id, reason: .unreadable)
          store.endReplay(next.id)
        }.value
        continue
      }
      guard canReplay(), canDrain, self.replayer != nil else {
        await Task.detached { [store] in store.endReplay(next.id) }.value
        requestReplayReadiness()
        return
      }
      replaySamples = (id: next.id, samples: samples)
      resourceWake?.cancel()
      resourceWake = nil
      let audioDuration = Duration.seconds(Double(samples.count) / Double(next.sampleRate))
      let outcome = await replayer.replayPendingDictation(id: next.id, audioDuration: audioDuration)
      replaySamples = nil
      await Task.detached { [store] in store.endReplay(next.id) }.value
      guard canDrain else { return }
      switch outcome {
      case .finished(.saved):
        guard await discard(next.id) else { return }
      case .finished(.noSpeech):
        unavailable.insert(next.id)
        await Task.detached { [store] in
          try? store.retainForExport(next.id, reason: .noSpeech)
        }.value
      case .awaitingModel:
        requestReplayReadiness()
        return
      case .finished(.failed):
        failedReplays[next.id, default: 0] += 1
        updateWaitingWork()
        guard isWaiting(next) else { continue }
        if entries.contains(where: {
          $0.id != next.id && !unavailable.contains($0.id) && isWaiting($0)
        }) { continue }
        if canRequestModelLoad() { armResourceWake() }
        return
      case .finished(.cancelled):
        failedReplays[next.id, default: 0] += 1
        updateWaitingWork()
        unavailable.insert(next.id)
      case .notStarted:
        armResourceWake()
        return
      }
    }
  }
}

extension DictationCoordinator: PendingDictationReplaying {}

@MainActor
final class PendingDictationReadySignal {
  var handler: (@MainActor () -> Void)?

  func notify() {
    handler?()
  }
}

#if CLEAN_DICTATION_ENHANCED_CANDIDATE
  @MainActor
  final class StoredDictationAudio: EnhancedAudioCapturing {
    private let samples: [Float]
    private var started = false
    private(set) var firstInputBufferAt: ContinuousClock.Instant?

    init(samples: [Float]) {
      self.samples = samples
    }

    var recordedSampleCount: Int { started ? samples.count : 0 }

    func start(level: @escaping @MainActor (Float) -> Void) throws {
      started = true
      firstInputBufferAt = ContinuousClock.now
    }

    func copySamples(in range: Range<Int>) -> [Float]? {
      guard started, range.lowerBound >= 0, range.upperBound <= samples.count else { return nil }
      return Array(samples[range])
    }

    func stopAndTakeSamples() throws -> [Float] {
      started ? samples : []
    }

    func cancel() {}

    func releaseResources() {}
  }
#endif
