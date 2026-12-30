import Foundation
import FleckAgentProtocol
import FleckCore
import Testing

@testable import FleckAgentBridge

@Suite("Agent workspace client")
struct AgentWorkspaceClientTests {
  private let profileID = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
  private let credential = Data(repeating: 7, count: 32).base64EncodedString()

  @Test func capabilitiesLoadsCredentialAndSendsV2GetCapabilities() throws {
    let summary = AgentCapabilitySummary(
      grantRevision: 4,
      availableCapabilities: [.listNotes, .readNotes]
    )
    let client = AgentWorkspaceClient(
      profileID: profileID,
      loadCredential: { requestedProfileID in
        #expect(requestedProfileID == self.profileID)
        return self.credential
      },
      send: { request in
        #expect(request.protocolVersion == 2)
        #expect(request.profileID == self.profileID)
        #expect(request.credentialBase64 == self.credential)
        #expect(request.command == .getCapabilities)
        return .capabilities(summary: summary)
      }
    )

    #expect(try client.capabilities() == summary)
  }

  @Test func executeLoadsCredentialAndSendsV2Command() throws {
    let command = AgentWorkspaceCommand.listSharedNotes
    let response = AgentWorkspaceResponse.sharedNotes(notes: [])
    let client = AgentWorkspaceClient(
      profileID: profileID,
      loadCredential: { requestedProfileID in
        #expect(requestedProfileID == self.profileID)
        return self.credential
      },
      send: { request in
        #expect(request.protocolVersion == 2)
        #expect(request.profileID == self.profileID)
        #expect(request.credentialBase64 == self.credential)
        #expect(request.command == command)
        return response
      }
    )

    #expect(try client.execute(command) == response)
  }

  @Test func capabilitiesRejectsTheWrongResponseCaseWithContentFreeBridgeError() {
    let client = AgentWorkspaceClient(
      profileID: profileID,
      loadCredential: { _ in self.credential },
      send: { _ in .sharedNotes(notes: []) }
    )

    #expect(throws: AgentIPCClientError.invalidFrame) {
      _ = try client.capabilities()
    }
  }

  @Test func missingCredentialPromptsOneLocalRetryBeforeSendingTheOperation() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = PrivateCredentialStore(applicationSupportURL: root)
    let client = AgentWorkspaceClient(
      profileID: profileID,
      loadCredential: { _ in
        guard let stored = try files.read("synthetic.key") else {
          throw BridgeCredentialStoreError.credentialNotFound
        }
        return String(decoding: stored, as: UTF8.self)
      },
      send: { request in
        if request.credentialBase64.isEmpty {
          #expect(request.command == .getCapabilities)
          #expect(try files.read("synthetic.key") == nil)
          try files.write(Data(self.credential.utf8), name: "synthetic.key")
          throw AgentWorkspaceError(code: .permissionRevoked)
        }
        #expect(request.command == .listSharedNotes)
        #expect(request.credentialBase64 == self.credential)
        return .sharedNotes(notes: [])
      },
      recoverMissingCredential: true
    )
    #expect(try client.execute(.listSharedNotes) == .sharedNotes(notes: []))
  }

  @Test func recoveryKeepsTransportFailuresAndNeverLaunchesForDisconnectedProfiles() {
    let disconnected = AgentWorkspaceClient(
      profileID: profileID,
      loadCredential: { _ in throw BridgeCredentialStoreError.disconnected },
      send: { _ in
        Issue.record("Disconnected profiles must not start recovery")
        throw AgentIPCClientError.connectionClosed
      },
      recoverMissingCredential: true
    )
    #expect(throws: BridgeCredentialStoreError.disconnected) {
      try disconnected.execute(.listSharedNotes)
    }
    let unavailable = AgentWorkspaceClient(
      profileID: profileID,
      loadCredential: { _ in throw BridgeCredentialStoreError.credentialNotFound },
      send: { _ in throw AgentIPCClientError.responseTimedOut },
      recoverMissingCredential: true
    )
    #expect(throws: AgentWorkspaceError(
      code: .fleckUnavailable,
      recoveryAction: FleckMCPToolRegistry.responseTimeoutHint
    )) {
      try unavailable.execute(.listSharedNotes)
    }
  }
}
