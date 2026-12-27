@preconcurrency import AVFAudio
import Foundation
import Testing

@testable import FleckApp

private let windowTestPolicy = EnhancedAudioWindowPolicy(
  mode: .verifiedOverlapWindows,
  sampleRate: 100,
  windowSampleCount: 3_000,
  overlapSampleCount: 400,
  singlePassRecoverySampleLimit: 10_000,
  maximumDecodeAttempts: 2
)

private func timedWord(_ text: String, _ start: Double, _ end: Double) -> EnhancedTimedWord {
  EnhancedTimedWord(text: text, start: start, end: end)
}

private func timedTranscription(
  _ words: [(String, Double, Double)]
) -> EnhancedWindowTranscription {
  let timed = words.map { timedWord($0.0, $0.1, $0.2) }
  return EnhancedWindowTranscription(
    text: timed.map(\.text).joined(separator: " "),
    words: timed
  )
}

private let firstWindowWords: [(String, Double, Double)] = [
  ("one", 1.0, 1.4),
  ("two", 10.0, 10.4),
  ("this", 26.5, 27.0),
  ("is", 27.5, 27.8),
  ("a", 28.2, 28.4),
  ("test", 28.8, 29.4),
]

private let secondWindowWords: [(String, Double, Double)] = [
  ("this", 0.5, 1.0),
  ("is", 1.5, 1.8),
  ("a", 2.2, 2.4),
  ("test", 2.8, 3.4),
  ("now", 4.2, 4.6),
]

@Test func enhancedWindowPolicyDefaultsToSinglePassAndPresetUsesThirtySecondWindows() {
  #expect(EnhancedAudioWindowPolicy.default == .singlePass)
  #expect(!EnhancedAudioWindowPolicy.default.isWindowed)

  let verified = EnhancedAudioWindowPolicy.verifiedOverlapWindows
  #expect(verified.isWindowed)
  #expect(verified.windowSampleCount == 480_000)
  #expect(verified.overlapSampleCount == 64_000)
  #expect(verified.windowSampleCount - verified.overlapSampleCount == 416_000)
  #expect(verified.singlePassRecoverySampleLimit == 4_800_000)
  #expect(verified.maximumDecodeAttempts == 2)
}

@Test func enhancedWindowPolicyClampsGeometryToAPositiveStride() {
  let policy = EnhancedAudioWindowPolicy(
    mode: .verifiedOverlapWindows,
    windowSampleCount: 10,
    overlapSampleCount: 100,
    maximumDecodeAttempts: 0
  )

  #expect(policy.windowSampleCount == 201)
  #expect(policy.windowSampleCount - policy.overlapSampleCount == 101)
  #expect(policy.maximumDecodeAttempts == 1)
}

@Test func enhancedWindowPlannerStartsOnlyWhenAFullWindowExistsAndOverlapsTheNext() {
  var session = EnhancedWindowSession(policy: windowTestPolicy)

  #expect(session.nextRange(recordedSampleCount: 2_999, isFinal: false) == nil)
  #expect(session.nextRange(recordedSampleCount: 3_000, isFinal: false) == 0..<3_000)
  #expect(session.nextRange(recordedSampleCount: 1_200, isFinal: true) == 0..<1_200)
  #expect(session.nextRange(recordedSampleCount: 0, isFinal: true) == nil)

  _ = session.accept(EnhancedWindowTranscription(text: "", words: []), range: 0..<3_000)

  #expect(session.coveredSampleCount == 3_000)
  #expect(session.nextRange(recordedSampleCount: 5_599, isFinal: false) == nil)
  #expect(session.nextRange(recordedSampleCount: 5_600, isFinal: false) == 2_600..<5_600)
  #expect(session.nextRange(recordedSampleCount: 3_000, isFinal: true) == nil)
  #expect(session.nextRange(recordedSampleCount: 3_800, isFinal: true) == 2_600..<3_800)
  #expect(session.nextRange(recordedSampleCount: 20_000, isFinal: true) == 2_600..<5_600)
}

@Test func enhancedWindowJoinerDropsDuplicatedOverlapAtTheAnchorNearestTheSeam() {
  let result = EnhancedWindowJoiner.join(
    committed: firstWindowWords.map { timedWord($0.0, $0.1, $0.2) },
    incoming: [
      timedWord("this", 26.55, 27.05),
      timedWord("is", 27.5, 27.8),
      timedWord("a", 28.2, 28.4),
      timedWord("test", 28.8, 29.4),
      timedWord("now", 30.2, 30.6),
    ],
    overlapStart: 26,
    overlapEnd: 30
  )

  #expect(result.verdict == .anchored(wordCount: 4))
  #expect(result.words.map(\.text) == ["one", "two", "this", "is", "a", "test", "now"])
}

@Test func enhancedWindowJoinerUsesTimestampsToKeepGenuineRepeatedWords() {
  let result = EnhancedWindowJoiner.join(
    committed: [
      timedWord("no", 27.0, 27.3),
      timedWord("no", 27.5, 27.8),
      timedWord("no", 28.0, 28.3),
    ],
    incoming: [
      timedWord("no", 27.5, 27.8),
      timedWord("no", 28.0, 28.3),
      timedWord("stop", 28.6, 29.0),
    ],
    overlapStart: 26,
    overlapEnd: 30
  )

  #expect(result.verdict == .anchored(wordCount: 2))
  #expect(result.words.map(\.text) == ["no", "no", "no", "stop"])
}

@Test func enhancedWindowJoinerTreatsASeamWithSpeechOnOneSideOnlyAsQuiet() {
  let silentCommitted = EnhancedWindowJoiner.join(
    committed: [timedWord("hello", 3.0, 3.5)],
    incoming: [timedWord("again", 30.5, 31.0)],
    overlapStart: 26,
    overlapEnd: 30
  )
  let silentIncoming = EnhancedWindowJoiner.join(
    committed: [timedWord("hello", 27.0, 27.5)],
    incoming: [timedWord("again", 30.5, 31.0)],
    overlapStart: 26,
    overlapEnd: 30
  )

  #expect(silentCommitted.verdict == .quietSeam)
  #expect(silentCommitted.words.map(\.text) == ["hello", "again"])
  #expect(silentIncoming.verdict == .quietSeam)
  #expect(silentIncoming.words.map(\.text) == ["hello", "again"])
}

@Test func enhancedWindowJoinerAppendsWithoutDedupeWhenWindowsDoNotOverlap() {
  let result = EnhancedWindowJoiner.join(
    committed: [timedWord("a", 1.0, 1.2)],
    incoming: [timedWord("a", 1.0, 1.2)],
    overlapStart: 30,
    overlapEnd: 30
  )

  #expect(result.verdict == .contiguous)
  #expect(result.words.count == 2)
}

@Test func enhancedWindowJoinerMarksDisagreeingOverlapUnverifiedAndCutsAtTheSeamTime() {
  let result = EnhancedWindowJoiner.join(
    committed: [timedWord("alpha", 27.0, 27.5), timedWord("beta", 28.0, 28.5)],
    incoming: [timedWord("gamma", 27.1, 27.6), timedWord("delta", 28.1, 28.6)],
    overlapStart: 26,
    overlapEnd: 30
  )

  #expect(result.verdict == .unverified)
  #expect(result.words.map(\.text) == ["alpha", "delta"])
}

@Test func enhancedWindowJoinerRejectsASingleCoincidentalAnchorWhenSeveralWordsOverlap() {
  let result = EnhancedWindowJoiner.join(
    committed: [timedWord("a", 27.0, 27.3), timedWord("b", 28.0, 28.3)],
    incoming: [timedWord("a", 27.05, 27.35), timedWord("c", 28.0, 28.3)],
    overlapStart: 26,
    overlapEnd: 30
  )

  #expect(result.verdict == .unverified)
}

@Test func enhancedWindowSessionShiftsWindowRelativeTimesAndJoinsTheSecondWindow() {
  var session = EnhancedWindowSession(policy: windowTestPolicy)

  #expect(
    session.accept(timedTranscription(firstWindowWords), range: 0..<3_000) == .accepted
  )
  #expect(
    session.accept(timedTranscription(secondWindowWords), range: 2_600..<3_800) == .accepted
  )

  #expect(session.transcript == "one two this is a test now")
  #expect(session.windowCount == 2)
  #expect(session.coveredSampleCount == 3_800)
  #expect(session.seams.count == 1)
  #expect(session.seams.first?.atSeconds == 26.0)
  #expect(session.seams.first?.verdict == .anchored(wordCount: 4))
  #expect(session.unverifiedSeams.isEmpty)
}

@Test func enhancedWindowSessionRefusesATranscriptionWithoutWordTimings() {
  var session = EnhancedWindowSession(policy: windowTestPolicy)

  let acceptance = session.accept(
    EnhancedWindowTranscription(text: "untimed", words: nil),
    range: 0..<3_000
  )

  #expect(acceptance == .timingsUnavailable)
  #expect(session.timingsUnavailable)
  #expect(session.windowCount == 0)
  #expect(session.transcript.isEmpty)
}

@Test func enhancedWordGroupingBuildsPunctuatedWordsFromSubwordPieces() {
  let pieces = [
    EnhancedWordGrouping.Piece(text: "\u{2581}Hello", start: 0.0, end: 0.4),
    EnhancedWordGrouping.Piece(text: ",", start: 0.4, end: 0.45),
    EnhancedWordGrouping.Piece(text: "\u{2581}wor", start: 0.6, end: 0.8),
    EnhancedWordGrouping.Piece(text: "ld", start: 0.8, end: 1.0),
    EnhancedWordGrouping.Piece(text: ".", start: 1.0, end: 1.05),
  ]

  let words = EnhancedWordGrouping.words(
    from: pieces,
    transcript: "Hello, world.",
    durationSeconds: 2
  )

  #expect(
    words == [
      EnhancedTimedWord(text: "Hello,", start: 0.0, end: 0.45),
      EnhancedTimedWord(text: "world.", start: 0.6, end: 1.05),
    ]
  )
}

@Test func enhancedWordGroupingRejectsTimingsThatDisagreeWithTheTranscript() {
  let pieces = [EnhancedWordGrouping.Piece(text: "\u{2581}Hello", start: 0.0, end: 0.4)]

  #expect(
    EnhancedWordGrouping.words(from: pieces, transcript: "Goodbye", durationSeconds: 2) == nil
  )
  #expect(
    EnhancedWordGrouping.words(from: pieces, transcript: "Hello", durationSeconds: 2)?.count == 1
  )
  #expect(EnhancedWordGrouping.words(from: [], transcript: "Hello", durationSeconds: 2) == nil)
  #expect(EnhancedWordGrouping.words(from: [], transcript: "", durationSeconds: 2) == [])
}

@Test func enhancedWordGroupingRejectsTimesOutsideTheDecodedAudio() {
  let late = [EnhancedWordGrouping.Piece(text: "\u{2581}Hello", start: 5.0, end: 9.0)]
  let negative = [EnhancedWordGrouping.Piece(text: "\u{2581}Hello", start: -1.0, end: 0.5)]

  #expect(EnhancedWordGrouping.words(from: late, transcript: "Hello", durationSeconds: 2) == nil)
  #expect(
    EnhancedWordGrouping.words(from: negative, transcript: "Hello", durationSeconds: 2) == nil
  )
}

@Test func enhancedWordGroupingIgnoresABoundaryOnlyPiece() {
  let pieces = [
    EnhancedWordGrouping.Piece(text: "\u{2581}", start: 0.0, end: 0.1),
    EnhancedWordGrouping.Piece(text: "word", start: 0.1, end: 0.5),
  ]

  let words = EnhancedWordGrouping.words(from: pieces, transcript: "word", durationSeconds: 1)

  #expect(words?.map(\.text) == ["word"])
}

#if CLEAN_DICTATION_ENHANCED_CANDIDATE
  @Test @MainActor
  func enhancedWindowConverterAcceptsMoreThanFiveMinutesAndServesWindowReads() throws {
    let format = try #require(
      AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
      )
    )
    var failures: [Error] = []
    let converter = try EnhancedAudioStreamConverter(
      inputFormat: format,
      outputFormat: format,
      level: { _ in },
      failure: { failures.append($0) }
    )
    let beyondFiveMinutes = try windowTestBuffer(format: format, frameCount: 4_800_001)
    beyondFiveMinutes.floatChannelData?[0][4_799_999] = 0.25
    beyondFiveMinutes.floatChannelData?[0][4_800_000] = 0.5

    try converter.append(beyondFiveMinutes)

    #expect(EnhancedAudioStreamConverter.maximumSampleCount == 28_800_000)
    #expect(converter.recordedSampleCount == 4_800_001)
    #expect(converter.copySamples(in: 4_799_999..<4_800_001) == [0.25, 0.5])
    #expect(converter.copySamples(in: 0..<4_800_002) == nil)
    #expect(failures.isEmpty)

    let samples = try converter.finishAndTakeSamples()

    #expect(samples.count == 4_800_001)
    #expect(converter.recordedSampleCount == 0)
    #expect(converter.copySamples(in: 0..<1) == nil)
  }

  @Test @MainActor
  func enhancedWindowDefaultPolicyDecodesOnceAtReleaseWithoutWindows() async throws {
    let inference = WindowInferenceSpy()
    let audio = WindowAudioSpy()
    let capture = makeWindowCapture(inference: inference, audio: audio, policy: .default)

    try await capture.start(provisional: { _ in }, level: { _ in })
    await waitUntil { capture.runtimeMeasurements.modelReadyAt != nil }
    audio.record(3_800, value: 0.1)

    #expect(try await capture.finish() == "plain transcript")
    #expect(inference.windowCalls.isEmpty)
    #expect(inference.plainCalls.map(\.count) == [3_800])
    #expect(capture.latestWindowReport?.path == .singlePass)
    #expect(capture.latestWindowReport?.windowCount == 0)
    #expect(capture.latestWindowReport?.isComplete == true)
    #expect(!capture.hasActiveResources)
  }

  @Test @MainActor
  func enhancedWindowRecordingWithinOneWindowIsASingleReleasePass() async throws {
    let inference = WindowInferenceSpy()
    let audio = WindowAudioSpy()
    let capture = makeWindowCapture(inference: inference, audio: audio, policy: windowTestPolicy)

    try await capture.start(provisional: { _ in }, level: { _ in })
    await waitUntil { capture.runtimeMeasurements.modelReadyAt != nil }
    audio.record(2_000, value: 0.1)

    #expect(try await capture.finish() == "plain transcript")
    #expect(inference.windowCalls.isEmpty)
    #expect(inference.plainCalls.map(\.count) == [2_000])
    #expect(capture.latestWindowReport?.path == .singlePass)
  }

  @Test @MainActor
  func enhancedWindowBackgroundDecodeJoinsTheBoundedTailWithoutVisibleProvisionalText() async throws {
    let inference = WindowInferenceSpy()
    inference.respond = windowResponder
    let audio = WindowAudioSpy()
    var partials: [EnhancedWindowPartial] = []
    var provisional: [String] = []
    let capture = makeWindowCapture(
      inference: inference,
      audio: audio,
      policy: windowTestPolicy,
      partial: { partials.append($0) }
    )

    try await capture.start(provisional: { provisional.append($0) }, level: { _ in })
    await waitUntil { capture.runtimeMeasurements.modelReadyAt != nil }
    audio.record(3_000, value: 0.1)
    await waitUntil { partials.count == 1 }

    #expect(inference.windowCalls.map(\.count) == [3_000])
    #expect(partials.first?.text == "one two this is a test")
    #expect(partials.first?.coveredSampleCount == 3_000)
    #expect(partials.first?.windowCount == 1)

    audio.record(800, value: 0.2)
    let text = try await capture.finish()

    #expect(text == "one two this is a test now")
    #expect(inference.windowCalls.map(\.count) == [3_000, 1_200])
    #expect(inference.windowCalls[1].first == 0.1)
    #expect(inference.windowCalls[1].last == 0.2)
    #expect(inference.plainCalls.isEmpty)
    #expect(provisional.isEmpty)
    #expect(partials.count == 1)
    #expect(capture.latestWindowReport?.path == .overlapWindows)
    #expect(capture.latestWindowReport?.windowCount == 2)
    #expect(capture.latestWindowReport?.unverifiedSeamSeconds == [])
    #expect(capture.latestWindowReport?.isComplete == true)
    #expect(audio.releaseCount == 1)
    #expect(inference.releaseCount == 1)
    #expect(!capture.hasActiveResources)
  }

  @Test @MainActor
  func enhancedWindowBackgroundDecodeRetriesInMemoryAfterAWindowFailure() async throws {
    let inference = WindowInferenceSpy()
    inference.respond = windowResponder
    inference.failuresRemaining = 1
    let audio = WindowAudioSpy()
    var partials: [EnhancedWindowPartial] = []
    let capture = makeWindowCapture(
      inference: inference,
      audio: audio,
      policy: windowTestPolicy,
      partial: { partials.append($0) }
    )

    try await capture.start(provisional: { _ in }, level: { _ in })
    await waitUntil { capture.runtimeMeasurements.modelReadyAt != nil }
    audio.record(3_000, value: 0.1)
    await waitUntil { partials.count == 1 }

    #expect(inference.windowCalls.map(\.count) == [3_000, 3_000])
    #expect(inference.loadCount == 2)

    audio.record(800, value: 0.2)

    #expect(try await capture.finish() == "one two this is a test now")
    #expect(capture.latestWindowReport?.retryCount == 1)
    #expect(capture.latestWindowReport?.path == .overlapWindows)
  }

  @Test @MainActor
  func enhancedWindowUnverifiedJoinRecoversWithOneBoundedSinglePassDecode() async throws {
    let inference = WindowInferenceSpy()
    inference.respond = { _, samples in
      samples.count == 3_000
        ? timedTranscription(firstWindowWords)
        : timedTranscription([("alpha", 1.0, 1.5), ("beta", 2.0, 2.5)])
    }
    inference.plainText = "plain full decode"
    let audio = WindowAudioSpy()
    var partials: [EnhancedWindowPartial] = []
    let capture = makeWindowCapture(
      inference: inference,
      audio: audio,
      policy: windowTestPolicy,
      partial: { partials.append($0) }
    )

    try await capture.start(provisional: { _ in }, level: { _ in })
    await waitUntil { capture.runtimeMeasurements.modelReadyAt != nil }
    audio.record(3_000, value: 0.1)
    await waitUntil { partials.count == 1 }
    audio.record(800, value: 0.2)

    #expect(try await capture.finish() == "plain full decode")
    #expect(inference.plainCalls.map(\.count) == [3_800])
    #expect(capture.latestWindowReport?.path == .singlePassRecovery(.unverifiedJoin))
    #expect(capture.latestWindowReport?.unverifiedSeamSeconds == [])
    #expect(capture.latestWindowReport?.isComplete == true)
  }

  @Test @MainActor
  func enhancedWindowUnverifiedJoinBeyondTheRecoveryLimitIsReportedNotHidden() async throws {
    let limited = EnhancedAudioWindowPolicy(
      mode: .verifiedOverlapWindows,
      sampleRate: 100,
      windowSampleCount: 3_000,
      overlapSampleCount: 400,
      singlePassRecoverySampleLimit: 3_500,
      maximumDecodeAttempts: 2
    )
    let inference = WindowInferenceSpy()
    inference.respond = { _, samples in
      samples.count == 3_000
        ? timedTranscription(firstWindowWords)
        : timedTranscription([("alpha", 1.0, 1.5), ("beta", 2.0, 2.5)])
    }
    let audio = WindowAudioSpy()
    var partials: [EnhancedWindowPartial] = []
    let capture = makeWindowCapture(
      inference: inference,
      audio: audio,
      policy: limited,
      partial: { partials.append($0) }
    )

    try await capture.start(provisional: { _ in }, level: { _ in })
    await waitUntil { capture.runtimeMeasurements.modelReadyAt != nil }
    audio.record(3_000, value: 0.1)
    await waitUntil { partials.count == 1 }
    audio.record(800, value: 0.2)

    let text = try await capture.finish()

    #expect(text == "one two this is beta")
    #expect(inference.plainCalls.isEmpty)
    #expect(capture.latestWindowReport?.path == .overlapWindows)
    #expect(capture.latestWindowReport?.unverifiedSeamSeconds == [26.0])
  }

  @Test @MainActor
  func enhancedWindowMissingWordTimingsFallBackToOneSinglePass() async throws {
    let inference = WindowInferenceSpy()
    inference.respond = { _, _ in EnhancedWindowTranscription(text: "untimed", words: nil) }
    inference.plainText = "plain full decode"
    let audio = WindowAudioSpy()
    let capture = makeWindowCapture(inference: inference, audio: audio, policy: windowTestPolicy)

    try await capture.start(provisional: { _ in }, level: { _ in })
    await waitUntil { capture.runtimeMeasurements.modelReadyAt != nil }
    audio.record(3_000, value: 0.1)
    await waitUntil { inference.windowCalls.count == 1 }
    for _ in 0..<50 { await Task.yield() }
    audio.record(800, value: 0.2)

    #expect(try await capture.finish() == "plain full decode")
    #expect(inference.windowCalls.map(\.count) == [3_000])
    #expect(inference.plainCalls.map(\.count) == [3_800])
    #expect(capture.latestWindowReport?.path == .singlePassRecovery(.timingsUnavailable))
  }

  @Test @MainActor
  func enhancedWindowTailFailureAfterRetryKeepsCommittedTextButNoAudio() async throws {
    let inference = WindowInferenceSpy()
    inference.respond = windowResponder
    let audio = WindowAudioSpy()
    var partials: [EnhancedWindowPartial] = []
    let capture = makeWindowCapture(
      inference: inference,
      audio: audio,
      policy: windowTestPolicy,
      partial: { partials.append($0) }
    )

    try await capture.start(provisional: { _ in }, level: { _ in })
    await waitUntil { capture.runtimeMeasurements.modelReadyAt != nil }
    audio.record(3_000, value: 0.1)
    await waitUntil { partials.count == 1 }
    audio.record(800, value: 0.2)
    inference.failuresRemaining = 2

    await #expect(throws: EnhancedTestFailure.failed) {
      try await capture.finish()
    }

    #expect(inference.windowCalls.map(\.count) == [3_000, 1_200, 1_200])
    #expect(capture.latestWindowReport?.isComplete == false)
    #expect(capture.latestWindowReport?.recoverableText == "one two this is a test")
    #expect(capture.latestWindowReport?.retryCount == 1)
    #expect(audio.releaseCount == 1)
    #expect(inference.releaseCount == 1)
    #expect(!capture.hasActiveResources)
  }

  @Test @MainActor
  func enhancedWindowCancellationDuringBackgroundDecodeLeavesNoStalePartial() async throws {
    let gate = Gate()
    let inference = WindowInferenceSpy()
    inference.respond = windowResponder
    inference.windowGate = gate
    let audio = WindowAudioSpy()
    var partials: [EnhancedWindowPartial] = []
    let capture = makeWindowCapture(
      inference: inference,
      audio: audio,
      policy: windowTestPolicy,
      partial: { partials.append($0) }
    )

    try await capture.start(provisional: { _ in }, level: { _ in })
    await waitUntil { capture.runtimeMeasurements.modelReadyAt != nil }
    audio.record(3_000, value: 0.1)
    await gate.waitUntilWaiting()

    await capture.cancel()
    for _ in 0..<20 { await Task.yield() }

    #expect(partials.isEmpty)
    #expect(inference.cancelCount == 1)
    #expect(audio.cancelCount == 1)
    #expect(audio.releaseCount == 1)
    #expect(inference.releaseCount == 1)
    #expect(!capture.hasActiveResources)
  }

  @MainActor
  private func waitUntil(_ condition: @MainActor () -> Bool) async {
    for _ in 0..<2_000 {
      if condition() { return }
      await Task.yield()
    }
  }

  private func windowTestBuffer(
    format: AVAudioFormat,
    frameCount: AVAudioFrameCount
  ) throws -> AVAudioPCMBuffer {
    let buffer = try #require(
      AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)
    )
    buffer.frameLength = frameCount
    return buffer
  }

  private func windowResponder(
    _ index: Int,
    _ samples: [Float]
  ) throws -> EnhancedWindowTranscription {
    _ = index
    return samples.count == 3_000
      ? timedTranscription(firstWindowWords)
      : timedTranscription(secondWindowWords)
  }

  @MainActor
  private func makeWindowCapture(
    inference: WindowInferenceSpy,
    audio: WindowAudioSpy,
    policy: EnhancedAudioWindowPolicy,
    partial: @escaping @MainActor (EnhancedWindowPartial) -> Void = { _ in }
  ) -> EnhancedSpeechCapture {
    EnhancedSpeechCapture(
      verifiedLoadState: {
        .ready(repositoryURL: URL(fileURLWithPath: "/verified/parakeet"))
      },
      makeInference: { inference },
      makeAudio: { _ in audio },
      windowPolicy: policy,
      windowPartial: partial
    )
  }

  @MainActor
  private final class WindowAudioSpy: EnhancedAudioCapturing {
    private var samples: [Float] = []
    private var levelHandler: (@MainActor (Float) -> Void)?
    private(set) var cancelCount = 0
    private(set) var releaseCount = 0

    var recordedSampleCount: Int { samples.count }

    func start(level: @escaping @MainActor (Float) -> Void) throws {
      levelHandler = level
    }

    func record(_ count: Int, value: Float) {
      samples.append(contentsOf: Array(repeating: value, count: count))
      levelHandler?(0.2)
    }

    func copySamples(in range: Range<Int>) -> [Float]? {
      range.upperBound <= samples.count ? Array(samples[range]) : nil
    }

    func stopAndTakeSamples() throws -> [Float] {
      samples
    }

    func cancel() {
      cancelCount += 1
    }

    func releaseResources() {
      releaseCount += 1
      samples = []
      levelHandler = nil
    }
  }

  @Test @MainActor
  func enhancedWindowBatchAudioCanBeRetriedOnceAfterAStuckDecode() async throws {
    let audio = WindowAudioSpy()
    let inference = WindowInferenceSpy()
    let firstDecode = Gate()
    inference.firstPlainDecodeGate = firstDecode
    let capture = makeWindowCapture(inference: inference, audio: audio, policy: .default)
    let source = AppleSpeechStreamingAdapter(engine: capture)
    try await source.start(provisional: { _ in }, level: { _ in })
    audio.record(500, value: 0.2)
    let finishing = Task { try await source.finish(stopOrigin: .toolbarAction(ContinuousClock().now)) }
    await firstDecode.waitUntilWaiting()
    let retry = try #require(source.takeRecognitionRetry())
    #expect(source.takeRecognitionRetry() == nil)
    finishing.cancel()
    await source.cancel()
    _ = try? await finishing.value
    #expect(!capture.hasActiveResources)
    #expect(audio.recordedSampleCount == 0)
    #expect(retry.audio.isAvailable)
    #expect(try await retry.run() == "plain transcript")
    #expect(try await retry.run() == nil)
    #expect(!retry.audio.isAvailable)
    #expect(inference.plainCalls.map(\.count) == [500, 500])
  }

  @Test @MainActor
  func enhancedWindowFastReplayTapKeepsAudioUntilAnUndrainedDecodeReleases() async throws {
    let audio = WindowAudioSpy()
    let inference = WindowInferenceSpy()
    let firstDecode = Gate()
    inference.firstPlainDecodeGate = firstDecode
    let capture = makeWindowCapture(inference: inference, audio: audio, policy: .default)
    let source = AppleSpeechStreamingAdapter(engine: capture)
    try await source.start(provisional: { _ in }, level: { _ in })
    audio.record(500, value: 0.2)
    let finishing = Task { try await source.finish() }
    await firstDecode.waitUntilWaiting()
    let retry = try #require(source.takeRecognitionRetry())
    let replay = try? await runWithinDictationDeadline(
      ContinuousClock().now.advanced(by: .seconds(1)), clock: .live
    ) {
      let text = try await retry.run()
      #expect(text == nil)
      return true
    }
    #expect(replay == true)
    #expect(retry.audio.isAvailable)
    #expect(inference.plainCalls.count == 1)
    finishing.cancel()
    await source.cancel()
    _ = try? await finishing.value
    #expect(try await retry.run() == "plain transcript")
    #expect(try await retry.run() == nil)
    #expect(!retry.audio.isAvailable)
    #expect(inference.plainCalls.count == 2)
  }

  @Test @MainActor
  func enhancedWindowDecodeFailureKeepsTheModelAndTheEngine() async throws {
    let audio = WindowAudioSpy()
    let inference = WindowInferenceSpy()
    inference.plainFailure = .failed
    var repairCount = 0
    var recommendCount = 0
    let capture = EnhancedSpeechCapture(
      verifiedLoadState: { .ready(repositoryURL: URL(fileURLWithPath: "/verified/parakeet")) },
      makeInference: { inference },
      makeAudio: { _ in audio },
      markRepairRequired: { _, _ in repairCount += 1 },
      recommendStandard: { recommendCount += 1 },
      windowPolicy: .default
    )
    let source = AppleSpeechStreamingAdapter(engine: capture)
    try await source.start(provisional: { _ in }, level: { _ in })
    audio.record(500, value: 0.2)
    await #expect(throws: EnhancedTestFailure.failed) { try await source.finish() }
    #expect(repairCount == 0)
    #expect(recommendCount == 0)
    let retry = try #require(source.takeRecognitionRetry())
    #expect(retry.audio.isAvailable)
    retry.audio.discard()
  }

  @MainActor
  private final class WindowInferenceSpy: EnhancedSpeechInferring {
    private(set) var windowCalls: [[Float]] = []
    private(set) var plainCalls: [[Float]] = []
    private(set) var loadCount = 0
    private(set) var cancelCount = 0
    private(set) var releaseCount = 0
    var plainText = "plain transcript"
    var failuresRemaining = 0
    var windowGate: Gate?
    var firstPlainDecodeGate: Gate?
    var plainFailure: EnhancedTestFailure?
    var respond: (Int, [Float]) throws -> EnhancedWindowTranscription = { _, _ in
      EnhancedWindowTranscription(text: "", words: [])
    }

    func load(from _: URL) async throws {
      loadCount += 1
    }

    func transcribe(_ samples: [Float]) async throws -> String {
      plainCalls.append(samples)
      if plainCalls.count == 1 { await firstPlainDecodeGate?.wait() }
      if let plainFailure { throw plainFailure }
      return plainText
    }

    func transcribeWithTimings(_ samples: [Float]) async throws -> EnhancedWindowTranscription {
      let index = windowCalls.count
      windowCalls.append(samples)
      if let windowGate { await windowGate.wait() }
      try Task.checkCancellation()
      if failuresRemaining > 0 {
        failuresRemaining -= 1
        throw EnhancedTestFailure.failed
      }
      return try respond(index, samples)
    }

    func cancel() async {
      cancelCount += 1
      await windowGate?.openGate()
      await firstPlainDecodeGate?.openGate()
    }

    func releaseResources() async {
      releaseCount += 1
    }
  }
#endif
