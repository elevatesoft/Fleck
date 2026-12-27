#if os(macOS)
import Combine
import Foundation
import Testing

@testable import FleckApp

@Test func FleckPillLiveSweepCoversTheEntireRailThenRestsBeforeTheNextPass() {
  let rail = FleckPillMotion.liveGlintRange
  #expect(rail.lowerBound == 76)
  #expect(rail.upperBound == 148)
  #expect((rail.upperBound - rail.lowerBound) * FleckPillGeometry.artworkScale == 54)
  let period = FleckPillMotion.liveGlintPeriod
  let rest = FleckPillMotion.liveGlintRest
  let cycle = FleckPillMotion.liveGlintCycle
  #expect(abs(rest - 1) < 1e-10)
  #expect(abs(cycle - (period + rest)) < 1e-10)
  let start = FleckPillLivePresentationModel.flattenDuration
  for hz in [60, 120] {
    let frames = Int((period * Double(hz)).rounded())
    for index in 1..<frames {
      let progress = Double(index) / Double(frames)
      let sample = FleckPillMotion.processingGlint(at: start + progress * period)
      let repeated = FleckPillMotion.processingGlint(at: start + progress * period + 5 * cycle)
      #expect(abs(sample.position - progress) < 1e-10)
      #expect(sample.opacity > 0)
      #expect(abs(sample.position - repeated.position) < 1e-10)
      #expect(abs(sample.opacity - repeated.opacity) < 1e-10)
    }
    #expect(FleckPillMotion.processingGlint(at: start + period).opacity < 1e-10)
    let restFrames = Int((rest * Double(hz)).rounded())
    for index in 0..<restFrames {
      let sample = FleckPillMotion.processingGlint(at: start + period + Double(index) / Double(hz))
      #expect(sample.opacity == 0)
    }
    let easeIn = FleckPillMotion.processingGlint(at: start + cycle + 1 / Double(hz))
    #expect(easeIn.opacity > 0 && easeIn.opacity < 0.2)
  }
}

@Test @MainActor func FleckPillPublishedScheduleTracksEveryLifecycleStep() {
  let model = FleckPillLivePresentationModel()
  let session = UUID()
  var now = 10.0
  var frameChanges = 0
  let token = model.frames.objectWillChange.sink { frameChanges += 1 }
  defer { token.cancel() }
  func check() {
    #expect(model.schedule == FleckPillSchedule(
      needsAnimation: model.needsAnimation, sweepStart: model.compositorSweepStart))
  }
  func advance(_ seconds: Double, energy: Double) {
    for _ in 0..<Int(seconds * 144) {
      now += 1.0 / 144
      model.tick(at: now, displayedEnergy: energy, reduceMotion: false)
      check()
    }
  }
  model.presentStandby(at: now, renderedFrame: nil, animated: false, reduceMotion: false)
  check()
  model.presentArming(sessionID: session, at: now, reduceMotion: false)
  check()
  advance(0.4, energy: 0)
  model.presentListening(sessionID: session, at: now, displayedEnergy: 0, reduceMotion: false)
  advance(0.4, energy: 0)
  #expect(!model.schedule.needsAnimation)
  model.presentListening(sessionID: session, at: now, displayedEnergy: 0.5, reduceMotion: false)
  check()
  let before = frameChanges
  advance(0.5, energy: 0.5)
  #expect(frameChanges > before)
  #expect(model.schedule.needsAnimation)
  model.presentProcessing(sessionID: session, at: now, renderedFrame: model.frame,
                          displayedEnergy: 0, reduceMotion: false)
  check()
  advance(1, energy: 0)
  #expect(model.schedule.sweepStart != nil)
  model.presentStandby(at: now, renderedFrame: model.frame, animated: true, reduceMotion: false)
  check()
  advance(0.5, energy: 0)
  #expect(model.state == .standby)
  #expect(model.schedule == FleckPillSchedule(needsAnimation: false, sweepStart: nil))
}

@Test @MainActor func FleckPillCompositorOwnsOnlySettledProcessing() {
  let model = FleckPillLivePresentationModel()
  let session = UUID()
  model.presentListening(sessionID: session, at: 0, displayedEnergy: 0.6, reduceMotion: false)
  model.tick(at: 1, displayedEnergy: 0.6)
  func process(_ time: Double) {
    model.presentProcessing(sessionID: session, at: time, renderedFrame: model.frame,
                            displayedEnergy: 0, reduceMotion: false)
  }
  process(1)
  #expect(model.compositorSweepStart == nil)
  model.tick(at: 1.4, displayedEnergy: 0)
  let start = model.compositorSweepStart
  #expect(start == 1 + FleckPillLivePresentationModel.flattenDuration)
  process(1.8)
  process(3.5)
  #expect(model.compositorSweepStart == start)
  model.presentStandby(at: 4, renderedFrame: model.frame, animated: true, reduceMotion: false)
  #expect(model.compositorSweepStart == nil)
  #expect(model.needsAnimation)
  model.tick(at: 4.5, displayedEnergy: 0)
  #expect(model.state == .standby)
}

@Test func FleckPillTimelineScheduleHasNoFixedCeilingOutsideReduceMotion() {
  #expect(FleckPillTimelineSchedule.minimumInterval(reduceMotion: false) == nil)
  #expect(FleckPillTimelineSchedule.minimumInterval(reduceMotion: true) == 1.0 / 15)
  #expect(FleckPillTimelineSchedule.isPaused(needsAnimation: false))
  #expect(!FleckPillTimelineSchedule.isPaused(needsAnimation: true))
}

@Test @MainActor func FleckPillTimelinePausesWheneverNothingIsAnimating() {
  let model = FleckPillLivePresentationModel()
  let session = UUID()
  var now = 10.0
  func paused() -> Bool {
    FleckPillTimelineSchedule.isPaused(needsAnimation: model.needsAnimation)
  }
  func advance(_ seconds: Double, energy: Double) {
    for _ in 0..<Int(seconds * 120) {
      now += 1.0 / 120
      model.tick(at: now, displayedEnergy: energy, reduceMotion: false)
    }
  }

  #expect(paused())
  model.presentStandby(at: now, renderedFrame: nil, animated: false, reduceMotion: false)
  #expect(paused())

  model.presentArming(sessionID: session, at: now, reduceMotion: false)
  #expect(!paused())
  advance(0.4, energy: 0)
  #expect(model.state == .arming)
  #expect(paused())

  model.presentListening(sessionID: session, at: now, displayedEnergy: 0, reduceMotion: false)
  #expect(!paused())
  advance(0.4, energy: 0)
  #expect(model.state == .listening)
  #expect(paused())

  model.presentListening(sessionID: session, at: now, displayedEnergy: 0.5, reduceMotion: false)
  #expect(!paused())
  advance(0.5, energy: 0.5)
  #expect(!paused())
  advance(0.1, energy: 0)
  #expect(paused())

  model.presentProcessing(
    sessionID: session,
    at: now,
    renderedFrame: model.frame,
    displayedEnergy: 0,
    reduceMotion: false
  )
  advance(1, energy: 0)
  #expect(!paused())

  model.close(at: now, renderedFrame: model.frame, reduceMotion: false)
  advance(0.5, energy: 0)
  #expect(model.state == .hidden)
  #expect(paused())
}

@Test @MainActor func FleckPillReduceMotionProcessingDoesNotKeepTheTimelineRunning() {
  let model = FleckPillLivePresentationModel()
  let session = UUID()
  let now = 10.0
  model.presentArming(sessionID: session, at: now, reduceMotion: true)
  model.presentProcessing(
    sessionID: session,
    at: now,
    renderedFrame: model.frame,
    displayedEnergy: 0,
    reduceMotion: true
  )
  #expect(model.state == .processing)
  #expect(FleckPillTimelineSchedule.isPaused(needsAnimation: model.needsAnimation))
}

@Test @MainActor func FleckPillAudioLevelOnlyAddsAFrameUpdateWhenTheTimelineCannotCoverIt() {
  let model = FleckPillLivePresentationModel()
  let session = UUID()
  var now = 10.0
  model.presentArming(sessionID: session, at: now, reduceMotion: false)
  #expect(model.needsFrameUpdateForAudioLevel(timelineDriven: true, reduceMotion: false))

  model.presentListening(sessionID: session, at: now, displayedEnergy: 0.5, reduceMotion: false)
  for _ in 0..<60 {
    now += 1.0 / 120
    model.tick(at: now, displayedEnergy: 0.5, reduceMotion: false)
  }
  #expect(model.state == .listening)
  #expect(model.needsAnimation)
  #expect(!model.needsFrameUpdateForAudioLevel(timelineDriven: true, reduceMotion: false))
  #expect(model.needsFrameUpdateForAudioLevel(timelineDriven: false, reduceMotion: false))
  #expect(model.needsFrameUpdateForAudioLevel(timelineDriven: true, reduceMotion: true))

  now += 1.0 / 120
  model.tick(at: now, displayedEnergy: 0, reduceMotion: false)
  #expect(model.needsAnimation)
  for _ in 0...Int((FleckPillMotion.liveLevelRelease * 120).rounded(.up)) {
    now += 1.0 / 120
    model.tick(at: now, displayedEnergy: 0, reduceMotion: false)
  }
  #expect(model.frame.level == 0)
  #expect(!model.needsAnimation)
  #expect(model.needsFrameUpdateForAudioLevel(timelineDriven: true, reduceMotion: false))
}

@Test @MainActor func FleckPillLiveLevelGlidesBetweenAudioUpdatesOnTheDisplayClock() {
  let model = FleckPillLivePresentationModel()
  let session = UUID()
  var now = 10.0
  model.presentListening(sessionID: session, at: now, displayedEnergy: 0.2, reduceMotion: false)
  var previous = model.frame.level ?? 0
  var previousPhase = model.frame.phase
  var largestStep = 0.0
  for index in 0..<144 {
    now += 1.0 / 144
    let target = index < 72 ? 0.8 : 0.3
    model.tick(at: now, displayedEnergy: target, reduceMotion: false)
    let level = try! #require(model.frame.level)
    largestStep = max(largestStep, abs(level - previous))
    #expect(model.frame.phase > previousPhase)
    previous = level
    previousPhase = model.frame.phase
  }
  #expect(largestStep < 0.6 * 0.5)
  #expect(abs(previous - 0.3) < 1e-9)
  #expect(abs(model.frame.phase - FleckPillMotion.liveWavePhaseRate) < 0.1)
}

@Test @MainActor func FleckPillLiveLevelAttacksFromSettledSilenceWithoutJumping() {
  let model = FleckPillLivePresentationModel()
  let session = UUID()
  model.presentListening(sessionID: session, at: 10, displayedEnergy: 0, reduceMotion: false)
  model.tick(at: 10.5, displayedEnergy: 0, reduceMotion: false)
  #expect(model.frame.level == 0)
  #expect(!model.needsAnimation)

  let wake = 12.0
  model.tick(at: wake, displayedEnergy: 0.8, reduceMotion: false)
  #expect(model.frame.energy == 0.8)
  #expect(model.frame.level == 0)
  #expect(model.needsAnimation)
  model.tick(at: wake + FleckPillMotion.liveLevelAttack / 2, displayedEnergy: 0.8, reduceMotion: false)
  let midway = model.frame.level ?? 0
  #expect(midway > 0.1 && midway < 0.7)
  model.tick(at: wake + FleckPillMotion.liveLevelAttack + 1.0 / 120, displayedEnergy: 0.8, reduceMotion: false)
  #expect(model.frame.level == 0.8)

  model.tick(at: wake + 2, displayedEnergy: 0, reduceMotion: false)
  #expect(model.frame.level == 0)
  #expect(!model.needsAnimation)
}

@Test @MainActor func FleckPillRedundantAudioTicksDoNotChangeTheWavePhase() {
  func session(extraAudioTicks: Bool) -> FleckPillArtworkFrame {
    let model = FleckPillLivePresentationModel()
    let id = UUID()
    var now = 10.0
    model.presentArming(sessionID: id, at: now, reduceMotion: false)
    model.presentListening(sessionID: id, at: now, displayedEnergy: 0.5, reduceMotion: false)
    for slot in 0..<360 {
      now += 1.0 / 120
      if extraAudioTicks, slot % 4 == 0 {
        model.presentListening(sessionID: id, at: now, displayedEnergy: 0.5, reduceMotion: false)
      }
      model.tick(at: now, displayedEnergy: 0.5, reduceMotion: false)
    }
    return model.frame
  }

  let timelineOnly = session(extraAudioTicks: false)
  let withAudioTicks = session(extraAudioTicks: true)
  #expect(timelineOnly.phase > 1)
  #expect(abs(timelineOnly.phase - withAudioTicks.phase) < 1e-6)
  #expect(timelineOnly.energy == withAudioTicks.energy)
  #expect(timelineOnly.expansion == withAudioTicks.expansion)
  #expect(timelineOnly.signalOpacity == withAudioTicks.signalOpacity)
}
#endif
