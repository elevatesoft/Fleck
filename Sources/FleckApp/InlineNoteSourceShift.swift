#if os(macOS)
  import AppKit
  import FleckCore
  import Foundation

  enum InlineNoteSourceShift {
    static func isPlainLineShift(
      in storage: NSTextStorage, from directSource: String?
    ) -> Bool {
      let delta = storage.changeInLength
      let edit = storage.editedRange
      guard let directSource, delta == 1 || delta == -1, edit.length == max(delta, 0)
      else { return false }
      let old = directSource as NSString
      let new = storage.string as NSString
      let location = edit.location
      guard location < min(old.length, new.length), new.length - old.length == delta
      else { return false }
      return NoteMarkdownTable.rebaseBlocks(
        [], from: directSource, to: storage.string,
        oldEdit: NSRange(location: location, length: max(-delta, 0)), newEdit: edit
      ) != nil
    }
  }
#endif
