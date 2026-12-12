import CoreGraphics
import FleckCore
import Foundation
import Testing

@testable import FleckApp

@Test @MainActor func overflowMenuListsHiddenNotesAndTheCurrentNoteInTabOrder() {
  let notes = (0..<6).map { Note(title: "Note \($0)") }
  let selected = notes[2].id
  let items = NoteTabOverflowButton.items(for: notes, visibleRange: 1..<5, selectedID: selected) { _ in }

  #expect(items.map(\.title) == ["Note 0", "Note 2", "Note 5"])
  #expect(items.map(\.isSelected) == [false, true, false])
  #expect(items.allSatisfy { $0.isEnabled })
}

@Test @MainActor func overflowMenuCommandKeepsItsNoteIdentityAfterReorder() throws {
  var notes = [Note(title: "Open"), Note(title: "Identical"), Note(title: "Identical")]
  let hiddenID = notes[2].id
  var activatedID: UUID?
  let items = NoteTabOverflowButton.items(for: notes, visibleRange: 0..<1, selectedID: notes[0].id) {
    activatedID = $0
  }
  let target = try #require(items.last)
  notes.swapAt(1, 2)
  guard case let .command(perform) = target.action else {
    Issue.record("The overflow item must be an actionable note")
    return
  }
  perform()
  #expect(activatedID == hiddenID)
  #expect(activatedID != notes[2].id)
}

@Test @MainActor func overflowMenuHandlesNoSelectionAndEmptyLists() {
  let notes = [Note(title: "Visible"), Note(title: "Hidden")]
  let hidden = NoteTabOverflowButton.items(for: notes, visibleRange: 0..<1, selectedID: nil) { _ in }
  #expect(hidden.map(\.title) == ["Hidden"])
  #expect(hidden.allSatisfy { !$0.isSelected })
  #expect(NoteTabOverflowButton.items(for: [], visibleRange: 0..<0, selectedID: nil) { _ in }.isEmpty)
}

@Test func anchoredNotesPanelPlacementFollowsTheSemanticTrailingEdge() {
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
  #expect(clampedRightToLeft.maxX == edgeAnchor.maxX)
  #expect(screen.contains(clampedRightToLeft))
}
