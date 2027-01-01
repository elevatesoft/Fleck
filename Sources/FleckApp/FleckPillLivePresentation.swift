#if os(macOS)
import AppKit
import Combine
import Foundation
import QuartzCore
import SwiftUI

struct FleckPillRenderSnapshot: Equatable, Sendable {
  let frame: FleckPillArtworkFrame
  let generation: UInt64
  let sessionID: UUID?
}

final class FleckPillRenderReceipt: @unchecked Sendable {
  private let lock = NSLock()
  private var lastSnapshot: FleckPillRenderSnapshot?

  func record(_ frame: FleckPillArtworkFrame, generation: UInt64, sessionID: UUID?) {
    lock.lock()
    defer { lock.unlock() }
    guard generation >= (lastSnapshot?.generation ?? 0) else { return }
    lastSnapshot = FleckPillRenderSnapshot(
      frame: frame,
      generation: generation,
      sessionID: sessionID
    )
  }

  func snapshot(for sessionID: UUID) -> FleckPillRenderSnapshot? {
    lock.lock()
    defer { lock.unlock() }
    guard lastSnapshot?.sessionID == sessionID else { return nil }
    return lastSnapshot
  }
}

enum FleckPillTimelineSchedule {
  static let reduceMotionInterval = 1.0 / 15

  static func minimumInterval(reduceMotion: Bool) -> Double? {
    reduceMotion ? reduceMotionInterval : nil
  }

  static func isPaused(needsAnimation: Bool) -> Bool {
    !needsAnimation
  }
}

struct FleckPillDisplayLinkDriver: NSViewRepresentable {
  let isPaused: Bool
  let reduceMotion: Bool
  let onFrame: @MainActor () -> Void

  static func frameRateRange(for screen: NSScreen?, reduceMotion: Bool) -> CAFrameRateRange {
    if reduceMotion {
      let rate = Float(1 / FleckPillTimelineSchedule.reduceMotionInterval)
      return CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
    }
    let reportedRate = screen?.maximumFramesPerSecond ?? 0
    let maximum = Float(reportedRate > 0 ? reportedRate : 60)
    return CAFrameRateRange(minimum: min(80, maximum), maximum: maximum, preferred: maximum)
  }

  final class Host: NSView {
    private var link: CADisplayLink?
    var isPaused = true { didSet { link?.isPaused = isPaused } }
    var reduceMotion = false { didSet { if oldValue != reduceMotion { configureRate() } } }
    var onFrame: @MainActor () -> Void = {}

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stop()
      guard let window else { return }
      let link = displayLink(target: self, selector: #selector(step(_:)))
      link.isPaused = isPaused
      link.add(to: .main, forMode: .common)
      self.link = link
      let notifications = NotificationCenter.default
      notifications.addObserver(
        self, selector: #selector(screenChanged(_:)), name: NSWindow.didChangeScreenNotification, object: window
      )
      notifications.addObserver(
        self, selector: #selector(screenChanged(_:)), name: NSApplication.didChangeScreenParametersNotification, object: nil
      )
      configureRate()
    }

    func stop() {
      let notifications = NotificationCenter.default
      notifications.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: nil)
      notifications.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
      link?.invalidate()
      link = nil
    }

    @objc private func screenChanged(_ notification: Notification) {
      configureRate()
    }

    private func configureRate() {
      link?.preferredFrameRateRange = FleckPillDisplayLinkDriver.frameRateRange(
        for: window?.screen, reduceMotion: reduceMotion
      )
    }

    @objc private func step(_ link: CADisplayLink) {
      MainActor.assumeIsolated { onFrame() }
    }
  }

  func makeNSView(context: Context) -> Host { Host() }

  static func dismantleNSView(_ host: Host, coordinator: Void) {
    host.stop()
  }

  func updateNSView(_ host: Host, context: Context) {
    host.onFrame = onFrame
    host.reduceMotion = reduceMotion
    host.isPaused = isPaused
  }
}

enum FleckPillLiveState: Equatable {
  case hidden
  case standby
  case opening
  case arming
  case listening
  case processing
  case closing
}

struct FleckPillSchedule: Equatable {
  let needsAnimation: Bool
  let sweepStart: TimeInterval?
  var isFading = false
}

struct FleckPillFadeFrame: Equatable {
  let artwork: FleckPillArtworkFrame?
  let opacity: Double
}

@MainActor
final class FleckPillFrameStore: ObservableObject {
  @Published fileprivate(set) var frame = FleckPillArtworkFrame(
    expansion: 0,
    energy: 0,
    phase: 0,
    activationMix: 0,
    processingMix: 0,
    signalOpacity: 0,
    glint: 0,
    glintOpacity: 0
  )
  @Published fileprivate(set) var fade: FleckPillFadeFrame?
}

@MainActor
final class FleckPillLivePresentationModel: ObservableObject {
  static let openDuration = 0.30
  nonisolated static let flattenDuration = 0.31
  nonisolated static let closeDuration = 0.33

  struct Tween {
    let from: Double
    let to: Double
    let start: TimeInterval
    let duration: TimeInterval

    func value(at now: TimeInterval) -> Double {
      guard duration > 0 else { return to }
      let progress = FleckPillGeometry.smooth((now - start) / duration)
      return FleckPillGeometry.mix(from, to, progress)
    }

  }

  let frames = FleckPillFrameStore()
  private(set) var frame: FleckPillArtworkFrame {
    get { frames.frame }
    set { frames.frame = newValue }
  }
  @Published private(set) var state: FleckPillLiveState = .hidden
  @Published private(set) var schedule = FleckPillSchedule(needsAnimation: false, sweepStart: nil)

  let renderReceipt = FleckPillRenderReceipt()
  private(set) var sessionID: UUID?
  private(set) var renderGeneration: UInt64 = 0
  private(set) var lifecycleGeneration: UInt64 = 0
  private var currentPhaseRank = -1
  private var expansionTween: Tween?
  private var signalOpacityTween: Tween?
  private var activationTween: Tween?
  private var processingTween: Tween?
  private var accumulatedPhase = 0.0
  private var levelFrom = 0.0
  private var levelTo = 0.0
  private var levelAt: TimeInterval?
  private var levelTickAt: TimeInterval?
  private var phaseUpdateAt: TimeInterval?
  private var processingStartedAt: TimeInterval?
  private var frozenEnergy: Double = 0
  private var frozenPhase: Double = 0
  private var closesToStandby = false
  private var reduceMotionEnabled = false
  private var reducedFade: (from: FleckPillArtworkFrame, opacity: Double, tween: Tween)?

  var isVisible: Bool { state != .hidden }

  var usesFixedHost: Bool {
    switch state {
    case .standby, .opening, .arming, .listening, .processing:
      true
    case .closing:
      closesToStandby
    case .hidden:
      false
    }
  }

  var compositorSweepStart: TimeInterval? {
    guard state == .processing, !reduceMotionEnabled, processingTween == nil,
      expansionTween == nil, signalOpacityTween == nil, let processingStartedAt
    else { return nil }
    return processingStartedAt + Self.flattenDuration
  }

  var needsAnimation: Bool {
    if reducedFade != nil { return true }
    if reduceMotionEnabled { return state == .listening && frame.energy > 0 }
    return expansionTween != nil
      || signalOpacityTween != nil
      || activationTween != nil
      || processingTween != nil
      || state == .processing
      || (state == .listening && max(frame.energy, frame.level ?? 0) > 0)
  }

  private func glidedLevel(toward target: Double, at now: TimeInterval) -> Double {
    defer { levelTickAt = now }
    if target != levelTo {
      let start = target > levelValue(at: now) ? now : min(levelTickAt ?? now, now)
      levelFrom = levelValue(at: start)
      levelTo = target
      levelAt = start
    }
    return levelValue(at: now)
  }

  private func levelValue(at now: TimeInterval) -> Double {
    guard let levelAt else { return levelTo }
    let duration = levelTo > levelFrom ? FleckPillMotion.liveLevelAttack : FleckPillMotion.liveLevelRelease
    let progress = (now - levelAt) / duration
    guard progress < 1 else { return levelTo }
    return FleckPillGeometry.mix(levelFrom, levelTo, FleckPillGeometry.smooth(progress))
  }

  func needsFrameUpdateForAudioLevel(timelineDriven: Bool, reduceMotion: Bool) -> Bool {
    !(timelineDriven && !reduceMotion && state == .listening && needsAnimation)
  }

  func displayedFrame(for sessionID: UUID) -> FleckPillArtworkFrame? {
    renderReceipt.snapshot(for: sessionID)?.frame
  }

  func presentStandby(
    at now: TimeInterval,
    renderedFrame: FleckPillArtworkFrame?,
    animated: Bool,
    reduceMotion: Bool
  ) {
    if sessionID == nil, state == .standby || (animated && state == .closing && closesToStandby) {
      tick(at: now, displayedEnergy: frame.energy, reduceMotion: reduceMotion)
      return
    }
    if let renderedFrame { frame = renderedFrame }
    tick(at: now, displayedEnergy: frame.energy, reduceMotion: reduceMotion)
    let previousFrame = frame
    lifecycleGeneration &+= 1
    sessionID = nil
    currentPhaseRank = -1
    accumulatedPhase = 0
    phaseUpdateAt = nil
    processingStartedAt = nil
    activationTween = nil
    processingTween = nil
    closesToStandby = true
    frame.glintOpacity = 0
    if !animated || !isVisible || reduceMotion {
      if animated, isVisible, reduceMotion {
        beginReducedFade(from: previousFrame, to: 0, at: now)
      }
      frame = closedFrame(expansion: 0)
      expansionTween = nil
      signalOpacityTween = nil
      state = .standby
      publish()
      return
    }
    expansionTween = Tween(from: frame.expansion, to: 0, start: now, duration: Self.closeDuration)
    signalOpacityTween = Tween(from: frame.signalOpacity, to: 0, start: now, duration: Self.closeDuration)
    state = .closing
    publish()
  }

  func presentArming(
    sessionID: UUID,
    at now: TimeInterval,
    reduceMotion: Bool
  ) {
    guard acceptPhase(sessionID: sessionID, rank: 0) else { return }
    tick(at: now, displayedEnergy: 0, reduceMotion: reduceMotion)
    let previousFrame = frame
    let wasVisible = isVisible
    let isNewSession = self.sessionID != sessionID
    if isNewSession {
      if state != .standby, !(state == .closing && closesToStandby), !isVisible {
        frame = closedFrame(expansion: 0)
      }
      self.sessionID = sessionID
      currentPhaseRank = -1
      accumulatedPhase = 0
      phaseUpdateAt = nil
      processingStartedAt = nil
      frame.energy = 0
      frame.phase = 0
      frame.activationMix = 0
      frame.processingMix = 0
      frame.glint = 0
      frame.glintOpacity = 0
    }
    if !isNewSession && (state == .arming || state == .opening) { return }
    lifecycleGeneration &+= 1
    currentPhaseRank = 0
    closesToStandby = false
    if reduceMotion {
      if wasVisible { beginReducedFade(from: previousFrame, to: 1, at: now) }
      state = .arming
      expansionTween = nil
      signalOpacityTween = nil
      frame.expansion = 1
      frame.signalOpacity = 0.32
    } else {
      state = .opening
      expansionTween = Tween(from: frame.expansion, to: 1, start: now, duration: Self.openDuration)
      signalOpacityTween = Tween(from: frame.signalOpacity, to: 0.32, start: now, duration: Self.openDuration)
    }
    activationTween = nil
    processingTween = nil
    phaseUpdateAt = nil
    processingStartedAt = nil
    frozenEnergy = 0
    frozenPhase = 0
    frame.energy = 0
    frame.phase = 0
    frame.activationMix = 0
    frame.processingMix = 0
    frame.glint = 0
    frame.glintOpacity = 0
    publish()
  }

  func presentListening(
    sessionID: UUID,
    at now: TimeInterval,
    displayedEnergy: Double,
    reduceMotion: Bool
  ) {
    guard acceptPhase(sessionID: sessionID, rank: 1) else { return }
    tick(at: now, displayedEnergy: displayedEnergy, reduceMotion: reduceMotion)
    if self.sessionID == sessionID, state == .listening {
      return
    }
    var nextFrame = frame
    let isNewSession = self.sessionID != sessionID
    if reduceMotion, isNewSession, isVisible {
      beginReducedFade(from: frame, to: 1, at: now)
    }
    if isNewSession {
      if state != .standby, !(state == .closing && closesToStandby), !isVisible {
        nextFrame = closedFrame(expansion: 0)
      }
      self.sessionID = sessionID
      currentPhaseRank = -1
      accumulatedPhase = 0
      phaseUpdateAt = nil
      nextFrame.energy = 0
      nextFrame.phase = 0
      nextFrame.activationMix = 0
      nextFrame.processingMix = 0
      nextFrame.glint = 0
      nextFrame.glintOpacity = 0
    }
    lifecycleGeneration &+= 1
    currentPhaseRank = 1
    state = .listening
    closesToStandby = false
    if reduceMotion {
      expansionTween = nil
      nextFrame.expansion = 1
    } else if expansionTween == nil || nextFrame.expansion < 1 {
      expansionTween = Tween(from: nextFrame.expansion, to: 1, start: now, duration: Self.openDuration)
    }
    processingStartedAt = nil
    processingTween = nil
    nextFrame.energy = FleckPillGeometry.clamp(displayedEnergy)
    phaseUpdateAt = !reduceMotion && nextFrame.energy > 0 ? now : nil
    levelFrom = nextFrame.energy
    levelTo = nextFrame.energy
    levelAt = nil
    levelTickAt = now
    nextFrame.level = reduceMotion ? nil : nextFrame.energy
    nextFrame.phase = 0
    nextFrame.activationMix = reduceMotion ? 0 : 1
    nextFrame.processingMix = 0
    nextFrame.glint = 0
    nextFrame.glintOpacity = 0
    if reduceMotion {
      activationTween = nil
      signalOpacityTween = nil
      nextFrame.signalOpacity = 1
    } else {
      activationTween = Tween(from: 1, to: 0, start: now, duration: 0.28)
      signalOpacityTween = Tween(from: nextFrame.signalOpacity, to: 1, start: now, duration: 0.28)
    }
    if nextFrame != frame { frame = nextFrame }
    publish()
  }

  func presentProcessing(
    sessionID: UUID,
    at now: TimeInterval,
    renderedFrame: FleckPillArtworkFrame?,
    displayedEnergy: Double,
    reduceMotion: Bool
  ) {
    guard acceptPhase(sessionID: sessionID, rank: 2) else { return }
    tick(at: now, displayedEnergy: displayedEnergy, reduceMotion: reduceMotion)
    if self.sessionID == sessionID, state == .processing {
      return
    }
    let wasArming = state == .arming || state == .opening
    if self.sessionID != sessionID {
      frame = closedFrame(expansion: 0)
      self.sessionID = sessionID
      currentPhaseRank = -1
      accumulatedPhase = 0
      phaseUpdateAt = nil
    }
    lifecycleGeneration &+= 1
    currentPhaseRank = 2
    state = .processing
    closesToStandby = false
    let consumed = renderedFrame ?? (wasArming ? frame : nil)
    if let consumed {
      frame = consumed
    } else {
      frame.energy = 0
      frame.phase = 0
      frame.activationMix = 0
    }
    frozenEnergy = renderedFrame.map {
      FleckPillGeometry.clamp($0.level.map(FleckPillMotion.liveResponse) ?? $0.energy)
    } ?? 0
    frozenPhase = frame.phase
    frame.energy = frozenEnergy
    frame.level = nil
    processingStartedAt = now
    phaseUpdateAt = nil
    activationTween = nil
    if reduceMotion {
      expansionTween = nil
      processingTween = nil
      signalOpacityTween = nil
      frame.expansion = 1
      frame.activationMix = 0
      frame.processingMix = 1
      frame.signalOpacity = 1
      frame.glint = 0
      frame.glintOpacity = 0
    } else {
      processingTween = Tween(from: frame.processingMix, to: 1, start: now, duration: Self.flattenDuration)
      if expansionTween == nil || frame.expansion < 1 {
        expansionTween = Tween(from: frame.expansion, to: 1, start: now, duration: Self.openDuration)
      }
      signalOpacityTween = Tween(from: frame.signalOpacity, to: 1, start: now, duration: 0.28)
    }
    publish()
  }

  func close(
    at now: TimeInterval,
    renderedFrame: FleckPillArtworkFrame?,
    reduceMotion: Bool
  ) {
    guard isVisible else { return }
    if state == .closing, !closesToStandby { return }
    if let renderedFrame { frame = renderedFrame }
    tick(at: now, displayedEnergy: frame.energy, reduceMotion: reduceMotion)
    if reduceMotion {
      hide()
      return
    }
    lifecycleGeneration &+= 1
    closesToStandby = false
    state = .closing
    sessionID = nil
    frame.glintOpacity = 0
    currentPhaseRank = -1
    phaseUpdateAt = nil
    processingStartedAt = nil
    activationTween = nil
    processingTween = nil
    expansionTween = Tween(from: frame.expansion, to: 0, start: now, duration: Self.closeDuration)
    signalOpacityTween = Tween(from: frame.signalOpacity, to: 0, start: now, duration: Self.closeDuration)
    publish()
  }

  func hide() {
    lifecycleGeneration &+= 1
    sessionID = nil
    currentPhaseRank = -1
    accumulatedPhase = 0
    phaseUpdateAt = nil
    processingStartedAt = nil
    expansionTween = nil
    signalOpacityTween = nil
    activationTween = nil
    processingTween = nil
    closesToStandby = false
    reducedFade = nil
    frames.fade = nil
    frame = closedFrame(expansion: 0)
    state = .hidden
    publish()
  }

  func tick(at now: TimeInterval, displayedEnergy: Double, reduceMotion: Bool? = nil) {
    if let reduceMotion { reduceMotionEnabled = reduceMotion }
    defer { refreshSchedule() }
    if let fade = reducedFade {
      if !reduceMotionEnabled || now - fade.tween.start >= fade.tween.duration {
        reducedFade = nil
        frames.fade = nil
      } else {
        let progress = fade.tween.value(at: now)
        let sample = FleckPillMotion.fadeThrough(progress)
        let next = fade.from.expansion == frame.expansion
          ? FleckPillFadeFrame(artwork: nil, opacity: FleckPillGeometry.mix(fade.opacity, 1, progress))
          : FleckPillFadeFrame(
            artwork: sample.showsDestination ? nil : fade.from,
            opacity: sample.showsDestination ? sample.opacity : fade.opacity * sample.opacity
          )
        if frames.fade != next { frames.fade = next }
      }
    }
    let previousFrame = frame
    let previousState = state
    var nextFrame = frame
    if reduceMotionEnabled {
      expansionTween = nil
      signalOpacityTween = nil
      activationTween = nil
      processingTween = nil
      phaseUpdateAt = nil
      switch state {
      case .opening, .arming:
        if state != .arming { state = .arming }
        nextFrame.expansion = 1
        nextFrame.energy = 0
        nextFrame.phase = 0
        nextFrame.activationMix = 0
        nextFrame.processingMix = 0
        nextFrame.signalOpacity = 0.32
        nextFrame.glint = 0
        nextFrame.glintOpacity = 0
      case .listening:
        nextFrame.expansion = 1
        nextFrame.energy = FleckPillGeometry.clamp(displayedEnergy)
        nextFrame.phase = accumulatedPhase
        nextFrame.level = nil
        nextFrame.activationMix = 0
        nextFrame.processingMix = 0
        nextFrame.signalOpacity = 1
        nextFrame.glint = 0
        nextFrame.glintOpacity = 0
      case .processing:
        nextFrame.expansion = 1
        nextFrame.energy = frozenEnergy
        nextFrame.phase = frozenPhase
        nextFrame.activationMix = 0
        nextFrame.processingMix = 1
        nextFrame.signalOpacity = 1
        nextFrame.glint = 0
        nextFrame.glintOpacity = 0
      case .closing:
        if closesToStandby {
          state = .standby
          accumulatedPhase = 0
          processingStartedAt = nil
          nextFrame = closedFrame(expansion: 0)
        } else {
          hide()
          return
        }
      case .hidden, .standby:
        break
      }
      if nextFrame != frame { frame = nextFrame }
      if frame != previousFrame || state != previousState { publish() }
      return
    }
    if let tween = expansionTween {
      nextFrame.expansion = tween.value(at: now)
      if now - tween.start >= tween.duration { expansionTween = nil }
    }
    if let tween = signalOpacityTween {
      nextFrame.signalOpacity = tween.value(at: now)
      if now - tween.start >= tween.duration { signalOpacityTween = nil }
    }
    if let tween = activationTween {
      nextFrame.activationMix = tween.value(at: now)
      if now - tween.start >= tween.duration { activationTween = nil }
    }
    if let tween = processingTween {
      nextFrame.processingMix = tween.value(at: now)
      if now - tween.start >= tween.duration { processingTween = nil }
    }
    switch state {
    case .listening:
      let energy = FleckPillGeometry.clamp(displayedEnergy)
      if max(nextFrame.energy, nextFrame.level ?? 0) > 0, let phaseUpdateAt {
        accumulatedPhase += FleckPillMotion.liveWavePhaseRate * max(now - phaseUpdateAt, 0)
      }
      let level = glidedLevel(toward: energy, at: now)
      phaseUpdateAt = max(energy, level) > 0 ? now : nil
      nextFrame.energy = energy
      nextFrame.level = level
      nextFrame.phase = accumulatedPhase
    case .processing:
      nextFrame.energy = frozenEnergy
      nextFrame.phase = frozenPhase
      if let processingStartedAt {
        let glint = FleckPillMotion.processingGlint(at: now - processingStartedAt)
        nextFrame.glint = glint.position
        nextFrame.glintOpacity = glint.opacity
      }
    case .arming, .opening:
      nextFrame.energy = 0
      nextFrame.phase = 0
      nextFrame.activationMix = 0
      nextFrame.processingMix = 0
      nextFrame.glint = 0
      nextFrame.glintOpacity = 0
    case .closing:
      nextFrame.glintOpacity = 0
    case .hidden, .standby:
      break
    }
    if state == .opening, expansionTween == nil {
      state = .arming
    } else if state == .closing, expansionTween == nil, signalOpacityTween == nil {
      if closesToStandby {
        state = .standby
        nextFrame.energy = 0
        nextFrame.phase = 0
        accumulatedPhase = 0
        phaseUpdateAt = nil
        nextFrame.activationMix = 0
        nextFrame.processingMix = 0
        nextFrame.glint = 0
        nextFrame.glintOpacity = 0
      } else {
        hide()
        return
      }
    }
    if nextFrame != frame { frame = nextFrame }
    if frame != previousFrame || state != previousState { publish() }
  }

  private func acceptPhase(sessionID: UUID, rank: Int) -> Bool {
    guard self.sessionID == nil || self.sessionID == sessionID else { return true }
    return rank >= currentPhaseRank
  }

  private func beginReducedFade(from frame: FleckPillArtworkFrame, to expansion: Double, at now: TimeInterval) {
    let source = frames.fade?.artwork ?? frame
    let opacity = frames.fade?.opacity ?? 1
    guard source.expansion != expansion || opacity < 1 else { return }
    reducedFade = (
      source, opacity,
      Tween(from: 0, to: 1, start: now, duration: DictationCapsuleMotion.reduceMotionCrossfade)
    )
    frames.fade = FleckPillFadeFrame(artwork: source.expansion == expansion ? nil : source, opacity: opacity)
  }

  private func closedFrame(expansion: Double) -> FleckPillArtworkFrame {
    FleckPillArtworkFrame(
      expansion: expansion,
      energy: 0,
      phase: 0,
      activationMix: 0,
      processingMix: 0,
      signalOpacity: 0,
      glint: 0,
      glintOpacity: 0
    )
  }

  private func publish() {
    renderGeneration &+= 1
    refreshSchedule()
  }

  private func refreshSchedule() {
    let next = FleckPillSchedule(
      needsAnimation: needsAnimation, sweepStart: compositorSweepStart, isFading: reducedFade != nil
    )
    if next != schedule { schedule = next }
  }
}
#endif
