import CryptoKit
import Foundation
import Testing
@testable import FleckFiling

private let fixtureFolder = ProcessInfo.processInfo.environment["JUDGE_FIXTURES"].map { URL(fileURLWithPath: $0) }
private let modelFolder = ProcessInfo.processInfo.environment["CONTENT_MODELS"].map { URL(fileURLWithPath: $0) }

private struct Case: Decodable {
    struct Candidate: Decodable { let note: String, e5: Double, l6: Double, note_chunks: Int }
    let id: String, lib: String, capture: String
    let judge_ran: Bool
    let why_not: String?, held_key: String?, answer: String?
    let candidates: [Candidate]?
    let features: [Double]?
    let p: Double?
}

private struct Note: Decodable { let id: String, title: String, body: String }

private func cases() throws -> [Case] {
    let text = try String(contentsOf: fixtureFolder!.appendingPathComponent("fixtures.jsonl"), encoding: .utf8)
    return try text.split(separator: "\n").map { try JSONDecoder().decode(Case.self, from: Data($0.utf8)) }
}

private func reason(_ key: String?) -> FilingJudgeReason? {
    let keys = ["names", "resolver", "noteligible", "host", "lead", "disagree", "short", "check", "few", "other"]
    return key.flatMap(keys.firstIndex(of:)).flatMap(FilingJudgeReason.init(rawValue:))
}

@Suite struct JudgeTests {
    @Test func theShippedHeadIsTheFrozenFile() {
        let digest = SHA256.hash(data: Data(FilingJudgeHead.shippedJSON.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(digest == "1151729ca7ffe2bef1b5676e7e36d573f4c8c21053b60ab51cdeff54cdf6a1af")
        #expect(FilingJudgeHead.shipped?.tau == 0.8791590725386021)
    }

    @Test(arguments: ["put it in the Inbox", "Don’t file the hinges", "buy hinges, scratch that", "add this to the garden note",
                      "buy hinges. Scratch that one.", "Feed the mint, or rather the basil", "no need to save this"])
    func optOutsAndSpokenDestinationsAreNeverJudged(_ text: String) {
        #expect(FilingJudgeText.excluded(text))
    }

    @Test(.enabled(if: fixtureFolder != nil))
    func featuresAndHeadMatchTheReference() throws {
        let head = try #require(FilingJudgeHead.shipped)
        var judged = 0
        for row in try cases() {
            if row.why_not?.hasSuffix("regex") == true { #expect(FilingJudgeText.excluded(row.capture), "\(row.id)") }
            guard row.judge_ran, let expected = row.features, let rows = row.candidates else { continue }
            #expect(!FilingJudgeText.excluded(row.capture), "\(row.id)")
            let candidates = rows.map {
                FilingJudgement.Candidate(noteID: $0.note, similarity: $0.e5, relevance: $0.l6, chunks: $0.note_chunks)
            }
            let features = NoteFiler.judgeFeatures(candidates, reason: reason(row.held_key),
                                                   sentences: SecondTopicCheck.pieces(row.capture).count,
                                                   words: FilingJudgeText.wordCount(row.capture))
            let apart = zip(features, expected).enumerated().filter { abs($0.element.0 - $0.element.1) > 1e-9 }.map(\.offset)
            #expect(features.count == expected.count && apart.isEmpty, "\(row.id) features \(apart)")
            #expect(abs(head.probability(expected) - (row.p ?? -1)) < 1e-9, "\(row.id)")
            judged += 1
        }
        #expect(judged > 0)
    }

    @Test(.enabled(if: fixtureFolder != nil && modelFolder != nil))
    func theTwoPartGuardMatchesTheReference() async throws {
        struct Row: Decodable {
            struct Piece: Decodable { let piece: String, terms: Int }
            let id: String, lib: String, capture: String, note: String, source: String
            let pieces: [Piece]
            let answer: String?
        }
        let directory = modelFolder!
        let tokenizer = try WordPieceTokenizer(vocabularyFile: directory.appendingPathComponent("vocab.txt"))
        let model = try CoreMLFilingModel(e5: directory.appendingPathComponent("e5.mlmodelc"),
                                          crossEncoder: directory.appendingPathComponent("ce.mlmodelc"), tokenizer: tokenizer)
        let libraries = try JSONDecoder().decode(
            [String: [Note]].self, from: Data(contentsOf: fixtureFolder!.appendingPathComponent("libraries.json")))
        let text = try String(contentsOf: fixtureFolder!.appendingPathComponent("two-part.jsonl"), encoding: .utf8)
        var filers: [String: NoteFiler] = [:]
        var checked = 0, same = 0
        for line in text.split(separator: "\n") {
            let row = try JSONDecoder().decode(Row.self, from: Data(line.utf8))
            #expect(SecondTopicCheck.pieces(row.capture) == row.pieces.map(\.piece), "\(row.id)")
            #expect(SecondTopicCheck.pieces(row.capture).map { FilingText.terms($0).count } == row.pieces.map(\.terms), "\(row.id)")
            // Rules and lead-in filings are never guarded; the router decides that.
            guard row.source == "scorer" || row.source == "judge" else { continue }
            var filer = filers[row.lib]
            if filer == nil {
                let new = NoteFiler(tokenizer: tokenizer, model: model)
                try await new.update(notes: libraries[row.lib]!.map {
                    FilingNote(id: $0.id, revision: "1", title: $0.title, body: $0.body)
                })
                filers[row.lib] = new
                filer = new
            }
            let held = try await filer!.hasStrayPiece(row.capture, destination: row.note)
            checked += 1
            if held == (row.answer == nil) { same += 1 } else { print("JUDGE twopart \(row.id) held \(held)") }
        }
        print("JUDGE twopart cases \(checked) same \(same)")
        #expect(checked > 0 && same == checked)
    }

    @Test(.enabled(if: fixtureFolder != nil && modelFolder != nil))
    func theModelsGiveTheReferenceAnswers() async throws {
        let directory = modelFolder!
        let tokenizer = try WordPieceTokenizer(vocabularyFile: directory.appendingPathComponent("vocab.txt"))
        let model = try CoreMLFilingModel(e5: directory.appendingPathComponent("e5.mlmodelc"),
                                          crossEncoder: directory.appendingPathComponent("ce.mlmodelc"), tokenizer: tokenizer)
        let head = try #require(FilingJudgeHead.shipped)
        let libraries = try JSONDecoder().decode(
            [String: [Note]].self, from: Data(contentsOf: fixtureFolder!.appendingPathComponent("libraries.json")))
        var filers: [String: NoteFiler] = [:]
        var judged = 0, order = 0, same = 0, worstE5 = 0.0, worstL6 = 0.0, worstP = 0.0, nearest = 1.0
        for row in try cases() where row.judge_ran {
            var filer = filers[row.lib]
            if filer == nil {
                let new = NoteFiler(tokenizer: tokenizer, model: model)
                try await new.update(notes: libraries[row.lib]!.map {
                    FilingNote(id: $0.id, revision: "1", title: $0.title, body: $0.body)
                })
                filers[row.lib] = new
                filer = new
            }
            var held = reason(row.held_key)
            if held == .lead || held == .disagree { held = nil }
            let result = try #require(try await filer!.judge(row.capture, held: held, head: head), "\(row.id)")
            let expected = row.candidates!
            judged += 1
            if result.candidates.map(\.noteID) == expected.map(\.note) {
                order += 1
                for (a, b) in zip(result.candidates, expected) {
                    #expect(a.chunks == b.note_chunks, "\(row.id) \(a.noteID)")
                    worstE5 = max(worstE5, abs(a.similarity - b.e5))
                    worstL6 = max(worstL6, abs(a.relevance - b.l6))
                }
            } else {
                print("JUDGE order \(row.id) \(result.candidates.map(\.noteID)) != \(expected.map(\.note))")
            }
            worstP = max(worstP, abs(result.probability - row.p!))
            nearest = min(nearest, abs(row.p! - head.tau))
            if result.noteID == row.answer {
                same += 1
            } else {
                print("JUDGE answer \(row.id) \(result.noteID ?? "inbox") != \(row.answer ?? "inbox") p \(result.probability) \(row.p!)")
            }
        }
        print("JUDGE parity cases \(judged) order \(order) answers \(same) e5 \(worstE5) l6 \(worstL6) p \(worstP) nearest tau \(nearest)")
        #expect(same == judged)
    }
}

private let benchPlan = ProcessInfo.processInfo.environment["JUDGE_BENCH"]

private struct Plan: Decodable {
    struct Query: Decodable { let text: String }
    struct Library: Decodable { let notes: [Note]; let queries: [Query] }
    let libraries: [Library]
}

private func footprint() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return Int(info.phys_footprint / 1_048_576)
}

@Suite struct JudgeTimings {
    @Test(.enabled(if: benchPlan != nil && modelFolder != nil))
    func theJudgeAtEachLibrarySize() async throws {
        let directory = modelFolder!
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: URL(fileURLWithPath: benchPlan!)))
        let tokenizer = try WordPieceTokenizer(vocabularyFile: directory.appendingPathComponent("vocab.txt"))
        let model = try CoreMLFilingModel(e5: directory.appendingPathComponent("e5.mlmodelc"),
                                          crossEncoder: directory.appendingPathComponent("ce.mlmodelc"), tokenizer: tokenizer)
        try model.warmUp()
        let head = try #require(FilingJudgeHead.shipped)
        let clock = ContinuousClock()
        func milliseconds(_ value: Duration) -> Double { value / .milliseconds(1) }
        for library in plan.libraries {
            let filer = NoteFiler(tokenizer: tokenizer, model: model)
            try await filer.update(notes: library.notes.map { FilingNote(id: $0.id, revision: "1", title: $0.title, body: $0.body) })
            var decide: [Double] = [], judge: [Double] = []
            for query in library.queries.prefix(40) {
                let start = clock.now
                _ = try await filer.decide(query.text)
                decide.append(milliseconds(clock.now - start))
            }
            let before = footprint()
            for query in library.queries.prefix(40) {
                let start = clock.now
                let result = try await filer.judge(query.text, held: nil, head: head)
                if result != nil { judge.append(milliseconds(clock.now - start)) }
            }
            let added = footprint() - before
            decide.sort()
            judge.sort()
            guard !judge.isEmpty else { continue }
            print(String(format: "JUDGE time notes %d: judge n %d median %.0f p95 %.0f max %.0f ms; decide median %.0f p95 %.0f ms; footprint %d MB, judge calls added %d MB",
                         library.notes.count, judge.count, judge[judge.count / 2], judge[judge.count * 95 / 100], judge.last!,
                         decide[decide.count / 2], decide[decide.count * 95 / 100], footprint(), added))
        }
    }
}

/// Captures that say "paint" sit off the garden note; every other one sits nearer the kitchen note.
private struct TwoNoteModel: FilingModel {
    func embed(query: [Int32]) throws -> [Float] { query.contains(106) ? [0, 1] : [1, 0] }
    func embed(passages: [[Int32]]) throws -> [[Float]] { passages.map { $0.contains(103) ? [0.8, 0.6] : [1, 0] } }
    func rerank(query: [Int32], passages: [[Int32]]) throws -> [Float] { passages.map { $0.contains(104) ? 5 : 0 } }
}

@Suite struct JudgeCheckOrderTests {
    private func filer() async throws -> NoteFiler {
        var words = (0..<30522).map { "[unused\($0)]" }
        words.replaceSubrange(100...106, with: ["[UNK]", "[CLS]", "[SEP]", "garden", "kitchen", "water", "paint"])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("vocab-\(UUID()).txt")
        try words.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let filer = NoteFiler(tokenizer: try WordPieceTokenizer(vocabularyFile: file), model: TwoNoteModel())
        try await filer.update(notes: [
            FilingNote(id: "a", revision: "1", title: "Garden", body: "water the garden"),
            FilingNote(id: "b", revision: "1", title: "Kitchen", body: "paint the kitchen"),
        ])
        return filer
    }

    @Test func aPieceThatPointsElsewhereCountsOnlyBeforeOneThatFitsPoorly() async throws {
        let filer = try await filer()
        #expect(try await filer.pointsElsewhereFirst("water the tomato seedlings, and paint the old shed door", destination: "a"))
        #expect(try await !filer.pointsElsewhereFirst("paint the old shed door, and water the tomato seedlings", destination: "a"))
    }

    @Test func aCancelledCallStops() async throws {
        let filer = try await filer()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try await filer.pointsElsewhereFirst("water the tomato seedlings", destination: "a")
                return false
            } catch {
                return error is CancellationError
            }
        }
        #expect(await task.value)
    }
}
