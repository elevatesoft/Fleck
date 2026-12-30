import Foundation

/// Hold-only checks that run before any filing. A match keeps the whole capture in Inbox.
enum SpokenHoldGuards {
  private static let clauseStart = #"(?:^|[.!?;,\u2014\u2013-])\s*(?:(?:oh|um|uh|er|so|well|okay|ok|actually|no|and|but)[,]?\s+)*"#
  private static let clauseEnd = #"(?=\s*(?:$|[.!?;:,\u2014\u2013]))"#

  /// The speaker called off the note itself. Cancelling a thing the note is about never matches.
  private static let cancellations = [
    // "I do not need a note for this"
    #"\bi (?:do not|don't|will not|won't) (?:need|want) (?:a |any )?(?:note|record) (?:for|of|about|on) (?:this|that|it)"# + clauseEnd,
    // "I will not record it here"
    #"\bi(?: will not| won't| am not going to|'m not going to| do not need to| don't need to| do not want to| don't want to) (?:record|save|file|log|note) (?:this|that|it)(?: one)?(?: down)? (?:here|anywhere|as a note|in (?:my )?notes)"# + clauseEnd,
    // "Don't save this."
    clauseStart + #"(?:please )?(?:don't|do not) (?:record|save|file|log|note) this(?: note| one| recording)?(?: down| here| anywhere| after all)?"# + clauseEnd,
    // "Cancel this note."
    clauseStart + #"(?:please )?(?:cancel|delete|discard|scrap|forget|ignore|disregard) (?:this|that) (?:note|recording|dictation|capture)"# + clauseEnd,
    // "..., scratch that." as the last words
    clauseStart + #"(?:scratch that|scrap that|forget that|disregard that|forget it|never ?mind(?: that| this)?)\s*[.!]*$"#,
  ].map { try! NSRegularExpression(pattern: $0) }

  static func cancelsCapture(_ text: String) -> Bool {
    let flat = flattened(text)
    return cancellations.contains { $0.firstMatch(in: flat, range: NSRange(flat.startIndex..., in: flat)) != nil }
  }

  private static func flattened(_ text: String) -> String {
    text.precomposedStringWithCompatibilityMapping.lowercased()
      .replacingOccurrences(of: "\u{2019}", with: "'")
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }
}
