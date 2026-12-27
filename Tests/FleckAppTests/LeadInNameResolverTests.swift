import Foundation
import Testing

@testable import FleckApp

private struct LeadInFixture: Decodable {
  struct Note: Decodable {
    let id: String
    let title: String
    let body: String
  }

  let notes: [Note]
  let cases: [[String?]]
}

private func leadInCandidate(_ title: String, _ context: String) -> DictationRoutingCandidate {
  .init(destination: .init(noteID: UUID(), title: title), semanticContext: context, contentRevision: 1)
}

@Test func leadInNameResolverMatchesThePythonReference() throws {
  let fixture = try JSONDecoder().decode(LeadInFixture.self, from: Data(leadInFixtureJSON.utf8))
  let notes = fixture.notes.map { LeadInNameResolver.Note(id: $0.id, title: $0.title, body: $0.body) }
  for row in fixture.cases {
    let text = try #require(row[0])
    let result = LeadInNameResolver.resolve(notes: notes, text: text)
    #expect(result.id == row[1], "\(text)")
    #expect(result.reason.rawValue == row[2], "\(text)")
  }
}

@Test func leadInNameResolverHandlesZeroAndOneNoteLibraries() {
  #expect(LeadInNameResolver.resolve(notes: [], text: "For Fleck, ship it").id == nil)
  let only = [LeadInNameResolver.Note(id: "fleck", title: "Fleck", body: "dictation capsule")]
  #expect(LeadInNameResolver.resolve(notes: only, text: "For Flek, the dictation capsule is stuck").id == "fleck")
  #expect(LeadInNameResolver.resolve(notes: only, text: "For Flek, buy oat milk").id == nil)
}

@Test func topicRouterFilesAMisheardLeadInNameOnlyAfterTheShippingRulesHold() async {
  let fleck = leadInCandidate("Fleck", "menu bar app bug list, dictation capsule release")
  let bike = leadInCandidate("Bike repair", "chain lube, brake pads, rear wheel truing")
  let inbox = leadInCandidate("Inbox", "")
  let text = "For Flek, the dictation capsule is stuck"
  let router = TopicAwareDictationRouter()
  let shipping = await router.analyze(transcript: text, candidates: [fleck, bike, inbox], inboxID: inbox.destination.noteID)
  #expect(shipping.abstention == .contested || shipping.abstention == .noEvidence, "\(shipping)")
  let routed = await router.route(transcript: text, candidates: [fleck, bike, inbox], inboxID: inbox.destination.noteID)
  #expect(routed == .resolved(fleck.destination.noteID))
  let explicitOnly = await TopicAwareDictationRouter(allowInferredFiling: false)
    .route(transcript: text, candidates: [fleck, bike, inbox], inboxID: inbox.destination.noteID)
  #expect(explicitOnly != .resolved(fleck.destination.noteID))
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterLeadInNamesKeepExistingHolds(policy: TopicSegmentationPolicy) async {
  let time = [
    leadInCandidate("Saturday Ceramics", "Glazing techniques and kiln temperatures"),
    leadInCandidate("Morning Journal", "Writing prompts and reading notes"),
    leadInCandidate("Garage Inventory", "Torque wrenches and socket sizes"),
  ]
  let place = [
    leadInCandidate("Garden", "water the tomatoes, mulch the beds"),
    leadInCandidate("Phone plan", "carrier contract, data limit"),
  ]
  let tie = [
    leadInCandidate("Greenhouse Vent Log", "Ventilation filter flooded."),
    leadInCandidate("Facilities Reports", "Ventilation filter flooded."),
  ]
  let router = TopicAwareDictationRouter(segmentation: policy)
  var held: [(String, [DictationRoutingCandidate])] = [
    ("For Saturday, check the glazing and kiln temperatures.", time),
    ("Um, for Saturday, check the glazing and kiln temperatures.", time),
    ("For the morning, do the writing prompts and reading notes.", time),
    ("For Garden and Garden orders, order bulbs.", [
      leadInCandidate("Garden", "water the tomatoes, mulch the beds"),
      leadInCandidate("Garden orders", "seed catalog order, bulbs delivery invoice"),
    ]),
    ("In the garden, the gnome went missing again", place),
    ("The ventilation filter flooded the greenhouse.", tie),
    ("For Garden, don't add this", place),
    ("For Garden, scratch that", place),
  ]
  for phrase in ["For Saturday", "On Saturday", "In the morning", "For the morning"] {
    held.append(("\(phrase), I need the spare key.", time))
  }
  for (text, candidates) in held {
    let decision = await router.route(transcript: text, candidates: candidates, inboxID: nil)
    if case .resolved = decision { Issue.record("Filed \(text): \(decision)") }
    if case .filing = decision { Issue.record("Filed \(text): \(decision)") }
  }
}

private let leadInFixtureJSON = #"""
{
 "notes": [
  {
   "id": "garden",
   "title": "Garden",
   "body": "water the tomatoes, mulch the beds"
  },
  {
   "id": "orders",
   "title": "Garden orders",
   "body": "seed catalog order, bulbs delivery invoice"
  },
  {
   "id": "fleck",
   "title": "Fleck",
   "body": "menu bar app bug list, dictation capsule release"
  },
  {
   "id": "stall",
   "title": "Market stall",
   "body": "table cloth, stall fee, honey jars pricing"
  },
  {
   "id": "bike",
   "title": "Bike repair",
   "body": "chain lube, brake pads, rear wheel truing"
  },
  {
   "id": "brulee",
   "title": "Crème brûlée",
   "body": "ramekins, vanilla pods, torch fuel"
  },
  {
   "id": "obrien",
   "title": "O’Brien project",
   "body": "fence quote, timber delivery"
  },
  {
   "id": "diary",
   "title": "日記",
   "body": "tea ceremony notes"
  },
  {
   "id": "journal",
   "title": "Журнал",
   "body": "train tickets and hostel booking"
  },
  {
   "id": "strasse",
   "title": "Straße works",
   "body": "paving permit, cobbles delivery"
  },
  {
   "id": "annee",
   "title": "Année ①",
   "body": "calendar review goals"
  }
 ],
 "cases": [
  [
   "For Fleck, I want to fix the dictation capsule",
   "fleck",
   "exact"
  ],
  [
   "for fleck we need to release the capsule",
   "fleck",
   "exact"
  ],
  [
   "For Flek, the dictation capsule is stuck",
   "fleck",
   "sound"
  ],
  [
   "For Marked stall, the stall fee is due",
   "stall",
   "sound"
  ],
  [
   "Under Bike repear, buy brake pads",
   "bike",
   "sound"
  ],
  [
   "For creme brulee, buy vanilla pods",
   "brulee",
   "exact"
  ],
  [
   "For O'Brien project, timber delivery",
   "obrien",
   "exact"
  ],
  [
   "For O’Brien project, timber delivery",
   "obrien",
   "exact"
  ],
  [
   "For strasse works, cobbles delivery",
   "strasse",
   "exact"
  ],
  [
   "For 日記, tea ceremony",
   "diary",
   "exact"
  ],
  [
   "for Журнал: train tickets",
   "journal",
   "exact"
  ],
  [
   "For Garden and Garden orders, order bulbs",
   null,
   "rival"
  ],
  [
   "For Garden orders, order bulbs",
   "orders",
   "exact"
  ],
  [
   "For Fleck or Bike repair, I need to think",
   null,
   "rival"
  ],
  [
   "For the stall, honey jars pricing needs work",
   null,
   "second note"
  ],
  [
   "In the garden, the gnome went missing again",
   null,
   "weak"
  ],
  [
   "In the garden, mulch the beds",
   "garden",
   "exact"
  ],
  [
   "On Fleck don't add this",
   null,
   "cancel"
  ],
  [
   "For Fleck, scratch that",
   null,
   "cancel"
  ],
  [
   "Put it in the inbox",
   null,
   "cancel"
  ],
  [
   "For Année ①, review the calendar goals",
   "annee",
   "exact"
  ],
  [
   "For Fleck, maybe Année ① too",
   null,
   "rival"
  ],
  [
   "Fleck release the dictation capsule",
   null,
   "weak"
  ],
  [
   "nothing to do with anything here",
   null,
   "none"
  ],
  [
   "For Fleck",
   "fleck",
   "exact"
  ],
  [
   "",
   null,
   "none"
  ],
  [
   "For Fleck I want to fix the dictation capsule",
   "fleck",
   "exact"
  ],
  [
   "Um, so for Fleck... the capsule release",
   "fleck",
   "exact"
  ],
  [
   "For Fleck, the capsule release",
   "fleck",
   "exact"
  ],
  [
   "For Fleck - and the capsule",
   "fleck",
   "exact"
  ],
  [
   "For Fleck we need the capsule",
   "fleck",
   "exact"
  ],
  [
   "For Fleck release notes are late",
   null,
   "name runs on"
  ],
  [
   "Please file it for Fleck, the capsule",
   null,
   "not opening"
  ],
  [
   "For Fleck, the capsule and the brake pads for the bike",
   null,
   "second note"
  ],
  [
   "For Fleck, brake pads for Bike repair",
   null,
   "two titles"
  ]
 ]
}
"""#

@Test func topicRouterStillFilesAFullTitleThatStartsWithATimeWord() async {
  let ceramics = leadInCandidate("Saturday Ceramics", "Glazing techniques and kiln temperatures")
  let garage = leadInCandidate("Garage Inventory", "Torque wrenches and socket sizes")
  let decision = await TopicAwareDictationRouter().route(
    transcript: "For Saturday Ceramics, check the glazing.", candidates: [ceramics, garage], inboxID: nil
  )
  #expect(decision == .resolved(ceramics.destination.noteID))
}

@Test func leadInNameResolverFilesAnOpeningCommandAsThePythonReferenceDoes() {
  let notes = [
    LeadInNameResolver.Note(id: "groceries", title: "Groceries", body: "oat milk eggs coffee beans weekly shop"),
    LeadInNameResolver.Note(id: "bike", title: "Bike repair", body: "chain lube brake pads rear wheel truing"),
    LeadInNameResolver.Note(id: "garden", title: "Garden", body: "water the tomatoes mulch the beds"),
    LeadInNameResolver.Note(id: "orders", title: "Garden orders", body: "seed catalog order bulbs delivery invoice"),
    LeadInNameResolver.Note(id: "love", title: "With love", body: "wedding cards stamps"),
  ]
  let rows: [(String, String?, String)] = [
    ("Add this to Groceries, oat milk and eggs.", "groceries", "command"),
    ("Put that into the bike repair, the rear brake pads are worn.", "bike", "command"),
    ("Um, so, can you stick this one in Groceries: coffee beans.", "groceries", "command"),
    ("Just add this to Groceries, oat milk.", nil, "weak"),
    ("This is for Bike repair, the chain needs lube.", "bike", "exact"),
    ("This one’s for the Garden orders, the bulbs invoice.", "orders", "exact"),
    ("Note for my Groceries, eggs.", "groceries", "command"),
    ("Add this to Garden orders, seed catalog.", "orders", "command"),
    ("Add this to Grocery, oat milk.", nil, "weak"),
    ("Add this to Groceries, oat milk, and put that in Bike repair.", nil, "two commands"),
    ("Add this to Groceries, actually no, the garden.", nil, "revised"),
    ("Add this to Groceries, scratch that.", nil, "cancel"),
    ("Maybe add this to Groceries, oat milk.", nil, "hedged"),
    ("Oat milk, add this to Groceries.", nil, "weak"),
    ("Save these to Garden, mulch the beds.", "garden", "command"),
    ("File it under bike repair. The wheel needs truing.", "bike", "command"),
    ("Add this to Groceries, eggs belong in the garden.", nil, "weak"),
    ("Chuck that on Groceries - and the eggs, rather than the coffee.", nil, "not opening"),
    ("Put this in with the Groceries, oat milk and eggs.", nil, "not opening"),
    ("Um, stick that in with my Bike repair: chain lube and brake pads.", nil, "not opening"),
    ("Add these in with Garden orders. The bulbs invoice.", nil, "not opening"),
    ("Put this in With love, the wedding cards need stamps.", "love", "command"),
    ("Let’s add this to Groceries, oat milk.", "groceries", "command"),
    ("🎉 add this to Groceries, oat milk and eggs.", "groceries", "command"),
  ]
  for (text, id, reason) in rows {
    let result = LeadInNameResolver.resolve(notes: notes, text: text)
    #expect(result.id == id, "\(text)")
    #expect(result.reason.rawValue == reason, "\(text)")
  }
}
