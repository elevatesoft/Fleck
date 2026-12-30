import Foundation

public enum PersonalDictionaryResolverError: Error, Equatable, Sendable {
  case invalidEntries
}

public struct PersonalDictionaryResolution: Equatable, Sendable {
  public let baseline: String
  public let protectedForms: [String]
  public let replacements: Int
  public let dictionaryRevision: UInt64?
  public let dictionaryContentDigest: String?
  public let appliedEntryIDs: [UUID]
  public let vocabularySwaps: [VocabularySwap]
  /// The raw transcript with only accepted explicit dictionary replacements applied,
  /// for routing title evidence. Nil when no explicit replacement was accepted.
  public let trustedRoutingText: String?

  public init(
    baseline: String,
    protectedForms: [String],
    replacements: Int,
    dictionaryRevision: UInt64? = nil,
    dictionaryContentDigest: String? = nil,
    appliedEntryIDs: [UUID] = [],
    vocabularySwaps: [VocabularySwap] = [],
    trustedRoutingText: String? = nil
  ) {
    self.baseline = baseline
    self.protectedForms = protectedForms
    self.replacements = replacements
    self.dictionaryRevision = dictionaryRevision
    self.dictionaryContentDigest = dictionaryContentDigest
    self.appliedEntryIDs = appliedEntryIDs
    self.vocabularySwaps = vocabularySwaps
    self.trustedRoutingText = trustedRoutingText
  }
}

/// What the audio check settled about the text it wrote. Beta.26's step may write one of the
/// words the check was given only over the words it left open, or where it would have replaced
/// a saved correction in the text as heard and the check left those words alone.
public struct VocabularyAudioDecision: Equatable, Sendable {
  public let terms: Set<String>
  /// The text before the check's swaps.
  public let heard: String
  public let swaps: [VocabularyAudioPick.Swap]
  /// Indices into the space-separated words of the text the check wrote.
  public let openWords: [Range<Int>]

  public init(
    terms: Set<String>, heard: String, swaps: [VocabularyAudioPick.Swap] = [],
    openWords: [Range<Int>] = []
  ) {
    self.terms = terms
    self.heard = heard
    self.swaps = swaps
    self.openWords = openWords
  }
}

public enum PersonalDictionaryResolver {
  public static func resolve(
    _ rawTranscript: String,
    entries: [PersonalDictionaryEntry]
  ) throws -> PersonalDictionaryResolution {
    guard !rawTranscript.isEmpty else {
      return PersonalDictionaryResolution(
        baseline: rawTranscript,
        protectedForms: [],
        replacements: 0
      )
    }

    var claims: [String: [AliasCandidate]] = [:]
    var preferredForms = Set<String>()
    for entry in entries where entry.isEnabled {
      guard entry.validationIssues.isEmpty else {
        throw PersonalDictionaryResolverError.invalidEntries
      }
      preferredForms.insert(entry.preferredForm)
      for alias in entry.aliases {
        claims[PersonalDictionaryText.normalized(alias), default: []].append(
          AliasCandidate(
            alias: alias,
            normalized: PersonalDictionaryText.normalized(alias),
            preferredForm: entry.preferredForm,
            entryID: entry.id
          )
        )
      }
    }

    let candidates = claims.values
      .flatMap { claim in
        claim.map { candidate in
          var candidate = candidate
          candidate.isAmbiguous = claim.count > 1
          return candidate
        }
      }
      .sorted { lhs, rhs in
        let leftLength = lhs.alias.unicodeScalars.count
        let rightLength = rhs.alias.unicodeScalars.count
        if leftLength != rightLength { return leftLength > rightLength }
        if lhs.normalized != rhs.normalized {
          return PersonalDictionaryText.stableStringLess(lhs.normalized, rhs.normalized)
        }
        if lhs.alias != rhs.alias {
          return PersonalDictionaryText.stableStringLess(lhs.alias, rhs.alias)
        }
        return lhs.entryID.uuidString < rhs.entryID.uuidString
      }

    return resolve(
      rawTranscript,
      candidates: candidates,
      preferredForms: preferredForms,
      dictionaryRevision: nil,
      dictionaryContentDigest: nil
    )
  }

  public static func resolve(
    _ rawTranscript: String,
    compiled: CompiledPersonalDictionary,
    noteTitles: [String]? = nil,
    audioDecision: VocabularyAudioDecision? = nil,
    editLearning: VocabularyEditLearningState? = nil
  ) -> PersonalDictionaryResolution {
    return resolve(
      rawTranscript,
      candidates: resolverCandidates(compiled, editLearning: editLearning),
      preferredForms: Set(compiled.protectedLexicon),
      dictionaryRevision: compiled.revision,
      dictionaryContentDigest: compiled.contentDigest,
      noteTitles: noteTitles,
      audioDecision: audioDecision
    )
  }

  public static func explicitReplacementSpans(
    in text: String,
    compiled: CompiledPersonalDictionary,
    editLearning: VocabularyEditLearningState
  ) -> [ClosedRange<Int>] {
    let candidates = resolverCandidates(compiled, editLearning: editLearning)
    guard candidates.contains(where: \.isExplicit) else { return [] }
    return applicableMatches(
      in: text, candidates: candidates, preferredForms: Set(compiled.protectedLexicon),
      isCompiledResolution: true
    ).compactMap { match, eligibility in
      eligibility == .explicit ? words(of: match.range, in: text) : nil
    }
  }

  private static func resolverCandidates(
    _ compiled: CompiledPersonalDictionary, editLearning: VocabularyEditLearningState?
  ) -> [AliasCandidate] {
    var variants: [AliasCandidate] = []
    let candidates = compiled.resolverRules.map { rule in
      let explicit: Bool
      let typedPreferred = rule.isManualPreferred
        && editLearning.map { !$0.learned.contains(.init(entryID: rule.entryID, alias: rule.exactForm)) } == true
      if let origin = rule.aliasOrigin, let editLearning,
         rule.exactForm != rule.preferredForm {
        let spelling = VocabularyLearnedSpelling(entryID: rule.entryID, alias: rule.exactForm)
        explicit = !editLearning.learned.contains(spelling)
          && (origin == .manual || editLearning.typed.contains(spelling))
      } else {
        explicit = typedPreferred
      }
      if typedPreferred, !rule.preferredParts.isEmpty {
        let alias = rule.preferredParts.joined(separator: " ")
        variants.append(AliasCandidate(
          alias: alias, normalized: PersonalDictionaryText.normalized(alias), preferredForm: rule.preferredForm,
          entryID: rule.entryID, isExplicit: true, isTypedPreferred: true, preferredParts: rule.preferredParts
        ))
      }
      return AliasCandidate(
        alias: rule.exactForm,
        normalized: rule.canonicalClaim,
        preferredForm: rule.preferredForm,
        entryID: rule.entryID,
        isAmbiguous: rule.isBlocker,
        isCorrection: rule.isCorrection,
        isExplicit: explicit,
        isTypedPreferred: typedPreferred
      )
    }
    guard !variants.isEmpty else { return candidates }
    return (candidates + variants).sorted {
      let left = $0.alias.unicodeScalars.count
      let right = $1.alias.unicodeScalars.count
      if left != right { return left > right }
      if $0.normalized != $1.normalized {
        return PersonalDictionaryText.stableStringLess($0.normalized, $1.normalized)
      }
      if $0.alias != $1.alias { return PersonalDictionaryText.stableStringLess($0.alias, $1.alias) }
      return $0.entryID.uuidString < $1.entryID.uuidString
    }
  }

  static func preferredWordParts(_ exact: String) -> [String] {
    guard exact.allSatisfy(\.isLetter) else { return [] }
    var start = exact.startIndex
    var parts: [String] = []
    for index in exact.indices.dropFirst() where exact[index].isUppercase {
      let previous = exact[exact.index(before: index)]
      let next = exact.index(after: index)
      if previous.isLowercase || (previous.isUppercase && next < exact.endIndex && exact[next].isLowercase) {
        parts.append(String(exact[start..<index]))
        start = index
      }
    }
    guard !parts.isEmpty else { return [] }
    parts.append(String(exact[start...]))
    return parts
  }

  private static func resolve(
    _ rawTranscript: String,
    candidates: [AliasCandidate],
    preferredForms: Set<String>,
    dictionaryRevision: UInt64?,
    dictionaryContentDigest: String?,
    noteTitles: [String]? = nil,
    audioDecision: VocabularyAudioDecision? = nil
  ) -> PersonalDictionaryResolution {
    guard !rawTranscript.isEmpty else {
      return PersonalDictionaryResolution(
        baseline: rawTranscript,
        protectedForms: [],
        replacements: 0,
        dictionaryRevision: dictionaryRevision,
        dictionaryContentDigest: dictionaryContentDigest
      )
    }

    let isCompiledResolution = dictionaryRevision != nil
    let applicable = applicableMatches(
      in: rawTranscript, candidates: candidates, preferredForms: preferredForms,
      isCompiledResolution: isCompiledResolution, noteTitles: noteTitles
    )
    var baseline = String()
    baseline.reserveCapacity(rawTranscript.utf8.count)
    var replacements = 0
    var appliedEntryIDs: [UUID] = []
    var copiedThrough = rawTranscript.startIndex
    var recased: [(offset: Int, term: String, spoken: String)] = []
    var explicitOffsets: [Range<Int>] = []
    var explicitReplacements: [(range: Range<String.Index>, preferredForm: String)] = []
    // One flag per space-separated word, kept in step with the text as words are replaced.
    var openWords = audioDecision.map { decision in
      rawTranscript.components(separatedBy: " ").indices.map { word in
        decision.openWords.contains { $0.contains(word) }
      }
    } ?? []
    func isSettled(_ term: String, over range: Range<String.Index>, in text: String) -> Bool {
      guard let audioDecision, audioDecision.terms.contains(term) else { return false }
      return !openWords[words(of: range, in: text)].allSatisfy { $0 }
    }
    lazy var corrections = audioDecision.map { decision in
      heardCorrections(
        decision,
        matches: decision.swaps.isEmpty ? applicable : applicableMatches(
          in: decision.heard, candidates: candidates, preferredForms: preferredForms,
          isCompiledResolution: isCompiledResolution, noteTitles: noteTitles
        )
      )
    } ?? []
    func isHeardCorrection(_ match: AliasMatch) -> Bool {
      corrections.contains(SavedCorrection(
        words: words(of: match.range, in: rawTranscript),
        alias: match.candidate.alias, entryID: match.candidate.entryID
      ))
    }
    var replaced: [(words: ClosedRange<Int>, term: String)] = []
    for (match, eligibility) in applicable {
      guard eligibility == .explicit
        || !isSettled(match.candidate.preferredForm, over: match.range, in: rawTranscript)
        || isHeardCorrection(match)
      else { continue }
      if audioDecision != nil {
        replaced.append((words(of: match.range, in: rawTranscript), match.candidate.preferredForm))
      }
      baseline += rawTranscript[copiedThrough..<match.range.lowerBound]
      if eligibility == .explicit {
        let start = baseline.utf8.count
        explicitOffsets.append(start..<start + match.candidate.preferredForm.utf8.count)
        explicitReplacements.append((match.range, match.candidate.preferredForm))
      }
      if eligibility == .typed, match.candidate.alias == match.candidate.preferredForm {
        recased.append((
          baseline.utf8.count, match.candidate.preferredForm, String(rawTranscript[match.range])
        ))
      }
      baseline += match.candidate.preferredForm
      copiedThrough = match.range.upperBound
      replacements += 1
      if isCompiledResolution {
        appliedEntryIDs.append(match.candidate.entryID)
      }
    }

    baseline += rawTranscript[copiedThrough..<rawTranscript.endIndex]
    if replacements == 0 {
      baseline = rawTranscript
    }
    var trustedRoutingText: String?
    if !explicitReplacements.isEmpty {
      var text = String()
      text.reserveCapacity(rawTranscript.utf8.count)
      var trustedCopiedThrough = rawTranscript.startIndex
      for replacement in explicitReplacements {
        text += rawTranscript[trustedCopiedThrough..<replacement.range.lowerBound]
        text += replacement.preferredForm
        trustedCopiedThrough = replacement.range.upperBound
      }
      text += rawTranscript[trustedCopiedThrough..<rawTranscript.endIndex]
      trustedRoutingText = text
    }
    var protectedTerms = preferredForms.union(builtInProtectedForms)
    var vocabularySwaps: [VocabularySwap] = []
    if isCompiledResolution, let noteTitles {
      let blocked = codeLiteralRanges(in: baseline).map(\.content) + quotedPathRanges(in: baseline)
        + explicitOffsets.map {
          baseline.utf8.index(baseline.startIndex, offsetBy: $0.lowerBound)
            ..< baseline.utf8.index(baseline.startIndex, offsetBy: $0.upperBound)
        }
      let soundAlikes = VocabularySoundAlike.replacements(
        in: baseline, terms: protectedTerms, noteTitles: noteTitles, blocked: blocked
      )
      for (span, term) in replaced.reversed() {
        let open = openWords[span].allSatisfy { $0 }
        openWords.replaceSubrange(
          span, with: repeatElement(open, count: term.components(separatedBy: " ").count)
        )
      }
      let accepted = soundAlikes.replacements.filter {
        !isSettled($0.term, over: $0.range, in: baseline)
      }
      vocabularySwaps = VocabularySwap.provenance(
        of: accepted.map { ($0.range, $0.term) }, in: baseline
      )
      for (offset, term, spoken) in recased {
        let position = baseline.utf8.index(baseline.startIndex, offsetBy: offset)
        let found = VocabularySwap.standaloneOccurrences(of: term, in: baseline)
        let swapped = accepted.filter { $0.term == term }
        vocabularySwaps.append(VocabularySwap(
          term: term, spoken: spoken,
          occurrence: found.filter { $0.lowerBound < position }.count
            + swapped.filter { $0.range.lowerBound < position }.count,
          termOccurrences: found.count + swapped.count
        ))
      }
      for soundAlike in accepted.reversed() {
        baseline.replaceSubrange(soundAlike.range, with: soundAlike.term)
      }
      replacements += accepted.count
      protectedTerms.formUnion(soundAlikes.guardedWords)
    }
    let protectedForms = protectedOccurrences(
      in: baseline,
      preferredForms: protectedTerms,
      preserveObservedCase: isCompiledResolution
    )
    return PersonalDictionaryResolution(
      baseline: baseline,
      protectedForms: protectedForms,
      replacements: replacements,
      dictionaryRevision: dictionaryRevision,
      dictionaryContentDigest: dictionaryContentDigest,
      appliedEntryIDs: appliedEntryIDs,
      vocabularySwaps: vocabularySwaps,
      trustedRoutingText: trustedRoutingText
    )
  }

  private typealias EligibleMatch = (match: AliasMatch, eligibility: ReplacementEligibility)

  private static func applicableMatches(
    in text: String,
    candidates: [AliasCandidate],
    preferredForms: Set<String>,
    isCompiledResolution: Bool,
    noteTitles: [String]? = nil
  ) -> [EligibleMatch] {
    let codeLiterals = isCompiledResolution ? codeLiteralRanges(in: text) : []
    let quotedPaths = isCompiledResolution ? quotedPathRanges(in: text) : []
    lazy var quotedLiterals = quotedPathRanges(in: text, allQuoted: true)
    lazy var titleSpans = exactPreferredOccurrences(
      in: text, sentence: text.startIndex..<text.endIndex,
      forms: Set(noteTitles ?? []), options: .caseInsensitive
    )
    let typedSplits: [UUID: AliasCandidate] = Dictionary(uniqueKeysWithValues: candidates.compactMap { candidate in
      candidate.preferredParts.isEmpty ? nil : (candidate.entryID, candidate)
    })
    var eligible: [(match: AliasMatch, eligibility: ReplacementEligibility)] = []
    var nextCodeLiteral = 0
    var nextQuotedPath = 0
    var index = text.startIndex

    while index < text.endIndex {
      guard let match = match(
        in: text,
        at: index,
        candidates: candidates,
        typedSplits: typedSplits
      ) else {
        index = text.index(after: index)
        continue
      }

      index = match.range.upperBound
      guard !match.candidate.isAmbiguous else { continue }
      while nextQuotedPath < quotedPaths.count,
            quotedPaths[nextQuotedPath].upperBound <= match.range.lowerBound {
        nextQuotedPath += 1
      }
      if nextQuotedPath < quotedPaths.count, quotedPaths[nextQuotedPath].overlaps(match.range) {
        continue
      }
      while nextCodeLiteral < codeLiterals.count,
            codeLiterals[nextCodeLiteral].content.upperBound <= match.range.lowerBound {
        nextCodeLiteral += 1
      }
      let codeLiteral = nextCodeLiteral < codeLiterals.count
        && codeLiterals[nextCodeLiteral].content.overlaps(match.range)
        ? codeLiterals[nextCodeLiteral] : nil
      if match.candidate.isTypedPreferred,
         codeLiteral != nil || quotedLiterals.contains(where: { $0.overlaps(match.range) })
           || (!match.candidate.preferredParts.isEmpty && titleSpans.contains { $0.range.overlaps(match.range) }) {
        continue
      }
      let eligibility = isCompiledResolution
        ? replacementEligibility(match, in: text, codeLiteral: codeLiteral)
        : .independent
      if eligibility != .blocked {
        eligible.append((match, eligibility))
      }
    }

    if eligible.contains(where: { $0.eligibility == .typed || $0.eligibility == .explicit }) {
      removeUnsafeTypedCorrections(from: &eligible, in: text, preferredForms: preferredForms)
    }

    let contextualStarts = contextualReplacementStarts(
      in: text, eligible: eligible, preferredForms: preferredForms, quotedPaths: quotedPaths
    )
    return eligible.filter {
      $0.eligibility != .contextual || contextualStarts.contains($0.match.range.lowerBound)
    }
  }

  private struct SavedCorrection: Hashable {
    let words: ClosedRange<Int>
    let alias: String
    let entryID: UUID
  }

  /// The saved corrections this step would have replaced in the text as heard, outside the
  /// check's swaps, placed in the text the check wrote.
  private static func heardCorrections(
    _ decision: VocabularyAudioDecision, matches: [EligibleMatch]
  ) -> Set<SavedCorrection> {
    Set(matches.compactMap { match, _ in
      let candidate = match.candidate
      let heard = words(of: match.range, in: decision.heard)
      guard candidate.alias != candidate.preferredForm,
            !decision.swaps.contains(where: { ($0.start..<$0.start + $0.count).overlaps(heard) })
      else { return nil }
      let shift = VocabularyAudioPick.shift(at: heard.lowerBound, after: decision.swaps)
      return SavedCorrection(
        words: heard.lowerBound + shift...heard.upperBound + shift,
        alias: candidate.alias, entryID: candidate.entryID
      )
    })
  }

  static let builtInProtectedForms: Set<String> = ["Fleck"]

  /// The space-separated words a range touches.
  private static func words(of range: Range<String.Index>, in text: String) -> ClosedRange<Int> {
    let spaces = { (part: Substring) in part.utf8.reduce(0) { $1 == 32 ? $0 + 1 : $0 } }
    let first = spaces(text[..<range.lowerBound])
    return first...first + spaces(text[range])
  }

  public static func cleanupPreserves(
    _ protectedForms: [String],
    in candidate: String
  ) -> Bool {
    var requiredCounts: [String: Int] = [:]
    for form in protectedForms where !form.isEmpty {
      requiredCounts[form, default: 0] += 1
    }
    for (form, count) in requiredCounts {
      guard safeOccurrenceCount(of: form, in: candidate) >= count else {
        return false
      }
    }
    return true
  }

  public static func contextualStrings(
    entries: [PersonalDictionaryEntry],
    locale: Locale,
    limit: Int = 100
  ) -> [String] {
    guard limit > 0 else { return [] }
    let languageCode = Locale.Components(identifier: locale.identifier)
      .languageComponents
      .languageCode
    guard let languageCode else { return [] }

    let rankedEntries = entries
      .filter { entry in
        guard entry.isEnabled,
          !entry.preferredForm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        return Locale.Components(identifier: entry.localeIdentifier)
          .languageComponents
          .languageCode == languageCode
      }
      .sorted(by: rank)

    var result: [String] = []
    var seen = Set<String>()
    for entry in rankedEntries {
      let terms = [entry.preferredForm] + entry.aliases
      for term in terms where !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        guard seen.insert(term).inserted else { continue }
        result.append(term)
        if result.count == limit { return result }
      }
    }
    return result
  }

  private static func rank(
    _ lhs: PersonalDictionaryEntry,
    _ rhs: PersonalDictionaryEntry
  ) -> Bool {
    if lhs.isPriority != rhs.isPriority { return lhs.isPriority }
    if lhs.usage.useCount != rhs.usage.useCount {
      return lhs.usage.useCount > rhs.usage.useCount
    }
    switch (lhs.usage.lastUsedAt, rhs.usage.lastUsedAt) {
    case let (left?, right?) where left != right:
      return left > right
    case (nil, .some):
      return false
    case (.some, nil):
      return true
    default:
      break
    }
    if lhs.preferredForm != rhs.preferredForm {
      return PersonalDictionaryText.stableStringLess(lhs.preferredForm, rhs.preferredForm)
    }
    return lhs.id.uuidString < rhs.id.uuidString
  }

  private static func match(
    in text: String,
    at index: String.Index,
    candidates: [AliasCandidate],
    typedSplits: [UUID: AliasCandidate]
  ) -> AliasMatch? {
    for candidate in candidates {
      let range = candidate.preferredParts.isEmpty
        ? anchoredRange(of: candidate.alias, in: text, at: index)
        : splitPreferredRange(candidate.preferredParts, in: text, at: index)
      guard let range, range.lowerBound == index,
        hasSafeBoundaries(in: text, range: range)
      else { continue }
      if candidate.preferredParts.isEmpty, let split = typedSplits[candidate.entryID],
         splitPreferredRange(split.preferredParts, in: text, at: index) == range {
        return AliasMatch(candidate: split, range: range)
      }
      return AliasMatch(candidate: candidate, range: range)
    }
    return nil
  }

  private static func anchoredRange(of form: String, in text: String, at index: String.Index) -> Range<String.Index>? {
    text.range(of: form, options: [.caseInsensitive, .anchored], range: index..<text.endIndex,
      locale: PersonalDictionaryText.normalizationLocale)
  }

  private static func splitPreferredRange(
    _ parts: [String], in text: String, at index: String.Index
  ) -> Range<String.Index>? {
    var end = index
    for (offset, part) in parts.enumerated() {
      if offset > 0 {
        guard end < text.endIndex, text[end] == " " || text[end] == "-" else { return nil }
        end = text.index(after: end)
      }
      guard let range = anchoredRange(of: part, in: text, at: end) else { return nil }
      end = range.upperBound
    }
    return index..<end
  }

  private enum ReplacementEligibility: Equatable {
    case blocked
    case independent
    case typed
    case explicit
    case contextual
  }

  private static func replacementEligibility(
    _ match: AliasMatch, in text: String, codeLiteral: CodeLiteral?
  ) -> ReplacementEligibility {
    let candidate = match.candidate
    guard text[match.range] != candidate.preferredForm[...],
          isStandaloneReplacement(match.range, in: text, allowsPossessive: candidate.isExplicit)
    else { return .blocked }

    let before = text[..<match.range.lowerBound].last
    let after = text[match.range.upperBound...].first
    if let codeLiteral {
      guard codeLiteral.closed, codeLiteral.content == match.range,
            candidate.normalized == PersonalDictionaryText.normalized(candidate.preferredForm)
      else { return .blocked }
    } else if before == "`" || after == "`" {
      return .blocked
    }

    if candidate.isExplicit && codeLiteral == nil { return .explicit }
    if isDistinctiveTechnicalForm(candidate.normalized) { return .independent }
    if codeLiteral != nil {
      return candidate.alias == candidate.preferredForm
        && candidate.normalized.allSatisfy(\.isWordCharacter)
        && before == "`" && after == "`" ? .independent : .blocked
    }

    let preferred = PersonalDictionaryText.normalized(candidate.preferredForm)
    switch candidate.normalized {
    case "swift ui", "swift u i":
      if preferred == "swiftui" { return .independent }
    case "fleck app":
      if preferred == "fleckapp" || preferred == "fleck" { return .independent }
    default:
      break
    }
    guard candidate.normalized.filter(\.isLetter).count > 1 else { return .blocked }
    return candidate.isCorrection ? .typed : .contextual
  }

  private struct TechnicalCue {
    let range: Range<String.Index>
    var preferredForm: String? = nil
    var bareVersion = false
  }

  private static func contextualReplacementStarts(
    in text: String,
    eligible: [(match: AliasMatch, eligibility: ReplacementEligibility)],
    preferredForms: Set<String>,
    quotedPaths: [Range<String.Index>]
  ) -> Set<String.Index> {
    guard eligible.contains(where: { $0.eligibility == .contextual }) else { return [] }
    var allowed = Set<String.Index>()
    var remaining = eligible[...]
    var remainingPaths = quotedPaths[...]
    text.enumerateSubstrings(
      in: text.startIndex..<text.endIndex,
      options: [.bySentences, .substringNotRequired]
    ) { _, sentence, _, _ in
      let current = remaining.prefix { $0.match.range.lowerBound < sentence.upperBound }
      remaining = remaining.dropFirst(current.count)
      remainingPaths = remainingPaths.drop(while: { $0.upperBound <= sentence.lowerBound })
      let paths = remainingPaths.prefix { $0.lowerBound < sentence.upperBound }
      let local = current.filter {
        $0.match.range.lowerBound >= sentence.lowerBound
          && $0.match.range.upperBound <= sentence.upperBound
      }
      guard local.contains(where: { $0.eligibility == .contextual }) else { return }
      let exact = exactPreferredOccurrences(in: text, sentence: sentence, forms: preferredForms)
        .filter { cue in !paths.contains { $0.overlaps(cue.range) } }
      var cues = local.filter { $0.eligibility == .independent }.map {
        TechnicalCue(range: $0.match.range, preferredForm: $0.match.candidate.preferredForm)
      }
      cues += exact.filter {
        isDistinctiveTechnicalForm(PersonalDictionaryText.normalized($0.preferredForm ?? ""))
          || isCodeIdentifier(text[$0.range])
          || (text[$0.range].first?.isUppercase == true
            && text[sentence.lowerBound..<$0.range.lowerBound].contains(where: \.isLetter))
      }
      cues += technicalTokens(in: text, sentence: sentence).filter { token in
        !local.contains { $0.match.range.overlaps(token.range) }
          && !exact.contains { $0.range.overlaps(token.range) }
          && !paths.contains { $0.overlaps(token.range) }
      }
      for (match, eligibility) in local where eligibility == .contextual {
        guard !crossesSentenceBoundary(text[match.range]),
              !exact.contains(where: { $0.range.overlaps(match.range) })
        else { continue }
        if cues.contains(where: { supports(match, cue: $0, sentence: sentence, in: text) }) {
          allowed.insert(match.range.lowerBound)
        }
      }
    }
    return allowed
  }

  /// A typed correction needs no cue, so it must not cut into another entry's spelling or
  /// reach inside a quoted path.
  private static func removeUnsafeTypedCorrections(
    from eligible: inout [(match: AliasMatch, eligibility: ReplacementEligibility)],
    in text: String,
    preferredForms: Set<String>
  ) {
    let spellings = exactPreferredOccurrences(
      in: text, sentence: text.startIndex..<text.endIndex, forms: preferredForms,
      options: .caseInsensitive
    )
    let quoted = quotedPathRanges(in: text, anySlash: true)
    eligible.removeAll { match, eligibility in
      guard eligibility == .typed || eligibility == .explicit else { return false }
      let range = match.range
      return quoted.contains { $0.overlaps(range) }
        || spellings.contains {
          $0.range.overlaps(range)
            && !(range.lowerBound <= $0.range.lowerBound && $0.range.upperBound <= range.upperBound)
        }
    }
  }

  private static func exactPreferredOccurrences(
    in text: String, sentence: Range<String.Index>, forms: Set<String>,
    options: String.CompareOptions = []
  ) -> [TechnicalCue] {
    var result: [TechnicalCue] = []
    for form in forms {
      var start = sentence.lowerBound
      while start < sentence.upperBound,
            let range = text.range(of: form, options: options, range: start..<sentence.upperBound) {
        if hasSafeBoundaries(in: text, range: range) {
          result.append(TechnicalCue(range: range, preferredForm: form))
        }
        start = text.index(after: range.lowerBound)
      }
    }
    return result
  }

  private static func supports(
    _ match: AliasMatch, cue: TechnicalCue, sentence: Range<String.Index>, in text: String
  ) -> Bool {
    guard cue.preferredForm != match.candidate.preferredForm,
          !cue.range.overlaps(match.range)
    else { return false }
    let cueFollows = match.range.upperBound <= cue.range.lowerBound
    let between = cueFollows
      ? text[match.range.upperBound..<cue.range.lowerBound]
      : text[cue.range.upperBound..<match.range.lowerBound]
    guard !crossesSentenceBoundary(between) else { return false }
    if cue.bareVersion {
      let after = text[cue.range.upperBound..<sentence.upperBound]
        .drop(while: \.isWhitespace)
      return cueFollows && between.allSatisfy(\.isWhitespace)
        && (after.first.map { ".,;:!?。！？)]".contains($0) } ?? true)
    }
    return match.candidate.alias != match.candidate.preferredForm
      || between.split(whereSeparator: \.isWhitespace).count <= 1
  }

  private static func crossesSentenceBoundary(_ gap: Substring) -> Bool {
    for index in gap.indices {
      let character = gap[index]
      if character.isNewline || "!?。！？".contains(character) { return true }
      if character == "." {
        let tail = gap[gap.index(after: index)...].drop(while: { ")]}\"”’'`".contains($0) })
        if tail.first?.isWhitespace == true { return true }
      }
    }
    return false
  }

  private static func technicalTokens(
    in text: String, sentence: Range<String.Index>
  ) -> [TechnicalCue] {
    let tokens = text[sentence].split(whereSeparator: \.isWhitespace)
    return tokens.enumerated().compactMap { offset, raw -> TechnicalCue? in
      let trimmedStart = raw.drop(while: { "([{\"“‘'`".contains($0) })
      var end = trimmedStart.endIndex
      while end > trimmedStart.startIndex, ")]}\"”’'`.,!?;:。！？".contains(text[text.index(before: end)]) {
        end = text.index(before: end)
      }
      let range = trimmedStart.startIndex..<end
      let token = text[range]
      guard !token.isEmpty else { return nil }
      if token.count <= 2, token.allSatisfy(\.isASCIIDigit) {
        let labeled = offset > 0 && ["version", "build", "release"].contains(tokens[offset - 1].lowercased())
        return TechnicalCue(range: range, bareVersion: !labeled)
      }
      let version = token.first == "v" || token.first == "V" ? token.dropFirst() : token
      let parts = version.split(separator: ".", omittingEmptySubsequences: false)
      let versionLike = !version.isEmpty && (version.startIndex != token.startIndex || parts.count > 1)
        && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }
      let dottedParts = token.split(separator: ".", omittingEmptySubsequences: false)
      let dottedIdentifier = dottedParts.count > 1
        && dottedParts.contains { $0.count > 1 }
        && dottedParts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isWordCharacter) }
      let path = token.hasPrefix("/") || token.hasPrefix("~/") || token.hasPrefix("./")
        || token.hasPrefix("../") || token.contains("://")
        || (token.contains("/") && token.contains("."))
      let flag = (token.hasPrefix("--") && token.dropFirst(2).first?.isLetter == true)
        || (token.count == 2 && token.first == "-" && token.last?.isLetter == true)
      let codeIdentifier = isCodeIdentifier(token)
        && (token.first?.isLowercase == true || token.contains("_"))
      return versionLike || dottedIdentifier || (path && token.count > 2) || flag || codeIdentifier
        ? TechnicalCue(range: range) : nil
    }
  }

  private static func isCodeIdentifier(_ token: Substring) -> Bool {
    token.allSatisfy(\.isWordCharacter)
      && ((token.contains("_") && !token.hasPrefix("_") && !token.hasSuffix("_"))
        || zip(token, token.dropFirst()).contains {
          $0.0.isLowercase && $0.1.isUppercase
        })
  }

  private static func quotedPathRanges(
    in text: String, anySlash: Bool = false, allQuoted: Bool = false
  ) -> [Range<String.Index>] {
    func isPath(_ content: Substring) -> Bool {
      allQuoted || isQuotedPath(content) || (anySlash && content.contains { $0 == "/" || $0 == "\\" })
    }
    var ranges: [Range<String.Index>] = []
    var opening: (start: String.Index, closer: Character)?
    for index in text.indices {
      let character = text[index]
      let previous = index == text.startIndex ? nil : text[text.index(before: index)]
      if let current = opening {
        guard (character == current.closer && previous != "\\") || character.isNewline else { continue }
        if isPath(text[current.start..<index]) { ranges.append(current.start..<index) }
        opening = nil
      } else if previous?.isWordCharacter != true && previous != "\\" {
        let closer: Character?
        switch character {
        case "\"", "'": closer = character
        case "“": closer = "”"
        case "‘": closer = "’"
        default: closer = nil
        }
        if let closer { opening = (text.index(after: index), closer) }
      }
    }
    if let current = opening, isPath(text[current.start...]) {
      ranges.append(current.start..<text.endIndex)
    }
    return ranges
  }

  private static func isQuotedPath(_ content: Substring) -> Bool {
    let parts = content.split(whereSeparator: \.isWhitespace)
    guard let first = parts.first else { return false }
    return first.hasPrefix("/") || first.hasPrefix("~/") || first.hasPrefix("./") || first.hasPrefix("../")
      || content.contains("://") || first.hasPrefix("\\\\") || content.contains(":\\")
      || ((content.contains("/") || content.contains("\\")) && parts.last?.contains(".") == true)
  }

  private static func codeLiteralRanges(in text: String) -> [CodeLiteral] {
    var ranges: [CodeLiteral] = []
    var opener: (end: String.Index, width: Int)?
    var index = text.startIndex
    while index < text.endIndex {
      guard text[index] == "`" else {
        index = text.index(after: index)
        continue
      }
      let start = index
      var width = 0
      while index < text.endIndex, text[index] == "`" {
        width += 1
        index = text.index(after: index)
      }
      if let active = opener {
        if active.width == width {
          ranges.append(CodeLiteral(content: active.end..<start, closed: true))
          opener = nil
        }
      } else {
        opener = (index, width)
      }
    }
    if let opener {
      ranges.append(CodeLiteral(content: opener.end..<text.endIndex, closed: false))
    }
    return ranges
  }

  private static func isStandaloneReplacement(
    _ range: Range<String.Index>, in text: String, allowsPossessive: Bool
  ) -> Bool {
    let left = text[..<range.lowerBound].reversed().prefix { !$0.isWhitespace }
    var right = text[range.upperBound...]
    if allowsPossessive, let mark = right.first, "'’".contains(mark),
       let suffix = right.dropFirst().first, suffix == "s" || suffix == "S" {
      right = right.dropFirst(2)
    }
    return left.allSatisfy { "([{\"“‘'`".contains($0) }
      && right.prefix { !$0.isWhitespace }.allSatisfy { ")]}\"”’'`.,!?;:。！？".contains($0) }
  }

  private static func isDistinctiveTechnicalForm(_ form: String) -> Bool {
    if distinctiveTechnicalForms.contains(form) { return true }
    return form.contains("_") && !form.hasPrefix("_") && !form.hasSuffix("_")
      && form.allSatisfy { $0.isASCII && $0.isWordCharacter }
  }

  private static let distinctiveTechnicalForms: Set<String> = [
    "appkit", "coreml", "fleckapp", "github", "ios", "ipados", "macos", "openai",
    "swiftdata", "swiftui", "testflight", "typescript", "uikit", "xcode",
  ]

  private static func hasSafeBoundaries(
    in text: String,
    range: Range<String.Index>
  ) -> Bool {
    let first = text[range].first
    let last = text[range].last
    let before = range.lowerBound > text.startIndex
      ? text[text.index(before: range.lowerBound)]
      : nil
    let after = range.upperBound < text.endIndex
      ? text[range.upperBound...].first
      : nil
    if let before, let first, before.isWordCharacter && first.isWordCharacter {
      return false
    }
    if let after, let last, after.isWordCharacter && last.isWordCharacter {
      return false
    }
    return true
  }

  private static func protectedOccurrences(
    in text: String,
    preferredForms: Set<String>,
    preserveObservedCase: Bool
  ) -> [String] {
    let forms = preferredForms
      .filter { !$0.isEmpty }
      .sorted { lhs, rhs in
        if lhs.unicodeScalars.count != rhs.unicodeScalars.count {
          return lhs.unicodeScalars.count > rhs.unicodeScalars.count
        }
        return PersonalDictionaryText.stableStringLess(lhs, rhs)
      }
    var result: [String] = []
    var index = text.startIndex
    while index < text.endIndex {
      var observedAtIndex = Set<String>()
      for form in forms {
        guard let range = text.range(
          of: form,
          options: preserveObservedCase ? [.caseInsensitive, .anchored] : [.anchored],
          range: index..<text.endIndex,
          locale: preserveObservedCase ? PersonalDictionaryText.normalizationLocale : nil
        ), range.lowerBound == index,
          hasSafeBoundaries(in: text, range: range)
        else { continue }
        let observed = preserveObservedCase ? String(text[range]) : form
        if observedAtIndex.insert(observed).inserted {
          result.append(observed)
        }
      }
      index = text.index(after: index)
    }
    return result
  }

  private static func safeOccurrenceCount(of form: String, in text: String) -> Int {
    guard !form.isEmpty else { return 0 }
    var count = 0
    var start = text.startIndex
    while start < text.endIndex,
      let range = text.range(
        of: form,
        options: [],
        range: start..<text.endIndex,
        locale: nil
      )
    {
      if hasSafeBoundaries(in: text, range: range) {
        count += 1
      }
      guard range.upperBound < text.endIndex else { break }
      start = text.index(after: range.lowerBound)
    }
    return count
  }

  private struct AliasCandidate {
    let alias: String
    let normalized: String
    let preferredForm: String
    let entryID: UUID
    var isAmbiguous = false
    var isCorrection = false
    var isExplicit = false
    var isTypedPreferred = false
    var preferredParts: [String] = []
  }

  private struct CodeLiteral {
    let content: Range<String.Index>
    let closed: Bool
  }

  private struct AliasMatch {
    let candidate: AliasCandidate
    let range: Range<String.Index>
  }
}

private extension Character {
  var isWordCharacter: Bool { isLetter || isNumber || self == "_" }
  var isASCIIDigit: Bool { isASCII && isNumber }
}
