import FleckFiling
import Foundation

extension Main {
    struct SecondFixtures: Decodable {
        struct Library: Decodable { let libraryId: String; let notes: [Fixtures.Note] }
        struct Pair: Decodable {
            let relevance: Double
            let similarity: Double
            init(from decoder: Decoder) throws {
                var row = try decoder.unkeyedContainer()
                relevance = try row.decode(Double.self)
                similarity = try row.decode(Double.self)
            }
        }
        struct Decision: Decodable {
            let dest: String
            let byRules: Bool
            let why: String?
            init(from decoder: Decoder) throws {
                var row = try decoder.unkeyedContainer()
                dest = try row.decode(String.self)
                byRules = try row.decode(Bool.self)
                why = try row.decodeNil() ? nil : row.decode(String.self)
            }
        }
        struct Case: Decodable {
            let set: String
            let key: String
            let libraryId: String
            let text: String
            let dest: String?
            let byRules: Bool
            let why: String?
            let pieces: [String]
            let scores: [[String: Pair]]
            let decisions: [Decision]
        }
        let libraries: [Library]
        let cases: [Case]
    }

    static func name(_ hold: SecondTopicHold?) -> String? {
        switch hold {
        case nil: nil
        case .correction: "correction"
        case .namesAnotherNote: "names another note"
        case .pieceElsewhere: "piece points to another note"
        case .piecePoorFit: "piece fits poorly"
        case .notIndexed, .failedCall: "unavailable"
        }
    }

    static func same(_ a: [String], _ b: [String]) -> Bool {
        a.map { Array($0.unicodeScalars) } == b.map { Array($0.unicodeScalars) }
    }

    static func second(_ options: Options) async throws {
        let (tokenizer, model, _) = try await load(options)
        let input = try JSONDecoder().decode(SecondFixtures.self, from: Data(contentsOf: options.url("fixtures")))
        var filers: [String: NoteFiler] = [:]
        for library in input.libraries {
            let filer = NoteFiler(tokenizer: tokenizer, model: model)
            try await filer.update(notes: library.notes.map {
                FilingNote(id: $0.id, revision: "1", title: $0.title, body: $0.body)
            })
            filers[library.libraryId] = filer
        }
        var pieceMismatches = 0, scoreRows = 0, missingScores = 0
        var relevanceDrift = 0.0, similarityDrift = 0.0
        var official = 0, officialHeld = 0, officialMismatches: [String] = [], all = 0, allMismatches: [String] = []
        var officialReasons = 0, allReasons = 0
        for item in input.cases {
            let filer = filers[item.libraryId]!
            let pieces = SecondTopicCheck.pieces(item.text)
            if !same(pieces, item.pieces) { pieceMismatches += 1 }
            if let dest = item.dest {
                official += 1
                let got = name(try await filer.secondTopicHold(item.text, destination: dest, byRules: item.byRules))
                if got != nil { officialHeld += 1 }
                if got != item.why, (got == nil) == (item.why == nil) { officialReasons += 1 }
                if (got == nil) != (item.why == nil) { officialMismatches.append("\(item.set) \(item.key) \(item.why ?? "file") \(got ?? "file")") }
            }
            for decision in item.decisions {
                all += 1
                let got = name(try await filer.secondTopicHold(item.text, destination: decision.dest, byRules: decision.byRules))
                if got != decision.why, (got == nil) == (decision.why == nil) { allReasons += 1 }
                if (got == nil) != (decision.why == nil) {
                    allMismatches.append("\(item.set) \(item.key) \(decision.dest) \(decision.why ?? "file") \(got ?? "file")")
                }
            }
            // Last, so that the checks above cannot reuse these scores.
            for (piece, expected) in zip(item.pieces, item.scores) {
                let got = try await filer.scores(piece)
                if got.count != expected.count { missingScores += 1 }
                for score in got {
                    guard let want = expected[score.noteID] else { missingScores += 1; continue }
                    scoreRows += 1
                    relevanceDrift = max(relevanceDrift, abs(score.relevance - want.relevance))
                    similarityDrift = max(similarityDrift, abs(score.similarity - want.similarity))
                }
            }
        }
        let report: [String: Any] = [
            "cases": input.cases.count, "pieceMismatches": pieceMismatches, "scoreRows": scoreRows,
            "missingScores": missingScores, "maxRelevanceDrift": relevanceDrift, "maxSimilarityDrift": similarityDrift,
            "v1Filed": official, "v1Held": officialHeld, "v1Mismatches": officialMismatches,
            "allDestinationDecisions": all, "allDestinationMismatches": allMismatches.count,
            "v1ReasonOnly": officialReasons, "allReasonOnly": allReasons,
            "firstAllMismatches": Array(allMismatches.prefix(20)),
        ]
        print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }

    struct SecondFuzz: Decodable {
        struct Row: Decodable {
            let text: String
            let words: [String]
            let correction: Bool
            let pieces: [String]
            init(from decoder: Decoder) throws {
                var row = try decoder.unkeyedContainer()
                text = try row.decode(String.self)
                words = try row.decode([String].self)
                correction = try row.decode(Bool.self)
                pieces = try row.decode([String].self)
            }
        }
        let points: [Row]
        let texts: [Row]
    }

    static func secondFuzz(_ options: Options) throws {
        let input = try JSONDecoder().decode(SecondFuzz.self, from: Data(contentsOf: options.url("fixtures")))
        for (label, rows) in [("points", input.points), ("texts", input.texts)] {
            var words: [String] = [], correction: [String] = [], pieces: [String] = []
            for row in rows {
                let code = row.text.unicodeScalars.prefix(60).map { String($0.value, radix: 16) }.joined(separator: " ")
                if !same(SecondTopicCheck.titleWords(row.text), row.words) { words.append(code) }
                if SecondTopicCheck.isCorrection(row.text) != row.correction { correction.append(code) }
                if !same(SecondTopicCheck.pieces(row.text), row.pieces) { pieces.append(code) }
            }
            print(label, rows.count, "words", words.count, "correction", correction.count, "pieces", pieces.count)
            for (kind, list) in [("words", words), ("correction", correction), ("pieces", pieces)] where !list.isEmpty {
                print("  \(kind):", list.prefix(label == "points" ? 200 : 8).joined(separator: ", "))
            }
        }
    }

    /// Added time of the check on a built index, by the number of pieces. Every piece is scored, as when the capture files.
    static func secondBench(_ options: Options) async throws {
        let cells = try fixtures(options).cells
        let (tokenizer, model, _) = try await load(options)
        var report: [String: Any] = [:]
        for size in [10, 50] {
            var times: [Int: [Double]] = [:]
            for cell in cells where cell.set == "close" && cell.size == size && cell.lib < 6 {
                let filer = NoteFiler(tokenizer: tokenizer, model: model)
                try await filer.update(notes: notes(cell))
                let sentences = cell.queries.flatMap { SecondTopicCheck.pieces($0.text) }
                for count in [1, 2, 3, 5, 10] {
                    for round in 0...20 {
                        let parts = (0..<count).map { sentences[(round * count + $0) % sentences.count] }
                        let start = now()
                        for part in parts { _ = try await filer.scores(part) }
                        // The first round warms each tensor shape.
                        if round > 0 { times[count, default: []].append(now() - start) }
                    }
                }
            }
            var row: [String: Any] = [:]
            for (count, values) in times {
                let sorted = values.sorted()
                row["pieces\(count)"] = ["p50": sorted[sorted.count / 2], "p95": sorted[Int(Double(sorted.count - 1) * 0.95)],
                                        "runs": sorted.count]
            }
            report["notes\(size)"] = row
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }
}

extension Main {
    struct CommandFuzz: Decodable {
        let text: String
        let title: String
        let others: [String]
        let correction: Bool
        let names: Bool
    }

    /// The two changed text steps against check 2, on mixed commands and titles.
    static func commandFuzz(_ options: Options) throws {
        let rows = try JSONDecoder().decode([CommandFuzz].self, from: Data(contentsOf: options.url("fixtures")))
        var correction: [String] = [], names: [String] = []
        for row in rows {
            if SecondTopicCheck.isCorrection(row.text, filingTo: row.title) != row.correction {
                correction.append("\(row.title.debugDescription) \(row.text.debugDescription)")
            }
            let got = SecondTopicCheck.namesAnother(SecondTopicCheck.titleWords(row.text),
                                                    destination: SecondTopicCheck.titleWords(row.title),
                                                    others: row.others.map(SecondTopicCheck.titleWords))
            if got != row.names { names.append("\(row.title.debugDescription) \(row.others) \(row.text.debugDescription)") }
        }
        print("command fuzz", rows.count, "correction", correction.count, "names", names.count,
              "clean", rows.filter { !$0.correction }.count, "named", rows.filter(\.names).count)
        for line in (correction + names).prefix(12) { print(" ", line) }
    }
}
