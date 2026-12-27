import Foundation
import Testing
@testable import FleckFiling

@Suite struct TextTests {
    @Test func normalizesLikeTheReference() {
        #expect(FilingText.normalized("  Straße\u{2019}s\u{00A0}ﬁle \n NOW ") == "strasse's file now")
    }

    @Test func contentStems() {
        #expect(FilingText.terms("Please add the galvanized hinges and copies") == ["galvaniz", "hing", "copy"])
    }

    @Test(arguments: ["put it in the inbox", "add this to my list", "the garden note needs it", "never mind that", "don't file this"])
    func holdsSpokenIntent(_ text: String) {
        #expect(FilingText.hasSpokenIntent(text))
    }

    @Test(arguments: ["buy two galvanized hinges by thursday", "inboxes are full of notebooks"])
    func ordinaryCapturesPass(_ text: String) {
        #expect(!FilingText.hasSpokenIntent(text))
    }

    @Test func sentenceSplit() {
        #expect(FilingText.sentences("One. Two!  Three? v1.5 stays; end") == ["One.", "Two!", "Three?", "v1.5 stays;", "end"])
    }
}

@Suite struct RuleTests {
    func score(_ id: String, _ relevance: Double, _ similarity: Double) -> NoteScore {
        NoteScore(noteID: id, relevance: relevance, similarity: similarity)
    }

    @Test func filesOnlyWhenBothRankTheSameNoteFirstByTheCut() {
        #expect(NoteFiler.rule([score("a", 9, 0.9), score("b", -2, 0.8)]).noteID == "a")
        #expect(NoteFiler.rule([score("a", 9, 0.8), score("b", -2, 0.9)]) == .hold(.modelsDisagree, lead: nil))
        #expect(NoteFiler.rule([score("a", 1, 0.81), score("b", 0, 0.8)]).noteID == nil)
    }

    @Test func aLaterMoveLiftsAnUndo() {
        let undo = FilingFeedback(captureID: "1", text: "Buy  Hinges", action: .undo)
        let move = FilingFeedback(captureID: "1", text: "buy hinges", action: .move)
        #expect(NoteFiler.undone([undo]).contains(Array("buy hinges".unicodeScalars)))
        #expect(NoteFiler.undone([undo, move]).isEmpty)
    }
}
