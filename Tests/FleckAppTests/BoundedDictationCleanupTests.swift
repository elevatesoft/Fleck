import Foundation
import FleckCore
import Testing

@testable import FleckApp

struct BoundedDictationCleanupTests {
  @Test(arguments: [
    ("we should check the report", "We should check the report."),
    ("can you check the report", "Can you check the report?"),
    ("Um, the window is open.", "Um, the window is open."),
    ("I can wait, uh, but you should leave.", "I can wait, but you should leave."),
    ("We need to, uh, check it.", "We need to check it."),
    ("I like, like, really like it.", "I like, like, really like it."),
    ("But, like, this could be wrong.", "But, like, this could be wrong."),
    ("I think we should, actually, wait.", "I think we should, actually, wait."),
    ("Um, so many things could go wrong.", "Um, so many things could go wrong."),
    ("We kind of need about five, not six.", "We kind of need about five, not six."),
    ("It was, uh, actually near the park.", "It was, uh, actually near the park."),
    ("She said “Um, I could wait.”", "She said “Um, I could wait.”"),
    ("Use `um, i` on its own.", "Use `um, i` on its own."),
    ("I think I think about that often.", "I think I think about that often."),
    ("Check ER, ER access only.", "Check ER, ER access only."),
  ])
  func guardedRulesOnlyEditPunctuationAndUnambiguousHesitations(_ pair: (String, String)) async throws {
    let cleanup = BoundedDictationCleanup(clock: .live)
    let decision = try await cleanup.clean(request(pair.0))
    if case .accepted(let text) = decision {
      #expect(text == pair.1)
    } else {
      #expect(pair.0 == pair.1)
    }
  }

  @Test(arguments: [
    ("um inspect the blue folder.", "Inspect the blue folder."),
    ("We should uh take the erm train.", "We should take the train."),
    ("We need to uh check it.", "We need to check it."),
    ("I need to call um Imani.", "I need to call Imani."),
    ("Meet at uh noon.", "Meet at noon."),
    ("Wait 5 um minutes.", "Wait 5 minutes."),
    ("Please open the um door.", "Please open the door."),
    ("The train is here. um grab your bag.", "The train is here. Grab your bag."),
    ("I went. uh. I left.", "I went. I left."),
    ("Really? um. Okay.", "Really? Okay."),
    ("um. we should go.", "We should go."),
    ("We can leave. um uh? Okay.", "We can leave. um uh? Okay."),
    ("um... I agree.", "um... I agree."),
    ("um… I agree.", "um… I agree."),
    ("I can wait um uh.", "I can wait."),
    ("Invite Anna, um, Ben, and Cal.", "Invite Anna, Ben, and Cal."),
    ("I said uh-huh, and we left.", "I said uh-huh, and we left."),
    ("She answered “uh” and left.", "She answered “uh” and left."),
    ("The word um belongs in this sample.", "The word um belongs in this sample."),
    ("Delete the words um and uh.", "Delete the words um and uh."),
    ("She keeps saying um.", "She keeps saying um."),
    ("I heard an um in the intro.", "I heard an um in the intro."),
    ("I heard Um or UH on the radio.", "I heard Um or UH on the radio."),
    ("um iPhone sales are up.", "iPhone sales are up."),
    ("We waited uh for the ERM team.", "We waited for the ERM team."),
  ])
  func guardedRulesRemoveBareLowercaseHesitationsWithoutChangingContent(_ pair: (String, String)) async throws {
    let cleanup = BoundedDictationCleanup(clock: .live)
    #expect(try await cleanup.clean(pair.0) == pair.1)
  }

  @Test func guardedRulesPreserveEveryProtectedOccurrence() async throws {
    let cleanup = BoundedDictationCleanup(clock: .live)
    let text = "we should check flecK and flecK again"
    let decision = try await cleanup.clean(request(text, protectedForms: ["flecK", "flecK"]))
    #expect(decision == .accepted("We should check flecK and flecK again."))
    #expect(try await cleanup.clean(request("Um, keep Um here.", protectedForms: ["Um", "Um"]))
      == .accepted("Um, keep Um here."))
    #expect(try await cleanup.clean(request("The erm team is here.", protectedForms: ["erm"]))
      == .accepted("The erm team is here."))
  }

  @Test func guardedRulesReturnTheWholeBaselineWhenALaterSpanIsTooLarge() async throws {
    let cleanup = BoundedDictationCleanup(clock: .live)
    let text = "we should check. " + String(repeating: "more ", count: 81) + "today."
    #expect(try await cleanup.clean(request(text)) == .baseline(reason: .targetTooLarge))
    #expect(try await cleanup.clean(text) == text)
  }

  @Test func guardedRulesFailClosedForMissingProtectedFormsOrAnExpiredDeadline() async throws {
    let cleanup = BoundedDictationCleanup(clock: .live)
    #expect(try await cleanup.clean(request("we should check", protectedForms: ["flecK"]))
      == .baseline(reason: .validationRejected))
    #expect(try await cleanup.clean(request("we should check", deadline: .now.advanced(by: .seconds(-1))))
      == .baseline(reason: .deadlineExpired))
  }

  @Test func lateRecognitionStillGetsMechanicalCleanupWithoutWaitingForAModel() async throws {
    let cleaner = SpanCleaner { _ in .serviceFallback }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)
    var input = request("Um so I have I have a test.", deadline: .now.advanced(by: .seconds(-1)))
    input.releasedAt = .now.advanced(by: .seconds(-5))
    #expect(try await cleanup.clean(input) == .accepted("I have a test."))
    #expect(await cleaner.requests.isEmpty)
  }

  @Test func modelDoesNotOwnInsertionOrTheDrainDeadline() async throws {
    let cleaner = SpanCleaner { _ in
      Thread.sleep(forTimeInterval: 0.8)
      return .accepted("Noted we are late.")
    }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)
    var input = request("noted we are late")
    input.releasedAt = .now.advanced(by: .milliseconds(-700))
    let start = ContinuousClock.now
    let decision = try await cleanup.clean(input)
    #expect(start.duration(to: .now) < .milliseconds(500))
    #expect(decision != .accepted("Noted we are late."))
    #expect(await cleaner.requests.first?.formatOnly == true)
  }

  @Test(arguments: [
    ("Um so essentially for Orchard I want to uh make the tool rack much smaller and for my volunteer shift I have I have a supply pickup on Thursday.",
     "Essentially for Orchard I want to make the tool rack much smaller and for my volunteer shift I have a supply pickup on Thursday."),
    ("Um, so, I I need to uh review the PR", "I need to review the PR."),
    ("Um, so I want to, uh, review it.", "I want to review it."),
    ("we need we need 17 samples by Tuesday.", "We need 17 samples by Tuesday."),
    ("Uh I want to I want to check Fleck.", "I want to check Fleck."),
    ("I have, I have a test.", "I have a test."),
    ("I I had had a very very long day.", "I had had a very very long day."),
    ("Um so many tests failed.", "So many tests failed."),
    ("I have I have to ship v1.2.3 with C++.", "I have to ship v1.2.3 with C++."),
  ])
  func removesSpeechRestartsWithoutRewriting(_ pair: (String, String)) async throws {
    let cleaner = SpanCleaner { _ in .accepted("Can we order a smaller rack for the tools?") }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)
    #expect(try await cleanup.clean(request(pair.0)) == .accepted(pair.1))
    #expect(await cleaner.requests.isEmpty)
  }

  @Test(arguments: [
    "They said “I have I have a test.”",
    "Type I I into the editor.",
    "The word um belongs in this sentence.",
    "It cost 17 17 dollars.",
    "We had had enough.",
    "I know that that works.",
    "Very very bright.",
    "Use `um so` and `I I`.",
    "I think I think too much.",
    "I know I know what I want.",
    "I believe I believe in it.",
    "We feel we feel the same way.",
    "I mean I mean it.",
    "I forgot I forgot my keys.",
    "I decided I decided to leave.",
  ])
  func leavesLiteralAndMeaningfulRepetitionsAlone(_ text: String) {
    #expect(SpeechRestartCleanup.clean(text, protectedForms: [], beginsSentence: true) == text)
  }

  @Test func nestedCognitionStaysByteIdenticalThroughTheFullCleanup() async throws {
    let cleaner = SpanCleaner { _ in .serviceFallback }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)
    #expect(try await cleanup.clean(request("I think I think too much.")) == .accepted("I think I think too much."))
    #expect(try await cleanup.clean(request("Um I think I think too much.")) == .accepted("I think I think too much."))
    for sentence in [
      "I forgot I forgot my keys.", "I remembered I remembered the code.", "I noticed I noticed the bug.",
      "I decided I decided to leave.", "I realized I realized it late.", "We agreed we agreed on Friday.",
      "I saw I saw the report.", "They told us they told us nothing.",
    ] {
      #expect(try await cleanup.clean(request(sentence)) == .accepted(sentence))
    }
  }

  @Test func restartVerifierOnlyAllowsFillersAndEarlierPhraseRepeats() {
    let source = ["i", "have", "i", "have", "a", "test"]
    #expect(SpeechRestartCleanup.isRestartOnlyEdit(source, ["i", "have", "a", "test"]))
    #expect(!SpeechRestartCleanup.isRestartOnlyEdit(source, ["i", "a", "test"]))
    #expect(!SpeechRestartCleanup.isRestartOnlyEdit(["i", "think", "i", "think", "too", "much"], ["i", "think", "too", "much"]))
    #expect(!SpeechRestartCleanup.isRestartOnlyEdit(["could", "we", "work"], ["we", "work"]))
    #expect(!SpeechRestartCleanup.isRestartOnlyEdit(["i", "forgot", "i", "forgot", "keys"], ["i", "forgot", "keys"]))
    #expect(SpeechRestartCleanup.isRestartOnlyEdit(["i", "want", "to", "i", "want", "to", "go"], ["i", "want", "to", "go"]))
  }

  @Test func dictionaryHesitationsAreNotDisfluencies() {
    let text = "Um so I have I have a test."
    #expect(SpeechRestartCleanup.clean(
      text, protectedForms: ["Um so", "I have I have"], beginsSentence: true
    ) == text)
  }

  @Test(arguments: [
    ("noted we are late", "Noted we are late?"),
    ("noted we are late?", "Noted we are late."),
    ("noted we are late", "Noted we are really late."),
    ("noted we are late", "Noted late we are."),
    ("noted we are late", "Could we work on this?"),
  ])
  func refusesModelChangesOfIntent(_ pair: (String, String)) async throws {
    let cleaner = SpanCleaner { _ in .accepted(pair.1) }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)
    #expect(try await cleanup.clean(request(pair.0)) != .accepted(pair.1))
    #expect(await cleaner.requests.count == 1)
  }

  @Test func compiledDictionaryPreservesDeclinedOrdinaryRecasingThroughCleanup() async throws {
    let baseline = "I need polish please"
    let dictionary = try CompiledPersonalDictionary.compile(
      PersonalDictionarySnapshotV2(entries: [PersonalDictionaryEntry(preferredForm: "Polish", aliases: [])])
    )
    let resolution = PersonalDictionaryResolver.resolve(baseline, compiled: dictionary)
    let cleaner = SpanCleaner { _ in .accepted("I need Polish please.") }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    #expect(resolution.baseline == baseline)
    #expect(resolution.protectedForms == ["polish"])
    let decision = try await cleanup.clean(request(resolution.baseline, protectedForms: resolution.protectedForms))
    #expect(decision == .serviceFallback)
    #expect(await cleaner.requests.count == 1)
  }

  @Test func unpunctuatedLongInputCleansAcrossForcedSeamsWithoutInventingSentenceBreaks() async throws {
    var words = Array(repeating: "steady", count: 170)
    for index in [165, 105, 20] { words.insert("um", at: index) }
    let baseline = words.joined(separator: " ")
    let expected = Array(repeating: "steady", count: 170).joined(separator: " ") + "."
    let cleaner = SpanCleaner { _ in .serviceFallback }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request(baseline))

    #expect(decision == .accepted(expected))
    let requests = await cleaner.requests
    #expect(requests.isEmpty)
  }

  @Test func aModelFailurePreservesOneSpanAndDoesNotDiscardAnotherSpanCleanup() async throws {
    let first = repeated("steady", count: 55) + "."
    let second = "please um " + repeated("review", count: 50)
    let separator = "\n\t"
    let cleaner = SpanCleaner { _ in .serviceFallback }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)
    let input = request("  " + first + separator + second)

    let decision = try await cleanup.clean(input)

    #expect(decision == .accepted("  " + first + separator + "Please " + repeated("review", count: 50) + "."))
    let requests = await cleaner.requests
    #expect(requests.map(\.baseline) == [first])
    #expect(requests.map(\.deadline) == [input.deadline])
  }

  @Test func aSingleAbsoluteDeadlineRejectsLateOutputAndPreventsFurtherWork() async throws {
    let deadlineClock = SpanTestClock()
    let first = "please um " + repeated("review", count: 51) + "."
    let second = repeated("steady", count: 51) + "."
    let third = "please uh " + repeated("wait", count: 51)
    let cleaner = SpanCleaner { request in
      deadlineClock.expire()
      return .accepted("Steady" + String(request.baseline.dropFirst("steady".count)))
    }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: deadlineClock.clock)
    let input = request(
      [first, second, third].joined(separator: " "),
      deadline: deadlineClock.deadline
    )

    let decision = try await cleanup.clean(input)

    #expect(decision == .accepted(
      "Please" + String(first.dropFirst("please".count)).replacingOccurrences(of: " um", with: "")
        + " " + second + " " + third
    ))
    let requests = await cleaner.requests
    #expect(requests.map(\.baseline) == [second])
    #expect(requests.map(\.deadline) == [deadlineClock.deadline])
  }

  @Test func modelAttemptIsCappedAcrossAllStableSpans() async throws {
    let sentence = repeated("steady", count: 51) + "."
    let baseline = [sentence, sentence, sentence].joined(separator: " ")
    let cleaner = SpanCleaner { _ in .serviceFallback }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request(baseline))

    #expect(decision == .serviceFallback)
    let requests = await cleaner.requests
    #expect(requests.map(\.baseline) == [sentence])
  }

  @Test(arguments: [
    ("noted we should not send it", "noted we should send it."),
    ("noted we should not send it", "noted we should not. Send it."),
    ("noted we shouldn’t send it", "noted we shouldn’t. Send it."),
    ("noted compare Ac-513 with the previous record", "noted compare ac-513 with the previous record."),
    ("noted compare qa+box against the previous value", "noted compare qa-box against the previous value."),
    ("noted the balance is 1,250 dollars", "noted the balance is 1 250 dollars."),
    ("noted the first item is ready actually the next item is late", "noted the next item is late.")
  ])
  func rejectsUnsafeModelEdits(_ pair: (baseline: String, candidate: String)) async throws {
    let cleaner = SpanCleaner { _ in .accepted(pair.candidate) }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request(pair.baseline))

    #expect(decision == .serviceFallback)
  }

  @Test func forwardsPinnedFormsAndRejectsCaseEditsToProtectedDictionaryTerms() async throws {
    let baseline = "kindly review aster labs tomorrow"
    let cleaner = SpanCleaner { _ in .accepted("Kindly review Aster Labs tomorrow.") }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)
    let input = request(baseline, protectedForms: ["aster labs"])

    let decision = try await cleanup.clean(input)

    #expect(decision == .serviceFallback)
    let requests = await cleaner.requests
    #expect(requests == [input])
  }

  @Test func aForcedCutDoesNotSplitAProtectedMultiwordTerm() async throws {
    let prefix = repeated("steady", count: 79)
    let cleaner = SpanCleaner { _ in .serviceFallback }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)
    let input = request(prefix + " um field is ready uh tomorrow", protectedForms: ["um field"])

    let decision = try await cleanup.clean(input)

    #expect(decision == .accepted(prefix + " um field is ready tomorrow."))
    let requests = await cleaner.requests
    #expect(requests.isEmpty)
  }

  @Test(arguments: ["replace umm with blue", "I meant umm not uhh"])
  func preservesLiteralOperandsInUnsplitInput(_ baseline: String) async throws {
    let cleaner = SpanCleaner { _ in .accepted(baseline.replacingOccurrences(of: "umm ", with: "")) }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request(baseline))

    if case .accepted(let text) = decision {
      #expect(text.localizedCaseInsensitiveContains(baseline))
      #expect(text.contains("umm"))
    }
  }

  @Test(arguments: ["replace umm with blue", "the door is um still locked"])
  func preservesAProtectedCommandAcrossAForcedCut(_ tail: String) async throws {
    let prefix = "type " + String(repeating: "steady ", count: 79)
    let cleaner = SpanCleaner { request in
      .accepted(request.baseline.replacingOccurrences(of: " um ", with: " "))
    }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let short = try await cleanup.clean(request("type " + tail))
    let split = try await cleanup.clean(request(prefix + tail))

    if case .accepted(let text) = short {
      #expect(text.localizedCaseInsensitiveContains("type " + tail))
    }
    #expect(split == .baseline(reason: .targetTooLarge))
  }

  @Test func acceptsMechanicalFormattingOfShortUnpunctuatedInput() async throws {
    let cleaner = SpanCleaner { _ in .accepted("The record is not ready.") }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request("the record is not ready"))

    #expect(decision == .accepted("The record is not ready."))
  }

  @Test(arguments: [
    ("we should not send it", "We should not send it."),
    ("what time is the meeting", "What time is the meeting?"),
    ("can you send the report", "Can you send the report?"),
    ("um, uhh, will we need -17 samples", "Will we need -17 samples?"),
    ("i need the chemistry lab report", "I need the chemistry lab report."),
    ("i think we can ship this tomorrow.", "I think we can ship this tomorrow."),
    ("the meeting moved to the office. then call me", "The meeting moved to the office. Then call me."),
    ("um please renew 17 seats at 29 dollars per seat", "Please renew 17 seats at 29 dollars per seat."),
    ("we will not renew 17 seats at 29 dollars per seat", "We will not renew 17 seats at 29 dollars per seat."),
    ("I'm late, sorry, traffic was bad", "I'm late, sorry, traffic was bad."),
    ("i’m late, sorry, traffic was bad", "I’m late, sorry, traffic was bad."),
    ("remind Priya about the draft", "Remind Priya about the draft.")
  ])
  func formatsObviousCasesWithoutConsultingTheModel(_ pair: (baseline: String, expected: String)) async throws {
    let cleaner = SpanCleaner { _ in .accepted("MODEL OUTPUT MUST NOT BE USED") }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request(pair.baseline))

    #expect(decision == .accepted(pair.expected))
    #expect(await cleaner.requests.isEmpty)
  }

  @Test(arguments: [
    "I need the chemistry lab report.",
    "Send the invoice to Priya by Friday, and call me if it bounces.",
    "Check https://example.com/a?b=1 before noon.",
    "Run `swift test --filter Foo` first.",
    "Do not renew the 17 seats at $29 each."
  ])
  func wellFormedInputSkipsTheModelAndStaysByteIdentical(_ baseline: String) async throws {
    let cleaner = SpanCleaner { _ in .accepted("MODEL OUTPUT MUST NOT BE USED") }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request(baseline))

    #expect(decision == .accepted(baseline))
    #expect(await cleaner.requests.isEmpty)
  }

  @Test(arguments: [
    "I wonder why the test failed",
    "do it again",
    "kindly review the draft",
    "see https://example.com/a for details",
    "npm install left-pad",
    "send it right"
  ])
  func ambiguousInputIsLeftUnguessedAndStillReachesTheModel(_ baseline: String) async throws {
    let cleaner = SpanCleaner { _ in .serviceFallback }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request(baseline))

    #expect(decision == .serviceFallback)
    let requests = await cleaner.requests
    #expect(requests.map(\.baseline) == [baseline])
  }

  @Test func preservesTheOriginalWhenALongMixedCommandNeedsAForcedCut() async throws {
    let baseline = repeated("steady", count: 90)
      + " we checked, um, the result.\nPlease type -17 at the prompt."
    let cleaner = SpanCleaner { _ in .serviceFallback }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request(baseline))
    #expect(decision == .baseline(reason: .targetTooLarge))
    #expect(await cleaner.requests.isEmpty)
  }

  @Test func doesNotTurnAQuestionLongerThanOneSpanIntoAStatement() async throws {
    let prefix = "can you annotate " + repeated("steady", count: 75)
    let baseline = prefix + " with, um, uhh, the new label at the end"
    let expected = prefix + " with, the new label at the end"
    let cleaner = SpanCleaner { _ in .serviceFallback }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    #expect(try await cleanup.clean(request(baseline)) == .accepted(expected))
  }

  @Test func aModelFailureStillKeepsDeterministicFormatting() async throws {
    let cleaner = SpanCleaner { _ in .serviceFallback }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request("the meeting moved. then call priya. we will ship friday"))

    #expect(decision == .accepted("The meeting moved. Then call priya. We will ship friday."))
    let requests = await cleaner.requests
    #expect(requests.count == 1)
  }

  @Test func protectedDictionaryFormsKeepTheirSpelling() async throws {
    let cleaner = SpanCleaner { _ in .serviceFallback }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(
      request("the aster labs invoice is late", protectedForms: ["aster labs"])
    )

    #expect(decision == .accepted("The aster labs invoice is late."))
    #expect(await cleaner.requests.isEmpty)
  }

  @Test func aModelCannotDeleteAnApologyOrAnAnswerFromAnUnformattedSentence() async throws {
    let cleaner = SpanCleaner { _ in .accepted("Traffic was bad.") }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request("noted we are late, sorry, traffic was bad"))

    #expect(decision == .serviceFallback)
  }

  @Test func longMultiTopicPassageFormatsEverySentenceWithAtMostOneModelCall() async throws {
    let sentences = [
      "the juniper network gateway is dropping packets.",
      "then remind orchid payroll to close benefits on the last day.",
      "we will not renew 17 seats at 29 dollars per seat.",
      "i think the lab report is due friday."
    ]
    let long = (0..<6).map { _ in sentences.joined(separator: " ") }.joined(separator: " ")
    let cleaner = SpanCleaner { _ in .serviceFallback }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request(long))

    guard case .accepted(let text) = decision else {
      Issue.record("Expected deterministic formatting to be accepted")
      return
    }
    #expect(text.hasPrefix("The juniper network gateway is dropping packets. Then remind orchid payroll"))
    #expect(text.contains("We will not renew 17 seats at 29 dollars per seat."))
    #expect(text.contains("I think the lab report is due friday."))
    #expect(!text.contains(". the "))
    #expect(await cleaner.requests.count <= 1)
  }

  @Test func anExpiredDeadlineStillReturnsTheBaselineUnchanged() async throws {
    let expired = SpanTestClock()
    expired.expire()
    let cleaner = SpanCleaner { _ in .accepted("MODEL OUTPUT MUST NOT BE USED") }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: expired.clock)

    let decision = try await cleanup.clean(request("we should not send it", deadline: expired.deadline))

    #expect(decision == .baseline(reason: .deadlineExpired))
    #expect(await cleaner.requests.isEmpty)
  }

  @Test func aCancelledRequestThrowsInsteadOfFormatting() async throws {
    let cleaner = SpanCleaner { _ in .accepted("MODEL OUTPUT MUST NOT BE USED") }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)
    let input = request("we should not send it")

    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await cleanup.clean(input)
    }

    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await cleaner.requests.isEmpty)
  }

  @Test(arguments: [CleanupModelReadiness.cold, .unavailable])
  func anUnreadyModelIsNeverCalledAndNeverDelaysInsertion(_ readiness: CleanupModelReadiness) async throws {
    let cleaner = SpanCleaner(readiness: readiness) { _ in
      Thread.sleep(forTimeInterval: 2)
      return .accepted("Never used.")
    }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)
    var input = request("the meeting moved. then call priya. we will ship friday")
    input.releasedAt = .now
    let start = ContinuousClock.now

    let decision = try await cleanup.clean(input)

    #expect(start.duration(to: .now) < .milliseconds(200))
    #expect(decision == .accepted("The meeting moved. Then call priya. We will ship friday."))
    #expect(await cleaner.requests.isEmpty)
  }

  @Test func aSlowModelIsAbandonedAtTheModelBudgetAndTheDeterministicTextIsKept() async throws {
    let cleaner = SlowCleaner()
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)
    var input = request("the meeting moved. then call priya. we will ship friday")
    input.releasedAt = .now
    let start = ContinuousClock.now

    let decision = try await cleanup.clean(input)

    let elapsed = start.duration(to: .now)
    #expect(elapsed >= DictationCleanupBudget.modelWindow - .milliseconds(50))
    #expect(elapsed < DictationCleanupBudget.modelWindow + .milliseconds(400))
    #expect(decision == .accepted("The meeting moved. Then call priya. We will ship friday."))
    #expect(await cleaner.started)
  }

  @Test func aParaphraseFromTheModelIsRejectedAndTheDeterministicTextIsKept() async throws {
    let cleaner = SpanCleaner { _ in
      .accepted("The meeting was postponed. Priya will be called. Shipping happens Friday.")
    }
    let cleanup = BoundedDictationCleanup(cleaner: cleaner, clock: .live)

    let decision = try await cleanup.clean(request("the meeting moved. then call priya. we will ship friday"))

    #expect(decision == .accepted("The meeting moved. Then call priya. We will ship friday."))
    #expect(await cleaner.requests.count == 1)
  }

  @Test func timingLinesNameTheHelperStateModelCallAndBudget() {
    let skipped = DictationCleanupTiming(
      tier: "deterministic", accepted: true, duration: .milliseconds(5), helper: .cold
    ).line
    #expect(skipped.hasPrefix("Fleck cleanup deterministic accepted=true duration="))
    #expect(skipped.hasSuffix(" helper=cold model=skipped gemma_ms=- budget_hit=false budget_ms=-"))
    let timedOut = DictationCleanupTiming(
      tier: "fallback", accepted: true, duration: .milliseconds(640), helper: .ready,
      modelCalled: true, modelMilliseconds: 601, budgetHit: true, budgetMilliseconds: 600
    ).line
    #expect(timedOut.hasSuffix(" helper=ready model=called gemma_ms=601 budget_hit=true budget_ms=600"))
  }

  private func request(
    _ baseline: String,
    protectedForms: [String] = [],
    deadline: ContinuousClock.Instant = ContinuousClock().now.advanced(by: .seconds(10))
  ) -> IncrementalCleanupRequest {
    .init(baseline: baseline, protectedForms: protectedForms, replacements: 0, deadline: deadline)
  }

  private func repeated(_ word: String, count: Int) -> String {
    Array(repeating: word, count: count).joined(separator: " ")
  }
}

private actor SlowCleaner: IncrementalDictationCleaning {
  private(set) var started = false

  func clean(_ request: IncrementalCleanupRequest) async throws -> IncrementalCleanupDecision {
    started = true
    try await Task.sleep(for: .seconds(3))
    return .accepted("Too late.")
  }
}

private actor SpanCleaner: IncrementalDictationCleaning {
  private(set) var requests: [IncrementalCleanupRequest] = []
  nonisolated let modelReadiness: CleanupModelReadiness
  private let response: @Sendable (IncrementalCleanupRequest) -> IncrementalCleanupDecision

  init(
    readiness: CleanupModelReadiness = .ready,
    response: @escaping @Sendable (IncrementalCleanupRequest) -> IncrementalCleanupDecision
  ) {
    modelReadiness = readiness
    self.response = response
  }

  func clean(_ request: IncrementalCleanupRequest) async throws -> IncrementalCleanupDecision {
    requests.append(request)
    return response(request)
  }
}

private final class SpanTestClock: @unchecked Sendable {
  private let lock = NSLock()
  private let start = ContinuousClock().now
  private var expired = false

  var deadline: ContinuousClock.Instant { start.advanced(by: .seconds(1)) }

  var clock: CleanupClock {
    CleanupClock(
      now: { [self] in lock.withLock { expired ? deadline : start } },
      sleepUntil: { _ in },
      sleepFor: { _ in }
    )
  }

  func expire() {
    lock.withLock { expired = true }
  }
}
