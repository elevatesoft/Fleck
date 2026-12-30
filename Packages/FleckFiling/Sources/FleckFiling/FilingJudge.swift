import Foundation

/// Why the shipping decision left a capture in Inbox, in the head's one-hot order.
public enum FilingJudgeReason: Int, Sendable {
    case names, resolver, noteligible, host, lead, disagree, short, check, few, other
}

/// The probability model over the judge's 26 numbers: logistic or boosted trees, loaded from JSON.
public struct FilingJudgeHead: Decodable, Sendable {
    public static let featureCount = 26

    struct Logistic: Decodable, Sendable { let bias: Double; let weights: [Double] }
    struct Node: Decodable, Sendable { let f: Int?; let t: Double?; let l: Int?; let r: Int?; let v: Double? }
    struct Trees: Decodable, Sendable { let base: Double; let trees: [[Node]] }

    public let tau: Double
    let logistic: Logistic?
    let trees: Trees?

    public init(json: Data) throws {
        self = try JSONDecoder().decode(FilingJudgeHead.self, from: json)
        let valid: Bool
        if let logistic, trees == nil {
            valid = logistic.weights.count == Self.featureCount
        } else if let trees, logistic == nil {
            // Children must come after their parent, so a walk always ends.
            valid = trees.trees.allSatisfy { tree in
                !tree.isEmpty && tree.enumerated().allSatisfy { index, node in
                    if node.v != nil { return true }
                    guard let f = node.f, node.t != nil, let l = node.l, let r = node.r else { return false }
                    return (0..<Self.featureCount).contains(f) && [l, r].allSatisfy { $0 > index && $0 < tree.count }
                }
            }
        } else {
            valid = false
        }
        guard valid else { throw FilingError.invalidModelOutput }
    }

    public func probability(_ features: [Double]) -> Double {
        var sum = 0.0
        if let logistic {
            sum = zip(logistic.weights, features).reduce(logistic.bias) { $0 + $1.0 * $1.1 }
        } else if let trees {
            sum = trees.base
            for tree in trees.trees {
                var node = tree[0]
                while node.v == nil { node = tree[features[node.f!] <= node.t! ? node.l! : node.r!] }
                sum += node.v!
            }
        }
        return 1 / (1 + exp(-sum))
    }
}

/// Which captures the judge never looks at.
public enum FilingJudgeText {
    private static let optOut = #"(?i)\binbox\b|\b(?:don'?t|do not|never) (?:add|file|save|move|put|log)\b|\b(?:scratch|scrap|cancel|forget) (?:that|it|this)\W*$|\bnever ?mind\W*$"#
    private static let hold = #"(?i)\b(?:inbox|scratch that|i meant|never ?mind|wait no|not that|i mean|correction|(?:add|append|file|move|save|write|log) (?:it |this |that )?(?:in|into|under|to)|(?:don't|do not|dont|never) (?:add|file|save|move|log)|(?:the|my|a) [\w -]{1,45} (?:note|notebook)|switching topics|one more thing|separately)\b"#

    private static let takenBack = #"(?i)(?<!n't )(?<!not )(?<!never )(?<!to )\b(?:scratch|scrap|cancel|forget|ignore|delete|disregard) (?:that|this|it)(?: one| last (?:one|bit))?(?=\s*(?:[,.;:!?\u2014\u2013-]|$))|\bno need to (?:save|file|add|keep|log|note) (?:this|that|it)\b|\bkeep (?:this|that|it) out of (?:my |the )?notes?\b|[,.;\u2014\u2013-]\s*(?:no,? )?(?:sorry|make that|or rather)\b"#

    public static func excluded(_ capture: String) -> Bool {
        let text = capture.precomposedStringWithCompatibilityMapping
            .folding(options: .caseInsensitive, locale: nil)
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return [optOut, hold, takenBack].contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    static func wordCount(_ capture: String) -> Int {
        capture.unicodeScalars.split { $0.properties.isWhitespace }.count
    }
}

public struct FilingJudgement: Sendable, Equatable {
    public struct Candidate: Sendable, Equatable {
        public let noteID: String
        public let similarity: Double
        public let relevance: Double
        public let chunks: Int
    }

    /// Up to eight, in E5 order.
    public let candidates: [Candidate]
    public let features: [Double]
    public let probability: Double
    public let noteID: String?
}

extension NoteFiler {
    static let judgeCandidates = 8
    static let strayTerms = 3
    static let strayRelevance = -10.5
    static let straySimilarity = 0.80

    /// A second look at a capture the shipping decision holds. Nil when the judge does not run.
    /// A nil `held` means the hold was this scorer's own.
    public func judge(_ capture: String, held: FilingJudgeReason?, head: FilingJudgeHead) throws -> FilingJudgement? {
        if FilingJudgeText.excluded(capture) { return nil }
        let text = FilingText.normalized(capture)
        guard text.unicodeScalars.count <= Self.longestCharacters else { return nil }
        let tokens = tokenizer.tokens(text)
        guard !tokens.isEmpty, tokens.count <= Self.speechTokens, usableNotes >= 2 else { return nil }
        // A spoken-intent hold sets none of the ten flags.
        var reason = held
        if reason == nil {
            reason = FilingText.terms(text).count < 2 ? .short : FilingText.hasSpokenIntent(text) ? nil : .lead
        }
        let vector = try embedQueries([tokens])[0]
        // The best chunk of each note; the first chunk and the earlier note win ties.
        let best = usableIDs.enumerated().map { order, id in
            var chunk = 0
            var top = -Double.infinity
            for (index, piece) in cache[id]!.vectors!.enumerated() {
                let value = zip(vector, piece).reduce(0.0) { $0 + Double($1.0) * Double($1.1) }
                if value > top { (chunk, top) = (index, value) }
            }
            return (order: order, id: id, chunk: chunk, similarity: top)
        }
        let ranked = best.sorted { $0.similarity != $1.similarity ? $0.similarity > $1.similarity : $0.order < $1.order }
            .prefix(Self.judgeCandidates)
        let relevance = try pairScores(tokens, ranked.map { cache[$0.id]!.pieces[$0.chunk].pair }).map(Double.init)
        let candidates = zip(ranked, relevance).map { row, score in
            // The head was fitted on these roundings.
            FilingJudgement.Candidate(noteID: row.id, similarity: (row.similarity * 1e4).rounded(.toNearestOrEven) / 1e4,
                                      relevance: (score * 1e3).rounded(.toNearestOrEven) / 1e3,
                                      chunks: cache[row.id]!.pieces.count)
        }
        let features = Self.judgeFeatures(candidates, reason: reason,
                                          sentences: SecondTopicCheck.pieces(capture).count,
                                          words: FilingJudgeText.wordCount(capture))
        let probability = head.probability(features)
        return FilingJudgement(candidates: candidates, features: features, probability: probability,
                               noteID: probability >= head.tau ? candidates[Self.judged(candidates)].noteID : nil)
    }

    /// The reference check goes piece by piece, so it can stop at a piece that points elsewhere before reaching the
    /// one that fits poorly, which \`secondTopicHold\` looks for first.
    func pointsElsewhereFirst(_ text: String, destination: String) throws -> Bool {
        guard usableNotes >= 2, let own = cache.keys.first(where: { FilingText.same($0, destination) }),
              !cache[own]!.pieces.isEmpty else { return false }
        for piece in SecondTopicCheck.pieces(text) {
            try Task.checkCancellation()
            let tokens = Array(tokenizer.tokens(FilingText.normalized(piece)).prefix(Self.speechTokens))
            if tokens.isEmpty { continue }
            let vector = try embedQueries([tokens])[0]
            let mine = similarity(vector, to: own)
            let above = Dictionary(uniqueKeysWithValues: usableIDs.compactMap { id in
                let value = similarity(vector, to: id)
                return !FilingText.same(id, own) && value > mine ? (id, value) : nil
            })
            if !above.isEmpty {
                let ids = [own] + above.keys.sorted { above[$0]! > above[$1]! }
                let best = try rerank(tokens, notes: ids, cancellable: true) { best in
                    SecondTopicCheck.pointsElsewhere(
                        best.compactMap { id, rank in above[id].map { NoteScore(noteID: id, relevance: rank, similarity: $0) } },
                        destination: NoteScore(noteID: own, relevance: best[own]!, similarity: mine))
                }
                if best == nil { return true }
            }
            if SecondTopicCheck.fitsPoorly(piece, similarity: mine) { return false }
        }
        return false
    }

    /// A two-part guard: a clause that the chosen note plainly does not cover.
    func hasStrayPiece(_ text: String, destination: String) throws -> Bool {
        let pieces = SecondTopicCheck.pieces(text)
        guard pieces.count >= 2, let own = cache.keys.first(where: { FilingText.same($0, destination) }),
              !cache[own]!.pieces.isEmpty else { return false }
        for piece in pieces where FilingText.terms(piece).count >= Self.strayTerms {
            try Task.checkCancellation()
            let tokens = Array(tokenizer.tokens(FilingText.normalized(piece)).prefix(Self.speechTokens))
            if tokens.isEmpty { continue }
            if similarity(try embedQueries([tokens])[0], to: own) >= Self.straySimilarity { continue }
            if try pairScores(tokens, cache[own]!.pieces.map(\.pair)).allSatisfy({ Double($0) < Self.strayRelevance }) {
                return true
            }
        }
        return false
    }

    private static func judged(_ candidates: [FilingJudgement.Candidate]) -> Int {
        candidates.indices.dropFirst().reduce(0) { candidates[$1].relevance > candidates[$0].relevance ? $1 : $0 }
    }

    static func judgeFeatures(
        _ candidates: [FilingJudgement.Candidate], reason: FilingJudgeReason?, sentences: Int, words: Int
    ) -> [Double] {
        let i = judged(candidates)
        let chosen = candidates[i]
        let others = candidates.indices.filter { $0 != i }.map { candidates[$0] }
        let scores = others.map(\.relevance).sorted(by: >)
        let lead = chosen.relevance - scores[0]
        let gap = scores.count > 1 ? scores[0] - scores[1] : 0
        let mean = candidates.reduce(0) { $0 + $1.relevance } / Double(candidates.count)
        let similarity = others.map(\.similarity).max()!
        // Under the lead or disagree holds, which one it is comes from these candidates.
        var reason = reason
        if reason == .lead || reason == .disagree { reason = i == 0 ? .lead : .disagree }
        var flags = [Double](repeating: 0, count: 10)
        if let reason { flags[reason.rawValue] = 1 }
        return [
            chosen.relevance, lead, gap, chosen.relevance - mean,
            chosen.relevance, lead, 1,
            chosen.similarity, (chosen.similarity - similarity) / 0.02, chosen.similarity >= similarity ? 1 : 0,
            Double(sentences), 1, 1, lead,
            Double(words), Double(chosen.chunks),
        ] + flags
    }
}
