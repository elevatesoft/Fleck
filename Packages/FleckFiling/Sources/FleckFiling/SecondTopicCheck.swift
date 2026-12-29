import Foundation

public enum SecondTopicHold: Sendable, Equatable {
    /// A shipping-rules filing in which the speaker took something back or changed where it goes.
    case correction
    /// Another note's full title appears in the capture.
    case namesAnotherNote
    /// Both models prefer another note for one sentence or clause.
    case pieceElsewhere
    /// One sentence or clause fits the destination poorly.
    case piecePoorFit
    /// The destination is not among the indexed notes, or the last library handed over was rejected.
    case notIndexed
    /// A model call failed once; the models still work.
    case failedCall
}

/// What the app does with a capture about to be filed whole.
public enum SecondTopicResult: Sendable, Equatable {
    case file
    /// Send the whole capture to Inbox.
    case hold(SecondTopicHold)
    /// The call was cancelled while the models were loading, indexing or scoring. Hold.
    case notReady
    /// The models are missing or have failed, so there is no check and only `isOneClause` captures may file.
    /// `FilingEngine.state` says which.
    case unusable
}

/// The hold-only step run on a capture about to be filed whole. It never picks or changes a note.
///
/// A port of the offline second-topic check; the text rules must match it code point for code point.
public enum SecondTopicCheck {
    public static let lead = 2.2
    public static let fit = 0.745
    static let fitWords = 3
    static let fewestTerms = 2
    static let mostPieces = 10

    // Python's \s, \w and \b, spelled out: ICU's own versions treat some characters differently.
    private static let space = #"[\u0009-\u000D\u001C-\u0020\u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]"#
    private static let wordCharacter = #"\p{L}\p{N}_"#
    private static let open = "(?<![\(wordCharacter)])"
    private static let close = "(?![\(wordCharacter)])"

    private static let correctionPattern = makeCorrectionPattern(allowingSameAttribute: false)
    private static let sameAttributePattern = makeCorrectionPattern(allowingSameAttribute: true)

    private static func makeCorrectionPattern(allowingSameAttribute: Bool) -> NSRegularExpression {
        let word = "[\(wordCharacter)]"
        let verb = "(?:put|stick|pop|file|move|chuck|drop|add|save|log|send|bung|note|write|keep|switch|change|make)"
        // "should be the same <noun>" ending its sentence compares things; it places nothing.
        let be = allowingSameAttribute
            ? #"be(?! the same (?!(?:(?:note|list|folder|notebook|file|page|place|spot|location|section|project|journal|log|board|tab|document|doc|pile|bucket|heading|one|thing|archive)s?|categor(?:y|ies)|inbox(?:es)?)\b)\p{L}+ *(?:$|[.!?]))"#
            : "be"
        let cues = [
            #"\b(?:actually|sorry|oops|whoops|rather|instead|correction|wait|hang on|hold on|hold up|never ?mind)\b"#,
            #"\b(?:scratch|scrap|strike|cancel|ignore|delete|forget|disregard|skip|leave|drop) (?:that|this|it|all that|the last)\b"#,
            #"\bi (?:mean|meant)\b|\bwhat am i (?:saying|on about)\b|\bwhere was i\b|\bmy (?:mistake|bad)\b"#,
            #"\b(?:on second thoughts?|second thought|come to think of it|thinking about it|changed my mind|let me (?:redo|rephrase|try again))\b"#,
            #"(?:^|[.!?;:,\u2014-] ?)(?:(?:oh|um|uh|er|so|well|ah) )?(?:no|nope|nah)\b"#,
            #"\bno[,.!] |\bor no\b|\bnot (?:that|this|the|there|here|a|an|my)\b|\b(?:isn't|wasn't|not really) (?:a|an|for|the)\b"#,
            #"\b"# + verb + " (?:that|it|this|them|those|these|the (?:last|whole) \(word)+) (?:one )?"
                + #"(?:in|into|under|on|onto|to|with|over|there|somewhere)\b"#,
            #"\b(?:that|this|it|those|these)(?:'s| is| are|'re)? (?:one )?(?:really |actually |more |probably |better )?(?:for|a|an|more|one for|belongs?|goes|go|should)\b"#,
            #"\b(?:belongs?|should (?:go|"# + be + #"|live|sit)|goes|better off|fits better|more of a)\b"#,
            #"\bthat's [\p{L}\p{N}_' -]{1,30}?(?:stuff|thing|one|business|territory|job)\b"#,
            #"\b(?:don't|do not|dont) (?:file|save|add|keep|log|note|bother|put|write)\b"#,
        ]
        // Every \b above stands next to a letter, so which side it guards is fixed by what follows it.
        var pattern = cues.joined(separator: "|")
        pattern = pattern.replacingOccurrences(of: #"\\b(?=\(\?:|[a-z])"#, with: NSRegularExpression.escapedTemplate(for: open),
                                               options: .regularExpression)
        pattern = pattern.replacingOccurrences(of: #"\b"#, with: close)
        return try! NSRegularExpression(pattern: pattern)
    }

    private static let cutPattern = try! NSRegularExpression(
        pattern: "(?<=[.!?;:,])\(space)+|\(space)+[\\u2014\\u2013-]\(space)+|\(space)+(?=(?:and|also|plus|then|but)\(close))",
        options: .caseInsensitive)

    /// Whether a rules filing to the note titled `title` takes something back. An opening filing command that names
    /// that title in full is not read as a correction.
    public static func isCorrection(_ text: String, filingTo title: String,
                                    allowingSameAttribute: Bool = false) -> Bool {
        let rest = afterOpeningCommand(text, title: title)
        guard allowingSameAttribute else { return isCorrection(rest) }
        let flat = FilingText.normalized(rest)
        return sameAttributePattern.firstMatch(in: flat, range: NSRange(flat.startIndex..., in: flat)) != nil
    }

    static func afterOpeningCommand(_ text: String, title: String) -> String {
        let flat = FilingText.normalized(text)
        let words = titlePattern.matches(in: FilingText.normalized(title))
        guard !words.isEmpty else { return text }
        let pattern = "^[^\(wordCharacter)]*" + OpeningCommand.checkFillers + OpeningCommand.forms
            + " (?:(?:the|my) )?" + words.map(NSRegularExpression.escapedPattern).joined(separator: "[^\(wordCharacter)]+")
            + close
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let found = expression.firstMatch(in: flat, range: NSRange(flat.startIndex..., in: flat)) else { return text }
        return "note" + (flat as NSString).substring(from: found.range.length)
    }

    private static let titlePattern = try! NSRegularExpression(pattern: "[\(wordCharacter)]+")

    public static func isCorrection(_ text: String) -> Bool {
        let flat = FilingText.normalized(text)
        return correctionPattern.firstMatch(in: flat, range: NSRange(flat.startIndex..., in: flat)) != nil
    }

    /// Sentences and joined clauses; a fragment with under two content words joins its neighbour.
    public static func pieces(_ text: String) -> [String] {
        let whole = text as NSString
        var bits: [String] = []
        var start = 0
        for match in cutPattern.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            bits.append(whole.substring(with: NSRange(location: start, length: match.range.location - start)))
            start = match.range.location + match.range.length
        }
        bits.append(whole.substring(from: start))
        var out: [String] = []
        var held = ""
        for bit in bits.map(FilingText.trimmed) where !bit.isEmpty {
            held = FilingText.trimmed(held + " " + bit)
            if FilingText.terms(held).count >= fewestTerms {
                out.append(held)
                held = ""
            }
        }
        if !held.isEmpty {
            if out.isEmpty { out.append(held) } else { out[out.count - 1] += " " + held }
        }
        while out.count > mostPieces {
            let lengths = out.map(\.unicodeScalars.count)
            var best = 0
            for i in 1..<(out.count - 1) where lengths[i] + lengths[i + 1] < lengths[best] + lengths[best + 1] { best = i }
            out.replaceSubrange(best...best + 1, with: [out[best] + " " + out[best + 1]])
        }
        return out
    }

    /// Words that do not make a clause of their own: fillers, and what is left of an opening such as "for <title>".
    private static let openingWords: Set<String> = [
        "um", "uh", "er", "so", "okay", "ok", "oh", "right", "hmm", "well", "like", "yeah", "alright", "and", "also",
        "please", "now", "just", "actually", "hey", "for", "in", "into", "under", "on", "to", "about", "regarding",
        "the", "my", "note", "notes", "list", "page",
    ]

    /// The text-only test that stands in for the check while there are no models to run it: it takes nothing back,
    /// names no other note, and says one clause beyond the opening command and the title. Unlike `pieces`, a clause
    /// with a single word counts, in any script, and so does a break with no space beside it. The rules file an unpunctuated "<title> note …" whole however much follows,
    /// so one with nothing to show where a clause ends does not count.
    public static func isOneClause(_ text: String, filingTo title: String, others: [String]) -> Bool {
        // Trimmed last, so a trailing "…" or dash cannot pass for a clause break.
        let text = FilingText.trimmed(text
            .replacingOccurrences(of: #"[\u2014\u2013\u2026]"#, with: ". ", options: .regularExpression)
            .replacingOccurrences(of: #"([.!?;:,])(?=\p{L})"#, with: "$1 ", options: .regularExpression))
        guard !isCorrection(text, filingTo: title),
              !namesAnother(titleWords(text), destination: titleWords(title), others: others.map(titleWords))
        else { return false }
        let words = titleWords(text), name = titleWords(title)
        if cutPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil,
           words.indices.contains(where: {
               words[$0...].starts(with: name)
                   && ["note", "notes", "list", "page"].contains(words.dropFirst($0 + name.count).first ?? "")
           }) {
            return false
        }
        let rest = afterOpeningCommand(text, title: title)
        let whole = rest as NSString
        var clauses: [String] = []
        var start = 0
        for match in cutPattern.matches(in: rest, range: NSRange(location: 0, length: whole.length)) {
            clauses.append(whole.substring(with: NSRange(location: start, length: match.range.location - start)))
            start = match.range.location + match.range.length
        }
        clauses.append(whole.substring(from: start))
        // "note" is also what `afterOpeningCommand` leaves in place of the command.
        let opening = openingWords.union(name)
        return clauses.filter { !Set(titleWords($0)).subtracting(opening).isEmpty }.count <= 1
    }

    /// The words used to find a note title in a capture: folded, without apostrophes or accents.
    public static func titleWords(_ text: String) -> [String] {
        let folded = FilingText.casefolded(text).unicodeScalars.filter { $0 != "'" && $0 != "\u{2019}" }
        let decomposed = String(String.UnicodeScalarView(folded)).decomposedStringWithCompatibilityMapping
        var words: [String] = []
        var word = String.UnicodeScalarView()
        for scalar in decomposed.unicodeScalars where scalar.properties.canonicalCombiningClass == .notReordered {
            if isAlphanumeric(scalar) {
                word.append(scalar)
            } else if !word.isEmpty {
                words.append(String(word))
                word.removeAll()
            }
        }
        if !word.isEmpty { words.append(String(word)) }
        return words
    }

    private static func isAlphanumeric(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber: true
        default: false
        }
    }

    /// Where `title` is spoken in full.
    private static func spans(_ title: [String], in spoken: [String]) -> [Range<Int>] {
        guard !title.isEmpty, title.count <= spoken.count else { return [] }
        return (0...spoken.count - title.count).compactMap { i in
            zip(spoken[i..<i + title.count], title).allSatisfy { FilingText.same($0, $1) } ? i..<i + title.count : nil
        }
    }

    /// Whether another note's full title is spoken somewhere other than inside the chosen note's own title.
    /// All three are `titleWords`.
    public static func namesAnother(_ spoken: [String], destination: [String], others: [[String]]) -> Bool {
        let own = spans(destination, in: spoken)
        return others.contains { title in
            spans(title, in: spoken).contains { span in
                !own.contains { $0.lowerBound <= span.lowerBound && span.upperBound <= $0.upperBound && span.count < $0.count }
            }
        }
    }

    static func fitsPoorly(_ piece: String, similarity: Double) -> Bool {
        similarity < fit && FilingText.terms(piece).count >= fitWords
    }

    static func pointsElsewhere(_ scores: [NoteScore], destination: NoteScore) -> Bool {
        scores.contains { other in
            !FilingText.same(other.noteID, destination.noteID)
                && other.relevance > destination.relevance && other.similarity > destination.similarity
                && ((other.relevance - destination.relevance)
                    + (other.similarity - destination.similarity) / 0.02) / 2 >= lead
        }
    }
}

private extension NSRegularExpression {
    func matches(in text: String) -> [String] {
        matches(in: text, range: NSRange(text.startIndex..., in: text)).map { (text as NSString).substring(with: $0.range) }
    }
}

extension NoteFiler {
    /// Each note's best rerank score and best E5 similarity for a piece of text, without the filing holds.
    /// Text over 224 tokens is cut there. Empty with fewer than two usable notes or nothing to tokenize.
    public func scores(_ text: String) throws -> [NoteScore] {
        let tokens = Array(tokenizer.tokens(FilingText.normalized(text)).prefix(Self.speechTokens))
        if tokens.isEmpty || usableNotes < 2 { return [] }
        return try noteScores(tokens)
    }

    /// Nil to file the capture to `destination`, or why the whole capture goes to Inbox.
    /// Stops between model calls when the task is cancelled.
    ///
    /// File or hold is `check.py`'s answer. When several holds apply the reason can differ: a poor fit in any
    /// piece is reported before a piece that points elsewhere.
    ///
    /// Uses the notes given to the last `update(notes:)`, which must be every note except Inbox.
    /// `allowingPoorFit` skips the early poor-fit return so the full elsewhere check still runs; it
    /// never waives an elsewhere, named-alternative, correction or index hold.
    public func secondTopicHold(
        _ text: String, destination: String, byRules: Bool, allowingPoorFit: Bool = false
    ) throws -> SecondTopicHold? {
        try Task.checkCancellation()
        guard let chosen = cache.first(where: { FilingText.same($0.key, destination) })?.value else { return .notIndexed }
        if byRules, SecondTopicCheck.isCorrection(text, filingTo: chosen.title) { return .correction }
        let otherTitles = cache.compactMap { FilingText.same($0.key, destination) ? nil : $0.value.titleWords }
        if SecondTopicCheck.namesAnother(SecondTopicCheck.titleWords(text), destination: chosen.titleWords, others: otherTitles) {
            return .namesAnotherNote
        }
        guard usableNotes >= 2, let own = cache.keys.first(where: { FilingText.same($0, destination) }),
              !cache[own]!.pieces.isEmpty else { return nil }
        var parts: [(piece: String, tokens: [Int32])] = []
        for piece in SecondTopicCheck.pieces(text) {
            let tokens = Array(tokenizer.tokens(FilingText.normalized(piece)).prefix(Self.speechTokens))
            if !tokens.isEmpty { parts.append((piece, tokens)) }
        }
        if parts.isEmpty { return nil }
        if parts.count == 1, let scores = reusable(parts[0].tokens) {
            let found = scores.first { FilingText.same($0.noteID, own) }!
            if SecondTopicCheck.pointsElsewhere(scores, destination: found) { return .pieceElsewhere }
            if !allowingPoorFit, SecondTopicCheck.fitsPoorly(parts[0].piece, similarity: found.similarity) {
                return .piecePoorFit
            }
            return nil
        }
        try Task.checkCancellation()
        let vectors = try embedQueries(parts.map(\.tokens))
        // Similarity alone settles a poor fit, so every piece is tried for it before anything is reranked.
        let similarities = vectors.map { similarity($0, to: own) }
        if !allowingPoorFit,
           zip(parts, similarities).contains(where: { SecondTopicCheck.fitsPoorly($0.piece, similarity: $1) }) {
            return .piecePoorFit
        }
        let others = usableIDs.filter { !FilingText.same($0, own) }
        for ((_, tokens), (vector, mine)) in zip(parts, zip(vectors, similarities)) {
            try Task.checkCancellation()
            // Only a note that E5 already puts above the destination can cause a hold.
            let above = Dictionary(uniqueKeysWithValues: others.compactMap { id in
                let value = similarity(vector, to: id)
                return value > mine ? (id, value) : nil
            })
            if above.isEmpty { continue }
            let destinationScores = { (rank: Double) in NoteScore(noteID: own, relevance: rank, similarity: mine) }
            let ids = [own] + others.filter { above[$0] != nil }.sorted { above[$0]! > above[$1]! }
            let best = try rerank(tokens, notes: ids, cancellable: true) { best in
                SecondTopicCheck.pointsElsewhere(
                    best.compactMap { id, rank in above[id].map { NoteScore(noteID: id, relevance: rank, similarity: $0) } },
                    destination: destinationScores(best[own]!))
            }
            if best == nil { return .pieceElsewhere }
        }
        try Task.checkCancellation()
        return nil
    }
}
