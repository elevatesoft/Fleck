#if os(macOS)
  import Foundation

  enum AgentIntegrationKind: String, CaseIterable, Identifiable {
    case codex = "Codex"
    case claudeCode = "Claude Code"
    case openCode = "OpenCode"
    case antigravity = "Antigravity"
    case githubCopilot = "GitHub Copilot"
    case kimi = "Kimi"
    case genericCLI = "Generic CLI"

    var id: Self { self }

    var displayName: String { rawValue }

    static let settingsOptions: [Self] = [
      .codex, .claudeCode, .openCode, .antigravity, .githubCopilot, .genericCLI,
    ]

    var settingsTitle: String { self == .genericCLI ? "Other agents" : displayName }

    var description: String {
      switch self {
      case .codex:
        "Connect Codex to explicitly shared notes."
      case .claudeCode:
        "Connect Claude Code to explicitly shared notes."
      case .openCode:
        "Connect OpenCode to explicitly shared notes."
      case .antigravity:
        "Connect Google Antigravity to explicitly shared notes."
      case .githubCopilot:
        "Connect the GitHub Copilot CLI to explicitly shared notes."
      case .kimi:
        "Connect Kimi to explicitly shared notes."
      case .genericCLI:
        "Connect another local CLI to explicitly shared notes."
      }
    }

    var configurationPlacement: String? {
      switch self {
      case .openCode:
        "under “mcp.servers” in opencode.json, globally in ~/.config/opencode/opencode.json or in the project’s file"
      case .antigravity:
        "under “mcpServers” in ~/.gemini/config/mcp_config.json"
      case .githubCopilot:
        "under “mcpServers” in ~/.copilot/mcp-config.json"
      case .codex, .claudeCode, .kimi, .genericCLI:
        nil
      }
    }

    var addButtonTitle: String { "Add \(displayName)" }
  }

  enum AgentInstallClient: String {
    case cursor = "Cursor"
    case visualStudioCode = "Visual Studio Code"

    var shortName: String {
      self == .cursor ? "Cursor" : "VS Code"
    }

    var bundleIdentifier: String {
      switch self {
      case .cursor: "com.todesktop.230313mzl4w4u92"
      case .visualStudioCode: "com.microsoft.VSCode"
      }
    }
  }

  struct AgentClientSetup {
    static let claudeCodeCommandPrefix = "claude mcp add --scope local"
    let installedHelperURL: URL
    let profileID: UUID

    var codexCommand: String {
      "codex mcp add fleck -- \(ShellArgument.encode(installedHelperURL.path)) \(arguments.joined(separator: " "))"
    }

    var claudeCodeCommand: String {
      "\(Self.claudeCodeCommandPrefix) fleck -- \(ShellArgument.encode(installedHelperURL.path)) \(arguments.joined(separator: " "))"
    }

    var kimiConfiguration: String {
      """
      {
        "mcpServers": {
          "fleck": {
            "command": \(jsonString(installedHelperURL.path)),
            "args": [\(arguments.map(jsonString).joined(separator: ", "))]
          }
        }
      }
      """
    }

    var genericConfiguration: String {
      """
      {
        "command": \(jsonString(installedHelperURL.path)),
        "args": [\(arguments.map(jsonString).joined(separator: ", "))]
      }
      """
    }

    var openCodeConfiguration: String {
      jsonConfiguration([
        "mcp": [
          "servers": [
            connectionServerName: [
              "type": "local",
              "command": [installedHelperURL.path] + arguments,
            ]
          ]
        ]
      ])
    }

    var antigravityConfiguration: String {
      jsonConfiguration([
        "mcpServers": [
          connectionServerName: [
            "command": installedHelperURL.path,
            "args": arguments,
          ]
        ]
      ])
    }

    var githubCopilotConfiguration: String {
      jsonConfiguration([
        "mcpServers": [
          connectionServerName: [
            "type": "local",
            "command": installedHelperURL.path,
            "args": arguments,
            "tools": ["*"],
          ]
        ]
      ])
    }

    var connectionServerName: String {
      "fleck-\(profileID.uuidString.lowercased())"
    }

    func connectionPrompt(for integration: AgentIntegrationKind) -> String? {
      guard
        let helperPath = localAbsoluteHelperPath,
        let configuration = mcpServersConfiguration(helperPath: helperPath)
      else { return nil }

      return """
        This is a setup request for the Fleck MCP server on the user's Mac. Work only on this Mac, under the same macOS user account as Fleck: the server is a local stdio process started from a local file path, so an agent running in the cloud or on another machine cannot start or reach it.

        Fleck must be running for the server to answer. Fleck manages authentication locally. Do not add private authentication data to client configuration, environment variables, headers, or files.

        Server name: \(connectionServerName)
        Command: \(ShellArgument.encode(helperPath))
        Arguments: \(arguments.joined(separator: " "))

        Use this connection data in the agent's supported MCP configuration format and keep every other entry. The JSON below is import data, not a file to paste over an existing configuration; translate it if the agent uses a different format:

        ```json
        \(configuration)
        ```

        \(connectionInstructions(for: integration, helperPath: helperPath))

        Rules:
        - Preserve unrelated settings and existing MCP servers; change only what this Fleck server needs.
        - If \(connectionServerName) already exists with exactly this command and these arguments, reuse that entry and do not add a duplicate.
        - If that name exists with a different command, profile, or transport, describe the conflict without displaying authentication values and ask before replacing it.
        - Ask the user for approval before editing their configuration or running setup commands, and report exactly what changed.
        - Do not install software, and do not make this server reachable from another machine or the network.

        After setup:
        - Note access is granted only in Fleck: a new profile can read no notes until the user grants capabilities for it in Fleck's agent settings. Ask the user to grant only the notes and capabilities they want.
        - Restart the agent, or reload its MCP configuration, if the Fleck tools do not appear.
        - Verify by listing the Fleck tools or by running the agent's own connection check. Do not open or read note contents to verify, and do not report success from saved configuration alone: say the connection works only after the server responds.
        """
    }

    var cursorManualConfiguration: String? {
      guard
        let configurationData = cursorConfigurationData,
        let configuration = try? JSONSerialization.jsonObject(with: configurationData),
        let data = try? JSONSerialization.data(
          withJSONObject: ["mcpServers": [cursorConfigurationName: configuration]],
          options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
      else { return nil }
      return String(decoding: data, as: UTF8.self)
    }

    var cursorInstallURL: URL? {
      guard let data = cursorConfigurationData else { return nil }
      let base64Configuration = data.base64EncodedString()
      guard
        let encodedName = cursorConfigurationName.addingPercentEncoding(
          withAllowedCharacters: Self.queryValueCharacters
        ),
        let encodedConfiguration = base64Configuration.addingPercentEncoding(
          withAllowedCharacters: Self.queryValueCharacters
        )
      else { return nil }

      return URL(
        string:
          "cursor://anysphere.cursor-deeplink/mcp/install?name=\(encodedName)&config=\(encodedConfiguration)"
      )
    }

    var visualStudioCodeInstallURL: URL? {
      guard let helperPath = localAbsoluteHelperPath, !helperPath.contains("${"),
        let data = try? JSONSerialization.data(
          withJSONObject: [
            "name": connectionServerName,
            "type": "stdio",
            "command": helperPath,
            "args": arguments,
          ],
          options: [.sortedKeys, .withoutEscapingSlashes]
        ),
        let configuration = String(decoding: data, as: UTF8.self).addingPercentEncoding(
          withAllowedCharacters: Self.queryValueCharacters
        )
      else { return nil }
      return URL(string: "vscode:mcp/install?\(configuration)")
    }

    var visualStudioCodeManualConfiguration: String? {
      guard let helperPath = localAbsoluteHelperPath, !helperPath.contains("$") else { return nil }
      let server: [String: Any] = [
        "type": "stdio",
        "command": helperPath,
        "args": arguments,
        "tools": ["*"],
      ]
      guard let data = try? JSONSerialization.data(
        withJSONObject: ["mcpServers": [connectionServerName: server]],
        options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      ) else { return nil }
      return String(decoding: data, as: UTF8.self)
    }

    private static let queryValueCharacters = CharacterSet(
      charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private var cursorConfigurationData: Data? {
      guard let helperPath = localAbsoluteHelperPath else { return nil }
      return try? JSONSerialization.data(
        withJSONObject: [
          "type": "stdio",
          "command": helperPath,
          "args": arguments,
        ],
        options: [.sortedKeys, .withoutEscapingSlashes]
      )
    }

    private var cursorConfigurationName: String {
      connectionServerName
    }

    private func connectionInstructions(
      for integration: AgentIntegrationKind,
      helperPath: String
    ) -> String {
      let shellCommand =
        "\(ShellArgument.encode(helperPath)) \(arguments.joined(separator: " "))"
      switch integration {
      case .codex:
        return """
          Configure Codex from a shell on this Mac:

          codex mcp add \(connectionServerName) -- \(shellCommand)

          If the installed Codex has no such command, use its supported MCP settings or map command and args into an [mcp_servers.\(connectionServerName)] table in its TOML configuration. Do not paste the JSON wrapper into a TOML file. Restart Codex if needed.
          """
      case .claudeCode:
        return """
          Configure Claude Code from a shell in the intended project directory on this Mac:

          \(Self.claudeCodeCommandPrefix) \(connectionServerName) -- \(shellCommand)

          This is private to the current project. If Claude Code does not support local scope, stop and tell the user; do not configure it across projects or write a shared configuration.
          """
      case .kimi:
        return """
          Add the entry above to Kimi's MCP configuration, merging it into any existing "mcpServers" object, then reload or restart Kimi so its tools appear.
          """
      case .openCode:
        return """
          OpenCode stores MCP servers under "mcp.servers" in opencode.json: the global file is ~/.config/opencode/opencode.json (or opencode.jsonc), and a project file takes precedence for that project. Merge the server into "mcp.servers" and keep existing entries. OpenCode requires "type": "local" and one "command" array that includes the helper path and these arguments; use "disabled" rather than an "enabled" field when a server should stay configured but off. Run `opencode mcp list` and confirm \(connectionServerName) connects; restart OpenCode if its tools do not appear.
          """
      case .antigravity:
        return """
          Antigravity reads MCP servers from mcp_config.json, merging the entry above into its "mcpServers" object and keeping existing servers. The global file is ~/.gemini/config/mcp_config.json; a workspace uses .agents/mcp_config.json instead. In Antigravity, the MCP Servers section’s Manage MCP Servers → View raw config opens the same file. Reload or restart Antigravity so its tools appear.
          """
      case .githubCopilot:
        return """
          Configure the GitHub Copilot CLI, not the VS Code Copilot extension, which uses its own VS Code MCP setup. Merge the entry above into "mcpServers" in ~/.copilot/mcp-config.json, keeping existing servers, or run:

          copilot mcp add \(connectionServerName) -- \(shellCommand)

          Then run `copilot mcp list`, or use /mcp in a Copilot CLI session, and confirm \(connectionServerName) connects.
          """
      case .genericCLI:
        return """
          Configure the user's local agent through its own MCP server settings, using the stdio entry above and its approval step. For Capy, use Capy's supported local stdio setup: add or import that JSON in Capy's MCP server settings, then approve the server when Capy asks. Do not invent command-line setup for Capy or for any other agent without a local stdio option; tell the user instead.
          """
      }
    }

    private func mcpServersConfiguration(helperPath: String) -> String? {
      let server: [String: Any] = ["command": helperPath, "args": arguments]
      guard
        let data = try? JSONSerialization.data(
          withJSONObject: ["mcpServers": [connectionServerName: server]],
          options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
      else { return nil }
      return String(decoding: data, as: UTF8.self)
    }

    private var localAbsoluteHelperPath: String? {
      guard
        installedHelperURL.isFileURL,
        let components = URLComponents(
          url: installedHelperURL,
          resolvingAgainstBaseURL: false
        ),
        components.scheme?.lowercased() == "file",
        components.user == nil,
        components.password == nil,
        components.query == nil,
        components.fragment == nil,
        components.port == nil,
        components.host == nil
          || components.host?.isEmpty == true
          || components.host?.lowercased() == "localhost",
        installedHelperURL.path.hasPrefix("/")
      else { return nil }
      return installedHelperURL.path
    }

    private var arguments: [String] {
      ["mcp", "--profile", profileID.uuidString]
    }

    private func jsonString(_ value: String) -> String {
      let encoder = JSONEncoder()
      encoder.outputFormatting = .withoutEscapingSlashes
      return String(decoding: try! encoder.encode(value), as: UTF8.self)
    }

    private func jsonConfiguration(_ object: [String: Any]) -> String {
      let data = try! JSONSerialization.data(
        withJSONObject: object,
        options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      )
      return String(decoding: data, as: UTF8.self)
    }
  }

  typealias CursorSetupStatus = AgentInstallSetupStatus
  typealias CursorSetupFlow = AgentInstallSetupFlow

  struct CursorSetupNotice: Equatable {
    let attempt: UUID
    let status: CursorSetupStatus

    var expiryDelay: Duration? { status.isError ? .seconds(8) : nil }
  }

  enum AgentInstallSetupStatus: Equatable {
    case idle
    case preparing
    case profileReady
    case requestSent
    case manualFallback
    case cancelled
    case failure
    case profileSelectionRequired
    case profileUnavailable
    case profileScopeChanged

    var isInProgress: Bool {
      self == .preparing || self == .profileReady
    }

    var isError: Bool {
      switch self {
      case .manualFallback, .failure, .profileUnavailable, .profileScopeChanged:
        true
      case .idle, .preparing, .profileReady, .requestSent, .cancelled,
        .profileSelectionRequired:
        false
      }
    }

    var message: String? {
      message(for: .cursor)
    }

    func message(for client: AgentInstallClient) -> String? {
      let name = client.shortName
      switch self {
      case .idle:
        return nil
      case .preparing:
        return "Preparing the local connector and \(name) profile…"
      case .profileReady:
        return "The \(name) profile is ready. \(name) will ask you to review the installation."
      case .requestSent:
        return "\(name)'s install prompt was requested. Confirm it in \(name); Fleck cannot verify acceptance or connection. Use the profile’s “Open in \(name)…” action to try again."
      case .manualFallback:
        return "\(name) could not open its install prompt. Use the manual setup below."
      case .cancelled:
        return "\(name) setup was cancelled. Any profile already created is still available."
      case .failure:
        return "\(name) setup could not be completed. No \(name) install request was sent; retry when the local setup is ready."
      case .profileSelectionRequired:
        return "A \(name) profile already exists. Review its current scope below, then choose “Open in \(name)…” on that profile; no profile was selected automatically."
      case .profileUnavailable:
        return "The selected profile is not an active \(name) profile. Review active profiles below or use the manual setup."
      case .profileScopeChanged:
        return "The profile or its access changed before \(name) was opened. Review its current scope and try again."
      }
    }
  }

  enum CursorSetupFlowError: Error {
    case unavailable
  }

  struct AgentInstallRequest: Equatable {
    let profileID: UUID
    let isNewProfile: Bool
    let dispatchedAt: Date

    func awaitsContact(from profile: AgentIntegrationProfile) -> Bool {
      guard profile.id == profileID, !profile.isRevoked else { return false }
      return profile.lastConnectedAt.map { $0 < dispatchedAt } ?? true
    }
  }

  @MainActor
  final class AgentInstallSetupFlow {
    typealias ProfileValidator = @MainActor (AgentIntegrationProfile, Bool) -> Bool

    private let client: AgentInstallClient
    private let prepareConnector: @MainActor () async throws -> URL
    private let loadActiveProfiles: @MainActor () async throws -> [AgentIntegrationProfile]
    private let createProfile: @MainActor () async throws -> AgentIntegrationProfile
    private let openURL: @MainActor (URL) async -> Bool
    private let statusChanged: @MainActor (AgentInstallSetupStatus) -> Void

    private(set) var status = AgentInstallSetupStatus.idle
    private(set) var sentRequest: AgentInstallRequest?
    private(set) var isInFlight = false

    init(
      client: AgentInstallClient = .cursor,
      prepareConnector: @escaping @MainActor () async throws -> URL,
      loadActiveProfiles: @escaping @MainActor () async throws -> [AgentIntegrationProfile],
      createProfile: @escaping @MainActor () async throws -> AgentIntegrationProfile,
      openURL: @escaping @MainActor (URL) async -> Bool,
      statusChanged: @escaping @MainActor (AgentInstallSetupStatus) -> Void = { _ in }
    ) {
      self.client = client
      self.prepareConnector = prepareConnector
      self.loadActiveProfiles = loadActiveProfiles
      self.createProfile = createProfile
      self.openURL = openURL
      self.statusChanged = statusChanged
    }

    func setUp(
      profileID: UUID? = nil,
      validateProfile: ProfileValidator
    ) async {
      guard !isInFlight else { return }
      isInFlight = true
      defer { isInFlight = false }
      sentRequest = nil
      setStatus(.preparing)
      guard !Task.isCancelled else {
        setStatus(.cancelled)
        return
      }

      do {
        let profiles = try await loadActiveProfiles()
        guard !Task.isCancelled else {
          setStatus(.cancelled)
          return
        }

        let selectedProfile: AgentIntegrationProfile?
        if let profileID {
          guard
            let profile = profiles.first(where: {
              $0.id == profileID && $0.displayName == client.rawValue && !$0.isRevoked
            })
          else {
            setStatus(.profileUnavailable)
            return
          }
          selectedProfile = profile
        } else {
          guard !profiles.contains(where: { $0.displayName == client.rawValue && !$0.isRevoked }) else {
            setStatus(.profileSelectionRequired)
            return
          }
          selectedProfile = nil
        }

        guard !Task.isCancelled else {
          setStatus(.cancelled)
          return
        }
        let helperURL = try await prepareConnector()
        guard !Task.isCancelled else {
          setStatus(.cancelled)
          return
        }

        let profile: AgentIntegrationProfile
        let isNewProfile: Bool
        if let selectedProfile {
          profile = selectedProfile
          isNewProfile = false
        } else {
          guard !Task.isCancelled else {
            setStatus(.cancelled)
            return
          }
          profile = try await createProfile()
          isNewProfile = true
          guard !Task.isCancelled else {
            setStatus(.cancelled)
            return
          }
          guard profile.displayName == client.rawValue, !profile.isRevoked else {
            setStatus(.failure)
            return
          }
        }

        let setup = AgentClientSetup(installedHelperURL: helperURL, profileID: profile.id)
        guard let installURL = client == .cursor ? setup.cursorInstallURL : setup.visualStudioCodeInstallURL
        else {
          setStatus(.failure)
          return
        }

        setStatus(.profileReady)
        guard !Task.isCancelled else {
          setStatus(.cancelled)
          return
        }
        guard validateProfile(profile, isNewProfile) else {
          setStatus(.profileScopeChanged)
          return
        }
        guard !Task.isCancelled else {
          setStatus(.cancelled)
          return
        }
        let dispatchedAt = Date()
        let sent = await openURL(installURL)
        if sent {
          sentRequest = AgentInstallRequest(
            profileID: profile.id, isNewProfile: isNewProfile,
            dispatchedAt: dispatchedAt
          )
        }
        setStatus(sent ? .requestSent : .manualFallback)
      } catch {
        setStatus(Task.isCancelled ? .cancelled : .failure)
      }
    }

    private func setStatus(_ status: AgentInstallSetupStatus) {
      self.status = status
      statusChanged(status)
    }
  }
#endif
