import CryptoKit
import Foundation
#if canImport(Darwin)
  import Darwin
#endif

public enum LocalStoreFolderMigrationWarning: Equatable, Sendable {
  case malformedFolderCollection
  case invalidFolderRecord
  case duplicateFolderID(UUID)
  case reservedFolderName(String)
  case duplicateFolderName(String)
  case malformedNoteFolderID(UUID)
  case orphanNoteFolderID(noteID: UUID, folderID: UUID)
}

struct LocalStoreTrashMetadata: Codable {
  var id: UUID
  var title: String
  var titleFontFamily: String?
  var tabColorHex: String?
  var createdAt: Date
  var modifiedAt: Date
  var isPinned: Bool
  var deletedAt: Date
  var agentAccess: Bool?
  var revision: UInt64?
  var folderID: UUID?
}

public enum LocalStoreSnapshotSource: Equatable, Sendable {
  case root
  case recovery
  case fresh
}

public struct LocalStoreSnapshot: Equatable, Sendable {
  public let workspace: Workspace
  public let preferences: AppPreferences
  public let commitProofs: [AgentWorkspaceCommitProof]
  public let source: LocalStoreSnapshotSource
  public let generation: UInt64
  public let folderMigrationWarnings: [LocalStoreFolderMigrationWarning]
  public let agentEventJournal: AgentEventJournal?

  public init(
    workspace: Workspace,
    preferences: AppPreferences,
    commitProofs: [AgentWorkspaceCommitProof],
    source: LocalStoreSnapshotSource,
    generation: UInt64 = 0,
    folderMigrationWarnings: [LocalStoreFolderMigrationWarning] = [],
    agentEventJournal: AgentEventJournal? = nil
  ) {
    self.workspace = workspace
    self.preferences = preferences
    self.commitProofs = commitProofs
    self.source = source
    self.generation = generation
    self.folderMigrationWarnings = folderMigrationWarnings
    self.agentEventJournal = agentEventJournal
  }
}

public enum LocalStoreSnapshotWriteResult: Equatable, Sendable {
  case committed
  case superseded
}

public final class LocalStoreSnapshotWriter: @unchecked Sendable {
  private static let hexDigits = Array("0123456789abcdef".utf8)
  struct Hooks: Sendable {
    var beforeManifestCommit: @Sendable (UInt64) throws -> Void
    var afterManifestCommit: @Sendable (UInt64) throws -> Void
    var didStageRecoveryEntry: @Sendable (String) throws -> Void
    var didHashRecoveryEntry: @Sendable (String) -> Void
    var makeUUID: @Sendable () -> UUID

    init(
      beforeManifestCommit: @escaping @Sendable (UInt64) throws -> Void = { _ in },
      afterManifestCommit: @escaping @Sendable (UInt64) throws -> Void = { _ in },
      didStageRecoveryEntry: @escaping @Sendable (String) throws -> Void = { _ in },
      didHashRecoveryEntry: @escaping @Sendable (String) -> Void = { _ in },
      makeUUID: @escaping @Sendable () -> UUID = { UUID() }
    ) {
      self.beforeManifestCommit = beforeManifestCommit
      self.afterManifestCommit = afterManifestCommit
      self.didStageRecoveryEntry = didStageRecoveryEntry
      self.didHashRecoveryEntry = didHashRecoveryEntry
      self.makeUUID = makeUUID
    }
  }

  private struct Manifest: Codable {
    var formatVersion: Int?
    var noteOrder: [UUID]
    var selectedNoteID: UUID?
    var metadata: [UUID: Metadata]
    var folders: FolderCollection?
    var snapshotGeneration: UInt64?
    var snapshotIntegrityVersion: Int?
    var markdownSHA256: [String: String]?
    var rtfSHA256: [String: String]?
    var preferencesSHA256: String?
    var agentCommitProofs: [AgentWorkspaceCommitProof]?
    var agentEventJournal: AgentEventJournal?
    var agentEventJournalSHA256: String?
    var agentEventJournalWasPresent: Bool
    var agentEventJournalSHA256WasPresent: Bool
    var dictationFilingLedger: DictationFilingLedger?
    var dictationFilingLedgerSHA256: String?

    init(
      formatVersion: Int?,
      noteOrder: [UUID],
      selectedNoteID: UUID?,
      metadata: [UUID: Metadata],
      folders: FolderCollection?,
      snapshotGeneration: UInt64?,
      snapshotIntegrityVersion: Int?,
      markdownSHA256: [String: String]?,
      rtfSHA256: [String: String]?,
      preferencesSHA256: String?,
      agentCommitProofs: [AgentWorkspaceCommitProof]?,
      agentEventJournal: AgentEventJournal,
      agentEventJournalSHA256: String,
      dictationFilingLedger: DictationFilingLedger,
      dictationFilingLedgerSHA256: String
    ) {
      self.formatVersion = formatVersion
      self.noteOrder = noteOrder
      self.selectedNoteID = selectedNoteID
      self.metadata = metadata
      self.folders = folders
      self.snapshotGeneration = snapshotGeneration
      self.snapshotIntegrityVersion = snapshotIntegrityVersion
      self.markdownSHA256 = markdownSHA256
      self.rtfSHA256 = rtfSHA256
      self.preferencesSHA256 = preferencesSHA256
      self.agentCommitProofs = agentCommitProofs
      self.agentEventJournal = agentEventJournal
      self.agentEventJournalSHA256 = agentEventJournalSHA256
      agentEventJournalWasPresent = true
      agentEventJournalSHA256WasPresent = true
      self.dictationFilingLedger = dictationFilingLedger
      self.dictationFilingLedgerSHA256 = dictationFilingLedgerSHA256
    }

    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      formatVersion = try container.decodeIfPresent(Int.self, forKey: .formatVersion)
      noteOrder = try container.decode([UUID].self, forKey: .noteOrder)
      selectedNoteID = try container.decodeIfPresent(UUID.self, forKey: .selectedNoteID)
      metadata = try container.decode([UUID: Metadata].self, forKey: .metadata)
      if container.contains(.folders) {
        folders = try container.decodeNil(forKey: .folders)
          ? FolderCollection(malformed: true)
          : container.decode(FolderCollection.self, forKey: .folders)
      } else {
        folders = nil
      }
      snapshotGeneration = try container.decodeIfPresent(UInt64.self, forKey: .snapshotGeneration)
      snapshotIntegrityVersion = try container.decodeIfPresent(
        Int.self,
        forKey: .snapshotIntegrityVersion
      )
      markdownSHA256 = try container.decodeIfPresent(
        [String: String].self,
        forKey: .markdownSHA256
      )
      rtfSHA256 = try container.decodeIfPresent([String: String].self, forKey: .rtfSHA256)
      preferencesSHA256 = try container.decodeIfPresent(String.self, forKey: .preferencesSHA256)
      agentCommitProofs = try container.decodeIfPresent(
        [AgentWorkspaceCommitProof].self,
        forKey: .agentCommitProofs
      )
      agentEventJournalWasPresent = container.contains(.agentEventJournal)
      agentEventJournalSHA256WasPresent = container.contains(.agentEventJournalSHA256)
      agentEventJournal = try container.decodeIfPresent(
        AgentEventJournal.self,
        forKey: .agentEventJournal
      )
      agentEventJournalSHA256 = try container.decodeIfPresent(
        String.self,
        forKey: .agentEventJournalSHA256
      )
      if container.contains(.dictationFilingLedger)
        || container.contains(.dictationFilingLedgerSHA256)
      {
        dictationFilingLedger = try container.decode(
          DictationFilingLedger.self, forKey: .dictationFilingLedger
        )
        dictationFilingLedgerSHA256 = try container.decode(
          String.self, forKey: .dictationFilingLedgerSHA256
        )
      }
    }

    private enum CodingKeys: String, CodingKey {
      case formatVersion
      case noteOrder
      case selectedNoteID
      case metadata
      case folders
      case snapshotGeneration
      case snapshotIntegrityVersion
      case markdownSHA256
      case rtfSHA256
      case preferencesSHA256
      case agentCommitProofs
      case agentEventJournal
      case agentEventJournalSHA256
      case dictationFilingLedger
      case dictationFilingLedgerSHA256
    }
  }

  private struct FolderRecord: Codable {
    let id: UUID?
    let name: String?

    init(id: UUID, name: String) {
      self.id = id
      self.name = name
    }

    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      id = try? container.decode(UUID.self, forKey: .id)
      name = try? container.decode(String.self, forKey: .name)
    }

    private enum CodingKeys: String, CodingKey {
      case id
      case name
    }
  }

  private struct FolderCollection: Codable {
    let elements: [FolderRecord?]
    let isMalformed: Bool

    init(records: [FolderRecord]) {
      elements = records.map(Optional.some)
      isMalformed = false
    }

    init(malformed: Bool) {
      elements = []
      isMalformed = malformed
    }

    init(from decoder: Decoder) throws {
      do {
        var container = try decoder.unkeyedContainer()
        var elements: [FolderRecord?] = []
        while !container.isAtEnd {
          let element = try container.superDecoder()
          if let record = try? FolderRecord(from: element) {
            elements.append(record)
          } else {
            elements.append(nil)
          }
        }
        self.elements = elements
        isMalformed = false
      } catch {
        elements = []
        isMalformed = true
      }
    }

    func encode(to encoder: Encoder) throws {
      var container = encoder.unkeyedContainer()
      for element in elements {
        if let record = element {
          try container.encode(record)
        }
      }
    }
  }

  private struct Metadata: Codable {
    var title: String
    var titleFontFamily: String?
    var tabColorHex: String?
    var createdAt: Date
    var modifiedAt: Date
    var isPinned: Bool
    var agentAccess: Bool?
    var revision: UInt64?
    var folderID: UUID?
    var folderIDWasMalformed = false

    init(
      title: String,
      titleFontFamily: String?,
      tabColorHex: String?,
      createdAt: Date,
      modifiedAt: Date,
      isPinned: Bool,
      agentAccess: Bool?,
      revision: UInt64?,
      folderID: UUID?
    ) {
      self.title = title
      self.titleFontFamily = titleFontFamily
      self.tabColorHex = tabColorHex
      self.createdAt = createdAt
      self.modifiedAt = modifiedAt
      self.isPinned = isPinned
      self.agentAccess = agentAccess
      self.revision = revision
      self.folderID = folderID
    }

    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      title = try container.decode(String.self, forKey: .title)
      titleFontFamily = try container.decodeIfPresent(String.self, forKey: .titleFontFamily)
      tabColorHex = try container.decodeIfPresent(String.self, forKey: .tabColorHex)
      createdAt = try container.decode(Date.self, forKey: .createdAt)
      modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
      isPinned = try container.decode(Bool.self, forKey: .isPinned)
      agentAccess = try container.decodeIfPresent(Bool.self, forKey: .agentAccess)
      revision = try container.decodeIfPresent(UInt64.self, forKey: .revision)
      if container.contains(.folderID) {
        if try container.decodeNil(forKey: .folderID) {
          folderID = nil
        } else if let decoded = try? container.decode(UUID.self, forKey: .folderID) {
          folderID = decoded
        } else {
          folderID = nil
          folderIDWasMalformed = true
        }
      } else {
        folderID = nil
      }
    }

    func encode(to encoder: Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(title, forKey: .title)
      try container.encodeIfPresent(titleFontFamily, forKey: .titleFontFamily)
      try container.encodeIfPresent(tabColorHex, forKey: .tabColorHex)
      try container.encode(createdAt, forKey: .createdAt)
      try container.encode(modifiedAt, forKey: .modifiedAt)
      try container.encode(isPinned, forKey: .isPinned)
      try container.encodeIfPresent(agentAccess, forKey: .agentAccess)
      try container.encodeIfPresent(revision, forKey: .revision)
      try container.encodeIfPresent(folderID, forKey: .folderID)
    }

    private enum CodingKeys: String, CodingKey {
      case title
      case titleFontFamily
      case tabColorHex
      case createdAt
      case modifiedAt
      case isPinned
      case agentAccess
      case revision
      case folderID
    }
  }

  private struct LoadedCandidate {
    let snapshot: LocalStoreSnapshot
    let manifest: Manifest
    let directory: URL
    let markdownWithChangedEncoding: Set<UUID>
  }

  private static let formatVersion = 2
  private static let integrityVersion = 1
  private static let filingIntegrityVersion = 2
  private static let maximumCommitProofs = 256
  private static let trashLifetime: TimeInterval = 30 * 24 * 60 * 60

  private let rootURL: URL
  private let recoveryURL: URL

  private struct RecoveryFingerprint: Equatable {
    var device: UInt64
    var inode: UInt64
    var size: Int64
    var modifiedSeconds: Int64
    var modifiedNanoseconds: Int64
    var changedSeconds: Int64
    var changedNanoseconds: Int64
  }

  private struct VerifiedRecoveryFile {
    var fingerprint: RecoveryFingerprint
    var hash: String
    var verifiedAt: UInt64
  }

  private var verifiedRecoveryFiles: [String: VerifiedRecoveryFile] = [:]

  private let fileManager: FileManager
  private let now: @Sendable () -> Date
  private let recoveryVerificationIntervalNanoseconds: UInt64
  private let monotonicNow: @Sendable () -> UInt64
  private let hooks: Hooks
  private let lock = NSLock()
  private var highestCommittedGeneration: UInt64?
  private var highestAdmittedGeneration: UInt64?

  public convenience init(
    rootURL: URL,
    fileManager: FileManager = .default,
    now: @escaping @Sendable () -> Date = Date.init,
    recoveryVerificationInterval: TimeInterval = 300,
    monotonicNow: @escaping @Sendable () -> UInt64 = {
      #if canImport(Darwin)
        clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
      #else
        DispatchTime.now().uptimeNanoseconds
      #endif
    }
  ) {
    self.init(
      rootURL: rootURL,
      fileManager: fileManager,
      now: now,
      recoveryVerificationInterval: recoveryVerificationInterval,
      monotonicNow: monotonicNow,
      hooks: Hooks()
    )
  }

  init(
    rootURL: URL,
    fileManager: FileManager = .default,
    now: @escaping @Sendable () -> Date = Date.init,
    recoveryVerificationInterval: TimeInterval = 300,
    monotonicNow: @escaping @Sendable () -> UInt64 = {
      #if canImport(Darwin)
        clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
      #else
        DispatchTime.now().uptimeNanoseconds
      #endif
    },
    hooks: Hooks
  ) {
    self.rootURL = rootURL
    recoveryURL = rootURL.appendingPathComponent("Recovery", isDirectory: true)
    self.fileManager = fileManager
    self.now = now
    let verificationInterval = recoveryVerificationInterval
    if !verificationInterval.isFinite
      || verificationInterval * 1_000_000_000 >= Double(UInt64.max)
    {
      recoveryVerificationIntervalNanoseconds = .max
    } else {
      recoveryVerificationIntervalNanoseconds = UInt64(
        max(0, verificationInterval) * 1_000_000_000
      )
    }
    self.monotonicNow = monotonicNow
    self.hooks = hooks
  }

  @discardableResult
  public func save(
    workspace: Workspace,
    preferences: AppPreferences,
    generation: UInt64,
    commitProof: AgentWorkspaceCommitProof? = nil,
    trashedNotes: [Note] = []
  ) throws -> LocalStoreSnapshotWriteResult {
    try lock.withLock {
      guard workspace.dictationFilingLedger.isValid else {
        throw LocalStore.StoreError.invalidSnapshot
      }
      initializeWatermarkIfNeeded()
      if let highestAdmittedGeneration,
        generation < highestAdmittedGeneration
      {
        return .superseded
      }
      highestAdmittedGeneration = max(
        highestAdmittedGeneration ?? 0,
        generation
      )
      try fileManager.createDirectory(
        at: rootURL,
        withIntermediateDirectories: true
      )
      let validRoot = loadCandidate(in: rootURL, source: .root)
      let validRecovery = validRoot == nil
        ? loadCandidate(in: recoveryURL, source: .recovery)
        : nil
      let priorLedger = (validRoot ?? validRecovery)?.snapshot.workspace.dictationFilingLedger
        ?? .init()
      guard workspace.dictationFilingLedger.preserves(priorLedger) else {
        throw LocalStore.StoreError.invalidSnapshot
      }
      if !trashedNotes.isEmpty {
        for note in trashedNotes {
          try archiveInTrash(note)
        }
        try purgeExpiredTrashLocked()
      }
      if let validRoot {
        try createRecovery(from: validRoot)
      }

      let priorCandidate = validRoot ?? validRecovery
      var eventJournal: AgentEventJournal
      let canCaptureChanges: Bool
      if let validRoot {
        eventJournal =
          validRoot.manifest.agentEventJournal
          ?? AgentEventJournal(epoch: hooks.makeUUID(), historyIncomplete: true)
        canCaptureChanges = true
      } else if let validRecovery {
        eventJournal =
          validRecovery.manifest.agentEventJournal
          ?? AgentEventJournal(epoch: hooks.makeUUID(), historyIncomplete: true)
        if validRecovery.manifest.agentEventJournal != nil {
          eventJournal.markIncompleteAndRotate(to: hooks.makeUUID())
        }
        canCaptureChanges = true
      } else {
        let hasPriorManifest = [rootURL, recoveryURL].contains {
          fileManager.fileExists(atPath: $0.appendingPathComponent("workspace.json").path)
        }
        eventJournal = AgentEventJournal(
          epoch: hooks.makeUUID(),
          historyIncomplete: hasPriorManifest
        )
        canCaptureChanges = !hasPriorManifest
      }
      let saveDate = now()
      if canCaptureChanges {
        let previousFolderIDs = Dictionary(
          uniqueKeysWithValues: (priorCandidate?.manifest.metadata ?? [:]).compactMap {
            noteID, metadata in
            metadata.folderID.map { (noteID, $0) }
          }
        )
        try eventJournal.captureChanges(
          from: priorCandidate?.snapshot.workspace,
          to: workspace,
          previousFolderIDs: previousFolderIDs,
          commitProof: commitProof,
          occurredAt: saveDate,
          makeUUID: hooks.makeUUID
        )
      }
      try eventJournal.trim(now: saveDate)
      let eventJournalSHA256 = sha256(try eventJournal.canonicalData())

      let reusableManifest = validRoot.flatMap {
        Self.supportsIntegrity($0.manifest.snapshotIntegrityVersion) ? $0.manifest : nil
      }
      let preferencesData = try encoder().encode(preferences)
      let preferencesHash = sha256(preferencesData)
      if preferencesHash != reusableManifest?.preferencesSHA256 {
        try preferencesData.write(
          to: rootURL.appendingPathComponent("preferences.json"),
          options: .atomic
        )
      }

      let previousNotes = reusableManifest == nil ? [:] : Dictionary(
        (validRoot?.snapshot.workspace.notes ?? []).map { ($0.id, $0) },
        uniquingKeysWith: { first, _ in first }
      )
      var markdownHashes: [String: String] = [:]
      var rtfHashes: [String: String] = [:]
      for note in workspace.notes {
        let key = note.id.uuidString.lowercased()
        let previous = previousNotes[note.id]
        if let previous, let previousHash = reusableManifest?.markdownSHA256?[key],
          validRoot?.markdownWithChangedEncoding.contains(note.id) == false,
          previous.body.utf8.elementsEqual(note.body.utf8)
        {
          markdownHashes[key] = previousHash
        } else {
          let bodyData = Data(note.body.utf8)
          markdownHashes[key] = sha256(bodyData)
          try bodyData.write(to: noteURL(note.id, in: rootURL), options: .atomic)
        }
        if let richTextRTF = note.richTextRTF {
          if let previousHash = reusableManifest?.rtfSHA256?[key],
            previous?.richTextRTF == richTextRTF
          {
            rtfHashes[key] = previousHash
          } else {
            rtfHashes[key] = sha256(richTextRTF)
            try richTextRTF.write(to: rtfURL(note.id, in: rootURL), options: .atomic)
          }
        }
      }

      var proofs = (priorCandidate?.manifest.agentCommitProofs ?? [])
        .filter { $0.expiresAt > now() }
      if let commitProof {
        proofs.removeAll { $0.changeID == commitProof.changeID }
        proofs.append(commitProof)
      }
      proofs = Array(
        proofs
          .sorted {
            if $0.expiresAt != $1.expiresAt {
              return $0.expiresAt > $1.expiresAt
            }
            return $0.changeID.uuidString < $1.changeID.uuidString
          }
          .prefix(Self.maximumCommitProofs)
      )

      let manifest = Manifest(
        formatVersion: Self.formatVersion,
        noteOrder: workspace.notes.map(\.id),
        selectedNoteID: workspace.selectedNoteID,
        metadata: Dictionary(
          uniqueKeysWithValues: workspace.notes.map { note in
            (
              note.id,
              Metadata(
                title: note.title,
                titleFontFamily: note.titleFontFamily,
                tabColorHex: note.tabColorHex,
                createdAt: note.createdAt,
                modifiedAt: note.modifiedAt,
                isPinned: note.isPinned,
                agentAccess: note.agentAccess,
                revision: note.revision,
                folderID: note.folderID
              )
            )
          }
        ),
        folders: FolderCollection(
          records: workspace.folders.map { FolderRecord(id: $0.id, name: $0.name) }
        ),
        snapshotGeneration: generation,
        snapshotIntegrityVersion: workspace.dictationFilingLedger.commits.isEmpty
          ? Self.integrityVersion : Self.filingIntegrityVersion,
        markdownSHA256: markdownHashes,
        rtfSHA256: rtfHashes,
        preferencesSHA256: preferencesHash,
        agentCommitProofs: proofs,
        agentEventJournal: eventJournal,
        agentEventJournalSHA256: eventJournalSHA256,
        dictationFilingLedger: workspace.dictationFilingLedger,
        dictationFilingLedgerSHA256: sha256(
          try workspace.dictationFilingLedger.canonicalData()
        )
      )
      try hooks.beforeManifestCommit(generation)
      try encoder().encode(manifest).write(
        to: rootURL.appendingPathComponent("workspace.json"),
        options: .atomic
      )
      highestCommittedGeneration = generation

      try? hooks.afterManifestCommit(generation)
      cleanupOrphans(workspace: workspace)
      return .committed
    }
  }

  public func loadSnapshot() throws -> LocalStoreSnapshot {
    try lock.withLock {
      try fileManager.createDirectory(
        at: rootURL,
        withIntermediateDirectories: true
      )
      if let root = loadCandidate(in: rootURL, source: .root) {
        highestCommittedGeneration = max(
          highestCommittedGeneration ?? 0,
          root.manifest.snapshotGeneration ?? 0
        )
        highestAdmittedGeneration = max(
          highestAdmittedGeneration ?? 0,
          root.manifest.snapshotGeneration ?? 0
        )
        return root.snapshot
      }
      if let recovery = loadCandidate(in: recoveryURL, source: .recovery) {
        highestCommittedGeneration = max(
          highestCommittedGeneration ?? 0,
          recovery.manifest.snapshotGeneration ?? 0
        )
        highestAdmittedGeneration = max(
          highestAdmittedGeneration ?? 0,
          recovery.manifest.snapshotGeneration ?? 0
        )
        return recovery.snapshot
      }

      let rootManifest = rootURL.appendingPathComponent("workspace.json")
      let recoveryManifest = recoveryURL.appendingPathComponent("workspace.json")
      if fileManager.fileExists(atPath: rootManifest.path)
        || fileManager.fileExists(atPath: recoveryManifest.path)
      {
        throw LocalStore.StoreError.invalidSnapshot
      }
      var workspace = Workspace()
      workspace.ensureNoteExists()
      return LocalStoreSnapshot(
        workspace: workspace,
        preferences: AppPreferences(),
        commitProofs: [],
        source: .fresh,
        generation: 0
      )
    }
  }

  func purgeExpiredTrash() throws {
    try lock.withLock {
      try purgeExpiredTrashLocked()
    }
  }

  private func initializeWatermarkIfNeeded() {
    guard highestCommittedGeneration == nil else { return }
    let root = loadCandidate(in: rootURL, source: .root)
    let recovery = loadCandidate(in: recoveryURL, source: .recovery)
    highestCommittedGeneration = max(
      root?.manifest.snapshotGeneration ?? 0,
      recovery?.manifest.snapshotGeneration ?? 0
    )
    highestAdmittedGeneration = highestCommittedGeneration
  }

  private func repairFolders(
    _ collection: FolderCollection?
  ) -> (
    folders: [Folder],
    warnings: [LocalStoreFolderMigrationWarning]
  ) {
    guard let collection else { return ([], []) }

    var warnings: [LocalStoreFolderMigrationWarning] = []
    if collection.isMalformed {
      warnings.append(.malformedFolderCollection)
    }

    var folders: [Folder] = []
    var folderIDs = Set<UUID>()
    var folderNameKeys = Set<String>()
    for element in collection.elements {
      guard let record = element else {
        warnings.append(.invalidFolderRecord)
        continue
      }
      guard let id = record.id, let rawName = record.name else {
        warnings.append(.invalidFolderRecord)
        continue
      }
      guard !folderIDs.contains(id) else {
        warnings.append(.duplicateFolderID(id))
        continue
      }

      let normalizedName: String
      do {
        normalizedName = try Folder.normalizedName(rawName)
      } catch let error as FolderError where error == .reservedName {
        warnings.append(.reservedFolderName(rawName))
        continue
      } catch {
        warnings.append(.invalidFolderRecord)
        continue
      }

      var repairedName = normalizedName
      if folderNameKeys.contains(Folder.nameKey(repairedName)) {
        let baseName = folders.first {
          Folder.nameKey($0.name) == Folder.nameKey(repairedName)
        }?.name ?? repairedName
        var suffixNumber = 2
        repeat {
          let suffix = " (\(suffixNumber))"
          let prefixLimit = max(1, 80 - suffix.count)
          repairedName = String(baseName.prefix(prefixLimit)) + suffix
          suffixNumber += 1
        } while folderNameKeys.contains(Folder.nameKey(repairedName))
        warnings.append(.duplicateFolderName(normalizedName))
      }

      guard let folder = try? Folder(id: id, name: repairedName) else {
        warnings.append(.invalidFolderRecord)
        continue
      }
      folders.append(folder)
      folderIDs.insert(id)
      folderNameKeys.insert(Folder.nameKey(folder.name))
    }
    return (folders, warnings)
  }

  private func loadCandidate(
    in directory: URL,
    source: LocalStoreSnapshotSource
  ) -> LoadedCandidate? {
    guard
      let manifestData = try? Data(
        contentsOf: directory.appendingPathComponent("workspace.json")
      ),
      let manifest = try? decoder().decode(Manifest.self, from: manifestData),
      manifest.formatVersion == nil
        || manifest.formatVersion == 1
        || manifest.formatVersion == Self.formatVersion
    else {
      return nil
    }
    if manifest.formatVersion == Self.formatVersion,
      !Self.supportsIntegrity(manifest.snapshotIntegrityVersion)
    {
      return nil
    }
    guard
      manifest.agentEventJournalWasPresent
        == manifest.agentEventJournalSHA256WasPresent
    else {
      return nil
    }
    if manifest.agentEventJournalWasPresent {
      guard
        let journal = manifest.agentEventJournal,
        let expectedHash = manifest.agentEventJournalSHA256,
        let journalData = try? journal.canonicalData(),
        sha256(journalData) == expectedHash
      else {
        return nil
      }
    }

    let preferencesURL = directory.appendingPathComponent("preferences.json")
    let preferencesData = try? Data(contentsOf: preferencesURL)
    let preferences: AppPreferences
    if let preferencesData,
      let decoded = try? decoder().decode(AppPreferences.self, from: preferencesData)
    {
      preferences = decoded
    } else if manifest.snapshotIntegrityVersion == nil {
      preferences = AppPreferences()
    } else {
      return nil
    }

    let integrityHashes: (markdown: [String: String], rtf: [String: String])?
    if Self.supportsIntegrity(manifest.snapshotIntegrityVersion) {
      guard
        let preferencesData,
        let preferencesSHA256 = manifest.preferencesSHA256,
        sha256(preferencesData) == preferencesSHA256,
        let markdownSHA256 = manifest.markdownSHA256,
        let rtfSHA256 = manifest.rtfSHA256
      else {
        return nil
      }
      integrityHashes = (markdownSHA256, rtfSHA256)
    } else if manifest.snapshotIntegrityVersion != nil {
      return nil
    } else {
      integrityHashes = nil
    }

    if manifest.snapshotIntegrityVersion == Self.filingIntegrityVersion,
      manifest.dictationFilingLedger == nil
    { return nil }
    if let ledger = manifest.dictationFilingLedger {
      guard ledger.isValid,
        let expectedHash = manifest.dictationFilingLedgerSHA256,
        let ledgerData = try? ledger.canonicalData(),
        sha256(ledgerData) == expectedHash,
        ledger.commits.isEmpty
          || manifest.snapshotIntegrityVersion == Self.filingIntegrityVersion
      else { return nil }
    }

    let folderRepair = repairFolders(manifest.folders)
    var folderMigrationWarnings = folderRepair.warnings
    let validFolderIDs = Set(folderRepair.folders.map(\.id))
    var markdownWithChangedEncoding = Set<UUID>()
    var notes: [Note] = []
    notes.reserveCapacity(manifest.noteOrder.count)
    for id in manifest.noteOrder {
      guard let metadata = manifest.metadata[id] else {
        if integrityHashes != nil { return nil }
        continue
      }
      let body: String
      let richTextRTF: Data?
      if let integrityHashes {
        let key = id.uuidString.lowercased()
        guard
          let expected = integrityHashes.markdown[key],
          let bodyData = try? Data(contentsOf: noteURL(id, in: directory)),
          sha256(bodyData) == expected,
          let verifiedBody = String(data: bodyData, encoding: .utf8)
        else { return nil }
        body = verifiedBody
        if verifiedBody.utf8.count != bodyData.count {
          markdownWithChangedEncoding.insert(id)
        }
        if let expectedRTF = integrityHashes.rtf[key] {
          guard
            let richTextData = try? Data(contentsOf: rtfURL(id, in: directory)),
            sha256(richTextData) == expectedRTF
          else { return nil }
          richTextRTF = richTextData
        } else {
          richTextRTF = nil
        }
      } else {
        guard
          let legacyBody = try? String(
            contentsOf: noteURL(id, in: directory),
            encoding: .utf8
          )
        else { continue }
        body = legacyBody
        richTextRTF = try? Data(contentsOf: rtfURL(id, in: directory))
      }
      let folderID: UUID?
      if metadata.folderIDWasMalformed {
        folderID = nil
        folderMigrationWarnings.append(.malformedNoteFolderID(id))
      } else if let metadataFolderID = metadata.folderID {
        if validFolderIDs.contains(metadataFolderID) {
          folderID = metadataFolderID
        } else {
          folderID = nil
          folderMigrationWarnings.append(
            .orphanNoteFolderID(noteID: id, folderID: metadataFolderID)
          )
        }
      } else {
        folderID = nil
      }
      notes.append(Note(
        id: id,
        title: metadata.title,
        body: body,
        richTextRTF: richTextRTF,
        tabColorHex: metadata.tabColorHex,
        createdAt: metadata.createdAt,
        modifiedAt: metadata.modifiedAt,
        isPinned: metadata.isPinned,
        agentAccess: metadata.agentAccess ?? false,
        revision: metadata.revision ?? 0,
        folderID: folderID,
        titleFontFamily: metadata.titleFontFamily
      ))
    }
    var workspace = Workspace(
      notes: notes,
      selectedNoteID: manifest.selectedNoteID,
      folders: folderRepair.folders,
      dictationFilingLedger: manifest.dictationFilingLedger ?? .init()
    )
    workspace.ensureNoteExists()
    return LoadedCandidate(
      snapshot: LocalStoreSnapshot(
        workspace: workspace,
        preferences: preferences,
        commitProofs: (manifest.agentCommitProofs ?? [])
          .filter { $0.expiresAt > now() },
        source: source,
        generation: manifest.snapshotGeneration ?? 0,
        folderMigrationWarnings: folderMigrationWarnings,
        agentEventJournal: manifest.agentEventJournal
      ),
      manifest: manifest,
      directory: directory,
      markdownWithChangedEncoding: markdownWithChangedEncoding
    )
  }

  private func createRecovery(from root: LoadedCandidate) throws {
    #if canImport(Darwin)
      var recoveryInfo = stat()
      if Self.supportsIntegrity(root.manifest.snapshotIntegrityVersion),
        lstat(recoveryURL.path, &recoveryInfo) == 0,
        recoveryInfo.st_mode & S_IFMT == S_IFDIR
      {
        do {
          try writeRecovery(from: root, incremental: true)
          return
        } catch {
        }
      }
    #endif
    try writeRecovery(from: root, incremental: false)
  }

  private func writeRecovery(from root: LoadedCandidate, incremental: Bool) throws {
    let staging = rootURL.appendingPathComponent(
      "Recovery.staging",
      isDirectory: true
    )
    try? fileManager.removeItem(at: staging)
    try fileManager.createDirectory(
      at: staging,
      withIntermediateDirectories: true
    )
    do {
      #if canImport(Darwin)
        // Carrying the live generation replaces staging wholesale, so it has to
        // happen before anything else writes into it.
        let carriedGeneration = incremental && cloneRecoveryDirectory(to: staging)
      #endif
      var filenames: [(String, String?)] = []
      let preferencesSource = root.directory.appendingPathComponent(
        "preferences.json"
      )
      if fileManager.fileExists(atPath: preferencesSource.path) {
        filenames.append(("preferences.json", root.manifest.preferencesSHA256))
      } else {
        try encoder().encode(root.snapshot.preferences).write(
          to: staging.appendingPathComponent("preferences.json"),
          options: .atomic
        )
      }
      for id in root.manifest.noteOrder {
        let key = id.uuidString.lowercased()
        filenames.append((noteURL(id, in: root.directory).lastPathComponent,
                          root.manifest.markdownSHA256?[key]))
        let richText = rtfURL(id, in: root.directory)
        let richTextHash = root.manifest.rtfSHA256?[key]
        if richTextHash != nil || (!incremental && fileManager.fileExists(atPath: richText.path))
        {
          filenames.append((richText.lastPathComponent, richTextHash))
        }
      }
      filenames.append(("workspace.json", nil))
      var stagedFiles: [String: VerifiedRecoveryFile] = [:]
      for (filename, expectedHash) in filenames {
        let source = root.directory.appendingPathComponent(filename)
        let staged = staging.appendingPathComponent(filename)
        #if canImport(Darwin)
          if carriedGeneration {
            var carried = false
            if let expectedHash {
              switch cachedRecoveryState(
                recoveryURL.appendingPathComponent(filename),
                filename: filename,
                hash: expectedHash
              ) {
              case .verified(let entry):
                if let fingerprint = recoveryFingerprint(staged) {
                  stagedFiles[filename] = VerifiedRecoveryFile(
                    fingerprint: fingerprint,
                    hash: expectedHash,
                    verifiedAt: entry.verifiedAt
                  )
                  carried = true
                }
              case .unknown:
                if let verified = verifiedStagedFile(
                  staged,
                  filename: filename,
                  hash: expectedHash
                ) {
                  stagedFiles[filename] = verified
                  carried = true
                }
              case .stale:
                break
              }
            }
            if carried {
              try hooks.didStageRecoveryEntry(filename)
              continue
            }
            try? fileManager.removeItem(at: staged)
          }
          if incremental {
            guard
              filename == "workspace.json"
                || fileManager.fileExists(atPath: source.path)
            else { continue }
            try copyRecoveryFile(from: source, to: staged)
            if let expectedHash, let fingerprint = recoveryFingerprint(staged) {
              stagedFiles[filename] = VerifiedRecoveryFile(
                fingerprint: fingerprint,
                hash: expectedHash,
                verifiedAt: monotonicNow()
              )
            }
            try hooks.didStageRecoveryEntry(filename)
            continue
          }
        #endif
        guard filename == "workspace.json" || fileManager.fileExists(atPath: source.path)
        else { continue }
        try copyRecoveryFile(from: source, to: staged)
      }
      if incremental {
        #if canImport(Darwin)
          if carriedGeneration {
            cleanupOrphans(keeping: Set(filenames.map(\.0)), in: staging)
          }
          try swapRecovery(at: staging)
        #endif
        // Staging holds exactly this generation's files, so the swap leaves no
        // orphans behind; the swapped-out generation is the only removal left.
        try? fileManager.removeItem(at: staging)
        #if canImport(Darwin)
          verifiedRecoveryFiles = stagedFiles
        #endif
      } else {
        try? fileManager.removeItem(at: recoveryURL)
        try fileManager.moveItem(at: staging, to: recoveryURL)
        #if canImport(Darwin)
          verifiedRecoveryFiles = filenames.reduce(into: [:]) { cached, entry in
            guard let hash = entry.1,
              let fingerprint = recoveryFingerprint(
                recoveryURL.appendingPathComponent(entry.0)
              )
            else { return }
            cached[entry.0] = VerifiedRecoveryFile(
              fingerprint: fingerprint,
              hash: hash,
              verifiedAt: monotonicNow()
            )
          }
        #endif
      }
    } catch {
      try? fileManager.removeItem(at: staging)
      throw error
    }
  }

  #if canImport(Darwin)
    private func swapRecovery(at staging: URL) throws {
      let result = staging.withUnsafeFileSystemRepresentation { from in
        recoveryURL.withUnsafeFileSystemRepresentation { to in
          renamex_np(from, to, UInt32(RENAME_SWAP))
        }
      }
      if result == 0 { return }
      guard errno == ENOTSUP || errno == EOPNOTSUPP else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
      }
      try? fileManager.removeItem(at: recoveryURL)
      try fileManager.moveItem(at: staging, to: recoveryURL)
    }

    /// Clones the live generation into staging with one copy-on-write directory
    /// clone. Unchanged files then need no per-file copy, and hard-linking them
    /// individually costs far more than the whole clone.
    private func cloneRecoveryDirectory(to staging: URL) -> Bool {
      try? fileManager.removeItem(at: staging)
      let result = recoveryURL.withUnsafeFileSystemRepresentation { from in
        staging.withUnsafeFileSystemRepresentation { to in
          clonefile(from, to, UInt32(CLONE_NOFOLLOW))
        }
      }
      if result == 0 {
        // Staging carries the previous generation's manifest only until the
        // fresh one is staged, so no reader can pair it with new files.
        try? fileManager.removeItem(
          at: staging.appendingPathComponent("workspace.json")
        )
        return true
      }
      try? fileManager.removeItem(at: staging)
      try? fileManager.createDirectory(
        at: staging,
        withIntermediateDirectories: true
      )
      return false
    }
  #endif

  #if canImport(Darwin)
    private func recoveryFingerprint(_ url: URL) -> RecoveryFingerprint? {
      var info = stat()
      guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
        info.st_nlink == 1
      else { return nil }
      return RecoveryFingerprint(
        device: UInt64(info.st_dev),
        inode: UInt64(info.st_ino),
        size: Int64(info.st_size),
        modifiedSeconds: Int64(info.st_mtimespec.tv_sec),
        modifiedNanoseconds: Int64(info.st_mtimespec.tv_nsec),
        changedSeconds: Int64(info.st_ctimespec.tv_sec),
        changedNanoseconds: Int64(info.st_ctimespec.tv_nsec)
      )
    }

    private enum CachedRecoveryState {
      case verified(VerifiedRecoveryFile)
      case stale
      case unknown
    }

    /// A recovery file whose fingerprint still matches the one recorded after
    /// its last verified write holds the expected bytes without re-reading and
    /// hashing them. A file with additional hard links, a different inode,
    /// size, modification or change time, or a verification older than the
    /// trust window is not trusted; the recorded verification instant is
    /// carried forward unchanged, so a steady stream of saves cannot keep
    /// extending it.
    private func cachedRecoveryState(
      _ url: URL,
      filename: String,
      hash: String
    ) -> CachedRecoveryState {
      guard let fingerprint = recoveryFingerprint(url) else { return .unknown }
      guard let verified = verifiedRecoveryFiles[filename],
        verified.fingerprint == fingerprint,
        monotonicNow() &- verified.verifiedAt < recoveryVerificationIntervalNanoseconds
      else { return .unknown }
      // The recorded hash describes these bytes, so a different expected hash
      // means the file is known to be stale and needs no read to prove it.
      return verified.hash == hash ? .verified(verified) : .stale
    }

    /// Verifies the bytes that will actually be swapped in, not the live file
    /// they were cloned from.
    private func verifiedStagedFile(
      _ url: URL,
      filename: String,
      hash: String
    ) -> VerifiedRecoveryFile? {
      guard let data = try? Data(contentsOf: url) else { return nil }
      hooks.didHashRecoveryEntry(filename)
      guard let fingerprint = recoveryFingerprint(url), sha256(data) == hash
      else { return nil }
      return VerifiedRecoveryFile(
        fingerprint: fingerprint,
        hash: hash,
        verifiedAt: monotonicNow()
      )
    }
  #endif

  private func copyRecoveryFile(from source: URL, to destination: URL) throws {
    #if canImport(Darwin)
      let result = source.withUnsafeFileSystemRepresentation { from in
        destination.withUnsafeFileSystemRepresentation { to in
          clonefile(from, to, UInt32(CLONE_NOFOLLOW))
        }
      }
      if result == 0 { return }
    #endif
    try fileManager.copyItem(at: source, to: destination)
  }

  private func cleanupOrphans(workspace: Workspace) {
    let live = Set(
      workspace.notes.flatMap {
        [noteURL($0.id, in: rootURL).lastPathComponent]
          + ($0.richTextRTF == nil
            ? []
            : [rtfURL($0.id, in: rootURL).lastPathComponent])
      }
    )
    cleanupOrphans(keeping: live, in: rootURL)
  }

  private func cleanupOrphans(keeping live: Set<String>, in directory: URL) {
    guard
      let contents = try? fileManager.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: nil
      )
    else { return }
    for url in contents
    where ["md", "rtf"].contains(url.pathExtension)
      && !live.contains(url.lastPathComponent)
    {
      try? fileManager.removeItem(at: url)
    }
  }

  private var trashURL: URL {
    rootURL.appendingPathComponent("Trash", isDirectory: true)
  }

  private func archiveInTrash(_ note: Note) throws {
    try fileManager.createDirectory(
      at: trashURL,
      withIntermediateDirectories: true
    )
    let entryURL = trashEntryURL(for: note.id)
    if fileManager.fileExists(atPath: entryURL.path) {
      guard validTrashMetadata(at: entryURL) != nil else {
        throw LocalStore.StoreError.invalidTrashEntry(note.id)
      }
      return
    }

    let stagingURL = trashURL.appendingPathComponent(
      "\(note.id.uuidString.lowercased()).staging",
      isDirectory: true
    )
    try? fileManager.removeItem(at: stagingURL)
    do {
      try fileManager.createDirectory(
        at: stagingURL,
        withIntermediateDirectories: true
      )
      let metadata = LocalStoreTrashMetadata(
        id: note.id,
        title: note.title,
        titleFontFamily: note.titleFontFamily,
        tabColorHex: note.tabColorHex,
        createdAt: note.createdAt,
        modifiedAt: note.modifiedAt,
        isPinned: note.isPinned,
        deletedAt: now(),
        agentAccess: note.agentAccess,
        revision: note.revision,
        folderID: note.folderID
      )
      try encoder().encode(metadata).write(
        to: stagingURL.appendingPathComponent("metadata.json"),
        options: .atomic
      )
      try note.body.write(
        to: stagingURL.appendingPathComponent("body.md"),
        atomically: true,
        encoding: .utf8
      )
      if let richTextRTF = note.richTextRTF {
        try richTextRTF.write(
          to: stagingURL.appendingPathComponent("rich-text.rtf"),
          options: .atomic
        )
      }
      try fileManager.moveItem(at: stagingURL, to: entryURL)
    } catch {
      try? fileManager.removeItem(at: stagingURL)
      throw error
    }
  }

  private func validTrashMetadata(
    at entryURL: URL
  ) -> LocalStoreTrashMetadata? {
    guard
      let directoryID = UUID(uuidString: entryURL.lastPathComponent),
      let data = try? Data(
        contentsOf: entryURL.appendingPathComponent("metadata.json")
      ),
      let metadata = try? decoder().decode(
        LocalStoreTrashMetadata.self,
        from: data
      ),
      metadata.id == directoryID,
      (try? Data(contentsOf: entryURL.appendingPathComponent("body.md"))) != nil
    else {
      return nil
    }
    return metadata
  }

  private func trashEntryURL(for id: UUID) -> URL {
    trashURL.appendingPathComponent(
      id.uuidString.lowercased(),
      isDirectory: true
    )
  }

  private func purgeExpiredTrashLocked() throws {
    guard fileManager.fileExists(atPath: trashURL.path) else { return }
    let cutoff = now().addingTimeInterval(-Self.trashLifetime)
    for entryURL in try fileManager.contentsOfDirectory(
      at: trashURL,
      includingPropertiesForKeys: nil
    ) {
      guard
        let metadata = validTrashMetadata(at: entryURL),
        metadata.deletedAt <= cutoff
      else {
        continue
      }
      try fileManager.removeItem(at: entryURL)
    }
  }

  private func noteURL(_ id: UUID, in directory: URL) -> URL {
    directory.appendingPathComponent("\(id.uuidString.lowercased()).md")
  }

  private func rtfURL(_ id: UUID, in directory: URL) -> URL {
    directory.appendingPathComponent("\(id.uuidString.lowercased()).rtf")
  }

  private func sha256(_ data: Data) -> String {
    let digest = SHA256.hash(data: data)
    return String(unsafeUninitializedCapacity: SHA256.Digest.byteCount * 2) { output in
      var offset = 0
      for byte in digest {
        output[offset] = Self.hexDigits[Int(byte >> 4)]
        output[offset + 1] = Self.hexDigits[Int(byte & 0x0f)]
        offset += 2
      }
      return offset
    }
  }

  private static func supportsIntegrity(_ version: Int?) -> Bool {
    version == integrityVersion || version == filingIntegrityVersion
  }

  private func encoder() -> JSONEncoder {
    let value = JSONEncoder()
    value.outputFormatting = [.prettyPrinted, .sortedKeys]
    value.dateEncodingStrategy = .iso8601
    return value
  }

  private func decoder() -> JSONDecoder {
    let value = JSONDecoder()
    value.dateDecodingStrategy = .iso8601
    return value
  }
}
