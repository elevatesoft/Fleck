import CoreGraphics
import Foundation
import SwiftUI
import Testing

@testable import FleckApp

private func noteTabOverflowReadSource(_ relativePath: String) throws -> String {
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  return try String(
    contentsOf: root.appendingPathComponent(relativePath),
    encoding: .utf8
  )
}

@Test func noteTabMenuFocusFollowsTheNoteThroughReorder() {
  let first = UUID()
  let second = UUID()
  let third = UUID()

  var focus = NoteTabMenuFocus()
  focus.move(by: 1, in: [first, second, third], selectedID: first)
  #expect(focus.focusedID == second)

  focus.reconcile(in: [third, second, first], selectedID: first)
  #expect(focus.focusedID == second)
  #expect(focus.index(in: [third, second, first]) == 1)
  #expect(focus.activationTarget(in: [third, second, first], selectedID: first) == second)
}

@Test func noteTabMenuReturnOpensTheFocusedNoteAfterAnExternalInsertion() {
  let focused = UUID()
  let selected = UUID()
  let inserted = UUID()

  var focus = NoteTabMenuFocus()
  focus.move(by: 1, in: [selected, focused], selectedID: selected)
  #expect(focus.focusedID == focused)

  let reordered = [inserted, selected, focused]
  focus.reconcile(in: reordered, selectedID: selected)
  #expect(focus.focusedID == focused)
  #expect(focus.activationTarget(in: reordered, selectedID: selected) == focused)
}

@Test func noteTabMenuFocusReconcilesMissingTargetsSafely() {
  let selected = UUID()
  let closed = UUID()

  var focus = NoteTabMenuFocus(focusedID: closed)
  focus.reconcile(in: [selected], selectedID: selected)
  #expect(focus.focusedID == selected)

  var orphaned = NoteTabMenuFocus(focusedID: closed)
  orphaned.reconcile(in: [UUID()], selectedID: nil)
  #expect(orphaned.focusedID == nil)
  #expect(orphaned.activationTarget(in: [], selectedID: nil) == nil)
}

@Test func noteTabMenuFocusMovesFromTheSelectedNoteAndClampsToTheList() {
  let first = UUID()
  let second = UUID()

  var focus = NoteTabMenuFocus()
  focus.move(by: -1, in: [first, second], selectedID: second)
  #expect(focus.focusedID == first)

  focus.move(by: -1, in: [first, second], selectedID: second)
  #expect(focus.focusedID == first)

  focus.move(by: 5, in: [first, second], selectedID: second)
  #expect(focus.focusedID == second)

  var empty = NoteTabMenuFocus()
  empty.move(by: 1, in: [], selectedID: nil)
  #expect(empty.focusedID == nil)
  #expect(empty.activationTarget(in: [], selectedID: nil) == nil)
}

@Test func noteTabOverflowPanelAnchorsToTheSemanticTrailingEdge() {
  let screen = CGRect(x: 0, y: 0, width: 1_000, height: 800)
  let anchor = CGRect(x: 300, y: 500, width: 48, height: 28)
  let menuSize = CGSize(width: 278, height: 240)

  let leftToRight = NotesMenuPlacement.belowTrailing.frame(
    anchor: anchor, menuSize: menuSize, screen: screen, gap: 18
  )
  #expect(leftToRight == CGRect(x: 70, y: 242, width: 278, height: 240))
  #expect(leftToRight.maxX == anchor.maxX)

  let rightToLeft = NotesMenuPlacement.belowTrailing.frame(
    anchor: anchor, menuSize: menuSize, screen: screen, gap: 18,
    layoutDirection: .rightToLeft
  )
  #expect(rightToLeft == CGRect(x: 300, y: 242, width: 278, height: 240))
  #expect(rightToLeft.minX == anchor.minX)

  let edgeAnchor = CGRect(x: 900, y: 500, width: 48, height: 28)
  let clampedRightToLeft = NotesMenuPlacement.belowTrailing.frame(
    anchor: edgeAnchor, menuSize: menuSize, screen: screen, gap: 18,
    layoutDirection: .rightToLeft
  )
  #expect(clampedRightToLeft.maxX == screen.maxX)
  #expect(screen.contains(clampedRightToLeft))
}

@Test func overflowMenuKeysFocusByNoteIdentityAndForwardsLayoutDirection() throws {
  let menu = try noteTabOverflowReadSource("Sources/FleckApp/NoteTabOverflowMenu.swift")
  #expect(menu.contains("struct NoteTabMenuFocus"))
  #expect(menu.contains("var focusedID: UUID?"))
  #expect(menu.contains("@State private var focus = NoteTabMenuFocus()"))
  #expect(menu.contains("focus.activationTarget(in: entryIDs, selectedID: selectedID)"))
  #expect(menu.contains("focus.reconcile(in: ids, selectedID: selectedID)"))
  #expect(menu.contains("proxy.scrollTo(id)"))
  #expect(!menu.contains("focusedIndex"))

  let scrollReader = try #require(
    menu.components(separatedBy: "ScrollViewReader { proxy in").last?
      .components(separatedBy: ".padding(8)").first
  )
  #expect(scrollReader.contains(".onChange(of: entryIDs)"))
  #expect(scrollReader.contains("focus.reconcile(in: ids, selectedID: selectedID)"))
  #expect(scrollReader.contains("focus.focusedID ?? selectedID"))
  #expect(scrollReader.contains("proxy.scrollTo(id)"))

  let panel = try noteTabOverflowReadSource("Sources/FleckApp/NotesAnchoredPanel.swift")
  #expect(panel.contains("context.environment.layoutDirection"))
  #expect(panel.contains(".environment(\\.layoutDirection, layoutDirection)"))
  #expect(panel.contains("layoutDirection: layoutDirection"))
  #expect(panel.contains("popover(isPresented: isPresented, arrowEdge: nativeEdge)"))

  let placement = try noteTabOverflowReadSource("Sources/FleckApp/NotesAnchoredMenu.swift")
  #expect(placement.contains("layoutDirection: LayoutDirection = .leftToRight"))
}
