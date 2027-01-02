import FleckFiling
import Foundation
import NaturalLanguage

/// A note title spoken in full at the start of a capture, proven across the cleaned and recognized views.
struct VerifiedOpening: Equatable, Sendable {
  let noteID: UUID
  let title: String
  let templateTitle: Bool
  let guardsPass: Bool
  /// Every proof view has punctuation after the title, which the shipping title override already covers.
  let delimited: Bool
  let localRepair: Bool
  let repairedSinglePayload: Bool
  let directOrder: Bool
  let directSinglePayload: Bool
  let heardForCheck: String?
  let transcriptForStrayCheck: String?
}

/// The opening proof for one capture. A unique same opening in both views is either verified or blocked;
/// a bare template prefix is held; anything else is left to the existing route.
enum OpeningProof {
  struct Opening: Equatable {
    let noteID: UUID
    let title: String
    let delimited: Bool
  }

  enum Resolution: Equatable {
    case verified(VerifiedOpening)
    case templateHold(noteID: UUID, title: String)
    case ambiguousPrefix
    case separateTask
    case none
  }

  private enum Extracted {
    case opening(Opening)
    case templatePrefix(Opening)
    case ambiguous
    case none
  }

  static func resolve(
    transcript: String, heard: String, trusted: String?, candidates: [DictationRoutingCandidate], inboxID: UUID?,
    punctuatedOnly: Bool = false
  ) -> Resolution {
    let recognized = trusted ?? heard
    let proofViews = punctuatedOnly ? unique([transcript, heard, trusted]) : unique([transcript, recognized])
    let extracted = proofViews.map {
      extract($0, candidates: candidates, inboxID: inboxID, punctuatedOnly: punctuatedOnly)
    }
    if extracted.contains(where: { value in
      if case .ambiguous = value { return true }
      return false
    }) {
      return .ambiguousPrefix
    }
    let openings: [Opening] = extracted.compactMap { value -> Opening? in
      switch value {
      case .opening(let opening), .templatePrefix(let opening): return opening
      case .ambiguous, .none: return nil
      }
    }
    guard openings.count == proofViews.count, let first = openings.first,
      openings.allSatisfy({ $0.noteID == first.noteID })
    else { return .none }
    let guards = unique([transcript, heard, trusted])
    if guards.contains(where: {
      let original = bodyAfterOpening($0, title: first.title, punctuatedOnly: punctuatedOnly)
      let body = punctuatedOnly ? (repairForGuards(original) ?? original) : original
      let range = NSRange(body.startIndex..., in: body)
      return temporalRestart.firstMatch(in: body, range: range) != nil
        || redirect.firstMatch(in: body, range: range) != nil
    }) {
      return .separateTask
    }
    if extracted.allSatisfy({ value in
      if case .templatePrefix = value { return true }
      return false
    }) {
      return .templateHold(noteID: first.noteID, title: first.title)
    }
    let guardsPass = evaluateGuards(
      guards, proofViews: proofViews, noteID: first.noteID, title: first.title,
      candidates: candidates, inboxID: inboxID, punctuatedOnly: punctuatedOnly)
    let localRepair = punctuatedOnly && guards.contains {
      repairForGuards(bodyAfterOpening($0, title: first.title, punctuatedOnly: true)) != nil
    }
    let repairedSinglePayload = localRepair && proofViews.allSatisfy {
      let body = bodyAfterOpening($0, title: first.title, punctuatedOnly: true)
      let payload = repairForGuards(body, separator: " ") ?? body
      return SecondTopicCheck.pieces(payload).count == 1
    }
    let directOrder = punctuatedOnly && proofViews.allSatisfy { isDirectOrder($0, title: first.title) }
    let directSinglePayload = directOrder && proofViews.allSatisfy {
      let body = bodyAfterOpening($0, title: first.title, punctuatedOnly: true)
      let range = NSRange(body.startIndex..., in: body)
      let payload = listContext.stringByReplacingMatches(in: body, range: range, withTemplate: "")
      return !payload.isEmpty && SecondTopicCheck.pieces(payload).count <= 1
    }
    return .verified(VerifiedOpening(
      noteID: first.noteID, title: first.title, templateTitle: isTemplateTitle(first.title),
      guardsPass: guardsPass,
      delimited: openings.allSatisfy(\.delimited),
      localRepair: localRepair,
      repairedSinglePayload: repairedSinglePayload,
      directOrder: directOrder,
      directSinglePayload: directSinglePayload,
      heardForCheck: punctuatedOnly ? (
        (directSinglePayload ? removingListContextForCheck(heard, title: first.title) : nil)
          ?? commaForOpeningPeriod(heard, title: first.title)
      ) : nil,
      transcriptForStrayCheck: punctuatedOnly ? (
        joiningRepair(transcript, title: first.title) ?? commaForOpeningPeriod(transcript, title: first.title)
      ) : nil))
  }

  /// The wording alone, with no guard applied and punctuated openings included: both views open with one
  /// note's full title. `delimited` is set when every view has punctuation after it.
  static func lexicalScope(
    transcript: String, recognized: String, candidates: [DictationRoutingCandidate], inboxID: UUID?
  ) -> Opening? {
    let proofViews = unique([transcript, recognized])
    let openings = proofViews.compactMap { view -> Opening? in
      switch extract(view, candidates: candidates, inboxID: inboxID) {
      case .opening(let opening), .templatePrefix(let opening): return opening
      case .ambiguous, .none: return nil
      }
    }
    guard openings.count == proofViews.count, let first = openings.first,
      openings.allSatisfy({ $0.noteID == first.noteID })
    else { return nil }
    return Opening(noteID: first.noteID, title: first.title, delimited: openings.allSatisfy(\.delimited))
  }

  static func isTemplateTitle(_ title: String) -> Bool {
    let words = SecondTopicCheck.titleWords(title)
    guard let first = words.first else { return false }
    if ["next", "last", "this"].contains(first), words.count == 2, timeWords.contains(words[1]) {
      return true
    }
    if relativeDays.contains(first), words.count == 2, dayparts.contains(words[1]) { return true }
    if words.count >= 2, first == "to", imperativeVerbs.contains(words[1]) { return true }
    if words.count >= 3, words[0] == "by", words[1] == "the", words[2] == "way" { return true }
    if words.count >= 2, words[0] == "for", words[1] == "now" { return true }
    return false
  }

  static func longNamedOpening(
    transcript: String, heard: String, candidates: [DictationRoutingCandidate], inboxID: UUID?
  ) -> (opening: Opening, sample: String)? {
    let minimumWords = 60
    guard heard.split(maxSplits: minimumWords - 1, whereSeparator: \.isWhitespace).count == minimumWords
    else { return nil }
    let views = unique([transcript, heard])
    let matches = views.compactMap { text -> Opening? in
      guard case .opening(let opening) = extract(
        text, candidates: candidates, inboxID: inboxID, punctuatedOnly: true),
        !isTemplateTitle(opening.title)
      else { return nil }
      return opening
    }
    guard matches.count == views.count, let opening = matches.first,
      matches.allSatisfy({ $0.noteID == opening.noteID })
    else { return nil }
    let destination = SecondTopicCheck.titleWords(opening.title)
    let others = candidates.filter { $0.destination.noteID != opening.noteID && $0.destination.noteID != inboxID }
    let otherTitles = others.map { SecondTopicCheck.titleWords($0.destination.title) }
    let singleNames = Set(otherTitles.filter { $0.count == 1 }.compactMap(\.first))
    let multiNames = otherTitles.filter { $0.count != 1 }
    for text in views {
      let body = bodyAfterOpening(text, title: opening.title, punctuatedOnly: true)
      let routingBody = datedSelfEdit.stringByReplacingMatches(
        in: body, range: NSRange(body.startIndex..., in: body), withTemplate: ". ")
      let range = NSRange(routingBody.startIndex..., in: routingBody)
      guard !SpokenHoldGuards.cancelsCapture(text),
        !SecondTopicCheck.namesAnother(SecondTopicCheck.titleWords(text), destination: destination, others: multiNames),
        !namesSingleRival(in: body, titles: singleNames),
        redirect.firstMatch(in: routingBody, range: range) == nil,
        temporalRestart.firstMatch(in: routingBody, range: range) == nil,
        longFilingDirective.firstMatch(in: routingBody, range: range) == nil
      else { return nil }
    }
    let spokenBody = bodyAfterOpening(heard, title: opening.title, punctuatedOnly: true)
    let front = String(spokenBody.prefix(320))
    guard let sample = SecondTopicCheck.pieces(front).first, SecondTopicCheck.titleWords(sample).count >= 3
    else { return nil }
    if destination.count == 1, LeadInNameResolver.terms(sample).count < 3 { return nil }
    return (opening, sample)
  }

  private static let datedSelfEdit = try! NSRegularExpression(
    pattern: #"[.!?;,]\s+(?:no[,\s]+wait|actually[,\s]+no|scratch that)[.!?;,]\s+(?=(?:it (?:was|is|will be) )?(?:the )?(?:\d|(?:january|february|march|april|may|june|july|august|september|october|november|december)\b))"#)
  private static let longFilingDirective: NSRegularExpression = {
    let optOut = #"inbox|never ?mind|let me start over|switching topics|switch (?:the )?topic|one more thing"#
    let cancel = #"(?:don'?t|do not|never|no need to) (?:file|save|log|record|write) (?:this|that|it)|keep (?:this|that|it) out of (?:my |the )?notes?"#
    let command = #"(?:put|file|save|log|record|move|write|append|add) (?:it |this |that )?(?:in|into|under|to) (?:the |my )?[\p{L}\p{N}'-]+"#
    let note = #"(?:the|my) [\p{L}\p{N} -]{1,45} (?:note|notebook)"#
    let newTask = #"(?:[.!?]\s+|[,;]\s*(?:and\s+)?)(?:for|to) [\p{L}\p{N}'-]+(?:\s+[\p{L}\p{N}'-]+){0,4},?\s+(?:add|put|file|move|save|log|order|buy|schedule|check|confirm)\b"#
    return try! NSRegularExpression(pattern: #"\b(?:"# + [optOut, cancel, command, note].joined(separator: "|") + #")\b|"# + newTask)
  }()
  private static let secondSingleHeading = try! NSRegularExpression(
    pattern: #"(?:^|[.!?;,]\s+)(?:(?:and|also|then|so|um|uh)[, ]+)*(?:(for|in|under|to) )?(?:(?:the|my) )?([\p{L}\p{N}'-]+)(?=\s|[,:—–.!?]|$)"#)

  private static func namesSingleRival(in body: String, titles: Set<String>) -> Bool {
    guard !titles.isEmpty else { return false }
    return secondSingleHeading.matches(in: body, range: NSRange(body.startIndex..., in: body)).contains { match in
      guard let name = Range(match.range(at: 2), in: body),
        let word = SecondTopicCheck.titleWords(String(body[name])).first, titles.contains(word)
      else { return false }
      let tail = body[name.upperBound...].drop(while: \.isWhitespace)
      if let first = tail.first, ",:—–.!?".contains(first) { return true }
      guard match.range(at: 1).location != NSNotFound
      else { return false }
      return SecondTopicCheck.titleWords(String(tail)).first.map { imperativeVerbs.contains($0) } == true
    }
  }

  static func structuralNoSplit(_ text: String, title: String) -> Bool {
    let pieces = SecondTopicCheck.pieces(text)
    guard pieces.count > 1 else { return true }
    guard pieces.count == 2, let last = pieces.last else { return false }
    let cleaned = clearingNeutralFillers(last)
    return SecondTopicCheck.isCorrection(cleaned, filingTo: title)
      && !SecondTopicCheck.isCorrection(cleaned, filingTo: title, allowingSameAttribute: true)
  }

  static func clearingNeutralFillers(_ text: String) -> String {
    text.replacingOccurrences(
      of: #"\bbe(?:[ ,]+(?:uh|um|er))+(?:[ ,]+)(?=the same\b)"#,
      with: "be ", options: [.regularExpression, .caseInsensitive])
  }

  static func excusesSameAttribute(_ text: String, filingTo title: String) -> Bool {
    SecondTopicCheck.isCorrection(clearingNeutralFillers(text), filingTo: title)
  }

  private static func unique(_ texts: [String?]) -> [String] {
    var seen = Set<String>()
    var out: [String] = []
    for text in texts.compactMap({ $0 }) where seen.insert(text).inserted { out.append(text) }
    return out
  }

  private static func normalized(_ value: String) -> String {
    value.precomposedStringWithCanonicalMapping.lowercased()
      .replacingOccurrences(of: "’", with: "'")
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  private static let leadingFillers = try! NSRegularExpression(pattern: "^" + OpeningCommand.leadInFillers)
  private static let literalFillers = OpeningCommand.leadInFillers
    + #"(?:ah(?![\p{L}\p{N}_])[^\p{L}\p{N}_]*"# + OpeningCommand.leadInFillers + ")*"
  private static let literalLeadingFillers = try! NSRegularExpression(pattern: "^" + literalFillers)

  private static func stripLeadingFillers(_ text: String, punctuatedOnly: Bool) -> String {
    let ns = text as NSString
    let pattern = punctuatedOnly ? literalLeadingFillers : leadingFillers
    guard let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length))
    else { return text }
    return ns.substring(from: match.range.length)
  }

  private static let openingPrefix: NSRegularExpression = {
    let pattern = "^" + OpeningCommand.leadInFillers
      + "(?:" + OpeningCommand.forms + #"|for|in|add to)\s+(?:(?:the|my)\s+)?"#
    return try! NSRegularExpression(pattern: pattern)
  }()
  private static let literalOpeningPrefix = try! NSRegularExpression(
    pattern: "^" + literalFillers + "(?:" + OpeningCommand.forms + #"|for|in|add to|add the)\s+(?:(?:the|my)\s+)?"#)
  private static let directOpening = try! NSRegularExpression(pattern: "^" + literalFillers + #"add to\s+"#)
  private static let listContext = try! NSRegularExpression(pattern: #"^on the (?:[\p{L}'-]+ ){1,3}list,\s+"#)

  private static func isDirectOrder(_ text: String, title: String) -> Bool {
    let raw = normalized(text) as NSString
    guard let prefix = directOpening.firstMatch(in: raw as String, range: NSRange(location: 0, length: raw.length))
    else { return false }
    let rest = raw.substring(from: prefix.range.length)
    let head = normalized(title)
    return [head, "the " + head, "my " + head].contains {
      rest.hasPrefix($0) && rest.dropFirst($0.count).first.map { ",:.".contains($0) } == true
    }
  }

  private static func extract(
    _ text: String, candidates: [DictationRoutingCandidate], inboxID: UUID?, punctuatedOnly: Bool = false
  ) -> Extracted {
    let raw = normalized(text)
    switch matchTitle(raw, candidates: candidates, inboxID: inboxID, punctuatedOnly: punctuatedOnly) {
    case .match(let candidate, let body, let clearSeparator):
      return result((candidate: candidate, body: body, clearSeparator: clearSeparator), explicitIntroducer: false)
    case .ambiguous: return .ambiguous
    case .none: break
    }
    let stripped = stripLeadingFillers(raw, punctuatedOnly: punctuatedOnly)
    if stripped != raw {
      switch matchTitle(stripped, candidates: candidates, inboxID: inboxID, punctuatedOnly: punctuatedOnly) {
      case .match(let candidate, let body, let clearSeparator):
        return result((candidate: candidate, body: body, clearSeparator: clearSeparator), explicitIntroducer: false)
      case .ambiguous: return .ambiguous
      case .none: break
      }
    }
    let ns = raw as NSString
    let pattern = punctuatedOnly ? literalOpeningPrefix : openingPrefix
    if let prefix = pattern.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) {
      let rest = ns.substring(from: prefix.range.length)
      switch matchTitle(rest, candidates: candidates, inboxID: inboxID, punctuatedOnly: punctuatedOnly) {
      case .match(let candidate, let body, let clearSeparator):
        return result((candidate: candidate, body: body, clearSeparator: clearSeparator), explicitIntroducer: true)
      case .ambiguous: return .ambiguous
      case .none: break
      }
    }
    return .none
  }

  private static func result(
    _ match: (candidate: DictationRoutingCandidate, body: String, clearSeparator: Bool), explicitIntroducer: Bool
  ) -> Extracted {
    let title = match.candidate.destination.title
    let opening = Opening(
      noteID: match.candidate.destination.noteID, title: title, delimited: match.clearSeparator)
    if isTemplateTitle(title), !explicitIntroducer, !match.clearSeparator { return .templatePrefix(opening) }
    return .opening(opening)
  }

  private enum TitleMatch {
    case match(candidate: DictationRoutingCandidate, body: String, clearSeparator: Bool)
    case ambiguous
    case none
  }

  private static func matchTitle(
    _ text: String, candidates: [DictationRoutingCandidate], inboxID: UUID?, punctuatedOnly: Bool,
    minimumWords: Int? = nil
  ) -> TitleMatch {
    let available = candidates.filter {
      $0.destination.noteID != inboxID && normalized($0.destination.title) != "inbox"
    }
    var matches: [(candidate: DictationRoutingCandidate, body: String, clearSeparator: Bool, words: Int)] = []
    for candidate in available {
      let head = normalized(candidate.destination.title)
      guard text.hasPrefix(head) else { continue }
      let words = SecondTopicCheck.titleWords(candidate.destination.title)
      guard words.count >= (minimumWords ?? (punctuatedOnly ? 1 : 2)) else { continue }
      let rest = text.dropFirst(head.count)
      guard let delimiter = rest.first, !punctuatedOnly || ",:.".contains(delimiter) else { continue }
      let clear: Bool
      var index = rest.index(after: rest.startIndex)
      if delimiter.isWhitespace {
        clear = false
      } else if ",:—–-".contains(delimiter) || (punctuatedOnly && delimiter == ".") {
        clear = true
        if delimiter == ".", (index == rest.endIndex || !rest[index].isWhitespace) { continue }
        while index < rest.endIndex, rest[index].isWhitespace { index = rest.index(after: index) }
      } else {
        continue
      }
      let body = String(rest[index...]).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !body.isEmpty, let first = body.first, !",.:;!?—–-".contains(first) else { continue }
      matches.append((candidate: candidate, body: body, clearSeparator: clear, words: words.count))
    }
    guard let longest = matches.map({ $0.words }).max() else { return .none }
    let best = matches.filter { $0.words == longest }
    guard best.count == 1 else { return .ambiguous }
    if matches.count > 1, !best[0].clearSeparator { return .ambiguous }
    return .match(candidate: best[0].candidate, body: best[0].body, clearSeparator: best[0].clearSeparator)
  }

  private static func evaluateGuards(
    _ guards: [String], proofViews: [String], noteID: UUID, title: String,
    candidates: [DictationRoutingCandidate], inboxID: UUID?, punctuatedOnly: Bool
  ) -> Bool {
    let available = candidates.filter {
      $0.destination.noteID != inboxID && normalized($0.destination.title) != "inbox"
    }
    let words = SecondTopicCheck.titleWords(title)
    let others = available.filter { $0.destination.noteID != noteID }
    let otherTitles = others.map { SecondTopicCheck.titleWords($0.destination.title) }
    let literalClock = !punctuatedOnly && words.count >= 2 && guards.allSatisfy { text in
      guard case .opening(let match) = extract(text, candidates: candidates, inboxID: inboxID),
        match.noteID == noteID, !match.delimited
      else { return false }
      return hasClockInOpeningPayload(text, title: title)
    }
    for guardText in guards {
      let body = bodyAfterOpening(guardText, title: title, punctuatedOnly: punctuatedOnly)
      let repaired = punctuatedOnly ? repairForGuards(body) : nil
      let guardBody = repaired ?? body
      let correctionView = repaired ?? guardText
      let normalizedView = literalClock ? normalized(correctionView) : correctionView
      let correctionText = literalClock ? clockPlaceContrast.stringByReplacingMatches(
        in: normalizedView, range: NSRange(normalizedView.startIndex..., in: normalizedView), withTemplate: "$1, $2")
        : correctionView
      guard !SpokenHoldGuards.cancelsCapture(guardText),
        !verifiedOpeningCorrection(correctionText, filingTo: title),
        !SecondTopicCheck.namesAnother(
          SecondTopicCheck.titleWords(guardText), destination: words, others: otherTitles),
        !FilingJudgeText.excluded(guardBody),
        secondOpening.firstMatch(in: guardBody, range: NSRange(guardBody.startIndex..., in: guardBody)) == nil,
        secondCommand.firstMatch(in: guardBody, range: NSRange(guardBody.startIndex..., in: guardBody)) == nil,
        !namesSiblingOutside(guardText, title: title, others: others.map(\.destination.title))
      else { return false }
    }
    return !proofViews.contains {
      let body = bodyAfterOpening($0, title: title, punctuatedOnly: punctuatedOnly)
      return leadInVeto(
        notes: available, text: $0, noteID: noteID, punctuatedOnly: punctuatedOnly,
        localRepair: punctuatedOnly && repairForGuards(body) != nil, literalClock: literalClock)
    }
  }

  private static let clockLead = try! NSRegularExpression(
    pattern: #"^at (?:1[0-2]|0?[1-9])(?::[0-5]\d)?(?: ?(?:am|pm))?(?=\s|[,.;!?]|$)"#)
  private static let clockInClause = try! NSRegularExpression(
    pattern: #"^[^.!?;]{1,75}\bat (?:1[0-2]|0?[1-9])(?::[0-5]\d)?(?: ?(?:am|pm))?(?=\s|[,.;!?]|$)"#)
  private static let clockPlaceContrast = try! NSRegularExpression(
    pattern: #"\b(at (?:the|a) [\p{L}-]+(?: [\p{L}-]+){0,2}) not ((?:the|an?) (?!(?:[\p{L}-]+ ){0,2}(?:note|list|folder|archive|inbox|page|notebook|project|section|board|tab)s?\b)[\p{L}-]+(?: [\p{L}-]+){0,2})(?=$|[.!?])"#)

  private static func hasClockInOpeningPayload(_ text: String, title: String) -> Bool {
    let body = bodyAfterOpening(text, title: title, punctuatedOnly: false)
    let raw = normalized(text)
    let range = NSRange(body.startIndex..., in: body)
    if clockLead.firstMatch(in: body, range: range) != nil { return true }
    return stripLeadingFillers(raw, punctuatedOnly: false).hasPrefix("for ")
      && clockInClause.firstMatch(in: body, range: range) != nil
  }

  private static func bodyAfterOpening(_ text: String, title: String, punctuatedOnly: Bool) -> String {
    let raw = normalized(text)
    let head = normalized(title)
    let separators = punctuatedOnly ? ",:.—–-" : ",:—–-"
    func afterTitle(_ value: String) -> String? {
      guard value.hasPrefix(head) else { return nil }
      let rest = value.dropFirst(head.count)
      guard let first = rest.first, first.isWhitespace || separators.contains(first) else { return nil }
      var index = rest.index(after: rest.startIndex)
      while index < rest.endIndex, rest[index].isWhitespace || separators.contains(rest[index]) {
        index = rest.index(after: index)
      }
      return String(rest[index...])
    }
    if let body = afterTitle(raw) { return body }
    let ns = raw as NSString
    let pattern = punctuatedOnly ? literalOpeningPrefix : openingPrefix
    if let prefix = pattern.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) {
      let rest = ns.substring(from: prefix.range.length)
      return afterTitle(rest) ?? rest
    }
    let stripped = stripLeadingFillers(raw, punctuatedOnly: punctuatedOnly)
    return afterTitle(stripped) ?? stripped
  }

  private static func commaForOpeningPeriod(_ text: String, title: String) -> String? {
    let raw = normalized(text)
    guard let period = raw.range(of: normalized(title) + "."),
      String(raw[period.upperBound...]).trimmingCharacters(in: .whitespaces)
        == bodyAfterOpening(text, title: title, punctuatedOnly: true)
    else { return nil }
    let dot = raw.index(before: period.upperBound)
    return String(raw[..<dot]) + "," + raw[period.upperBound...]
  }

  private static let repairCue = try! NSRegularExpression(
    pattern: #"[,;.!?]\s+(?:no(?:,\s*|\s+)wait|scratch that)\s*[,;:]\s+"#, options: [.caseInsensitive])
  private static let repairRedirect = try! NSRegularExpression(
    pattern: #"^(?:put|move|file|save|switch|log|send|record|cancel|discard|instead|that's|that is)\b|\binstead\s+(?:in|into|under|to|on|with|for)\b"#)

  static func needsLiteralCheck(_ text: String) -> Bool {
    let raw = normalized(text)
    let range = NSRange(raw.startIndex..., in: raw)
    return raw.dropLast().contains(".") || repairCue.firstMatch(in: raw, range: range) != nil
      || directOpening.firstMatch(in: raw, range: range) != nil
  }

  private static func joiningRepair(_ text: String, title: String) -> String? {
    let body = bodyAfterOpening(text, title: title, punctuatedOnly: true)
    let raw = normalized(text)
    guard raw.hasSuffix(body), let joined = repairForGuards(body, separator: " ") else { return nil }
    return String(raw.dropLast(body.count)) + joined
  }

  private static func removingListContextForCheck(_ text: String, title: String) -> String? {
    let body = bodyAfterOpening(text, title: title, punctuatedOnly: true)
    let raw = normalized(text)
    guard raw.hasSuffix(body),
      let match = listContext.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
      let prefix = Range(match.range, in: body)
    else { return nil }
    return String(raw.dropLast(body.count)) + body[prefix.upperBound...]
  }

  private static func repairForGuards(_ body: String, separator: String = ". ") -> String? {
    let range = NSRange(body.startIndex..., in: body)
    let matches = repairCue.matches(in: body, range: range)
    guard matches.count == 1, let cut = Range(matches[0].range, in: body) else { return nil }
    let before = String(body[..<cut.lowerBound])
    let after = String(body[cut.upperBound...])
    guard SecondTopicCheck.titleWords(before).count >= 2, !after.isEmpty,
      repairRedirect.firstMatch(in: after, range: NSRange(after.startIndex..., in: after)) == nil
    else { return nil }
    return before + separator + after
  }

  private static func verifiedOpeningCorrection(_ text: String, filingTo title: String) -> Bool {
    SecondTopicCheck.isCorrection(
      clearingNeutralFillers(text), filingTo: title, allowingSameAttribute: true)
  }

  private static func namesSiblingOutside(_ text: String, title: String, others: [String]) -> Bool {
    let spoken = normalized(text)
    guard let found = spoken.range(of: normalized(title)) else { return false }
    let mine = Set(LeadInNameResolver.tokens(title))
    let family = others.map { Set(LeadInNameResolver.tokens($0)) }.filter { !mine.isDisjoint(with: $0) }
    if !family.isEmpty {
      let said = Set(LeadInNameResolver.tokens(
        String(spoken[..<found.lowerBound]) + " " + String(spoken[found.upperBound...])))
      if family.contains(where: { !$0.subtracting(mine).isDisjoint(with: said) }) { return true }
    }
    let after = String(spoken[found.upperBound...])
    return qualifier.firstMatch(in: after, options: [.anchored],
      range: NSRange(location: 0, length: (after as NSString).length)) != nil
  }

  private static func leadInVeto(
    notes: [DictationRoutingCandidate], text: String, noteID: UUID, punctuatedOnly: Bool, localRepair: Bool,
    literalClock: Bool
  ) -> Bool {
    let leadIn = LeadInNameResolver.resolve(
      notes: notes.map {
        LeadInNameResolver.Note(
          id: $0.destination.noteID.uuidString, title: $0.destination.title, body: $0.semanticContext)
      }, text: text)
    switch leadIn.reason {
    case .secondNote: return !punctuatedOnly && !literalClock
    case .cancel, .revised: return !localRepair
    case .sound: return !punctuatedOnly || leadIn.id != noteID.uuidString
    case .hedged, .twoTitles, .twoCommands, .rival, .place, .trailing:
      return true
    default:
      return false
    }
  }

  private static let redirect: NSRegularExpression = {
    let capture = #"(?:(?:this|that|it)(?: (?:one|note|capture|entry|thought))?|the (?:last|whole) [\p{L}\p{N}_]+)"#
    let place = #"(?:in|into|under|inside|for|with|to(?! (?:show|prove|demonstrate)\b)|onto|here|there|elsewhere|somewhere(?: else)?)"#
    let filingVerb = #"(?:put|file|move|save|add|log|send|drop|stick|keep|switch|write)"#
    let assignment = #"(?:go(?:es)?|belong(?:s)?|live(?:s)?|sit(?:s)?|fit(?:s)?|be(?: (?:filed|saved|put|moved|added|kept))?|is(?: meant| intended)?|was(?: meant| intended)?|will be|must be|needs? to be)"#
    let modal = #"(?:(?:should|must|ought to|needs? to|has to|shouldn't)(?: not)? )?"#
    let takeBack = [
      #"no[,\s]+wait|actually[,\s]+no|never ?mind|on second thoughts?|changed my mind|let me start over"#,
      #"(?:scratch|scrap|cancel|undo|forget|disregard|ignore|delete|discard) "# + capture,
      #"(?:actually|no)[,\s]+leave "# + capture,
      #"take "# + capture + #" back|(?:actually|rather)[,\s]+make "# + capture,
      #"(?:do not|don't) (?:file|save|keep|add|log|write) "# + capture,
    ].joined(separator: "|")
    let patterns = [
      takeBack,
      capture + " " + modal + assignment + " " + place,
      filingVerb + " " + capture + " " + place,
      #"(?:for|to) the other (?:note|list|page|folder)"#,
      #"(?:for|to|in|under) the (?:archive|inbox|drawer)"#,
    ]
    return try! NSRegularExpression(pattern: #"\b(?:"# + patterns.joined(separator: "|") + #")\b"#)
  }()

  private static let secondOpening = try! NSRegularExpression(pattern:
    #"(?:[.!?]\s+|[,;]\s*(?:and\s+)?)(?:for|to)\s+(?:the\s+|my\s+)?[\p{L}\p{N}_'-]+(?:\s+[\p{L}\p{N}_'-]+){0,3},"#,
    options: [.caseInsensitive])

  private static let secondCommand: NSRegularExpression = {
    let verbs = #"(?:add|put|file|move|save|log|send|drop|keep|switch|write|check|remember|tell|bring|take|finish|fix|update|review|order|book|pay|read|wash|wipe|clear|fill|test|turn|cut|dig|buy|find|confirm|reply|email|phone|schedule|plan|note|record|print|leave|measure|claim|empty|open|ring|sort|tighten|clean|get|set|use|call|ask|try|start|stop|make|do|go|look|pick)"#
    let words = #"(?:[a-z0-9'-]+,?\s+){1,8}"#
    let pattern = #"\b(?:for\s+(?:the\s+|my\s+)?"# + words
      + #"|to\s+(?:the\s+|my\s+)?"# + words + #"(?<!and )(?<!or )(?<!then ))"# + verbs + #"\b"#
    return try! NSRegularExpression(pattern: pattern)
  }()

  private static let qualifier = try! NSRegularExpression(pattern:
    #"\W*(?:the|that)\s+(?:[\w'-]+\s+){0,2}(?:one|side|version|list|half)\b"#,
    options: [.caseInsensitive])

  private static let relativeDays: Set<String> = ["today", "tomorrow", "yesterday"]
  private static let dayparts: Set<String> = ["morning", "afternoon", "evening", "night"]
  private static let temporalRestart: NSRegularExpression = {
    let time = "(?:next|last|this) (?:" + timeWords.sorted().joined(separator: "|") + ")"
    let intent = #"(?:i|we) (?:need to|want to|have to|plan to|intend to|must|will|should) \p{L}+(?: \p{L}+)+"#
    return try! NSRegularExpression(
      pattern: #"^\p{L}.*?(?:\b(?:and|but|then)\s+|[.!?;]\s*)"#
        + time + #"\s*,?\s+"# + intent + #"\b"#)
  }()

  private static let timeWords: Set<String> = [
    "week", "month", "year", "weekend", "day", "night", "morning", "afternoon", "evening",
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january",
    "february", "march", "april", "may", "june", "july", "august", "september", "october",
    "november", "december", "time", "quarter", "term", "season", "spring", "summer", "autumn",
    "fall", "winter",
  ]

  private static let extraCommands: Set<String> = [
    "put", "take", "move", "keep", "switch", "log", "note", "record", "open", "close", "start",
    "stop", "clean", "clear", "tighten", "measure", "claim", "empty", "leave", "read", "wipe",
    "fill", "test", "turn", "cut", "dig", "find", "reply", "phone", "plan", "follow", "talk",
    "think", "work", "look", "figure", "sort", "text", "message", "tell", "set", "use", "go",
    "do", "try", "ring",
  ]

  private static let imperativeVerbs: Set<String> = TopicSegmenter.possibleActions.union(extraCommands)
}

extension OpeningProof {
  struct ExplicitIntent {
    let noteID: UUID
    let heardPayload: String
  }

  enum AdaptedIntent {
    case absent
    case held
    case verified(ExplicitIntent)
  }

  static func numberedIntent(
    transcript: String, heard: String, candidates: [DictationRoutingCandidate], inboxID: UUID?
  ) -> AdaptedIntent {
    guard [transcript, heard].contains(where: { text in
      TopicSegmenter.words(in: text).contains { titleNumber($0.lowered) != nil }
    }) else { return .absent }
    let titles = ExplicitTitles(candidates.filter { $0.destination.noteID != inboxID }
      .map { NamedNote(id: $0.destination.noteID, title: $0.destination.title) }, matchingNumbers: true)
    var heardNumber = false
    var insertedNumber = false
    let spoken = explicitFrame(heard, titles: titles, onNumberedMatch: { heardNumber = true })
    let inserted = heard == transcript ? spoken
      : explicitFrame(transcript, titles: titles, onNumberedMatch: { insertedNumber = true })
    guard heardNumber || insertedNumber else { return .absent }
    func checkedNumberedIntent(_ frame: ExplicitFrame?, text: String) -> ExplicitIntent? {
      guard let frame, !hasCompetingOpening(frame, titles: titles) else { return nil }
      return checkedIntent(frame, text: text, candidates: candidates, inboxID: inboxID)
    }
    guard let proof = checkedNumberedIntent(spoken, text: heard),
      heard == transcript
        || checkedNumberedIntent(inserted, text: transcript)?.noteID == proof.noteID
    else { return .held }
    return .verified(proof)
  }

  private static func hasCompetingOpening(_ frame: ExplicitFrame, titles: ExplicitTitles) -> Bool {
    let words = TopicSegmenter.words(in: frame.payload)
    let source = frame.payload as NSString
    let joiners = ["and", "then", "also", "separately", "but", "plus"]
    let fillers = ["um", "uh", "er", "ah", "oh", "hmm", "okay", "ok", "well", "so", "please"]
    return words.indices.dropFirst().contains { index in
      let word = words[index]
      guard ["for", "in", "about", "regarding"].contains(word.lowered) else { return false }
      var boundary = index
      while boundary > 0, fillers.contains(words[boundary - 1].lowered) { boundary -= 1 }
      if boundary > 0 {
        let previous = words[boundary - 1]
        let gap = source.substring(with: NSRange(location: previous.end, length: words[boundary].start - previous.end))
        guard joiners.contains(previous.lowered) || gap.contains(where: {
          (word.lowered == "in" ? ".;!?…—–\n\r" : ",:.;!?…—–\n\r").contains($0)
        }) else { return false }
      }
      var name = index + 1
      while name < words.count {
        var matched: ExplicitTitleMatch?
        var numbered = false
        _ = explicitFrame(source.substring(from: words[name].start), titles: titles,
          onNumberedMatch: { numbered = true }, onTitleMatch: { matched = $0 }, onlyTitle: true, addressedTitle: true)
        if let matched { return matched.notes.contains { $0.id != frame.noteID } }
        if numbered { return true }
        guard fillers.contains(words[name].lowered) else { return false }
        name += 1
      }
      return false
    }
  }

  static func correctedSharedIntent(
    transcript: String, heard: String, candidates: [DictationRoutingCandidate], inboxID: UUID?
  ) -> AdaptedIntent {
    guard transcript != heard else { return .absent }
    let available = candidates.filter { $0.destination.noteID != inboxID }
    let titles = ExplicitTitles(available.map { NamedNote(id: $0.destination.noteID, title: $0.destination.title) })
    var lexical: ExplicitTitleMatch?
    let frame = explicitFrame(transcript, titles: titles, onTitleMatch: { lexical = $0 })
    guard let lexical, let destination = lexical.notes.first, let noteID = destination.id else { return .absent }
    let name = TopicSegmenter.words(in: destination.title).map(\.lowered)
    guard name.count >= 2, let first = name.first else { return .absent }
    let others = available.filter { $0.destination.noteID != noteID }
      .map { TopicSegmenter.words(in: $0.destination.title).map(\.lowered) }
    guard first == "fleck" || others.contains(where: { $0.first == first && $0 != name }) else { return .absent }

    let spoken = heard.trimmingCharacters(in: .whitespacesAndNewlines)
    let words = TopicSegmenter.words(in: spoken)
    let inserted = TopicSegmenter.words(in: transcript.trimmingCharacters(in: .whitespacesAndNewlines))
    let start = lexical.first
    let end = start + name.count
    guard inserted.count >= end, words.count > start,
      inserted[start..<end].map(\.lowered) == name,
      words.prefix(start).map(\.lowered) == inserted.prefix(start).map(\.lowered)
    else { return .absent }
    if words.count >= end, words[start..<end].map(\.lowered) == name { return .absent }
    if words[start].lowered == "flex", words.count > end,
      words[(start + 1)..<end].map(\.lowered).elementsEqual(name.dropFirst()) { return .absent }

    let suffix = name.dropFirst()
    guard frame?.payloadStart != nil, lexical.notes.count == 1, words.count > end,
      first == "fleck", ["fluck", "flug"].contains(words[start].lowered),
      words[(start + 1)..<end].map(\.lowered).elementsEqual(suffix),
      !others.contains(where: { $0.suffix(suffix.count).elementsEqual(suffix) })
    else { return .held }

    let token = words[start]
    let restored = (spoken as NSString).replacingCharacters(
      in: NSRange(location: token.start, length: token.end - token.start), with: first)
    guard let proof = explicitIntent(transcript: transcript, heard: restored, candidates: candidates, inboxID: inboxID),
      proof.noteID == noteID
    else { return .held }
    return .verified(proof)
  }

  static func misheardSharedIntent(
    transcript: String, heard: String, candidates: [DictationRoutingCandidate], inboxID: UUID?
  ) -> AdaptedIntent {
    guard transcript.range(of: "flug", options: .caseInsensitive) != nil,
      heard.range(of: "flug", options: .caseInsensitive) != nil
    else { return .absent }
    func replacingFirstWord(_ text: String) -> String? {
      let words = TopicSegmenter.words(in: text)
      let index = words.first?.lowered == "for" ? 1 : 0
      guard words.count > index + 2, words[index].lowered == "flug" else { return nil }
      let token = words[index]
      return (text as NSString).replacingCharacters(
        in: NSRange(location: token.start, length: token.end - token.start), with: "Fleck")
    }
    guard let opened = replacingFirstWord(transcript), let spoken = replacingFirstWord(heard),
      !candidates.contains(where: {
        $0.destination.noteID != inboxID && TopicSegmenter.words(in: $0.destination.title).first?.lowered == "flug"
      })
    else { return .absent }
    let proof = correctedSharedIntent(transcript: opened, heard: heard, candidates: candidates, inboxID: inboxID)
    guard case .verified(let intent) = proof else { return proof }
    guard explicitIntent(transcript: opened, heard: spoken, candidates: candidates, inboxID: inboxID)?.noteID
      == intent.noteID
    else { return .held }
    return proof
  }

  static func explicitIntent(
    transcript: String, heard: String, candidates: [DictationRoutingCandidate], inboxID: UUID?
  ) -> ExplicitIntent? {
    let titles = ExplicitTitles(candidates.map { NamedNote(id: $0.destination.noteID, title: $0.destination.title) })
    func proof(_ text: String) -> ExplicitIntent? {
      checkedIntent(explicitFrame(text, titles: titles), text: text, candidates: candidates, inboxID: inboxID)
    }
    guard let spoken = proof(heard), heard == transcript || proof(transcript)?.noteID == spoken.noteID else {
      return nil
    }
    return spoken
  }

  private static func checkedIntent(
    _ frame: ExplicitFrame?, text: String, candidates: [DictationRoutingCandidate], inboxID: UUID?
  ) -> ExplicitIntent? {
    guard !SpokenHoldGuards.cancelsCapture(text),
      let match = frame,
      let noteID = match.noteID, noteID != inboxID, compactTitle(match.title) != "inbox"
    else { return nil }
    let body = normalized(match.payload)
    let payload = localValueEdit.stringByReplacingMatches(
      in: body, range: NSRange(body.startIndex..., in: body), withTemplate: "$1 $2")
    let scoped = physicalObject.stringByReplacingMatches(
      in: payload, range: NSRange(payload.startIndex..., in: payload), withTemplate: "$1 book")
    let guardText = subordinateLocation.stringByReplacingMatches(
      in: scoped, range: NSRange(scoped.startIndex..., in: scoped), withTemplate: "$1 it lands ")
    let range = NSRange(guardText.startIndex..., in: guardText)
    let others = candidates.filter { $0.destination.noteID != noteID && $0.destination.noteID != inboxID }
    let names = others.map { SecondTopicCheck.titleWords($0.destination.title) }
    let words = SecondTopicCheck.titleWords(payload)
    let single = Set(names.filter { $0.count == 1 }.compactMap(\.first))
    guard !words.isEmpty, !FilingJudgeText.excluded(guardText),
      redirect.firstMatch(in: guardText, range: range) == nil,
      longFilingDirective.firstMatch(in: guardText, range: range) == nil,
      temporalRestart.firstMatch(in: guardText, range: range) == nil,
      secondOpening.firstMatch(in: guardText, range: range) == nil,
      independentRestart.firstMatch(in: guardText, range: range) == nil,
      DictationFilingPlan.sentenceCuts(in: payload).isEmpty,
      !SecondTopicCheck.namesAnother(words, destination: [], others: names.filter { $0.count > 1 }),
      !namesSingleRival(in: payload, titles: single),
      !words.indices.contains(where: { i in
        guard i > 0, single.contains(words[i]) else { return false }
        let prior = words[i - 1]
        return destinations.contains(prior) || prior == "for"
          || (i > 1 && destinationArticles.contains(prior)
            && (destinations.contains(words[i - 2]) || words[i - 2] == "for"))
      })
    else { return nil }
    var modelPayload = payload
    for name in single.intersection(words) {
      modelPayload = modelPayload.replacingOccurrences(
        of: #"\b(\d+\s+)"# + NSRegularExpression.escapedPattern(for: name) + #"\b"#,
        with: "$1 items", options: .regularExpression)
    }
    return ExplicitIntent(noteID: noteID, heardPayload: modelPayload)
  }

  /// The words that follow a spoken title, as said, when the title opens an order for that note rather than
  /// a sentence about it. An explicit introducer is enough; a bare title needs a standalone payload.
  static func filedPayload(_ text: String, title: String) -> String? {
    let source = String(text.drop(while: \.isWhitespace)) as NSString
    let spoken = (source as String).replacingOccurrences(of: "’", with: "'")
    let titles = ExplicitTitles([NamedNote(id: nil, title: title)], matchingNumbers: true)
    func suffix(from offset: Int) -> String? {
      let rest = source.substring(from: offset).drop { $0.isWhitespace || ",:;.—–-".contains($0) }
      return rest.isEmpty ? nil : String(rest)
    }
    return explicitFrame(spoken, titles: titles)?.payloadStart.flatMap(suffix)
  }

  static func proseSubjectNote(
    _ text: String, candidates: [DictationRoutingCandidate], inboxID: UUID?
  ) -> UUID? {
    var opening = stripLeadingFillers(normalized(text), punctuatedOnly: false)
    if opening.hasPrefix("the ") { opening.removeFirst(4) }
    if opening.hasPrefix("my ") { opening.removeFirst(3) }
    guard case .match(let candidate, let body, let delimited) = matchTitle(
      opening, candidates: candidates, inboxID: inboxID, punctuatedOnly: false, minimumWords: 1
    ) else { return nil }
    // "Power bill was $90" is an ordinary statement about that note. "Power bill, was $90" is a broken title command.
    if !delimited, let first = TopicSegmenter.words(in: body).first?.lowered, bareSubjectPredicates.contains(first) {
      return nil
    }
    guard isAttachedProse(body) || (!delimited && bareTitleIsVerb(candidate.destination.title, body: body))
    else { return nil }
    return candidate.destination.noteID
  }

  private static func isAttachedProse(_ body: String) -> Bool {
    guard let first = TopicSegmenter.words(in: body).first?.lowered else { return false }
    let asked = body.last == "?"
    if ["which", "who", "whom", "whose"].contains(first) || bareSubjectPredicates.contains(first) {
      let words = clauseWords(body)
      if first == "which", words.count >= 4, words[1].nominal,
        auxiliaries.contains(words[2].word), words[3].tag == .pronoun { return false }
      return !isQuestion(words, asked: asked, explicitBoundary: true) && !isStatement(words)
    }
    let clauses = body.split(separator: ",", omittingEmptySubsequences: false)
    guard clauses.count >= 2,
      ["it turns out", "it seems", "apparently", "as it happens", "as noted"].contains(
        clauses[0].trimmingCharacters(in: .whitespaces)
      )
    else { return false }
    return TopicSegmenter.words(in: String(clauses[1])).first
      .map { bareSubjectPredicates.contains($0.lowered) } == true
  }

  private static let bareSubjectPredicates: Set<String> = [
    "am", "is", "are", "was", "were", "has", "had", "does", "did", "will", "would", "might", "must",
  ]

  private static func bareTitleIsVerb(_ title: String, body: String) -> Bool {
    let words = clauseWords(body)
    let titleWords = SecondTopicCheck.titleWords(title)
    guard titleWords.count == 1, let verb = titleWords.first, words.first?.tag == .determiner, !isStatement(words)
    else { return false }
    return isOrder(clauseWords(verb + " " + body), pluralTitle: false)
  }

  static func isIndependentNamedPayload(_ text: String, title: String) -> Bool {
    isStandalonePayload(text, title: title, infinitiveTitle: false, explicitBoundary: true)
  }

  private struct NamedNote {
    let id: UUID?
    let title: String
  }

  private struct ExplicitTitles {
    let literal: [String: [NamedNote]]
    let numbered: [[String]: [NamedNote]]
    let longest: Int
    let longestNumbered: Int
    let matchingNumbers: Bool

    init(_ notes: [NamedNote], matchingNumbers: Bool = false) {
      literal = Dictionary(grouping: notes, by: { OpeningProof.compactTitle($0.title) })
      numbered = matchingNumbers ? Dictionary(grouping: notes.compactMap { note in
        let words = OpeningProof.normalized(note.title).split(whereSeparator: {
          $0.isWhitespace || "-‐‑–—".contains($0)
        }).map(String.init)
        return OpeningProof.numberTitle(words).map { ($0, note) }
      }, by: \.0).mapValues { $0.map(\.1) } : [:]
      longest = literal.keys.map(\.count).max() ?? 0
      longestNumbered = numbered.keys.map { words in
        words.reduce(0) { count, word in
          count + (OpeningProof.titleNumber(word).map { $0 > 20 && $0 % 10 != 0 } == true ? 2 : 1)
        }
      }.max() ?? 0
      self.matchingNumbers = matchingNumbers
    }
  }

  private struct ExplicitTitleMatch {
    let notes: [NamedNote]
    let first: Int
    let last: Int
    let numbered: Bool
  }

  private struct ExplicitFrame {
    let noteID: UUID?
    let title: String
    let payload: String
    /// Where the payload follows the title; nil when the order names its object first.
    let payloadStart: Int?
  }

  private static func compactTitle(_ title: String) -> String {
    normalized(title).filter { !$0.isWhitespace && !"-‐‑–—".contains($0) }
  }

  private static let titleNumbers = [
    "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
    "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
    "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
  ].enumerated().reduce(into: [String: Int]()) { numbers, pair in
    let value = pair.offset <= 20 ? pair.offset : (pair.offset - 18) * 10
    numbers[pair.element] = value
  }

  private static func titleNumber(_ word: String) -> Int? {
    if let number = titleNumbers[word] { return number }
    guard let number = Int(word), number >= 0, String(number) == word else { return nil }
    return number
  }

  private static func numberTitle(_ words: [String]) -> [String]? {
    guard words.count >= 2 else { return nil }
    var canonical: [String] = []
    var hasNumber = false
    var previousNumber = false
    var i = 0
    while i < words.count {
      let word = words[i]
      if let number = titleNumber(word), number <= 99 {
        guard !previousNumber else { return nil }
        hasNumber = true
        previousNumber = true
        if i + 1 < words.count, number >= 20, number % 10 == 0, titleNumbers[word] != nil,
          let ones = titleNumbers[words[i + 1]], (1...9).contains(ones)
        {
          canonical.append(String(number + ones))
          i += 2
          continue
        }
        canonical.append(String(number))
      } else {
        previousNumber = false
        canonical.append(word)
      }
      i += 1
    }
    return hasNumber ? canonical : nil
  }

  private static let numberContinuations: Set<String> = [
    "hundred", "thousand", "million", "billion", "trillion",
    "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth",
  ]
  private static let numberConnectors: Set<String> = ["oh", "o", "point", "dot"]

  private static let requestVerbs: Set<String> = ["add", "put", "file", "save", "log", "record", "append", "write"]
  private static let destinations: Set<String> = ["in", "into", "under", "to"]
  private static let destinationArticles: Set<String> = ["the", "my"]
  private static let requestFillers = try! NSRegularExpression(
    pattern: #"^(?:(?:um|uh|er|ah|hmm|oh|so|okay|well|please|can you|could you|would you)\b[\s,]+)*"#,
    options: [.caseInsensitive])
  private static let independentRestart = try! NSRegularExpression(
    pattern: #"\b(?:unrelated|separately|by the way|different topic|another topic|moving on|and then|and (?:please )?(?:buy|order|book|call|schedule|cancel|pay|email|send|pick up))\b"#)
  private static let physicalObject = try! NSRegularExpression(
    pattern: #"^((?:bring|pack|take|carry|grab|fetch)\b[^.!?;]{0,72})\bnotebook\b"#)
  private static let subordinateLocation = try! NSRegularExpression(
    pattern: #"\b(before|after|once|until|when) it goes (?:in|into|under) (?!(?:(?:the|a|my|this|that) )?(?:[\p{L}-]+ ){0,2}(?:note|notes|list|folder|archive|inbox|page|notebook|board|tab)\b)"#)
  private static let localValueEdit: NSRegularExpression = {
    let number = #"(?:\d+(?:[.,]\d+)?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)"#
    let ordinal = #"(?:\d+(?:st|nd|rd|th)|first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|eleventh|twelfth|thirteenth|twentieth)"#
    let month = #"(?:january|february|march|april|may|june|july|august|september|october|november|december)"#
    let value = "(?:" + month + #" \d{1,2}(?:st|nd|rd|th)?|(?:the )?"# + ordinal
      + "|" + number + #"(?: (?!but\b|and\b|or\b)[\p{L}-]+){0,2})"#
    return try! NSRegularExpression(pattern: #"\b("# + value
      + #")[,.;]\s+(?:no[,\s]+wait|actually[,\s]+no|scratch that)[,;:]?\s+("# + value + #")\b"#)
  }()

  private static func explicitFrame(
    _ text: String, titles: ExplicitTitles, onNumberedMatch: () -> Void = {},
    onTitleMatch: (ExplicitTitleMatch) -> Void = { _ in }, onlyTitle: Bool = false, addressedTitle: Bool = false
  ) -> ExplicitFrame? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = trimmed.first, first.isLetter || first.isNumber else { return nil }
    let source = trimmed as NSString
    let tokens = TopicSegmenter.words(in: trimmed)
    let fillerEnd = addressedTitle ? 0
      : requestFillers.firstMatch(in: trimmed, range: NSRange(location: 0, length: source.length))
        .map { NSMaxRange($0.range) } ?? 0
    guard let start = tokens.firstIndex(where: { $0.start >= fillerEnd }) else { return nil }
    func gapBefore(_ index: Int) -> String {
      source.substring(with: NSRange(location: tokens[index - 1].end, length: tokens[index].start - tokens[index - 1].end))
    }
    func softGap(_ gap: String) -> Bool {
      gap.allSatisfy { $0.isWhitespace || "-‐‑–—".contains($0) }
    }
    func continuesNumber(after index: Int) -> Bool {
      let next = index + 1
      guard next < tokens.count, softGap(gapBefore(next)),
        !gapBefore(next).contains(where: { "–—".contains($0) }) else { return false }
      let word = tokens[next].lowered
      if titleNumber(word) != nil || numberContinuations.contains(word) { return true }
      return numberConnectors.contains(word) && next + 1 < tokens.count
        && softGap(gapBefore(next + 1)) && !gapBefore(next + 1).contains(where: { "–—".contains($0) })
        && titleNumber(tokens[next + 1].lowered) != nil
    }
    func title(at index: Int) -> ExplicitTitleMatch? {
      var key = ""
      var words: [String] = []
      var best: ExplicitTitleMatch?
      for i in index..<tokens.count {
        if i > index, !softGap(gapBefore(i)) { break }
        let token = compactTitle(tokens[i].lowered)
        key += token
        if !titles.numbered.isEmpty { words.append(token) }
        if key.count > titles.longest && (titles.numbered.isEmpty || words.count > titles.longestNumbered) { break }
        let literal = titles.literal[key] ?? []
        let numbered = numberTitle(words).flatMap { titles.numbered[$0] } ?? []
        let matches = literal + numbered.filter { number in !literal.contains { $0.title == number.title } }
        guard !matches.isEmpty else { continue }
        if titleNumber(token) != nil, continuesNumber(after: i) {
          best = nil
          if titles.matchingNumbers { onNumberedMatch() }
          continue
        }
        best = ExplicitTitleMatch(notes: matches, first: index, last: i, numbered: matches.count > literal.count)
      }
      return best
    }
    func afterArticle(_ index: Int) -> ExplicitTitleMatch? {
      title(at: index) ?? (index < tokens.count && destinationArticles.contains(tokens[index].lowered)
        ? title(at: index + 1) : nil)
    }
    func frame(
      _ match: ExplicitTitleMatch, payload: String, objectFirst: Bool = false
    ) -> ExplicitFrame? {
      guard match.notes.count == 1, let note = match.notes.first else { return nil }
      return ExplicitFrame(noteID: note.id, title: note.title, payload: payload,
        payloadStart: objectFirst ? nil : tokens[match.last].end)
    }
    func after(_ token: Int) -> String {
      source.substring(from: tokens[token].end).trimmingCharacters(in: CharacterSet(charactersIn: ",:;.—– ")
        .union(.whitespacesAndNewlines))
    }
    if !onlyTitle, !addressedTitle, requestVerbs.contains(tokens[start].lowered) {
      let matches = ((start + 1)..<tokens.count).compactMap { i in
        destinations.contains(tokens[i].lowered) ? afterArticle(i + 1).map { (i, $0) } : nil
      }
      if matches.contains(where: { $0.1.numbered }) { onNumberedMatch() }
      guard matches.count <= 1 else { return nil }
      if let (i, name) = matches.first {
        let object = source.substring(with: NSRange(location: tokens[start].end, length: tokens[i].start - tokens[start].end))
          .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !object.contains(where: { "“”\";.!?".contains($0) }) else { return nil }
        if object.isEmpty || ["this", "that", "it", "this one", "that one"].contains(normalized(object)) {
          return frame(name, payload: after(name.last))
        }
        return name.last == tokens.count - 1 ? frame(name, payload: object, objectFirst: true) : nil
      }
    }
    let bare = addressedTitle ? nil : title(at: start)
    let misheardFor = !addressedTitle && titles.matchingNumbers && bare == nil
      && ["four", "4"].contains(tokens[start].lowered)
    let named = addressedTitle ? afterArticle(start)
      : bare ?? (misheardFor || ["for", "in"].contains(tokens[start].lowered) ? afterArticle(start + 1) : nil)
    if let named {
      if named.numbered || misheardFor { onNumberedMatch() }
      onTitleMatch(named)
    }
    if onlyTitle { return nil }
    guard let name = named, name.notes.count == 1,
      let destination = name.notes.first,
      name.last + 1 < tokens.count
    else { return nil }
    let gap = source.substring(with: NSRange(
      location: tokens[name.last].end, length: tokens[name.last + 1].start - tokens[name.last].end))
    guard gap.contains(where: \.isWhitespace) || gap.contains(where: { ",:".contains($0) }) else { return nil }
    let payload = after(name.last)
    let spoken = source.substring(from: tokens[name.last].end)
    let template = bare != nil && isTemplateTitle(destination.title)
    guard !template || SecondTopicCheck.titleWords(destination.title).first == "to" else { return nil }
    if bare != nil, !template,
      isAttachedProse(payload)
        || (!gap.contains { ",:;.—–".contains($0) } && bareTitleIsVerb(destination.title, body: payload))
    { return nil }
    if misheardFor {
      let words = clauseWords(withoutFillers(spoken))
      let delimited = gap.contains { ",:;.—–".contains($0) }
      guard delimited || !isPlural(destination.title) else { return nil }
      let explicitSubject = words.first.map { $0.tag == .pronoun || auxiliaries.contains($0.word) } == true
      let content = words.filter { $0.tag != .adverb }
      let statement = (delimited || explicitSubject) && isStatement(words, checkEntireClause: true)
        && !zip(content, content.dropFirst()).contains { first, second in
          first.tag == .verb && second.tag == .verb && !auxiliaries.contains(first.word)
        }
      guard statement || words.first?.word == "let's" || delimited && isOrder(words, pluralTitle: true)
      else { return nil }
    }
    guard isStandalonePayload(spoken, title: destination.title, infinitiveTitle: template,
                              explicitBoundary: bare == nil || gap.contains { ",:;.—–".contains($0) })
    else { return nil }
    return frame(name, payload: payload)
  }

  private struct ClauseWord {
    let word: String
    let tag: NLTag?
    let lemma: String?
    let capitalized: Bool
    let followsComma: Bool

    var nominal: Bool { tag == .noun || tag == .pronoun || tag == .personalName }
  }

  private static let leadingHesitation = try! NSRegularExpression(
    pattern: #"^(?:[\s,.:;—–-]*(?:um|uh|er|ah|hmm|so|okay|ok|well|oh|yeah|and|also|please)(?![\p{L}\p{N}_'’]))*[\s,.:;—–-]*"#,
    options: [.caseInsensitive])
  private static let innerHesitation = try! NSRegularExpression(
    pattern: #",?\s*(?<![\p{L}\p{N}_'’-])(?:um|uh|er|hmm)(?![\p{L}\p{N}_'’-]),?"#, options: [.caseInsensitive])

  private static func withoutFillers(_ text: String) -> String {
    let led = leadingHesitation.stringByReplacingMatches(
      in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    return innerHesitation.stringByReplacingMatches(
      in: led, range: NSRange(led.startIndex..., in: led), withTemplate: "")
  }

  private static func clauseWords(_ text: String, lead: String = "") -> [ClauseWord] {
    let probe = lead.isEmpty ? text : lead + text.prefix(1).lowercased() + text.dropFirst()
    let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma, .nameType])
    tagger.string = probe
    tagger.setLanguage(.english, range: probe.startIndex..<probe.endIndex)
    let source = probe as NSString
    let tokens = TopicSegmenter.words(in: probe)
    return tokens.indices.compactMap { i in
      let token = tokens[i]
      guard token.start >= lead.utf16.count else { return nil }
      let index = String.Index(utf16Offset: token.start, in: probe)
      let name = tagger.tag(at: index, unit: .word, scheme: .nameType).0
      let previous = i > 0 ? tokens[i - 1].end : 0
      return ClauseWord(
        word: token.lowered,
        tag: name == .personalName ? name : tagger.tag(at: index, unit: .word, scheme: .lexicalClass).0,
        lemma: tagger.tag(at: index, unit: .word, scheme: .lemma).0?.rawValue.lowercased(),
        capitalized: source.substring(with: NSRange(location: token.start, length: 1)).first?.isUppercase == true,
        followsComma: source.substring(with: NSRange(location: previous, length: token.start - previous)).contains(","))
    }
  }

  private static let modals: Set<String> = ["can", "will", "would", "should", "could", "may", "might", "must", "shall"]
  private static let auxiliaries: Set<String> = modals.union([
    "is", "are", "was", "were", "am", "has", "have", "had", "does", "do", "did", "can't", "cannot", "won't",
    "wouldn't", "shouldn't", "couldn't", "mustn't", "isn't", "aren't", "wasn't", "weren't", "doesn't", "don't",
    "didn't", "hasn't", "haven't", "hadn't", "it's", "that's", "there's", "he's", "she's", "i'm", "we're",
    "they're", "you're", "i've", "we've", "they've", "i'll", "we'll", "you'll", "he'll", "she'll", "they'll",
  ])
  private static let questionWords: Set<String> = ["who", "what", "when", "where", "why", "how", "which", "whose"]
  private static let indefiniteSubjects: Set<String> = [
    "someone", "somebody", "everyone", "everybody", "anyone", "anybody", "nobody", "nothing",
    "something", "none", "some", "no", "half", "most", "all", "both",
  ]
  private static let relativeWords: Set<String> = ["who", "whom", "whose", "which", "that", "where", "when"]
  private static let clauseBreaks: Set<String> = questionWords.union([
    "that", "if", "whether", "whom", "whose", "because", "before", "after", "once", "until", "unless", "while",
    "although", "since", "and", "but", "or", "so", "then", "as", "than", "somewhere", "anywhere", "everywhere",
  ])

  /// Whether the word at `index` heads a predicate of its own. An order looks only for verbs that cannot
  /// belong to its object; a statement also counts any verb right after a noun or pronoun.
  private static func isFinite(_ words: [ClauseWord], at index: Int, inStatement: Bool) -> Bool {
    let current = words[index]
    var prior = index - 1
    while prior >= 0, words[prior].word == "not" || words[prior].tag == .adverb { prior -= 1 }
    if index > 0, words[index - 1].tag == .determiner { return false }
    if prior >= 0, words[prior].word == "to" || auxiliaries.contains(words[prior].word) { return false }
    if auxiliaries.contains(current.word) {
      return current.word != "may" || index + 1 == words.count || words[index + 1].tag != .number
    }
    if current.word.hasSuffix("ing") { return false }
    let thirdPerson = current.word.hasSuffix("s") && !current.word.hasSuffix("ss")
    if current.tag == .verb, thirdPerson, current.lemma != current.word { return true }
    guard index > 0, words[index - 1].nominal else { return false }
    if inStatement, current.tag == .verb { return true }
    guard thirdPerson, index + 1 < words.count else { return false }
    let next = words[index + 1]
    return !next.followsComma && (next.tag == .determiner || next.tag == .pronoun || auxiliaries.contains(next.word)
      || (index + 2 < words.count && ["too", "so", "very", "much", "more", "less"].contains(next.word)))
  }

  private static func isOrder(_ words: [ClauseWord], pluralTitle: Bool) -> Bool {
    let negation = words.first.map { ["don't", "never"].contains($0.word) } == true ? 1
      : words.prefix(2).map(\.word) == ["do", "not"] ? 2 : 0
    let bare = words.dropFirst(negation).map(\.word).joined(separator: " ")
    guard words.count > negation + 1, !auxiliaries.contains(words[negation].word),
      !relativeWords.contains(words[negation].word), !indefiniteSubjects.contains(words[negation].word)
    else { return false }
    let probed = clauseWords(bare, lead: "I want to ")
    guard probed.count >= 2 else { return false }
    let verb = probed[0], object = probed[1]
    guard verb.tag == .verb, verb.lemma.map({ $0 == verb.word }) ?? true
    else { return false }
    let arguments = probed.dropFirst().prefix(3)
    let objectThenInfinitive = object.tag == .pronoun && probed.count > 3
      && probed[2].word == "to" && probed[3].tag == .verb
    let nextContent = arguments.first { $0.tag != .particle && $0.tag != .preposition && $0.tag != .adverb }
    let determined = nextContent.map { $0.tag == .determiner || $0.tag == .number || $0.tag == .personalName } == true
      || words[negation + 1].capitalized && probed.count > 2 && probed[2].tag == .number
    let complement = determined || object.tag == .noun || object.tag == .adjective || object.tag == .preposition
      || object.tag == .particle || object.tag == .pronoun || ["if", "whether", "that"].contains(object.word)
      || questionWords.contains(object.word)
    guard complement, negation > 0 || !pluralTitle || determined || objectThenInfinitive else { return false }
    for index in 1..<probed.count {
      if clauseBreaks.contains(probed[index].word) { break }
      if isFinite(probed, at: index, inStatement: false) { return false }
    }
    return true
  }

  private static func isQuestion(_ words: [ClauseWord], asked: Bool, explicitBoundary: Bool) -> Bool {
    guard words.count >= 3 else { return false }
    func subject(_ word: ClauseWord) -> Bool {
      word.tag == .determiner || word.tag == .pronoun || word.tag == .personalName
        || indefiniteSubjects.contains(word.word)
    }
    let first = words[0].word
    if first == "whether" { return true }
    if auxiliaries.contains(first) {
      if (asked && explicitBoundary && (subject(words[1]) || words[1].nominal)) || words[1].tag == .pronoun {
        return true
      }
      return ["do", "does", "did"].contains(first) && words[1].tag == .determiner
        && words.dropFirst(3).contains { $0.tag == .verb && $0.lemma == $0.word }
    }
    guard questionWords.contains(first) else { return false }
    if asked { return true }
    if first == "who", words[1].tag == .preposition {
      return words.dropFirst(3).prefix(3).contains { auxiliaries.contains($0.word) }
    }
    return first != "which" && first != "who" && [1, 2].contains { index in
      index + 1 < words.count && auxiliaries.contains(words[index].word) && subject(words[index + 1])
    }
  }

  /// One subject and one predicate. A second main-clause predicate means the title heads the subject.
  private static func isStatement(_ words: [ClauseWord], checkEntireClause: Bool = false) -> Bool {
    guard words.count >= 2, let first = words.first else { return false }
    if relativeWords.contains(first.word), first.word != "that" || words[1].nominal || words[1].tag == .determiner {
      return false
    }
    let predicates = words.indices.filter { isFinite(words, at: $0, inStatement: true) }
    guard let firstPredicate = predicates.first else { return false }
    let predicate = predicates.dropFirst().first {
      $0 == firstPredicate + 1 && words[firstPredicate].tag == .verb
        && words[firstPredicate].lemma == words[firstPredicate].word && words[$0].tag == .verb
    } ?? firstPredicate
    if predicate == 0 {
      guard ["i'm", "i've", "i'll", "we're", "we've", "we'll", "there's"].contains(first.word) else { return false }
    } else {
      let personalName = first.tag == .personalName || first.capitalized && first.nominal
        && auxiliaries.contains(words[predicate].word)
      let subject = first.tag == .determiner || first.tag == .pronoun || first.tag == .number
        || indefiniteSubjects.contains(first.word) || first.word.hasSuffix("'s") || personalName
      guard subject, predicate <= 10,
        !words[1..<predicate].contains(where: { relativeWords.contains($0.word) })
      else { return false }
      if predicate > 1, ["is", "was", "has", "does"].contains(words[predicate].word),
        words[predicate - 1].word.hasSuffix("s"), words[predicate - 1].lemma != words[predicate - 1].word {
        return false
      }
    }
    for index in (predicate + 1)..<words.count {
      if !checkEntireClause,
        clauseBreaks.contains(words[index].word) || words[index].tag == .preposition
      { break }
      if words[index].tag == .verb, index == words.count - 1,
        words[index].lemma == words[index].word, !auxiliaries.contains(words[index].word) { break }
      if isFinite(words, at: index, inStatement: true) { return false }
    }
    return words.count >= 3
  }

  private static func isItemList(_ text: String) -> Bool {
    let items = text.trimmingCharacters(in: CharacterSet(charactersIn: ".!? ").union(.whitespacesAndNewlines))
      .replacingOccurrences(of: #",?\s+(?:and|or)\s+"#, with: ",", options: [.regularExpression, .caseInsensitive])
      .split(separator: ",").map { clauseWords($0.trimmingCharacters(in: .whitespaces), lead: "I bought ") }
    return items.count >= 2 && items.allSatisfy { item in
      (1...6).contains(item.count) && !item.contains {
        auxiliaries.contains($0.word) || clauseBreaks.contains($0.word) || $0.tag == .pronoun
          || ($0.tag == .preposition && $0.word != "of")
      } && !item.indices.dropFirst().contains { isFinite(item, at: $0, inStatement: true) }
        && item.last.map {
          $0.nominal || $0.tag == .otherWord || item.count == 1
            || $0.tag == .number && item.dropLast().contains(where: \.nominal)
        } == true
    }
  }

  private static func isPlural(_ title: String) -> Bool {
    guard let last = clauseWords(title).last, last.word.hasSuffix("s"), !last.word.hasSuffix("ss")
    else { return false }
    return last.lemma != last.word
  }

  private static func isStandalonePayload(
    _ text: String, title: String, infinitiveTitle: Bool, explicitBoundary: Bool
  ) -> Bool {
    let payload = withoutFillers(text)
    let spoken = localValueEdit.stringByReplacingMatches(
      in: payload, range: NSRange(payload.startIndex..., in: payload), withTemplate: "$1 $2")
    let words = clauseWords(spoken)
    guard words.count >= 2 else { return false }
    let first = words[0]
    if first.word == "let's" { return true }
    if isOrder(words, pluralTitle: !explicitBoundary && isPlural(title))
      || isQuestion(words, asked: spoken.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?"),
                    explicitBoundary: explicitBoundary) {
      return true
    }
    if isItemList(spoken) { return true }
    if !infinitiveTitle || explicitBoundary {
      if isStatement(words) { return true }
      if ["at", "by", "around"].contains(first.word), words[1].tag == .number,
        isStatement(Array(words.dropFirst(2))) { return true }
      if first.tag == .determiner, let complement = words.indices.dropFirst(2).prefix(4).first(where: {
        words[$0 - 1].nominal && words[$0].tag == .adjective
          && ($0 + 1 == words.count || words[$0 + 1].tag == .preposition)
      }), words[1..<complement].allSatisfy({ $0.nominal || $0.tag == .adjective }) { return true }
    }
    if first.word == "no", words[1].word == "more", words.dropFirst(2).first?.nominal == true { return true }
    let quantity = first.tag == .number || ["a", "an", "some", "half", "more", "no"].contains(first.word)
    if quantity, !infinitiveTitle,
      let relative = words.indices.dropFirst(2).first(where: { relativeWords.contains(words[$0].word) }),
      words[1..<relative].last?.nominal == true,
      !words.indices.dropFirst().prefix(while: { $0 < relative }).contains(where: { isFinite(words, at: $0, inStatement: true) })
    { return true }
    return quantity && words.count >= 3
      && !words.indices.dropFirst().contains { isFinite(words, at: $0, inStatement: true) }
  }
}
