#if os(macOS)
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
