import Foundation
import Testing

@testable import FleckApp

@Suite struct SettingsOpenSourceAuditTests {
  @Test func settingsRootTaskDoesNotRefreshAgentActivity() throws {
    let source = try source(named: "SettingsView.swift")

    #expect(!source.contains("refreshAgentActivity"))
    #expect(source.contains("await appState.refreshAgentProfiles()"))
  }

  @Test func agentActivityPresentationsRefreshThemselves() throws {
    let source = try source(named: "AgentActivityView.swift")
    let history = try region(
      in: source,
      from: "struct AgentActivityView: View {",
      to: "struct AgentActivityInboxView: View {"
    )
    #expect(history.contains(".task { appState.refreshAgentActivity() }"))

    let inbox = try region(
      in: source,
      from: "struct AgentActivityInboxView: View {",
      to: "private func inboxRow("
    )
    #expect(inbox.contains(".task {"))
    #expect(inbox.contains("appState.refreshAgentActivity()"))
    #expect(inbox.contains("readIDs = appState.agentActivityStore.inboxReadIDs()"))

    let panel = try region(
      in: try self.source(named: "ActivityPanelView.swift"),
      from: "struct ActivityPanelView: View {",
      to: "private func handle("
    )
    #expect(panel.contains(".task {"))
    #expect(panel.contains("appState.refreshAgentActivity()"))
    #expect(panel.contains("readIDs = appState.agentActivityStore.inboxReadIDs()"))
  }

  @Test func agentSettingsButtonPresentsTheInboxThatRefreshesItself() throws {
    let source = try source(named: "AgentSettingsView.swift")
    let button = try region(
      in: source,
      from: "private func agentActivityButton() -> some View {",
      to: "private func paperManageFooter("
    )
    #expect(button.contains("showsAgentActivity = true"))
    #expect(!button.contains("refreshAgentActivity"))
  }

  private func region(in source: String, from start: String, to end: String) throws -> Substring {
    let startRange = try #require(source.range(of: start))
    let tail = source[startRange.upperBound...]
    let endRange = try #require(tail.range(of: end))
    return tail[..<endRange.lowerBound]
  }

  private func source(named name: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    return try String(
      contentsOf: root.appendingPathComponent("Sources/FleckApp/\(name)"),
      encoding: .utf8
    )
  }
}
