import Foundation
import Testing

@testable import FleckApp

@Test
func WorkspaceSearchSourceAuditUsesTheProductionPanelAndNativeOverlay() throws {
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let notesPanel = try String(
    contentsOf: root.appendingPathComponent("Sources/FleckApp/NotesPanel.swift"),
    encoding: .utf8
  )
  let searchView = try String(
    contentsOf: root.appendingPathComponent("Sources/FleckApp/WorkspaceSearchView.swift"),
    encoding: .utf8
  )

  for required in [
    "WorkspaceSearchView(",
    "searchController.present(for: appState.workspace.selectedNoteID)",
    "accent: theme.color(.accent)",
    ".keyboardShortcut(\"f\", modifiers: .command)",
    ".accessibilityLabel(\"Search notes\")",
    ".help(\"Search notes",
    ".overlay",
    ".allowsHitTesting(!searchController.isPresented)",
    ".disabled(searchController.isPresented)",
    ".accessibilityHidden(searchController.isPresented)",
  ] {
    #expect(notesPanel.contains(required), Comment(rawValue: required))
  }
  for required in [
    "TextField(",
    ".onKeyPress(.upArrow)",
    ".onKeyPress(.downArrow)",
    ".onKeyPress(keys: [.return], phases: [.down, .repeat]) { press in",
    "isInitialPress: press.phase == .down",
    ".onKeyPress(.escape)",
    "accessibilityValue",
    "Selected",
    "Not selected",
    "Set<UUID>",
    "ScrollView",
    "LazyVStack",
    ".onMoveCommand",
    ".onExitCommand",
  ] {
    #expect(searchView.contains(required), Comment(rawValue: required))
  }
  #expect(
    searchView.components(
      separatedBy: "WorkspaceSearchHighlightedText("
    ).count - 1 == 2
  )
  #expect(searchView.contains("Text(workspaceSearchHighlightedAttributedString("))
  #expect(searchView.components(separatedBy: ".equatable()").count - 1 == 2)
  #expect(searchView.components(separatedBy: "underlineMatches: isSelected").count - 1 == 2)
  #expect(searchView.contains("accent: isSelected ? theme.color(.selectionText) : matchInk"))
  #expect(searchView.contains("accent: compact || paint != nil ? theme.color(.caption)"))
  #expect(searchView.contains(": isSelected ? theme.color(.selectionText) : accent"))
  #expect(searchView.contains(
    #".accessibilityLabel(snippet.isEmpty ? result.displayTitle : "\(result.displayTitle), \(snippet)")"#
  ))
  #expect(!searchView.contains(".sheet("))
  #expect(!searchView.contains("NativeRichTextEditor("))
  #expect(!searchView.contains("WorkspaceSearchKeyResponder"))
  #expect(!searchView.contains("WorkspaceSearchEngine.search(query: query, in: notes, limit: 50)"))
  #expect(!notesPanel.contains("WorkspaceSearchTransition"))
  #expect(!searchView.contains("WorkspaceSearchTransition"))
  #expect(!searchView.contains("matchedGeometryEffect"))
  #expect(notesPanel.contains("workspaceSearchPresentationTransition"))
  #expect(notesPanel.contains("scale(scale: 0.98, anchor: .topTrailing)"))
  #expect(searchView.contains(".frame(maxWidth: 360"))
  #expect(searchView.contains(".padding(.horizontal, 10)"))
  #expect(searchView.contains(".padding(.top, 8)"))

  let formattingBar = try #require(notesPanel.components(separatedBy: "private struct FormattingBar: View").last)
  let formattingBarSurface = try #require(
    formattingBar
      .components(separatedBy: "private struct FormattingBarSurface: ViewModifier")
      .dropFirst()
      .first?
      .components(separatedBy: "private struct PinnedWritingSurface")
      .first
  )
  #expect(!formattingBar.contains(".background(.bar)"))
  #expect(formattingBar.contains(".modifier(FormattingBarSurface(isPinned: isPinned))"))
  #expect(formattingBarSurface.contains("@Environment(\\.fleckThemeSnapshot) private var theme"))
  #expect(formattingBarSurface.contains("FleckChromeMaterialPolicy.current("))
  #expect(formattingBarSurface.contains("case .liquidGlass"))
  #expect(formattingBarSurface.contains("case .opaque"))
}

@Test
func WorkspaceSearchSourceAuditKeepsTheFieldOutlineLimitedToDarkSolidHighContrastFocus() throws {
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let searchView = try String(
    contentsOf: root.appendingPathComponent("Sources/FleckApp/WorkspaceSearchView.swift"),
    encoding: .utf8
  )
  let queryField = try #require(
    searchView
      .components(separatedBy: "TextField(\"Search notes\"")
      .dropFirst()
      .first?
      .components(separatedBy: ".onKeyPress(.upArrow)")
      .first
  )

  #expect(queryField.contains(".textFieldStyle(.plain)"))
  #expect(queryField.contains(".focused($isQueryFocused)"))
  #expect(queryField.contains(".accessibilityLabel(\"Search notes\")"))
  #expect(queryField.contains(".accessibilityHint(\"Search note titles and bodies\")"))
  #expect(!queryField.contains(".fleckNeutralControlOutline("))
  let queryRowChrome = try #require(
    searchView.components(separatedBy: ".padding(.horizontal, 6)\n            .frame(minHeight: 26)")
      .dropFirst().first?.components(separatedBy: "Button(action: onDismiss)").first
  )
  #expect(queryRowChrome.contains(".fleckNeutralControlOutline("))
  #expect(queryRowChrome.contains("isFocused: compact && solid.increasedContrast && isQueryFocused"))
  #expect(searchView.contains("let compact = solid.isActive"))
  #expect(searchView.contains("solid: solid, cornerRadius: 10, idleOutline: paint?.searchOutline"))
  let surface = try #require(searchView.components(separatedBy: "struct NotesQueryPanelChrome: ViewModifier")
    .last?.components(separatedBy: "static func snippet(").first)
  #expect(surface.contains("@Environment(\\.fleckThemeSnapshot) private var theme"))
  #expect(surface.contains(".background(solid.isActive && solid.paint == nil ? Self.surface : theme.color(.card), in: shape)"))
  #expect(surface.contains("RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)"))
  #expect(surface.contains("shape.strokeBorder(solid.increasedContrast ? solid.outline : solid.paint?.outline ?? Self.outline)"))
  #expect(surface.contains("shape.strokeBorder(.quaternary)"))
  #expect(surface.contains(".allowsHitTesting(false)"))
}

@Test
func WorkspaceSearchSourceAuditRetainsFolderAwareUnderlayAndNewNoteRouting() throws {
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let source = try String(
    contentsOf: root.appendingPathComponent("Sources/FleckApp/NotesPanel.swift"),
    encoding: .utf8
  )

  #expect(source.contains("folderNavigator"))
  #expect(source.contains("scopedEditor"))
  #expect(source.contains(".allowsHitTesting(!searchController.isPresented)"))
  #expect(source.contains(".accessibilityHidden(searchController.isPresented)"))
  #expect(source.contains("appState.addNote(inFolderID: activeFolderID)"))
  #expect(source.contains("currentNoteIDs:"))
  #expect(source.contains("activateNoteAndScope"))
}
