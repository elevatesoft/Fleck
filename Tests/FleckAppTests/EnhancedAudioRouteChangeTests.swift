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

    init(input: AVAudioFormat) throws {
      engine = FakeEnhancedAudioInputEngine(input: input)
      capture = try EnhancedSystemAudioCapture(
        configuration: .inference,
        engine: engine,
        notificationCenter: center,
        workspaceCenter: workspace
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
    var usableInputFormat: AVAudioFormat?
    var startError: Error?
    private(set) var startCount = 0
    private(set) var tapFormats: [AVAudioFormat] = []
    private var tap: AVAudioNodeTapBlock?

    init(input: AVAudioFormat) {
      usableInputFormat = input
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
