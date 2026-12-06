import Foundation
import Testing

@testable import FleckApp

@Suite("AgentClientSetup")
struct AgentClientSetupTests {
  private let profileID = UUID(uuidString: "01234567-89AB-CDEF-0123-456789ABCDEF")!

  @Test func terminalSetupUsesTheSelectedProfileAndLocalClaudeScope() throws {
    let helper = URL(fileURLWithPath: "/tmp/Fleck's local connector/fleck")
    let setup = AgentClientSetup(installedHelperURL: helper, profileID: profileID)
    let values = try #require(AgentPaperSetupValues(setup: setup))
    let suffix = "fleck-01234567-89ab-cdef-0123-456789abcdef -- '/tmp/Fleck'\\''s local connector/fleck' mcp --profile \(profileID.uuidString)"

    #expect(values.terminalCommand(for: .claudeCode) == "claude mcp add --scope local \(suffix)")
    #expect(values.terminalCommand(for: .codex) == "codex mcp add \(suffix)")
  }

  @Test func newClientSetupUsesFleckNamesAndPath() {
    let setup = AgentClientSetup(
      installedHelperURL: URL(fileURLWithPath: "/absolute/path/to/fleck"),
      profileID: profileID
    )

    #expect(
      setup.codexCommand
        == "codex mcp add fleck -- /absolute/path/to/fleck mcp --profile \(profileID.uuidString)"
    )
    #expect(
      setup.claudeCodeCommand
        == "claude mcp add --scope local fleck -- /absolute/path/to/fleck mcp --profile \(profileID.uuidString)"
    )
    #expect(
      setup.kimiConfiguration
        == """
        {
          "mcpServers": {
            "fleck": {
              "command": "/absolute/path/to/fleck",
              "args": ["mcp", "--profile", "\(profileID.uuidString)"]
            }
          }
        }
        """
    )
    #expect(
      setup.genericConfiguration
        == """
        {
          "command": "/absolute/path/to/fleck",
          "args": ["mcp", "--profile", "\(profileID.uuidString)"]
        }
        """
    )
  }

  @Test func escapesShellAndJSONSpecialCharactersWithoutCredentials() {
    let helperPath = "/Users/Test User/Fleck's \"Bridge\"/fleck"
    let setup = AgentClientSetup(
      installedHelperURL: URL(fileURLWithPath: helperPath),
      profileID: profileID
    )

    #expect(
      setup.codexCommand
        == "codex mcp add fleck -- '/Users/Test User/Fleck'\\''s \"Bridge\"/fleck' mcp --profile \(profileID.uuidString)"
    )
    #expect(
      setup.claudeCodeCommand
        == "claude mcp add --scope local fleck -- '/Users/Test User/Fleck'\\''s \"Bridge\"/fleck' mcp --profile \(profileID.uuidString)"
    )
    #expect(
      setup.kimiConfiguration.contains(#""command": "/Users/Test User/Fleck's \"Bridge\"/fleck""#))
    #expect(
      setup.genericConfiguration.contains(#""command": "/Users/Test User/Fleck's \"Bridge\"/fleck""#)
    )
    for snippet in [
      setup.codexCommand,
      setup.claudeCodeCommand,
      setup.kimiConfiguration,
      setup.genericConfiguration,
      setup.openCodeConfiguration,
      setup.antigravityConfiguration,
      setup.githubCopilotConfiguration,
    ] {
      #expect(!snippet.contains("token"))
      #expect(!snippet.contains("credential"))
    }
  }

  @Test func newClientConfigurationsUseEachClientsLocalStdioFormat() throws {
    let helper = URL(fileURLWithPath: "/Applications/Fleck/fleck")
    let setup = AgentClientSetup(installedHelperURL: helper, profileID: profileID)
    let serverName = "fleck-\(profileID.uuidString.lowercased())"
    let arguments = ["mcp", "--profile", profileID.uuidString]

    let openCode = try jsonObject(setup.openCodeConfiguration)
    let openCodeMCP = try #require(openCode["mcp"] as? [String: Any])
    let openCodeServers = try #require(openCodeMCP["servers"] as? [String: Any])
    let openCodeServer = try #require(openCodeServers[serverName] as? [String: Any])
    #expect(Set(openCode.keys) == ["mcp"])
    #expect(Set(openCodeMCP.keys) == ["servers"])
    #expect(Set(openCodeServers.keys) == [serverName])
    #expect(Set(openCodeServer.keys) == ["command", "type"])
    #expect(openCodeServer["type"] as? String == "local")
    #expect(openCodeServer["command"] as? [String] == [helper.path] + arguments)
    #expect(openCodeServer["enabled"] == nil)
    #expect(openCodeServer["disabled"] == nil)

    let antigravity = try jsonObject(setup.antigravityConfiguration)
    let antigravityServers = try #require(antigravity["mcpServers"] as? [String: Any])
    let antigravityServer = try #require(antigravityServers[serverName] as? [String: Any])
    #expect(Set(antigravity.keys) == ["mcpServers"])
    #expect(Set(antigravityServers.keys) == [serverName])
    #expect(Set(antigravityServer.keys) == ["args", "command"])
    #expect(antigravityServer["command"] as? String == helper.path)
    #expect(antigravityServer["args"] as? [String] == arguments)

    let copilot = try jsonObject(setup.githubCopilotConfiguration)
    let copilotServers = try #require(copilot["mcpServers"] as? [String: Any])
    let copilotServer = try #require(copilotServers[serverName] as? [String: Any])
    #expect(Set(copilot.keys) == ["mcpServers"])
    #expect(Set(copilotServers.keys) == [serverName])
    #expect(Set(copilotServer.keys) == ["args", "command", "tools", "type"])
    #expect(copilotServer["type"] as? String == "local")
    #expect(copilotServer["command"] as? String == helper.path)
    #expect(copilotServer["args"] as? [String] == arguments)
    #expect(copilotServer["tools"] as? [String] == ["*"])
  }

  @Test func newClientExamplesAreConfigSnippetJSON() throws {
    let expectedKeys: [AgentIntegrationKind: Set<String>] = [
      .openCode: ["mcp"],
      .antigravity: ["mcpServers"],
      .githubCopilot: ["mcpServers"],
    ]

    for (integration, keys) in expectedKeys {
      let example = try jsonObject(AgentPaperSetupValues.exampleConfiguration(for: integration))
      #expect(Set(example.keys) == keys)
    }

    let openCode = try jsonObject(AgentPaperSetupValues.exampleConfiguration(for: .openCode))
    let openCodeMCP = try #require(openCode["mcp"] as? [String: Any])
    let openCodeServers = try #require(openCodeMCP["servers"] as? [String: Any])
    let openCodeServer = try #require(openCodeServers["fleck-example"] as? [String: Any])
    #expect(openCodeServer["type"] as? String == "local")
    #expect(openCodeServer["command"] as? [String] == ["/path/to/fleck", "mcp", "--profile", "<profile-id>"])

    let copilot = try jsonObject(AgentPaperSetupValues.exampleConfiguration(for: .githubCopilot))
    let copilotServers = try #require(copilot["mcpServers"] as? [String: Any])
    let copilotServer = try #require(copilotServers["fleck-example"] as? [String: Any])
    #expect(Set(copilotServer.keys) == ["args", "command", "tools", "type"])
    #expect(copilotServer["tools"] as? [String] == ["*"])
    #expect(
      AgentPaperSetupValues.exampleConfiguration(for: .genericCLI)
        == AgentPaperSetupValues.exampleConfiguration
    )
  }

  private func jsonObject(_ text: String) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
  }

  @Test func cursorInstallLinkUsesDocumentedLocalStdioContract() throws {
    let helper = URL(fileURLWithPath: "/Applications/Fleck Local/fleck")
    let setup = AgentClientSetup(installedHelperURL: helper, profileID: profileID)
    let installURL = try #require(setup.cursorInstallURL)
    let components = try #require(
      URLComponents(url: installURL, resolvingAgainstBaseURL: false)
    )

    #expect(components.scheme == "cursor")
    #expect(components.host == "anysphere.cursor-deeplink")
    #expect(components.path == "/mcp/install")

    let queryItems = try #require(components.queryItems)
    let query = Dictionary(
      uniqueKeysWithValues: queryItems.compactMap { item in
        item.value.map { (item.name, $0) }
      }
    )
    #expect(Set(query.keys) == ["name", "config"])
    #expect(query["name"] == "fleck-\(profileID.uuidString.lowercased())")
    #expect(setup.cursorInstallURL == AgentClientSetup(
      installedHelperURL: helper,
      profileID: profileID
    ).cursorInstallURL)

    let encodedConfiguration = try #require(query["config"])
    let configurationData = try #require(Data(base64Encoded: encodedConfiguration))
    let configuration = try #require(
      JSONSerialization.jsonObject(with: configurationData) as? [String: Any]
    )
    #expect(Set(configuration.keys) == ["args", "command", "type"])
    #expect(configuration["type"] as? String == "stdio")
    #expect(configuration["command"] as? String == helper.path)
    #expect(configuration["args"] as? [String] == ["mcp", "--profile", profileID.uuidString])
  }

  @Test func cursorInstallConfigPreservesUnicodeAndPunctuationPaths() throws {
    let helper = URL(fileURLWithPath: "/tmp/测试 folder/quote'\"?/tilde~/fleck")
    let installURL = try #require(
      AgentClientSetup(installedHelperURL: helper, profileID: profileID).cursorInstallURL
    )
    let components = try #require(
      URLComponents(url: installURL, resolvingAgainstBaseURL: false)
    )
    let queryItems = try #require(components.queryItems)
    let query = Dictionary(
      uniqueKeysWithValues: queryItems.compactMap { item in
        item.value.map { (item.name, $0) }
      }
    )
    let encodedConfiguration = try #require(query["config"])
    let configurationData = try #require(Data(base64Encoded: encodedConfiguration))
    let configuration = try #require(
      JSONSerialization.jsonObject(with: configurationData) as? [String: Any]
    )

    #expect(configuration["command"] as? String == helper.path)
    #expect(configuration["env"] == nil)
    #expect(configuration["headers"] == nil)
    #expect(configuration["token"] == nil)
    #expect(configuration["credential"] == nil)
  }

  @Test func cursorInstallLinkPercentEncodesBase64ReservedCharacters() throws {
    let repeatedQuestionMarks = String(repeating: "?", count: 12)
    let repeatedTildes = String(repeating: "~", count: 12)
    let rawQueries = (0..<3).compactMap { padding -> String? in
      let suffix = String(repeating: "x", count: padding)
      let helper = URL(
        fileURLWithPath: "/tmp/\(repeatedQuestionMarks)\(repeatedTildes)\(suffix)/fleck"
      )
      guard
        let installURL = AgentClientSetup(
          installedHelperURL: helper,
          profileID: profileID
        ).cursorInstallURL
      else { return nil }
      return URLComponents(url: installURL, resolvingAgainstBaseURL: false)?.percentEncodedQuery
    }

    #expect(
      rawQueries.contains {
        $0.contains("%2B") && $0.contains("%2F") && $0.contains("%3D")
      }
    )
  }

  @Test func cursorManualConfigurationIsMergeableWhitelistedJSON() throws {
    let helper = URL(fileURLWithPath: "/tmp/测试 folder/quote'\"?/fleck")
    let setup = AgentClientSetup(installedHelperURL: helper, profileID: profileID)
    let configurationText = try #require(setup.cursorManualConfiguration)
    let configuration = try #require(
      JSONSerialization.jsonObject(with: Data(configurationText.utf8)) as? [String: Any]
    )
    let servers = try #require(configuration["mcpServers"] as? [String: Any])
    let serverName = "fleck-\(profileID.uuidString.lowercased())"
    let server = try #require(servers[serverName] as? [String: Any])

    #expect(Set(configuration.keys) == ["mcpServers"])
    #expect(Set(servers.keys) == [serverName])
    #expect(Set(server.keys) == ["args", "command", "type"])
    #expect(server["type"] as? String == "stdio")
    #expect(server["command"] as? String == helper.path)
    #expect(server["args"] as? [String] == ["mcp", "--profile", profileID.uuidString])
    #expect(!configurationText.lowercased().contains("token"))
    #expect(!configurationText.lowercased().contains("credential"))
    #expect(!configurationText.contains("\"env\""))
    #expect(!configurationText.contains("\"headers\""))
    #expect(
      setup.cursorManualConfiguration
        == AgentClientSetup(installedHelperURL: helper, profileID: profileID)
          .cursorManualConfiguration
    )
  }

  @Test func cursorInstallLinkRejectsNonlocalOrUnsafeHelperURLs() {
    for helperURL in [
      URL(string: "https://example.test/fleck")!,
      URL(string: "file://example.test/tmp/fleck")!,
      URL(string: "file://user:placeholder@localhost/tmp/fleck")!,
      URL(string: "file:///tmp/fleck?mode=unsafe")!,
      URL(string: "file:///tmp/fleck#fragment")!,
      URL(string: "file:relative/fleck")!,
    ] {
      #expect(AgentClientSetup(installedHelperURL: helperURL, profileID: profileID).cursorInstallURL == nil)
    }
  }
}
