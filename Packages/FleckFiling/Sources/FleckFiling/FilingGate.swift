/// The lead-in resolver's answer for one capture.
public struct LeadInOutcome: Sendable {
    /// The note the resolver named, even if the host then declined to file there.
    public let namedNoteID: String?
    /// The resolver's reason code, spelled as in the reference ("none", "weak", "two titles", ...).
    public let reason: String
    /// Only read when `reason` is "weak": a title scored at or above the sound-alike threshold.
    public let competingNames: Bool

    public init(namedNoteID: String?, reason: String, competingNames: Bool) {
        self.namedNoteID = namedNoteID
        self.reason = reason
        self.competingNames = competingNames
    }
}

/// pipeline-v1's rule for when the section scorer may run, after the shipping rules held a capture.
public enum FilingGate {
    /// - Parameters:
    ///   - abstention: the shipping rules' reason for holding.
    ///   - eligible: a contested or no-evidence hold with no spoken intent.
    public static func scorerMayRun(abstention: String?, eligible: Bool, leadIn: LeadInOutcome) -> Bool {
        guard abstention == "contested" || abstention == "noEvidence",
              eligible, leadIn.namedNoteID == nil else { return false }
        return leadIn.reason == "none" || leadIn.reason == "weak" && !leadIn.competingNames
    }
}
