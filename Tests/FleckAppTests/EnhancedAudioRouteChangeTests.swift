@preconcurrency import AVFAudio
import AppKit
import Foundation
import Testing

@testable import FleckApp

#if CLEAN_DICTATION_ENHANCED_CANDIDATE
  @Test @MainActor
  func enhancedAudioRouteChangeMidCaptureContinuesTheSameSession() async throws {
    let fixture = try RouteChangeFixture(input: routeFormat(sampleRate: 48_000, channels: 1))
    try fixture.capture.start(level: { _ in })
    try fixture.engine.deliver(value: 0.25, frames: 4_800)

    fixture.engine.usableInputFormat = try routeFormat(sampleRate: 44_100, channels: 2)
    fixture.postConfigurationChange()
    try await waitForRoute { fixture.engine.startCount == 2 }
    try fixture.engine.deliver(value: -0.5, frames: 4_410)

    #expect(fixture.engine.tapFormats.map(\.sampleRate) == [48_000, 44_100])
    #expect(fixture.engine.tapFormats.map(\.channelCount) == [1, 2])
    #expect(fixture.interruptions.count == 0)
    let samples = try fixture.capture.stopAndTakeSamples()
    #expect(abs(samples.count - 3_200) <= 64)
    #expect(samples[200..<1_400].allSatisfy { abs($0 - 0.25) < 0.01 })
    #expect(samples[(samples.count - 1_400)..<(samples.count - 200)].allSatisfy { abs($0 + 0.5) < 0.01 })
  }

  @Test @MainActor
  func enhancedAudioRouteChangeWithNoInputLeftEndsTheCaptureAndKeepsItsAudio() async throws {
    let fixture = try RouteChangeFixture(input: routeFormat(sampleRate: 48_000, channels: 1))
    try fixture.capture.start(level: { _ in })
    try fixture.engine.deliver(value: 0.25, frames: 4_800)

    fixture.engine.usableInputFormat = nil
    fixture.postConfigurationChange()
    try await waitForRoute { fixture.interruptions.count == 1 }

    #expect(fixture.engine.startCount == 1)
    #expect(fixture.engine.tapInstalled == false)
    let samples = try fixture.capture.stopAndTakeSamples()
    #expect(abs(samples.count - 1_600) <= 64)
    #expect(samples[200..<1_400].allSatisfy { abs($0 - 0.25) < 0.01 })
  }

  @Test @MainActor
  func enhancedAudioRouteChangeThatCannotRestartEndsTheCaptureAndKeepsItsAudio() async throws {
    let fixture = try RouteChangeFixture(input: routeFormat(sampleRate: 48_000, channels: 1))
    try fixture.capture.start(level: { _ in })
    try fixture.engine.deliver(value: 0.25, frames: 4_800)

    fixture.engine.startError = RouteChangeTestError.startFailed
    fixture.postConfigurationChange()
    try await waitForRoute { fixture.interruptions.count == 1 }

    #expect(fixture.engine.tapInstalled == false)
    let samples = try fixture.capture.stopAndTakeSamples()
    #expect(abs(samples.count - 1_600) <= 64)
  }

  @Test @MainActor
  func enhancedAudioSleepEndsTheCaptureAndKeepsItsAudio() async throws {
    let fixture = try RouteChangeFixture(input: routeFormat(sampleRate: 48_000, channels: 1))
    try fixture.capture.start(level: { _ in })
    try fixture.engine.deliver(value: 0.25, frames: 4_800)

    fixture.workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    try await waitForRoute { fixture.interruptions.count == 1 }

    #expect(fixture.engine.startCount == 1)
    #expect(fixture.engine.tapInstalled == false)
    let samples = try fixture.capture.stopAndTakeSamples()
    #expect(abs(samples.count - 1_600) <= 64)
  }

  @Test @MainActor
  func enhancedAudioRecordsTheChosenMicrophoneAndNeverStartsTheMacsInput() throws {
    let microphone = try FakeChosenMicrophone(sampleRate: 24_000, channels: 3)
    let fixture = try RouteChangeFixture(
      input: routeFormat(sampleRate: 48_000, channels: 1), microphone: microphone
    )
    #expect(fixture.capture.selectMicrophone(savedUID: "usb") == .selected(uid: "usb"))
    try fixture.capture.start(level: { _ in })
    microphone.deliver(0.25, seconds: 0.25)

    let samples = try fixture.capture.stopAndTakeSamples()
    #expect(abs(samples.count - 4_000) <= 64)
    #expect(samples[200..<3_800].allSatisfy { abs($0 - 0.25) < 0.01 })
    #expect(fixture.engine.formatRequests == 0)
    #expect(fixture.engine.startCount == 0)
  }

  @Test @MainActor
  func enhancedAudioKeepsRecordingOnTheMacsInputWhenTheChosenMicrophoneIsLost() async throws {
    let microphone = try FakeChosenMicrophone(sampleRate: 48_000, channels: 1)
    let fixture = try RouteChangeFixture(
      input: routeFormat(sampleRate: 44_100, channels: 2), microphone: microphone
    )
    _ = fixture.capture.selectMicrophone(savedUID: "usb")
    try fixture.capture.start(level: { _ in })
    microphone.deliver(0.25, seconds: 0.15)
    microphone.lose()
    try await waitForRoute { fixture.engine.startCount == 1 }
    try fixture.engine.deliver(value: -0.5, frames: 4_410)

    #expect(fixture.interruptions.count == 0)
    #expect(microphone.stopCount == 1)
    fixture.engine.usableInputFormat = try routeFormat(sampleRate: 48_000, channels: 1)
    fixture.postConfigurationChange()
    try await waitForRoute { fixture.engine.startCount == 2 }

    let samples = try fixture.capture.stopAndTakeSamples()
    #expect(abs(samples.count - 4_000) <= 96)
    #expect(samples[200..<2_200].allSatisfy { abs($0 - 0.25) < 0.01 })
    #expect(samples[(samples.count - 1_300)..<(samples.count - 200)].allSatisfy { abs($0 + 0.5) < 0.01 })
  }

  @Test @MainActor
  func enhancedAudioKeepsWhatItHeardWhenNoMicrophoneIsLeft() async throws {
    let microphone = try FakeChosenMicrophone()
    let fixture = try RouteChangeFixture(
      input: routeFormat(sampleRate: 48_000, channels: 1), microphone: microphone
    )
    fixture.engine.usableInputFormat = nil
    _ = fixture.capture.selectMicrophone(savedUID: "usb")
    try fixture.capture.start(level: { _ in })
    microphone.deliver(0.25, seconds: 0.15)
    microphone.lose()
    try await waitForRoute { fixture.interruptions.count == 1 }

    let samples = try fixture.capture.stopAndTakeSamples()
    #expect(abs(samples.count - 2_400) <= 64)
    #expect(samples[200..<2_200].allSatisfy { abs($0 - 0.25) < 0.01 })
  }

  @Test(arguments: [true, false]) @MainActor
  func enhancedAudioUsesTheMacsInputWhenTheChosenMicrophoneCannotRecord(isPresent: Bool) throws {
    let fixture = try RouteChangeFixture(
      input: routeFormat(sampleRate: 48_000, channels: 1),
      microphone: isPresent ? FakeChosenMicrophone(startFails: true) : nil
    )
    _ = fixture.capture.selectMicrophone(savedUID: "usb")
    try fixture.capture.start(level: { _ in })
    try fixture.engine.deliver(value: 0.25, frames: 4_800)

    #expect(fixture.engine.startCount == 1)
    #expect(abs(try fixture.capture.stopAndTakeSamples().count - 1_600) <= 64)
  }

  private enum RouteChangeTestError: Error {
    case startFailed
  }

  private final class RouteInterruptionCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func increment() { lock.withLock { value += 1 } }
  }

  @MainActor
  private final class RouteChangeFixture {
    let engine: FakeEnhancedAudioInputEngine
    let center = NotificationCenter()
    let workspace = NotificationCenter()
    let interruptions = RouteInterruptionCounter()
    let capture: EnhancedSystemAudioCapture

    init(input: AVAudioFormat, microphone: FakeChosenMicrophone? = nil) throws {
      engine = FakeEnhancedAudioInputEngine(input: input)
      capture = try EnhancedSystemAudioCapture(
        configuration: .inference,
        engine: engine,
        notificationCenter: center,
        workspaceCenter: workspace,
        openMicrophone: { _ in microphone }
      )
      let interruptions = interruptions
      _ = center.addObserver(
        forName: .fleckDictationAudioInputInterrupted,
        object: nil,
        queue: nil
      ) { _ in interruptions.increment() }
    }

    func postConfigurationChange() {
      center.post(name: .AVAudioEngineConfigurationChange, object: engine)
    }
  }

  @MainActor
  private final class FakeEnhancedAudioInputEngine: EnhancedAudioInputEngine {
    private var inputFormat: AVAudioFormat?
    private(set) var formatRequests = 0
    var usableInputFormat: AVAudioFormat? {
      get {
        formatRequests += 1
        return inputFormat
      }
      set { inputFormat = newValue }
    }
    var startError: Error?
    private(set) var startCount = 0
    private(set) var tapFormats: [AVAudioFormat] = []
    private var tap: AVAudioNodeTapBlock?

    init(input: AVAudioFormat) {
      inputFormat = input
    }

    var configurationChangeSender: AnyObject { self }
    var tapInstalled: Bool { tap != nil }

    func installTap(format: AVAudioFormat, block: @escaping AVAudioNodeTapBlock) {
      tapFormats.append(format)
      tap = block
    }

    func removeTap() {
      tap = nil
    }

    func start() throws {
      if let startError { throw startError }
      startCount += 1
    }

    func stop() {}

    func deliver(value: Float, frames: AVAudioFrameCount) throws {
      let tap = try #require(tap)
      let format = try #require(tapFormats.last)
      let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
      buffer.frameLength = frames
      let channels = try #require(buffer.floatChannelData)
      for channel in 0..<Int(format.channelCount) {
        for frame in 0..<Int(frames) {
          channels[channel][frame] = value
        }
      }
      tap(buffer, AVAudioTime(sampleTime: 0, atRate: format.sampleRate))
    }
  }

  private func routeFormat(sampleRate: Double, channels: AVAudioChannelCount) throws -> AVAudioFormat {
    try #require(
      AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: sampleRate,
        channels: channels,
        interleaved: false
      )
    )
  }

  @MainActor
  private func waitForRoute(_ condition: @MainActor () -> Bool) async throws {
    for _ in 0..<200 {
      if condition() { return }
      await Task.yield()
    }
    #expect(condition())
  }
#endif
