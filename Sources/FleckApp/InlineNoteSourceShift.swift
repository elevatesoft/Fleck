#if os(macOS)
  import AppKit
  import Foundation

  enum InlineNoteSourceShift {
    static func isPlainWordCharacterShift(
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
      func isWordCharacter(_ code: UInt16) -> Bool {
        switch code {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: true
        default: false
        }
      }
      let changed = delta == 1 ? new : old
      if location == 0 {
        guard location + 1 < changed.length,
          isWordCharacter(changed.character(at: location)),
          isWordCharacter(changed.character(at: location + 1))
        else { return false }
      } else {
        guard isWordCharacter(changed.character(at: location - 1)),
          isWordCharacter(changed.character(at: location))
        else { return false }
      }
      func inertLineStart(in text: NSString) -> Int? {
        var start = 0
        var end = 0
        text.getLineStart(
          &start, end: nil, contentsEnd: &end, for: NSRange(location: location, length: 0)
        )
        guard (start < location || (start == 0 && location == 0)), location < end,
          end - start <= 1024
        else { return nil }
        for index in start..<end {
          switch text.character(at: index) {
          case 0x20...0x3B, 0x3D, 0x3F...0x5F, 0x61...0x7B, 0x7D: continue
          default: return nil
          }
        }
        return start
      }
      guard let lineStart = inertLineStart(in: old) else { return false }
      return lineStart == inertLineStart(in: new)
    }
  }
#endif
