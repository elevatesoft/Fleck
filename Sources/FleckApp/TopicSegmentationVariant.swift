import Foundation

enum TopicSegmentationPolicy: Equatable, Sendable {
  case legacy
  case evidenceBounded

  static let `default` = legacy
}

struct TopicTitle: Equatable, Sendable {
  let id: UUID
  let words: [String]
}

struct TopicTitleMention: Equatable {
  let id: UUID
  let first: Int
  let last: Int
}

struct TopicBoundaryProposal: Equatable {
  let cut: Int
  let left: UUID
  let right: UUID
}

struct TopicCorrection {
  let destinationID: UUID
  let payloadSpan: Int
  let payloadOffset: Int
  let priorDirectiveSpan: Int?
}

struct TopicVariantSegmentation {
  let extraCuts: [Int]
  let spans: [TopicSpan]
  let anchored: [Int: UUID]
  let corrections: [TopicCorrection]
}

struct TopicSegmentationPreview: Equatable, Sendable {
  let policy: TopicSegmentationPolicy
  let spanBoundaries: [DictationFilingPlan.Boundary]
  let cuts: [DictationFilingPlan.Boundary]
}

enum TopicSegmentationDiagnostic {
  static func preview(
    transcript: String,
    candidates: [DictationRoutingCandidate],
    inboxID: UUID?,
    policy: TopicSegmentationPolicy,
    maximumSpans: Int = 24
  ) -> TopicSegmentationPreview? {
    guard let hostChunks = DictationFilingPlan.hostChunks(in: transcript),
      let segments = TopicSegmentationPlanner.make(
        policy: policy,
        transcript: transcript,
        hostChunks: hostChunks,
        titles: TopicTitleMatcher.titles(candidates: candidates, inboxID: inboxID),
        maximumSpans: maximumSpans
      )
    else { return nil }
    return TopicSegmentationPreview(
      policy: policy,
      spanBoundaries: TopicSegmenter.spanBoundaries(segments.spans, in: transcript),
      cuts: segments.extraCuts.map {
        DictationFilingPlan.Boundary(
          utf16Offset: $0,
          utf8Offset: DictationFilingPlan.utf8Offset(ofUTF16Offset: $0, in: transcript)
        )
      }
    )
  }
}

enum TopicSegmentationPlanner {
  static func make(
    policy: TopicSegmentationPolicy,
    transcript: String,
    hostChunks: [String],
    titles: @autoclosure () -> [TopicTitle],
    maximumSpans: Int
  ) -> TopicVariantSegmentation? {
    switch policy {
    case .legacy:
      let spans = TopicSegmenter.spans(chunks: hostChunks, maximumSpans: maximumSpans)
      guard !spans.isEmpty else { return nil }
      return TopicVariantSegmentation(
        extraCuts: [],
        spans: spans,
        anchored: [:],
        corrections: []
      )
    case .evidenceBounded:
      return evidenceBounded(
        transcript: transcript,
        hostChunks: hostChunks,
        titles: titles(),
        maximumSpans: maximumSpans
      )
    }
  }

  private static func evidenceBounded(
    transcript: String,
    hostChunks: [String],
    titles: [TopicTitle],
    maximumSpans: Int
  ) -> TopicVariantSegmentation? {
    var proposals: [TopicBoundaryProposal] = []
    var chunkLocation = 0
    for chunk in hostChunks {
      let source = chunk as NSString
      let offsets = TopicSegmenter.boundaries(in: chunk, markerCuts: false)
      for (start, end) in zip(offsets, offsets.dropFirst()) {
        let piece = source.substring(with: NSRange(location: start, length: end - start))
        if let proposal = TopicBoundaryVerifier.proposal(
          in: piece,
          base: chunkLocation + start,
          titles: titles
        ), DictationFilingPlan.isSafeCut(proposal.cut, in: transcript) {
          proposals.append(proposal)
        }
      }
      chunkLocation += source.length
    }

    let cuts = proposals.map(\.cut).sorted()
    var chunks = hostChunks
    if !cuts.isEmpty {
      guard let cutChunks = DictationFilingPlan.hostChunks(in: transcript, extraCuts: cuts) else {
        return nil
      }
      chunks = cutChunks
    }
    let spans = TopicSegmenter.spans(
      chunks: chunks,
      maximumSpans: maximumSpans,
      extendedCarry: true
    )
    guard !spans.isEmpty else { return nil }

    var anchored: [Int: UUID] = [:]
    for proposal in proposals {
      guard let left = spans.lastIndex(where: { $0.location < proposal.cut }),
        left + 1 < spans.count,
        spans[left].location + spans[left].length == proposal.cut,
        spans[left + 1].location == proposal.cut
      else { return nil }
      anchored[left] = proposal.left
      anchored[left + 1] = proposal.right
    }
    return TopicVariantSegmentation(
      extraCuts: cuts,
      spans: spans,
      anchored: anchored,
      corrections: TopicCorrectionDetector.overrides(spans: spans, titles: titles)
    )
  }
}

enum TopicTitleMatcher {
  static func overlapsLeadingMarker(
    in span: TopicSpan, candidates: [DictationRoutingCandidate]
  ) -> Bool {
    let removedLength = span.length - span.evidenceText.utf16.count
    guard removedLength > 0 else { return false }
    let tokens = TopicSegmenter.words(in: span.text)
    let starts = tokens.indices.prefix { tokens[$0].start < removedLength }
    let words = tokens.map(\.lowered)
    return candidates.contains { candidate in
      let title = TopicSegmenter.words(in: candidate.destination.title).map(\.lowered)
      return !title.isEmpty && starts.contains { words[$0...].starts(with: title) }
    }
  }

  static func titles(
    candidates: [DictationRoutingCandidate],
    inboxID: UUID?
  ) -> [TopicTitle] {
    var counts: [String: Int] = [:]
    var wordsByID: [UUID: [String]] = [:]
    for candidate in candidates {
      let words = TopicSegmenter.words(in: candidate.destination.title).map(\.lowered)
      counts[words.joined(separator: " "), default: 0] += 1
      wordsByID[candidate.destination.noteID] = words
    }
    return candidates.compactMap { candidate in
      let id = candidate.destination.noteID
      guard id != inboxID,
        let words = wordsByID[id],
        !words.isEmpty,
        counts[words.joined(separator: " ")] == 1
      else { return nil }
      return TopicTitle(id: id, words: words)
    }
  }

  static func mentions(in tokens: [TopicWord], titles: [TopicTitle]) -> [TopicTitleMention]? {
    var found: [TopicTitleMention] = []
    for title in titles where title.words.count <= tokens.count {
      for start in 0...(tokens.count - title.words.count) {
        let matches = (0..<title.words.count).allSatisfy {
          tokens[start + $0].lowered == title.words[$0]
        }
        if matches {
          found.append(TopicTitleMention(
            id: title.id,
            first: start,
            last: start + title.words.count - 1
          ))
        }
      }
    }
    let kept = found.filter { candidate in
      !found.contains { other in
        other != candidate
          && other.first <= candidate.first
          && other.last >= candidate.last
          && other.last - other.first > candidate.last - candidate.first
      }
    }.sorted { $0.first < $1.first }
    for (previous, current) in zip(kept, kept.dropFirst()) where current.first <= previous.last {
      return nil
    }
    return kept
  }
}

enum TopicBoundaryVerifier {
  private static let minimumWordsBefore = 3
  private static let minimumWordsAfterMarker = 3

  static func proposal(
    in text: String,
    base: Int,
    titles: [TopicTitle]
  ) -> TopicBoundaryProposal? {
    let tokens = TopicSegmenter.words(in: text)
    guard let mentions = TopicTitleMatcher.mentions(in: tokens, titles: titles),
      mentions.count >= 2
    else { return nil }
    var order: [UUID] = []
    for mention in mentions where !order.contains(mention.id) { order.append(mention.id) }
    guard order.count == 2,
      let lastLeft = mentions.last(where: { $0.id == order[0] }),
      let firstRight = mentions.first(where: { $0.id == order[1] }),
      lastLeft.last < firstRight.first
    else { return nil }

    let cuts = TopicSegmenter.markerCutTokenIndexes(in: tokens)
      .filter { $0 > lastLeft.last && $0 <= firstRight.first }
    guard cuts.count == 1, let cut = cuts.first,
      cut >= minimumWordsBefore,
      tokens.count - cut > minimumWordsAfterMarker
    else { return nil }
    return TopicBoundaryProposal(
      cut: base + tokens[cut].separatorStart,
      left: order[0],
      right: order[1]
    )
  }
}

enum TopicCorrectionDetector {
  private struct Cue {
    let words: [String]
    let isStrong: Bool
  }

  private static let cues: [Cue] = [
    Cue(words: ["no", "i", "mean"], isStrong: true),
    Cue(words: ["no", "i", "meant"], isStrong: true),
    Cue(words: ["i", "mean"], isStrong: true),
    Cue(words: ["i", "meant"], isStrong: true),
    Cue(words: ["make", "that"], isStrong: true),
    Cue(words: ["scratch", "that"], isStrong: true),
    Cue(words: ["wait", "no"], isStrong: true),
    Cue(words: ["no", "sorry"], isStrong: true),
    Cue(words: ["sorry", "no"], isStrong: true),
    Cue(words: ["correction"], isStrong: true),
    Cue(words: ["or", "rather"], isStrong: false),
    Cue(words: ["actually"], isStrong: false),
    Cue(words: ["rather"], isStrong: false),
    Cue(words: ["sorry"], isStrong: false),
  ].sorted { $0.words.count > $1.words.count }

  private static let targetFillers: Set<String> = [
    "the", "to", "in", "into", "under", "for", "my", "a", "an", "note", "called", "named",
  ]
  private static let leadingFillers: Set<String> = ["oh", "okay", "um", "uh", "so", "and", "well", "hmm"]
  private static let filingVerbs: Set<String> = [
    "file", "put", "add", "save", "move", "send", "store", "log", "note", "record", "write", "append",
  ]
  private static let directiveFillers =
    targetFillers.union(leadingFillers).union(["this", "that", "it", "entry", "please"])
  private static let maximumDirectiveWords = 10
  private static let maximumFillersBeforeTarget = 3

  enum Signal: Sendable {
    case none, weak, strong
  }

  static func signal(in tokens: [TopicWord]) -> Signal {
    var signal = Signal.none
    for position in tokens.indices {
      guard let cue = cue(in: tokens, at: position) else { continue }
      if cue.isStrong || cue.words == ["or", "rather"] { return .strong }
      signal = .weak
    }
    return signal
  }

  enum Directive {
    case none
    case blocked
    case explicit(UUID, payload: String)
  }

  private enum Frame {
    case command, trailing, preposition, heading
  }

  private static let locations: Set<String> = ["in", "into", "to", "under", "for"]
  private static let roles: Set<String> = ["note", "list", "page"]
  private static let indirectSpeech: Set<String> = [
    "said", "say", "says", "saying", "tell", "told", "telling", "ask", "asked", "asks", "suggested",
    "wrote", "writes", "read", "reads", "quoted", "quote", "repeated", "mentioned", "texted", "instructed",
    "requested", "requests", "whispered", "whispers", "exclaimed", "goes", "advice", "example", "phrase",
    "not", "never", "don't", "no", "if", "when", "should", "would", "could", "whether",
  ]

  static func beginsTarget(_ index: Int, in tokens: [TopicWord]) -> Bool {
    if index > 0, ["in", "into", "to"].contains(tokens[index - 1].lowered) { return true }
    var start = index
    if start > 0, ["the", "my"].contains(tokens[start - 1].lowered) { start -= 1 }
    guard start > 0, locations.contains(tokens[start - 1].lowered) else { return false }
    if start == 1 { return ["in", "for"].contains(tokens[0].lowered) }
    let prefix = tokens[..<(start - 1)].reversed().drop(while: { ["this", "that", "it", "entry"].contains($0.lowered) })
    return prefix.first.map { filingVerbs.contains($0.lowered) } == true
  }

  static func directive(
    in text: String, candidates: [DictationRoutingCandidate], inboxID: UUID?,
    leadingDelimitedCommandOnly: Bool = false
  ) -> Directive {
    let tokens = TopicSegmenter.words(in: text)
    let source = text as NSString
    var command: (frame: Frame, start: Int)?
    var precedingPayload = ""
    var index = 0
    while index < tokens.count {
      defer { index += 1 }
      guard filingVerbs.contains(tokens[index].lowered) else { continue }
      var position = index + 1
      if position + 1 < tokens.count, tokens[position].lowered == "a", tokens[position + 1].lowered == "note" {
        position += 2
      }
      while position < tokens.count, ["this", "it", "that", "entry", "note"].contains(tokens[position].lowered) {
        position += 1
      }
      guard position < tokens.count, locations.contains(tokens[position].lowered) else { continue }
      let prefix = source.substring(to: tokens[index].start).trimmingCharacters(in: .whitespacesAndNewlines)
      let start = tokens[index].start
      let end = tokens[position].end
      let instruction = source.substring(with: NSRange(location: start, length: end - start))
      if tokens[index].lowered == "note", index > 0,
        !["and", "or", "but", "then", "please"].contains(tokens[index - 1].lowered),
        instruction.contains(":") || (command != nil && position == index + 1
          && prefix.last?.isLetter == true) { continue }
      guard command == nil else { return .blocked }
      guard instruction.allSatisfy({ $0.isWhitespace || $0.isLetter }) else { return .blocked }
      if tokens[..<index].allSatisfy({ leadingFillers.contains($0.lowered) || $0.lowered == "please" }) {
        guard prefix.allSatisfy({ $0.isWhitespace || $0.isLetter || $0 == "," }) else { return .blocked }
        command = (.command, end)
      } else {
        let endOfPayload = tokens[index - 1].lowered == "please" ? index - 1 : index
        let prior = endOfPayload < index
          ? source.substring(to: tokens[index - 1].start).trimmingCharacters(in: .whitespacesAndNewlines)
          : prefix
        let separated = prior.last.map { ",–—".contains($0) } == true
        let pointsBack = ["it", "this", "that"].contains(tokens[index + 1].lowered)
        let before = tokens[..<endOfPayload].map(\.lowered)
        guard let first = before.first else { return .blocked }
        let startsAction = TopicSegmenter.clauseVerbs.contains(first)
        let request = endOfPayload < index && startsAction
        guard separated || ((pointsBack || request) && before.last != "to"),
          !containsQuotationOrAttribution(prior, allowPossessive: separated && startsAction),
          indirectSpeech.isDisjoint(with: before),
          before.starts(with: ["i", "need"]) || !["i", "we", "you", "he", "she", "they"].contains(first)
        else { return .blocked }
        precedingPayload = prior
        command = (.trailing, end)
      }
      index = position
    }
    let frame: Frame
    let raw: String
    if let command {
      frame = command.frame
      raw = source.substring(from: command.start)
    } else if let first = tokens.first, ["in", "for"].contains(first.lowered) {
      guard source.substring(to: first.start).allSatisfy(\.isWhitespace) else { return .blocked }
      frame = .preposition
      raw = source.substring(from: first.end)
    } else if tokens.contains(where: { roles.contains($0.lowered) }) {
      frame = .heading
      raw = text
    } else {
      return .none
    }
    guard !leadingDelimitedCommandOnly || frame == .command else { return .none }
    guard frame == .heading || raw.first?.isWhitespace == true else { return .blocked }
    let reference = normalized(raw)
    let titles = candidates.map { ($0.destination.noteID, normalized($0.destination.title)) }
    var alternatives = [reference]
    for prefix in ["the ", "my ", "the note called ", "the note named ", "note called ", "note named "] {
      if reference.hasPrefix(prefix) { alternatives.append(String(reference.dropFirst(prefix.count))) }
    }
    var matched: (id: UUID, payload: String)?
    var unresolvedAlternative = false
    for (id, title) in titles where !title.isEmpty {
      for alternative in alternatives where alternative.hasPrefix(title) {
        let remainder = String(alternative.dropFirst(title.count))
        guard let payload = directivePayload(remainder, frame: frame, requiresDelimiter: leadingDelimitedCommandOnly)
        else { continue }
        let opener = payload.prefix(while: \.isLetter)
        if opener == "and" || opener == "or", cue(in: TopicSegmenter.words(in: payload), at: 0) == nil {
          unresolvedAlternative = true
          continue
        }
        guard matched == nil, id != inboxID else { return .blocked }
        matched = (id, payload)
        break
      }
    }
    guard let matched else {
      if unresolvedAlternative { return .blocked }
      if frame == .heading && !roles.contains(where: { reference.contains(" \($0):") }) { return .none }
      if frame == .preposition && !reference.contains(where: { ",:–—".contains($0) }) { return .none }
      return .blocked
    }
    let body = frame == .trailing ? precedingPayload : matched.payload
    let payload = TopicSegmenter.words(in: body)
    if cue(in: payload, at: 0) == nil {
      let words = payload.map(\.lowered)
      for (id, title) in titles where id != matched.id && !title.isEmpty {
        let name = TopicSegmenter.words(in: title).map(\.lowered)
        guard !name.isEmpty else { continue }
        if words.indices.contains(where: { words[$0...].starts(with: name) }) { return .blocked }
      }
    }
    return .explicit(matched.id, payload: body)
  }

  private static func containsQuotationOrAttribution(_ text: String, allowPossessive: Bool) -> Bool {
    for index in text.indices where "\"“”‘’'`:".contains(text[index]) {
      let next = text.index(after: index)
      guard index > text.startIndex, next < text.endIndex else { return true }
      let previous = text[text.index(before: index)]
      switch text[index] {
      case "'", "’":
        guard allowPossessive, previous.isLetter, text[next].lowercased() == "s" else { return true }
      case ":" where previous.isNumber && text[next].isNumber: continue
      default: return true
      }
    }
    return false
  }

  private static func normalized(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
  }

  private static func directivePayload(_ remainder: String, frame: Frame, requiresDelimiter: Bool) -> String? {
    var rest = remainder[...]
    var role = false
    if rest.first == " " {
      let word = rest.dropFirst().prefix(while: \.isLetter)
      if roles.contains(String(word)) {
        role = true
        rest = rest.dropFirst(word.count + 1)
      } else if roles.contains(where: { word.hasPrefix($0) }) {
        return nil
      }
    }
    if frame == .heading && !role { return nil }
    if rest.isEmpty { return !requiresDelimiter && (frame == .command || frame == .trailing) ? "" : nil }
    guard frame != .trailing else { return nil }
    let space = rest.first == " "
    if space { rest = rest.dropFirst() }
    guard let first = rest.first else { return nil }
    let delimiter = ":,–—".contains(first) || (space && rest.hasPrefix("- "))
    if delimiter {
      rest = rest.dropFirst()
      if rest.first == " " { rest = rest.dropFirst() }
    } else {
      guard !requiresDelimiter, space, frame != .heading else { return nil }
      if rest.hasPrefix("saying ") {
        rest = rest.dropFirst("saying ".count)
      } else if rest.hasPrefix("that ") {
        rest = rest.dropFirst("that ".count)
      } else {
        guard frame == .command || role else { return nil }
        if cue(in: TopicSegmenter.words(in: String(rest)), at: 0) == nil {
          if !role && (rest.contains(" saying ") || rest.contains(" — ") || rest.contains(" – ")
            || rest.contains(" - ") || rest.contains(",")) { return nil }
          if let colon = rest.firstIndex(of: ":") {
            guard rest[..<colon].last?.isNumber == true, rest[rest.index(after: colon)...].first?.isNumber == true
            else { return nil }
          }
        }
      }
    }
    guard let lead = rest.first, lead.isLetter || lead.isNumber else { return nil }
    return String(rest)
  }

  static func overrides(spans: [TopicSpan], titles: [TopicTitle]) -> [TopicCorrection] {
    guard !titles.isEmpty else { return [] }
    let tokenized = spans.map { TopicSegmenter.words(in: $0.text) }
    let mentioned = tokenized.map { TopicTitleMatcher.mentions(in: $0, titles: titles) }
    var result: [TopicCorrection] = []
    for index in spans.indices {
      let tokens = tokenized[index]
      guard let mentions = mentioned[index], !mentions.isEmpty else { continue }
      for position in tokens.indices {
        guard let cue = cue(in: tokens, at: position) else { continue }
        let after = position + cue.words.count
        guard let target = mentions.first(where: {
          $0.first >= after
            && $0.first - after <= maximumFillersBeforeTarget
            && tokens[after..<$0.first].allSatisfy { targetFillers.contains($0.lowered) }
        }) else { continue }

        guard !mentions.contains(where: { $0.first > target.last && $0.id != target.id }) else { continue }
        let before = mentions.filter { $0.last < position }
        if let firstBefore = before.first {
          guard before.count == 1, firstBefore.id != target.id,
            isDirectivePrefix(tokens[..<firstBefore.first], requiresVerb: !cue.isStrong),
            tokens[(firstBefore.last + 1)..<position].allSatisfy({ directiveFillers.contains($0.lowered) })
          else { continue }
          result.append(.init(
            destinationID: target.id, payloadSpan: index,
            payloadOffset: tokens[target.first].start, priorDirectiveSpan: nil
          ))
          break
        }

        guard index > 0,
          tokens[..<position].allSatisfy({ leadingFillers.contains($0.lowered) }),
          let previousMentions = mentioned[index - 1],
          let previousFirst = previousMentions.first
        else { continue }
        let previousTokens = tokenized[index - 1]
        guard previousMentions.count == 1,
          previousFirst.id != target.id,
          previousTokens.count <= maximumDirectiveWords,
          isDirectivePrefix(previousTokens[..<previousFirst.first], requiresVerb: true),
          previousTokens[(previousFirst.last + 1)...].allSatisfy({ directiveFillers.contains($0.lowered) })
        else { continue }
        result.append(.init(
          destinationID: target.id, payloadSpan: index,
          payloadOffset: tokens[target.first].start, priorDirectiveSpan: index - 1
        ))
        break
      }
    }
    return result
  }

  private static func cue(in tokens: [TopicWord], at position: Int) -> Cue? {
    cues.first { cue in
      let end = position + cue.words.count
      return end <= tokens.count
        && zip(cue.words, tokens[position...]).allSatisfy { $0 == $1.lowered }
        && !(cue.words.last == "rather" && end < tokens.count && tokens[end].lowered == "than")
    }
  }

  private static func isDirectivePrefix(_ tokens: ArraySlice<TopicWord>, requiresVerb: Bool) -> Bool {
    var hasVerb = false
    for token in tokens {
      if filingVerbs.contains(token.lowered), !hasVerb {
        hasVerb = true
      } else if !directiveFillers.contains(token.lowered) {
        return false
      }
    }
    return hasVerb || !requiresVerb
  }
}
