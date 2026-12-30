import Foundation
import Testing

@testable import FleckApp
@testable import FleckCore

private func spokenNote(_ title: String) -> DictationRoutingCandidate {
  .init(destination: .init(noteID: UUID(), title: title), semanticContext: "", contentRevision: 1)
}

@Test func spokenHomophonesChangeOnlyResolvedCueWordsAtInsertion() async throws {
  let router = TopicAwareDictationRouter()
  let fleck = spokenNote("Fleck Ideas")
  let school = spokenNote("School")
  let notes = [school, fleck]
  let first = "Um for Flex I want to flex the shortcut"
  let next = " and about Flick I want to flick the switch"
  let third = " and for School I have a test"
  for (text, expected) in [
    (first, ["Um for Fleck I want to flex the shortcut"]),
    (first + next + third, ["Um for Fleck I want to flex the shortcut and about Fleck I want to flick the switch", "For School I have a test"]),
    (third + next, ["For School I have a test", "About Fleck I want to flick the switch"]),
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    guard case .filing(let plan) = result.decision else {
      Issue.record("Expected an insertion projection for \(text), got \(result.decision)")
      continue
    }
    #expect(plan.text.utf8.elementsEqual(text.utf8))
    #expect(plan.outputs.map(\.text).joined().utf8.elementsEqual(text.utf8))
    #expect(plan.outputs.map(\.insertionText) == expected)
    #expect(plan.isValid(against: notes))
    #expect(!plan.isValid(against: notes + [spokenNote("Flex")]))
  }
  let literal = spokenNote("Flex")
  for (text, candidates, target) in [
    ("About Flex I want to flex my fingers", [literal], literal),
    ("For School I want to flick a ball", notes, school),
    ("File this in School: flex the hinge", notes, school),
  ] {
    let result = await router.analyze(transcript: text, candidates: candidates, inboxID: nil)
    #expect(result.decision == .resolved(target.destination.noteID))
  }
  for candidates in [[school], [school, fleck, literal]] {
    let result = await router.analyze(transcript: first + third, candidates: candidates, inboxID: nil)
    guard case .filing(let plan) = result.decision else {
      Issue.record("Expected review of only the unmatched or tied cue")
      continue
    }
    #expect(plan.reviewText == first)
    #expect(plan.outputs.map(\.insertionText) == [first, "For School I have a test"])
  }
}

@Test func spokenTopicsBeginNewNotesWithoutTheSpokenJoin() async {
  let notes = [spokenNote("Fleck"), spokenNote("School")]
  let first = "Essentially for Fleck I want to make the export panel much smaller"
  for (right, inserted) in [
    (" and for my schoolwork I have a computer science lab on Thursday.", "For my schoolwork I have a computer science lab on Thursday."),
    ("  and uh regarding school I have a test", "Regarding school I have a test"),
    ("\t  about School I have a new assignment", "About School I have a new assignment"),
    (" and on the school side I need tutoring", "On the school side I need tutoring"),
    (" and School: email the lab partner", "School: email the lab partner"),
  ] {
    let result = await TopicAwareDictationRouter().analyze(
      transcript: first + right, candidates: notes, inboxID: nil
    )
    guard case .filing(let plan) = result.decision else {
      Issue.record("Expected two spoken outputs for \(right)")
      continue
    }
    #expect(plan.outputs.map(\.text) == [first, right])
    #expect(plan.outputs.map(\.insertionText) == [first, inserted])
    #expect(result.acceptedCuts.map(\.utf8Offset) == [first.utf8.count])
    #expect(plan.isValid(against: notes))
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func spokenTopicsAcceptAnASRFalseStartOnlyWithIndependentCues(policy: TopicSegmentationPolicy) async {
  let router = TopicAwareDictationRouter(segmentation: policy)
  let ideas = spokenNote("Fleck Ideas")
  let school = spokenNote("School")
  let notes = [school, ideas]
  let second = " and for my schoolwork I have a group lab Thursday."
  for opening in ["I'm", "I’m"] {
    let first = "\(opening) so for flex I want the menu to open sooner"
    let result = await router.analyze(transcript: first + second, candidates: notes, inboxID: nil)
    guard case .filing(let plan) = result.decision else {
      Issue.record("Expected the false-start flex opening to split: \(result.decision)")
      continue
    }
    #expect(plan.outputs.map(\.destinationID) == [ideas.destination.noteID, school.destination.noteID])
    #expect(plan.outputs.map(\.text) == [first, second])
    #expect(plan.outputs.map(\.insertionText) == [
      "For Fleck I want the menu to open sooner", "For my schoolwork I have a group lab Thursday.",
    ])
    #expect(result.acceptedCuts.map(\.utf8Offset) == [first.utf8.count])
    let tied = await router.analyze(
      transcript: first + second, candidates: notes + [spokenNote("Flex")], inboxID: nil
    )
    guard case .filing(let review) = tied.decision else {
      Issue.record("Expected the tied flex cue to go to Inbox without losing School")
      continue
    }
    #expect(review.reviewText == first)
    #expect(review.outputs.map(\.insertionText) == [first, "For my schoolwork I have a group lab Thursday."])
  }
  for text in [
    "I'm so for flex hours",
    "I'm so for flex hours" + second,
    "I'm so for flex I want an icon and I need to buy groceries" + second,
    "I'm so for flex I want an icon no School" + second,
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(result.decision == .inbox, "\(text): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded], [false, true])
func spokenTopicsKeepTheExactInputAndEachNewCueOnTheRight(
  policy: TopicSegmentationPolicy, reversed: Bool
) async {
  let router = TopicAwareDictationRouter(segmentation: policy)
  for (left, right, firstTitle, secondTitle) in [
    (
      "Um so essentially for Fleck I want to uh make the export panel much smaller",
      " and for my schoolwork I have I have a computer science lab on Thursday.", "Fleck", "School"
    ),
    ("um for for Flex i want a faster menu", " and uh for my my schoolwork there's a lab", "Fleck Ideas", "School"),
    ("About Flick I I want a new recorder", " and for my schoolwork I have a computer science lab", "Fleck", "CS"),
    ("Regarding Fleck, stop dropping words.", "\t For my schoolwork I have a computer science lab.", "Fleck", "Computer Science"),
    ("Fleck: fix recording.", " Schoolwork: email the lab partner.", "Fleck", "Schoolwork"),
    ("On the Fleck side I need a new icon", " and on the school side we have an exam", "Fleck Ideas", "School"),
    ("For the Garden, prune roses,", " and regarding Travel Plans, buy rail tickets", "Garden", "Travel Plans"),
    ("for Fleck Fleck I want a new icon", " for my schoolwork I have a test", "Fleck", "School"),
    ("on the Fleck side we need to fix the menu", " on the school side I need tutoring", "Fleck", "School"),
  ] {
    let first = spokenNote(firstTitle)
    let second = spokenNote(secondTitle)
    let notes = reversed ? [second, first] : [first, second]
    let result = await router.analyze(transcript: left + right, candidates: notes, inboxID: nil)
    guard case .filing(let plan) = result.decision else {
      Issue.record("Expected two cued thoughts for \(left + right), got \(result.decision)")
      continue
    }
    #expect(plan.isValid(against: notes))
    #expect(plan.outputs.map(\.destinationID) == [first.destination.noteID, second.destination.noteID])
    #expect(plan.outputs.map(\.text) == [left, right])
    #expect(plan.outputs.map(\.text).joined().utf8.elementsEqual((left + right).utf8))
    #expect(plan.reviewInboxID == nil)
    #expect(result.acceptedCuts.map(\.utf8Offset) == [left.utf8.count])
    #expect(result.modelCalls == 0)
  }
}

@Test(arguments: [false, true], [false, true])
func spokenTopicsSendOnlyTheUnmatchedThoughtToReview(existingInbox: Bool, reversed: Bool) async {
  let fleck = spokenNote("Fleck")
  let school = spokenNote("School")
  let inbox = spokenNote("Inbox")
  let inboxID = existingInbox ? inbox.destination.noteID : nil
  var notes = [fleck, school] + (existingInbox ? [inbox] : [])
  if reversed { notes.reverse() }
  let first = "For Fleck, resize the toolbar,"
  let middle = " and for pottery, bring clay,"
  let last = " and for my schoolwork I need to label the samples."
  let result = await TopicAwareDictationRouter().analyze(
    transcript: first + middle + last, candidates: notes, inboxID: inboxID
  )
  guard case .filing(let plan) = result.decision, let reviewID = plan.reviewInboxID else {
    Issue.record("Expected only pottery to require review, got \(result)")
    return
  }
  #expect(plan.isValid(against: notes))
  #expect(plan.outputs.map(\.destinationID) == [fleck.destination.noteID, reviewID, school.destination.noteID])
  #expect(plan.outputs.map(\.text) == [first, middle, last])
  #expect(plan.reviewText == middle)
  #expect(plan.outputs.map(\.insertionText) == [first, "For pottery, bring clay,", "For my schoolwork I need to label the samples."])
  #expect(plan.newInboxID == (existingInbox ? nil : reviewID))
  if existingInbox { #expect(inboxID == reviewID) }
  #expect(!plan.isValid(against: notes + [spokenNote("Pottery")]))
  #expect(!plan.isValid(against: notes + [spokenNote("Inbox")]))
  #expect(result.acceptedCuts.map(\.utf8Offset) == [first.utf8.count, (first + middle).utf8.count])
  #expect(result.modelCalls == 0)
}

@Test func spokenTopicsDoNotResolveATieByCandidateOrderOrBody() async {
  let router = TopicAwareDictationRouter()
  let school = spokenNote("School")
  let inbox = spokenNote("Inbox")
  for (cue, titles) in [
    ("Fleck", ["Fleck Bugs", "Fleck Ideas"]),
    ("Fleck", ["Fleck", "fleck"]),
    ("Flex", ["Flex Schedule", "Fleck"]),
    ("Flex", ["Flex", "Fleck"]),
    ("Flick", ["Fleck Ideas", "Fleck Notes"]),
  ] {
    let candidates = titles.map(spokenNote) + [school, inbox]
    for notes in [candidates, Array(candidates.reversed())] {
      let review = "for \(cue) change the shortcut"
      let second = " and for school call my adviser"
      let result = await router.analyze(
        transcript: review + second, candidates: notes, inboxID: inbox.destination.noteID
      )
      guard case .filing(let plan) = result.decision else {
        Issue.record("Expected a review and one independent target")
        continue
      }
      #expect(plan.reviewText == review)
      #expect(plan.outputs.map(\.destinationID) == [inbox.destination.noteID, school.destination.noteID])
      #expect(plan.outputs.map(\.text) == [review, second])
    }
  }
}

@Test func spokenTopicAuthorityIsBoundedByCueAndTitle() async {
  let fleck = spokenNote("Fleck")
  let ideas = spokenNote("Fleck Ideas")
  let notes = [fleck, ideas, spokenNote("School"), spokenNote("C")]
  let router = TopicAwareDictationRouter()
  for (text, destination) in [
    ("for Fleck I need a different microphone", fleck),
    ("regarding Fleck Ideas, try a new capture mode", ideas),
    ("File this in Fleck: record a demo", fleck),
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(result.decision == .resolved(destination.destination.noteID), "\(text): \(result.decision)")
  }
  for text in [
    "Flex my fingers after typing for an hour.",
    "She said “for Fleck improve the recorder and for school study physics”",
    "'For Fleck I want to redesign the menu'",
    "for Fleck or School I need to check the schedule",
    "For Fleck, record a demo, put that in School",
    "Regarding C++, review the build",
    "For Fleck, order clay buy milk",
    "About Fleck I want to improve the font and buy groceries",
    "About Fleck I want to change the menu uh buy milk",
    "For Fleck I want a new icon. Buy groceries.",
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(result.decision == .inbox, "\(text): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
  }
  let held = await TopicAwareDictationRouter(allowMultiNoteFiling: false).analyze(
    transcript: "For Fleck, fix recording and for pottery, press leaves", candidates: notes, inboxID: nil
  )
  #expect(held.decision == .inbox)
  #expect(held.acceptedCuts.isEmpty)
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded], [false, true])
func spokenTopicsHoldUnmarkedRestartsAndCorrections(policy: TopicSegmentationPolicy, allowSplit: Bool) async {
  let fleck = spokenNote("Fleck")
  let notes = [fleck, spokenNote("School")]
  let router = TopicAwareDictationRouter(segmentation: policy, allowMultiNoteFiling: allowSplit)
  for text in [
    "About Fleck I want a new icon and I need to buy groceries",
    "About Fleck I want a new icon, no, School",
    "Regarding Fleck I want a new icon no School",
    "On the Fleck side we want a new icon and uh we have to order groceries",
    "For Fleck I want a new icon but I have a test tomorrow",
    "Fleck: I want a new icon, I need to buy groceries",
    "For Fleck I want an icon I need to call the dentist",
    "About Fleck I want an icon and need to buy milk",
    "For Fleck I want a new icon and for school I have a test no Fleck",
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(result.decision == .inbox, "\(text): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
    #expect(result.modelCalls == 0)
  }
  for text in [
    "About Fleck I want I want a new icon",
    "About Fleck I I need to buy a microphone",
    "About Fleck can we make the menu faster",
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(result.decision == .resolved(fleck.destination.noteID), "\(text): \(result.decision)")
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func exactTitlesFileStatedFactsListsAndMultiWordCues(policy: TopicSegmentationPolicy) async {
  let router = TopicAwareDictationRouter(segmentation: policy)
  let groceries = spokenNote("Groceries")
  let budget = spokenNote("Budget")
  let inbox = spokenNote("Inbox")
  let fleck = spokenNote("Fleck")
  let school = spokenNote("School")
  for (text, notes, target) in [
    ("File this in groceries, buy oat milk, 12 eggs and 2 avocados.", [groceries, fleck, school, inbox], groceries),
    ("File this in groceries, buy oat milk, 12 eggs and 2 avocados", [groceries, fleck, school, inbox], groceries),
    ("For budget, rent is $2,450, utilities are $183.27, and my card ending in $4,417 is due on December 28.",
      [budget, fleck, inbox], budget),
    ("For school, chapter 7 is about recursion.", [school, spokenNote("School Notes")], school),
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: inbox.destination.noteID)
    #expect(result.decision == .resolved(target.destination.noteID), "\(text): \(result.decision)")
  }

  let bugs = spokenNote("Fleck Bugs")
  let schoolNotes = spokenNote("School Notes")
  let similar = [fleck, spokenNote("Fleck Ideas"), bugs, spokenNote("Fleck Roadmap"), school, schoolNotes,
    spokenNote("Computer Science"), inbox]
  let first = "For fleck bugs, the undo button sometimes restores the wrong paragraph,"
  let second = " and for school notes, chapter 7 is about recursion."
  let result = await router.analyze(transcript: first + second, candidates: similar, inboxID: inbox.destination.noteID)
  guard case .filing(let plan) = result.decision else {
    Issue.record("Expected both exact multi-word titles to file, got \(result.decision)")
    return
  }
  #expect(plan.outputs.map(\.destinationID) == [bugs.destination.noteID, schoolNotes.destination.noteID])
  #expect(plan.outputs.map(\.text) == [first, second])
  #expect(plan.reviewInboxID == nil)
  #expect(plan.isValid(against: similar))
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func oneUnknownCueInALongCaptureHoldsOnlyItsOwnThoughts(policy: TopicSegmentationPolicy) async {
  let fleck = spokenNote("Fleck")
  let school = spokenNote("School")
  let groceries = spokenNote("Groceries")
  let inbox = spokenNote("Inbox")
  let notes = [fleck, school, groceries, inbox]
  let flec = "For FLEC, I want the dictation pill to feel instant and the cleanup to keep every fact."
  let midterm = " For school, the computer science midterm covers recursion, dynamic programming, and graph search,"
    + " and it is on Tuesday at 10 a.m.,"
  let shopping = " for groceries, biotech milk, eggs, spinach, rice, and coffee filters."
  let flac = " For FLAC, the routing should send unclear thoughts to the inbox rather than guess."
  let syllabus = " For school, I still need to print the syllabus and email Professor Chen about the lab."
  let text = flec + midterm + shopping + flac + syllabus + flec.replacingOccurrences(of: "For", with: " For")
    + midterm + shopping
  let result = await TopicAwareDictationRouter(segmentation: policy).analyze(
    transcript: text, candidates: notes, inboxID: inbox.destination.noteID
  )
  guard case .filing(let plan) = result.decision else {
    Issue.record("Expected the cued thoughts to file around the unknown cue, got \(result.decision)")
    return
  }
  #expect(plan.isValid(against: notes))
  #expect(plan.reviewInboxID == inbox.destination.noteID)
  let byNote = Dictionary(uniqueKeysWithValues: plan.outputs.map { ($0.destinationID, $0.text) })
  #expect(byNote[school.destination.noteID] == midterm + midterm)
  #expect(byNote[groceries.destination.noteID] == shopping + shopping)
  #expect(byNote[fleck.destination.noteID] == nil)
  #expect(plan.reviewText?.contains("FLEC") == true && plan.reviewText?.contains("FLAC") == true)
  #expect(plan.reviewText?.contains("print the syllabus") == true)
  #expect(plan.outputs.map(\.text).joined().count == text.count)
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func nearMissTitlesAndUnscopedClausesStillHoldTheCapture(policy: TopicSegmentationPolicy) async {
  let router = TopicAwareDictationRouter(segmentation: policy)
  let groceries = spokenNote("Groceries")
  let budget = spokenNote("Budget")
  let fleck = spokenNote("Fleck")
  let school = spokenNote("School")
  let sharedWord = [spokenNote("Fleck Bugs"), spokenNote("Fleck Ideas"), school]
  for (text, notes) in [
    ("File this in grocery, buy oat milk, 12 eggs and 2 avocados", [groceries, fleck, school]),
    ("File this in groceries, buy oat milk, 12 eggs and school supplies", [groceries, fleck, school]),
    ("File this in groceries, buy oat milk, call mom and 2 avocados", [groceries, fleck, school]),
    ("File this in groceries, buy oat milk, the dentist is closed", [groceries, fleck, school]),
    ("File this in groceries, buy oat milk, 12 eggs and 2 avocados", [groceries, spokenNote("groceries"), school]),
    ("For budget reasons, we skipped the conference", [budget, fleck]),
    ("I need to budget more for rent this month", [budget, fleck]),
    ("For budget, rent is $2,450, buy milk", [budget, fleck]),
    ("For budget, pay rent, the dentist is closed", [budget, fleck]),
    ("For budget, the red lanterns rent is due", [budget, fleck]),
    ("For fleck, the undo button sometimes restores the wrong paragraph", sharedWord),
    ("For budget, oat milk, the dentist, and my son needs shoes", [budget, fleck]),
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(result.decision == .inbox, "\(text): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func ratherThanIsAComparisonButRatherStillCorrects(policy: TopicSegmentationPolicy) async {
  let router = TopicAwareDictationRouter(segmentation: policy)
  let budget = spokenNote("Budget")
  let groceries = spokenNote("Groceries")
  let notes = [budget, groceries]
  let compared = await router.analyze(
    transcript: "For budget, rent is due rather than late.", candidates: notes, inboxID: nil
  )
  #expect(compared.decision == .resolved(budget.destination.noteID), "\(compared.decision)")
  for text in [
    "File this in Budget rather than Groceries: rent is due",
    "For groceries, rent is due, or rather for budget",
    "For groceries, buy milk, rather, for budget",
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(result.decision == .inbox, "\(text): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
  }
}

@Test(arguments: [false, true], [false, true])
func leadingLiteralCommandFilesAlongsideAnUnresolvedTopic(existingInbox: Bool, reversed: Bool) async throws {
  let matched = spokenNote("Observatory Logs")
  let inbox = spokenNote("Inbox")
  let inboxID = existingInbox ? inbox.destination.noteID : nil
  let candidates = [spokenNote("Observatory"), matched, spokenNote("Observatory Logs Archive")]
    + (existingInbox ? [inbox] : [])
  let notes = reversed ? Array(candidates.reversed()) : candidates
  let first = "File this in observatory logs: record a demo."
  let second = " Separately, for calligraphy, replace the nib."
  for policy in [TopicSegmentationPolicy.legacy, .evidenceBounded] {
    let result = await TopicAwareDictationRouter(segmentation: policy).analyze(
      transcript: first + second, candidates: notes, inboxID: inboxID
    )
    guard case .filing(let plan) = result.decision else {
      Issue.record("Expected the literal command and review to form one filing plan, got \(result.decision)")
      continue
    }
    let reviewID = try #require(plan.reviewInboxID)
    #expect(plan.isValid(against: notes))
    #expect(plan.outputs.map(\.destinationID) == [matched.destination.noteID, reviewID])
    #expect(plan.outputs.map(\.text) == [first, second])
    #expect(plan.outputs.map(\.insertionText) == [first, "For calligraphy, replace the nib."])
    #expect(plan.newInboxID == (existingInbox ? nil : reviewID))
    if existingInbox { #expect(reviewID == inboxID) }
    #expect(result.acceptedCuts.map(\.utf8Offset) == [first.utf8.count])
    #expect(result.modelCalls == 0)
    let disabled = await TopicAwareDictationRouter(segmentation: policy, allowMultiNoteFiling: false).analyze(
      transcript: first + second, candidates: notes, inboxID: inboxID
    )
    #expect(disabled.decision == .inbox)
    #expect(disabled.acceptedCuts.isEmpty)
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func leadingCommandDoesNotPartiallyFileAcrossAmbiguityOrDependence(policy: TopicSegmentationPolicy) async {
  let notes = [spokenNote("Observatory Logs"), spokenNote("Print Studio")]
  let router = TopicAwareDictationRouter(segmentation: policy)
  let command = "File this in Observatory Logs: record a demo."
  let bareCue = " For calligraphy, replace the nib."
  let unresolvedCue = " Separately, for calligraphy, replace the nib."
  for (text, candidates) in [
    (command + bareCue, notes),
    ("File this in Observatory Logs: prepare the fountain pen." + bareCue, notes),
    ("“" + command + "”" + unresolvedCue, notes),
    ("File this in Observatory Logs or Print Studio: record a demo." + unresolvedCue, notes),
    ("File this in Observatory Log: record a demo." + unresolvedCue, notes),
    (command + unresolvedCue, notes + [spokenNote("observatory logs")]),
    (command + " Separately, for calligraphy, put this in Print Studio.", notes),
    (command + " Separately, actually, for calligraphy, replace the nib.", notes),
    (command + " Separately, for that, use the backup recorder.", notes),
    (command + " Separately, for the demo, use the backup recorder.", notes),
    (command + " Separately, for demo, use the backup recorder.", notes),
    (command + " Separately, for reference, use the backup recorder.", notes),
    (command + " Separately, for calligraphy, replace it.", notes),
    ("File this in Observatory Logs: pack two lenses. Separately, for transport, wrap them individually.", notes),
    ("File this in Observatory Logs: pack two lenses. Separately, for transport, wrap both individually.", notes),
    ("File this in Observatory Logs: pack two lenses. Separately, for transport, wrap the optical lenses individually.", notes),
    ("File this in Observatory Logs: pack the lens. Separately, for transport, wrap the lenses individually.", notes),
    ("File this in Observatory Logs: pack two lenses. Separately, for transport, wrap in paper.", notes),
    ("File this in Observatory Logs: inspect the cameras. Separately, for camera maintenance, replace the batteries.", notes),
    (command + " Separately, for best results, use an external microphone.", notes),
    ("File this in Observatory Logs: repair the panel. Separately, for safety, wear insulated gloves.", notes),
    ("File this in Observatory Logs: record a demo and buy milk." + unresolvedCue, notes),
  ] {
    let result = await router.analyze(transcript: text, candidates: candidates, inboxID: nil)
    #expect(result.decision == .inbox, "\(text): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
  }
}

@Test func aVocabularySwapCannotAuthorizeTheLeadingCommandOfAPartialPlan() async {
  let fleck = spokenNote("Fleck")
  let notes = [fleck]
  let router = TopicAwareDictationRouter()
  let inserted = "File this in Fleck: record a demo. Separately, for calligraphy, replace the nib."
  let swap = VocabularySwap(term: "Fleck", spoken: "Flex", occurrence: 0, termOccurrences: 1)
  let direct = await router.route(transcript: inserted, candidates: notes, inboxID: nil)
  guard case .filing = direct else {
    Issue.record("Expected the corrected text to propose a partial plan, got \(direct)")
    return
  }
  let guarded = await SpokenViewRouting.route(
    router: router, transcript: inserted, vocabularySwaps: [swap],
    candidates: notes, inboxID: nil, onShortlist: { _ in }
  )
  #expect(guarded == .ambiguous([.init(destination: fleck.destination, contextHint: "")]))
}

@Test(arguments: [false, true], [false, true])
func explicitSpokenCommaTransitionKeepsFilingAndReviewSeparate(existingInbox: Bool, reversed: Bool) async throws {
  let observatory = spokenNote("Observatory Logs")
  let inbox = spokenNote("Inbox")
  let inboxID = existingInbox ? inbox.destination.noteID : nil
  let candidates = [spokenNote("School"), observatory, spokenNote("Print Studio")] + (existingInbox ? [inbox] : [])
  let notes = reversed ? Array(candidates.reversed()) : candidates
  let first = "File this in observatory logs, record a demo,"
  let rest = " separately, for calligraphy, replace the nib."
  for policy in [TopicSegmentationPolicy.legacy, .evidenceBounded] {
    let router = TopicAwareDictationRouter(segmentation: policy)
    let result = await router.analyze(transcript: first + rest, candidates: notes, inboxID: inboxID)
    guard case .filing(let plan) = result.decision else {
      Issue.record("Expected the spoken comma transition to produce one filing plan, got \(result.decision)")
      continue
    }
    let reviewID = try #require(plan.reviewInboxID)
    #expect(plan.isValid(against: notes))
    #expect(plan.outputs.map(\.destinationID) == [observatory.destination.noteID, reviewID])
    #expect(plan.outputs.map(\.text) == [first, rest])
    #expect(plan.outputs.map(\.insertionText) == [
      "File this in observatory logs, record a demo.", "For calligraphy, replace the nib.",
    ])
    #expect(plan.newInboxID == (existingInbox ? nil : reviewID))
    if existingInbox { #expect(reviewID == inboxID) }
    #expect(plan.extraCuts == [first.utf16.count])
    #expect(result.acceptedCuts.map(\.utf8Offset) == [first.utf8.count])
    #expect(result.modelCalls == 0)
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func spokenCommaTransitionDoesNotCreateAuthorityFromAmbiguity(policy: TopicSegmentationPolicy) async {
  let notes = [spokenNote("Observatory Logs"), spokenNote("Print Studio"), spokenNote("School")]
  let router = TopicAwareDictationRouter(segmentation: policy)
  let head = "File this in observatory logs, record a demo"
  let transition = ", separately, for calligraphy, replace the nib."
  for (text, candidates) in [
    (head + ", for calligraphy, replace the nib.", notes),
    (head + " separately, for calligraphy, replace the nib.", notes),
    (head + ", separately for calligraphy, replace the nib.", notes),
    (head + ",separately, for calligraphy, replace the nib.", notes),
    (head + ", “separately, for calligraphy, replace the nib.”", notes),
    (head + ", separately, for calligraphy, use it.", notes),
    (head + ", separately, for calligraphy, put this in Print Studio.", notes),
    (head + ", separately, for calligraphy, replace the nib, separately, for writing, refill the ink.", notes),
    ("File this in observatory log, record a demo" + transition, notes),
    ("File this in observatory logs or print studio, record a demo" + transition, notes),
    ("File this in observatory logs, actually record a demo" + transition, notes),
    (head + transition, notes + [spokenNote("observatory logs")]),
  ] {
    let result = await router.analyze(transcript: text, candidates: candidates, inboxID: nil)
    #expect(result.decision == .inbox, "\(text): \(result.decision)")
    #expect(result.acceptedCuts.isEmpty)
  }
}

@Test func aVocabularySwapCannotAuthorizeACommaTransitionPlan() async {
  let fleck = spokenNote("Fleck")
  let router = TopicAwareDictationRouter()
  let inserted = "File this in Fleck, record a demo, separately, for calligraphy, replace the nib."
  let swap = VocabularySwap(term: "Fleck", spoken: "Flex", occurrence: 0, termOccurrences: 1)
  let direct = await router.route(transcript: inserted, candidates: [fleck], inboxID: nil)
  guard case .filing = direct else {
    Issue.record("Expected the corrected text to propose a partial plan, got \(direct)")
    return
  }
  let guarded = await SpokenViewRouting.route(
    router: router, transcript: inserted, vocabularySwaps: [swap],
    candidates: [fleck], inboxID: nil, onShortlist: { _ in }
  )
  #expect(guarded == .ambiguous([.init(destination: fleck.destination, contextHint: "")]))
}

@Test func aProtectedCommaKeepsTheTransitionCaptureIntactForReview() async throws {
  let observatory = spokenNote("Observatory Logs")
  let router = TopicAwareDictationRouter()
  let text = "File this in observatory logs, record a demo, separately, for calligraphy, replace the nib."
  let allowed = await SpokenViewRouting.route(
    router: router, transcript: text, vocabularySwaps: [], protectedDictionaryForms: ["demo"],
    candidates: [observatory], inboxID: nil, onShortlist: { _ in }
  )
  guard case .filing(let plan) = allowed else {
    Issue.record("Expected a period after the unprotected comma, got \(allowed)")
    return
  }
  #expect(plan.outputs.first?.insertionText == "File this in observatory logs, record a demo.")
  for form in ["demo,", "demo, separately"] {
    let dictionary = try CompiledPersonalDictionary.compile(.init(entries: [.init(preferredForm: form)]))
    let resolution = PersonalDictionaryResolver.resolve(text, compiled: dictionary, noteTitles: ["Observatory Logs"])
    #expect(resolution.baseline == text)
    #expect(resolution.protectedForms.contains(form))
    let guarded = await SpokenViewRouting.route(
      router: router, transcript: resolution.baseline, vocabularySwaps: resolution.vocabularySwaps,
      protectedDictionaryForms: resolution.protectedForms,
      candidates: [observatory], inboxID: nil, onShortlist: { _ in }
    )
    #expect(guarded == .ambiguous([.init(destination: observatory.destination, contextHint: "")]))
  }
}

@Test func aRepeatedIntentWithAnElaboratingAdverbStaysUnderTheSpokenCue() async {
  let bat = spokenNote("BAT")
  let school = spokenNote("School")
  let router = TopicAwareDictationRouter()
  let raw = "For the BAT I wanna start preparing for the June BAT and essentially and essentially I just wanna like get especially soldering and wiring and testing down like consistently throughout like this span of time and yeah"
  let filed = await router.analyze(transcript: raw, candidates: [school, bat], inboxID: nil)
  #expect(filed.decision == .resolved(bat.destination.noteID))
  let held = [
    "For the BAT I wanna check the wiring and I want milk from the store",
    "For the BAT I wanna check the wiring and I need milk",
    "For the BAT I need to study and I just wanna sleep",
    "For the BAT I wanna start preparing and no wait I wanna do groceries",
    "For the BAT I wanna check the wiring and I just wanna buy milk",
    "For the BAT I need to study and I really need to call mom",
    "For the BAT I need to study and gotta pick up groceries",
  ]
  for text in held {
    let result = await router.analyze(transcript: text, candidates: [school, bat], inboxID: nil)
    #expect(result.decision != .resolved(bat.destination.noteID), "\(text)")
  }
  let verb = await router.analyze(
    transcript: "I saw a bat in the attic and I need milk", candidates: [school, bat], inboxID: nil)
  #expect(verb.decision == .inbox || verb.abstention != nil)
}

@Test func aDistinctiveTitleFilesASingleThoughtWithoutALeadIn() async {
  func note(_ title: String, _ body: String) -> DictationRoutingCandidate {
    .init(destination: .init(noteID: UUID(), title: title), semanticContext: body, contentRevision: 1)
  }
  let bat = note("BAT", "- wiring diagrams\n- bench test saturday")
  let school = note("School", "homework and classes")
  let groceries = note("Groceries", "milk eggs")
  let work = note("Work", "meetings and deadlines")
  let pm = note("PM", "evening")
  let notes = [bat, school, groceries, work]
  let pmResult = await TopicAwareDictationRouter().analyze(
    transcript: "Call the dentist at 5 PM.", candidates: notes + [pm], inboxID: nil)
  #expect(pmResult.decision != .resolved(pm.destination.noteID))
  let router = TopicAwareDictationRouter()
  for text in [
    "I wanna start preparing for the June BAT and run a bench test.",
    "I wanna start preparing for the June BAT.",
    "The BAT is in June.",
    "Saturday I have the BAT workshop.",
    "BAT prep: wiring diagrams.",
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(result.decision == .resolved(bat.destination.noteID), "\(text)")
  }
  for text in [
    "I saw a bat in the attic.",
    "I need a battery.",
    "Saturday I need to buy milk.",
    "The BAT is in June and buy milk.",
    "The BAT is in June and I need to buy cheese.",
    "I need to work on the car.",
    "Work on work stuff for the school.",
    "The BAT is in June, call the plumber.",
    "BAT is June; renew my passport.",
    "The BAT is in June and she needs a ride.",
    "The BAT is in June and need to renew my passport.",
    "The BAT is in June and the plumber is late.",
    "The BAT is in June so we should book flights.",
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(result.decision != .resolved(bat.destination.noteID), "\(text)")
    #expect(result.decision != .resolved(work.destination.noteID), "\(text)")
  }
}

@Test func spelledAcronymsAndHedgedCuesFileAndSplit() async {
  let bat = spokenNote("BAT")
  let fleck = spokenNote("Fleck")
  let school = spokenNote("School")
  let router = TopicAwareDictationRouter()
  let notes = [bat, fleck, school]
  for text in [
    "For B A T I wanna start working upon more sanding and sealing",
    "for b a t I want to practice more soldering",
    "For the B A T, I guess I should drill the metal plate",
    "For the BAT, I guess I want to focus more upon sanding and sealing and how I want to work upon that.",
    "for the bat I need to book a workbench",
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(result.decision == .resolved(bat.destination.noteID), "\(text)")
  }
  let split = "For the BAT, I guess I want to focus more upon sanding and sealing and how I want to work upon that. And then for Fleck, I want to start working upon adding more labels and a larger storage rack for the cables and tools and spare parts"
  let result = await router.analyze(transcript: split, candidates: notes, inboxID: nil)
  guard case .filing(let plan) = result.decision else {
    Issue.record("Expected a two-note filing plan")
    return
  }
  #expect(plan.text.utf8.elementsEqual(split.utf8))
  #expect(plan.outputs.map(\.destinationID) == [bat.destination.noteID, fleck.destination.noteID])
  for text in [
    "For the dentist I need to book an appointment",
    "For the battery project I need a charger",
    "For S O S I need to remember the pass phrase",
    "For A B testing I want to try a new layout",
    "I saw a bat in the attic and I wanna go for a run",
  ] {
    let held = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(held.decision != .resolved(bat.destination.noteID), "\(text)")
    #expect(held.decision != .resolved(fleck.destination.noteID), "\(text)")
  }
}

@Test func spelledLettersAndHedgesDoNotLetOtherTopicsFileUnderTheCue() async {
  let bat = spokenNote("BAT")
  let fleck = spokenNote("Fleck")
  let router = TopicAwareDictationRouter()
  for text in [
    "For BAT I want sanding. Grade B. I need to call mom",
    "For BAT I want to do more sanding and vitamin D I need to buy soon",
    "For BAT I got a C on my report and then I need to fix the sink",
    "For BAT I want more sanding. And what I really need is a haircut",
    "For BAT I want more sanding, if I have time I want to clean the garage",
    "For BAT I want more sanding, I guess the dog needs a bath",
    "For BAT I want more sanding, I think the car needs new tires",
  ] {
    let result = await router.analyze(transcript: text, candidates: [bat, fleck], inboxID: nil)
    #expect(result.decision != .resolved(bat.destination.noteID), "\(text)")
  }
}

@Test func leadInFillersAndOrdinalTransitionsKeepTheCue() async {
  let bat = spokenNote("BAT")
  let fleck = spokenNote("Fleck")
  let router = TopicAwareDictationRouter()
  let notes = [bat, fleck]
  for text in ["Hey, for the BAT, I want to practice", "Alright for the BAT I want to practice sanding"] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(result.decision == .resolved(bat.destination.noteID), "\(text)")
  }
  let ordered = "First for the BAT I want to sand more. Next for Fleck I want to add labels."
  let split = await router.analyze(transcript: ordered, candidates: notes, inboxID: nil)
  guard case .filing(let plan) = split.decision else {
    Issue.record("Expected a two-note plan")
    return
  }
  #expect(plan.outputs.map(\.destinationID) == [bat.destination.noteID, fleck.destination.noteID])
  let release = spokenNote("Release Notes")
  let ship = await router.analyze(
    transcript: "For Fleck I'll ship it first for the release candidate build", candidates: notes + [release], inboxID: nil)
  #expect(ship.decision != .resolved(release.destination.noteID))
  let aid = spokenNote("Aid")
  let firstAid = spokenNote("First Aid")
  let colon = await router.analyze(transcript: "First Aid: restock the kit", candidates: [aid, firstAid], inboxID: nil)
  #expect(colon.decision != .resolved(aid.destination.noteID))
  for text in ["First I need to read more and next I need an oil change", "Hey, I want to practice sanding"] {
    let held = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(held.decision != .resolved(bat.destination.noteID), "\(text)")
    #expect(held.decision != .resolved(fleck.destination.noteID), "\(text)")
  }
}

@Test func quantityPhrasesAfterACommaStayInTheSpokenNote() async {
  let bat = spokenNote("BAT")
  let school = spokenNote("School")
  let goals = spokenNote("2026 goals")
  let router = TopicAwareDictationRouter()
  for text in [
    "For the BAT I need to finish 8 wiring diagrams and 2 assembly drawings by June 9th, so about 25 minutes every day",
    "For the BAT I need to finish 8 wiring diagrams and 2 assembly drawings by June 9th, so about 25 minutes every day.",
    "For the BAT I want to study, about 3 hours a week",
  ] {
    let result = await router.analyze(transcript: text, candidates: [bat, school], inboxID: nil)
    #expect(result.decision == .resolved(bat.destination.noteID), "\(text)")
  }
  let titled = await router.analyze(
    transcript: "For 2026 goals I want to save more money", candidates: [bat, school, goals], inboxID: nil
  )
  #expect(titled.decision == .resolved(goals.destination.noteID))
  let math = spokenNote("Math")
  let cs = spokenNote("Computer Science")
  for text in [
    "For math I need to do problem sets, about 2 hours for BAT",
    "For math I need to do problem sets, for 2 hours BAT wiring",
  ] {
    let result = await router.analyze(transcript: text, candidates: [bat, math], inboxID: nil)
    #expect(result.decision != .resolved(math.destination.noteID), "\(text)")
    #expect(result.decision != .resolved(bat.destination.noteID), "\(text)")
  }
  let alias = await router.analyze(
    transcript: "For school I need to finish my essay, about 3 hours of computer science",
    candidates: [cs, bat], inboxID: nil
  )
  #expect(alias.decision != .resolved(cs.destination.noteID))
  let work = spokenNote("Work")
  let ideas = spokenNote("Ideas")
  let sideProject = spokenNote("Side Project")
  for text in [
    "For math I need to do problem sets, for 2 hours work on the deck",
    "For math I need to do problem sets, for 2 hours on my side project",
    "For math I need to do problem sets, for 2 hours ideas for the app",
    "For math I need to do problem sets, for 2 hours chemistry homework",
    "For math I need to do problem sets, about 2 hours BAT's wiring",
  ] {
    let result = await router.analyze(
      transcript: text, candidates: [bat, math, work, ideas, sideProject], inboxID: nil
    )
    #expect(result.decision != .resolved(math.destination.noteID), "\(text)")
  }
}


@Test func spokenTitlesMatchLooselyWhenOneNoteIsClearlyClosest() async {
  let lumaRin = spokenNote("Luma-Rin website")
  let groceries = spokenNote("Groceries")
  let fleck = spokenNote("Fleck")
  let travel = spokenNote("Travel")
  let bat = spokenNote("BAT")
  let notes = [lumaRin, groceries, fleck, travel, bat]
  let router = TopicAwareDictationRouter()
  let cases: [(String, DictationRoutingCandidate)] = [
    ("For the Lumarin website I want to start working upon tidying everything up, essentially, adding actual readable diagrams and such.", lumaRin),
    ("For the Lumarin site I want to sort the diagrams", lumaRin),
    ("For Lumarin I want to sort the diagrams", lumaRin),
    ("For the Luma Rin web site I want to sort the diagrams", lumaRin),
    ("For the Lumarin's website I want to add diagrams", lumaRin),
    ("For grocerys I need to buy milk", groceries),
    ("For the Fleck app I want to label the controls", fleck),
    ("For the groceries I need to buy milk", groceries),
  ]
  for (text, expected) in cases {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(result.decision == .resolved(expected.destination.noteID), "\(text)")
  }
  for text in [
    "For the Looma Rin website I want to sort the diagrams",
    "For Flek I want to fix the pill",
    "For travelling I need to renew my passport",
    "For the dentist I need to book an appointment",
    "For the battery project I need a charger",
    "For the Lumberjack website I want to sort the diagrams",
    "For dinner I need to buy chicken",
    "For hardware I need to order screws",
    "For the carpet I need to measure the room",
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    for note in notes { #expect(result.decision != .resolved(note.destination.noteID), "\(text)") }
  }
}

@Test func spokenTitleLooseMatchHoldsWhenTwoNotesAreSimilarlyClose() async {
  let router = TopicAwareDictationRouter()
  let website = spokenNote("Luma-Rin website")
  let app = spokenNote("Luma-Rin app")
  let tie = await router.analyze(
    transcript: "For Lumarin I want to sort the diagrams", candidates: [website, app], inboxID: nil
  )
  #expect(tie.decision != .resolved(website.destination.noteID))
  #expect(tie.decision != .resolved(app.destination.noteID))
  let math101 = spokenNote("Math 101")
  let math102 = spokenNote("Math 102")
  let digits = await router.analyze(
    transcript: "For math 103 I need to review the proofs", candidates: [math101, math102], inboxID: nil
  )
  #expect(digits.decision != .resolved(math101.destination.noteID))
  #expect(digits.decision != .resolved(math102.destination.noteID))
  let projectA = spokenNote("Project A")
  let projectB = spokenNote("Project B")
  let letter = await router.analyze(
    transcript: "For project c I need to send the invoice", candidates: [projectA, projectB], inboxID: nil
  )
  #expect(letter.decision != .resolved(projectA.destination.noteID))
  #expect(letter.decision != .resolved(projectB.destination.noteID))
}

@Test func aSpokenAsideLikeYouCouldSayDoesNotCountAsARestart() async {
  let orchard = spokenNote("Orchard")
  let school = spokenNote("School")
  let router = TopicAwareDictationRouter()
  for text in [
    "For Orchard I want to start working upon a more compact seed cabinet along with a more specific and more I guess you could say not very like like detailed watering routine, like for example weekly checks, is on the wall.",
    "For Orchard I want a better routine, for example weekly checks",
    "For Orchard I want a better routine, for instance weekly checks",
    "For Orchard I want a better routine, for now just weekly checks",
  ] {
    let result = await router.analyze(transcript: text, candidates: [orchard, school], inboxID: nil)
    #expect(result.decision == .resolved(orchard.destination.noteID), "\(text)")
  }
}

@Test func looseTitleMatchingNeverFilesOnASharedWordAlone() async {
  let router = TopicAwareDictationRouter()
  let libraries: [([String], [String])] = [
    (["Math homework", "School"], ["For chemistry homework I need to finish the lab write up"]),
    (["Dad's birthday", "School"], ["For Mom's birthday I need to buy flowers", "For mom birthday I need a card"]),
    (["Work", "Work ideas", "School"], ["For work trip I need to book a hotel"]),
    (["Goal", "Goals", "School"], ["For goal setting I want a template"]),
    (["Fleck Ideas", "School"], ["For Fleck bugs I need to file an issue"]),
    (["Luma-Rin website", "School"], ["For Lumarin restaurant I need to book a table", "For Lumarin portfolio I want a gallery"]),
    (["Travel", "School"], ["For travel insurance I need to compare quotes"]),
    (["Project", "School"], ["For the satellite project I need a dish"]),
    (["Ideas", "School"], ["For gift ideas I need a list for mom"]),
    (["Project plan", "School"], ["For projects I need a dish"]),
    (["Goods", "Sales", "Fun stuff", "School"], ["For good I want to quit sugar", "For sale I need to list the bike"]),
    (["Notes", "School"], ["For the keynote I need to write slides", "For footnotes I need to check the style guide"]),
    (["Things", "Parts", "Changes", "Records", "Times", "School"], [
      "For one thing I need to leave early", "For the most part I like the plan", "For a change I want to cook",
      "For the record I did send the email", "About time I booked the dentist", "For a long time I wanted a dog",
    ]),
  ]
  for (titles, texts) in libraries {
    let notes = titles.map(spokenNote)
    for text in texts {
      let result = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
      for note in notes where note.destination.title != "School" {
        #expect(result.decision != .resolved(note.destination.noteID), "\(text) -> \(note.destination.title)")
      }
    }
  }
}


@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func anUnframedTitleUsedAsTheSubjectDoesNotFile(policy: TopicSegmentationPolicy) async {
  let inbox = spokenNote("Inbox")
  let router = TopicAwareDictationRouter(segmentation: policy)
  for (title, body, text) in [
    ("Morning Pages", "journaling prompts and reflection exercises", "My morning pages are under the sofa."),
    ("🧳 Travel Plans", "hotel reservations and itinerary", "The travel plans blew off the kitchen counter."),
    ("Studio Notes", "microphone calibration and recording levels", "Studio notes fell into the recycling bin."),
  ] {
    let note = DictationRoutingCandidate(
      destination: .init(noteID: UUID(), title: title), semanticContext: body, contentRevision: 1)
    let result = await router.analyze(
      transcript: text, candidates: [note, inbox], inboxID: inbox.destination.noteID)
    switch result.decision {
    case .inbox, .ambiguous: break
    case .resolved(let id): #expect(id == inbox.destination.noteID, "\(text)")
    case .filing: Issue.record("Unexpected filing plan: \(text)")
    }
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func titleFramedCapturesFileOnlyWhenTheTitleIsUnambiguous(policy: TopicSegmentationPolicy) async {
  let router = TopicAwareDictationRouter(segmentation: policy)
  let garden = spokenNote("Garden")
  let gardenSpring = spokenNote("Garden - spring planting")
  let gear = spokenNote("Gear")
  let taxes = spokenNote("Taxes")
  let groceries = spokenNote("Groceries")
  let inbox = spokenNote("Inbox")
  let id = inbox.destination.noteID
  for (text, notes, target) in [
    ("garden, the tomatoes need staking", [garden, gear, inbox], garden),
    ("estimated payment due january fifteenth, taxes", [taxes, gear, inbox], taxes),
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: id)
    #expect(result.decision == .resolved(target.destination.noteID), "\(text): \(result.decision)")
  }
  for (text, notes) in [
    ("garden, the tomatoes need staking", [garden, gardenSpring, inbox]),
    ("garden, buy more groceries for the week", [garden, groceries, inbox]),
    ("taxes, the garden hose is leaking", [taxes, garden, inbox]),
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: id)
    #expect(result.decision != .resolved(garden.destination.noteID) && result.decision != .resolved(taxes.destination.noteID),
      "\(text): \(result.decision)")
  }
}

@Test(arguments: [TopicSegmentationPolicy.legacy, .evidenceBounded])
func titleFramedCapturesHoldWhenTheRestNamesAnotherNoteOrThought(policy: TopicSegmentationPolicy) async {
  let router = TopicAwareDictationRouter(segmentation: policy)
  let garden = spokenNote("Garden")
  let gym = spokenNote("Gym")
  let work = spokenNote("Work")
  let website = spokenNote("Website")
  let taxes = spokenNote("Taxes")
  let tax = spokenNote("Tax")
  let taxes2026 = spokenNote("Taxes 2026")
  let dad = spokenNote("Dad")
  let inbox = spokenNote("Inbox")
  let id = inbox.destination.noteID
  for (text, notes, wrong) in [
    ("garden, renew the gym membership before friday", [garden, gym, inbox], garden),
    ("gym, renew the membership, garden", [garden, gym, inbox], gym),
    ("garden, put this in the gym note", [garden, gym, inbox], garden),
    ("garden, move this to work", [garden, work, inbox], garden),
    ("garden, update the website photos", [garden, website, inbox], garden),
    ("garden, find the receipts for the tax return", [garden, taxes, inbox], garden),
    ("tax, the quarterly payment is due", [tax, taxes2026, inbox], tax),
    ("garden, stake the tomatoes; also renew my passport", [garden, taxes, inbox], garden),
    ("garden, stake the tomatoes, by the way call the dentist", [garden, taxes, inbox], garden),
    ("garden, sorry, taxes are due friday", [garden, taxes, inbox], garden),
    ("garden, ask the AI tool to draft the bed layout", [garden, spokenNote("AI"), inbox], garden),
    ("garden, this goes in my inbox", [garden, inbox], garden),
    ("hey Dad, send me the photos tonight", [dad, garden, inbox], dad),
    ("send me the photos tonight, thanks so much, Dad", [dad, garden, inbox], dad),
    ("send me the photos tonight, thanks, Dad", [dad, garden, inbox], dad),
  ] {
    let result = await router.analyze(transcript: text, candidates: notes, inboxID: id)
    #expect(result.decision != .resolved(wrong.destination.noteID), "\(text): \(result.decision)")
  }
}

@Test func titleFramedCapturesStillFileWhenAnotherTitleOnlyContainsACommonSubstring() async {
  let router = TopicAwareDictationRouter(segmentation: .evidenceBounded)
  let garden = spokenNote("Garden")
  let meeting = spokenNote("Meeting notes")
  let inbox = spokenNote("Inbox")
  let result = await router.analyze(
    transcript: "garden, do not water the tomatoes today", candidates: [garden, meeting, inbox], inboxID: inbox.destination.noteID)
  #expect(result.decision == .resolved(garden.destination.noteID), "\(result.decision)")
}

@Test(arguments: [false, true])
func qualifiedForCueDoesNotFileToTheShorterSibling(reversed: Bool) async throws {
  let kitchen = spokenNote("Kitchen")
  let equipment = spokenNote("Kitchen - Equipment")
  let supplies = spokenNote("Kitchen — Supplies")
  let seasonal = spokenNote("Kitchen: Seasonal Menu")
  let moreSpecific = spokenNote("Kitchen - Seasonal Menu Draft")
  let notes = [kitchen, equipment, supplies, seasonal, moreSpecific]
  let candidates = reversed ? Array(notes.reversed()) : notes
  let router = TopicAwareDictationRouter()
  for text in [
    "For the Kitchen, the equipment one, I need to check the mixer.",
    "For the Kitchen, the equipment one I need to check the mixer.",
  ] {
    let resolved = await router.route(transcript: text, candidates: candidates, inboxID: nil)
    #expect(resolved == .resolved(equipment.destination.noteID), "\(text)")
  }
  let suppliesText = "For Kitchen, the supplies one, I need to count the filters."
  #expect(await router.route(transcript: suppliesText, candidates: candidates, inboxID: nil)
    == .resolved(supplies.destination.noteID))
  let singleColonSibling = [kitchen, seasonal]
  let menuText = "For Kitchen, the seasonal menu one, I need to add a soup."
  #expect(await router.route(transcript: menuText, candidates: singleColonSibling, inboxID: nil)
    == .resolved(seasonal.destination.noteID))
  #expect(await router.route(transcript: menuText, candidates: candidates, inboxID: nil)
    == .resolved(seasonal.destination.noteID))

  let unqualified = "For Kitchen, I need to check the mixer."
  #expect(await router.route(transcript: unqualified, candidates: candidates, inboxID: nil)
    == .resolved(kitchen.destination.noteID))
  for held in [
    "For Kitchen, the baking one, I need to check the mixer.",
    "For Kitchen, the seasonal one, I need to check the mixer.",
    "For Kitchen, the equipment or supplies one, I need to check the mixer.",
  ] {
    #expect(
      await router.route(transcript: held, candidates: candidates, inboxID: nil) == .ambiguous([]),
      "\(held)"
    )
    #expect(SpokenTopicRouting(held, candidates: candidates).unresolvedForCueShortlist() == nil)
  }
  let incidental = "For Kitchen, I need to replace the supplies tomorrow."
  #expect(await router.route(transcript: incidental, candidates: candidates, inboxID: nil)
    == .resolved(kitchen.destination.noteID))
  let unique = "For Kitchen, I need to check the mixer."
  #expect(
    await router.route(
      transcript: unique, candidates: [kitchen, spokenNote("Kitchen Tools")], inboxID: nil
    )
      == .resolved(kitchen.destination.noteID)
  )
}

@Test(arguments: ["side", "part", "version", "one", "half"])
func qualifiedForCueResolvesDecoratedSiblingTitles(marker: String) async {
  let parent = spokenNote("🛶 Boathouse🌊")
  let target = spokenNote("✦ Boathouse🌊 — Rigging ⚓️")
  let other = spokenNote("Boathouse - Mooring")
  let router = TopicAwareDictationRouter()
  for text in [
    "For the Boathouse, the rigging \(marker), I need to check the pulleys.",
    "For the Boathouse, the rigging \(marker) I need to check the pulleys.",
  ] {
    #expect(await router.route(transcript: text, candidates: [other, target, parent], inboxID: nil)
      == .resolved(target.destination.noteID), "\(text)")
  }
}

@Test func qualifiedForCueHoldsAmbiguousDecoratedSiblings() async {
  let parent = spokenNote("Workshop ✦")
  let target = spokenNote("Workshop - Electrical 🔧")
  let duplicate = spokenNote("⚡️ Workshop: Electrical")
  let longer = spokenNote("Workshop — Electrical Inspection")
  let otherLonger = spokenNote("Workshop — Electrical Maintenance")
  let text = "For Workshop, the electrical side, I need to check the panel."
  let router = TopicAwareDictationRouter()
  for notes in [[target, parent, duplicate], [longer, parent, otherLonger]] {
    #expect(await router.route(transcript: text, candidates: notes, inboxID: nil) == .ambiguous([]), "\(text)")
    #expect(SpokenTopicRouting(text, candidates: notes).unresolvedForCueShortlist() == nil, "\(text)")
  }
  #expect(await router.route(transcript: text, candidates: [longer, parent, target], inboxID: nil)
    == .resolved(target.destination.noteID))
  let notes = [parent, target]
  let noQualifier = "For Workshop, I need to reset the timer."
  #expect(await router.route(transcript: noQualifier, candidates: notes, inboxID: nil)
    == .resolved(parent.destination.noteID))
  let noPayload = "For Workshop, the electrical side."
  #expect(await router.route(transcript: noPayload, candidates: notes, inboxID: nil) == .ambiguous([]))
}

@Test func exactForCueNamesWinOverPartialSiblingMatches() async {
  let parent = spokenNote("BAT")
  let study = spokenNote("BAT - Study")
  let draft = spokenNote("BAT - Study Draft")
  let router = TopicAwareDictationRouter()
  let notes = [draft, parent, study]
  for (text, target) in [
    ("For BAT, I need to practice the vocabulary.", parent),
    ("For BAT - Study, I need to practice the vocabulary.", study),
    ("For BAT — Study I need to practice the vocabulary.", study),
    ("For BAT Study, I need to practice the vocabulary.", study),
    ("For BAT - Study Draft, I need to practice the vocabulary.", draft),
  ] {
    #expect(await router.route(transcript: text, candidates: notes, inboxID: nil)
      == .resolved(target.destination.noteID), "\(text)")
  }
  let qualified = "For BAT, the study one, I need to practice the vocabulary."
  #expect(await router.route(transcript: qualified, candidates: notes, inboxID: nil)
    == .resolved(study.destination.noteID))
}

@Test func exactForCueAcceptsASingleQuestionPayload() async {
  let reports = spokenNote("Reports")
  let reportsArchive = spokenNote("Reports - Archive")
  let result = await TopicAwareDictationRouter().route(
    transcript: "For Reports, can you send the draft?",
    candidates: [reports, reportsArchive], inboxID: nil)
  #expect(result == .resolved(reports.destination.noteID))
}

@Test func exactForCueDoesNotConsumeAPayloadVerbAsASiblingTitle() async {
  let router = TopicAwareDictationRouter()
  for (parent, child, text) in [
    ("Garden", "Garden - Water", "For Garden: water the tomatoes."),
    ("BAT", "BAT - Study", "For BAT — study the vocabulary tomorrow."),
    ("Garden", "Garden - Water", "For Garden: water, fertilize, and weed."),
    ("Garden", "Garden - Water", "For Garden - water, fertilize, and weed."),
    ("BAT", "BAT - Study", "For BAT: study, then review the essay."),
  ] {
    let notes = [spokenNote(parent), spokenNote(child)]
    #expect(await router.route(transcript: text, candidates: notes, inboxID: nil) == .ambiguous([]), "\(text)")
    #expect(SpokenTopicRouting(text, candidates: notes).unresolvedForCueShortlist() == nil, "\(text)")
  }
}

@Test func exactForCuePrefersTheLiteralTitleOverADecoratedTwin() async {
  let plain = spokenNote("Boathouse")
  let decorated = spokenNote("🛶 Boathouse")
  let result = await TopicAwareDictationRouter().route(
    transcript: "For Boathouse, I need to inspect the dock.",
    candidates: [decorated, plain], inboxID: nil)
  #expect(result == .resolved(plain.destination.noteID))
}

@Test func aSemanticTitleSymbolDoesNotCreateAnUnspokenSiblingFamily() async {
  let parent = spokenNote("Module")
  let other = spokenNote("Module+ - Runtime")
  let result = await TopicAwareDictationRouter().route(
    transcript: "For Module, I need to check the flags.", candidates: [parent, other], inboxID: nil)
  #expect(result == .resolved(parent.destination.noteID))
}

private func shortlistNote(_ title: String, body: String = "") -> DictationRoutingCandidate {
  .init(destination: .init(noteID: UUID(), title: title), semanticContext: body, contentRevision: 1)
}

@Test func unresolvedForCueKeepsADeterministicSiblingShortlistForReview() async {
  let prep = shortlistNote("BAT Prep", body: "Inspect the soldering diagrams")
  let study = shortlistNote("BAT Study", body: "Reserve the timed bench slot")
  let router = TopicAwareDictationRouter()
  let analysis = await router.analyze(transcript: "For the BAT", candidates: [prep, study], inboxID: nil)
  #expect(analysis.abstention == .contested)
  #expect(analysis.decision == .inbox)
  #expect(analysis.modelCalls == 0)
  #expect(analysis.suggestedChoices.map(\.destination.noteID) == [prep.destination.noteID, study.destination.noteID])
  #expect(analysis.suggestedChoices.map(\.contextHint) == [
    DictationRoutingChoice.boundedContextHint(from: prep.semanticContext),
    DictationRoutingChoice.boundedContextHint(from: study.semanticContext),
  ])
  #expect(analysis.suggestedChoices.allSatisfy { $0.contextHint.count <= 160 })

  let reversed = await router.analyze(transcript: "For the BAT", candidates: [study, prep], inboxID: nil)
  #expect(reversed.abstention == .contested)
  #expect(reversed.suggestedChoices == analysis.suggestedChoices)

  let routed = await router.route(transcript: "For the BAT", candidates: [prep, study], inboxID: nil)
  #expect(routed == .ambiguous(analysis.suggestedChoices))
}

@Test func unresolvedForCueOrdersASameScoreShortlistByTitleWhateverTheCandidateOrder() async {
  let annual = shortlistNote("Annual Report")
  let weekly = shortlistNote("Weekly Report")
  for notes in [[weekly, annual], [annual, weekly]] {
    let analysis = await TopicAwareDictationRouter().analyze(
      transcript: "For the report", candidates: notes, inboxID: nil
    )
    #expect(analysis.abstention == .contested)
    #expect(analysis.suggestedChoices.map(\.destination.noteID) == [annual.destination.noteID, weekly.destination.noteID])
  }
}

@Test func unresolvedForCueUsesOnlyTheTitleForEligibilityAndPreservesThePayload() async {
  let prep = shortlistNote("BAT Prep")
  let study = shortlistNote("BAT Study")
  let candidates = [prep, study]
  let transcript = "For the BAT, I need to reserve a timed bench slot."
  let shortlist = SpokenTopicRouting(transcript, candidates: candidates).unresolvedForCueShortlist()
  #expect(shortlist?.hasPayload == true)
  let analysis = await TopicAwareDictationRouter().analyze(
    transcript: transcript, candidates: candidates, inboxID: nil
  )
  #expect(analysis.decision == .inbox)
  #expect(analysis.suggestedChoices.map(\.destination.noteID) == [prep.destination.noteID, study.destination.noteID])

  let unknown = SpokenTopicRouting(
    "For the dentist, I must reschedule around the BAT.", candidates: candidates
  ).unresolvedForCueShortlist()
  #expect(unknown == nil)
}

@Test func unresolvedForCueKeepsNoShortlistWhenTheTitleIsUnknown() async {
  let prep = shortlistNote("BAT Prep")
  let study = shortlistNote("BAT Study")
  let inbox = shortlistNote("Inbox")
  let router = TopicAwareDictationRouter()
  let analysis = await router.analyze(
    transcript: "For the zebra", candidates: [prep, study, inbox], inboxID: inbox.destination.noteID
  )
  #expect(analysis.abstention == .contested)
  #expect(analysis.decision == .inbox)
  #expect(analysis.suggestedChoices.isEmpty)
  #expect(await router.route(transcript: "For the zebra", candidates: [prep, study, inbox],
    inboxID: inbox.destination.noteID) == .ambiguous([]))
}

@Test func unresolvedForCueKeepsNoShortlistWhenTheCaptureIsNegated() async {
  let prep = shortlistNote("BAT Prep")
  let study = shortlistNote("BAT Study")
  let analysis = await TopicAwareDictationRouter().analyze(
    transcript: "For the BAT, no", candidates: [prep, study], inboxID: nil
  )
  #expect(analysis.abstention == .contested)
  #expect(analysis.decision == .inbox)
  #expect(analysis.suggestedChoices.isEmpty)
}

@Test func unresolvedForCueKeepsNoShortlistForSeveralCuesOrSplitThoughts() async {
  let prep = shortlistNote("BAT Prep")
  let study = shortlistNote("BAT Study")
  let act = shortlistNote("ACT Prep")
  let router = TopicAwareDictationRouter()
  for (text, notes) in [
    ("For the BAT and for the ACT", [prep, study, act]),
    ("For the BAT. I need two hundred fifty.", [prep, study]),
  ] {
    let analysis = await router.analyze(transcript: text, candidates: notes, inboxID: nil)
    #expect(analysis.abstention == .contested, "\(text)")
    #expect(analysis.decision == .inbox, "\(text)")
    #expect(analysis.suggestedChoices.isEmpty, "\(text)")
  }
}

@Test func unresolvedForCueKeepsTheShortlistForAPositiveForCueWithAPayload() async {
  let prep = shortlistNote("BAT Prep")
  let study = shortlistNote("BAT Study")
  let transcript = "For the BAT, I need to reserve a timed bench slot."
  let shortlist = SpokenTopicRouting(transcript, candidates: [prep, study]).unresolvedForCueShortlist()
  #expect(shortlist?.hasPayload == true)
  #expect(shortlist?.noteIDs == [prep.destination.noteID, study.destination.noteID])
  let analysis = await TopicAwareDictationRouter().analyze(
    transcript: transcript, candidates: [prep, study], inboxID: nil
  )
  #expect(analysis.decision == .inbox)
  #expect(analysis.modelCalls == 0)
  #expect(analysis.suggestedChoices.map(\.destination.noteID) == [prep.destination.noteID, study.destination.noteID])
  let plain = SpokenTopicRouting("For the BAT", candidates: [prep, study]).unresolvedForCueShortlist()
  #expect(plain?.hasPayload == false)
}

@Test func unresolvedForCueKeepsNoShortlistForACompetingDirectiveInsideThePayload() async {
  let prep = shortlistNote("BAT Prep")
  let study = shortlistNote("BAT Study")
  let router = TopicAwareDictationRouter()
  for text in [
    "For the BAT, file this in BAT Study.",
    "For the BAT, file this in the study plan.",
  ] {
    #expect(SpokenTopicRouting(text, candidates: [prep, study]).unresolvedForCueShortlist() == nil, "\(text)")
    let analysis = await router.analyze(transcript: text, candidates: [prep, study], inboxID: nil)
    #expect(analysis.decision == .inbox, "\(text)")
    #expect(analysis.suggestedChoices.isEmpty, "\(text)")
  }
}

@Test func unresolvedForCueKeepsNoShortlistWhenPlausibleTitlesRepeat() async {
  let first = shortlistNote("BAT Prep")
  let second = shortlistNote("bat prep")
  let analysis = await TopicAwareDictationRouter().analyze(
    transcript: "For the BAT", candidates: [first, second], inboxID: nil
  )
  #expect(analysis.abstention == .contested)
  #expect(analysis.decision == .inbox)
  #expect(analysis.suggestedChoices.isEmpty)
}

@Test func unresolvedForCueKeepsNoShortlistWhenMoreThanFourNotesArePlausible() async {
  let notes = ["Report A", "Report B", "Report C", "Report D", "Report E"].map { shortlistNote($0) }
  let analysis = await TopicAwareDictationRouter().analyze(
    transcript: "For the report", candidates: notes, inboxID: nil
  )
  #expect(analysis.abstention == .contested)
  #expect(analysis.decision == .inbox)
  #expect(analysis.suggestedChoices.isEmpty)
}
