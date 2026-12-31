#if os(macOS)
  import CoreGraphics
  import FleckCore
  import Foundation
  import IOKit.hidsystem

  enum ModifierKeyTransition: Equatable, Sendable {
    case pressed(DictationModifierKey)
    case released(DictationModifierKey)
    case recoveredRelease(DictationModifierKey)
  }

  enum ModifierMonitorState: Equatable, Hashable, Sendable {
    case stopped
    case unauthorized
    case running
    case failed
  }

  @MainActor
  protocol ModifierKeyMonitoring: AnyObject {
    var transitionHandler: ((ModifierKeyTransition) -> Void)? { get set }
    var stateHandler: ((ModifierMonitorState) -> Void)? { get set }
    var accessGranted: Bool { get }
    func start() throws
    func stop()
    func requestAccess() -> Bool
    func resynchronizePhysicalState()
    func trackRelease(of modifier: DictationModifierKey)
  }

  extension ModifierKeyMonitoring {
    func resynchronizePhysicalState() {}
    func trackRelease(of modifier: DictationModifierKey) {}
  }

  @MainActor
  final class ModifierKeyEventTap: ModifierKeyMonitoring {
    enum MonitorError: Error {
      case unauthorized
      case tapCreationFailed
    }

    struct KeyState {
      let modifier: DictationModifierKey
      private(set) var isDown = false
      private var isSynchronized = true

      init(modifier: DictationModifierKey) {
        self.modifier = modifier
      }

      mutating func synchronize(isDown: Bool) {
        self.isDown = isDown
        isSynchronized = !isDown
      }

      mutating func receiveFlagChange(observedDown: Bool) -> ModifierKeyTransition? {
        guard observedDown != isDown else { return nil }
        isDown = observedDown
        if !isSynchronized {
          if !isDown { isSynchronized = true }
          return nil
        }
        return isDown ? .pressed(modifier) : .released(modifier)
      }
    }

    @MainActor
    final class DisabledTapRecovery {
      private var didAttemptReenable = false

      func recover(
        stateHandler: (ModifierMonitorState) -> Void,
        synchronize: () -> Void,
        reenable: () -> Bool
      ) -> Bool {
        guard !didAttemptReenable else { return false }
        didAttemptReenable = true
        stateHandler(.stopped)
        synchronize()
        guard reenable() else { return false }
        didAttemptReenable = false
        stateHandler(.running)
        return true
      }

      func reset() {
        didAttemptReenable = false
      }
    }

    var transitionHandler: ((ModifierKeyTransition) -> Void)?
    var stateHandler: ((ModifierMonitorState) -> Void)?

    var accessGranted: Bool {
      CGPreflightListenEventAccess()
    }

    private static let eventMask =
      CGEventMask(1) << CGEventType.flagsChanged.rawValue

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var keyStates = DictationModifierKey.allCases.map(KeyState.init)
    private let disabledTapRecovery = DisabledTapRecovery()
    private let physicalKeyIsDown: @MainActor (DictationModifierKey) -> Bool
    private var trackedModifier: DictationModifierKey?
    private var releaseCheck: Timer?
    private var confirmedDown = false
    private var sawUpOnPreviousCheck = false

    init(
      physicalKeyIsDown: @escaping @MainActor (DictationModifierKey) -> Bool = {
        CGEventSource.keyState(
          .combinedSessionState, key: CGKeyCode(ModifierKeyEventTap.virtualKey(for: $0))
        )
      }
    ) {
      self.physicalKeyIsDown = physicalKeyIsDown
    }

    func start() throws {
      guard tap == nil else { return }
      guard accessGranted else {
        stateHandler?(.unauthorized)
        throw MonitorError.unauthorized
      }
      guard
        let tap = CGEvent.tapCreate(
          tap: .cgSessionEventTap,
          place: .headInsertEventTap,
          options: .listenOnly,
          eventsOfInterest: Self.eventMask,
          callback: Self.callback,
          userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
      else {
        stateHandler?(.failed)
        throw MonitorError.tapCreationFailed
      }
      guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
        CFMachPortInvalidate(tap)
        stateHandler?(.failed)
        throw MonitorError.tapCreationFailed
      }

      self.tap = tap
      runLoopSource = source
      disabledTapRecovery.reset()
      synchronizePhysicalState()
      CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
      CGEvent.tapEnable(tap: tap, enable: true)
      stateHandler?(.running)
    }

    func stop() {
      teardown()
      stateHandler?(.stopped)
    }

    func requestAccess() -> Bool {
      CGRequestListenEventAccess()
    }

    private func synchronizePhysicalState() {
      Self.synchronize(&keyStates, isDown: physicalKeyIsDown)
      resetReleaseCheck()
      updateReleaseCheck()
    }

    static func synchronize(
      _ states: inout [KeyState],
      isDown: @MainActor (DictationModifierKey) -> Bool
    ) {
      for index in states.indices {
        states[index].synchronize(isDown: isDown(states[index].modifier))
      }
    }

    /// Re-reads the physical modifier state when no flag change reached the tap
    /// for a key-up, which happens when the Mac sleeps during a hold. Without
    /// this, the next real press decodes as the lost release.
    func resynchronizePhysicalState() {
      guard tap != nil else { return }
      synchronizePhysicalState()
    }

    func trackRelease(of modifier: DictationModifierKey) {
      trackedModifier = modifier
      resetReleaseCheck()
      updateReleaseCheck()
    }

    private func resetReleaseCheck() {
      confirmedDown = false
      sawUpOnPreviousCheck = false
    }

    private func updateReleaseCheck() {
      guard tap != nil, let trackedModifier,
        keyStates.contains(where: { $0.modifier == trackedModifier && $0.isDown })
      else {
        releaseCheck?.invalidate()
        releaseCheck = nil
        return
      }
      guard releaseCheck == nil else { return }
      let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.reconcileMissedRelease()
        }
      }
      timer.tolerance = 0.025
      RunLoop.main.add(timer, forMode: .common)
      releaseCheck = timer
    }

    func reconcileMissedRelease() {
      guard let trackedModifier,
        let index = keyStates.firstIndex(where: { $0.modifier == trackedModifier }),
        keyStates[index].isDown
      else { return }
      if physicalKeyIsDown(trackedModifier) {
        confirmedDown = true
        sawUpOnPreviousCheck = false
        return
      }
      guard confirmedDown else { return }
      guard sawUpOnPreviousCheck else {
        sawUpOnPreviousCheck = true
        return
      }
      resetReleaseCheck()
      if keyStates[index].receiveFlagChange(observedDown: false) != nil {
        transitionHandler?(.recoveredRelease(trackedModifier))
      }
      updateReleaseCheck()
    }

    func receive(type: CGEventType, keyCode: UInt32?, flags: CGEventFlags) {
      if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        recoverDisabledTap()
        return
      }
      guard type == .flagsChanged else { return }
      guard
        let keyCode,
        let modifier = Self.modifier(forVirtualKey: keyCode),
        let index = keyStates.firstIndex(where: { $0.modifier == modifier })
      else { return }
      let transition = keyStates[index].receiveFlagChange(
        observedDown: Self.isDown(modifier, flags: flags) {
          CGEventSource.keyState(.hidSystemState, key: CGKeyCode(keyCode))
        }
      )
      if let transition {
        if modifier == trackedModifier {
          resetReleaseCheck()
          confirmedDown = keyStates[index].isDown && physicalKeyIsDown(modifier)
        }
        transitionHandler?(transition)
      }
      if modifier == trackedModifier {
        updateReleaseCheck()
      }
    }

    private func recoverDisabledTap() {
      guard let tap else {
        fail()
        return
      }
      guard disabledTapRecovery.recover(
        stateHandler: { [weak self] state in
          self?.stateHandler?(state)
        },
        synchronize: { [weak self] in
          self?.synchronizePhysicalState()
        },
        reenable: {
          CGEvent.tapEnable(tap: tap, enable: true)
          return CGEvent.tapIsEnabled(tap: tap)
        }
      ) else {
        fail()
        return
      }
    }

    private func fail() {
      teardown()
      stateHandler?(.failed)
    }

    private func teardown() {
      releaseCheck?.invalidate()
      releaseCheck = nil
      resetReleaseCheck()
      if let runLoopSource {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
      }
      if let tap {
        CFMachPortInvalidate(tap)
      }
      runLoopSource = nil
      tap = nil
      disabledTapRecovery.reset()
    }

    nonisolated static func modifier(
      forVirtualKey keyCode: UInt32
    ) -> DictationModifierKey? {
      switch keyCode {
      case 0x3F: .function
      case 0x37: .leftCommand
      case 0x36: .rightCommand
      case 0x3A: .leftOption
      case 0x3D: .rightOption
      case 0x3B: .leftControl
      case 0x3E: .rightControl
      default: nil
      }
    }

    nonisolated static func isDown(
      _ modifier: DictationModifierKey,
      flags: CGEventFlags,
      physicalKeyIsDown: () -> Bool = { false }
    ) -> Bool {
      let masks: (selected: UInt64, opposite: UInt64, aggregate: CGEventFlags)
      switch modifier {
      case .function: return flags.contains(.maskSecondaryFn)
      case .leftCommand:
        masks = (UInt64(NX_DEVICELCMDKEYMASK), UInt64(NX_DEVICERCMDKEYMASK), .maskCommand)
      case .rightCommand:
        masks = (UInt64(NX_DEVICERCMDKEYMASK), UInt64(NX_DEVICELCMDKEYMASK), .maskCommand)
      case .leftOption:
        masks = (UInt64(NX_DEVICELALTKEYMASK), UInt64(NX_DEVICERALTKEYMASK), .maskAlternate)
      case .rightOption:
        masks = (UInt64(NX_DEVICERALTKEYMASK), UInt64(NX_DEVICELALTKEYMASK), .maskAlternate)
      case .leftControl:
        masks = (UInt64(NX_DEVICELCTLKEYMASK), UInt64(NX_DEVICERCTLKEYMASK), .maskControl)
      case .rightControl:
        masks = (UInt64(NX_DEVICERCTLKEYMASK), UInt64(NX_DEVICELCTLKEYMASK), .maskControl)
      }
      guard flags.contains(masks.aggregate) else { return false }
      if flags.rawValue & (masks.selected | masks.opposite) != 0 {
        return flags.rawValue & masks.selected != 0
      }
      return physicalKeyIsDown()
    }

    private static func virtualKey(for modifier: DictationModifierKey) -> UInt32 {
      switch modifier {
      case .function: 0x3F
      case .leftCommand: 0x37
      case .rightCommand: 0x36
      case .leftOption: 0x3A
      case .rightOption: 0x3D
      case .leftControl: 0x3B
      case .rightControl: 0x3E
      }
    }

    private static let callback: CGEventTapCallBack = {
      _, type, event, userInfo in
      guard let userInfo else { return Unmanaged.passUnretained(event) }
      let monitor = Unmanaged<ModifierKeyEventTap>.fromOpaque(userInfo)
        .takeUnretainedValue()
      let keyCode =
        type == .flagsChanged
        ? UInt32(exactly: event.getIntegerValueField(.keyboardEventKeycode))
        : nil
      let flags = type == .flagsChanged ? event.flags : []
      MainActor.assumeIsolated {
        monitor.receive(type: type, keyCode: keyCode, flags: flags)
      }
      return Unmanaged.passUnretained(event)
    }

    isolated deinit {
      transitionHandler = nil
      stateHandler = nil
      teardown()
    }
  }
#endif
