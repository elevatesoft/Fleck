import Foundation
import Testing
@testable import FleckFiling

@Suite struct GateTests {
    func leadIn(_ reason: String, named: String? = nil, competing: Bool = false) -> LeadInOutcome {
        LeadInOutcome(namedNoteID: named, reason: reason, competingNames: competing)
    }

    @Test func runsOnlyWhenNoNoteWasNamed() {
        #expect(FilingGate.scorerMayRun(abstention: "contested", eligible: true, leadIn: leadIn("none")))
        #expect(FilingGate.scorerMayRun(abstention: "noEvidence", eligible: true, leadIn: leadIn("weak")))
        #expect(!FilingGate.scorerMayRun(abstention: "contested", eligible: true, leadIn: leadIn("weak", competing: true)))
        #expect(!FilingGate.scorerMayRun(abstention: "contested", eligible: false, leadIn: leadIn("none")))
        #expect(!FilingGate.scorerMayRun(abstention: "host", eligible: true, leadIn: leadIn("none")))
        #expect(!FilingGate.scorerMayRun(abstention: "contested", eligible: true, leadIn: leadIn("exact", named: "a")))
    }

    @Test(arguments: ["cancel", "revised", "hedged", "two commands", "two titles", "rival", "sibling", "second note",
                      "not opening", "name runs on", "trailing", "place", "unsupported", "open", "something new"])
    func everyOtherReasonHolds(_ reason: String) {
        #expect(!FilingGate.scorerMayRun(abstention: "contested", eligible: true, leadIn: leadIn(reason)))
    }

    @Test func missingModelsAnswerAtOnce() async {
        let engine = FilingEngine(directory: URL(fileURLWithPath: "/nonexistent"))
        #expect(engine.state == .missing(["e5.mlmodelc", "ce.mlmodelc", "vocab.txt"]))
        #expect(await engine.decide("buy two hinges by thursday") == .hold(.unavailable, lead: nil))
        engine.index([])
        #expect(engine.state != .ready)
    }
}
