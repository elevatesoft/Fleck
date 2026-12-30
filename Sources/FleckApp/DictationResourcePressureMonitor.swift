#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
import AppKit
import Dispatch
import Foundation
import os

struct DictationMemoryPressureEvent: OptionSet, Sendable {
  let rawValue: UInt

  static let normal = Self(rawValue: DispatchSource.MemoryPressureEvent.normal.rawValue)
  static let warning = Self(rawValue: DispatchSource.MemoryPressureEvent.warning.rawValue)
  static let critical = Self(rawValue: DispatchSource.MemoryPressureEvent.critical.rawValue)
}

@MainActor
struct DictationMemoryPressureSourceAdapter {
  let install: (@escaping @Sendable (DictationMemoryPressureEvent) -> Void) -> Void
  let activate: () -> Void
  let cancel: () -> Void
}

enum DictationSystemPowerPhase: Sendable, Equatable {
  case willSleep
  case didWake
}

@MainActor
final class DictationResourcePressureMonitor {
  private enum SystemSignal: Sendable {
    case thermal
    case power
    case willSleep
    case didWake
  }

  private let processNotificationCenter: NotificationCenter
  private let workspaceNotificationCenter: NotificationCenter
  private let makeMemoryPressureSource: @MainActor () -> DictationMemoryPressureSourceAdapter
  private let snapshot: @MainActor () -> DictationResourceSnapshot
  private let systemMemoryPressure: @MainActor () -> DictationMemoryPressure?
  private var memoryPressureSource: DictationMemoryPressureSourceAdapter?
  private var processObserverTokens: [NSObjectProtocol] = []
  private var workspaceObserverTokens: [NSObjectProtocol] = []
  private var onForceCold: (@MainActor @Sendable () async -> Void)?
  private var onSystemPower: (@MainActor @Sendable (DictationSystemPowerPhase) -> Void)?
  private var onResourcesNormal: (@MainActor @Sendable () -> Void)?
  private var memoryPressure: DictationMemoryPressure = .normal
  private var generation: UInt64 = 0
  private var isStarted = false

  init(
    processNotificationCenter: NotificationCenter = .default,
    workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
    makeMemoryPressureSource: @escaping @MainActor () -> DictationMemoryPressureSourceAdapter = {
      DictationResourcePressureMonitor.makeProductionMemoryPressureSource()
    },
    snapshot: @escaping @MainActor () -> DictationResourceSnapshot = {
      DictationResourceSnapshot.current()
    },
    systemMemoryPressure: @escaping @MainActor () -> DictationMemoryPressure? = {
      DictationResourcePressureMonitor.readSystemMemoryPressure()
    }
  ) {
    self.processNotificationCenter = processNotificationCenter
    self.workspaceNotificationCenter = workspaceNotificationCenter
    self.makeMemoryPressureSource = makeMemoryPressureSource
    self.snapshot = snapshot
    self.systemMemoryPressure = systemMemoryPressure
  }

  /// A warning is ordinary on a busy 8 GB Mac, so the cleanup model gives way only at critical.
  /// The kernel is asked directly: the source reports changes, and two can arrive as one.
  var allowsCleanup: Bool { (systemMemoryPressure() ?? memoryPressure) != .critical }

  /// For the log, so a report tells a standing warning from one whose end was never delivered.
  var memoryDescription: String {
    let current = currentSnapshot()
    let kernel = systemMemoryPressure().map { "\($0)" } ?? "unreadable"
    let reclaimable = current.reclaimableMemoryBytes.map { "\($0 / 1_048_576)" } ?? "unreadable"
    return "stored=\(current.memoryPressure) kernel=\(kernel) reclaimableMB=\(reclaimable)"
  }

  func start(
    onForceCold: @escaping @MainActor @Sendable () async -> Void,
    onSystemPower: (@MainActor @Sendable (DictationSystemPowerPhase) -> Void)? = nil,
    onResourcesNormal: (@MainActor @Sendable () -> Void)? = nil
  ) {
    guard !isStarted else { return }

    generation &+= 1
    let activeGeneration = generation
    isStarted = true
    self.onForceCold = onForceCold
    self.onSystemPower = onSystemPower
    self.onResourcesNormal = onResourcesNormal

    let source = makeMemoryPressureSource()
    source.install { [weak self] event in
      Task { @MainActor [weak self] in
        self?.handle(memoryPressureEvent: event, generation: activeGeneration)
      }
    }
    memoryPressureSource = source
    source.activate()
    #if DEBUG
      if let forced = Self.forcedMemoryPressure {
        handle(memoryPressureEvent: forced == .critical ? .critical : .warning, generation: activeGeneration)
      }
    #endif

    processObserverTokens.append(observe(
      on: processNotificationCenter,
      ProcessInfo.thermalStateDidChangeNotification,
      signal: .thermal,
      generation: activeGeneration
    ))
    processObserverTokens.append(observe(
      on: processNotificationCenter,
      Notification.Name.NSProcessInfoPowerStateDidChange,
      signal: .power,
      generation: activeGeneration
    ))
    workspaceObserverTokens.append(observe(
      on: workspaceNotificationCenter,
      NSWorkspace.willSleepNotification,
      signal: .willSleep,
      generation: activeGeneration
    ))
    workspaceObserverTokens.append(observe(
      on: workspaceNotificationCenter,
      NSWorkspace.didWakeNotification,
      signal: .didWake,
      generation: activeGeneration
    ))
  }

  func stop() {
    guard isStarted else { return }

    isStarted = false
    generation &+= 1
    memoryPressureSource?.cancel()
    memoryPressureSource = nil
    for observerToken in processObserverTokens {
      processNotificationCenter.removeObserver(observerToken)
    }
    processObserverTokens.removeAll()
    for observerToken in workspaceObserverTokens {
      workspaceNotificationCenter.removeObserver(observerToken)
    }
    workspaceObserverTokens.removeAll()
    onForceCold = nil
    onSystemPower = nil
    onResourcesNormal = nil
  }

  func currentSnapshot() -> DictationResourceSnapshot {
    let current = snapshot()
    return DictationResourceSnapshot(
      reclaimableMemoryBytes: current.reclaimableMemoryBytes,
      memoryPressure: memoryPressure,
      thermalPressure: current.thermalPressure,
      lowPowerMode: current.lowPowerMode
    )
  }

  private func observe(
    on notificationCenter: NotificationCenter,
    _ name: Notification.Name,
    signal: SystemSignal,
    generation: UInt64
  ) -> NSObjectProtocol {
    notificationCenter.addObserver(
      forName: name,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.handle(signal: signal, generation: generation)
      }
    }
  }

  private func handle(
    memoryPressureEvent event: DictationMemoryPressureEvent,
    generation: UInt64
  ) {
    guard isActive(generation) else { return }

    if event.contains(.critical) {
      memoryPressure = .critical
    } else if event.contains(.warning) {
      memoryPressure = .warning
    } else {
      memoryPressure = .normal
    }
    Self.log.notice("memory-pressure reported \(self.memoryDescription, privacy: .public)")

    if memoryPressure != .normal {
      requestForceCold(generation: generation)
    } else {
      notifyIfResourcesNormal()
    }
  }

  private func handle(signal: SystemSignal, generation: UInt64) {
    guard isActive(generation) else { return }

    switch signal {
    case .thermal:
      let thermalPressure = currentSnapshot().thermalPressure
      if thermalPressure == .serious || thermalPressure == .critical {
        requestForceCold(generation: generation)
      }
    case .power:
      if currentSnapshot().lowPowerMode {
        requestForceCold(generation: generation)
      }
    case .willSleep:
      onSystemPower?(.willSleep)
      requestForceCold(generation: generation)
    case .didWake:
      onSystemPower?(.didWake)
      requestForceCold(generation: generation)
    }
    if signal == .power || signal == .thermal {
      notifyIfResourcesNormal()
    }
  }

  private func notifyIfResourcesNormal() {
    let current = currentSnapshot()
    if current.memoryPressure == .normal, !current.lowPowerMode,
      current.thermalPressure != .serious, current.thermalPressure != .critical
    {
      onResourcesNormal?()
    }
  }

  private func requestForceCold(generation: UInt64) {
    Task { @MainActor [weak self] in
      guard let self,
            isActive(generation),
            let onForceCold
      else {
        return
      }
      await onForceCold()
    }
  }

  private func isActive(_ generation: UInt64) -> Bool {
    isStarted && self.generation == generation
  }

  private static let log = Logger(subsystem: "com.harryjin.fleck", category: "NoteClean")

  #if DEBUG
    /// Stands in for the kernel's level, so a Mac under strain can be tried without straining one.
    private static let forcedMemoryPressure: DictationMemoryPressure? =
      switch ProcessInfo.processInfo.environment["FLECK_DEBUG_MEMORY_PRESSURE"] {
      case "warning": .warning
      case "critical": .critical
      default: nil
      }
  #endif

  private static func readSystemMemoryPressure() -> DictationMemoryPressure? {
    #if DEBUG
      if let forcedMemoryPressure { return forcedMemoryPressure }
    #endif
    var level: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return nil }
    switch DictationMemoryPressureEvent(rawValue: UInt(level)) {
    case .normal: return .normal
    case .warning: return .warning
    case .critical: return .critical
    default: return nil
    }
  }

  private static func makeProductionMemoryPressureSource()
    -> DictationMemoryPressureSourceAdapter
  {
    let source = DispatchSource.makeMemoryPressureSource(
      eventMask: [.normal, .warning, .critical],
      queue: .main
    )
    return DictationMemoryPressureSourceAdapter(
      install: { handler in
        source.setEventHandler {
          handler(DictationMemoryPressureEvent(rawValue: source.data.rawValue))
        }
      },
      activate: {
        source.activate()
      },
      cancel: {
        source.cancel()
      }
    )
  }
}
#endif
