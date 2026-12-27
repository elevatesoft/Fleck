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
  let panelView = try String(
    contentsOf: root.appendingPathComponent("Sources/FleckApp/NotesSearchPanel.swift"),
    encoding: .utf8
  )

  for required in [
    "WorkspaceSearchView(",
    "for: appState.workspace.selectedNoteID,",
    "presentPanel(.search, activation: .keyboard)",
    ".keyboardShortcut(\"f\", modifiers: .command)",
    ".accessibilityLabel(\"Search notes\")",
    ".help(\"Search notes",
    ".overlay",
    ".allowsHitTesting(!isBlockingOverlayPresented)",
    ".disabled(isBlockingOverlayPresented)",
    ".accessibilityHidden(isBlockingOverlayPresented)",
  ] {
    #expect(notesPanel.contains(required), Comment(rawValue: required))
  }
  #expect(notesPanel.contains(
    "noteLinkPickerController.isPresented || isNonPickerBlockingOverlayPresented"
  ))
  let blockingOverlay = try #require(
    notesPanel.components(separatedBy: "private var isNonPickerBlockingOverlayPresented: Bool {")
      .dropFirst().first?.components(separatedBy: "}").first
  )
  #expect(blockingOverlay.contains("searchController.isPresented"))
  #expect(searchView.contains("return NotesSearchPanel("))
  #expect(searchView.contains("Set<UUID>"))
  for required in [
    "NotesPanelQueryField(",
    "#selector(NSResponder.moveUp(_:))",
    "#selector(NSResponder.moveDown(_:))",
    "#selector(NSResponder.insertNewline(_:))",
    "isInitialPress: !(event?.type == .keyDown && event?.isARepeat == true)",
    "#selector(NSResponder.cancelOperation(_:))",
    "guard !textView.hasMarkedText() else { return false }",
    "accessibilityValue",
    "Selected",
    "Not selected",
    "ScrollView",
    "LazyVStack",
    ".onExitCommand",
  ] {
    #expect(panelView.contains(required), Comment(rawValue: required))
  }
  #expect(panelView.components(separatedBy: "NotesPanelHighlightedText(").count - 1 == 2)
  #expect(panelView.contains("Text(workspaceSearchHighlightedAttributedString("))
  #expect(panelView.components(separatedBy: ".equatable()").count - 1 == 2)
  #expect(panelView.components(separatedBy: "underlines: theme.increasedContrast").count - 1 == 2)
  #expect(searchView.contains(
    #"accessibilityLabel: snippet.isEmpty ? result.displayTitle : "\(result.displayTitle), \(snippet)""#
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
  #expect(panelView.contains("static let width: CGFloat = 560"))
  #expect(panelView.contains("static let compactWidth: CGFloat = 400"))
  #expect(panelView.contains("static let activityWidth: CGFloat = 440"))
  #expect(panelView.contains("controller.kind == .backlinks || controller.kind == .activity"))
  #expect(panelView.contains("case .activity: Self.activityWidth"))
  #expect(panelView.contains("case .backlinks: Self.compactWidth"))
  #expect(panelView.contains("case .search, .trash: Self.width"))
  #expect(panelView.contains("min(width, geometry.size.width - 32)"))
  #expect(panelView.contains(".padding(.top, Self.topInset)"))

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
func WorkspaceSearchSourceAuditKeepsTheQueryFieldUnringedAndTheLinkPickerSurface() throws {
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let searchView = try String(
    contentsOf: root.appendingPathComponent("Sources/FleckApp/WorkspaceSearchView.swift"),
    encoding: .utf8
  )
  let panelView = try String(
    contentsOf: root.appendingPathComponent("Sources/FleckApp/NotesSearchPanel.swift"),
    encoding: .utf8
  )
  let queryField = try #require(
    panelView
      .components(separatedBy: "struct NotesPanelQueryField: NSViewRepresentable {")
      .dropFirst()
      .first?
      .components(separatedBy: "final class Coordinator")
      .first
  )

  #expect(queryField.contains("view.focusRingType = .none"))
  #expect(queryField.contains("view.isBordered = false"))
  #expect(queryField.contains("view.setAccessibilityLabel(field.label)"))
  #expect(queryField.contains("view.setAccessibilityHelp(field.hint)"))
  #expect(searchView.contains("label: \"Search notes\""))
  #expect(searchView.contains("hint: \"Search note titles and bodies\""))
  #expect(!panelView.contains(".fleckNeutralControlOutline("))
  let surface = try #require(searchView.components(separatedBy: "struct NotesQueryPanelChrome: ViewModifier")
    .last?.components(separatedBy: "static func snippet(").first)
  #expect(surface.contains("let palette: NotesPanelPalette"))
  #expect(surface.contains("shape.fill(palette.surface).shadow(color: palette.shadow"))
  #expect(surface.contains("RoundedRectangle(cornerRadius: 10, style: .continuous)"))
  #expect(surface.contains("shape.strokeBorder(palette.outline)"))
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
  #expect(source.contains(".allowsHitTesting(!isBlockingOverlayPresented)"))
  #expect(source.contains(".accessibilityHidden(isBlockingOverlayPresented)"))
  #expect(source.contains(
    "noteLinkPickerController.isPresented || isNonPickerBlockingOverlayPresented"
  ))
  let blockingOverlay = try #require(
    source.components(separatedBy: "private var isNonPickerBlockingOverlayPresented: Bool {")
      .dropFirst().first?.components(separatedBy: "}").first
  )
  #expect(blockingOverlay.contains("searchController.isPresented"))
  #expect(source.contains("appState.addNote(inFolderID: activeFolderID)"))
  #expect(source.contains("currentNoteIDs:"))
  #expect(source.contains("activateNoteAndScope"))
}
