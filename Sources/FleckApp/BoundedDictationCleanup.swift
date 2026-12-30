import Foundation
import FleckCore

protocol IncrementalDictationCleaning: Sendable {
  var modelReadiness: CleanupModelReadiness { get }
  func clean(_ request: IncrementalCleanupRequest) async throws -> IncrementalCleanupDecision
}

extension IncrementalDictationCleaning {
  var modelReadiness: CleanupModelReadiness { .ready }
}

extension IncrementalTranscriptCleaner: IncrementalDictationCleaning {}

enum DictationCleanupBudget {
  static let deterministicFloor: Duration = .milliseconds(150)
  static let releaseCap: Duration = .milliseconds(1_000)
  static let modelReleaseCap: Duration = .milliseconds(850)
  static let modelWindow: Duration = .milliseconds(600)
}

struct DictationCleanupTiming: Equatable, Sendable {
  enum Helper: String, Sendable {
    case ready, cold, unavailable
    case notConsulted = "n/a"
  }

  var tier: String
  var accepted: Bool
  var duration: Duration
  var helper: Helper = .notConsulted
  var modelCalled = false
  var modelMilliseconds: Int?
  var budgetHit = false
  var budgetMilliseconds: Int?

  var line: String {
    "Fleck cleanup \(tier) accepted=\(accepted) duration=\(duration) helper=\(helper.rawValue)"
      + " model=\(modelCalled ? "called" : "skipped") gemma_ms=\(modelMilliseconds.map(String.init) ?? "-")"
      + " budget_hit=\(budgetHit) budget_ms=\(budgetMilliseconds.map(String.init) ?? "-")"
  }
}

struct BoundedDictationCleanup: IncrementalDictationCleaning, TranscriptCleaning {
  private let cleaner: (any IncrementalDictationCleaning)?
  private let clock: CleanupClock
  private let validator = FaithfulCleanupValidator()

  private static let maximumSpanLexemes = 80
  private static let maximumSpanBytes = 4 * 1024
  private static let maximumTranscriptBytes = 32 * 1024
  private static let terminal: Set<Character> = [".", "!", "?", "。", "！", "？", "…"]

  init(cleaner: (any IncrementalDictationCleaning)? = nil, clock: CleanupClock) {
    self.cleaner = cleaner
    self.clock = clock
  }

  func clean(_ rawTranscript: String) async throws -> String {
    let decision = try await clean(.init(
      baseline: rawTranscript,
      protectedForms: [],
      replacements: 0,
      deadline: clock.now().advanced(by: DictationCleanupBudget.deterministicFloor)
    ))
    if case .accepted(let text) = decision { return text }
    return rawTranscript
  }

  func clean(_ input: IncrementalCleanupRequest) async throws -> IncrementalCleanupDecision {
    try Task.checkCancellation()
    let request: IncrementalCleanupRequest
    if let releasedAt = input.releasedAt {
      request = .init(
        baseline: input.baseline, protectedForms: input.protectedForms, replacements: input.replacements,
        deadline: max(
          min(input.deadline, releasedAt.advanced(by: DictationCleanupBudget.releaseCap)),
          clock.now().advanced(by: DictationCleanupBudget.deterministicFloor)
        ),
        releasedAt: releasedAt
      )
    } else {
      request = input
    }
    guard clock.now() < request.deadline else { return .baseline(reason: .deadlineExpired) }
    guard request.baseline.utf8.count <= Self.maximumTranscriptBytes else {
      return .baseline(reason: .targetTooLarge)
    }

    guard let (spans, containsCommand) = spans(for: request) else {
      return .baseline(reason: .deadlineExpired)
    }
    if containsCommand && spans.contains(where: { !$0.endsAtSentenceBoundary }) {
      return .baseline(reason: .targetTooLarge)
    }
    var output = String()
    var hasAcceptedSpan = false
    var modelAttempted = false
    var helperState = DictationCleanupTiming.Helper.notConsulted
    var modelMilliseconds: Int?
    var budgetHit = false
    var budgetMilliseconds: Int?
    #if DEBUG
    let cleanupStart = ContinuousClock.now
    var acceptedModelEdit = false
    defer {
      if ProcessInfo.processInfo.environment["FLECK_DEBUG_CLEANUP_TIMING"] == "1" {
        print(DictationCleanupTiming(
          tier: acceptedModelEdit ? "model" : (modelAttempted ? "fallback" : "deterministic"),
          accepted: hasAcceptedSpan,
          duration: cleanupStart.duration(to: .now),
          helper: helperState,
          modelCalled: modelAttempted,
          modelMilliseconds: modelMilliseconds,
          budgetHit: budgetHit,
          budgetMilliseconds: budgetMilliseconds
        ).line)
      }
    }
    #endif
    guard let cleaner else {
      let decision = try applyRules(spans, request: request)
      if case .accepted(let text) = decision { hasAcceptedSpan = text != request.baseline }
      return decision
    }
    var openSentenceMayBeQuestion = false
    var fallback: IncrementalCleanupDecision = .baseline(reason: .targetTooLarge)
    for span in spans {
      try Task.checkCancellation()
      guard clock.now() < request.deadline else {
        output += span.original
        fallback = .baseline(reason: .deadlineExpired)
        continue
      }
      if span.containsSplitCommand {
        output += span.original
        continue
      }
      if span.beginsAtSentenceBoundary { openSentenceMayBeQuestion = false }
      if !span.endsAtSentenceBoundary {
        openSentenceMayBeQuestion = DictationDeterministicFormat.trailingSentenceMayBeQuestion(
          span.baseline,
          beginsSentence: span.beginsAtSentenceBoundary
        ) ?? openSentenceMayBeQuestion
      }
      guard span.lexemeCount > 0,
            span.lexemeCount <= Self.maximumSpanLexemes,
            span.baseline.utf8.count <= Self.maximumSpanBytes else {
        output += span.original
        continue
      }
      var working = SpeechRestartCleanup.clean(
        span.baseline, protectedForms: span.protectedForms, beginsSentence: span.beginsAtSentenceBoundary
      )
      let resolution = PersonalDictionaryResolution(
        baseline: working,
        protectedForms: span.protectedForms,
        replacements: request.replacements
      )
      var hasFiller = working != span.baseline
      if let deterministic = validator.deterministicFillerFallback(against: resolution) {
        hasFiller = true
        working = deterministic
      }
      let formatted = DictationDeterministicFormat.format(
        working,
        protectedForms: span.protectedForms,
        beginsSentence: span.beginsAtSentenceBoundary,
        endsSentence: span.endsAtSentenceBoundary,
        mayFinishFillerEditWithPeriod: hasFiller && !openSentenceMayBeQuestion
      )
      if formatted != working,
         case .accepted = validator.validate(candidate: formatted, against: .init(
           baseline: working, protectedForms: span.protectedForms, replacements: request.replacements
         )) {
        working = formatted
      }
      if working != span.baseline {
        let preservesDeterministic = working.utf8.count <= Self.maximumSpanBytes
          && PersonalDictionaryResolver.cleanupPreserves(span.protectedForms, in: working)
          && Self.preservesContent(of: span.baseline, in: working, deterministic: true)
        if !preservesDeterministic {
          guard !hasFiller else {
            output += span.original
            fallback = .serviceFallback
            continue
          }
          working = span.baseline
        }
      }
      let isComplete = DictationDeterministicFormat.isComplete(
        working,
        beginsSentence: span.beginsAtSentenceBoundary,
        endsSentence: span.endsAtSentenceBoundary
      )
      let decision: IncrementalCleanupDecision
      let isDeterministic = hasFiller || isComplete
      if isDeterministic {
        decision = .accepted(working)
      } else if span.isStableSentenceGroup, !modelAttempted, helperState == .notConsulted,
                clock.now() < request.deadline {
        switch cleaner.modelReadiness {
        case .ready: helperState = .ready
        case .cold: helperState = .cold
        case .unavailable: helperState = .unavailable
        }
        guard helperState == .ready else {
          hasAcceptedSpan = append(span, working, to: &output) || hasAcceptedSpan
          fallback = .baseline(reason: .backendUnavailable)
          continue
        }
        modelAttempted = true
        let modelStart = clock.now()
        do {
          let modelDeadline = request.releasedAt.map {
            min(
              input.deadline,
              $0.advanced(by: DictationCleanupBudget.modelReleaseCap),
              modelStart.advanced(by: DictationCleanupBudget.modelWindow)
            )
          } ?? request.deadline
          budgetMilliseconds = Self.milliseconds(modelStart.duration(to: modelDeadline))
          let modelRequest = IncrementalCleanupRequest(
            baseline: working,
            protectedForms: span.protectedForms,
            replacements: request.replacements,
            deadline: modelDeadline,
            formatOnly: input.releasedAt != nil
          )
          decision = try await runWithinDictationDeadline(
            after: clock.now().duration(to: modelDeadline), finishOnCancellation: true
          ) {
            try await cleaner.clean(modelRequest)
          }
          modelMilliseconds = Self.milliseconds(modelStart.duration(to: clock.now()))
          guard clock.now() < modelDeadline else { throw DictationDeadlineExceeded.expired }
        } catch is CancellationError {
          throw CancellationError()
        } catch {
          try Task.checkCancellation()
          modelMilliseconds = Self.milliseconds(modelStart.duration(to: clock.now()))
          budgetHit = error is DictationDeadlineExceeded
          hasAcceptedSpan = append(span, working, to: &output) || hasAcceptedSpan
          fallback = clock.now() < request.deadline
            ? .serviceFallback : .baseline(reason: .deadlineExpired)
          continue
        }
      } else {
        hasAcceptedSpan = append(span, working, to: &output) || hasAcceptedSpan
        continue
      }
      try Task.checkCancellation()
      guard clock.now() < request.deadline else {
        hasAcceptedSpan = append(span, working, to: &output) || hasAcceptedSpan
        fallback = .baseline(reason: .deadlineExpired)
        continue
      }
      switch decision {
      case .accepted(let candidate):
        let text = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        let preservesContent = text.utf8.count <= Self.maximumSpanBytes
          && PersonalDictionaryResolver.cleanupPreserves(span.protectedForms, in: text)
          && Self.preservesContent(
            of: isDeterministic ? span.baseline : working,
            in: text,
            deterministic: isDeterministic
          )
        if clock.now() >= request.deadline {
          hasAcceptedSpan = append(span, working, to: &output) || hasAcceptedSpan
          fallback = .baseline(reason: .deadlineExpired)
        } else if preservesContent {
          #if DEBUG
          if !isDeterministic { acceptedModelEdit = true }
          #endif
          output += span.leading + text + span.trailing
          hasAcceptedSpan = true
        } else {
          hasAcceptedSpan = append(span, working, to: &output) || hasAcceptedSpan
          fallback = .serviceFallback
        }
      case .baseline, .serviceFallback:
        hasAcceptedSpan = append(span, working, to: &output) || hasAcceptedSpan
        fallback = decision
      }
    }
    try Task.checkCancellation()
    guard hasAcceptedSpan else { return fallback }
    guard PersonalDictionaryResolver.cleanupPreserves(request.protectedForms, in: output) else {
      return .baseline(reason: .validationRejected)
    }
    return .accepted(output)
  }

  private func applyRules(
    _ spans: [Span], request: IncrementalCleanupRequest
  ) throws -> IncrementalCleanupDecision {
    var output = ""
    for span in spans {
      try Task.checkCancellation()
      guard clock.now() < request.deadline else { return .baseline(reason: .deadlineExpired) }
      guard span.isStableSentenceGroup, !span.containsSplitCommand,
            span.lexemeCount <= Self.maximumSpanLexemes,
            span.baseline.utf8.count <= Self.maximumSpanBytes else {
        return .baseline(reason: .targetTooLarge)
      }
      let original = PersonalDictionaryResolution(
        baseline: span.baseline, protectedForms: span.protectedForms, replacements: request.replacements
      )
      let withoutHesitations = validator.guardedHesitationCandidate(against: original)
        ?? span.baseline
      let formatted = DictationDeterministicFormat.format(
        withoutHesitations,
        protectedForms: span.protectedForms,
        beginsSentence: true,
        endsSentence: true
      )
      if formatted != span.baseline {
        let formattingBaseline = PersonalDictionaryResolution(
          baseline: withoutHesitations, protectedForms: span.protectedForms, replacements: request.replacements
        )
        guard formatted.utf8.count <= Self.maximumSpanBytes,
              Self.preservesContent(of: span.baseline, in: formatted, deterministic: true),
              case .accepted = validator.validate(
                candidate: formatted, against: formattingBaseline, guardedHesitationsOnly: true
              ) else { return .baseline(reason: .validationRejected) }
      }
      output += span.leading + formatted + span.trailing
    }
    try Task.checkCancellation()
    guard PersonalDictionaryResolver.cleanupPreserves(request.protectedForms, in: output) else {
      return .baseline(reason: .validationRejected)
    }
    guard clock.now() < request.deadline else { return .baseline(reason: .deadlineExpired) }
    return .accepted(output)
  }

  private static func milliseconds(_ duration: Duration) -> Int {
    let parts = duration.components
    return Int(parts.seconds) * 1_000 + Int(parts.attoseconds / 1_000_000_000_000_000)
  }

  private func append(_ span: Span, _ working: String, to output: inout String) -> Bool {
    guard working != span.baseline else {
      output += span.original
      return false
    }
    output += span.leading + working + span.trailing
    return true
  }

  private struct Span {
    let leading: String
    let baseline: String
    let trailing: String
    let protectedForms: [String]
    let lexemeCount: Int
    let beginsAtSentenceBoundary: Bool
    let endsAtSentenceBoundary: Bool
    let containsSplitCommand: Bool

    var original: String { leading + baseline + trailing }
    var isStableSentenceGroup: Bool { beginsAtSentenceBoundary && endsAtSentenceBoundary }
  }

  private struct Cut {
    let end: Int
    let count: Int
    let position: String.Index
    let sentenceBoundary: Bool
  }

  private struct DictionaryMatch {
    let range: Range<String.Index>
    let form: String
  }

  private func spans(for request: IncrementalCleanupRequest) -> (spans: [Span], containsCommand: Bool)? {
    let baseline = request.baseline
    let lexemes = CleanupLexeme.scan(baseline)
    let commandStart = CleanupProtectedSpan.firstCommandStart(in: lexemes)
    var matches: [DictionaryMatch] = []
    for form in Set(request.protectedForms) where !form.isEmpty {
      var start = baseline.startIndex
      while start < baseline.endIndex {
        guard clock.now() < request.deadline else { return nil }
        guard let range = baseline.range(of: form, range: start..<baseline.endIndex) else { break }
        let contextStart = range.lowerBound == baseline.startIndex
          ? range.lowerBound : baseline.index(before: range.lowerBound)
        let contextEnd = range.upperBound == baseline.endIndex
          ? range.upperBound : baseline.index(after: range.upperBound)
        if PersonalDictionaryResolver.cleanupPreserves(
          [form],
          in: String(baseline[contextStart..<contextEnd])
        ) {
          matches.append(DictionaryMatch(range: range, form: form))
        }
        start = baseline.index(after: range.lowerBound)
      }
    }
    matches.sort {
      if $0.range.lowerBound != $1.range.lowerBound {
        return $0.range.lowerBound < $1.range.lowerBound
      }
      if $0.range.upperBound != $1.range.upperBound {
        return $0.range.upperBound > $1.range.upperBound
      }
      return $0.form < $1.form
    }

    var position = baseline.startIndex
    var furthestMatchEnd = position
    var matchIndex = 0
    var count = 0
    var quoteCloser: String?
    var backtickRun: Int?
    var cuts = [Cut(end: 0, count: 0, position: position, sentenceBoundary: true)]
    for (index, lexeme) in lexemes.enumerated() {
      position = baseline.index(position, offsetBy: lexeme.original.count)
      if lexeme.isLexical { count += 1 }
      if lexeme.original.contains("`"), quoteCloser == nil {
        var run = 0
        for character in lexeme.original + " " {
          if character == "`" {
            run += 1
          } else if run > 0 {
            if backtickRun == run { backtickRun = nil }
            else if backtickRun == nil { backtickRun = run }
            run = 0
          }
        }
      } else if lexeme.kind == .punctuation, backtickRun == nil {
        if quoteCloser == lexeme.original {
          quoteCloser = nil
        } else if quoteCloser == nil {
          quoteCloser = ["\"": "\"", "“": "”", "'": "'", "‘": "’"][lexeme.original]
        }
      }
      let end = index + 1
      guard lexeme.kind == .whitespace, end < lexemes.count,
            quoteCloser == nil, backtickRun == nil else { continue }
      while matchIndex < matches.count, matches[matchIndex].range.lowerBound < position {
        furthestMatchEnd = max(furthestMatchEnd, matches[matchIndex].range.upperBound)
        matchIndex += 1
      }
      guard furthestMatchEnd <= position else { continue }
      let terminalBeforeCut = index > 0
        && (DictationDeterministicFormat.isSentenceTerminal(index - 1, in: lexemes)
            || ["。", "！", "？", "…"].contains(lexemes[index - 1].original))
      if !terminalBeforeCut {
        let before = index > 1 && lexemes[index - 1].original == "," ? index - 2 : index - 1
        if FaithfulCleanupValidator.isEnglishHesitation(lexemes[end])
            || (before >= 0 && FaithfulCleanupValidator.isEnglishHesitation(lexemes[before])) {
          continue
        }
      }
      cuts.append(Cut(end: end, count: count, position: position, sentenceBoundary: terminalBeforeCut))
    }
    cuts.append(Cut(end: lexemes.count, count: count, position: position, sentenceBoundary: true))

    var spans: [Span] = []
    var start = 0
    matchIndex = 0
    while start < cuts.count - 1 {
      let first = cuts[start]
      var cursor = start + 1
      var lastSentenceCut: Int?
      while cursor < cuts.count,
            cuts[cursor].count - first.count <= Self.maximumSpanLexemes {
        if cuts[cursor].sentenceBoundary { lastSentenceCut = cursor }
        cursor += 1
      }
      let end = lastSentenceCut ?? (cursor > start + 1 ? cursor - 1 : cursor)
      let last = cuts[end]
      let range = first.end..<last.end
      let slice = lexemes[range]
      let contentStart = slice.firstIndex { $0.kind != .whitespace } ?? slice.endIndex
      let contentEnd = slice.lastIndex { $0.kind != .whitespace }.map { $0 + 1 } ?? slice.endIndex
      let text = slice[contentStart..<contentEnd].map(\.original).joined()
      var forms: [String] = []
      while matchIndex < matches.count, matches[matchIndex].range.lowerBound < last.position {
        forms.append(matches[matchIndex].form)
        matchIndex += 1
      }
      spans.append(Span(
        leading: slice[..<contentStart].map(\.original).joined(),
        baseline: text,
        trailing: slice[contentEnd...].map(\.original).joined(),
        protectedForms: forms,
        lexemeCount: last.count - first.count,
        beginsAtSentenceBoundary: first.sentenceBoundary,
        endsAtSentenceBoundary: last.sentenceBoundary,
        containsSplitCommand: commandStart.map {
          range.upperBound > $0 && (range.lowerBound > $0 || range.upperBound < lexemes.count)
        } ?? false
      ))
      start = end
    }
    return (spans, commandStart != nil)
  }

  private static func exactTokens(in text: String) -> [String] {
    text.split(whereSeparator: \.isWhitespace).compactMap { run in
      let core = run.drop(while: { "\"“‘(".contains($0) })
        .reversed().drop(while: { ".,;:!?。！？…\"”’)".contains($0) }).reversed()
      let identifier = core.contains(where: \.isNumber)
        || core.contains(where: { "-_/.:+#@`=\\".contains($0) })
        || core.dropFirst().contains(where: \.isUppercase)
      return identifier ? String(core) : nil
    }
  }

  private static func preservesContent(
    of baseline: String,
    in candidate: String,
    deterministic: Bool
  ) -> Bool {
    guard !candidate.isEmpty, exactTokens(in: baseline) == exactTokens(in: candidate) else {
      return false
    }
    if deterministic { return true }
    let original = CleanupLexeme.scan(baseline)
    let edited = CleanupLexeme.scan(candidate)
    let words = original.filter(\.isLexical)
    let edits = edited.filter(\.isLexical)
    guard words.count == edits.count,
          zip(words, edits).allSatisfy({ source, edit in
            source.original.utf8.elementsEqual(edit.original.utf8)
              || (source.kind == .word && source.original.first?.isLowercase == true
                && (source.original.prefix(1).uppercased() + source.original.dropFirst())
                  .utf8.elementsEqual(edit.original.utf8))
          }) else { return false }
    func intent(_ tokens: [CleanupLexeme]) -> [String] {
      var ordinal = 0
      return tokens.compactMap { token in
        if token.isLexical { ordinal += 1 }
        return ["?", "!", "？", "！"].contains(token.original) ? "\(ordinal):\(token.original)" : nil
      }
    }
    guard intent(original) == intent(edited) else { return false }

    let hasNegation = CleanupProtectedSpan.extract(from: baseline, protectedForms: []).contains {
      $0.category == .negation
    } || original.contains {
      let word = $0.canonical.replacingOccurrences(of: "’", with: "'")
      return word.hasSuffix("n't") || ["neither", "nor", "nothing", "nobody", "none", "nowhere"].contains(word)
    }
    guard hasNegation else { return true }
    let baselinePunctuation = original.filter { $0.kind != .whitespace }.map(\.canonical)
    var candidatePunctuation = edited.filter { $0.kind != .whitespace }.map(\.canonical)
    if baseline.last.map({ terminal.contains($0) }) != true, candidatePunctuation.last == "." {
      candidatePunctuation.removeLast()
    }
    return baselinePunctuation == candidatePunctuation
  }
}
