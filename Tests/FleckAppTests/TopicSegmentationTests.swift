import FleckCore
import Foundation
import Testing

@testable import FleckApp

private let segLeft = "update the alpha board with the new budget numbers"
private let segRight = " also remind beta club about the field trip tomorrow"

@Test func segmentationDefaultsToLegacyAndLegacyPolicyIsIdenticalToTheDefaultRouter() async {
  let fixture = SegFixture()
  let transcript = segLeft + segRight

  let byDefault = await TopicAwareDictationRouter(evidence: fixture.stub).analyze(
    transcript: transcript,
    candidates: fixture.candidates,
    inboxID: fixture.inbox.destination.noteID
  )
  let explicit = await TopicAwareDictationRouter(
    evidence: fixture.stub,
    segmentation: .legacy
  ).analyze(
    transcript: transcript,
    candidates: fixture.candidates,
    inboxID: fixture.inbox.destination.noteID
  )

  #expect(TopicSegmentationPolicy.default == .legacy)
  #expect(byDefault == explicit)
  #expect(byDefault.decision == .inbox)
  #expect(byDefault.abstention == .unrepresentableSplit)
  #expect(byDefault.acceptedCuts.isEmpty)
}

@Test func segmentationTitleAnchoredUnpunctuatedBoundaryFilesBothNotesWithExactCut() async {
  let fixture = SegFixture()
  let transcript = segLeft + segRight

  let analysis = await TopicAwareDictationRouter(
    evidence: fixture.stub,
    segmentation: .evidenceBounded
  ).analyze(
    transcript: transcript,
    candidates: fixture.candidates,
    inboxID: fixture.inbox.destination.noteID
  )

  guard case .filing(let plan) = analysis.decision else {
    Issue.record("Expected a filing plan, got \(analysis)")
    return
  }
  let cut = DictationFilingPlan.Boundary(
    utf16Offset: segLeft.utf16.count,
    utf8Offset: segLeft.utf8.count
  )
  #expect(plan.text == transcript)
  #expect(plan.extraCuts == [segLeft.utf16.count])
  #expect(plan.outputs.map(\.text) == [segLeft, segRight])
  #expect(
    plan.outputs.map(\.destinationID)
      == [fixture.alpha.destination.noteID, fixture.beta.destination.noteID]
  )
  #expect(plan.isValid(against: fixture.candidates))
  #expect(plan.boundaries == [cut])
  #expect(analysis.acceptedCuts == [cut])
  #expect(analysis.predictedBoundaries == [cut])
  #expect(analysis.modelCalls == 0)
}

@Test func segmentationExportsExactUTF8AndUTF16BoundariesForNonASCIIText() async {
  let fixture = SegFixture()
  let left = "Café 🧭 " + segLeft
  let transcript = left + segRight
  #expect(left.utf16.count != left.utf8.count)

  let analysis = await TopicAwareDictationRouter(
    evidence: fixture.stub,
    segmentation: .evidenceBounded
  ).analyze(
    transcript: transcript,
    candidates: fixture.candidates,
    inboxID: fixture.inbox.destination.noteID
  )

  let expected = DictationFilingPlan.Boundary(
    utf16Offset: left.utf16.count,
    utf8Offset: left.utf8.count
  )
  guard case .filing(let plan) = analysis.decision else {
    Issue.record("Expected a filing plan, got \(analysis)")
    return
  }
  #expect(plan.outputs.map(\.text) == [left, segRight])
  #expect(analysis.acceptedCuts == [expected])
  #expect(analysis.predictedBoundaries == [expected])

  let legacy = await TopicAwareDictationRouter(evidence: fixture.stub).analyze(
    transcript: transcript,
    candidates: fixture.candidates,
    inboxID: fixture.inbox.destination.noteID
  )
  #expect(legacy.decision == .inbox)
  #expect(legacy.predictedBoundaries == [expected])
}

@Test func segmentationDoesNotCutWithoutAMentionOnBothSidesAndHoldsTheWholeCapture() async {
  let fixture = SegFixture()
  let transcript = segLeft + " also remind someone about the field trip tomorrow"

  for policy in [TopicSegmentationPolicy.legacy, .evidenceBounded] {
    let analysis = await TopicAwareDictationRouter(
      evidence: fixture.stub,
      segmentation: policy
    ).analyze(
      transcript: transcript,
      candidates: fixture.candidates,
      inboxID: fixture.inbox.destination.noteID
    )

    #expect(analysis.decision == .inbox)
    #expect(analysis.abstention == .noEvidence)
    #expect(analysis.acceptedCuts.isEmpty)
    #expect(analysis.predictedBoundaries.map(\.utf16Offset) == [segLeft.utf16.count])
  }
}

@Test func segmentationRetrievalContradictionRejectsTheAnchoredCutAndHoldsWholeCapture() async {
  let fixture = SegFixture()
  let contradicting = SegStubEvidence(table: [
    ("alpha", [segHit(fixture.beta)]),
    ("beta", [segHit(fixture.beta)]),
  ])

  let analysis = await TopicAwareDictationRouter(
    evidence: contradicting,
    segmentation: .evidenceBounded
  ).analyze(
    transcript: segLeft + segRight,
    candidates: fixture.candidates,
    inboxID: fixture.inbox.destination.noteID
  )

  #expect(analysis.decision == .inbox)
  #expect(analysis.abstention == .contested)
  #expect(analysis.acceptedCuts.isEmpty)
  #expect(analysis.predictedBoundaries.map(\.utf16Offset) == [segLeft.utf16.count])
}

@Test func segmentationBoundaryVerifierRequiresOneOrderedPairAndOneMarkerBetween() {
  let fixture = SegFixture()
  let titles = TopicTitleMatcher.titles(
    candidates: fixture.candidates,
    inboxID: fixture.inbox.destination.noteID
  )
  let accepted = TopicBoundaryVerifier.proposal(in: segLeft + segRight, base: 100, titles: titles)

  #expect(accepted?.cut == 100 + segLeft.utf16.count)
  #expect(accepted?.left == fixture.alpha.destination.noteID)
  #expect(accepted?.right == fixture.beta.destination.noteID)

  let twoMarkers = segLeft + " also fix the door separately " + "remind beta club about the field trip"
  #expect(TopicBoundaryVerifier.proposal(in: twoMarkers, base: 0, titles: titles) == nil)

  let interleaved = "update the alpha board and the beta club also check the alpha board again later"
  #expect(TopicBoundaryVerifier.proposal(in: interleaved, base: 0, titles: titles) == nil)

  let noMarker = "update the alpha board with the new budget numbers and remind beta club about it"
  #expect(TopicBoundaryVerifier.proposal(in: noMarker, base: 0, titles: titles) == nil)

  let tooShortBefore = "alpha board also remind beta club about the field trip"
  #expect(TopicBoundaryVerifier.proposal(in: tooShortBefore, base: 0, titles: titles) == nil)

  let onlyOneNote = segLeft + " also review the alpha board once more tomorrow"
  #expect(TopicBoundaryVerifier.proposal(in: onlyOneNote, base: 0, titles: titles) == nil)
}

@Test func segmentationNeverUsesDuplicateOrInboxTitlesAsAnchors() {
  let inbox = segCandidate(title: "Inbox")
  let first = segCandidate(title: "Project Plan")
  let second = segCandidate(title: "project  plan")
  let beta = segCandidate(title: "Beta Club")

  let titles = TopicTitleMatcher.titles(
    candidates: [inbox, first, second, beta],
    inboxID: inbox.destination.noteID
  )

  #expect(titles.map(\.id) == [beta.destination.noteID])
}

@Test func segmentationExplicitTargetCorrectionInsideOneThoughtResolvesToTheCorrectedNote() async {
  let fixture = SegFixture()
  let network = segCandidate(title: "Juniper Network")
  let lab = segCandidate(title: "Juniper Lab")
  let candidates = [fixture.inbox, network, lab]
  let stub = SegStubEvidence(table: [
    ("juniper", [segHit(network, score: 400), segHit(lab, score: 390)]),
  ])
  let transcript =
    "File this in Juniper Network, no, I mean Juniper Lab: reschedule the training gateway failover."

  let legacy = await TopicAwareDictationRouter(evidence: stub).analyze(
    transcript: transcript,
    candidates: candidates,
    inboxID: fixture.inbox.destination.noteID
  )
  let variant = await TopicAwareDictationRouter(
    evidence: stub,
    segmentation: .evidenceBounded
  ).analyze(
    transcript: transcript,
    candidates: candidates,
    inboxID: fixture.inbox.destination.noteID
  )

  #expect(legacy.decision == .inbox)
  #expect(legacy.abstention == .contested)
  #expect(variant.decision == .resolved(lab.destination.noteID))
  #expect(variant.modelCalls == 0)
  #expect(variant.spanCount == 1)
  #expect(variant.predictedBoundaries.isEmpty)
  #expect(variant.acceptedCuts.isEmpty)
}

@Test func segmentationCorrectionAcrossASentenceMovesTheDirectiveAndTheFollowingDependentSpeech() async {
  let fixture = SegFixture()
  let network = segCandidate(title: "Juniper Network")
  let lab = segCandidate(title: "Juniper Lab")
  let candidates = [fixture.inbox, network, lab]
  let stub = SegStubEvidence(table: [
    ("juniper", [segHit(network, score: 400), segHit(lab, score: 390)]),
  ])
  let transcript = "File this in Juniper Network\nNo, I mean Juniper Lab. It is due Friday."

  let analysis = await TopicAwareDictationRouter(
    evidence: stub,
    segmentation: .evidenceBounded
  ).analyze(
    transcript: transcript,
    candidates: candidates,
    inboxID: fixture.inbox.destination.noteID
  )

  #expect(analysis.decision == .resolved(lab.destination.noteID))
  #expect(analysis.spanCount == 3)
  #expect(analysis.modelCalls == 0)
}

@Test func segmentationRealNewTopicAfterACueWordIsNotTreatedAsACorrection() async {
  let fixture = SegFixture()
  let network = segCandidate(title: "Juniper Network")
  let orchid = segCandidate(title: "Orchid Payroll")
  let candidates = [fixture.inbox, network, orchid]
  let stub = SegStubEvidence(table: [
    ("juniper", [segHit(network)]),
    ("orchid", [segHit(orchid)]),
  ])

  for transcript in [
    "File this in Juniper Network\nRemind Orchid Payroll to close enrollment.",
    "File this in Juniper Network\nActually remind Orchid Payroll to close enrollment.",
  ] {
    let analysis = await TopicAwareDictationRouter(
      evidence: stub,
      segmentation: .evidenceBounded
    ).analyze(
      transcript: transcript,
      candidates: candidates,
      inboxID: fixture.inbox.destination.noteID
    )

    #expect(analysis.decision == .inbox)
    #expect(analysis.abstention == .contested)
    #expect(analysis.spanCount == 2)
    #expect(analysis.predictedBoundaries.count == 1)
    #expect(analysis.acceptedCuts.isEmpty)
  }
}

@Test func segmentationWeakCorrectionCueNeedsAFilingVerbBeforeTheFirstTitle() async {
  let fixture = SegFixture()
  let network = segCandidate(title: "Juniper Network")
  let lab = segCandidate(title: "Juniper Lab")
  let stub = SegStubEvidence(table: [
    ("juniper", [segHit(network, score: 400), segHit(lab, score: 390)]),
  ])

  let analysis = await TopicAwareDictationRouter(
    evidence: stub,
    segmentation: .evidenceBounded
  ).analyze(
    transcript: "Juniper Network is flaky actually Juniper Lab is flaky",
    candidates: [fixture.inbox, network, lab],
    inboxID: fixture.inbox.destination.noteID
  )

  #expect(analysis.decision == .inbox)
  #expect(analysis.abstention == .contested)
}

@Test func segmentationCarriesContinuationAndFragmentSentencesButNotSwitchLedOnes() async {
  let fixture = SegFixture()
  let stub = SegStubEvidence(table: [("alpha", [segHit(fixture.alpha)])])
  let candidates = fixture.candidates
  let inboxID = fixture.inbox.destination.noteID

  for carried in ["Alpha board work. By Friday.", "Alpha board work. Before noon."] {
    let legacy = await TopicAwareDictationRouter(evidence: stub).analyze(
      transcript: carried,
      candidates: candidates,
      inboxID: inboxID
    )
    let variant = await TopicAwareDictationRouter(
      evidence: stub,
      segmentation: .evidenceBounded
    ).analyze(transcript: carried, candidates: candidates, inboxID: inboxID)

    #expect(legacy.decision == .inbox)
    #expect(legacy.abstention == .noEvidence)
    #expect(variant.decision == .resolved(fixture.alpha.destination.noteID))
  }

  for held in [
    "Alpha board work. Because the budget slipped.",
    "Alpha board work. Separately, because the budget slipped.",
    "Alpha board work. Buy milk.",
    "Because the budget slipped. Alpha board work.",
  ] {
    let variant = await TopicAwareDictationRouter(
      evidence: stub,
      segmentation: .evidenceBounded
    ).analyze(transcript: held, candidates: candidates, inboxID: inboxID)

    #expect(variant.decision == .inbox)
    #expect(variant.abstention == .noEvidence)
    #expect(variant.acceptedCuts.isEmpty)
  }

  let supported = SegStubEvidence(table: [
    ("alpha", [segHit(fixture.alpha)]), ("budget", [segHit(fixture.alpha)]),
  ])
  let attached = await TopicAwareDictationRouter(evidence: supported, segmentation: .evidenceBounded)
    .analyze(transcript: "Alpha board work. Because the budget slipped.", candidates: candidates, inboxID: inboxID)
  #expect(attached.decision == .resolved(fixture.alpha.destination.noteID))
  #expect(attached.acceptedCuts.isEmpty)
}

@Test func segmentationHeldCaptureStillExportsPredictedBoundariesInBothModes() async {
  let fixture = SegFixture()
  let stub = SegStubEvidence(table: [("alpha", [segHit(fixture.alpha)])])
  let first = "Alpha board work."
  let transcript = first + " Buy milk."

  for policy in [TopicSegmentationPolicy.legacy, .evidenceBounded] {
    let analysis = await TopicAwareDictationRouter(
      evidence: stub,
      segmentation: policy
    ).analyze(
      transcript: transcript,
      candidates: fixture.candidates,
      inboxID: fixture.inbox.destination.noteID
    )

    #expect(analysis.decision == .inbox)
    #expect(
      analysis.predictedBoundaries == [
        DictationFilingPlan.Boundary(
          utf16Offset: first.utf16.count,
          utf8Offset: first.utf8.count
        ),
      ]
    )
  }
}

@Test func segmentationPreviewReturnsBothModesWithoutRetrievalOrLabels() {
  let fixture = SegFixture()
  let transcript = segLeft + segRight
  let cut = DictationFilingPlan.Boundary(
    utf16Offset: segLeft.utf16.count,
    utf8Offset: segLeft.utf8.count
  )

  let legacy = TopicSegmentationDiagnostic.preview(
    transcript: transcript,
    candidates: fixture.candidates,
    inboxID: fixture.inbox.destination.noteID,
    policy: .legacy
  )
  let variant = TopicSegmentationDiagnostic.preview(
    transcript: transcript,
    candidates: fixture.candidates,
    inboxID: fixture.inbox.destination.noteID,
    policy: .evidenceBounded
  )

  #expect(legacy == TopicSegmentationPreview(policy: .legacy, spanBoundaries: [cut], cuts: []))
  #expect(
    variant == TopicSegmentationPreview(
      policy: .evidenceBounded,
      spanBoundaries: [cut],
      cuts: [cut]
    )
  )
  #expect(
    TopicSegmentationDiagnostic.preview(
      transcript: "",
      candidates: fixture.candidates,
      inboxID: nil,
      policy: .legacy
    ) == nil
  )
}

@Test func segmentationPlanRejectsUnsafeOrUnsortedCutsAndKeepsDefaultChunking() {
  let text = "alpha one two. beta three four"
  let sentenceCut = "alpha one two.".utf16.count

  #expect(DictationFilingPlan.hostChunks(in: text) == ["alpha one two.", " beta three four"])
  #expect(DictationFilingPlan.hostChunks(in: text, extraCuts: [3]) == nil)
  #expect(DictationFilingPlan.hostChunks(in: text, extraCuts: [0]) == nil)
  #expect(DictationFilingPlan.hostChunks(in: text, extraCuts: [text.utf16.count]) == nil)
  #expect(DictationFilingPlan.hostChunks(in: text, extraCuts: [9, 5]) == nil)
  #expect(DictationFilingPlan.hostChunks(in: text, extraCuts: [6]) == nil)
  #expect(
    DictationFilingPlan.hostChunks(in: text, extraCuts: [5])
      == ["alpha", " one two.", " beta three four"]
  )
  #expect(DictationFilingPlan.hostChunks(in: text, extraCuts: [sentenceCut])
    == ["alpha one two.", " beta three four"])

  let emoji = "a 🧭 b"
  #expect(DictationFilingPlan.isSafeCut(4, in: emoji))
  #expect(!DictationFilingPlan.isSafeCut(5, in: emoji))
  #expect(!DictationFilingPlan.isSafeCut(3, in: emoji))
  #expect(!DictationFilingPlan.isSafeCut(2, in: emoji))
  #expect(!DictationFilingPlan.isSafeCut(0, in: emoji))
  #expect(!DictationFilingPlan.isSafeCut(6, in: emoji))

  let tooMany = (1...8).map { "Sentence \($0). " }.joined() + "tail words here"
  #expect(DictationFilingPlan.hostChunks(in: tooMany, extraCuts: [tooMany.utf16.count - 11]) == nil)
}

@Test func segmentationCutPlanFailsValidationAfterAStaleRevisionOrMismatchedFragments() {
  let fixture = SegFixture()
  let text = segLeft + segRight
  let cut = segLeft.utf16.count
  let fragments = [
    DictationFilingPlan.Fragment(text: segLeft, destinationID: fixture.alpha.destination.noteID),
    DictationFilingPlan.Fragment(text: segRight, destinationID: fixture.beta.destination.noteID),
  ]

  let plan = DictationFilingPlan.make(
    text: text,
    fragments: fragments,
    candidates: fixture.candidates,
    inboxID: fixture.inbox.destination.noteID,
    extraCuts: [cut]
  )
  #expect(plan != nil)
  #expect(plan?.isValid(against: fixture.candidates) == true)

  let revised = DictationRoutingCandidate(
    destination: fixture.alpha.destination,
    semanticContext: "",
    contentRevision: 2
  )
  #expect(plan?.isValid(against: [fixture.inbox, revised, fixture.beta]) == false)

  let withoutCut = DictationFilingPlan.make(
    text: text,
    fragments: fragments,
    candidates: fixture.candidates,
    inboxID: fixture.inbox.destination.noteID
  )
  #expect(withoutCut == nil)

  let shifted = DictationFilingPlan.make(
    text: text,
    fragments: fragments,
    candidates: fixture.candidates,
    inboxID: fixture.inbox.destination.noteID,
    extraCuts: [cut - 1]
  )
  #expect(shifted == nil)
}

private struct SegFixture {
  let inbox = segCandidate(title: "Inbox")
  let alpha = segCandidate(title: "Alpha Board")
  let beta = segCandidate(title: "Beta Club")

  var candidates: [DictationRoutingCandidate] { [inbox, alpha, beta] }

  var stub: SegStubEvidence {
    SegStubEvidence(table: [
      ("alpha", [segHit(alpha)]),
      ("beta", [segHit(beta)]),
    ])
  }
}

private func segCandidate(
  title: String,
  body: String = "",
  revision: UInt64 = 1
) -> DictationRoutingCandidate {
  DictationRoutingCandidate(
    destination: DictationDestination(noteID: UUID(), title: title),
    semanticContext: body,
    contentRevision: revision
  )
}

private func segHit(
  _ candidate: DictationRoutingCandidate,
  score: Int = 400,
  exact: Int = 3
) -> TopicRoutingEvidence {
  TopicRoutingEvidence(
    noteID: candidate.destination.noteID,
    contentRevision: candidate.contentRevision,
    score: score,
    exactTermMatches: exact,
    excerpt: ""
  )
}

private struct SegStubEvidence: TopicRoutingEvidenceProviding {
  let table: [(String, [TopicRoutingEvidence])]

  init(table: [(String, [TopicRoutingEvidence])]) {
    self.table = table
  }

  func evidence(
    for span: String,
    candidates _: [DictationRoutingCandidate],
    limit _: Int
  ) async -> [TopicRoutingEvidence] {
    let lowered = span.lowercased()
    return table.first { lowered.contains($0.0) }?.1 ?? []
  }
}
