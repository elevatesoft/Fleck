#if os(macOS)
  import AppKit
  import FleckCore
  import Foundation

  func inlineSourceBytesMatch(_ lhs: String, _ rhs: String) -> Bool {
    var lhs = lhs
    var rhs = rhs
    return lhs.withUTF8 { left in
      rhs.withUTF8 { right in
        guard left.count == right.count else { return false }
        guard let a = left.baseAddress, let b = right.baseAddress else { return left.isEmpty }
        return a == b || memcmp(a, b, left.count) == 0
      }
    }
  }

  @MainActor
  final class InlineNoteDataIndex {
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
      guard location > 0, location < min(old.length, new.length), new.length - old.length == delta
      else { return false }
      func isWordCharacter(_ code: UInt16) -> Bool {
        switch code {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: true
        default: false
        }
      }
      let changed = delta == 1 ? new : old
      guard isWordCharacter(changed.character(at: location - 1)),
        isWordCharacter(changed.character(at: location))
      else { return false }
      func inertLineStart(in text: NSString) -> Int? {
        var start = 0
        var end = 0
        text.getLineStart(&start, end: nil, contentsEnd: &end,
          for: NSRange(location: location, length: 0))
        guard start < location, location < end, end - start <= 400 else { return nil }
        for index in start..<end {
          switch text.character(at: index) {
          case 0x20...0x3B, 0x3D, 0x3F...0x5F, 0x61...0x7B, 0x7D: continue
          default: return nil
          }
        }
        return start
      }
      guard let before = inertLineStart(in: old) else { return false }
      return before == inertLineStart(in: new)
    }

    struct ParsedSource {
      let source: String
      let blocks: [NoteMarkdownTable.Block]

      init(_ source: String) {
        self.source = source
        blocks = NoteMarkdownTable.blocks(in: source)
      }
    }

    private var source: String?
    private var parsed: [NoteMarkdownTable.Block] = []
    private var lastChange: (previous: String, current: String, result: SourceChange)?
    private var validatedEdit: ParsedSource?

    func applyingValidatedEdit(_ candidate: ParsedSource, _ apply: () -> Bool) -> Bool {
      let previous = validatedEdit
      validatedEdit = candidate
      defer { validatedEdit = previous }
      return apply()
    }

    func blocks(in source: String) -> [NoteMarkdownTable.Block] {
      if let previous = self.source, inlineSourceBytesMatch(previous, source) {
        return parsed
      }
      if let validatedEdit, inlineSourceBytesMatch(validatedEdit.source, source) {
        parsed = validatedEdit.blocks
      } else if let previous = self.source, let lastChange,
        inlineSourceBytesMatch(lastChange.previous, previous),
        inlineSourceBytesMatch(lastChange.current, source),
        let shifted = lastChange.result.rebaseBlocks(parsed, from: previous, to: source)
      {
        parsed = shifted
      } else {
        parsed = NoteMarkdownTable.blocks(in: source)
      }
      self.source = source
      return parsed
    }

    func change(from previous: String, to current: String) -> SourceChange {
      if let lastChange,
        inlineSourceBytesMatch(lastChange.previous, previous),
        inlineSourceBytesMatch(lastChange.current, current)
      {
        return lastChange.result
      }
      let result = SourceChange(previous: previous, current: current)
      lastChange = (previous, current, result)
      return result
    }

    struct SourceChange {
      let prefix: Int
      let previousSuffix: Int
      let currentSuffix: Int

      init(previous: String, current: String) {
        let old = previous.utf16
        let new = current.utf16
        let oldCount = old.count
        let newCount = new.count
        prefix = zip(old, new).prefix(while: { $0 == $1 }).count
        let sharedSuffix = zip(old.reversed(), new.reversed())
          .prefix(min(oldCount, newCount) - prefix).prefix(while: { $0 == $1 }).count
        previousSuffix = oldCount - sharedSuffix
        currentSuffix = newCount - sharedSuffix
      }

      func rebaseBlocks(
        _ blocks: [NoteMarkdownTable.Block], from previous: String, to current: String
      ) -> [NoteMarkdownTable.Block]? {
        NoteMarkdownTable.rebaseBlocks(
          blocks, from: previous, to: current,
          oldEdit: NSRange(location: prefix, length: previousSuffix - prefix),
          newEdit: NSRange(location: prefix, length: currentSuffix - prefix))
      }

      func previousStart(of range: NSRange) -> Int? {
        if NSMaxRange(range) <= prefix { return range.location }
        if range.location >= currentSuffix {
          return previousSuffix + range.location - currentSuffix
        }
        return nil
      }

      func remapMarkdownAnchor(_ location: Int) -> Int? {
        if location >= previousSuffix { return currentSuffix + location - previousSuffix }
        return location <= prefix ? location : nil
      }
    }
  }
#endif
