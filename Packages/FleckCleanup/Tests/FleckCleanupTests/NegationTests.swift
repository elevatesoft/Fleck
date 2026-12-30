import Testing
@testable import FleckCleanup

@Suite struct NegationTests {
    @Test(arguments: [
        ("Recipe for tomato soup with basil, no cream.", "Recipe for tomato soup with cream."),
        ("Use basil but no cream.", "Use basil and cream."),
        ("Use basil, no cream.", "Use no cream."),
        ("No onions in the soup.", "Onions in the soup."),
        ("No meetings Friday.", "No meetings."),
        ("Order tea, not coffee.", "Order tea and coffee."),
        ("Make the sauce without butter.", "Make the sauce with butter."),
        ("Don't call Priya.", "Call Priya."),
        ("Never share the address.", "Share the address."),
        ("No onions, but add cream.", "Add onions, but no cream."),
        ("I want basil, no cream, and more basil tomorrow.", "No cream, and more basil tomorrow."),
        ("Use basil, actually no cream.", "Use cream."),
        ("The clinic has no wait tonight.", "The clinic has a wait tonight."),
        ("There's no wait at the clinic.", "There's a wait at the clinic."),
        ("We had no wait and got a table.", "We had a wait and got a table."),
        ("There's no correction needed on the form.", "There's correction needed on the form."),
        ("I have no actually useful tools.", "I have useful tools."),
        ("Sana expected no wait today.", "Sana expected a wait today."),
        ("Is it ready? No. I mean to call Sam.", "Is it ready? I mean to call Sam."),
        ("Is it ready? No. Make it ready by noon.", "Is it ready? Make it ready by noon."),
        ("Sam is not coming. Priya is coming.", "Sam is coming. Priya is not coming."),
        ("Sam won't pay and Priya will pay.", "Sam will pay, and Priya won't pay."),
        ("The soup has no salt. The salad has salt.", "The soup has salt. The salad has no salt."),
        ("Add cream to the soup, no cream in the salad.", "Add no cream to the soup, cream in the salad."),
        ("Expect no wait, just walk in.", "Expect a wait, just walk in."),
        ("Sana expected no wait, so she came early.", "Sana expected a wait, so she came early."),
        ("There will be no wait, just walk in.", "There will be a wait, just walk in."),
        ("We saw no wait, which was nice.", "We saw a wait, which was nice."),
        ("There was almost no wait, so we ate early.", "There was almost a wait, so we ate early."),
        ("He is not coming. She is coming.", "He is coming. She is not coming."),
        ("The oven is not on. The fan is on.", "The oven is on. The fan is not on."),
        ("Sam is not in. Priya is in.", "Sam is in. Priya is not in."),
        ("Sam didn't. Priya did.", "Sam did. Priya didn't."),
        ("Sam has nothing. Priya has something.", "Sam has something. Priya has nothing."),
        ("Sam's older brother is not coming. Priya's older brother is coming.", "Sam's older brother is coming. Priya's older brother is not coming."),
        ("The oven is not on.", "The oven is not off."),
        ("She said there'd be two. No wait, just walk in.", "She said there'd be two. A wait, just walk in."),
        ("Sam won't go with Priya. Sam will go with Terry.", "Sam will go with Priya. Sam won't go with Terry.")
    ]) func unsafeRewriteKeepsRules(pair: (String, String)) {
        let (raw, proposal) = pair
        let result = Checker.final(raw, proposal, raw, nil)
        #expect(result.text == raw)
        #expect(result.source == .rules)
    }

    @Test(arguments: [
        ("Buy two, no wait, three apples.", "Buy three apples."),
        ("Buy two, sorry, I mean three apples.", "Buy three apples."),
        ("Buy two, scratch that, three apples.", "Buy three apples."),
        ("Buy two, no, make that three apples.", "Buy three apples."),
        ("The dentist is on Tuesday? No, wait, Wednesday at 3.", "The dentist is on Wednesday at 3."),
        ("Buy two, no wait, three apples, but no pears.", "Buy three apples, but no pears."),
        ("I do not want onions.", "I don't want onions."),
        ("Use basil with no cream.", "Use basil without cream."),
        ("Buy two no wait three apples.", "Buy three apples."),
        ("Sam isn't coming. Priya is coming", "Sam is not coming. Priya is coming."),
        ("He isn't coming. She is coming", "He is not coming. She is coming."),
        ("The oven is not on. The fan is on", "The oven isn't on. The fan is on.")
    ]) func faithfulRewriteRemainsEligible(pair: (String, String)) {
        let (raw, proposal) = pair
        let result = Checker.final(raw, proposal, raw, nil)
        #expect(result.text == proposal)
        #expect(result.source != .rules)
    }

    @Test func repairsNegativeWithoutUndoingExplicitCorrection() {
        let raw = "Buy two, no wait, three apples, but no pears."
        let result = Checker.final(raw, "Buy three apples and pears.", raw, nil)
        #expect(result.text == "Buy three apples, but no pears.")
    }
}
