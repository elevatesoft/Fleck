import FleckCore
import Foundation

enum FiledCaptureWording {
  static func finalText(_ text: String, request: NoteCleanupRequest, heard: String? = nil) -> String {
    let heard = heard ?? request.dictatedText
    var result = text
    var required = request.protectedForms
    if let title = request.destinationTitle, title.caseInsensitiveCompare("Inbox") != .orderedSame,
      OpeningProof.filedPayload(heard, title: title) != nil,
      let payload = OpeningProof.filedPayload(text, title: title), payload != text
    {
      if OpeningProof.filedPayload(request.rawText, title: title) != nil {
        var removed: [String] = []
        let protectedBody = request.protectedForms.filter { form in
          guard !form.isEmpty,
            PersonalDictionaryResolver.cleanupPreserves(removed + [form.lowercased()], in: title.lowercased())
          else { return true }
          removed.append(form.lowercased())
          return false
        }
        required = protectedBody
      }
      let capitalized = payload.prefix(1).uppercased() + payload.dropFirst()
      if PersonalDictionaryResolver.cleanupPreserves(required, in: capitalized) {
        result = capitalized
      } else {
        required = request.protectedForms
      }
    }
    let unstuttered = collapseProvenStutters(result, heard: heard)
    return PersonalDictionaryResolver.cleanupPreserves(required, in: unstuttered) ? unstuttered : result
  }

  private struct Word {
    let key: String
    let range: Range<String.Index>
  }

  private struct StutterContext {
    let preceding: String?
    let following: String?
  }

  private static let words = try! NSRegularExpression(
    pattern: #"(?<![\p{L}\p{N}_'’-])\p{L}+(?![\p{L}\p{N}_'’-])"#)
  private static let fillers: Set<String> = ["um", "uh"]
  private static let keep: Set<String> = ["had", "that"]
  private static let quotes = try! NSRegularExpression(pattern: #"[\"“”«»‘`]|(?<!\p{L})['’]|['’](?!\p{L})"#)

  private static func collapseProvenStutters(_ text: String, heard: String) -> String {
    guard text.utf8.count <= 4096, heard.utf8.count <= 4096,
      quotes.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil,
      quotes.firstMatch(in: heard, range: NSRange(heard.startIndex..., in: heard)) == nil
    else { return text }
    let original = tokens(in: heard)
    guard original.count >= 3 else { return text }
    let natural = Set(zip(original, original.dropFirst()).compactMap { lhs, rhs in
      lhs.key == rhs.key ? lhs.key : nil
    })
    var repeats: [String: [StutterContext]] = [:]
    for i in 1..<(original.count - 1) where fillers.contains(original[i].key) {
      let lhs = original[i - 1], rhs = original[i + 1]
      guard lhs.key == rhs.key, !keep.contains(lhs.key), !fillers.contains(lhs.key), !natural.contains(lhs.key),
        adjoining(lhs, original[i], in: heard, comma: true),
        adjoining(original[i], rhs, in: heard, comma: true)
      else { continue }
      let preceding = i > 1 ? original[i - 2].key : nil
      let following = i + 2 < original.count ? original[i + 2].key : nil
      repeats[lhs.key, default: []].append(.init(preceding: preceding, following: following))
    }
    guard !repeats.isEmpty else { return text }
    let final = tokens(in: text)
    var doubled: [String: [(Range<String.Index>, Bool)]] = [:]
    for (i, pair) in zip(final, final.dropFirst()).enumerated() {
      let (lhs, rhs) = pair
      guard lhs.key == rhs.key, let evidence = repeats[lhs.key], evidence.count == 1,
        adjoining(lhs, rhs, in: text, comma: false)
      else { continue }
      let isSamePlace = (i > 0 && final[i - 1].key == evidence[0].preceding)
        || (i + 2 < final.count && final[i + 2].key == evidence[0].following)
        || (final.count == 2 && evidence[0].preceding == nil && evidence[0].following == nil)
      doubled[lhs.key, default: []].append((lhs.range.upperBound..<rhs.range.upperBound, isSamePlace))
    }
    var result = text
    for range in doubled.values.compactMap({ $0.count == 1 && $0[0].1 ? $0[0].0 : nil })
      .sorted(by: { $0.lowerBound > $1.lowerBound })
    {
      result.removeSubrange(range)
    }
    return result
  }

  private static func tokens(in text: String) -> [Word] {
    words.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
      guard let range = Range($0.range, in: text) else { return nil }
      return Word(key: text[range].lowercased(), range: range)
    }
  }

  private static func adjoining(_ lhs: Word, _ rhs: Word, in text: String, comma: Bool) -> Bool {
    let gap = text[lhs.range.upperBound..<rhs.range.lowerBound]
    return !gap.isEmpty && gap.allSatisfy { $0 == " " || $0 == "\t" || (comma && $0 == ",") }
  }
}
