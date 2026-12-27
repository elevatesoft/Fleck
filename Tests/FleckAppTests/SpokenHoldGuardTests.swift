import Foundation
import Testing

@testable import FleckApp

@Test(arguments: [
  "Forget that, I do not need a note for this",
  "Cancel that, I will not record it here",
  "Library books and car insurance. The bird book is due back Wednesday. Forget that, I do not need a note for this.",
  "Running log, van, jobs. The grey van is due for rear brake pads. Cancel that, I will not record it here.",
  "For Fleck, fix the capsule. Never mind.",
  "Buy compost and canes, scratch that.",
  "Don't save this.",
  "Actually, cancel this note.",
])
func spokenHoldCatchesACancelledCapture(_ text: String) {
  #expect(SpokenHoldGuards.cancelsCapture(text))
}

@Test(arguments: [
  "Cancel the dentist appointment",
  "For Fleck, cancel the old release plan",
  "The gym membership renews Friday, cancel it.",
  "The subscription renews Friday. Cancel that.",
  "Remind Sam not to forget that.",
  "Forget it, I will never understand the tax form, so call Priya.",
  "Don't save that password in the browser.",
  "I don't need a note for this meeting, just the agenda.",
  "Don't file it yet, the invoice is wrong.",
  "Delete that recording from the shared drive.",
  "I won't record it here until the landlord replies.",
  "Never mind the weather, the fence still needs painting.",
  "She told me to scratch that itch cream off the list.",
  "For Fleck, the button should read: never mind.",
  "Email Zoom support: please delete this recording.",
])
func spokenHoldLeavesOrdinaryCancelling(_ text: String) {
  #expect(!SpokenHoldGuards.cancelsCapture(text))
}

@Test func spokenHoldKeepsACancelledCaptureFromEveryStage() async {
  let fleck = UUID(), inbox = UUID()
  let candidates = [
    DictationRoutingCandidate(destination: .init(noteID: fleck, title: "Fleck"), semanticContext: "capsule release"),
    DictationRoutingCandidate(destination: .init(noteID: inbox, title: "Inbox"), semanticContext: ""),
  ]
  let router = TopicAwareDictationRouter(adjudicator: nil)
  let filed = await router.route(
    transcript: "For Fleck, fix the capsule.", candidates: candidates, inboxID: inbox
  )
  #expect(filed != .inbox)
  #expect(await router.route(
    transcript: "For Fleck, fix the capsule. Never mind.", candidates: candidates, inboxID: inbox
  ) == .inbox)
}
