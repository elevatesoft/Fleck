import Testing
@testable import FleckCleanup

@Suite struct CorrectedClockTests {
    @Test(arguments: [
        ("flight is at 6 40 sorry 6 50", "Flight is at 6:50."),
        ("the train leaves at 8 15 sorry 8 45", "The train leaves at 8:45."),
        ("6 40 sorry 6 50", "6:50."),
        ("Flight is at 6:40, sorry, 6:50.", "Flight is at 6:50."),
        ("flight is at 6 40 am sorry 6 50 am", "Flight is at 6:50 AM."),
        ("the train leaves at 8:15 pm sorry 8 45 pm", "The train leaves at 8:45 PM."),
        ("the train leaves at 18 15 sorry 18 45 on Sunday", "The train leaves at 18:45 on Sunday.")
    ]) func keepsTheCorrectedClockAsOneValue(pair: (String, String)) {
        let (raw, expected) = pair
        #expect(Checker.final(raw, expected, raw, nil).text == expected)
    }

    @Test func repairDoesNotKeepTheOldHourOrMinutes() {
        let raw = "Flight is at 6 40 sorry 6 50."
        #expect(Checker.final(raw, "Flight is at 6:40.", raw, nil).text == "Flight is at 6:50.")
    }

    @Test func doesNotCarryTheWithdrawnMeridiemIntoTheNewTime() {
        let raw = "Flight is at 6 40 pm sorry 6 50 am."
        let result = Checker.final(raw, "Flight is at 6:50 PM.", raw, nil).text
        #expect(result.lowercased().contains("6:50 am"))
        #expect(!result.lowercased().contains("6:50 pm"))
    }

    @Test func leavesUnrelatedNumbersAlone() {
        let raw = "Order 6 boxes at 40 dollars and 6 labels at 50 cents."
        #expect(Checker.final(raw, raw, raw, nil).text == raw)
    }

    @Test func doesNotTreatAnApologyAsACorrection() {
        let raw = "I am sorry about the delay."
        #expect(Checker.final(raw, raw, raw, nil).text == raw)
    }
}
