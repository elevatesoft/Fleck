import Foundation

public struct FilingNote: Sendable {
    public let id: String
    /// Must change whenever `title` or `body` changes. Cached pieces are reused while it does not.
    public let revision: String
    public let title: String
    public let body: String

    public init(id: String, revision: String, title: String, body: String) {
        self.id = id
        self.revision = revision
        self.title = title
        self.body = body
    }
}

/// A past filing the user moved or undid, oldest first.
public struct FilingFeedback: Sendable {
    public enum Action: Sendable { case move, undo }
    public let captureID: String?
    public let text: String
    public let action: Action

    public init(captureID: String?, text: String, action: Action) {
        self.captureID = captureID
        self.text = text
        self.action = action
    }
}

public enum FilingHold: Sendable, Equatable {
    case tooFewNotes
    case tooFewWords
    case spokenIntent
    case tooLong
    case modelsDisagree
    case leadTooSmall
    case undone
    /// The engine is not ready or a model call failed.
    case unavailable
}

public enum FilingDecision: Sendable, Equatable {
    /// `lead` is the combined margin over the runner-up, at least `NoteFiler.cut`.
    case file(noteID: String, lead: Double)
    /// Leave the capture in Inbox. `lead` is set when both models were run and agreed.
    case hold(FilingHold, lead: Double?)

    public var noteID: String? {
        if case let .file(noteID, _) = self { noteID } else { nil }
    }
}

public struct NoteScore: Sendable, Equatable {
    public let noteID: String
    /// Best cross-encoder logit over the note's pieces.
    public let relevance: Double
    /// Best embedding cosine over the note's pieces.
    public let similarity: Double
}

/// The sections-v1 scorer. All work runs on this actor, never on the main thread.
///
/// The host calls it only when the shipping rules did not file the capture and the capture is eligible.
public actor NoteFiler {
    public static let cut = 5.033971335595226
    static let longestCharacters = 1500
    static let speechTokens = 224

    struct Entry {
        let revision: String
        let pieces: [PieceSplitter.Piece]
        var vectors: [[Float]]?
        let title: String
        let titleWords: [String]
    }

    // Model calls block, so the actor has its own queue instead of one of Swift's shared async threads.
    private let queue = DispatchSerialQueue(label: "FleckFiling.NoteFiler")
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    let tokenizer: WordPieceTokenizer
    private let model: any FilingModel
    var cache: [String: Entry] = [:]
    private var order: [String] = []
    private var queryFailures = 0
    private var rerankFailures = 0
    private var indexFailures = 0
    /// The last capture scored, so a check on a one-piece capture does not run the models again.
    private var last: (tokens: [Int32], scores: [NoteScore])?
    static let failuresThatBreak = 3

    /// Set for good once the models stop working: a failed call followed by a failed test call,
    /// or three failures of one kind of call (indexing, capture embedding, reranking) with no success of it between.
    public private(set) var modelsBroken = false

    public init(tokenizer: WordPieceTokenizer, model: any FilingModel) {
        self.tokenizer = tokenizer
        self.model = model
    }

    /// Brings the piece cache up to date with the whole library. Only new or revised notes are read again.
    public func update(notes: [FilingNote]) throws {
        var seen: Set<String> = []
        for note in notes where note.id.isEmpty || !seen.insert(note.id).inserted {
            throw FilingError.invalidNotes
        }
        let splitter = PieceSplitter(tokenizer: tokenizer)
        var next: [String: Entry] = [:]
        for note in notes {
            if let entry = cache[note.id], entry.revision == note.revision {
                next[note.id] = entry
            } else {
                next[note.id] = Entry(revision: note.revision,
                                      pieces: splitter.pieces(title: note.title, body: note.body),
                                      title: note.title,
                                      titleWords: SecondTopicCheck.titleWords(note.title))
            }
        }
        let unchanged = next.count == cache.count && next.allSatisfy { cache[$0.key]?.revision == $0.value.revision }
        cache = next
        if !unchanged { last = nil }
        order = notes.map(\.id)
        try embedMissing()
    }

    public var pieceCount: Int { cache.values.reduce(0) { $0 + $1.pieces.count } }

    var usableNotes: Int { cache.values.reduce(0) { $0 + ($1.pieces.isEmpty ? 0 : 1) } }

    private func embedMissing() throws {
        guard usableNotes >= 2 else { return }
        let missing = order.filter { cache[$0]!.vectors == nil }
        let rows = missing.flatMap { cache[$0]!.pieces.map(\.tokens) }
        var vectors = rows.isEmpty ? [] : try call(&indexFailures) { try model.embed(passages: rows) }[...]
        if !rows.isEmpty { indexFailures = 0 }
        for id in missing {
            let count = cache[id]!.pieces.count
            cache[id]!.vectors = Array(vectors.prefix(count))
            vectors = vectors.dropFirst(count)
        }
    }

    private func call<T>(_ count: inout Int, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch {
            count += 1
            do {
                let probe = tokenizer.tokens("probe")
                _ = try model.embed(query: probe)
                _ = try model.rerank(query: probe, passages: [probe])
                if count >= Self.failuresThatBreak { modelsBroken = true }
            } catch {
                modelsBroken = true
            }
            throw error
        }
    }

    private enum Scored {
        case held(FilingHold)
        case scored([NoteScore])
    }

    private enum Gated {
        case held(FilingHold)
        case tokens([Int32])
    }

    private func gate(_ capture: String) -> Gated {
        let text = FilingText.normalized(capture)
        if usableNotes < 2 { return .held(.tooFewNotes) }
        if FilingText.terms(text).count < 2 { return .held(.tooFewWords) }
        if FilingText.hasSpokenIntent(text) { return .held(.spokenIntent) }
        if text.unicodeScalars.count > Self.longestCharacters { return .held(.tooLong) }
        let tokens = tokenizer.tokens(text)
        if tokens.isEmpty { return .held(.tooFewWords) }
        if tokens.count > Self.speechTokens { return .held(.tooLong) }
        return .tokens(tokens)
    }

    private func score(_ capture: String) throws -> Scored {
        switch gate(capture) {
        case let .held(hold): .held(hold)
        case let .tokens(tokens): .scored(try noteScores(tokens))
        }
    }

    func noteScores(_ tokens: [Int32]) throws -> [NoteScore] {
        // An earlier update may have failed partway.
        try embedMissing()
        if let last, last.tokens == tokens { return last.scores }
        let vector = try call(&queryFailures) { try model.embed(query: tokens) }
        queryFailures = 0
        let ids = usableIDs
        let pairs = ids.flatMap { cache[$0]!.pieces.map(\.pair) }
        var relevance = try call(&rerankFailures) { try model.rerank(query: tokens, passages: pairs) }[...]
        rerankFailures = 0
        let scores = ids.map { id in
            let count = cache[id]!.pieces.count
            let best = relevance.prefix(count).max()!
            relevance = relevance.dropFirst(count)
            return NoteScore(noteID: id, relevance: Double(best), similarity: similarity(vector, to: id))
        }
        last = (tokens, scores)
        return scores
    }

    func reusable(_ tokens: [Int32]) -> [NoteScore]? {
        last?.tokens == tokens ? last?.scores : nil
    }

    var usableIDs: [String] { order.filter { !cache[$0]!.pieces.isEmpty } }

    func similarity(_ vector: [Float], to id: String) -> Double {
        cache[id]!.vectors!.map { piece in
            zip(vector, piece).reduce(0.0) { $0 + Double($1.0) * Double($1.1) }
        }.max()!
    }

    /// Embeds pieces of a capture, ready to compare with the notes.
    func embedQueries(_ rows: [[Int32]]) throws -> [[Float]] {
        try embedMissing()
        let vectors = try call(&queryFailures) { try model.embed(queries: rows) }
        queryFailures = 0
        return vectors
    }

    /// Reranks chosen note chunks against one capture.
    func pairScores(_ tokens: [Int32], _ pairs: [[Int32]]) throws -> [Float] {
        let values = try call(&rerankFailures) { try model.rerank(query: tokens, passages: pairs) }
        rerankFailures = 0
        return values
    }

    static let rowsPerStep = 16

    /// Reranks the notes' pieces a few batches at a time and hands `stop` each note's best score so far,
    /// which can only rise. The first note is scored whole before `stop` is first asked.
    /// Returns nil when stopped, otherwise every note's best score.
    func rerank(_ tokens: [Int32], notes ids: [String], cancellable: Bool = false,
                stop: (_ best: [String: Double]) -> Bool) throws -> [String: Double]? {
        let rows = ids.flatMap { id in cache[id]!.pieces.map { (id, $0.pair) } }
        let first = cache[ids[0]]!.pieces.count
        var best: [String: Double] = [:]
        var start = 0
        while start < rows.count {
            if cancellable { try Task.checkCancellation() }
            let end = min(rows.count, max(start + Self.rowsPerStep, first))
            let chunk = rows[start..<end]
            let values = try call(&rerankFailures) { try model.rerank(query: tokens, passages: chunk.map(\.1)) }
            for (row, value) in zip(chunk, values) {
                best[row.0] = max(best[row.0] ?? -.infinity, Double(value))
            }
            start = end
            if stop(best) {
                rerankFailures = 0
                return nil
            }
        }
        rerankFailures = 0
        return best
    }

    /// The two-score rule over the notes given to the last `update(notes:)`.
    ///
    /// Gives the same destination, or none, as `assess`, but stops reranking once a hold is certain. Such a hold
    /// has no `lead`, and its reason is `modelsDisagree` or `leadTooSmall` as far as was seen.
    public func decide(_ capture: String, history: [FilingFeedback] = []) throws -> FilingDecision {
        if Self.isUndone(capture, history: history) { return .hold(.undone, lead: nil) }
        let tokens: [Int32]
        switch gate(capture) {
        case let .held(hold): return .hold(hold, lead: nil)
        case let .tokens(value): tokens = value
        }
        try embedMissing()
        if let last, last.tokens == tokens { return Self.rule(last.scores) }
        let vector = try call(&queryFailures) { try model.embed(query: tokens) }
        queryFailures = 0
        let similarities = Dictionary(uniqueKeysWithValues: usableIDs.map { ($0, similarity(vector, to: $0)) })
        // Only the note E5 puts first can be filed to, and only by `cut` over every other note.
        let ranked = usableIDs.sorted { a, b in
            similarities[a]! != similarities[b]! ? similarities[a]! > similarities[b]! : FilingText.precedes(b, a)
        }
        let top = ranked[0]
        let margin = (similarities[top]! - similarities[ranked[1]]!) / 0.02
        var reason = FilingHold.leadTooSmall
        let best = try rerank(tokens, notes: ranked) { best in
            let own = best[top]!
            return best.contains { id, value in
                if FilingText.same(id, top) { return false }
                if value > own || (value == own && FilingText.precedes(top, id)) {
                    reason = .modelsDisagree
                    return true
                }
                return ((own - value) + margin) / 2 < Self.cut
            }
        }
        guard let best else { return .hold(reason, lead: nil) }
        let scores = usableIDs.map { NoteScore(noteID: $0, relevance: best[$0]!, similarity: similarities[$0]!) }
        last = (tokens, scores)
        return Self.rule(scores)
    }

    /// `decide`, with the per-note scores behind it. `scores` is empty when the models did not run.
    public func assess(_ capture: String, history: [FilingFeedback] = []) throws -> (decision: FilingDecision, scores: [NoteScore]) {
        if Self.isUndone(capture, history: history) { return (.hold(.undone, lead: nil), []) }
        switch try score(capture) {
        case let .held(hold): return (.hold(hold, lead: nil), [])
        case let .scored(scores): return (Self.rule(scores), scores)
        }
    }

    static func rule(_ scores: [NoteScore]) -> FilingDecision {
        func ranked(_ value: (NoteScore) -> Double) -> [NoteScore] {
            scores.sorted { a, b in
                value(a) != value(b) ? value(a) > value(b) : FilingText.precedes(b.noteID, a.noteID)
            }
        }
        let relevance = ranked(\.relevance)
        let similarity = ranked(\.similarity)
        guard FilingText.same(relevance[0].noteID, similarity[0].noteID) else { return .hold(.modelsDisagree, lead: nil) }
        let lead = ((relevance[0].relevance - relevance[1].relevance)
            + (similarity[0].similarity - similarity[1].similarity) / 0.02) / 2
        return lead >= cut ? .file(noteID: relevance[0].noteID, lead: lead) : .hold(.leadTooSmall, lead: lead)
    }

    /// Whether this exact text was undone and not moved again. The host applies it to lead-in filings too.
    public static func isUndone(_ capture: String, history: [FilingFeedback]) -> Bool {
        undone(history).contains(Array(FilingText.normalized(capture).unicodeScalars))
    }

    /// Normalized texts whose latest action was an undo.
    static func undone(_ history: [FilingFeedback]) -> Set<[Unicode.Scalar]> {
        var latest: [[Unicode.Scalar]: (text: [Unicode.Scalar], action: FilingFeedback.Action)] = [:]
        for (index, event) in history.enumerated() {
            let key = Array((event.captureID.map { "c" + $0 } ?? "e\(index)").unicodeScalars)
            latest[key] = (Array(FilingText.normalized(event.text).unicodeScalars), event.action)
        }
        return Set(latest.values.filter { $0.action == .undo }.map(\.text))
    }
}
