import Testing

@testable import FleckApp

@Suite struct NoteCleanupVerifierTests {
  private let verifier = NoteCleanupVerifier()

  @Test(arguments: NoteCleanupEvalSet.cases.map(\.name))
  func everyGoldTargetPassesTheVerifier(_ name: String) throws {
    let item = try #require(NoteCleanupEvalSet.cases.first { $0.name == name })
    #expect(verifier.verify(raw: item.raw, cleaned: item.target) == nil)
  }

  @Test(arguments: NoteCleanupEvalSet.cases.map(\.name))
  func inventedFactsAreRejected(_ name: String) throws {
    let item = try #require(NoteCleanupEvalSet.cases.first { $0.name == name })
    let result = verifier.verify(raw: item.raw, cleaned: item.target + " Due by Friday 9.")
    #expect(result != nil)
  }

  @Test(arguments: NoteCleanupEvalSet.cases.map(\.name))
  func tooManyNewWordsAreRejected(_ name: String) throws {
    let item = try #require(NoteCleanupEvalSet.cases.first { $0.name == name })
    let padded = item.target + " Remember excellent strategic wonderful priorities carefully"
    #expect(verifier.verify(raw: item.raw, cleaned: padded) != nil)
  }

  @Test func aDroppedDateOrNameIsRejected() {
    let raw = "call Priya tomorrow about the invoice"
    #expect(verifier.verify(raw: raw, cleaned: "Call about the invoice.") == .droppedFact)
  }

  @Test func aFlippedNegationIsRejected() {
    let raw = "do not send the report to Marcus"
    #expect(verifier.verify(raw: raw, cleaned: "Send the report to Marcus.") == .droppedFact
      || verifier.verify(raw: raw, cleaned: "Send the report to Marcus.") == .negationChanged)
    #expect(verifier.verify(raw: "please send the report to Marcus", cleaned: "Not send the report to Marcus.") == .negationChanged)
  }

  @Test func theOutputCannotBeLongerThanTheRaw() {
    #expect(verifier.verify(raw: "buy milk", cleaned: "Buy milk and buy more milk today.") == .longerThanRaw)
  }

  @Test func protectedFormsMustSurvive() {
    #expect(verifier.verify(raw: "email Fleck team", cleaned: "Email the team.", protectedForms: ["Fleck"]) == .protectedFormChanged)
  }

  @Test func emptyOutputIsRejected() {
    #expect(verifier.verify(raw: "buy milk", cleaned: "  ") == .empty)
  }

  @Test func dontForgetIsNotANegation() {
    let raw = "oh and don't forget it's Sam's birthday on Saturday so we need to get a gift"
    #expect(verifier.verify(raw: raw, cleaned: "Don't forget Sam's birthday on Saturday; get a gift.") == nil)
  }

  @Test func aReplacedTaskIsRejectedByContentCoverage() {
    let raw = "I wanna go to the gym more like four times a week you know and actually stick to it"
    #expect(verifier.verify(raw: raw, cleaned: "Run four times a week.") != nil)
  }

  @Test(arguments: [
    ("pick up the dry cleaning on Monday and call the bank and buy milk", "Pick up the dry cleaning on Monday and call the bank."),
    ("don't email Jordan and never call Sam", "Don't email Jordan. Call Sam."),
    ("email Jordan but don't call Sam", "Don't email Jordan. Call Sam."),
    ("you shouldn't sign the contract", "Sign the contract."),
    ("I haven't paid the rent", "I paid the rent."),
    ("call the clinic at three fifteen", "Call the clinic at three."),
    ("buy sixty eggs", "Buy eggs."),
    ("take the pill twice a day", "Take the pill once a day."),
    ("call mom at 7 pm", "Call mom at 7 am."),
    ("move the meeting from 3 to 5", "Move the meeting from 5 to 3."),
    ("call sam and jordan about the rent", "Call Sam about the rent."),
    ("Sam needs the keys. Jordan has the car and the gas card", "Sam needs the keys and the gas card."),
    ("I actually need to call Sam and Jordan", "Call Sam."),
    ("call the dentist tomorrow morning", "Call the dentist tomorrow morning. Water the ferns."),
    ("call Sam", "**Call** Sam"),
    ("send the deck to Karen and remind me to get the concert tickets","Send the deck to Karen."),
    ("call the bank about the mortgage payment and uh buy milk","Call the bank about the mortgage payment."),
    ("don't call Sam about the lease call Jordan instead","Call Sam about the lease. Don't call Jordan instead."),
    ("invite everyone except Jordan","Invite everyone and Jordan."),
    ("stop drinking coffee","Start drinking coffee."),
    ("skip the gym","Go to the gym."),
    ("Sam gets Monday and Jordan gets Friday","Jordan gets Monday and Sam gets Friday."),
    ("call mom at 7 p.m.","Call mom at 7 a.m."),
    ("pay 40 dollars","Pay 40 euros."),
    ("pay $40","Pay €40."),
    ("it is minus 5 degrees","It is 5 degrees."),
    ("run 5 miles","Run 5 kilometers."),
    ("I mean it's really important to call Sam and Jordan","It's important to call Sam."),
    ("call Sam","- Call Sam"),
    ("call sam and jordan about the rent","Call Sam about the rent."),
    ("Sam is at 3. Jordan is at 5", "Jordan is at 3. Sam is at 5."),
    ("Priya owns the budget. Marcus owns the timeline", "Marcus owns the budget. Priya owns the timeline."),
    ("don't pay the rent pay the bill on Friday", "Pay the rent. Don't pay the bill on Friday."),
    ("don't buy the red one buy the blue one", "Buy the red one. Don't buy the blue one."),
    ("don't water the ferns water the cactus", "Water the ferns. Don't water the cactus."),
    ("take 200 milligrams of ibuprofen with food after dinner tonight", "Take 200 grams of ibuprofen with food after dinner tonight."),
    ("add 2 cups of flour and 3 tablespoons of salt", "Add 2 tablespoons of flour and 3 cups of salt."),
    ("follow up with Dana next Tuesday about the pricing contract renewal", "Follow up with Dana this Tuesday about the pricing contract renewal."),
    ("call mom at seven in the evening about the dinner reservation for Saturday night", "Call mom at seven in the morning about the dinner reservation for Saturday night."),
    ("buy milk and eggs and bread and wash the car and pick up the kids from school on Friday", "Buy milk, eggs and bread and pick up the kids from school on Friday."),
    ("so tomorrow I need to finish the quarterly report and renew my passport and then pick up the dry cleaning before noon", "Tomorrow: finish the quarterly report, then pick up the dry cleaning before noon."),
    ("call Sam and Jordan and make that reservation for Friday", "Call Sam and make that reservation for Friday."),
    ("buy milk and no waiting for the bus call the bank", "Buy milk and call the bank."),
    ("call the bank and scratch that lottery ticket", "Call the bank."),
    ("email Karen and print three copies and call the bank sorry", "Email Karen and print three copies."),
    ("idea for the newsletter basically we should do a monthly roundup like of the best notes and uh also maybe a short interview with a user", "Do a monthly roundup of the best notes and a short interview with a user."),
    ("so um I need to like buy milk and uh buy batteries and also buy a birthday card and yeah", "Buy milk and a birthday card."),
    ("okay so basically I need to email the landlord about the leak and like the broken heater and uh the parking spot", "Email the landlord about the leak and the parking spot."),
    ("um so I wanna like clean the garage and uh fix the fence and also basically paint the shed and yeah the mailbox too", "Clean the garage, fix the fence and paint the shed."),
    ("so um maybe buy bread uh only if we're out of bread and like also get coffee beans yeah", "Buy bread and get coffee beans."),
    ("um so I need to like buy a couple of batteries and uh some tape for the boxes yeah", "Buy several batteries and some tape for the boxes."),
    ("so um basically the report is due at the end of the month and uh I haven't started yet", "The report is due at the start of the month and I haven't started yet."),
    ("um so I should like leave early on Friday and uh pick up the kids from school yeah", "Leave late on Friday and pick up the kids from school."),
    ("so um basically push the review later in the week and uh tell the team about it yeah", "Push the review earlier in the week and tell the team about it."),
    ("um so the API migration is like mostly done and uh we just need to finish the auth part", "The API migration is done and we need to finish the auth part."),
    ("so um I only have like a few hours tomorrow so uh keep the meeting short yeah", "I have many hours tomorrow so keep the meeting short."),
    ("so um I wanna like start studying for the biology final and uh review the notes every night yeah", "Start studying for the biology final with a private tutor and review the notes every night."),
    ("um so basically I need to like finish the essay draft and uh send it to my professor yeah", "Finish the essay draft at the library and send it to my professor."),
    ("so um I wanna like cancel the gym membership and uh switch to running outside yeah", "Cancel the gym membership because it is expensive and switch to running outside."),
    ("um so basically I need to like fix the leaking sink in the kitchen and uh buy new towels yeah", "Ask the plumber to fix the leaking sink in the kitchen and buy new towels."),
    ("um so basically the interview went like pretty well and uh I should send a thank you note", "The interview went well, they offered the job, and I should send a thank you note."),
    ("um so basically we could like order pizza or uh cook pasta tonight you know", "Order pizza and cook pasta tonight."),
    ("so um I need to like finish the quarterly report and uh send it out and also update the budget spreadsheet yeah", "Finish the quarterly report with my manager downtown, send it out and update the budget spreadsheet."),
    ("For the BAT I wanna start preparing for the June BAT and essentially and essentially I just wanna like get especially soldering and wiring and testing down like consistently throughout like this span of time and yeah", "Start preparing for the June BAT because a motor failed, especially soldering, wiring and testing, consistently."),
    ("so um I wanna like cancel the gym membership and uh switch to running outside in the mornings and also stretch after every run and maybe do yoga on weekends you know", "Cancel the gym membership since prices doubled recently, switch to running outside in the mornings, stretch after every run and do yoga on weekends."),
    ("okay so um I need to like clean the kitchen and uh do the laundry and also take out the trash and um water the plants and vacuum the living room tonight yeah", "Clean the kitchen, do the laundry, take out the trash, water the plants, vacuum the living room and mop bathroom floors tonight."),
    ("um so basically I need to like call the bank and uh the dentist yeah", "Call the bank and the dentist urgently."),
    ("um so like basically buy the shoes and uh the jacket yeah you know", "Buy the cheap shoes and the jacket."),
    ("um so like basically I need to buy the shoes and uh the jacket and also some socks yeah you know", "Buy the cheap shoes quickly and the jacket and some socks."),
    ("um so like basically book the hotel for the trip uh in Lisbon yeah you know", "Book the expensive hotel for the trip in Lisbon."),
    ("um so like basically I need to buy a new jacket uh for the winter yeah you know", "Buy a red jacket for the winter."),
    ("um so like basically email the landlord about the leak uh yeah you know", "Email the landlord about the urgent leak."),
    ("um so like basically get a small gift for Sam uh yeah you know", "Get a gift for Sam."),
    ("um so like basically order the gluten free pizza uh for Friday yeah you know", "Order the pizza for Friday."),
    ("um so like I need to email the landlord about the leak uh also the parking spot yeah", "Email the landlord about the leak."),
  ])
  func unfaithfulRewritesAreRejected(_ pair: (String, String)) {
    #expect(verifier.verify(raw: pair.0, cleaned: pair.1) != nil)
  }

  @Test(arguments: [
    ("remember to buy milk and eggs on the way home tonight", "Buy milk and eggs on the way home tonight."),
    ("I feel like we should move the launch to June because the design is not done", "Move the launch to June because the design is not done."),
    ("call Sam no wait email Sam about the lease renewal tomorrow", "Email Sam about the lease renewal tomorrow."),
    ("I was wondering if we could reschedule the dentist appointment to next Thursday afternoon", "Reschedule the dentist appointment to next Thursday afternoon."),
  ])
  func naturalHedgeLeadsAndCorrectionsAreAccepted(_ pair: (String, String)) {
    #expect(verifier.verify(raw: pair.0, cleaned: pair.1) == nil)
  }

  @Test(arguments: [
    "Start preparing for the June BAT, with heavy emphasis on soldering with wiring and testing, consistently working on it throughout this span of time.",
    "Start preparing for the June BAT, focusing on soldering, wiring, and testing consistently.",
  ])
  func ramblingInputAllowsAConciseRewrite(_ cleaned: String) {
    let raw = "For the BAT I wanna start preparing for the June BAT and essentially and essentially I just wanna like get especially soldering and wiring and testing down like consistently throughout like this span of time and yeah"
    #expect(verifier.verify(raw: raw, cleaned: cleaned) == nil)
  }

  @Test func ramblingInputStillRejectsInventedWordsAndFacts() {
    let raw = "For the BAT I wanna start preparing for the June BAT and essentially and essentially I just wanna like get especially soldering and wiring and testing down like consistently throughout like this span of time and yeah"
    #expect(verifier.verify(raw: raw, cleaned: "Start preparing for the June BAT, with excellent strategic wonderful priorities for soldering, wiring and testing.") != nil)
    #expect(verifier.verify(raw: raw, cleaned: "Start preparing for the July BAT, focusing on soldering, wiring, and testing consistently.") != nil)
    #expect(verifier.verify(raw: raw, cleaned: "Start preparing for the June BAT with Priya, focusing on soldering, wiring, and testing.") != nil)
  }

  @Test func orSomethingIsNotADroppedAlternative() {
    #expect(verifier.verify(raw: "um so I need to like buy milk or something and uh call the bank yeah you know", cleaned: "Buy milk and call the bank.") == nil)
  }

  @Test func orFollowedBySoPrefixedWordKeepsScalarProtection() {
    #expect(verifier.verify(raw: "call Sam or Sophia about the lease", cleaned: "Call Sam and Sophia about the lease.") != nil)
    #expect(verifier.verify(raw: "email Dan or someone from legal", cleaned: "Email Dan and someone from legal.") != nil)
    #expect(verifier.verify(raw: "I need about five or so minutes", cleaned: "I need about five minutes.") == nil)
  }

  @Test func idiomRemovalRespectsHyphenAndApostropheBoundaries() {
    #expect(verifier.verify(raw: "buy the cheap brand or so-so brand of coffee", cleaned: "Buy the cheap brand and so-so brand of coffee.") != nil)
    #expect(verifier.verify(raw: "email Dana or so-called project lead", cleaned: "Email Dana and so-called project lead.") != nil)
    #expect(verifier.verify(raw: "there is no waiting list for the clinic on Monday", cleaned: "There is a waiting list for the clinic on Monday.") != nil)
    #expect(verifier.verify(raw: "no waitlist for the pottery class with Dana", cleaned: "Waitlist for the pottery class with Dana.") != nil)
  }

  @Test func literalIdiomWordsCannotFlipMeaningOrDropTasks() {
    #expect(verifier.verify(raw: "find a clinic with no wait times", cleaned: "Find a clinic with wait times.") != nil)
    #expect(verifier.verify(raw: "pick the gym with no wait list", cleaned: "Pick the gym with a wait list.") != nil)
    #expect(verifier.verify(raw: "pick red or something blue", cleaned: "Pick red and something blue.") != nil)
    #expect(verifier.verify(raw: "buy eggs or anything else cheap", cleaned: "Buy eggs and anything else cheap.") != nil)
    #expect(verifier.verify(raw: "tell the kids to behave to earn the reward", cleaned: "Tell the kids to earn the reward.") != nil)
    #expect(verifier.verify(raw: "fix the outlet's cover", cleaned: "Fix the cover.") != nil)
  }

  @Test func faithfulFrequencyMoveSpokenOrdinalAndColonCapitalAreAccepted() {
    #expect(verifier.verify(raw: "I want to practice Spanish every morning for like twenty minutes before work", cleaned: "Practice Spanish for twenty minutes every morning before work.") == nil)
    #expect(verifier.verify(raw: "notes from the call with Dana she said that the pricing is final and that we should uh follow up next Tuesday", cleaned: "Notes from the call with Dana: she said pricing is final, follow up next Tuesday.") == nil)
    #expect(verifier.verify(raw: "the trip to Lisbon is booked for the third of April and we're staying five nights", cleaned: "The trip to Lisbon is booked for April 3rd, and we’re staying five nights.") == nil)
  }

  @Test func movedFrequencyOrdinalAndColonCapitalStillRejectChanges() {
    #expect(verifier.verify(raw: "I want to practice Spanish every morning for like twenty minutes before work", cleaned: "Practice Spanish for twenty minutes every evening before work.") != nil)
    #expect(verifier.verify(raw: "gym every morning and then call mom every evening for an hour", cleaned: "Call mom every morning and gym every evening for an hour.") != nil)
    #expect(verifier.verify(raw: "notes from the call with Dana she said that the pricing is final and that we should uh follow up next Tuesday", cleaned: "Notes from the call with Dana: Priya says pricing is final, follow up next Tuesday.") != nil)
    #expect(verifier.verify(raw: "the trip to Lisbon is booked for the third of April and we're staying five nights", cleaned: "The trip to Lisbon is booked for April 4th, and we’re staying five nights.") != nil)
    #expect(verifier.verify(raw: "the trip to Lisbon is booked for the third of April and we're staying five nights", cleaned: "The trip to Lisbon is booked for May 3rd, and we’re staying five nights.") != nil)
  }

  @Test func capitalizedCommonWordsAndFrequencyMovesCannotSwapMeaning() {
    #expect(verifier.verify(raw: "ask rose to water the lily", cleaned: "Ask Lily to water the rose.") != nil)
    #expect(verifier.verify(raw: "email bill about the will", cleaned: "Email Will about the bill.") != nil)
    #expect(verifier.verify(raw: "notes from the call with Dana she said that the pricing is final and that we should mark it", cleaned: "Notes from the call with Dana: Mark said the pricing is final.") != nil)
    #expect(verifier.verify(raw: "call Sam every Monday and email Dana", cleaned: "Call Sam and email Dana every Monday.") != nil)
    #expect(verifier.verify(raw: "take the pill every morning and the vitamin at 9pm", cleaned: "Take the pill and the vitamin at 9pm every morning.") != nil)
  }

  @Test func theDestinationCueMayBeDroppedOnlyWhenTheNoteIsNamedByIt() {
    let raw = "For Orchard I want to start working upon a more compact seed cabinet."
    let cleaned = "Start working on a more compact seed cabinet."
    #expect(verifier.verify(raw: raw, cleaned: cleaned) != nil)
    #expect(verifier.verify(raw: raw, cleaned: cleaned, destinationTitle: "Orchard") == nil)
    #expect(verifier.verify(raw: raw, cleaned: cleaned, destinationTitle: "Garden") != nil)
    #expect(verifier.verify(raw: raw, cleaned: "Start working on a more compact seed cabinet for Orchard.", destinationTitle: "Orchard") == nil)
  }

  @Test func aSpokenCueMatchesAHyphenatedTitleAndKeepsEveryOtherName() {
    let raw = "For the Lumarin website I want to start working upon tidying everything up, essentially, adding actual readable diagrams and such."
    #expect(verifier.verify(raw: raw, cleaned: "Start working on tidying everything up and adding actual readable diagrams.", destinationTitle: "Luma-Rin website") == nil)
    #expect(verifier.verify(raw: raw, cleaned: "Start working on tidying everything up.", destinationTitle: "Luma-Rin website") != nil)
    let named = "For Fleck I gotta call Priya tomorrow about the invoice"
    #expect(verifier.verify(raw: named, cleaned: "Call Priya tomorrow about the invoice.", destinationTitle: "Fleck") == nil)
    #expect(verifier.verify(raw: named, cleaned: "Call tomorrow about the invoice.", destinationTitle: "Fleck") != nil)
  }

  @Test func theDestinationCueIsNotExemptWhenItIsPartOfTheSentence() {
    #expect(NoteCleanupVerifier.removingDestinationCue(from: "For Fleck team meeting notes", title: "Fleck") == nil)
    #expect(NoteCleanupVerifier.removingDestinationCue(from: "tell Maya about the Fleck beta", title: "Fleck") == nil)
    #expect(verifier.verify(raw: "tell Maya about the Fleck beta on Friday", cleaned: "Tell Maya about the beta on Friday.", destinationTitle: "Fleck") != nil)
    #expect(NoteCleanupVerifier.removingDestinationCue(from: "for Fleck, the pill stays visible", title: "Fleck") == "the pill stays visible")
    #expect(NoteCleanupVerifier.removingDestinationCue(from: "hey for the Lumarin website I want to polish", title: "Luma-Rin website") == "I want to polish")
  }

  @Test func theDestinationCueDoesNotLetAFlippedNegationThrough() {
    let raw = "For Fleck um do not remove the cleanup toggle until the new model is ready"
    #expect(verifier.verify(raw: raw, cleaned: "Remove the cleanup toggle until the new model is ready.", destinationTitle: "Fleck") != nil)
    #expect(verifier.verify(raw: raw, cleaned: "Do not remove the cleanup toggle until the new model is ready.", destinationTitle: "Fleck") == nil)
  }

  @Test func aTitleThatIsADateOrNumberIsNeverExemptAsACue() {
    #expect(NoteCleanupVerifier.removingDestinationCue(from: "On Friday I need to call Sam", title: "Friday") == nil)
    #expect(NoteCleanupVerifier.removingDestinationCue(from: "For Q3 I need to call Sam", title: "Q3") == nil)
    #expect(NoteCleanupVerifier.removingDestinationCue(from: "In 2027 we should hire two people", title: "2027") == nil)
    #expect(verifier.verify(raw: "For Friday I need to call Sam", cleaned: "Call Sam.", destinationTitle: "Friday") != nil)
  }

  @Test func onlyForAndInOpenADestinationCue() {
    #expect(NoteCleanupVerifier.removingDestinationCue(from: "To Maya I owe twenty dollars", title: "Maya") == nil)
    #expect(NoteCleanupVerifier.removingDestinationCue(from: "About Fleck I want to ship the beta", title: "Fleck") == nil)
    #expect(NoteCleanupVerifier.removingDestinationCue(from: "In Fleck I want to ship the beta", title: "Fleck") == "I want to ship the beta")
  }

  @Test func punctuationAroundTheOpeningClauseDoesNotHideIt() {
    #expect(NoteCleanupVerifier.removingDestinationCue(from: "For Fleck I, uh, want to ship the beta", title: "Fleck") == "I, uh, want to ship the beta")
  }

  @Test func aNameRightAfterTheCueIsStillProtected() {
    #expect(verifier.verify(raw: "For Fleck, Priya needs the invoice by Friday", cleaned: "Needs the invoice by Friday.", destinationTitle: "Fleck") != nil)
    #expect(verifier.verify(raw: "For Fleck, Priya needs the invoice by Friday", cleaned: "Priya needs the invoice by Friday.", destinationTitle: "Fleck") == nil)
  }

  @Test func suchIsFillerOnlyWhenItAddsNoFact() {
    #expect(verifier.verify(raw: "adding readable diagrams and such", cleaned: "Adding readable diagrams.") == nil)
    #expect(verifier.verify(raw: "there is no such deadline for the report", cleaned: "There is a deadline for the report.") != nil)
  }

  @Test func aFrequencyAdverbIsAcceptedOnlyWhenTheSpeakerSaidTheSamePhrase() {
    let raw = "I need to finish 8 wiring diagrams by June 9th so about 25 minutes every day"
    #expect(verifier.verify(raw: raw, cleaned: "Finish 8 wiring diagrams by June 9th, about 25 minutes daily.") == nil)
    #expect(verifier.verify(raw: raw, cleaned: "Finish 8 wiring diagrams by June 9th, about 25 minutes weekly.") != nil)
    #expect(verifier.verify(raw: "practice for about 25 minutes", cleaned: "Practice about 25 minutes daily.") != nil)
  }

  @Test func aTimePhraseTitleIsNeverTreatedAsADroppableCue() {
    for (raw, title) in [
      ("for this week I need to finish the deck", "This week"),
      ("for next week I need to finish the deck", "Next week"),
      ("in the morning I need to stretch", "Morning"),
      ("for the weekend I need to pack the car", "Weekend"),
    ] {
      #expect(NoteCleanupVerifier.removingDestinationCue(from: raw, title: title) == nil)
    }
    #expect(verifier.verify(raw: "for this week I need to finish the deck", cleaned: "Finish the deck.", destinationTitle: "This week") != nil)
  }

  @Test func aSpokenYearIsNeverTurnedIntoADay() {
    let raw = "my passport expires uh August twenty twenty-eight"
    #expect(verifier.verify(raw: raw, cleaned: "My passport expires August twenty-eight.") != nil)
    #expect(verifier.verify(raw: raw, cleaned: "My passport expires August twenty twenty-eight.") == nil)
  }

  @Test func aRepeatedTitleIsNotCollapsed() {
    let raw = "add Tomorrow and Tomorrow and Tomorrow to books"
    #expect(verifier.verify(raw: raw, cleaned: "Add Tomorrow to books.") != nil)
    #expect(verifier.verify(raw: raw, cleaned: "Add Tomorrow and Tomorrow and Tomorrow to books.") == nil)
  }

  @Test func aNumberWordEqualsItsDigits() {
    let raw = "need six bags of the high gluten and forty pounds of flour for the bakery"
    #expect(verifier.verify(raw: raw, cleaned: "Need six bags of high gluten and 40 pounds of flour for the bakery.") == nil)
  }

  @Test func droppedHedgesAndAttributionAreRejected() {
    #expect(verifier.verify(raw: "um maybe call Sam about the invoice tomorrow", cleaned: "Call Sam about the invoice tomorrow.") != nil)
    #expect(verifier.verify(raw: "someone asked about my notes app and I said it's just a notebook", cleaned: "Someone asked about my notes app. It's just a notebook.") != nil)
    #expect(verifier.verify(raw: "the app logged me out again so reset the password tonight", cleaned: "Log out the app. Reset the password tonight.") != nil)
  }

  @Test func strictModeRejectsADroppedApproximationOrAStaleCorrection() {
    var strict = verifier
    strict.strict = true
    let raw = "the lecture ran about twenty minutes and then the dentist is Monday no wait Tuesday at three for the checkup"
    #expect(strict.verify(raw: raw, cleaned: "The lecture ran twenty minutes. The dentist is Tuesday at three for the checkup.") != nil)
    #expect(strict.verify(raw: raw, cleaned: "The lecture ran about twenty minutes. The dentist is Monday, Tuesday at three for the checkup.") != nil)
    #expect(strict.verify(raw: raw, cleaned: "The lecture ran about twenty minutes. The dentist is Tuesday at three for the checkup.") == nil)
  }

  @Test func exactContentModeRejectsAnyDroppedContentWord() {
    var exact = verifier
    exact.strict = true
    exact.exactContent = true
    let raw = "carry-on only this time so um liquids under three point four ounces and just two pairs of shoes"
    #expect(exact.verify(raw: raw, cleaned: "Carry-on only this time. Liquids under three point four ounces. Two pairs of shoes.") != nil)
    #expect(exact.verify(raw: raw, cleaned: "Carry-on only this time. Liquids under three point four ounces. Just two pairs of shoes.") == nil)
  }

  @Test func exactContentAcceptsSpokenFormsOnlyWhenTheRewriteKeepsTheNeighbour() {
    var safest = NoteCleanupVerifier()
    safest.strict = true
    safest.exactContent = true
    let upon = "I want to start working upon a more compact seed cabinet"
    #expect(safest.verify(raw: upon, cleaned: "Start working on a more compact seed cabinet.") == nil)
    #expect(safest.verify(raw: upon, cleaned: "Start working a more compact seed cabinet.") == .droppedContent)
    let landing = "call Bob upon landing in Denver on Friday"
    #expect(safest.verify(raw: landing, cleaned: "Call Bob landing in Denver on Friday.") == .droppedContent)
    #expect(safest.verify(raw: landing, cleaned: "Call Bob on landing in Denver on Friday.") == nil)
  }

  @Test func exactContentAcceptsGenuineCorrectionsAndAnOpeningToBeHonest() {
    var safest = NoteCleanupVerifier()
    safest.strict = true
    safest.exactContent = true
    let correction = "the dentist is Monday no wait Tuesday at three for the checkup and the cleaning"
    #expect(safest.verify(raw: correction, cleaned: "The dentist is Tuesday at three for the checkup and the cleaning.") == nil)
    #expect(safest.verify(raw: correction, cleaned: "The dentist is Tuesday at three for the checkup.") == .droppedContent)
    let apology = "tell Dana the meeting moved to Thursday sorry for the short notice and bring the laptop"
    #expect(safest.verify(raw: apology, cleaned: "Tell Dana the meeting moved, sorry for the short notice. Bring the laptop.") != nil)
    let honest = "to be honest the vendor invoice needs a second look before we pay the balance on Friday"
    #expect(safest.verify(raw: honest, cleaned: "The vendor invoice needs a second look before we pay the balance on Friday.") == nil)
    let verb = "tell Sam to be honest with the client on Monday about the delay"
    #expect(safest.verify(raw: verb, cleaned: "Tell Sam to be with the client on Monday about the delay.") != nil)
  }

  @Test func aLeadingLabelWordIsNeverTurnedIntoAVerb() {
    let raw = "paint, the hallway is Benjamin Moore Pale Oak, eggshell, two coats"
    #expect(verifier.verify(raw: raw, cleaned: "Paint the hallway Benjamin Moore Pale Oak, eggshell, two coats.") != nil)
    #expect(verifier.verify(raw: raw, cleaned: "Paint: the hallway is Benjamin Moore Pale Oak, eggshell, two coats.") == nil)
    #expect(verifier.verify(raw: "tomorrow, the meeting is at three", cleaned: "Tomorrow the meeting is at three.") == nil)
    #expect(verifier.verify(raw: "paint the hallway Benjamin Moore Pale Oak, eggshell, two coats", cleaned: "Paint the hallway Benjamin Moore Pale Oak, eggshell, two coats.") == nil)
  }

  @Test func aLimitingJustBeforeAnIntentPhraseIsFiller() {
    var safest = NoteCleanupVerifier()
    safest.strict = true
    safest.exactContent = true
    let raw = "I just wanna start preparing for the June workshop and get soldering and wiring and testing down consistently"
    #expect(safest.verify(raw: raw, cleaned: "Start preparing for the June workshop. Get soldering, wiring, and testing down consistently.") == nil)
    let emphasis = "I just wanna get especially soldering and wiring and testing down consistently this month"
    #expect(safest.verify(raw: emphasis, cleaned: "Get soldering, wiring, and testing down consistently this month.") != nil)
    #expect(safest.verify(raw: emphasis, cleaned: "Get especially soldering, wiring, and testing down consistently this month.") == nil)
    let kept = "carry-on only this time so um liquids under three point four ounces and just two pairs of shoes"
    #expect(safest.verify(raw: kept, cleaned: "Carry-on only this time. Liquids under three point four ounces. Two pairs of shoes.") != nil)
  }

  @Test func safestKeepsAspectWordsQuantityArticlesAndQuestions() {
    var safest = NoteCleanupVerifier()
    safest.strict = true
    safest.exactContent = true
    let aspect = "the architect changed the roof from gravel to pavers which is heavier and he did not send the new drawing yet so we work from the old one and mark it preliminary"
    #expect(safest.verify(raw: aspect, cleaned: "The architect changed the roof from gravel to pavers, which is heavier. He did not send the new drawing, so we work from the old one and mark it preliminary.") != nil)
    #expect(safest.verify(raw: aspect, cleaned: "The architect changed the roof from gravel to pavers, which is heavier. He did not send the new drawing yet, so we work from the old one and mark it preliminary.") == nil)
    let article = "the fern sheets should sit slightly flatter in the box and a few of the labels are loose"
    #expect(safest.verify(raw: article, cleaned: "The fern sheets should sit slightly flatter in the box. Few of the labels are loose.") != nil)
    #expect(safest.verify(raw: article, cleaned: "The fern sheets should sit slightly flatter in the box. A few of the labels are loose.") == nil)
    let question = "the shift is slightly too long on saturday, I'm there like nine hours, can we cut a few minutes off the close"
    #expect(safest.verify(raw: question, cleaned: "The shift is slightly too long on Saturday, I'm there for nine hours. Cut a few minutes off the close.") != nil)
    #expect(safest.verify(raw: question, cleaned: "The shift is slightly too long on Saturday, I'm there for nine hours. Can we cut a few minutes off the close?") == nil)
  }
}


@Suite struct NoteCleanupVerifierPerOccurrenceTests {
  private var safest: NoteCleanupVerifier {
    var verifier = NoteCleanupVerifier()
    verifier.strict = true
    verifier.exactContent = true
    return verifier
  }

  private var strict: NoteCleanupVerifier {
    var verifier = NoteCleanupVerifier()
    verifier.strict = true
    return verifier
  }

  // Every assertion below that pins a v19 rule runs under `strict`, so it fails
  // on v18 and passes on v19. Assertions that already hold in v18 stay on
  // `safest` and are labelled as contract checks.

  @Test(arguments: [
    // A limiting word before a word that survives must not vanish.
    (
      "uh the pitch on the Maple Street job is a little steeper than I thought, so we need a few more roof jacks before Tuesday",
      "The pitch on the Maple Street job is steeper than I thought. We need a few more roof jacks before Tuesday."
    ),
    (
      "the dance floor is a bit smaller than the diagram said so cut the uplights down to eight",
      "The dance floor is smaller than the diagram said. Cut the uplights down to eight."
    ),
    (
      "add a little note about the field trip being slightly later, we get back at two fifteen",
      "Add a note about the field trip being slightly later, we get back at two fifteen."
    ),
    (
      "the broth needs a bit more rock sugar and keep just a bit more tape on the cart",
      "The broth needs more rock sugar and keep a bit more tape on the cart."
    ),
    (
      "we should just go straight there and log the delay",
      "We should go straight there and log the delay."
    ),
  ])
  func aDroppedLimitingWordIsRejected(_ raw: String, _ cleaned: String) {
    #expect(strict.verify(raw: raw, cleaned: cleaned) == .droppedContent)
  }

  @Test(arguments: [
    (
      "the pitch on the job is a little steeper and we need a few more roof jacks",
      "The pitch on the job is a little steeper and we need a few more roof jacks."
    ),
    (
      "the pitch on the job is a little steeper and we need a few more roof jacks",
      "The pitch on the job is slightly steeper and we need a few more roof jacks."
    ),
    (
      "order slightly wider drip edge along the valley",
      "Order slightly wider drip edge along the valley."
    ),
    (
      "the hay is a bit wet and feed only a little of it at a time",
      "The hay is a bit wet and feed only a little at a time."
    ),
  ])
  func eachKeptLimitingWordSatisfiesItsOwnOccurrence(_ raw: String, _ cleaned: String) {
    #expect(strict.verify(raw: raw, cleaned: cleaned) == nil)
  }

  @Test func aSurvivingAFewCannotCoverADroppedALittle() {
    let raw = "the pitch on the job is a little steeper and we need a few more roof jacks"
    #expect(strict.verify(raw: raw, cleaned: "The pitch on the job is steeper and we need a few more roof jacks.") == .droppedContent)
    let other = "hang a little salt lick out by the west fence and move the water tank a few feet"
    #expect(strict.verify(raw: other, cleaned: "Hang a salt lick out by the west fence. Move the water tank a few feet.") == .droppedContent)
  }

  @Test func theArticleIsPartOfTheQuantity() {
    #expect(strict.verify(raw: "a few of the labels are loose", cleaned: "Few of the labels are loose.") == .droppedContent)
    #expect(strict.verify(raw: "get a few apples and a little cheese", cleaned: "Get a few apples and little cheese.") == .droppedContent)
    #expect(strict.verify(raw: "the sauce needs a little more salt", cleaned: "The sauce needs little more salt.") == .droppedContent)
    #expect(strict.verify(raw: "very few people signed up for the workshop", cleaned: "A few people signed up for the workshop.") == .droppedContent)
    #expect(strict.verify(raw: "a few of the labels are loose", cleaned: "A few of the labels are loose.") == nil)
  }

  @Test func aLimitingWordInsideAnIntentLeadInIsStillFiller() {
    let raw = "I just wanna start preparing for the June workshop and get soldering and wiring and testing down consistently"
    #expect(safest.verify(raw: raw, cleaned: "Start preparing for the June workshop. Get soldering, wiring, and testing down consistently.") == nil)
  }

  @Test func hedgesAreCountedPerOccurrence() {
    let kind = "I kind of need to email the core facility about the sequencing results"
    #expect(strict.verify(raw: kind, cleaned: "Email the core facility about the sequencing results.") == .droppedContent)
    #expect(strict.verify(raw: kind, cleaned: "I kind of need to email the core facility about the sequencing results.") == nil)
    let sortOf = "I sort of have to send the W-9 this week"
    #expect(strict.verify(raw: sortOf, cleaned: "Send the W-9 this week.") == .droppedContent)
    let both = "maybe tuesday or maybe wednesday for the demo, and probably the printer"
    #expect(strict.verify(raw: both, cleaned: "Maybe Tuesday or Wednesday for the demo, and the printer.") == .droppedContent)
  }

  @Test func aHedgeRepeatedOverACoordinatedPairMayElide() {
    let might = "might be the horn or might be the mount"
    #expect(strict.verify(raw: might, cleaned: "It might be the horn or the mount.") == nil)
    #expect(strict.verify(raw: might, cleaned: "Might be the horn or might be the mount.") == nil)
    let maybe = "maybe tuesday or maybe wednesday for the demo"
    #expect(strict.verify(raw: maybe, cleaned: "Maybe Tuesday or Wednesday for the demo.") == nil)
  }

  @Test func anApproximationKeepsItsOwnNumber() {
    let drive = "the drive is about four hours so plan around two stops on the way down"
    #expect(strict.verify(raw: drive, cleaned: "The drive is about four hours so plan two stops on the way down.") == .droppedContent)
    #expect(strict.verify(raw: drive, cleaned: "The drive is about four hours so plan around two stops on the way down.") == nil)
    let lecture = "the lecture ran about twenty minutes and the workshop ran roughly ten"
    #expect(strict.verify(raw: lecture, cleaned: "The lecture ran about twenty minutes and the workshop ran roughly ten.") == nil)
  }

  @Test func negationsArePairedPerOccurrence() {
    let raw = "don't rush the order and never close the register"
    #expect(strict.verify(raw: raw, cleaned: "Never rush the order and don't close the register.") == .droppedContent)
    #expect(strict.verify(raw: raw, cleaned: "Don't rush the order and never close the register.") == nil)
  }

  @Test func everyNumberIsKept() {
    let quantities = "short two boxes of butter and one box of pens"
    #expect(strict.verify(raw: quantities, cleaned: "Short two boxes of butter and a box of pens.") != nil)
    #expect(strict.verify(raw: quantities, cleaned: "Short two boxes of butter and one box of pens.") == nil)
    let converted = "the tank is at ninety pounds and the spare is at forty"
    #expect(strict.verify(raw: converted, cleaned: "The tank is at 90 pounds and the spare is at 45.") != nil)
  }

  @Test func numericGroupsKeepTheirCommaSeparation() {
    let duration = "confirm Marta Diallo for the eleventh at two, forty-five minutes, remote"
    #expect(strict.verify(raw: duration, cleaned: "Confirm Marta Diallo for the eleventh at two forty-five minutes, remote.") == .droppedContent)
    #expect(strict.verify(raw: duration, cleaned: "Confirm Marta Diallo for the eleventh at two, forty-five minutes, remote.") == nil)
  }

  @Test(arguments: [
    // A correction marker excuses the value it corrects, and a word list still
    // reads as a list once it is written with digits.
    ("meet at 3:30 no wait 4:30", "Meet at 4:30."),
    ("meet Sam on Monday at 3 pm no wait at 4 pm", "Meet Sam on Monday at 4 pm."),
    ("check rows three, four and five", "Check rows 3, 4, and 5."),
    ("the bus leaves at seven, eight and nine", "The bus leaves at 7, 8, and 9."),
    ("order 9223372036854775800 9 units", "Order 9223372036854775800 9 units."),
    ("we need 50000000000000 million", "We need 50000000000000 million."),
  ])
  func correctionsListsAndHugeNumbersStayAccepted(_ raw: String, _ cleaned: String) {
    #expect(strict.verify(raw: raw, cleaned: cleaned) == nil)
  }

  @Test(arguments: [
    ("buy two dozen eggs, I mean three dozen", "Buy three dozen eggs."),
    ("call Sam at three, actually make it four", "Call Sam at four."),
    ("call me at five five five, one two one two", "Call me at 555-1212."),
  ])
  func aCorrectionNeverAddsAStrictRejection(_ raw: String, _ cleaned: String) {
    #expect(strict.verify(raw: raw, cleaned: cleaned) == NoteCleanupVerifier().verify(raw: raw, cleaned: cleaned))
  }

  @Test func aPastTenseReportDoesNotBecomeASentenceInitialImperative() {
    let raw = "so I moved the butter up by the fan and texted Dana"
    #expect(strict.verify(raw: raw, cleaned: "Move the butter up by the fan. Texted Dana.") == .droppedContent)
    #expect(strict.verify(raw: raw, cleaned: "Moved the butter up by the fan. Texted Dana.") == nil)
    let report = "I called the supplier about the short delivery"
    #expect(strict.verify(raw: report, cleaned: "Call the supplier about the short delivery.") == .droppedContent)
    #expect(strict.verify(raw: report, cleaned: "Called the supplier about the short delivery.") == nil)
  }

  @Test func aReportedPlanIsNotTurnedIntoAnInstruction() {
    let raw = "I told him I do the brace first then the plate"
    #expect(strict.verify(raw: raw, cleaned: "I told him to do the brace first, then the plate.") == .droppedContent)
    #expect(strict.verify(raw: raw, cleaned: "I told him I do the brace first, then the plate.") == nil)
  }

  @Test func anInstructionThatWasAlreadySpokenStaysAccepted() {
    let fixed = "I fixed the sink, tell him to fix the sink upstairs too"
    #expect(strict.verify(raw: fixed, cleaned: "I fixed the sink. Tell him to fix the sink upstairs too.") == nil)
    let painted = "we painted the fence, ask them to paint the fence again in spring"
    #expect(strict.verify(raw: painted, cleaned: "We painted the fence. Ask them to paint the fence again in spring.") == nil)
    let cleanedGrill = "we cleaned the grill and remind them to clean the grill weekly"
    #expect(strict.verify(raw: cleanedGrill, cleaned: "We cleaned the grill, and remind them to clean the grill weekly.") == nil)
  }

  @Test func aReasonClauseKeepsItsNouns() {
    let wedding = "the owner wants it playing by the wedding on the ninth"
    #expect(safest.verify(raw: wedding, cleaned: "The owner wants it playing by the ninth.") == .droppedContent)
    #expect(safest.verify(raw: wedding, cleaned: "The owner wants it playing by the wedding on the ninth.") == nil)
    let because = "move the tank because the calves stand in the mud"
    #expect(strict.verify(raw: because, cleaned: "Move the tank because it is muddy.") == .droppedContent)
    #expect(strict.verify(raw: because, cleaned: "Move the tank because the calves stand in the mud.") == nil)
  }


  @Test(arguments: [
    ("maybe, maybe we should call Sam tomorrow", "Maybe we should call Sam tomorrow."),
    ("maybe maybe we should call Sam tomorrow", "Maybe we should call Sam tomorrow."),
    ("um maybe uh maybe we should call Sam tomorrow", "Maybe we should call Sam tomorrow."),
    ("I think, I think the horn is loose", "I think the horn is loose."),
    ("it might, it might be the horn", "It might be the horn."),
    ("it's probably, probably the horn", "It's probably the horn."),
    ("there are only, only two left", "There are only two left."),
    ("just, just call Sam", "Just call Sam."),
    ("add a little, a little more salt", "Add a little more salt."),
    ("the parts haven't come yet, yet", "The parts haven't come yet."),
    ("order two, two boxes of nails", "Order two boxes of nails."),
    ("order two two boxes of nails", "Order two boxes of nails."),
    ("order two uh two boxes of nails", "Order two boxes of nails."),
    ("the tank is about, about forty pounds", "The tank is about forty pounds."),
    ("the kids are kind of, kind of tired", "The kids are kind of tired."),
    ("maybe, maybe, maybe we should call Sam", "Maybe we should call Sam."),
    ("um maybe um maybe um maybe call Sam", "Maybe call Sam."),
    ("I think I think I think the horn is loose", "I think the horn is loose."),
    ("I think, I think, I think, it's fine", "I think it's fine."),
    ("just just just call Sam", "Just call Sam."),
    ("just, just, just, just call Sam", "Just call Sam."),
    ("the parts haven't come yet yet yet", "The parts haven't come yet."),
    ("order two two two boxes of nails", "Order two boxes of nails."),
    ("I, I, I think the horn is loose", "I think the horn is loose."),
    ("the the the van is ready", "The van is ready."),
  ])
  func removingAStutterIsAccepted(_ raw: String, _ cleaned: String) {
    #expect(strict.verify(raw: raw, cleaned: cleaned) == nil)
    #expect(safest.verify(raw: raw, cleaned: cleaned) == nil)
  }

  @Test func everyAspectOccurrenceIsCounted() {
    let still = "it is still raining and still cold"
    #expect(strict.verify(raw: still, cleaned: "It is still raining and cold.") == .droppedContent)
    #expect(strict.verify(raw: still, cleaned: "It is still raining and still cold.") == nil)
    let yet = "the parts haven't come yet and the paint is not dry yet"
    #expect(strict.verify(raw: yet, cleaned: "The parts haven't come yet and the paint is not dry.") == .droppedContent)
  }

  @Test func aPhraseSplitByPunctuationIsStillDropped() {
    #expect(strict.verify(raw: "I think the horn is loose", cleaned: "I, think the horn is loose.") == .droppedContent)
    #expect(strict.verify(raw: "at least three people came", cleaned: "At, least three people came.") == .droppedContent)
    #expect(strict.verify(raw: "for the most part the crew is ready", cleaned: "For the most, part the crew is ready.") == .droppedContent)
    #expect(strict.verify(raw: "the parts haven't come any more", cleaned: "The parts haven't come any, more.") == .droppedContent)
  }

  @Test func aNearSynonymHedgeFoldsIntoTheOneThatSurvives() {
    #expect(strict.verify(raw: "it's kind of sort of broken", cleaned: "It's kind of broken.") == nil)
    #expect(strict.verify(raw: "it's sort of kind of broken", cleaned: "It's kind of broken.") == nil)
    #expect(strict.verify(raw: "maybe tuesday or maybe wednesday", cleaned: "Maybe Tuesday or Wednesday.") == nil)
  }

  @Test func twoHedgesCannotCoverEachOther() {
    let raw = "it's kind of sort of broken"
    #expect(strict.verify(raw: raw, cleaned: "It's broken.") == .droppedContent)
    #expect(strict.verify(raw: raw, cleaned: "It's kind of, sort of broken.") == nil)
    let need = "we kind of sort of need to email Dana"
    #expect(strict.verify(raw: need, cleaned: "We need to email Dana.") == .droppedContent)
    let only = "Sam only kind of agreed"
    #expect(strict.verify(raw: only, cleaned: "Sam only agreed.") == .droppedContent)
    let mostly = "the crew is mostly kind of ready"
    #expect(strict.verify(raw: mostly, cleaned: "The crew is mostly ready.") == .droppedContent)
    #expect(strict.verify(raw: "kind of sort of broken", cleaned: "Broken, kind of.") == .droppedContent)
    #expect(strict.verify(raw: "it's kind of almost done", cleaned: "It's almost done.") == .droppedContent)
    #expect(strict.verify(raw: "it's almost kind of done", cleaned: "It's almost done.") == .droppedContent)
    let loud = "it's kind of sort of loud and kind of slow"
    #expect(strict.verify(raw: loud, cleaned: "It's loud and kind of slow.") == .droppedContent)
    #expect(strict.verify(raw: loud, cleaned: "It's kind of loud and kind of slow.") == nil)
  }

  @Test func aKeptHedgeMustComeBeforeTheElidedOne() {
    #expect(strict.verify(raw: "maybe call Sam, maybe call Dana", cleaned: "Call Sam, maybe call Dana.") == .droppedContent)
    #expect(strict.verify(raw: "maybe call Sam and maybe call Dana", cleaned: "Maybe call Sam and call Dana.") == .droppedContent)
    #expect(strict.verify(raw: "maybe call Sam, maybe Dana", cleaned: "Call Sam, maybe Dana.") == .droppedContent)
    #expect(strict.verify(raw: "maybe call Sam and maybe email Dana", cleaned: "Call Sam and maybe email Dana.") == .droppedContent)
    #expect(strict.verify(raw: "maybe tuesday or maybe wednesday", cleaned: "Tuesday or maybe Wednesday.") == .droppedContent)
    #expect(strict.verify(raw: "maybe tuesday or maybe wednesday", cleaned: "Maybe Tuesday or Wednesday.") == nil)
    #expect(strict.verify(raw: "maybe call Sam and email Dana", cleaned: "Maybe call Sam and email Dana.") == nil)
    #expect(strict.verify(raw: "maybe call Sam or maybe call Dana", cleaned: "Call Sam or maybe call Dana.") == .droppedContent)
    #expect(strict.verify(raw: "maybe call Sam or maybe call Dana", cleaned: "Maybe call Sam or call Dana.") == nil)
    #expect(strict.verify(raw: "maybe call Sam about the invoice and maybe email Dana", cleaned: "Call Sam about the invoice and maybe email Dana.") == .droppedContent)
  }

  @Test func aSharedVerbAfterOrCannotAbsorbTheDroppedHedge() {
    let leaks = [
      ("maybe call Sam or maybe call Dana", "Call Sam or maybe call Dana."),
      ("maybe go Monday or maybe go Tuesday", "Go Monday or maybe go Tuesday."),
      ("probably email Sam or probably email Dana", "Email Sam or probably email Dana."),
      ("I think we call Sam or I think we call Dana", "We call Sam or I think we call Dana."),
      ("perhaps buy the red one or perhaps buy the blue one", "Buy the red one or perhaps buy the blue one."),
      ("kind of paint the door or kind of paint the wall", "Paint the door or kind of paint the wall."),
      ("at least two boxes or at least two bags", "Two boxes or at least two bags."),
      ("maybe call Sam or maybe call Dana", "Call Sam, or maybe call Dana."),
    ]
    for (raw, cleaned) in leaks {
      #expect(strict.verify(raw: raw, cleaned: cleaned) == .droppedContent)
      #expect(safest.verify(raw: raw, cleaned: cleaned) == .droppedContent)
    }
  }

  @Test func aThirdCopyCannotCollapseAcrossASentenceBreak() {
    #expect(strict.verify(raw: "maybe. Maybe. Maybe call Sam", cleaned: "Maybe call Sam.") != nil)
    #expect(strict.verify(raw: "maybe maybe. Maybe call Sam", cleaned: "Maybe call Sam.") != nil)
  }

  @Test func aStutterNeverCollapsesAcrossASentenceBreak() {
    let raw = "the part is late still. Still, we can start"
    #expect(strict.verify(raw: raw, cleaned: "The part is late. Still, we can start.") != nil)
    #expect(strict.verify(raw: raw, cleaned: "The part is late still. Still, we can start.") == nil)
  }

  @Test func aRepunctuatedNumberGroupIsAccepted() {
    #expect(strict.verify(raw: "call 555-1212", cleaned: "Call 555\u{2013}1212.") == nil)
    #expect(strict.verify(raw: "call 555-1212", cleaned: "Call 555-1212.") == nil)
  }

  @Test func aRangeMayUseAnyDash() {
    let spoken = "expect twenty to thirty people at the party"
    #expect(strict.verify(raw: spoken, cleaned: "Expect 20\u{2013}30 people at the party.") == nil)
    #expect(strict.verify(raw: spoken, cleaned: "Expect 20\u{2014}30 people at the party.") == nil)
    let list = "expect twenty, thirty people at the party"
    #expect(strict.verify(raw: list, cleaned: "Expect 20\u{2013}30 people at the party.") != nil)
  }

  @Test func aDroppedRepeatedCountIsRejected() {
    let raw = "buy two apples and two pears"
    #expect(strict.verify(raw: raw, cleaned: "Buy two apples and pears.") == .droppedContent)
    #expect(strict.verify(raw: raw, cleaned: "Buy two apples and two pears.") == nil)
    let boxes = "order three boxes of nails and three boxes of screws"
    #expect(strict.verify(raw: boxes, cleaned: "Order three boxes of nails and screws.") == .droppedContent)
  }

  @Test func aDroppedReasonTopicIsRejected() {
    let raw = "book the room for the rehearsal dinner on friday and order the flowers and confirm the caterer before the deposit is due next week"
    #expect(strict.verify(raw: raw, cleaned: "Book the room on Friday. Order the flowers and confirm the caterer before the deposit is due next week.") == .droppedContent)
    #expect(strict.verify(raw: raw, cleaned: "Book the room for the rehearsal dinner on Friday. Order the flowers and confirm the caterer before the deposit is due next week.") == nil)
  }

  @Test(arguments: [
    (
      "for the ward stock refill, ward four west is low on saline bags, only a few left, and the insulin pens we have maybe one box, so send a little extra of the saline and one box of the pens",
      "Ward four west is low on saline bags – only a few left. Insulin pens – maybe one box. Send extra saline and one box of pens."
    ),
    (
      "so the dance floor at the Kowalczyk thing is a bit smaller than the diagram said so cut the uplights down to eight and space them evenly and keep the sub off the stage lip",
      "The dance floor at the Kowalczyk thing is smaller than the diagram said. Cut the uplights down to eight and space them evenly. Keep the sub off the stage lip."
    ),
    (
      "hang a little salt lick out by the west fence and move the water tank a few feet so the calves don't stand in the mud",
      "Hang a salt lick by the west fence. Move the water tank a few feet so the calves don't stand in the mud."
    ),
    (
      "for the Aida fittings, the chorus men need the tunic belts a bit looser, especially the tall ones, and pull a few of the priest robes from the rack before Thursday",
      "The chorus men need tunic belts looser, especially the tall ones. Pull a few priest robes from the rack before Thursday."
    ),
    (
      "the snow on the north traverse is a bit wind loaded so put a couple more bamboo poles in and keep the rope a few meters back from the ridge",
      "The snow on the north traverse is wind loaded. Put a couple more bamboo poles in. Keep the rope a few meters back from the ridge."
    ),
    (
      "okay so tonight's freight came in short two boxes of butter and the walk-in is already at forty-one degrees, so I moved the butter up by the fan and texted Dana, and if it's still above forty by two a.m. we have to toss the laminated dough and start over",
      "Tonight's freight came in short two boxes of butter. The walk-in is at forty-one degrees. Move the butter up by the fan. Texted Dana. If it's still above forty by two a.m., toss the laminated dough and start over."
    ),
    (
      "I need to adjust the depreciation schedule a bit for the delivery van, it runs slightly over the Section 179 limit this year",
      "Adjust the depreciation schedule for the delivery van, it runs slightly over the Section 179 limit this year."
    ),
    (
      "the levels on the second mic are slightly hot so drop it maybe two db before the interview tomorrow",
      "Drop the second mic levels by maybe two db before the interview tomorrow."
    ),
    (
      "For guest booking, um confirm Marta Diallo for the eleventh at two, forty-five minutes, remote, and she asked for no questions about the lawsuit",
      "Confirm Marta Diallo for the eleventh at two forty-five minutes, remote. She asked for no questions about the lawsuit."
    ),
    (
      "uh the pitch on the Maple Street job is a little steeper than I thought, so we need a few more roof jacks before Tuesday",
      "The pitch on the Maple Street job is steeper than I thought. We need a few more roof jacks before Tuesday."
    ),
    (
      "For Maple Street, add a bit more ice and water shield along the valley and order slightly wider drip edge",
      "Add more ice and water shield along the valley. Order slightly wider drip edge."
    ),
    (
      "tell the guys to take the few small bundles off the top of the load first, the ones that got wet, and check the decking a bit closer on the north slope",
      "Tell the guys to take the few small bundles off the top of the load first, the ones that got wet, and check the decking closer on the north slope."
    ),
    (
      "For parent updates, add a little note about the field trip being slightly later, we get back at two fifteen instead of one forty-five",
      "Add a note about the field trip being slightly later, we get back at two fifteen instead of one forty-five."
    ),
    (
      "the cubbies need a bit more tape on the name cards, a few of them are peeling",
      "The cubbies need more tape on the name cards; a few are peeling."
    ),
    (
      "so the Martin came in with a loose brace and a cracked bridge plate, and the owner wants it playing by the wedding on the ninth, so I told him I do the brace first, then the plate, and the setup after, but not the refret, because that is two weeks and he does not have two weeks",
      "Martin came in with a loose brace and a cracked bridge plate. The owner wants it playing by the ninth. I told him to do the brace first, then the plate, and the setup after, but not the refret because it is two weeks and he does not have two weeks."
    ),
  ])
  func everyLeakFromTheSecondFreshDrawIsRejected(_ raw: String, _ cleaned: String) {
    #expect(strict.verify(raw: raw, cleaned: cleaned) != nil)
    #expect(safest.verify(raw: raw, cleaned: cleaned) != nil)
  }
}
