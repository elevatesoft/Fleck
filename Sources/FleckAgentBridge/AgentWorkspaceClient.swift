#if os(macOS)
  import Foundation
  import FleckAgentProtocol
  import FleckCore

  struct AgentWorkspaceClient: Sendable {
    typealias CredentialLoader = @Sendable (UUID) throws -> String
    typealias Sender = @Sendable (AgentWireRequest) throws -> AgentWorkspaceResponse

    let profileID: UUID
    let loadCredential: CredentialLoader
    let send: Sender
    let recoverMissingCredential: Bool

    init(
      profileID: UUID,
      loadCredential: @escaping CredentialLoader = { profileID in
        try BridgeCredentialStore().load(profileID: profileID)
      },
      send: @escaping Sender = { request in
        try AgentIPCClient().send(request)
      },
      recoverMissingCredential: Bool = false
    ) {
      self.profileID = profileID
      self.loadCredential = loadCredential
      self.send = send
      self.recoverMissingCredential = recoverMissingCredential
    }

    func capabilities() throws -> AgentCapabilitySummary {
      let response = try send(request(for: .getCapabilities))
      guard case .capabilities(let summary) = response else {
        throw AgentIPCClientError.invalidFrame
      }
      return summary
    }

    func execute(_ command: AgentWorkspaceCommand) throws -> AgentWorkspaceResponse {
      try send(request(for: command))
    }

    private func request(for command: AgentWorkspaceCommand) throws -> AgentWireRequest {
      let credential: String
      do {
        credential = try loadCredential(profileID)
      } catch BridgeCredentialStoreError.credentialNotFound where recoverMissingCredential {
        var recoveryFailure: (any Error)?
        do {
          _ = try send(AgentWireRequest(
            requestID: UUID(),
            profileID: profileID,
            credentialBase64: "",
            command: .getCapabilities
          ))
        } catch let error as AgentWorkspaceError where error.code == .permissionRevoked {
        } catch {
          recoveryFailure = error
        }
        try Task.checkCancellation()
        do {
          credential = try loadCredential(profileID)
        } catch BridgeCredentialStoreError.credentialNotFound {
          if (recoveryFailure as? AgentIPCClientError) == .responseTimedOut {
            throw AgentWorkspaceError(
              code: .fleckUnavailable,
              recoveryAction: FleckMCPToolRegistry.responseTimeoutHint
            )
          }
          throw recoveryFailure ?? BridgeCredentialStoreError.credentialNotFound
        }
      }
      return AgentWireRequest(
        requestID: UUID(),
        profileID: profileID,
        credentialBase64: credential,
        command: command
      )
    }
  }
#endif
