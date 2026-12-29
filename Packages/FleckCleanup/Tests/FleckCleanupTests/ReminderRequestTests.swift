import Testing
@testable import FleckCleanup

@Suite struct ReminderRequestTests {
    @Test(arguments: [
        ("about the early pickup on Friday", "About the early pickup on Friday."),
        ("of the permit deadline", "Of the permit deadline."),
        ("that the shop is closed", "That the shop is closed."),
        ("when camp starts", "When camp starts."),
        ("if the train is late", "If the train is late."),
        ("on Friday", "On Friday."),
        ("at noon", "At noon.")
    ]) func restoresTheRequestWithoutTheFiledTitle(row: (String, String)) {
        let (body, proposal) = row
        let raw = "Family calendar remind me " + body
        let expected = "Remind me " + body + "."
        let result = Checker.final(raw, proposal, raw, "Family Calendar")
        #expect(result.text == expected)
        #expect(result.source == .mended)
    }

    @Test func restoresJustTheMissingRecipient() {
        let raw = "Remind me about the pickup."
        let result = Checker.final(raw, "Remind about the pickup.", raw, nil)
        #expect(result.text == raw)
        #expect(result.source == .mended)
    }

    @Test func keepsTheRequestWhenNeitherProposalNorRulesIsFaithful() {
        let raw = "Family Calendar: Remind me about the early pickup on Friday."
        let unsafe = "The late pickup on Monday costs 99 dollars."
        let result = Checker.final(raw, unsafe, "Pickup.", "Family Calendar")
        #expect(result.text == "Remind me about the early pickup on Friday.")
    }

    @Test(arguments: [
        ("Remind me to call Sam.", "Call Sam.", "Call Sam."),
        ("Don't let me forget to call Sam.", "Call Sam.", "Don't let me forget to call Sam."),
        ("She reminded me about the meeting.", "She reminded me about the meeting.", "She reminded me about the meeting."),
        ("Note to self, call Sam.", "Call Sam.", "Call Sam.")
    ]) func leavesExistingConventionsAlone(row: (String, String, String)) {
        let (raw, proposal, expected) = row
        let result = Checker.final(raw, proposal, raw, nil)
        #expect(!result.issues.contains { $0.kind == "reminder-request" })
        #expect(result.text == expected)
    }
}
