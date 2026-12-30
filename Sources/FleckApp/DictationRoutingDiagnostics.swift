import Foundation
import os

enum DictationRoutingDiagnostics {
  private static let logger = Logger(subsystem: FleckPerformanceSignposts.subsystem, category: "dictation-routing")

  static func summary(
    decision: DictationRoutingDecision?,
    candidates: Int,
    hasInbox: Bool,
    elapsed: Duration,
    failure: Error?
  ) -> String {
    let outcome: String
    switch decision {
    case .resolved: outcome = "resolved"
    case .filing(let plan): outcome = "filing outputs=\(plan.outputs.count)"
    case .inbox: outcome = "inbox"
    case .ambiguous(let choices): outcome = "ambiguous choices=\(choices.count)"
    case nil: outcome = "failed"
    }
    let reason: String
    switch failure {
    case nil: reason = "-"
    case is DictationDeadlineExceeded: reason = "deadline-expired"
    case is CancellationError: reason = "cancelled"
    case let error?: reason = String(describing: type(of: error))
    }
    let ms = Int(elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    return "routing outcome=\(outcome) reason=\(reason) candidates=\(candidates) inbox=\(hasInbox) elapsed_ms=\(ms)"
  }

  static func log(
    decision: DictationRoutingDecision?,
    candidates: Int,
    hasInbox: Bool,
    elapsed: Duration,
    failure: Error?
  ) {
    let line = summary(
      decision: decision, candidates: candidates, hasInbox: hasInbox, elapsed: elapsed, failure: failure
    )
    logger.notice("\(line, privacy: .public)")
  }
}
