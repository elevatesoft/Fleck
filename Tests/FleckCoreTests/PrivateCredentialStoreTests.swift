#if os(macOS)
  import Darwin
  import Foundation
  import Testing
  @testable import FleckCore

  @Test func privateCredentialWritesFailClosedWithoutReplacingAnExistingSecret() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PrivateCredentialStore(applicationSupportURL: root)
    let directory = root.appendingPathComponent("PrivateCredentials/v1")
    let file = directory.appendingPathComponent("test.key")
    let original = Data([3, 1, 4])
    #expect(try store.read("test.key") == nil)
    try store.write(original, name: "test.key")
    let attrs = try FileManager.default.attributesOfItem(atPath: directory.path)
    #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    #expect(try store.read("test.key") == original)

    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
    #expect(throws: PrivateCredentialStore.Failure.unsafeStorage) {
      try store.read("test.key")
    }
    #expect(throws: PrivateCredentialStore.Failure.unsafeStorage) {
      try store.write(Data([2]), name: "test.key")
    }
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    #expect(try store.read("test.key") == original)

    let alias = directory.appendingPathComponent("alias.key")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
    #expect(throws: PrivateCredentialStore.Failure.self) { try store.read("alias.key") }
    #expect(throws: PrivateCredentialStore.Failure.self) { try store.write(Data([2]), name: "alias.key") }
    #expect(try store.read("test.key") == original)
    let hardLink = directory.appendingPathComponent("hard.key")
    try #require(link(file.path, hardLink.path) == 0)
    #expect(throws: PrivateCredentialStore.Failure.unsafeStorage) {
      try store.read("test.key")
    }
    #expect(throws: PrivateCredentialStore.Failure.invalidRecord) {
      try store.write(Data([2]), name: "../outside")
    }
  }
#endif
