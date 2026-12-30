import Testing
@testable import FleckCleanup

@Suite struct SpokenAddressTests {
    @Test(arguments: [
        ("Email sana at northwind dot io.", "Email sana at northwind. Dot io.", "Email sana at northwind dot io."),
        ("Visit example dot org later.", "Visit example dot. Org later.", "Visit example dot org later."),
        ("Mail sana@example dot org.", "Mail sana@example. Dot org.", "Mail sana@example dot org."),
        ("Open app/events dot example dot com.", "Open app/events. Dot example.com.", "Open app/events dot example.com."),
        ("Visit example.org later.", "Visit example. Org later.", "Visit example.org later."),
        ("Visit example dot org later.", "Visit example Org later.", "Visit example dot org later."),
        ("Email sana at northwind dot io.", "Email sana@northwind.io.", "Email sana@northwind.io."),
        ("Mail sana@example dot org.", "Mail sana@example.org.", "Mail sana@example.org."),
        ("Open app/events dot example dot com.", "Open app/events.example.com.", "Open app/events.example.com."),
        ("Visit example dot org. Send the note.", "Visit example.org. Send the note.", "Visit example.org. Send the note.")
    ]) func protectsIntraAddressBoundaries(row: (String, String, String)) {
        let (raw, proposal, expected) = row
        #expect(Checker.final(raw, proposal, raw, nil).text == expected)
    }

    @Test(arguments: [
        ("draw a dot. I like it", "Draw a dot. I like it."),
        ("put a dot in the margin", "Put a dot in the margin."),
        ("buy a dot grid notebook. Bring a pen too", "Buy a dot grid notebook. Bring a pen too."),
        ("I spoke to Dr. Lin yesterday", "I spoke to Dr. Lin yesterday.")
    ]) func leavesOrdinaryBoundariesAlone(pair: (String, String)) {
        let (raw, proposal) = pair
        #expect(Checker.final(raw, proposal, raw, nil).text == proposal)
    }

    @Test(arguments: [
        ("email devon at devon at northwind dot com about the figma handoff", "Email Devon at northwind dot com about the Figma handoff."),
        ("Send the proposal to Rafael at Rafael at studio.com by Wednesday via HubSpot", "Send the proposal to Rafael at studio.com by Wednesday via HubSpot."),
        ("email leila at leila at northwind dot io about the contract", "Email Leila at northwind.io about the contract."),
        ("email devon at devon at northwind dot com before 5 pm", "Email devon@northwind.com before 5 PM."),
        ("Email Leila at leila@northwind.io about the contract.", "Email Leila at northwind.io about the contract."),
        ("Email Rafael at rafael@studio.com, then call Rafael.", "Email Rafael at studio.com, then call Rafael twice."),
        ("Email RAFAEL at rafael@studio.com.", "Email rafael@studio.com."),
        ("Email Maya at maya@studio.", "Email maya@studio.")
    ]) func keepsBothRecipientAndLocalPart(pair: (String, String)) {
        let (raw, proposal) = pair
        let result = Checker.final(raw, proposal, raw, nil)
        #expect(result.text == raw)
        #expect(result.source == .rules)
    }

    @Test(arguments: [
        ("email devon at devon at northwind dot com about the figma handoff", "Email Devon at devon at Northwind dot com about the Figma handoff."),
        ("Email Leila at Leila at northwind dot io about the contract.", "Email Leila at leila@northwind.io about the contract."),
        ("Email Rafael at rafael@studio.com.", "Email Rafael (rafael@studio.com)."),
        ("email devon at devon at northwind dot com before 5 pm", "Email Devon at devon at northwind.com before 5 PM."),
        ("Meet Maya at Maya at 3.", "Meet Maya at Maya at 3."),
        ("Send the the invoice.", "Send the invoice.")
    ]) func allowsFaithfulAddressesAndOrdinaryStutterCleanup(pair: (String, String)) {
        let (raw, proposal) = pair
        #expect(Checker.final(raw, proposal, raw, nil).text == proposal)
    }

    @Test func keepsTheRawAddressWhenRulesAlsoLostTheLocalPart() {
        let raw = "Send the proposal to Rafael at Rafael at studio.com."
        let incomplete = "Send the proposal to Rafael at studio.com."
        #expect(Checker.final(raw, incomplete, incomplete, nil).text == raw)
    }
}
