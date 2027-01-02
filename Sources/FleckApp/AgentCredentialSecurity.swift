import CryptoKit
import FleckCore
import Foundation
import Security

protocol AgentSecretStoring: Sendable {
  func read(service: String, account: String) throws -> Data?
  func write(_ data: Data, service: String, account: String) throws
  func delete(service: String, account: String) throws
}

protocol AgentRandomBytesProviding: Sendable {
  func randomBytes(count: Int) throws -> Data
}

enum AgentCredentialSecurity {
  static let profileVerifierService =
    "com.harryjin.fleck.agent-profile-verifier"
  static let legacyProfileVerifierService =
    "com.harryjin.motes.agent-profile-verifier"
  static let taskHandleSigningService =
    "com.harryjin.fleck.agent-task-handles"
  static let legacyTaskHandleSigningService =
    "com.harryjin.motes.agent-task-handles"
  static let taskHandleSigningAccount = "default"
  static let secretByteCount = 32

  static func sha256(_ value: Data) -> Data {
    Data(SHA256.hash(data: value))
  }

  static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
    let maximumCount = max(lhs.count, rhs.count)
    var difference = UInt64(lhs.count ^ rhs.count)

    for index in 0..<maximumCount {
      let left = index < lhs.count ? lhs[index] : 0
      let right = index < rhs.count ? rhs[index] : 0
      difference |= UInt64(left ^ right)
    }
    return difference == 0
  }

  static var permissionRevokedError: AgentWorkspaceError {
    AgentWorkspaceError(
      code: .permissionRevoked,
      recoveryAction: "Reconnect this integration in Fleck Settings."
    )
  }

  static var internalFailure: AgentWorkspaceError {
    AgentWorkspaceError(code: .internalSaveFailure)
  }
}

struct AgentSystemRandomBytesProvider: AgentRandomBytesProviding {
  func randomBytes(count: Int) throws -> Data {
    guard count > 0 else {
      throw AgentCredentialSecurity.internalFailure
    }
    var bytes = Data(count: count)
    let status = bytes.withUnsafeMutableBytes {
      SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!)
    }
    guard status == errSecSuccess else {
      throw AgentCredentialSecurity.internalFailure
    }
    return bytes
  }
}

struct AgentFileSecretStore: AgentSecretStoring, Sendable {
  let files: PrivateCredentialStore

  init(files: PrivateCredentialStore = PrivateCredentialStore()) {
    self.files = files
  }

  func read(service: String, account: String) throws -> Data? {
    try files.read(Self.name(service: service, account: account))
  }

  func write(_ data: Data, service: String, account: String) throws {
    try files.write(data, name: Self.name(service: service, account: account))
  }

  func delete(service: String, account: String) throws {
    try files.delete(Self.name(service: service, account: account))
  }

  private static func name(service: String, account: String) throws -> String {
    switch service {
    case AgentCredentialSecurity.profileVerifierService:
      guard let id = UUID(uuidString: account) else { throw PrivateCredentialStore.Failure.invalidRecord }
      return ProfileCredentialFiles(id).verifier
    case AgentCredentialSecurity.taskHandleSigningService where
      account == AgentCredentialSecurity.taskHandleSigningAccount:
      return "task-handles.key"
    case AgentEventSigningKeyStore.service:
      guard let id = UUID(uuidString: account), account == id.uuidString.lowercased() else {
        throw PrivateCredentialStore.Failure.invalidRecord
      }
      return "event-signing-\(account)"
    default:
      throw PrivateCredentialStore.Failure.invalidRecord
    }
  }
}
