import FleckCore
import Foundation

struct DictationUndoReceipt: Equatable, Sendable {
  let captureID: UUID
  let before: [Note]
  let after: [Note]
  let filing: DictationFilingCommit?
  let cleanedSuffix: String?

  init(
    captureID: UUID,
    before: [Note],
    after: [Note],
    filing: DictationFilingCommit? = nil,
    cleanedSuffix: String? = nil
  ) {
    self.captureID = captureID
    self.before = before
    self.after = after
    self.filing = filing
    self.cleanedSuffix = cleanedSuffix
  }

  var noteIDs: Set<UUID> {
    Set(before.map(\.id)).union(after.map(\.id))
  }

  func matches(_ workspace: Workspace, undo: Bool) -> Bool {
    let source = undo ? after : before
    let target = undo ? before : after
    let sourceIDs = Set(source.map(\.id))
    let targetOnlyIDs = Set(target.map(\.id)).subtracting(sourceIDs)
    guard targetOnlyIDs.allSatisfy({ id in
      !workspace.notes.contains(where: { $0.id == id })
    }) else { return false }
    return source.allSatisfy { snapshot in
      guard let note = workspace.notes.first(where: { $0.id == snapshot.id }) else {
        return false
      }
      return note.folderID == snapshot.folderID
        && note.body.utf8.elementsEqual(snapshot.body.utf8)
        && note.richTextRTF == snapshot.richTextRTF
    }
  }
}
