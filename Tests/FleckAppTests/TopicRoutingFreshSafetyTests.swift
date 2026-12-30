import FleckCore
import Foundation
import Testing

@testable import FleckApp

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded], [false, true])
func topicRouterUnderstandsSpokenFilingFramesWithoutRequiringAnActionAfterTheTitle(
  policy: TopicSegmentationPolicy, infer: Bool
) async {
  let journal = safetyNote("Travel Journal", "Reserve overnight train tickets")
  let garden = safetyNote("Gardening", "Marigolds need more sun")
  let router = TopicAwareDictationRouter(segmentation: policy, allowInferredFiling: infer)
  let payload = "marigolds need more sun"
  let verbs = ["file", "put", "add", "save", "send", "log", "note", "append", "move"]
  let pronouns = ["", "this ", "that ", "it "]
  let roles = ["", " note", " list", " page"]
  let separators = [" ", " that ", " saying ", ", ", " — ", ": ", " - "]
  var samples = [
    "For Travel Journal, " + payload,
    "In the Travel Journal, " + payload,
    "For Travel Journal saying " + payload,
    "Travel Journal note: " + payload,
    "Travel Journal page: " + payload,
    "Please add to the Travel Journal " + payload,
    "Add to Travel Journal",
    "File that in the Travel Journal note",
    "For the travel journal note, " + payload,
    "Save this in Travel Journal review the platform at 5:45.",
    "File this in Travel Journal: buy tickets and a note for Sam",
    "File this in Travel Journal note for the next trip",
    "Travel Journal note: reserve a window or aisle seat",
    "For Travel Journal, order coffee and oranges",
    payload + ", put that in Travel Journal",
    payload + ", add to Travel Journal",
    payload + " put that in the Travel Journal note",
    payload + " — file it under Travel Journal",
    "Replace yellow bulbs please add to the Travel Journal note",
    "Replace yellow bulbs, please add to the Travel Journal list",
    "Review the plan at 6:20, put that in Travel Journal",
    "Print tomorrow's itinerary, put that in Travel Journal",
  ]
  for (i, verb) in verbs.enumerated() {
    for (j, location) in ["in", "into", "to", "under", "for"].enumerated() {
      let pronoun = pronouns[(i + j) % pronouns.count]
      let title = i.isMultiple(of: 2) ? "the Travel Journal" : "Travel Journal"
      let role = roles[(i + 2 * j) % roles.count]
      let separator = separators[(i + j) % separators.count]
      samples.append("\(verb) \(pronoun)\(location) \(title)\(role)\(separator)\(payload)")
    }
  }
  for text in samples {
    let result = await router.analyze(transcript: text, candidates: [garden, journal], inboxID: nil)
    #expect(result.decision == .resolved(journal.destination.noteID), "\(text): \(result.decision)")
    #expect(result.modelCalls == 0)
  }
  let compound = safetyNote("Travel Journal and Maps", "Routes and itineraries")
  let exact = await router.analyze(
    transcript: "File this in Travel Journal and Maps", candidates: [journal, compound], inboxID: nil
  )
  #expect(exact.decision == .resolved(compound.destination.noteID))
  let left = "Save this under the Travel Journal page — " + payload
  let right = "  also reserve overnight train tickets, put that in Gardening"
  let mixed = await router.analyze(transcript: left + right, candidates: [garden, journal], inboxID: nil)
  if case .filing(let plan) = mixed.decision {
    #expect(plan.outputs.map(\.destinationID) == [journal.destination.noteID, garden.destination.noteID])
    #expect(plan.outputs.map(\.text) == [left, right])
    #expect(mixed.acceptedCuts.map(\.utf8Offset) == [left.utf8.count])
  } else {
    Issue.record("Expected two independent spoken directives: \(mixed.decision)")
  }
  let held = await TopicAwareDictationRouter(segmentation: policy, allowMultiNoteFiling: false, allowInferredFiling: infer)
    .analyze(transcript: left + right, candidates: [garden, journal], inboxID: nil)
  #expect(held.decision == .inbox)
  #expect(held.acceptedCuts.isEmpty)
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded], [false, true])
func topicRouterDoesNotGuessTheScopeOfASpokenDirective(policy: TopicSegmentationPolicy, infer: Bool) async {
  let journal = safetyNote("Travel Journal", "Reserve overnight train tickets")
  let garden = safetyNote("Gardening", "Marigolds need more sun")
  let router = TopicAwareDictationRouter(segmentation: policy, allowInferredFiling: infer)
  for text in [
    "For Travel Journey, marigolds need more sun",
    "In Travel, marigolds need more sun",
    "Travel note: marigolds need more sun",
    "Save under Travel Journals marigolds need more sun",
    "Save for Travel Journal pageX",
    "Put this in Travel Journal Drafts: marigolds need more sun",
    "Put this in Travel Journal Drafts, marigolds need more sun",
    "File it in Travel Journal Drafts — marigolds need more sun",
    "He told me to file this in Travel Journal: marigolds need more sun",
    "She said, put that in Travel Journal",
    "He goes, put that in Travel Journal",
    "I watch them put that in Travel Journal",
    "Her advice was, put that in Travel Journal",
    "Remind me to put that in Travel Journal",
    "“File this in Travel Journal: marigolds need more sun”",
    "For Travel Journal and Gardening, marigolds need more sun",
    "Put this in Travel Journal or Gardening marigolds need more sun",
    "Put this in Travel Journal or Missing Title",
    "Put this in Travel Journal, buy tickets and reserve seats",
    "File this in Travel Journal: leave a note for Sam and pack tickets",
    "Remind me to please put that in Travel Journal",
    "Sam: please add to Travel Journal",
    "He's like put that in Travel Journal",
    "'Print the itinerary', put that in Travel Journal",
    "Put this in Travel Journal, or Missing Title",
    "Put this in Travel Journal — and Missing Title",
    "Travel Journal note: or Missing Title",
    "For Travel Journal, or Missing Title",
    "For Travel Journal saying or Missing Title",
    "Save this under the Travel Journal page saying or Missing Title",
    "File this in Travel Journal: buy tickets and note for Missing Title",
    "File this in Travel Journal: buy tickets or note under Missing Title",
    "File this in Travel Journal: buy tickets then note in Missing Title",
    "File this in Travel Journal: buy tickets and please note for Missing Title",
    "File this in Travel Journal, note for Missing Title",
    "File this in Travel Journal: add to Gardening",
    "File this in Travel Journal no I mean Gardening unknown ferry code",
    "File this in Travel Journal.",
    "Add to Travel Journal++: marigolds need more sun",
    "Marigolds need more sun, put that in Travel Journal.",
    "Marigolds need more sun, put that in Travel",
    "Gardening note: review the draft, put that in Travel Journal",
  ] {
    let result = await router.analyze(transcript: text, candidates: [garden, journal], inboxID: nil)
    #expect(result.decision == .inbox, "\(text): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
    #expect(result.modelCalls == 0)
  }
  for title in ["travel  journal", "Travel Journal Note", "Travel Journal Plans"] {
    let rival = safetyNote(title, "New note")
    let result = await router.analyze(
      transcript: "File it in \(title) marigolds need more sun", candidates: [rival, journal, garden], inboxID: nil
    )
    #expect(result.decision == .inbox, "\(title): \(result.decision)")
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded], [false, true])
func topicRouterRequiresSupportBeyondTheNamedThought(policy: TopicSegmentationPolicy, infer: Bool) async {
  let stage = safetyNote(
    "Stage Crew",
    "Adjust the brass lighting rig and reserve the rehearsal room. Check the spotlights and replace broken cables."
  )
  let garden = safetyNote("Garden Plot", "Plant the basil seedlings and water the tomato vines.")
  let candidates = [stage, garden]
  let router = TopicAwareDictationRouter(segmentation: policy, allowInferredFiling: infer)
  for text in [
    "File this in Stage Crew\nPlant the basil seedlings and water the tomato vines",
    "File this in Stage Crew also plant the basil seedlings and water the tomato vines",
  ] {
    let result = await router.analyze(transcript: text, candidates: candidates, inboxID: nil)
    #expect(result.decision == .inbox, "\(text): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
    #expect(result.modelCalls == 0)
  }
  for body in [
    "check brass brackets buy oat milk",
    "check brass brackets, wash the dishes",
    "check brass brackets — book an optician appointment",
    "check brass brackets then mail the lease",
    "check brass brackets and water the tomato vines",
    "paint new scenery and sell the brass lighting rig",
    "paint new scenery. Buy the brass lighting rig.",
    "paint new scenery because the cast is late and buy milk",
    "order clay buy milk", "order clay wash dishes", "order glaze rent",
    "the red lanterns refill my prescription",
    "marigolds need more sun fold laundry",
    "adjust the brass lighting rig also plant the basil seedlings and water the tomato vines",
    "adjust the brass lighting rig. Plant the basil seedlings and water the tomato vines",
  ] {
    for text in ["File this in Stage Crew: " + body, body + ", put that in the Stage Crew note"] {
      let result = await router.analyze(transcript: text, candidates: candidates, inboxID: nil)
      #expect(result.decision == .inbox, "\(text): \(result.decision)")
      #expect(result.acceptedCuts.isEmpty)
      #expect(result.modelCalls == 0)
    }
  }
  for body in [
    "paint new scenery",
    "paint new scenery because the cast is late",
    "paint new scenery which the renter damaged",
    "paint new scenery and adjust the brass lighting rig",
  ] {
    for text in ["Save this under Stage Crew: " + body, body + ", put that in Stage Crew"] {
      let result = await router.analyze(transcript: text, candidates: candidates, inboxID: nil)
      #expect(result.decision == .resolved(stage.destination.noteID), "\(text): \(result.decision)")
      #expect(result.modelCalls == 0)
    }
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded], [false, true])
func topicRouterMatchesTheEntireSymbolicTitleBeforeTheDelimiter(
  policy: TopicSegmentationPolicy, infer: Bool
) async {
  let router = TopicAwareDictationRouter(segmentation: policy, allowInferredFiling: infer)
  let plain = safetyNote("C", "Review the draft")
  let symbols = ["C++", "C#", "C.", "C.NET", ".NET", "#C"].map { safetyNote($0, "Other content") }
  for note in [plain] + symbols {
    let transcript = "File this in \(note.destination.title): review the draft"
    let result = await router.analyze(transcript: transcript, candidates: [plain] + symbols, inboxID: nil)
    #expect(result.decision == .resolved(note.destination.noteID), "\(transcript): \(result.decision)")
    if note != plain {
      let missing = await router.analyze(transcript: transcript, candidates: [plain], inboxID: nil)
      #expect(missing.decision == .inbox, "\(transcript): \(missing.decision)")
      #expect(missing.acceptedCuts.isEmpty)
    }
  }
  for note in [plain] + symbols {
    let text = "File this in \(note.destination.title)"
    let result = await router.analyze(transcript: text, candidates: [plain] + symbols, inboxID: nil)
    #expect(result.decision == .resolved(note.destination.noteID), "\(text): \(result.decision)")
  }
  for text in [
    "File this in C++", "File this in C#", "File this in C.", "File this in C!", "File this in C?",
    "File this in C:", "File this in C# review the draft", "File this in C...: review the draft",
  ] {
    let result = await router.analyze(transcript: text, candidates: [plain], inboxID: nil)
    #expect(result.decision == .inbox)
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded], [false, true])
func topicRouterNeverStripsADestinationAsASwitchMarker(policy: TopicSegmentationPolicy, allowSplit: Bool) async {
  let moving = safetyNote("Moving On", "Sort donations and coordinate storage")
  let concert = safetyNote("Winter Concert", "Reserve soprano rehearsal room")
  let router = TopicAwareDictationRouter(segmentation: policy, allowMultiNoteFiling: allowSplit)
  for transcript in [
    "Moving On: reserve soprano rehearsal room",
    "moving on reserve soprano rehearsal room",
    "And moving on: reserve soprano rehearsal room",
  ] {
    let result = await router.analyze(transcript: transcript, candidates: [moving, concert], inboxID: nil)
    #expect(result.decision == .inbox, "\(transcript): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
    #expect(result.modelCalls == 0)
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded], [false, true])
func topicRouterCannotSubstituteAnObjectInsideAnOtherwiseMatchedAction(
  policy: TopicSegmentationPolicy, allowSplit: Bool
) async {
  let concert = safetyNote("Winter Concert", "Reserve soprano rehearsal room")
  let second = " also reserve soprano rehearsal room"
  for (verb, tail) in [
    ("buy", "next week"), ("buy", "at the corner store"), ("buy red", "in bulk"),
    ("fetch", "near the gallery"), ("fetch red", "near the gallery"),
  ] {
    let prefix = "Mix cobalt glaze and "
    let supported = prefix + "\(verb) clay \(tail)"
    let unsupported = "\(verb) milk \(tail)"
    let studio = safetyNote("Studio", supported)
    let candidates = [studio, concert]
    let router = TopicAwareDictationRouter(segmentation: policy, allowMultiNoteFiling: allowSplit)
    for transcript in [unsupported, "I need to " + unsupported, prefix + unsupported, prefix + unsupported + second] {
      let result = await router.analyze(transcript: transcript, candidates: candidates, inboxID: nil)
      #expect(result.decision == .inbox, "\(transcript): \(result.decision)")
      #expect(result.acceptedCuts.isEmpty)
      #expect(result.modelCalls == 0)
    }
    let single = await router.route(transcript: supported, candidates: candidates, inboxID: nil)
    #expect(single == .resolved(studio.destination.noteID))
    if verb == "fetch red" {
      for lead in ["", "I need to "] {
        let result = await router.route(
          transcript: lead + "\(verb) clay \(tail)", candidates: candidates, inboxID: nil
        )
        #expect(result == .resolved(studio.destination.noteID))
      }
    }
    let mixed = await router.analyze(transcript: supported + second, candidates: candidates, inboxID: nil)
    if allowSplit {
      guard case .filing(let plan) = mixed.decision else {
        Issue.record("Expected supported split: \(supported + second)")
        continue
      }
      #expect(plan.isValid(against: candidates))
      #expect(plan.outputs.map(\.destinationID) == [studio.destination.noteID, concert.destination.noteID])
      #expect(plan.outputs.map(\.text) == [supported, second])
      #expect(mixed.acceptedCuts.map(\.utf8Offset) == [supported.utf8.count])
    } else {
      #expect(mixed.decision == .inbox)
      #expect(mixed.acceptedCuts.isEmpty)
    }
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded], [false, true])
func topicRouterRequiresTheActionObjectNotJustItsVerbAndDate(
  policy: TopicSegmentationPolicy, allowSplit: Bool
) async {
  let studio = safetyNote("Studio", "Mix cobalt glaze and buy clay tomorrow")
  let concert = safetyNote("Winter Concert", "Reserve soprano rehearsal room")
  let candidates = [studio, concert]
  let router = TopicAwareDictationRouter(segmentation: policy, allowMultiNoteFiling: allowSplit)
  let first = "Mix cobalt glaze and buy clay tomorrow"
  let second = " also reserve soprano rehearsal room"
  for transcript in [
    "Mix cobalt glaze and buy milk tomorrow",
    "Mix cobalt glaze and buy milk tomorrow" + second,
    "Buy milk tomorrow",
  ] {
    let result = await router.analyze(transcript: transcript, candidates: candidates, inboxID: nil)
    #expect(result.decision == .inbox, "\(transcript): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
    #expect(result.modelCalls == 0)
  }
  let single = await router.route(transcript: first, candidates: candidates, inboxID: nil)
  #expect(single == .resolved(studio.destination.noteID))
  let mixed = await router.analyze(transcript: first + second, candidates: candidates, inboxID: nil)
  if allowSplit {
    guard case .filing(let plan) = mixed.decision else {
      Issue.record("Expected a supported clay and concert plan")
      return
    }
    #expect(plan.isValid(against: candidates))
    #expect(plan.outputs.map(\.destinationID) == [studio.destination.noteID, concert.destination.noteID])
    #expect(plan.outputs.map(\.text) == [first, second])
    #expect(mixed.acceptedCuts.map(\.utf8Offset) == [first.utf8.count])
  } else {
    #expect(mixed.decision == .inbox)
    #expect(mixed.acceptedCuts.isEmpty)
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterDoesNotLetOneSupportedClausePayForAnother(policy: TopicSegmentationPolicy) async {
  let studio = safetyNote("Ceramics Studio", "Mix cobalt glaze and fire porcelain bowls in the kiln before class")
  let concert = safetyNote("Winter Concert", "Reserve soprano rehearsal room and print harmony scores")
  let candidates = [studio, concert]
  let router = TopicAwareDictationRouter(segmentation: policy)
  let known = "Mix cobalt glaze and fire porcelain bowls"
  for transcript in [
    known + " buy a new mattress",
    known + " and buy milk",
    known + " and eggs",
    known + " and 鱼市",
    known + " rent",
    known + " dentist tomorrow",
    "Buy a new mattress " + known,
    "Dentist and " + known,
    "Fire insurance and reserve the soprano rehearsal room",
    known + " schedule the tax appointment before class",
    known + ". Buy it at the pharmacy.",
    known + ". They need milk.",
    known + ". Buy groceries for that.",
    known + ". That reminds me I need to call the optician.",
    known + ". Buy kiln insurance.",
    "Mix cobalt glaze also buy milk",
    "File this in Winter Concert no I mean Ceramics Studio " + known + " buy a new mattress",
    "File this in Winter Concert no I mean Ceramics Studio " + known + " and buy milk",
    known + ". I meant Winter Concert reserve the soprano rehearsal room.",
    String(repeating: known + ". ", count: 24) + "Buy milk.",
  ] {
    let result = await router.analyze(transcript: transcript, candidates: candidates, inboxID: nil)
    #expect(result.decision == .inbox, "\(transcript): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
    #expect(result.modelCalls == 0)
    guard case .ambiguous = await router.route(transcript: transcript, candidates: candidates, inboxID: nil) else {
      Issue.record("Expected an intact Choose Note fallback: \(transcript)")
      continue
    }
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterRespectsANamedDirectiveButNotAnUnverifiedExtraPayload(policy: TopicSegmentationPolicy) async {
  let studio = safetyNote("Ceramics Studio", "Mix cobalt glaze and fire porcelain bowls")
  let concert = safetyNote("Winter Concert", "Reserve soprano rehearsal room")
  let candidates = [studio, concert]
  let router = TopicAwareDictationRouter(segmentation: policy)
  let directive = "File this in Ceramics Studio: "
  let single = await router.route(transcript: directive + "order blue clay.", candidates: candidates, inboxID: nil)
  #expect(single == .resolved(studio.destination.noteID))
  for suffix in [
    "order clay and eggs", "reserve soprano rehearsal room", "buy new apples for the autumn bake sale",
  ] {
    let result = await router.analyze(transcript: directive + suffix, candidates: candidates, inboxID: nil)
    #expect(result.decision == .resolved(studio.destination.noteID), "\(suffix): \(result.decision)")
  }
  for suffix in ["order clay buy milk", "order clay wash dishes", "order glaze rent"] {
    let result = await router.analyze(transcript: directive + suffix, candidates: candidates, inboxID: nil)
    #expect(result.decision == .inbox, "\(suffix): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
  }
  for prefix in [
    "File this in Ceramix Studio: ", "File this in Ceramics: ", "File this in Ceramics Studio Drafts: ",
    "File this in Ceramics Studio Review: ", "File this in Ceramics Studio: file this in Winter Concert: ",
    "He said file this in Ceramics Studio: ", "“File this in Ceramics Studio: ",
    "File this in Ceramics Studio: mix cobalt glaze also buy milk separately ",
  ] {
    let result = await router.analyze(
      transcript: prefix + "reserve soprano rehearsal room", candidates: candidates, inboxID: nil
    )
    #expect(result.decision == .inbox, "\(prefix): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
  }
  let duplicate = safetyNote("ceramics  studio", "Another note")
  let ambiguous = await router.analyze(
    transcript: directive + "reserve soprano rehearsal room", candidates: candidates + [duplicate], inboxID: nil
  )
  #expect(ambiguous.decision == .inbox)
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterRequiresASpecificHeadInEveryInferredClause(policy: TopicSegmentationPolicy) async {
  let studio = safetyNote("Studio", "Mix cobalt glaze and buy red clay next week near the gallery")
  let pots = safetyNote("Pottery", "Make clay plates")
  for (text, candidates) in [
    ("buy red next week", [studio]),
    ("buy next week", [studio]),
    ("buy red near the gallery", [studio]),
    ("buy red clay next week", [studio, pots]),
    ("buy navy blue clay", [safetyNote("Studio", "Buy navy blue clay"), pots]),
    ("buy navy blue", [safetyNote("Studio", "Buy navy blue clay")]),
    ("buy orange near the gallery", [safetyNote("Studio", "Buy orange clay near the gallery")]),
    ("Mix cobalt glaze and buy red clay near the gallery", [studio, pots]),
    ("Mix cobalt glaze. Because the budget slipped.", [studio]),
    ("Mix cobalt glaze. Because the rehearsal room closed.", [
      studio, safetyNote("Concert", "The rehearsal room closed"),
    ]),
    ("Comprar leche en el supermercado", [safetyNote("Tienda", "Comprar leche en el supermercado")]),
    ("Ajouter le lait et les poires au panier", [safetyNote("Marche", "Ajouter le lait et les poires au panier")]),
    ("Mix cobalt glaze y comprar leche en la tienda", [
      safetyNote("Studio", "Mix cobalt glaze y comprar leche en la tienda"),
    ]),
    ("Mix cobalt glaze and fire porcelain bowls and comprar leche fresca", [
      safetyNote("Studio", "Mix cobalt glaze and fire porcelain bowls and comprar leche fresca"),
    ]),
  ] {
    let result = await TopicAwareDictationRouter(segmentation: policy).analyze(
      transcript: text, candidates: candidates, inboxID: nil
    )
    #expect(result.decision == .inbox, "\(text): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterCanKeepOnlyExplicitUserInstructions(policy: TopicSegmentationPolicy) async {
  let studio = safetyNote("Ceramics Studio", "Mix cobalt glaze and fire porcelain bowls")
  let concert = safetyNote("Winter Concert", "Reserve soprano rehearsal room")
  let candidates = [studio, concert]
  let router = TopicAwareDictationRouter(segmentation: policy, allowInferredFiling: false)
  let explicit = "File this in Ceramics Studio: reserve soprano rehearsal room"
  #expect(await router.route(transcript: explicit, candidates: candidates, inboxID: nil)
    == .resolved(studio.destination.noteID))
  for text in ["Mix cobalt glaze and fire porcelain bowls", explicit + " also reserve soprano rehearsal room"] {
    let result = await router.analyze(transcript: text, candidates: candidates, inboxID: nil)
    #expect(result.decision == .inbox)
    #expect(result.acceptedCuts.isEmpty)
    #expect(!result.suggestedChoices.isEmpty)
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterCanHoldAllSplitsWithoutAllowingAWholeNoteGuess(policy: TopicSegmentationPolicy) async {
  let studio = safetyNote("Ceramics Studio", "Mix cobalt glaze and fire porcelain bowls")
  let concert = safetyNote("Winter Concert", "Reserve soprano rehearsal room")
  let candidates = [studio, concert]
  let router = TopicAwareDictationRouter(segmentation: policy, allowMultiNoteFiling: false)
  let first = "Mix cobalt glaze and fire porcelain bowls"
  let single = await router.route(transcript: first, candidates: candidates, inboxID: nil)
  #expect(single == .resolved(studio.destination.noteID))
  for separator in [". ", " also ", " "] {
    let result = await router.analyze(
      transcript: first + separator + "reserve the soprano rehearsal room", candidates: candidates, inboxID: nil
    )
    #expect(result.decision == .inbox)
    #expect(result.acceptedCuts.isEmpty)
    #expect(Set(result.suggestedChoices.map(\.destination.noteID)) == Set(candidates.map(\.destination.noteID)))
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterHoldsAnAmbiguousOrUnverifiedInteriorClause(policy: TopicSegmentationPolicy) async {
  let studio = safetyNote("Ceramics Studio", "Mix cobalt glaze and fire porcelain bowls")
  let concert = safetyNote("Winter Concert", "Reserve soprano rehearsal room and print harmony scores")
  let chorus = safetyNote("Spring Chorus", "Organize rehearsal room and distribute sheet music")
  let candidates = [studio, concert, chorus]
  let router = TopicAwareDictationRouter(segmentation: policy)
  for text in [
    "Mix cobalt glaze reserve rehearsal room",
    "Mix cobalt glaze also reserve rehearsal room",
    "Mix cobalt glaze also renew the passport separately print harmony scores",
    "Mix cobalt glaze for the soprano rehearsal room",
  ] {
    let result = await router.analyze(transcript: text, candidates: candidates, inboxID: nil)
    #expect(result.decision == .inbox, "\(text): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
    #expect(!result.suggestedChoices.isEmpty)
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterVerifiesIndependentClausesWithExactRightOwnedSeparators(policy: TopicSegmentationPolicy) async {
  let studio = safetyNote("Ceramics Studio", "Mix cobalt glaze and fire porcelain bowls in the kiln before class")
  let concert = safetyNote("Winter Concert", "Reserve soprano rehearsal room and print harmony scores")
  let router = TopicAwareDictationRouter(segmentation: policy)
  for (end, separator) in [(".", "\r\n\t "), ("", "  also "), ("", "\u{a0}and then "), ("", " "), ("", " and ")] {
    let left = "🫖 Mix cobalt glaze and fire porcelain bowls" + end
    let right = separator + "reserve the soprano rehearsal room and print harmony scores"
    let cut = DictationFilingPlan.Boundary(utf16Offset: left.utf16.count, utf8Offset: left.utf8.count)
    for candidates in [[studio, concert], [concert, studio]] {
      let result = await router.analyze(transcript: left + right, candidates: candidates, inboxID: nil)
      guard case .filing(let plan) = result.decision else {
        Issue.record("Expected an independently evidenced plan: \(left + right), got \(result)")
        continue
      }
      #expect(result.predictedBoundaries == [cut])
      #expect(result.acceptedCuts == [cut])
      #expect(plan.outputs.map(\.destinationID) == [studio.destination.noteID, concert.destination.noteID])
      #expect(plan.outputs.map { Array($0.text.utf8) } == [Array(left.utf8), Array(right.utf8)])
      #expect(plan.isValid(against: candidates))
      #expect(result.modelCalls == 0)
    }
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterDoesNotFileATemporalTitleFragment(policy: TopicSegmentationPolicy) async {
  let ceramics = safetyNote("Saturday Ceramics", "Glazing techniques and kiln temperatures")
  let journal = safetyNote("Morning Journal", "Writing prompts and reading notes")
  let garage = safetyNote("Garage Inventory", "Torque wrenches and socket sizes")
  let candidates = [ceramics, journal, garage]
  let router = TopicAwareDictationRouter(segmentation: policy)
  for (time, note) in [("Saturday", ceramics), ("the morning", journal)] {
    let incidental = await router.analyze(
      transcript: "For \(time), I need the spare key.", candidates: candidates, inboxID: nil
    )
    #expect(incidental.decision == .inbox, "\(incidental)")
    #expect(incidental.modelCalls == 0)
    #expect(incidental.suggestedChoices.isEmpty)
    let deliberate = await router.analyze(
      transcript: "For \(note.destination.title), I need the spare key.", candidates: candidates, inboxID: nil
    )
    #expect(deliberate.decision == .resolved(note.destination.noteID))
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterDoesNotFileOnIncidentalTitleVocabularyWhenBodiesTie(
  policy: TopicSegmentationPolicy
) async throws {
  let greenhouse = safetyNote("Greenhouse Vent Log", "Ventilation filter flooded.")
  let facilities = safetyNote("Facilities Reports", "Ventilation filter flooded.")
  let candidates = [greenhouse, facilities]
  let index = CachedNoteRoutingIndex()
  let router = TopicAwareDictationRouter(evidence: CachedIndexTopicEvidence(index: index), segmentation: policy)
  let text = "The ventilation filter flooded the greenhouse."
  let ranked = await index.retrieve(transcript: text, candidates: candidates)
  try #require(ranked.count == 2)
  #expect(ranked[0].candidate == greenhouse, "\(safetyScoreTrace(ranked))")
  #expect(ranked.map(\.exactTermMatches) == [4, 3])
  #expect(ranked[0].score * 4 > ranked[1].score * 5)
  #expect(ranked[0].coverage?.hasUnsupportedContent == false)
  #expect(ranked[0].competingNoteEvidence == .init(exactTitleQualifier: true, exclusiveBodyTermCount: 0))
  let incidental = await router.analyze(transcript: text, candidates: candidates, inboxID: nil)
  #expect(incidental.decision == .inbox, "\(incidental); \(safetyScoreTrace(ranked))")
  #expect(incidental.modelCalls == 0)
  #expect(incidental.suggestedChoices.isEmpty)
  for text in ["For Greenhouse Vent Log, I need the filter.", "Check the filter in Greenhouse Vent Log."] {
    let deliberate = await router.analyze(transcript: text, candidates: candidates, inboxID: nil)
    #expect(deliberate.decision == .resolved(greenhouse.destination.noteID), "\(text): \(deliberate)")
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterFreshSafetyHoldsBodyOnlyNearMatchesButKeepsSpecificEvidence(
  policy: TopicSegmentationPolicy
) async throws {
  let hiring = safetyNote("Cedar Hiring", "Confirm interview schedule and employee onboarding, contractor eligibility")
  let admissions = safetyNote("Oak Admissions", "Review interview schedule and transcript validation, student orientation")
  let candidates = [hiring, admissions]
  let index = CachedNoteRoutingIndex()
  let router = TopicAwareDictationRouter(evidence: CachedIndexTopicEvidence(index: index), segmentation: policy)
  let vague = "Confirm the interview schedule."
  let ranked = await index.retrieve(transcript: vague, candidates: candidates)
  #expect(ranked.first?.competingNoteEvidence == .init(exactTitleQualifier: false, exclusiveBodyTermCount: 1))
  let vagueResult = await router.analyze(transcript: vague, candidates: candidates, inboxID: nil)
  #expect(vagueResult.decision == .inbox, "\(safetyScoreTrace(ranked))")
  let hasHiringSuggestion = vagueResult.suggestedChoices.contains { $0.destination == hiring.destination }
  #expect(hasHiringSuggestion)

  let sharedHead = await router.analyze(
    transcript: "Confirm the employee onboarding interview schedule.", candidates: candidates, inboxID: nil
  )
  #expect(sharedHead.decision == .inbox)
  #expect(sharedHead.acceptedCuts.isEmpty)
  for specific in ["Review the contractor eligibility.",
    "Confirm the interview schedule in Cedar Hiring."]
  {
    let result = await router.analyze(transcript: specific, candidates: candidates, inboxID: nil)
    #expect(safetyDestinations(result) == [hiring.destination.noteID])
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterFreshSafetyCannotCollapseTwoUnpunctuatedDestinationsIntoOne(
  policy: TopicSegmentationPolicy
) async throws {
  let garden = safetyNote("Garden Inventory", "Prune roses and replace the irrigation timer")
  let camera = safetyNote("Camera Maintenance", "Check lens sensor battery serial numbers and calibration")
  let candidates = [garden, camera]
  let first = "Garden Inventory prune roses irrigation timer"
  let second = "Camera Maintenance inspect lens sensor battery serial numbers and calibration"
  let index = CachedNoteRoutingIndex()
  let router = TopicAwareDictationRouter(evidence: CachedIndexTopicEvidence(index: index), segmentation: policy)
  let left = await index.retrieve(transcript: first, candidates: candidates)
  let right = await index.retrieve(transcript: second, candidates: candidates)
  #expect(left.first?.candidate.destination == garden.destination)
  #expect(right.first?.candidate.destination == camera.destination)
  for unpunctuated in [first + " " + second,
    "prune roses irrigation timer inspect lens sensor battery serial numbers and calibration"]
  {
    let combined = await index.retrieve(transcript: unpunctuated, candidates: candidates)
    #expect(combined.first?.hasUnrepresentedTopicSwitch == true)
    let result = await router.analyze(transcript: unpunctuated, candidates: candidates, inboxID: nil)
    #expect(result.decision == .inbox,
      "combined \(safetyScoreTrace(combined)); left \(safetyScoreTrace(left)); right \(safetyScoreTrace(right))")
    #expect(Set(result.suggestedChoices.map(\.destination.noteID)) == Set(candidates.map(\.destination.noteID)))
  }

  let punctuated = first + ". " + second + "."
  let split = await router.analyze(transcript: punctuated, candidates: candidates, inboxID: nil)
  guard case .filing(let plan) = split.decision else {
    Issue.record("A supported sentence split should file")
    return
  }
  #expect(plan.outputs.map(\.destinationID) == [garden.destination.noteID, camera.destination.noteID])
  #expect(plan.outputs.map(\.text).joined().utf8.elementsEqual(punctuated.utf8))
  #expect(plan.isValid(against: candidates))

  let marked = first + " also " + second
  let markedResult = await router.analyze(transcript: marked, candidates: candidates, inboxID: nil)
  guard case .filing(let markedPlan) = markedResult.decision else {
    Issue.record("Expected an independently anchored marker split")
    return
  }
  #expect(markedPlan.outputs.map(\.destinationID) == [garden.destination.noteID, camera.destination.noteID])
  #expect(markedPlan.outputs.map(\.text) == [first, " also " + second])
  #expect(markedPlan.outputs.map(\.text).joined().utf8.elementsEqual(marked.utf8))
  #expect(markedResult.acceptedCuts.map(\.utf8Offset) == [first.utf8.count])
}

@Test
func freshExplicitCorrectionDoesNotSendTwoIndependentPayloadsToTheLastTitle() async {
  let harbor = safetyNote("Harbor Inventory", "Order mooring ropes and dock bumpers")
  let ridge = safetyNote("Ridge Sensors", "Calibrate barometer and humidity probe")
  let candidates = [harbor, ridge]
  let index = CachedNoteRoutingIndex()
  let router = TopicAwareDictationRouter(
    evidence: CachedIndexTopicEvidence(index: index), segmentation: .evidenceBounded
  )

  let directive = "File this in Harbor Inventory no I mean Ridge Sensors calibrate the barometer and humidity probe"
  let corrected = await router.analyze(transcript: directive, candidates: candidates, inboxID: nil)
  #expect(corrected.decision == .resolved(ridge.destination.noteID))
  #expect(corrected.modelCalls == 0)

  for capture in [
    "Harbor Inventory order the mooring ropes and dock bumpers I mean Ridge Sensors calibrate the barometer and humidity probe",
    "Order the mooring ropes and dock bumpers in Harbor Inventory I mean Ridge Sensors calibrate the barometer and humidity probe",
  ] {
    let ranked = await index.retrieve(transcript: capture, candidates: candidates)
    #expect(ranked.first?.hasUnrepresentedTopicSwitch == true)
    let result = await router.analyze(transcript: capture, candidates: candidates, inboxID: nil)
    #expect(result.decision == .inbox, "\(safetyScoreTrace(ranked))")
    #expect(result.modelCalls == 0)
  }
}

@Test
func freshExplicitCorrectionDoesNotSwallowAnUntitledSecondPayloadAfterItsTarget() async {
  let harbor = safetyNote("Harbor Inventory", "Order mooring ropes and dock bumpers")
  let ridge = safetyNote("Ridge Sensors", "Calibrate barometer and humidity probe")
  let garden = safetyNote("Garden Inventory", "Prune roses and replace the irrigation timer")
  let candidates = [harbor, ridge, garden]
  let index = CachedNoteRoutingIndex()
  let router = TopicAwareDictationRouter(
    evidence: CachedIndexTopicEvidence(index: index), segmentation: .evidenceBounded
  )
  let suffix = "Ridge Sensors calibrate the barometer and humidity probe prune roses and replace the irrigation timer"
  let ranked = await index.retrieve(transcript: suffix, candidates: candidates)
  #expect(ranked.first?.hasUnrepresentedTopicSwitch == true)
  let result = await router.analyze(
    transcript: "File this in Harbor Inventory I mean " + suffix, candidates: candidates, inboxID: nil
  )
  #expect(result.decision == .inbox, "\(safetyScoreTrace(ranked))")
  #expect(result.modelCalls == 0)
}

private func safetyNote(_ title: String, _ context: String) -> DictationRoutingCandidate {
  .init(destination: .init(noteID: UUID(), title: title), semanticContext: context, contentRevision: 1)
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func topicRouterHoldsACaptureThatNamesTwoOverlappingTitles(policy: TopicSegmentationPolicy) async {
  let garden = safetyNote("Garden", "Water the tomatoes and mulch the beds")
  let orders = safetyNote("Garden orders", "Seed catalog order and bulbs delivery invoice")
  let fleck = safetyNote("Fleck", "Dictation capsule release")
  let candidates = [garden, orders, fleck]
  let router = TopicAwareDictationRouter(segmentation: policy)
  for text in [
    "For Garden and Garden orders, order bulbs.",
    "For Garden and Garden orders, mulch the beds.",
    "For Garden orders and Garden, order bulbs.",
    "For Garden or Garden orders, order bulbs.",
    "For the Garden note and the Garden orders, order bulbs.",
    "For Garden & Garden orders, order bulbs.",
    "For Garden orders and the Garden note order bulbs.",
  ] {
    let outcome = await router.analyze(transcript: text, candidates: candidates, inboxID: nil)
    #expect(safetyDestinations(outcome).isEmpty, "\(text): \(outcome.decision)")
  }
  for (text, note) in [
    ("For Garden orders, order bulbs.", orders),
    ("For Garden, mulch the beds.", garden),
  ] {
    let filed = await router.route(transcript: text, candidates: candidates, inboxID: nil)
    #expect(filed == .resolved(note.destination.noteID), "\(text): \(filed)")
  }
  for text in ["For Garden orders and garden soil, order bulbs.", "Order bulbs for Garden orders plus garden gloves."] {
    let untouched = await router.route(transcript: text, candidates: candidates, inboxID: nil)
    #expect(untouched != .inbox, "\(text): \(untouched)")
  }
}

private func safetyDestinations(_ outcome: TopicRoutingAnalysis) -> Set<UUID> {
  switch outcome.decision {
  case .resolved(let note): [note]
  case .filing(let plan): Set(plan.outputs.map(\.destinationID))
  default: []
  }
}

private func safetyScoreTrace(_ matches: [CachedNoteRoutingMatch]) -> String {
  matches.map { "\($0.candidate.destination.title):\($0.score)/\($0.exactTermMatches)" }.joined(separator: ", ")
}
