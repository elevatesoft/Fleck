import Testing
@testable import FleckCleanup

@Suite struct FileOpeningTests {
    @Test(arguments: [
        ("Invoices, send the Acme invoice for $450, not $540.", "Invoices", "Send the Acme invoice for $450, not $540."),
        ("Groceries buy milk and eggs.", "Groceries", "Buy milk and eggs."),
        ("Groceries. Buy milk and eggs.", "Groceries", "Buy milk and eggs."),
        ("Add to groceries: bread, coffee, and tea.", "Groceries", "Bread, coffee, and tea."),
        ("Project Plan: launch date, budget, and owner.", "Project Plan", "Launch date, budget, and owner.")
    ]) func removesOnlyTheOpeningFromModelAndRules(row: (String, String, String)) {
        let (raw, destination, expected) = row
        #expect(Checker.final(raw, raw, raw, destination).text == expected)
        #expect(Checker.final(raw, "", raw, destination).text == expected)
    }

    @Test func removesTheOpeningFromLightCleanup() {
        let raw = "Groceries buy milk and eggs."
        let result = Checker.final(raw, "", "Groceries buy three zebras.", "Groceries")
        #expect(result.text == "Buy milk and eggs.")
        #expect(result.source == .light)
    }

    @Test(arguments: [
        ("Groceries buy milk and eggs.", nil),
        ("Inbox buy milk and eggs.", "Inbox"),
        ("Groceries.", "Groceries"),
        ("Groceries are too expensive.", "Groceries"),
        ("Budget is 500 dollars.", "Budget"),
        ("Groceries, which are too expensive, are harder to buy.", "Groceries")
    ] as [(String, String?)]) func keepsUnfiledOrSubstantiveOpenings(pair: (String, String?)) {
        let (text, destination) = pair
        #expect(Checker.final(text, text, text, destination).text == text)
    }

    @Test func correctsTheRecipientAfterARecognizedFullStop() {
        let raw = "Gift Ideas, buy a gift for Mom. Sorry, I mean Dad."
        let expected = "Buy a gift for Dad."
        #expect(Checker.final(raw, raw, raw, "Gift Ideas").text == expected)
        #expect(Checker.final(raw, "", raw, "Gift Ideas").text == expected)
    }

    @Test(arguments: [
        "Buy a gift for Mom. Sorry I missed your call.",
        "Buy a gift for Mom. Sorry, I mean Dad was not there."
    ]) func leavesIndependentApologiesAlone(raw: String) {
        #expect(Checker.final(raw, raw, raw, nil).text == raw)
    }
}
