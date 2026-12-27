import Foundation

/// One readable line from a note, for lists that preview it.
public enum NotePreview {
  static let leadingLength = 24

  /// Reads only the part of the note it shows. With a location, the text there stays near the start.
  public static func text(
    of body: String, title: String, around location: Int? = nil, limit: Int = 160
  ) -> String {
    let source = body as NSString
    let target = min(max(0, location ?? 0), source.length)
    var start = 0
    if target > 0 {
      let line = source.lineRange(for: NSRange(location: target, length: 0)).location
      start = target - line > 400 ? target - 200 : line
      if start == line, target - line < leadingLength, line > 0 {
        start = source.lineRange(for: NSRange(location: line - 1, length: 0)).location
        if line - start > 400 { start = line }
      }
      if start < source.length {
        start = source.rangeOfComposedCharacterSequence(at: start).location
      }
    }
    var end = min(source.length, target + limit * 4)
    if end < source.length { end = source.rangeOfComposedCharacterSequence(at: end).location }

    let isLineStart = start == 0 || Character(UnicodeScalar(source.character(at: start - 1)) ?? " ").isNewline
    let before = source.substring(with: NSRange(location: start, length: target - start))
    var after = source.substring(with: NSRange(location: target, length: max(0, end - target)))
    if end < source.length, let cut = after.range(of: "](fleck:", options: .backwards),
      !after[cut.upperBound...].contains(")"), let open = after[..<cut.lowerBound].lastIndex(of: "[")
    {
      after = String(after[..<open])
    }
    var lines = (before + after).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      .enumerated().map { clean($0.element, isLineStart: $0.offset > 0 || isLineStart) }
    let targetLine = before.count(where: \.isNewline)
    var offset = lines[..<targetLine].reduce(0) { $0 + ($1.isEmpty ? 0 : $1.count + 1) }
    let partial = before.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last ?? ""
    offset += clean(partial, isLineStart: targetLine > 0 || isLineStart, trimsEnd: false).count

    if start == 0, let first = lines.firstIndex(where: { !$0.isEmpty }),
      lines[first].compare(
        title.trimmingCharacters(in: .whitespacesAndNewlines), options: .caseInsensitive
      ) == .orderedSame,
      first < targetLine || location == nil || targetLine == first && lines.count > first + 1
    {
      offset = max(0, offset - lines[first].count - 1)
      lines[first] = ""
    }
    let characters = Array(lines.filter { !$0.isEmpty }.joined(separator: " "))
    var lower = offset > leadingLength * 2 ? min(offset - leadingLength, characters.count) : 0
    if lower > 0, let space = characters[lower...].prefix(leadingLength).firstIndex(of: " ") {
      lower = space + 1
    }
    let upper = min(characters.count, lower + limit)
    let isCutBefore = lower > 0 || start > 0
    let isCutAfter = upper < characters.count || end < source.length
    return (isCutBefore ? "…" : "") + String(characters[lower..<upper]) + (isCutAfter ? "…" : "")
  }

  private static func clean(
    _ line: Substring, isLineStart: Bool, trimsEnd: Bool = true
  ) -> String {
    var rest = line
    if isLineStart {
      rest = rest.drop(while: \.isWhitespace)
      while rest.first == ">" { rest = rest.dropFirst().drop(while: \.isWhitespace) }
      let heading = rest.prefix(while: { $0 == "#" }).count
      if (1...6).contains(heading), rest.dropFirst(heading).first.map(\.isWhitespace) ?? true {
        rest = rest.dropFirst(heading)
      } else if let mark = rest.first, "-*+".contains(mark),
        rest.dropFirst().first.map(\.isWhitespace) ?? true
      {
        rest = rest.dropFirst().drop(while: \.isWhitespace)
        for box in ["[ ]", "[x]", "[X]"] where rest.hasPrefix(box) { rest = rest.dropFirst(3) }
      }
      rest = rest.drop(while: \.isWhitespace)
    }
    var text = String(rest)
    if text.contains("](fleck://note/") {
      var links = NoteLinkParser.links(in: text)
      while let link = links.popLast() {
        text = (text as NSString).replacingCharacters(in: link.range, with: link.label)
      }
      if !isLineStart, let cut = text.range(of: "](fleck://note/"),
        let close = text[cut.upperBound...].firstIndex(of: ")")
      {
        text.removeSubrange(cut.lowerBound...close)
      }
    }
    text.removeAll { $0 == "`" }
    var words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    if !trimsEnd, text.last?.isWhitespace == true, !words.isEmpty { words += " " }
    return words
  }
}
