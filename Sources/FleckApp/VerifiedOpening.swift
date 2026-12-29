import FleckFiling
import Foundation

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
    _ text: String, candidates: [DictationRoutingCandidate], inboxID: UUID?, punctuatedOnly: Bool
  ) -> TitleMatch {
    let available = candidates.filter {
      $0.destination.noteID != inboxID && normalized($0.destination.title) != "inbox"
    }
    var matches: [(candidate: DictationRoutingCandidate, body: String, clearSeparator: Bool, words: Int)] = []
    for candidate in available {
      let words = SecondTopicCheck.titleWords(candidate.destination.title)
      guard words.count >= (punctuatedOnly ? 1 : 2) else { continue }
      let head = normalized(candidate.destination.title)
      guard text.hasPrefix(head) else { continue }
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
