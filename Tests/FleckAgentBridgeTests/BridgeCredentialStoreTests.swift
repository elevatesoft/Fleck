import CryptoKit
import FleckCore
import Foundation
import Testing

@testable import FleckAgentBridge

@Test func bridgeCredentialUsesOwnedPrivateFileAndACommittedVerifier() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: root) }
  let files = PrivateCredentialStore(applicationSupportURL: root)
  let profileID = UUID()
  let names = ProfileCredentialFiles(profileID)
  let credential = Data(repeating: 0x35, count: 32)
  let digest = Data(SHA256.hash(data: credential))
  let encoded = credential.base64EncodedString()
  let store = BridgeCredentialStore(files: files)
  #expect(throws: BridgeCredentialStoreError.credentialNotFound) {
    try store.load(profileID: profileID)
  }
  #expect(throws: BridgeCredentialStoreError.invalidCredential) {
    try store.store(profileID: profileID, canonicalBase64: encoded)
  }
  try files.write(digest, name: names.pendingVerifier)
  try store.store(profileID: profileID, canonicalBase64: encoded)
  #expect(throws: BridgeCredentialStoreError.credentialNotFound) {
    try store.load(profileID: profileID)
  }
  try files.write(digest, name: names.verifier)
  let file = root.appendingPathComponent("PrivateCredentials/v1/\(names.bearer)")
  let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
  #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
  #expect(try store.load(profileID: profileID) == encoded)
  #expect(try files.read(names.bearer) == credential)
  try store.delete(profileID: profileID)
  #expect(throws: BridgeCredentialStoreError.credentialNotFound) {
    try store.load(profileID: profileID)
  }
  #expect(throws: BridgeCredentialStoreError.invalidCredential) {
    try store.store(profileID: profileID, canonicalBase64: encoded)
  }
}
