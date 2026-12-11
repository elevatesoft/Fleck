import FleckCore
import Foundation
import Testing

@testable import FleckApp

@Test @MainActor func scopeProjectionKeepsPresentationOrderAndFreshNoteValues() {
  let folder = UUID()
  let emptyFolder = UUID()
  let first = Note(title: "First", folderID: folder)
  let second = Note(title: "Second", folderID: folder)
  let unfiled = Note(title: "Unfiled")
  var notes = [first, unfiled, second]
  let projection = NotesScopeProjection()

  #expect(projection.notes(in: folder, from: notes) == [first, second])
  #expect(projection.notes(in: nil, from: notes) == [unfiled])
  #expect(projection.notes(in: emptyFolder, from: notes).isEmpty)
  #expect(projection.counts(for: notes) == [folder: 2, nil: 1])

  notes.swapAt(0, 2)
  notes[0].title = "Edited second"
  #expect(projection.notes(in: folder, from: notes).map(\.title) == ["Edited second", "First"])
  #expect(projection.counts(for: notes) == [folder: 2, nil: 1])

  notes[2].folderID = nil
  #expect(projection.notes(in: nil, from: notes).map(\.id) == [unfiled.id, first.id])
  #expect(projection.counts(for: notes) == [folder: 1, nil: 2])

  #expect(projection.counts(for: []).isEmpty)
  #expect(projection.notes(in: folder, from: []).isEmpty)
}
