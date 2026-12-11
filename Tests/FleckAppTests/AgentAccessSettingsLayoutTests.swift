import Foundation
import Testing

@Suite struct AgentAccessSettingsLayoutTests {
  @Test func scrollLaysOutNotesFoldersAndSubscriptionsAsIndividualRows() throws {
    let source = try viewSource()
    #expect(source.range(
      of: #"ScrollView\s*\{\s*privacyRows\s*\}"#, options: .regularExpression
    ) != nil)
    let rows = try privacyRows(in: source)
    #expect(rows.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("LazyVStack("))
    #expect(rows.range(of: #"\bVStack\s*[\(\{]"#, options: .regularExpression) == nil)
    #expect(rows.components(separatedBy: "ForEach(").count - 1 == 3)

    let notes = try #require(rows.range(of: "ForEach(appState.workspace.notes)"))
    let folders = try #require(rows.range(of: #"ForEach(appState.workspace.folders, id: \.id)"#))
    let divider = try #require(rows.range(of: "Divider()"))
    let subscriptions = try #require(rows.range(of: "ForEach(appState.agentEventSubscriptions)"))
    #expect(notes.lowerBound < folders.lowerBound)
    #expect(folders.lowerBound < divider.lowerBound)
    #expect(divider.lowerBound < subscriptions.lowerBound)
    #expect(rows[subscriptions.upperBound...].range(
      of: #"^\s*\{\s*subscription in\s*eventSubscriptionRow\(subscription\)\s*\}"#,
      options: .regularExpression
    ) != nil)
  }

  @Test func exclusionRowsKeepTheirNativeToggleBindingsAndAccessibility() throws {
    let rows = try privacyRows(in: viewSource())
    let notes = try #require(rows.range(of: "ForEach(appState.workspace.notes)"))
    let folders = try #require(rows.range(of: "ForEach(appState.workspace.folders"))
    let divider = try #require(rows.range(of: "Divider()"))
    try #require(notes.upperBound < folders.lowerBound && folders.upperBound < divider.lowerBound)
    let noteRows = rows[notes.upperBound..<folders.lowerBound]
    let folderRows = rows[folders.upperBound..<divider.lowerBound]

    #expect(noteRows.contains(#"Toggle("Exclude \(note.displayTitle) from all agents""#))
    #expect(noteRows.contains("isOn: privateNoteBinding(for: note.id)"))
    #expect(noteRows.contains(
      #".accessibilityIdentifier("settings-agent-exclude-note-\(note.id.uuidString)")"#
    ))
    #expect(noteRows.contains("Overrides note grants for every agent profile"))
    #expect(folderRows.contains(#"Toggle("Exclude folder “\(folder.name)” from all agents""#))
    #expect(folderRows.contains("isOn: privateFolderBinding(for: folder.id)"))
    #expect(folderRows.contains(
      "Overrides folder grants for every agent profile and excludes notes in this folder"
    ))
  }

  private func viewSource() throws -> String {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return try String(
      contentsOf: root.appendingPathComponent("Sources/FleckApp/AgentAccessSettingsView.swift"),
      encoding: .utf8
    )
  }

  private func privacyRows(in source: String) throws -> Substring {
    let start = try #require(source.range(of: "private var privacyRows: some View {"))
    let end = try #require(source[start.upperBound...].range(of: "private func eventSubscriptionRow("))
    return source[start.upperBound..<end.lowerBound]
  }
}
