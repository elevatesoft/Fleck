import FleckAgentProtocol
import FleckCore
import Foundation
import MCP
import Testing

@testable import FleckAgentBridge

@Suite("FleckMCP response timeout hint")
struct FleckMCPResponseTimeoutTests {
  private let hint =
    "Fleck didn’t respond. Switch to Fleck and check that it’s working, then try again."

  @Test func timedOutCredentialRecoveryPreservesToolListHint() async {
    let client = AgentWorkspaceClient(
      profileID: UUID(),
      loadCredential: { _ in throw BridgeCredentialStoreError.credentialNotFound },
      send: { request in
        #expect(request.credentialBase64.isEmpty)
        #expect(request.command == .getCapabilities)
        throw AgentIPCClientError.responseTimedOut
      },
      recoverMissingCredential: true
    )
    await #expect(throws: FleckMCPToolRegistry.toolListTimeoutError) {
      try await FleckMCPServer.toolListHandler(client: client)()
    }
  }

  @Test func timedOutNoteReadReturnsHintOnceWithoutExposingTheCredential() throws {
    let sender = TimeoutOnceSender(response: .sharedNotes(notes: []))
    let client = fakeClient(sender)

    let result = FleckMCPToolRegistry.call(readNoteCall, client: client)

    #expect(result.isError == true)
    #expect(result.content.count == 2)
    #expect(
      result.structuredContent
        == .object([
          "code": .string("fleck_unavailable"),
          "recoveryAction": .string(hint),
        ])
    )
    let encoded = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
    #expect(!encoded.contains(fakeCredential))
    #expect(sender.sentCount == 1)

    let retried = FleckMCPToolRegistry.call(readNoteCall, client: client)

    #expect(retried.isError == false)
    #expect(sender.sentCount == 2)
  }

  @Test(arguments: [
    "list_shared_notes", "list_tasks", "list_agent_activity",
  ])
  func otherTimedOutCommandsKeepExistingHandling(name: String) {
    let sender = TimeoutOnceSender(response: .sharedNotes(notes: []))
    let arguments: [String: Value] =
      name == "list_tasks" ? ["note_id": .string(UUID().uuidString)] : [:]

    let result = FleckMCPToolRegistry.call(
      CallTool.Parameters(name: name, arguments: arguments),
      client: fakeClient(sender)
    )

    #expect(
      result.structuredContent
        == .object([
          "code": .string("fleck_unavailable"),
          "recoveryAction": .string("Open Fleck and try again."),
        ])
    )
    #expect(sender.sentCount == 1)
  }

  @Test(arguments: ["append_text", "undo_agent_change"])
  func timedOutMutationsDoNotSuggestRetrying(name: String) {
    let sender = TimeoutOnceSender(response: .sharedNotes(notes: []))
    var arguments: [String: Value] = [
      "expected_revision": .int(1),
      "operation_id": .string(UUID().uuidString),
    ]
    if name == "append_text" {
      arguments["note_id"] = .string(UUID().uuidString)
      arguments["text"] = .string("synthetic")
    } else {
      arguments["change_id"] = .string(UUID().uuidString)
    }

    let result = FleckMCPToolRegistry.call(
      CallTool.Parameters(name: name, arguments: arguments),
      client: fakeClient(sender)
    )

    #expect(result.isError == true)
    #expect(
      result.structuredContent
        == .object([
          "code": .string("fleck_unavailable"),
          "recoveryAction": .string(
            "Fleck didn’t confirm the change. Check whether it took effect in Fleck."
          ),
        ])
    )
    #expect(sender.sentCount == 1)
  }

  @Test func otherNoteReadFailuresKeepExistingHandling() {
    let client = AgentWorkspaceClient(
      profileID: UUID(),
      loadCredential: { _ in "synthetic" },
      send: { _ in throw AgentIPCClientError.connectionClosed }
    )

    let result = FleckMCPToolRegistry.call(readNoteCall, client: client)

    #expect(
      result.structuredContent
        == .object([
          "code": .string("fleck_unavailable"),
          "recoveryAction": .string("Open Fleck and try again."),
        ])
    )
  }

  @Test func legacyToolListReportsTimeoutAndSucceedsWhenAskedAgain() async throws {
    let sender = TimeoutOnceSender(response: capabilities)
    let server = await FleckMCPServer.makeServer(
      listTools: FleckMCPServer.toolListHandler(client: fakeClient(sender)),
      callTool: { _ in CallTool.Result(content: [], isError: false) }
    )
    let transports = await InMemoryTransport.createConnectedPair()
    let client = Client(name: "test", version: "1")
    try await server.start(transport: transports.server)
    _ = try await client.connect(transport: transports.client)

    await #expect(throws: MCPError.internalError(hint)) {
      _ = try await client.listTools()
    }
    let retried = try await client.listTools()
    await client.disconnect()
    await server.stop()

    #expect(retried.tools.map(\.name) == ["list_shared_notes"])
    #expect(sender.sentCount == 2)
  }

  @Test func modernToolListReportsTimeoutAndSucceedsWhenAskedAgain() async throws {
    let sender = TimeoutOnceSender(response: capabilities)
    let dispatcher = FleckMCPModernDispatcher(
      listTools: FleckMCPServer.toolListHandler(client: fakeClient(sender)),
      callTool: { _ in CallTool.Result(content: [], isError: false) }
    )

    let failed = try #require(await dispatcher.response(for: try listRequest()))
    let envelope = try #require(
      JSONSerialization.jsonObject(with: failed) as? [String: Any]
    )
    let error = try #require(envelope["error"] as? [String: Any])

    #expect(envelope["result"] == nil)
    #expect(error["code"] as? Int == -32603)
    #expect(error["message"] as? String == "Internal error: " + hint)
    #expect((error["data"] as? [String: String]) == ["detail": hint])
    #expect(!String(decoding: failed, as: UTF8.self).contains(fakeCredential))

    let retried = try #require(await dispatcher.response(for: try listRequest()))
    let retriedEnvelope = try #require(
      JSONSerialization.jsonObject(with: retried) as? [String: Any]
    )
    let result = try #require(retriedEnvelope["result"] as? [String: Any])
    let listed = try #require(result["tools"] as? [[String: Any]])

    #expect(listed.compactMap { $0["name"] as? String } == ["list_shared_notes"])
    #expect(sender.sentCount == 2)
  }

  @Test func modernToolListKeepsOtherFailuresGeneric() async throws {
    let client = AgentWorkspaceClient(
      profileID: UUID(),
      loadCredential: { _ in "synthetic" },
      send: { _ in throw AgentIPCClientError.connectionClosed }
    )
    let dispatcher = FleckMCPModernDispatcher(
      listTools: FleckMCPServer.toolListHandler(client: client),
      callTool: { _ in CallTool.Result(content: [], isError: false) }
    )

    let failed = try #require(await dispatcher.response(for: try listRequest()))
    let envelope = try #require(
      JSONSerialization.jsonObject(with: failed) as? [String: Any]
    )
    let error = try #require(envelope["error"] as? [String: Any])

    #expect(error["code"] as? Int == -32603)
    #expect(error["message"] as? String == "Internal error")
    #expect(error["data"] == nil)
  }

  private let fakeCredential = "synthetic-credential-marker"

  private var capabilities: AgentWorkspaceResponse {
    .capabilities(
      summary: AgentCapabilitySummary(
        grantRevision: 1,
        availableCapabilities: [.listNotes]
      )
    )
  }

  private var readNoteCall: CallTool.Parameters {
    CallTool.Parameters(
      name: "read_note",
      arguments: ["note_id": .string(UUID().uuidString)]
    )
  }

  private func fakeClient(_ sender: TimeoutOnceSender) -> AgentWorkspaceClient {
    let credential = fakeCredential
    return AgentWorkspaceClient(
      profileID: UUID(),
      loadCredential: { _ in credential },
      send: { _ in try sender.send() }
    )
  }

  private func listRequest() throws -> Data {
    try JSONSerialization.data(
      withJSONObject: [
        "jsonrpc": "2.0",
        "id": 1,
        "method": "tools/list",
        "params": [
          "_meta": [
            "io.modelcontextprotocol/protocolVersion": "2026-07-28",
            "io.modelcontextprotocol/clientCapabilities": [:] as [String: Any],
          ] as [String: Any]
        ],
      ] as [String: Any]
    )
  }
}

private final class TimeoutOnceSender: @unchecked Sendable {
  private let lock = NSLock()
  private let response: AgentWorkspaceResponse
  private var count = 0

  init(response: AgentWorkspaceResponse) {
    self.response = response
  }

  var sentCount: Int {
    lock.withLock { count }
  }

  func send() throws -> AgentWorkspaceResponse {
    let attempt = lock.withLock {
      count += 1
      return count
    }
    guard attempt > 1 else { throw AgentIPCClientError.responseTimedOut }
    return response
  }
}
