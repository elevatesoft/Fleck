import FleckFiling
import Testing

@Suite struct SecondTopicTests {
    @Test func piecesSplitAtClausesAndJoinShortFragments() {
        #expect(SecondTopicCheck.pieces("Water the tomatoes tonight, and book the van service. Ok then")
            == ["Water the tomatoes tonight,", "and book the van service. Ok then"])
        #expect(SecondTopicCheck.pieces("Order compost bags - then ring the dentist surgery")
            == ["Order compost bags", "then ring the dentist surgery"])
        let many = Array(repeating: "Paint garden fence.", count: 14).joined(separator: " ")
        #expect(SecondTopicCheck.pieces(many).count == 10)
    }

    @Test func takingSomethingBackIsACorrection() {
        for text in ["Actually put that in the garden one", "No, the van", "Don\u{2019}t save this", "Scratch that."] {
            #expect(SecondTopicCheck.isCorrection(text), "\(text)")
        }
        #expect(!SecondTopicCheck.isCorrection("Water the tomatoes tonight"))
    }

    @Test func titleWordsIgnoreCaseAccentsAndApostrophes() {
        #expect(SecondTopicCheck.titleWords("Zo\u{EB}\u{2019}s Caf\u{E9}_list") == ["zoes", "cafe", "list"])
    }
}

@Suite struct SecondTopicTwoTests {
    @Test func anOpeningCommandNamingTheNoteIsNotACorrection() {
        #expect(!SecondTopicCheck.isCorrection("Um, put this in the Garden note: water the beans", filingTo: "Garden note"))
        #expect(!SecondTopicCheck.isCorrection("This one belongs in my garden. Water the beans", filingTo: "Garden"))
        #expect(SecondTopicCheck.isCorrection("Water the beans, put this in the garden", filingTo: "Garden"))
        #expect(SecondTopicCheck.isCorrection("Put this in the garden. Actually, no", filingTo: "Garden"))
        #expect(SecondTopicCheck.isCorrection("Put this in the gardens", filingTo: "Garden"))
    }

    @Test func aTitleInsideTheChosenTitleIsNotAnotherNote() {
        func named(_ text: String) -> Bool {
            SecondTopicCheck.namesAnother(SecondTopicCheck.titleWords(text),
                                          destination: ["garden", "orders"], others: [["garden"]])
        }
        #expect(!named("For garden orders, seed trays"))
        #expect(named("For garden orders, and the garden too"))
    }
}

@Suite struct SameTitleTests {
    @Test func aTitleTwoNotesShareStillNamesTheOtherOne() {
        func named(_ text: String, _ others: [[String]]) -> Bool {
            SecondTopicCheck.namesAnother(SecondTopicCheck.titleWords(text), destination: ["shed", "repairs"], others: others)
        }
        #expect(named("Shed repairs, the roof is torn", [["shed", "repairs"]]))
        #expect(!named("Shed repairs, the roof is torn", [["shed"]]))
    }
}
