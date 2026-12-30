import Foundation

enum LongDictationHesitations {
  private static let sound = #"(?:[uU](?:m+|h+)|[eE]rm+)"#
  private static let protectedWord = try! NSRegularExpression(
    pattern: #"(?<![\p{L}\p{M}\p{N}_])\#(sound)(?![\p{L}\p{M}\p{N}_])"#,
    options: .caseInsensitive
  )
  private static let literal = try! NSRegularExpression(
    pattern: #"(?m)["“”‘«»`]|(?<![\p{L}\p{M}\p{N}])['’]|^(?: {4}|\t|[ \t]*(?:~~~|#{1,6}[ \t]))"#
  )
  private static let aside = try! NSRegularExpression(
    pattern: #",[ \t]*(?:um+|uh+|erm+)(?:[ \t]*,[ \t]*(?:um+|uh+|erm+))*[ \t]*(?=,|[.!?](?:\s|\z))"#
  )
  private static let opening = try! NSRegularExpression(
    pattern: #"(\A[ \t]*|(?<=[.!?])[ \t]+|(?<=\n)[ \t]*)(?:\#(sound)(?:[,.!?](?:[ \t]+|(?=\r?\n|\z))))+(?=[\p{L}\p{N}]|\r?\n|\z)([\p{L}\p{M}\p{N}_'’-]*)"#
  )

  static func clean(_ text: String, protectedForms: [String], destinationTitle: String?) -> String {
    func contains(_ pattern: NSRegularExpression, in value: String) -> Bool {
      pattern.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }
    let protected = protectedForms + [destinationTitle].compactMap { $0 }
    guard !contains(literal, in: text),
          !protected.contains(where: { contains(protectedWord, in: $0) }) else { return text }

    let source = text as NSString
    let range = NSRange(location: 0, length: source.length)
    let opened = NSMutableString(string: text)
    for match in opening.matches(in: text, range: range).reversed() {
      let word = source.substring(with: match.range(at: 2))
      let prefix = word.isEmpty ? "" : source.substring(with: match.range(at: 1))
      let next = word.prefix(1).uppercased() + word.dropFirst()
      let protectsWord = word.dropFirst().contains(where: \.isUppercase) || protected.contains { form in
        form.split(whereSeparator: \.isWhitespace).contains { String($0).caseInsensitiveCompare(word) == .orderedSame }
      }
      opened.replaceCharacters(in: match.range, with: prefix + (protectsWord ? word : next))
    }
    let openedText = opened as String
    let cleaned = aside.stringByReplacingMatches(
      in: openedText, range: NSRange(openedText.startIndex..., in: openedText), withTemplate: ""
    )
    guard cleaned != text, cleaned.contains(where: { $0.isLetter || $0.isNumber }) else { return text }
    return cleaned
  }
}
