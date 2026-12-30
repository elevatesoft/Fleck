import Foundation
import Testing
@testable import FleckFiling

/// Token ids: 103 garden, 104 kitchen, 105 water, 106 paint.
private struct PoorFitElsewhereModel: FilingModel {
    func embed(query: [Int32]) throws -> [Float] {
        if query.contains(106) { return [0, 1] }
        if query.contains(105) { return [0.70710678, 0.70710678] }
        return [1, 0]
    }

    func embed(passages: [[Int32]]) throws -> [[Float]] {
        passages.map { $0.contains(106) ? [0, 1] : [1, 0] }
    }

    func rerank(query: [Int32], passages: [[Int32]]) throws -> [Float] {
        passages.map { $0.contains(106) ? 5 : 0 }
    }
}

@Suite struct SecondTopicHoldTests {
    private func filer() async throws -> NoteFiler {
        var words = (0..<30522).map { "[unused\($0)]" }
        words.replaceSubrange(100...106, with: ["[UNK]", "[CLS]", "[SEP]", "garden", "kitchen", "water", "paint"])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("vocab-\(UUID()).txt")
        try words.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let filer = NoteFiler(tokenizer: try WordPieceTokenizer(vocabularyFile: file), model: PoorFitElsewhereModel())
        try await filer.update(notes: [
            FilingNote(id: "a", revision: "1", title: "Garden", body: "water the garden"),
            FilingNote(id: "b", revision: "1", title: "Kitchen", body: "paint the kitchen"),
        ])
        return filer
    }

    @Test func allowingPoorFitSurfacesAnElsewhereHoldThatThePoorFitShortCircuitHides() async throws {
        let filer = try await filer()
        let text = "water the tomato seedlings, and paint the old door"
        let normal = try await filer.secondTopicHold(text, destination: "a", byRules: false)
        #expect(normal == SecondTopicHold.piecePoorFit)
        let optIn = try await filer.secondTopicHold(text, destination: "a", byRules: false, allowingPoorFit: true)
        #expect(optIn == SecondTopicHold.pieceElsewhere)
    }

    @Test func allowingPoorFitWaivesOnlyAPoorFit() async throws {
        let filer = try await filer()
        let text = "water the tomato seedlings"
        let normal = try await filer.secondTopicHold(text, destination: "a", byRules: false)
        #expect(normal == SecondTopicHold.piecePoorFit)
        let optIn = try await filer.secondTopicHold(text, destination: "a", byRules: false, allowingPoorFit: true)
        #expect(optIn == nil)
    }

    @Test func allowingPoorFitRetainsANamedRival() async throws {
        let filer = try await filer()
        let text = "water the tomato seedlings, and paint the kitchen door"
        let normal = try await filer.secondTopicHold(text, destination: "a", byRules: false)
        #expect(normal == SecondTopicHold.namesAnotherNote)
        let optIn = try await filer.secondTopicHold(text, destination: "a", byRules: false, allowingPoorFit: true)
        #expect(optIn == SecondTopicHold.namesAnotherNote)
    }
}
