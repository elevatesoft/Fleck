@preconcurrency import AVFAudio
import Foundation
import Speech
import Testing

@testable import FleckApp

@Test(arguments: [8_000.0, 16_000, 24_000, 44_100, 48_000, 96_000], [1, 2, 3, 8])
func chosenMicrophoneHearsEveryChannelAtEveryRate(sampleRate: Double, channels: Int) throws {
  for speaking in 0..<channels {
    var stream = try #require(ChosenMicrophoneStream(sampleRate: sampleRate))
    var buffers: [AVAudioPCMBuffer] = []
    let frames = Int(sampleRate / 100)
    for _ in 0..<25 {
      var slice = [Float](repeating: 0, count: frames * channels)
      for frame in 0..<frames { slice[frame * channels + speaking] = 0.8 }
      try stream.append(slice, channels: channels, sampleRate: sampleRate) { buffers.append($0) }
    }
    #expect(buffers.map { Int($0.frameLength) } == [Int(sampleRate / 10), Int(sampleRate / 10)])
    try stream.flush { buffers.append($0) }

    let samples = buffers.flatMap(monoSamples)
    #expect(samples.count == frames * 25)
    #expect(samples.allSatisfy { abs($0 - 0.8 / Float(channels)) < 0.000_1 })
    #expect(buffers.allSatisfy { $0.format.sampleRate == sampleRate && $0.format.channelCount == 1 })
  }
}

@Test func chosenMicrophoneKeepsItsRateWhenTheDeviceChangesRate() throws {
  var stream = try #require(ChosenMicrophoneStream(sampleRate: 48_000))
  var buffers: [AVAudioPCMBuffer] = []
  for rate in [48_000.0, 24_000, 44_100] {
    for slice in 0..<50 {
      let frames = Int(rate / 100)
      let tone = (0..<frames).map { frame in
        0.5 * Float(sin(2 * .pi * 440 * Double(slice * frames + frame) / rate))
      }
      try stream.append(tone, channels: 1, sampleRate: rate) { buffers.append($0) }
    }
  }
  try stream.flush { buffers.append($0) }

  let samples = buffers.flatMap(monoSamples)
  #expect(abs(samples.count - 72_000) < 500)
  #expect(buffers.allSatisfy { $0.format.sampleRate == 48_000 })
  for start in [6_000, 30_000, 54_000] {
    let part = samples[start..<(start + 12_000)]
    let crossings = zip(part, part.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
    #expect(abs(crossings - 220) <= 4)
    #expect(abs((part.map { $0 * $0 }.reduce(0, +) / 12_000).squareRoot() - 0.353_6) < 0.01)
  }
}

@Test func standardSpeechRecordsTheChosenMicrophoneAndNeverOpensTheMacsInput() async throws {
  let microphone = try FakeChosenMicrophone(sampleRate: 24_000, channels: 2)
  let engine = InputGuardingAudioEngine()
  let recognizer = try #require(FakeSpeechRecognizer(locale: Locale(identifier: "en-US")))
  let levels = LockedValue<[Float]>([])
  let session = LegacyAppleSpeechSession(
    microphoneUID: "usb",
    microphoneSelectionChanged: { _ in },
    makeAudioEngine: { engine },
    makeRecognizer: { recognizer },
    openMicrophone: { $0 == "usb" ? microphone : nil }
  )

  try await session.start(provisional: nil) { level in levels.withLock { $0.append(level) } }
  microphone.deliver(0.25, seconds: 0.35)
  let finish = Task { try await session.finish() }
  try await waitUntil { microphone.stopCount > 0 }
  recognizer.end()
  _ = try await finish.value
  try await waitUntil { levels.withLock { !$0.isEmpty } }

  #expect(levels.withLock { $0.allSatisfy { abs($0 - 0.25) < 0.001 } })
  #expect(engine.inputRequests == 0)
  await session.releaseResources()
}

@Test func standardSpeechReportsALostMicrophoneAndKeepsWhatItHeard() async throws {
  let microphone = try FakeChosenMicrophone(sampleRate: 48_000, channels: 1)
  let recognizer = try #require(FakeSpeechRecognizer(locale: Locale(identifier: "en-US")))
  let levels = LockedValue<[Float]>([])
  let reports = LockedValue(0)
  let engine = InputGuardingAudioEngine()
  let session = LegacyAppleSpeechSession(
    microphoneUID: "usb",
    microphoneSelectionChanged: { _ in },
    makeAudioEngine: { engine },
    makeRecognizer: { recognizer },
    openMicrophone: { _ in microphone },
    microphoneLost: { reports.withLock { $0 += 1 } }
  )

  try await session.start(provisional: nil) { level in levels.withLock { $0.append(level) } }
  microphone.deliver(0.5, seconds: 0.05)
  microphone.lose()
  #expect(reports.withLock { $0 } == 1)
  #expect(!recognizer.wasCancelled)

  let finish = Task { try await session.finish() }
  try await waitUntil { microphone.stopCount > 0 }
  recognizer.end()
  _ = try await finish.value
  try await waitUntil { levels.withLock { !$0.isEmpty } }
  #expect(levels.withLock { $0.allSatisfy { abs($0 - 0.5) < 0.001 } })
  #expect(!recognizer.wasCancelled)
  await session.releaseResources()
}

@Test func standardSpeechKeepsTheLastWordWhenLosingTheMicrophoneEndsAHold() async throws {
  let microphone = try FakeChosenMicrophone(sampleRate: 48_000, channels: 1)
  let recognizer = try #require(FakeSpeechRecognizer(locale: Locale(identifier: "en-US")))
  let levels = LockedValue<[Float]>([])
  let hold = DictationHoldAuthorization()
  let engine = InputGuardingAudioEngine()
  let session = LegacyAppleSpeechSession(
    microphoneUID: "usb",
    microphoneSelectionChanged: { _ in },
    makeAudioEngine: { engine },
    makeRecognizer: { recognizer },
    openMicrophone: { _ in microphone },
    microphoneLost: { hold.stopAudio() }
  )

  await session.configureHoldAuthorization(hold)
  try await session.start(provisional: nil) { level in levels.withLock { $0.append(level) } }
  hold.accept()
  microphone.deliver(0.5, seconds: 0.05)
  microphone.lose()
  let finish = Task { try await session.finish() }
  try await waitUntil { microphone.stopCount > 0 }
  recognizer.end()
  _ = try await finish.value
  try await waitUntil { levels.withLock { !$0.isEmpty } }
  #expect(levels.withLock { $0.allSatisfy { abs($0 - 0.5) < 0.001 } })
  await session.releaseResources()
}

@Test func dictationNeverClearsTheSavedMicrophone() throws {
  let source = try String(
    contentsOf: URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Sources/FleckApp/FleckApp.swift"),
    encoding: .utf8
  )
  #expect(source.contains("preferences.dictationMicrophoneUID"))
  #expect(!source.contains("dictationMicrophoneUID = nil"))
}

/// A microphone made of numbers that uses the real mixing and buffering.
final class FakeChosenMicrophone: ChosenMicrophoneInput, @unchecked Sendable {
  struct StartFailed: Error {}

  let format: AVAudioFormat
  private let channels: Int
  private let startFails: Bool
  private let lock = NSLock()
  private var stream: ChosenMicrophoneStream
  private var tap: AVAudioNodeTapBlock?
  private var lost: (@Sendable () -> Void)?
  private var stops = 0

  init(sampleRate: Double = 48_000, channels: Int = 1, startFails: Bool = false) throws {
    stream = try #require(ChosenMicrophoneStream(sampleRate: sampleRate))
    format = stream.format
    self.channels = channels
    self.startFails = startFails
  }

  var stopCount: Int { lock.withLock { stops } }

  func start(tap: @escaping AVAudioNodeTapBlock, lost: @escaping @Sendable () -> Void) throws {
    if startFails { throw StartFailed() }
    self.tap = tap
    self.lost = lost
  }

  func deliver(_ value: Float, seconds: Double) {
    let count = Int(format.sampleRate * seconds) * channels
    try? stream.append(
      [Float](repeating: value, count: count), channels: channels, sampleRate: format.sampleRate
    ) { tap?($0, AVAudioTime(hostTime: 0)) }
  }

  func lose() {
    flush()
    lost?()
  }

  func stop() {
    flush()
    tap = nil
    lock.withLock { stops += 1 }
  }

  private func flush() {
    if let tap { try? stream.flush { tap($0, AVAudioTime(hostTime: 0)) } }
  }
}

private final class InputGuardingAudioEngine: AVAudioEngine, @unchecked Sendable {
  private(set) var inputRequests = 0

  override var inputNode: AVAudioInputNode {
    inputRequests += 1
    return super.inputNode
  }
}

private final class FakeSpeechRecognizer: SFSpeechRecognizer, @unchecked Sendable {
  private final class RecognitionTask: SFSpeechRecognitionTask, @unchecked Sendable {
    let cancelRequested = LockedValue(false)
    override func cancel() { cancelRequested.withLock { $0 = true } }
  }

  private let task = RecognitionTask()
  private let handler = LockedValue<((SFSpeechRecognitionResult?, Error?) -> Void)?>(nil)

  var wasCancelled: Bool { task.cancelRequested.withLock { $0 } }

  override var supportsOnDeviceRecognition: Bool {
    get { true }
    set {}
  }

  override func recognitionTask(
    with _: SFSpeechRecognitionRequest,
    resultHandler: @escaping (SFSpeechRecognitionResult?, Error?) -> Void
  ) -> SFSpeechRecognitionTask {
    handler.withLock { $0 = resultHandler }
    return task
  }

  func end() {
    handler.withLock { $0 }?(nil, NSError(domain: "FakeSpeechRecognizer", code: 1_110))
  }
}

private final class LockedValue<Value>: @unchecked Sendable {
  private let lock = NSLock()
  private var value: Value

  init(_ value: Value) { self.value = value }

  func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
    lock.lock()
    defer { lock.unlock() }
    return try body(&value)
  }
}

private func monoSamples(_ buffer: AVAudioPCMBuffer) -> [Float] {
  Array(UnsafeBufferPointer(start: buffer.floatChannelData?[0], count: Int(buffer.frameLength)))
}

private func waitUntil(_ condition: () -> Bool) async throws {
  for _ in 0..<2_000 {
    if condition() { return }
    try await Task.sleep(for: .milliseconds(1))
  }
  #expect(condition())
}
