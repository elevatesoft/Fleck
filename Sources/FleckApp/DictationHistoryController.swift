#if os(macOS)
  import AppKit
  import AVFAudio
  import Combine
  import FleckCore
  import UniformTypeIdentifiers

  enum DictationHistoryConfirmation: Equatable {
    case clear
    case delete(UUID)
  }

  @MainActor
  final class DictationHistoryController: ObservableObject {
    typealias LoadOperation = @Sendable () async throws -> [DictationHistoryRecord]
    typealias SaveOperation = @Sendable (DictationHistoryRecord) async throws -> Void
    typealias DeleteOperation = @Sendable (UUID) async throws -> Void
    typealias ClearOperation = @Sendable () async throws -> Void

    @Published private(set) var records: [DictationHistoryRecord]
    @Published private(set) var temporaryRecoveryRecord: DictationHistoryRecord?
    @Published private(set) var pendingRecords: [DictationHistoryRecord] = []
    private(set) var pendingExportReasons: [UUID: PendingDictationExportReason] = [:]
    @Published var errorMessage: String?
    @Published private(set) var generation = 0

    private let loadOperation: LoadOperation
    private let saveOperation: SaveOperation
    private let deleteOperation: DeleteOperation
    private let clearOperation: ClearOperation
    private var writeTail: Task<Void, Never>?
    private var temporaryRecording: UntranscribedDictationRecording?
    private var pendingRecording: (@MainActor (UUID) async -> UntranscribedDictationRecording?)?
    private var pendingRawRecording: (@MainActor (UUID) async -> Data?)?
    private var discardPending: (@MainActor (UUID) async -> Bool)?
    private var discardAllPending: (@MainActor () async -> Void)?

    var visibleRecords: [DictationHistoryRecord] {
      if temporaryRecoveryRecord == nil, pendingRecords.isEmpty { return records }
      let pending = (temporaryRecoveryRecord.map { [$0] } ?? []) + pendingRecords
      let pendingIDs = Set(pending.map(\.id))
      let transcripts = Dictionary(
        records.lazy.filter { pendingIDs.contains($0.id) && !$0.rawTranscript.isEmpty }
          .map { ($0.id, $0) },
        uniquingKeysWith: { first, _ in first }
      )
      return pending.map { transcripts[$0.id] ?? $0 }
        + records.filter { !pendingIDs.contains($0.id) }
    }

    init(
      records: [DictationHistoryRecord] = [],
      load: @escaping LoadOperation,
      save: @escaping SaveOperation,
      delete: @escaping DeleteOperation,
      clear: @escaping ClearOperation
    ) {
      self.records = records
      loadOperation = load
      saveOperation = save
      deleteOperation = delete
      clearOperation = clear
    }

    convenience init(store: DictationHistoryStore) {
      self.init(
        load: { try await store.list() },
        save: { try await store.save($0) },
        delete: { try await store.delete(id: $0) },
        clear: { try await store.clear() }
      )
    }

    func configurePendingRecordings(
      recording: @escaping @MainActor (UUID) async -> UntranscribedDictationRecording?,
      rawRecording: @escaping @MainActor (UUID) async -> Data? = { _ in nil },
      discard: @escaping @MainActor (UUID) async -> Bool,
      discardAll: @escaping @MainActor () async -> Void
    ) {
      pendingRecording = recording
      pendingRawRecording = rawRecording
      discardPending = discard
      discardAllPending = discardAll
    }

    func setPendingDictations(_ entries: [PendingDictation]) {
      pendingExportReasons = Dictionary(uniqueKeysWithValues: entries.compactMap { entry in
        entry.exportReason.map { (entry.id, $0) }
      })
      pendingRecords = entries.reversed().map { entry in
        DictationHistoryRecord(
          id: entry.id,
          mode: entry.automaticallyFiles ? .smartCapture : .focused,
          engine: .enhancedLocal,
          startedAt: entry.capturedAt,
          completedAt: entry.capturedAt,
          rawTranscript: "",
          cleanupOutcome: .failed,
          insertionOutcome: .unsaved
        )
      }
    }

    func canExportRecording(_ id: UUID) -> Bool {
      temporaryRecoveryRecord?.id == id || pendingRecords.contains { $0.id == id }
    }

    func load() async {
      await enqueue {
        do {
          self.records = try await self.loadOperation()
          self.errorMessage = nil
        } catch {
          self.errorMessage = "Could not load dictation history: \(error.localizedDescription)"
        }
      }
    }

    @discardableResult
    func save(_ record: DictationHistoryRecord) async -> Bool {
      var saved = false
      await enqueue {
        let previous = self.records
        self.records.removeAll { $0.id == record.id }
        self.records.append(record)
        self.records.sort { $0.completedAt > $1.completedAt }
        do {
          try await self.saveOperation(record)
          self.errorMessage = nil
          saved = true
        } catch {
          self.records = previous
          self.errorMessage = "Could not update dictation history: \(error.localizedDescription)"
        }
      }
      return saved
    }

    @discardableResult
    func delete(_ id: UUID) async -> Bool {
      if temporaryRecoveryRecord?.id == id {
        discardTemporaryRecording()
        return true
      }
      if pendingRecords.contains(where: { $0.id == id }) {
        guard await discardPending?(id) == true else { return false }
        if !records.contains(where: { $0.id == id }) { return true }
      }
      return await deleteTranscript(id)
    }

    @discardableResult
    func deleteTranscript(_ id: UUID) async -> Bool {
      var deleted = false
      await enqueue {
        let previous = self.records
        self.records.removeAll { $0.id == id }
        do {
          try await self.deleteOperation(id)
          self.errorMessage = nil
          deleted = true
        } catch {
          self.records = previous
          self.errorMessage = "Could not update dictation history: \(error.localizedDescription)"
        }
      }
      return deleted
    }

    func clear() async {
      discardTemporaryRecording()
      if !pendingRecords.isEmpty {
        await discardAllPending?()
      }
      await enqueue {
        let previous = self.records
        self.records.removeAll()
        do {
          try await self.clearOperation()
          self.errorMessage = nil
        } catch {
          self.records = previous
          self.errorMessage = "Could not update dictation history: \(error.localizedDescription)"
        }
      }
    }

    func waitForPendingWrites() async {
      await writeTail?.value
    }

    func recoverRecording(
      _ recording: UntranscribedDictationRecording,
      as record: DictationHistoryRecord
    ) {
      guard temporaryRecoveryRecord == nil else { return }
      temporaryRecording = recording
      temporaryRecoveryRecord = record
    }

    private func discardTemporaryRecording() {
      temporaryRecording = nil
      temporaryRecoveryRecord = nil
    }

    func exportRecording(_ id: UUID) {
      guard canExportRecording(id) else { return }
      let exportsRaw = pendingExportReasons[id] == .unreadable
      let panel = NSSavePanel()
      panel.allowedContentTypes = exportsRaw ? [.data] : [.wav]
      panel.nameFieldStringValue = exportsRaw ? "Dictation Recording.f32" : "Dictation Recording.wav"
      panel.begin { [weak self] response in
        guard response == .OK, let destination = panel.url else { return }
        Task { @MainActor [weak self] in
          guard let self else { return }
          if exportsRaw {
            do {
              guard let data = await pendingRawRecording?(id) else {
                throw CocoaError(.fileReadUnknown)
              }
              try await Task.detached(priority: .utility) { try data.write(to: destination) }.value
              errorMessage = nil
            } catch {
              errorMessage = "Could not export the recording: \(error.localizedDescription)"
            }
            return
          }
          let recording: UntranscribedDictationRecording?
          if temporaryRecoveryRecord?.id == id {
            recording = temporaryRecording
          } else {
            recording = await pendingRecording?(id)
          }
          guard let recording else { return }
          do {
            try await Task.detached(priority: .utility) {
              try Self.writeRecording(recording, to: destination)
            }.value
            if temporaryRecoveryRecord?.id == id { discardTemporaryRecording() }
            errorMessage = nil
          } catch {
            errorMessage = "Could not export the recording: \(error.localizedDescription)"
          }
        }
      }
    }

    private nonisolated static func writeRecording(
      _ recording: UntranscribedDictationRecording, to url: URL
    ) throws {
      guard let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: Double(recording.sampleRate),
        channels: 1, interleaved: false
      ), let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000),
        let channel = buffer.floatChannelData?[0]
      else { throw CocoaError(.fileWriteUnknown) }
      let file = try AVAudioFile(
        forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32,
        interleaved: false
      )
      try recording.samples.withUnsafeBufferPointer { samples in
        guard let source = samples.baseAddress else { return }
        for offset in stride(from: 0, to: samples.count, by: Int(buffer.frameCapacity)) {
          let count = min(Int(buffer.frameCapacity), samples.count - offset)
          buffer.frameLength = AVAudioFrameCount(count)
          channel.update(from: source.advanced(by: offset), count: count)
          try file.write(from: buffer)
        }
      }
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) async {
      let previous = writeTail
      let task = Task { @MainActor in
        await previous?.value
        await operation()
        generation += 1
      }
      writeTail = task
      await task.value
    }
  }

  @MainActor
  final class DictationHistoryViewModel: ObservableObject {
    @Published private(set) var pendingConfirmation: DictationHistoryConfirmation?
    let controller: DictationHistoryController

    init(controller: DictationHistoryController) {
      self.controller = controller
    }

    func requestClear() {
      pendingConfirmation = .clear
    }

    func requestDelete(_ id: UUID) {
      pendingConfirmation = .delete(id)
    }

    func cancelConfirmation() {
      pendingConfirmation = nil
    }

    func confirmRemoval() async {
      guard let removal = pendingConfirmation else { return }
      pendingConfirmation = nil
      switch removal {
      case .clear:
        await controller.clear()
      case .delete(let id):
        await controller.delete(id)
      }
    }
  }

  struct DictationHistoryRowPresentation: Equatable {
    let primaryTitle: String
    let primaryTranscript: String
    let rawTranscript: String?
    let canCopyClean: Bool

    init(record: DictationHistoryRecord) {
      if let cleaned = record.cleanedTranscript, record.cleanupOutcome == .cleaned {
        primaryTitle = "Cleaned"
        primaryTranscript = cleaned
        rawTranscript = record.rawTranscript
        canCopyClean = true
      } else {
        primaryTitle = record.vocabularyUnavailable == true
          ? "Raw fallback · Vocabulary unavailable"
          : "Raw fallback"
        primaryTranscript = record.rawTranscript
        rawTranscript = nil
        canCopyClean = false
      }
    }
  }

  enum DictationHistoryInboxReview {
    static let chooseNoteTitle = "Choose Note"
    static let chooseNoteIdentifier = "fleck-history-choose-note"

    static func chooser(
      _ chooser: DictationCapsuleChooser?,
      for record: DictationHistoryRecord
    ) -> DictationCapsuleChooser? {
      guard let chooser, chooser.displaysMenu, chooser.captureID == record.id,
        record.requiresInboxReview == true, record.insertionOutcome == .saved
      else { return nil }
      return chooser
    }

    static func items(
      for chooser: DictationCapsuleChooser,
      choose: @escaping (DictationCapsuleChooser, UUID?) -> Void
    ) -> [SettingsDropdownItem] {
      var items = chooser.choices.map { choice in
        let title = choice.isCurrentDestination && !chooser.allowsKeepInInbox
          ? "Retry \(choice.title)" : choice.menuTitle
        return SettingsDropdownItem(title: title, help: choice.accessibilityLabel) { choose(chooser, choice.id) }
      }
      if chooser.allowsKeepInInbox {
        items.append(SettingsDropdownItem(title: chooser.keepInboxTitle) { choose(chooser, nil) })
      }
      return items
    }
  }

#endif
