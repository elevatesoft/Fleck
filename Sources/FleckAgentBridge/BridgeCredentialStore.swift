#if os(macOS)
  import CryptoKit
  import FleckCore
  import Foundation

  enum BridgeCredentialStoreError: Error, Equatable {
    case invalidCredential
    case credentialNotFound
    case disconnected
  }

  struct BridgeCredentialStore: Sendable {
    let files: PrivateCredentialStore

    init(files: PrivateCredentialStore = PrivateCredentialStore()) {
      self.files = files
    }

    func store(profileID: UUID, canonicalBase64: String) throws {
      guard let credential = Data(base64Encoded: canonicalBase64),
        credential.count == 32, credential.base64EncodedString() == canonicalBase64
      else {
        throw BridgeCredentialStoreError.invalidCredential
      }
      let names = ProfileCredentialFiles(profileID)
      let digest = Data(SHA256.hash(data: credential))
      try files.withLock { transaction in
        guard try transaction.read(names.bearer) != Data(),
          let expected = try transaction.read(names.verifier) ?? transaction.read(names.pendingVerifier),
          Self.matches(digest, expected)
        else {
          throw BridgeCredentialStoreError.invalidCredential
        }
        try transaction.write(credential, name: names.bearer)
      }
    }

    func load(profileID: UUID) throws -> String {
      let names = ProfileCredentialFiles(profileID)
      let bearer = try files.read(names.bearer)
      guard bearer != Data() else { throw BridgeCredentialStoreError.disconnected }
      guard let bearer, let expected = try files.read(names.verifier) else {
        throw BridgeCredentialStoreError.credentialNotFound
      }
      guard bearer.count == 32, Self.matches(Data(SHA256.hash(data: bearer)), expected) else {
        throw BridgeCredentialStoreError.invalidCredential
      }
      return bearer.base64EncodedString()
    }

    func delete(profileID: UUID) throws {
      let names = ProfileCredentialFiles(profileID)
      try files.withLock { transaction in
        try transaction.write(Data(), name: names.bearer)
        try transaction.delete(names.pendingVerifier)
      }
    }

    private static func matches(_ digest: Data, _ expected: Data) -> Bool {
      guard digest.count == expected.count else { return false }
      return zip(digest, expected).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
  }
#endif
