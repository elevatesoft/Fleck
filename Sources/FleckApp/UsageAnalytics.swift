#if os(macOS)
  import AppKit
  import Combine
  import Foundation

  @MainActor
  final class UsageAnalytics: ObservableObject {
    typealias Event = PostHogAnalyticsTransport.Event
    typealias Upload = @Sendable (String, [Event]) async -> Void

    struct Measurement {
      fileprivate let consent: UUID
      fileprivate let start: SuspendingClock.Instant
    }

    struct RetryBurst {
      fileprivate var consent: UUID?
      fileprivate var firstPress: SuspendingClock.Instant?
      fileprivate var presses = 0
    }

    static let preferenceKey = "FleckPostHogAnalyticsConsentV2"
    private static let activeDayKey = "FleckAnalyticsV2LastActiveDay"
    private static let editingDayKey = "FleckAnalyticsV2LastEditingDay"
    private static let countedFirstOptInKey = "FleckAnalyticsV2CountedFirstOptIn"
    private static let pendingFirstOptInDayKey = "FleckAnalyticsV2PendingFirstOptInDay"
    /**
     * PostHog analytics – opt-in only.
     * Shares allowlisted counts and timing ranges to improve Fleck, with no
     * note content, personal identifiers, automatic capture, or session replay.
     * Users can change their choice in Settings at any time.
     * See: https://posthog.com/docs/privacy/data-collection
     */
    static let shared: UsageAnalytics = {
      let bundle = Bundle.main
      guard let transport = PostHogAnalyticsTransport(
        token: bundle.object(forInfoDictionaryKey: "FleckPostHogProjectToken") as? String,
        region: bundle.object(forInfoDictionaryKey: "FleckPostHogRegion") as? String,
        appVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
        osMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion
      ) else {
        return UsageAnalytics(defaults: .standard, upload: nil)
      }
      return UsageAnalytics(defaults: .standard, upload: { date, events in
        await transport.send(date: date, events: events)
      }, observesInput: true)
    }()

    @Published private(set) var isEnabled = false
    var isAvailable: Bool { upload != nil }

    private let defaults: UserDefaults
    private let upload: Upload?
    private let observesInput: Bool
    private var consent: UUID?
    private var inputMonitor: Any?
    private var inactiveObserver: AnyCancellable?
    private var scheduledFlush: Task<Void, Never>?
    private var idleCheck: Task<Void, Never>?
    private var inFlight: Task<Void, Never>?
    private var features: [Event.Feature: Int] = [:]
    private var dictationFailures: [Event.FailureCategory: Int] = [:]
    private var timings: [Event.Metric: [Event.Bucket]] = [:]
    private var dictationStarts = 0
    private var dictationOutcomes: [Event.DictationOutcome: Int] = [:]
    private var noteSaveOutcomes: [Event.NoteSaveOutcome: Int] = [:]
    private var activeDays: Set<Int> = []
    private var editingDays: Set<Int> = []
    private var lastInteraction: SuspendingClock.Instant?
    private var activeDuration: Duration = .zero
    private var editedThisEngagement = false
    private var reportedIdle = false

    init(defaults: UserDefaults, upload: Upload?, observesInput: Bool = false) {
      self.defaults = defaults
      self.upload = upload
      self.observesInput = observesInput
      defaults.removeObject(forKey: "FleckPostHogAnalyticsConsentV1")
      defaults.removeObject(forKey: "FleckAnalyticsEditingCohort")
      defaults.removeObject(forKey: "FleckAnalyticsNewOptInInstallPending")
      defaults.removeObject(forKey: "FleckAnalyticsLastInstallReportDay")
      defaults.removeObject(forKey: "FleckAnalyticsLastEditingInstallReportDay")
      if defaults.bool(forKey: Self.preferenceKey) {
        applyConsent(true)
        if isEnabled, defaults.object(forKey: Self.pendingFirstOptInDayKey) != nil {
          scheduleFlush()
        }
      } else {
        defaults.removeObject(forKey: Self.pendingFirstOptInDayKey)
      }
    }

    func setEnabled(_ enabled: Bool, on date: Date = .now) {
      guard enabled != isEnabled, !enabled || isAvailable else { return }
      defaults.set(enabled, forKey: Self.preferenceKey)
      if enabled, !defaults.bool(forKey: Self.countedFirstOptInKey) {
        defaults.set(Self.utcDay(date), forKey: Self.pendingFirstOptInDayKey)
        scheduleFlush()
      }
      applyConsent(enabled)
    }

    private func applyConsent(_ enabled: Bool) {
      guard !enabled || isAvailable else { return }
      isEnabled = enabled
      consent = enabled ? UUID() : nil
      if enabled {
        guard observesInput else { return }
        inputMonitor = NSEvent.addLocalMonitorForEvents(
          matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]
        ) { [weak self] event in
          self?.noteInteraction()
          return event
        }
        inactiveObserver = NotificationCenter.default
          .publisher(for: NSApplication.didResignActiveNotification)
          .sink { [weak self] _ in self?.endEngagement() }
      } else {
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
        inputMonitor = nil
        inactiveObserver = nil
        scheduledFlush?.cancel()
        scheduledFlush = nil
        inFlight?.cancel()
        inFlight = nil
        features.removeAll()
        dictationFailures.removeAll()
        timings.removeAll()
        dictationStarts = 0
        dictationOutcomes.removeAll()
        noteSaveOutcomes.removeAll()
        activeDays.removeAll()
        editingDays.removeAll()
        defaults.removeObject(forKey: Self.pendingFirstOptInDayKey)
        resetEngagement()
      }
    }

    func record(_ feature: Event.Feature) {
      guard isEnabled else { return }
      if feature == .noteEdited {
        guard !editedThisEngagement else { return }
        editedThisEngagement = true
      }
      increment(feature)
    }

    private func increment(_ feature: Event.Feature) {
      features[feature] = min((features[feature] ?? 0) + 1, 10_000)
      scheduleFlush()
    }

    func beginMeasurement() -> Measurement? {
      consent.map { Measurement(consent: $0, start: .now) }
    }

    func beginMeasurement(during attempt: Measurement?) -> Measurement? {
      guard let attempt, attempt.consent == consent else { return nil }
      return beginMeasurement()
    }

    func record(_ feature: Event.Feature, during measurement: Measurement?) {
      guard let measurement, measurement.consent == consent else { return }
      record(feature)
    }

    func recordDictationFailure(
      _ category: Event.FailureCategory, during measurement: Measurement?
    ) {
      guard let measurement, measurement.consent == consent else { return }
      dictationFailures[category] = min((dictationFailures[category] ?? 0) + 1, 10_000)
      scheduleFlush()
    }

    func recordDictationAttemptStarted(during measurement: Measurement?) {
      guard let measurement, measurement.consent == consent else { return }
      dictationStarts = min(dictationStarts + 1, 10_000)
      scheduleFlush()
    }

    func recordDictationOutcome(_ outcome: Event.DictationOutcome, during measurement: Measurement?) {
      guard let measurement, measurement.consent == consent else { return }
      dictationOutcomes[outcome] = min(dictationOutcomes[outcome, default: 0] + 1, 10_000)
      scheduleFlush()
    }

    func recordNoteSaveOutcome(
      _ outcome: Event.NoteSaveOutcome, during measurement: Measurement?,
      endedAt: SuspendingClock.Instant = .now
    ) {
      guard let measurement, measurement.consent == consent else { return }
      noteSaveOutcomes[outcome] = min(noteSaveOutcomes[outcome, default: 0] + 1, 10_000)
      if outcome == .saved {
        addTiming(.noteSaveLatency, duration: measurement.start.duration(to: endedAt))
      }
      scheduleFlush()
    }

    func recordHumanNoteSaved(during measurement: Measurement?, on date: Date = .now) {
      guard let measurement, measurement.consent == consent else { return }
      recordActiveDay(on: date)
      let day = Self.utcDay(date)
      if (defaults.object(forKey: Self.editingDayKey) as? Int ?? Int.min) < day {
        editingDays.insert(day)
        scheduleFlush()
      }
    }

    private func recordActiveDay(on date: Date) {
      let day = Self.utcDay(date)
      if (defaults.object(forKey: Self.activeDayKey) as? Int ?? Int.min) < day {
        activeDays.insert(day)
      }
    }

    private static func utcDay(_ date: Date) -> Int {
      Int(floor(date.timeIntervalSince1970 / 86_400))
    }

    private static func dateString(for day: Int) -> String {
      Date(timeIntervalSince1970: Double(day) * 86_400)
        .ISO8601Format(.iso8601.year().month().day().dateSeparator(.dash))
    }

    func recordUnacknowledgedSearchAction(
      burst: inout RetryBurst,
      at now: SuspendingClock.Instant = .now
    ) {
      guard let consent else { return }
      if burst.consent != consent {
        burst = RetryBurst(consent: consent)
      }
      guard burst.presses < 3 else { return }
      if let first = burst.firstPress, first.duration(to: now) <= .milliseconds(900) {
        burst.presses += 1
      } else {
        burst.firstPress = now
        burst.presses = 1
      }
      if burst.presses == 3 {
        record(.searchRepeatedWhilePending)
      }
    }

    func complete(
      _ measurement: Measurement?, feature: Event.Feature, metric: Event.Metric,
      endedAt: SuspendingClock.Instant = .now
    ) {
      guard let measurement, measurement.consent == consent else { return }
      let elapsed = measurement.start.duration(to: endedAt)
      record(feature)
      addTiming(metric, duration: elapsed)
    }

    func noteInteraction(at instant: SuspendingClock.Instant = .now, on date: Date = .now) {
      guard isEnabled else { return }
      recordActiveDay(on: date)
      if let lastInteraction {
        let gap = lastInteraction.duration(to: instant)
        if gap >= .seconds(60) {
          endEngagement()
        } else if gap > .zero {
          activeDuration += gap
        }
      }
      lastInteraction = instant
      reportedIdle = false
      if observesInput, idleCheck == nil {
        idleCheck = Task { [weak self] in
          while let last = self?.lastInteraction {
            let remaining = last.advanced(by: .seconds(30)) - .now
            if remaining > .zero {
              do { try await Task.sleep(for: remaining) } catch { return }
            } else {
              self?.idleCheck = nil
              self?.noteForegroundIdle(isVisible: NSApp.isActive && NSApp.keyWindow?.isVisible == true)
              return
            }
          }
        }
      }
      scheduleFlush()
    }

    func noteForegroundIdle(isVisible: Bool, at instant: SuspendingClock.Instant = .now) {
      guard isEnabled, isVisible, !reportedIdle, let lastInteraction,
        lastInteraction.duration(to: instant) >= .seconds(30)
      else { return }
      reportedIdle = true
      increment(.foregroundIdle)
    }

    func endEngagement() {
      guard isEnabled else { return }
      if activeDuration >= .seconds(5) {
        addTiming(.activeSession, duration: activeDuration)
        scheduleFlush()
      }
      resetEngagement()
    }

    private func resetEngagement() {
      idleCheck?.cancel()
      idleCheck = nil
      lastInteraction = nil
      activeDuration = .zero
      editedThisEngagement = false
      reportedIdle = false
    }

    private func addTiming(_ metric: Event.Metric, duration: Duration) {
      let parts = duration.components
      let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
      let ranges: [Double] = switch metric {
      case .activeSession: [5, 15, 30, 60, 120, 300, 600, 1_800, 3_600]
      case .searchLatency, .dictationFinalization: [0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2, 5, 15, 60]
      case .noteSaveLatency: [0.5, 2, 10]
      }
      guard timings[metric, default: []].count < 100 else { return }
      let bucket: Event.Bucket = if let bound = ranges.first(where: { seconds <= $0 }) {
        .atMost(bound)
      } else {
        .above(ranges[ranges.count - 1])
      }
      timings[metric, default: []].append(bucket)
    }

    private func scheduleFlush() {
      guard scheduledFlush == nil else { return }
      scheduledFlush = Task { [weak self] in
        do { try await Task.sleep(for: .seconds(60)) } catch { return }
        guard let self else { return }
        self.scheduledFlush = nil
        if let last = self.lastInteraction, last.duration(to: .now) >= .seconds(60) {
          self.endEngagement()
        }
        self.flush()
        if self.lastInteraction != nil || self.hasPendingReports {
          self.scheduleFlush()
        }
      }
    }

    private var hasPendingReports: Bool {
      !features.isEmpty || !dictationFailures.isEmpty || !timings.isEmpty
        || dictationStarts > 0 || !dictationOutcomes.isEmpty || !noteSaveOutcomes.isEmpty
        || !activeDays.isEmpty || !editingDays.isEmpty
        || defaults.object(forKey: Self.pendingFirstOptInDayKey) != nil
    }

    @discardableResult
    func flush(on date: Date = .now) -> Task<Void, Never>? {
      guard let consent, let upload, inFlight == nil, hasPendingReports else { return nil }
      var events = features.map { Event.feature($0.key, count: $0.value) }
        + dictationFailures.map { Event.dictationFailure($0.key, count: $0.value) }
        + timings.map { Event.performance($0.key, buckets: $0.value) }
        + dictationOutcomes.map { Event.dictationOutcome($0.key, count: $0.value) }
        + noteSaveOutcomes.map { Event.noteSaveOutcome($0.key, count: $0.value) }
      if dictationStarts > 0 { events.append(.dictationAttemptStarted(count: dictationStarts)) }
      features.removeAll(keepingCapacity: true)
      dictationFailures.removeAll(keepingCapacity: true)
      timings.removeAll(keepingCapacity: true)
      dictationStarts = 0
      dictationOutcomes.removeAll(keepingCapacity: true)
      noteSaveOutcomes.removeAll(keepingCapacity: true)
      let day = Self.dateString(for: Self.utcDay(date))
      inFlight = Task { [weak self] in
        guard !Task.isCancelled, let self, self.consent == consent else { return }
        self.appendInstallReports(to: &events)
        await upload(day, events)
        if self.consent == consent {
          self.inFlight = nil
        }
      }
      return inFlight
    }

    private func appendInstallReports(to events: inout [Event]) {
      if let day = defaults.object(forKey: Self.pendingFirstOptInDayKey) as? Int {
        if !defaults.bool(forKey: Self.countedFirstOptInKey) {
          events.append(.newOptInInstall(date: Self.dateString(for: day)))
          defaults.set(true, forKey: Self.countedFirstOptInKey)
        }
        defaults.removeObject(forKey: Self.pendingFirstOptInDayKey)
      }
      let active = activeDays.sorted()
      if let day = active.last {
        events += active.map { .activeInstall(date: Self.dateString(for: $0)) }
        defaults.set(day, forKey: Self.activeDayKey)
        activeDays.removeAll(keepingCapacity: true)
      }
      let editing = editingDays.sorted()
      if let day = editing.last {
        events += editing.map { .editingInstall(date: Self.dateString(for: $0)) }
        defaults.set(day, forKey: Self.editingDayKey)
        editingDays.removeAll(keepingCapacity: true)
      }
    }
  }
#endif
