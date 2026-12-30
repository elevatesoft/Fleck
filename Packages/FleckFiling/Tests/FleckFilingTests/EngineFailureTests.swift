import Foundation
import Testing
import os

@testable import FleckFiling

private final class FlakyModel: FilingModel {
    /// Rerank calls with more than one passage fail while this is above zero.
    let failingReranks = OSAllocatedUnfairLock(initialState: 0)
    let dead = OSAllocatedUnfairLock(initialState: false)

    private func check() throws {
        if dead.withLock({ $0 }) { throw FilingError.invalidModelOutput }
    }

    func embed(query: [Int32]) throws -> [Float] { try check(); return [1, 0] }
    // The garden note sits a little off every capture and the kitchen note on it, so a check on the garden note reranks.
    func embed(passages: [[Int32]]) throws -> [[Float]] {
        try check()
        return passages.map { $0.contains(103) ? [0.8, 0.6] : [1, 0] }
    }
    func rerank(query: [Int32], passages: [[Int32]]) throws -> [Float] {
        try check()
        let fail = failingReranks.withLock { left -> Bool in
            guard passages.count > 1, left > 0 else { return false }
            left -= 1
            return true
        }
        if fail { throw FilingError.invalidModelOutput }
        return passages.map { _ in 0 }
    }
}

@Suite struct EngineFailureTests {
    private func engine(_ model: FlakyModel) throws -> FilingEngine {
        // The smallest vocabulary the tokenizer accepts: its size and the ids of [CLS] and [SEP] are fixed.
        var words = (0..<30522).map { "[unused\($0)]" }
        words.replaceSubrange(100...106, with: ["[UNK]", "[CLS]", "[SEP]", "garden", "kitchen", "water", "paint"])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("vocab-\(UUID()).txt")
        try words.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let engine = FilingEngine(filer: NoteFiler(tokenizer: try WordPieceTokenizer(vocabularyFile: file), model: model))
        engine.index([
            FilingNote(id: "a", revision: "1", title: "Garden", body: "water the garden"),
            FilingNote(id: "b", revision: "1", title: "Kitchen", body: "paint the kitchen"),
        ])
        return engine
    }

    private func check(_ engine: FilingEngine) async -> SecondTopicResult {
        await engine.secondTopicCheck("water tomatoes tonight", destination: "a", byRules: false)
    }

    @Test func oneFailedCallHoldsThatCaptureOnly() async throws {
        let model = FlakyModel()
        let engine = try engine(model)
        model.failingReranks.withLock { $0 = 1 }
        #expect(await check(engine) == .hold(.failedCall))
        #expect(engine.state == .ready)
        #expect(await check(engine) == .file)
    }

    @Test func deadModelsMakeTheEngineUnusable() async throws {
        let model = FlakyModel()
        let engine = try engine(model)
        #expect(await check(engine) == .file)
        model.dead.withLock { $0 = true }
        // A different capture: the last one's scores are kept.
        #expect(await engine.secondTopicCheck("paint the kitchen door", destination: "b", byRules: false) == .unusable)
        #expect(engine.state == .failed("model calls keep failing"))
        #expect(await check(engine) == .unusable)
    }

    @Test func threeFailuresInARowMakeTheEngineUnusable() async throws {
        let model = FlakyModel()
        let engine = try engine(model)
        model.failingReranks.withLock { $0 = 3 }
        #expect(await check(engine) == .hold(.failedCall))
        #expect(await check(engine) == .hold(.failedCall))
        #expect(await check(engine) == .unusable)
    }

    @Test func missingFilesAreUnusableAndAnUnknownDestinationHolds() async throws {
        let missing = FilingEngine(directory: URL(fileURLWithPath: "/nonexistent"))
        #expect(await check(missing) == .unusable)
        let engine = try engine(FlakyModel())
        #expect(await engine.secondTopicCheck("water", destination: "z", byRules: false) == .hold(.notIndexed))
    }

    @Test func aRejectedLibraryHoldsUntilAValidOneArrives() async throws {
        let engine = try engine(FlakyModel())
        #expect(await check(engine) == .file)
        let note = FilingNote(id: "a", revision: "2", title: "Garden", body: "water the garden")
        engine.index([note, note])
        #expect(await check(engine) == .hold(.notIndexed))
        engine.index([note])
        #expect(await check(engine) == .file)
    }
}
