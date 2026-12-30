import Foundation
import FleckCore

enum AgentProfileName {
  static let maxLength = 60

  enum ValidationError: LocalizedError, Equatable {
    case tooLong
    case containsControlCharacters

    var errorDescription: String? {
      switch self {
      case .tooLong:
        "Use \(AgentProfileName.maxLength) characters or fewer."
      case .containsControlCharacters:
        "Remove control characters from the name."
      }
    }
  }

  /// Returns nil for an empty value, which restores the provider's default title.
  static func normalized(_ raw: String) throws -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    guard
      !trimmed.unicodeScalars.contains(where: {
        CharacterSet.controlCharacters.contains($0)
      })
    else {
      throw ValidationError.containsControlCharacters
    }
    guard trimmed.count <= maxLength else {
      throw ValidationError.tooLong
    }
    return trimmed
  }
}

struct AgentIntegrationProfile: Codable, Identifiable, Equatable, Sendable {
  enum LocalKeyState: String, Codable, Equatable, Sendable {
    case provisioned
    case migrated
  }

  let id: UUID
  let displayName: String
  var customName: String? = nil
  let createdAt: Date
  let lastConnectedAt: Date?
  let revokedAt: Date?
  var localKeyState: LocalKeyState? = nil

  var isRevoked: Bool {
    revokedAt != nil
  }

  func recordingContact(at date: Date) -> Self {
    .init(
      id: id,
      displayName: displayName,
      customName: customName,
      createdAt: createdAt,
      lastConnectedAt: date,
      revokedAt: revokedAt,
      localKeyState: localKeyState
    )
  }
}

struct AgentProfileProvisioning: Equatable, Sendable {
  let profile: AgentIntegrationProfile
  let credential: Data
}

actor AgentProfileStore {
  typealias ProvisionCredential = @Sendable (UUID, Data) async throws -> Void

  private let profilesURL: URL
  private let secretStore: any AgentSecretStoring
  private let files: PrivateCredentialStore
  private let randomBytes: any AgentRandomBytesProviding
  private let now: @Sendable () -> Date
  private var migrating: [UUID: Task<Void, Never>] = [:]

  nonisolated var taskHandleCodec: AgentTaskHandleCodec {
    AgentTaskHandleCodec(
      signingKeyProvider: AgentFileSigningKeyProvider(secretStore: AgentFileSecretStore(files: files))
    )
  }

  init(
    profilesURL: URL? = nil,
    secretStore: (any AgentSecretStoring)? = nil,
    randomBytes: any AgentRandomBytesProviding = AgentSystemRandomBytesProvider(),
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    let profilesURL = profilesURL ?? Self.defaultProfilesURL()
    self.profilesURL = profilesURL
    let directory = profilesURL.deletingLastPathComponent()
    let files = PrivateCredentialStore(
      applicationSupportURL: directory.lastPathComponent == "AgentIntegrations"
        ? directory.deletingLastPathComponent() : directory
    )
    self.files = files
    self.secretStore = secretStore ?? AgentFileSecretStore(files: files)
    self.randomBytes = randomBytes
    self.now = now
  }

  func create(name: String) async throws -> AgentProfileProvisioning {
    let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (1...80).contains(displayName.count) else {
      throw AgentWorkspaceError(
        code: .invalidPayload,
        recoveryAction: "Use a name between 1 and 80 characters."
      )
    }

    let credential: Data
    do {
      credential = try randomBytes.randomBytes(
        count: AgentCredentialSecurity.secretByteCount
      )
    } catch let error as AgentWorkspaceError {
      throw error
    } catch {
      throw AgentCredentialSecurity.internalFailure
    }
    guard credential.count == AgentCredentialSecurity.secretByteCount else {
      throw AgentCredentialSecurity.internalFailure
    }

    var profiles = try loadProfiles()
    let profile = AgentIntegrationProfile(
      id: UUID(),
      displayName: displayName,
      createdAt: now(),
      lastConnectedAt: nil,
      revokedAt: nil,
      localKeyState: .provisioned
    )
    let account = profile.id.uuidString
    do {
      try secretStore.write(
        AgentCredentialSecurity.sha256(credential),
        service: AgentCredentialSecurity.profileVerifierService,
        account: account
      )
      profiles.append(profile)
      try saveProfiles(profiles)
    } catch {
      try? secretStore.delete(
        service: AgentCredentialSecurity.profileVerifierService,
        account: account
      )
      if let agentError = error as? AgentWorkspaceError {
        throw agentError
      }
      throw AgentCredentialSecurity.internalFailure
    }
    return AgentProfileProvisioning(profile: profile, credential: credential)
  }

  func migrateLegacyProfiles(provision: @escaping ProvisionCredential) async {
    try? files.discardInterruptedWrites()
    guard let profiles = try? loadProfiles() else { return }
    for profile in profiles where !profile.isRevoked && profile.localKeyState == nil {
      if Task.isCancelled { break }
      await migrateLegacyProfile(profile.id, provision: provision)
    }
  }

  func migrateLegacyProfile(_ id: UUID, provision: @escaping ProvisionCredential) async {
    if let existing = migrating[id] {
      await existing.value
      return
    }
    let migration = Task {
      _ = try? await migrate(id, provision: provision)
    }
    migrating[id] = migration
    await migration.value
    migrating[id] = nil
  }

  private func migrate(_ id: UUID, provision: ProvisionCredential) async throws {
    guard try loadProfiles().contains(where: {
      $0.id == id && !$0.isRevoked && $0.localKeyState == nil
    }) else { return }
    let names = ProfileCredentialFiles(id)
    if try files.read(names.verifier) != nil {
      try markMigrated(id)
      return
    }
    let bearer = try randomBytes.randomBytes(count: AgentCredentialSecurity.secretByteCount)
    guard bearer.count == AgentCredentialSecurity.secretByteCount else {
      throw AgentCredentialSecurity.internalFailure
    }
    let digest = AgentCredentialSecurity.sha256(bearer)
    let staged = try files.withLock { transaction in
      if try transaction.read(names.bearer) == Data() { return false }
      try transaction.write(digest, name: names.pendingVerifier)
      return true
    }
    guard staged else {
      try markMigrated(id)
      return
    }
    try await provision(id, bearer)
    guard try loadProfiles().contains(where: { $0.id == id && !$0.isRevoked }) else { return }
    let committed = try files.withLock { transaction in
      guard
        try transaction.read(names.pendingVerifier) == digest,
        let installed = try transaction.read(names.bearer),
        installed.count == bearer.count,
        AgentCredentialSecurity.constantTimeEqual(installed, bearer)
      else { return false }
      try transaction.write(digest, name: names.verifier)
      return true
    }
    guard committed else { return }
    try markMigrated(id)
    try files.delete(names.pendingVerifier)
  }

  private func markMigrated(_ id: UUID) throws {
    var profiles = try loadProfiles()
    guard let index = profiles.firstIndex(where: { $0.id == id && !$0.isRevoked }) else { return }
    profiles[index].localKeyState = .migrated
    try saveProfiles(profiles)
  }

  func authorize(
    profileID: UUID,
    credential: Data
  ) async throws -> AgentIntegrationProfile {
    var profiles: [AgentIntegrationProfile]
    do {
      profiles = try loadProfiles()
    } catch {
      throw AgentCredentialSecurity.internalFailure
    }
    guard
      let index = profiles.firstIndex(where: { $0.id == profileID }),
      profiles[index].revokedAt == nil
    else {
      throw AgentCredentialSecurity.permissionRevokedError
    }
    let storedVerifier: Data
    do {
      guard
        let value = try secretStore.read(
          service: AgentCredentialSecurity.profileVerifierService,
          account: profileID.uuidString
        ), value.count == AgentCredentialSecurity.secretByteCount
      else {
        throw AgentCredentialSecurity.permissionRevokedError
      }
      storedVerifier = value
    } catch let error as AgentWorkspaceError {
      throw error
    } catch {
      throw AgentCredentialSecurity.internalFailure
    }
    guard
      AgentCredentialSecurity.constantTimeEqual(
        storedVerifier,
        AgentCredentialSecurity.sha256(credential)
      )
    else {
      guard profiles[index].localKeyState == .migrated else {
        throw AgentCredentialSecurity.permissionRevokedError
      }
      throw AgentWorkspaceError(
        code: .permissionRevoked,
        recoveryAction: "Restart your agent app to reload its Fleck connection."
      )
    }

    let profile = profiles[index]
    let connected = profile.recordingContact(at: now())
    profiles[index] = connected
    do {
      try saveProfiles(profiles)
    } catch {
      throw AgentCredentialSecurity.internalFailure
    }
    return connected
  }

  func revoke(profileID: UUID) async throws {
    var profiles = try loadProfiles()
    guard let index = profiles.firstIndex(where: { $0.id == profileID }) else {
      throw AgentCredentialSecurity.permissionRevokedError
    }
    let profile = profiles[index]
    if profile.revokedAt == nil {
      profiles[index] = AgentIntegrationProfile(
        id: profile.id,
        displayName: profile.displayName,
        customName: profile.customName,
        createdAt: profile.createdAt,
        lastConnectedAt: profile.lastConnectedAt,
        revokedAt: now(),
        localKeyState: profile.localKeyState
      )
      try saveProfiles(profiles)
    }
    try secretStore.delete(
      service: AgentCredentialSecurity.profileVerifierService,
      account: profileID.uuidString
    )
    let names = ProfileCredentialFiles(profileID)
    try files.withLock { transaction in
      try transaction.write(Data(), name: names.bearer)
      try transaction.delete(names.pendingVerifier)
    }
  }

  func rename(profileID: UUID, name: String?) async throws -> AgentIntegrationProfile {
    let customName = try AgentProfileName.normalized(name ?? "")
    var profiles = try loadProfiles()
    guard
      let index = profiles.firstIndex(where: { $0.id == profileID }),
      !profiles[index].isRevoked
    else {
      throw AgentCredentialSecurity.permissionRevokedError
    }
    let profile = profiles[index]
    let renamed = AgentIntegrationProfile(
      id: profile.id,
      displayName: profile.displayName,
      customName: customName,
      createdAt: profile.createdAt,
      lastConnectedAt: profile.lastConnectedAt,
      revokedAt: profile.revokedAt,
      localKeyState: profile.localKeyState
    )
    profiles[index] = renamed
    do {
      try saveProfiles(profiles)
    } catch {
      throw AgentCredentialSecurity.internalFailure
    }
    return renamed
  }

  func activeProfiles() async throws -> [AgentIntegrationProfile] {
    try loadProfiles()
      .filter { !$0.isRevoked }
      .sorted {
        if $0.createdAt != $1.createdAt {
          return $0.createdAt < $1.createdAt
        }
        return $0.id.uuidString < $1.id.uuidString
      }
  }

  private func loadProfiles() throws -> [AgentIntegrationProfile] {
    guard FileManager.default.fileExists(atPath: profilesURL.path) else {
      return []
    }
    do {
      let data = try Data(contentsOf: profilesURL)
      let rows = try Self.profileRows(in: data)
      let localRows = rows.filter { !Self.isHeldProfile($0) }
      return try JSONDecoder().decode(
        [AgentIntegrationProfile].self,
        from: localRows.count == rows.count ? data : JSONSerialization.data(withJSONObject: localRows)
      )
    } catch {
      throw AgentCredentialSecurity.internalFailure
    }
  }

  private func saveProfiles(_ profiles: [AgentIntegrationProfile]) throws {
    do {
      try FileManager.default.createDirectory(
        at: profilesURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      var data = try encoder.encode(profiles)
      if FileManager.default.fileExists(atPath: profilesURL.path) {
        let heldRows = try Self.profileRows(in: Data(contentsOf: profilesURL))
          .filter(Self.isHeldProfile)
        if !heldRows.isEmpty {
          data = try JSONSerialization.data(
            withJSONObject: Self.profileRows(in: data) + heldRows,
            options: [.prettyPrinted, .sortedKeys]
          )
        }
      }
      try data.write(to: profilesURL, options: .atomic)
    } catch {
      throw AgentCredentialSecurity.internalFailure
    }
  }

  private static func profileRows(in data: Data) throws -> [[String: Any]] {
    guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
      throw AgentCredentialSecurity.internalFailure
    }
    return rows
  }

  private static func isHeldProfile(_ row: [String: Any]) -> Bool {
    row["isRemoteConnection"] as? Bool == true
      || row["remoteRelayURL"].map { !($0 is NSNull) } == true
      || row["managedAgent"].map { !($0 is NSNull) } == true
  }

  private static func defaultProfilesURL() -> URL {
    FileManager.default.urls(
      for: .applicationSupportDirectory,
      in: .userDomainMask
    )[0]
    .appendingPathComponent(
      FleckProductPaths.canonicalDirectoryName,
      isDirectory: true
    )
    .appendingPathComponent("AgentIntegrations", isDirectory: true)
    .appendingPathComponent("profiles.json")
  }
}
