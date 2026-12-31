#if os(macOS)
  import AppKit
  import Combine
  import Foundation

  @MainActor
  final class UsageAnalytics: ObservableObject {
    typealias Event = PostHogAnalyticsTransport.Event
    typealias Upload = @Sendable (String, [Event]) async -> Void
    typealias UploadWithReceipt = @Sendable (String, [Event]) async -> Bool

    struct Measurement {
      fileprivate let consent: UUID
      fileprivate let start: SuspendingClock.Instant
    }

    struct RetryBurst {
      fileprivate var consent: UUID?
      fileprivate var firstPress: SuspendingClock.Instant?
      fileprivate var presses = 0
    }

    private struct EditingCohort: Codable, Equatable {
      let startedAt: Date
      var firstEditDay: Int?
      var milestones: Set<Event.EditingMilestone> = []
      var attemptedMilestones: Set<Event.EditingMilestone> = []
      var startAccepted = false
    }

    private struct PendingReports: Codable {
      var features: [Event.Feature: Int] = [:]
      var dictationFailures: [Event.FailureCategory: Int] = [:]
      var dictationStarts = 0
      var dictationOutcomes: [Event.DictationOutcome: Int] = [:]
      var noteSaveOutcomes: [Event.NoteSaveOutcome: Int] = [:]
      var timings: [Event.Metric: [Event.Bucket]] = [:]
      var installActivityDays: Set<Int> = []
      var editingInstallDays: Set<Int> = []

      var isEmpty: Bool {
        features.isEmpty && dictationFailures.isEmpty && dictationStarts == 0
          && dictationOutcomes.isEmpty && noteSaveOutcomes.isEmpty && timings.isEmpty
          && installActivityDays.isEmpty && editingInstallDays.isEmpty
      }
    }

    static let preferenceKey = "FleckPostHogAnalyticsConsentV1"
    static let sharedChoiceKey = "FleckPostHogAnalyticsConsentV2"
    static let defaultOnNoticeKey = "FleckAnalyticsDefaultOnNoticePending"
    private static let freshInstallNoticeKey = "FleckAnalyticsFreshInstallNotice"
    private static let defaultOnNoticePresentedKey = "FleckAnalyticsDefaultOnNoticePresented"
    private static let heldReportsKey = "FleckAnalyticsHeldReports"
    private static let firstSeenDayKey = "FleckAnalyticsFirstSeenDay"
    private static let lastInstallReportDayKey = "FleckAnalyticsLastInstallReportDay"
    private static let lastEditingInstallReportDayKey = "FleckAnalyticsLastEditingInstallReportDay"
    private static let newOptInInstallPendingKey = "FleckAnalyticsNewOptInInstallPending"
    private static let sharedActiveDayKey = "FleckAnalyticsV2LastActiveDay"
    private static let sharedEditingDayKey = "FleckAnalyticsV2LastEditingDay"
    private static let editingCohortKey = "FleckAnalyticsEditingCohort"
    private static let secondsPerDay: TimeInterval = 86_400
    /**
     * PostHog analytics – anonymous reports, on by default in configured builds.
     * Shares allowlisted counts and timing ranges with a new random ID per row,
     * with no note content, search text, file paths, persistent identifiers,
     * automatic capture, or session replay. A stored choice always wins, and
     * users can change it in Settings at any time.
     * See: https://posthog.com/docs/privacy/data-collection
     */
    static let shared: UsageAnalytics = {
      let bundle = Bundle.main
      guard let transport = PostHogAnalyticsTransport(
        token: bundle.object(forInfoDictionaryKey: "FleckPostHogProjectToken") as? String,
        region: bundle.object(forInfoDictionaryKey: "FleckPostHogRegion") as? String,
        appVersion: PostHogAnalyticsTransport.reportedAppVersion(
          shortVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
          channel: bundle.object(forInfoDictionaryKey: "FleckAnalyticsChannel") as? String
        ),
        osMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion
      ) else {
        return UsageAnalytics(defaults: .standard, upload: nil)
      }
      return UsageAnalytics(defaults: .standard, uploadWithReceipt: { date, events in
        await transport.send(date: date, events: events)
      }, observesInput: true, enabledByDefault: true)
    }()

    @Published private(set) var isEnabled = false
    @Published private(set) var showsDefaultOnNotice = false
    var isAvailable: Bool { upload != nil }
    var defaultOnNoticeMessage: String {
      defaults.bool(forKey: Self.freshInstallNoticeKey)
        ? "Fleck shares anonymous usage counts and speed."
        : "Fleck now shares anonymous usage counts and speed."
    }
    private var waitsForDefaultOnNotice: Bool {
      showsDefaultOnNotice && !defaults.bool(forKey: Self.defaultOnNoticePresentedKey)
    }

    private let defaults: UserDefaults
    private let upload: UploadWithReceipt?
    private let observesInput: Bool
    private var consent: UUID?
    private var installDateEstimate: Date?
    private var firstSeenDay: Int?
    private var enabledByDefaultThisLaunch = false
    private var inputMonitor: Any?
    private var inactiveObserver: AnyCancellable?
    private var activeObserver: AnyCancellable?
    private var terminationObserver: AnyCancellable?
    private var hangMonitor: MainThreadHangMonitor?
    private var scheduledFlush: Task<Void, Never>?
    private var idleCheck: Task<Void, Never>?
    private var inFlight: Task<Void, Never>?
    private var pending = PendingReports()
    private var shouldCheckpointHeldReports = false
    private var lastInstallReportDay: Int?
    private var lastEditingInstallReportDay: Int?
    private var editingCohort: EditingCohort?
    private var lastInteraction: SuspendingClock.Instant?
    private var activeDuration: Duration = .zero
    private var editedThisEngagement = false
    private var reportedIdle = false

    convenience init(defaults: UserDefaults, upload: Upload?, observesInput: Bool = false) {
      let uploadWithReceipt: UploadWithReceipt?
      if let upload {
        uploadWithReceipt = { date, events in
          await upload(date, events)
          return true
        }
      } else {
        uploadWithReceipt = nil
      }
      self.init(defaults: defaults, uploadWithReceipt: uploadWithReceipt, observesInput: observesInput)
    }

    init(
      defaults: UserDefaults, uploadWithReceipt: UploadWithReceipt?, observesInput: Bool = false,
      enabledByDefault: Bool = false
    ) {
      self.defaults = defaults
      upload = uploadWithReceipt
      self.observesInput = observesInput
      lastInstallReportDay = Self.latestDay(
        defaults, Self.lastInstallReportDayKey, Self.sharedActiveDayKey)
      lastEditingInstallReportDay = Self.latestDay(
        defaults, Self.lastEditingInstallReportDayKey, Self.sharedEditingDayKey)
      let choices = [Self.preferenceKey, Self.sharedChoiceKey].compactMap {
        defaults.object(forKey: $0) as? Bool
      }
      let storedChoice = choices.isEmpty ? nil : !choices.contains(false)
      if storedChoice == false {
        storeChoice(false)
        defaults.removeObject(forKey: Self.defaultOnNoticeKey)
        defaults.removeObject(forKey: Self.editingCohortKey)
        defaults.removeObject(forKey: Self.newOptInInstallPendingKey)
        defaults.removeObject(forKey: Self.heldReportsKey)
      } else if defaults.object(forKey: Self.sharedChoiceKey) != nil {
        defaults.removeObject(forKey: Self.defaultOnNoticeKey)
      }
      if storedChoice ?? (enabledByDefault && uploadWithReceipt != nil) {
        editingCohort = defaults.data(forKey: Self.editingCohortKey).flatMap {
          try? JSONDecoder().decode(EditingCohort.self, from: $0)
        }
        if storedChoice == nil {
          defaults.set(true, forKey: Self.defaultOnNoticeKey)
          defaults.set(true, forKey: Self.preferenceKey)
        }
        enabledByDefaultThisLaunch = storedChoice == nil
        apply(true)
        showsDefaultOnNotice = defaults.bool(forKey: Self.defaultOnNoticeKey)
        if isEnabled {
          if let data = defaults.data(forKey: Self.heldReportsKey),
            let restored = try? JSONDecoder().decode(PendingReports.self, from: data)
          {
            pending = restored
            scheduleFlush()
          }
          shouldCheckpointHeldReports = waitsForDefaultOnNotice || !pending.isEmpty
          if shouldCheckpointHeldReports, observesInput {
            terminationObserver = NotificationCenter.default
              .publisher(for: NSApplication.willTerminateNotification)
              .sink { [weak self] _ in self?.checkpointHeldReports() }
          }
        }
      }
      firstSeenDay = defaults.object(forKey: Self.firstSeenDayKey) as? Int
    }

    private static func latestDay(_ defaults: UserDefaults, _ keys: String...) -> Int? {
      keys.compactMap { defaults.object(forKey: $0) as? Int }.max()
    }

    func noteFreshInstall() {
      guard showsDefaultOnNotice else { return }
      defaults.set(true, forKey: Self.freshInstallNoticeKey)
    }

    func acknowledgeDefaultOnNotice() {
      defaults.removeObject(forKey: Self.defaultOnNoticeKey)
      defaults.removeObject(forKey: Self.freshInstallNoticeKey)
      defaults.removeObject(forKey: Self.defaultOnNoticePresentedKey)
      showsDefaultOnNotice = false
    }

    func noteDefaultOnNoticePresented() {
      guard isEnabled, waitsForDefaultOnNotice else { return }
      defaults.set(true, forKey: Self.defaultOnNoticePresentedKey)
    }

    func checkpointHeldReports() {
      guard isEnabled, shouldCheckpointHeldReports else { return }
      endEngagement()
      guard !pending.isEmpty, let data = try? JSONEncoder().encode(pending) else { return }
      defaults.set(data, forKey: Self.heldReportsKey)
    }

    func noteAppLaunch(
      installedAt installDate: Date?, launchDuration: Duration?, now: Date = .now
    ) {
      installDateEstimate = installDate
      if enabledByDefaultThisLaunch, isEnabled, let installDate,
        now.timeIntervalSince(installDate) < Self.secondsPerDay
      {
        defaults.set(true, forKey: Self.newOptInInstallPendingKey)
      }
      enabledByDefaultThisLaunch = false
      guard isEnabled, let launchDuration, launchDuration > .zero, launchDuration < .seconds(120)
      else { return }
      addTiming(.appLaunch, duration: launchDuration)
      scheduleFlush()
    }

    static func processStartDate() -> Date? {
      var info = kinfo_proc()
      var size = MemoryLayout<kinfo_proc>.stride
      var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
      guard sysctl(&name, u_int(name.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
      let start = info.kp_proc.p_un.__p_starttime
      return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000)
    }

    func recordMainThreadHang(_ duration: Duration) {
      guard isEnabled else { return }
      addTiming(.mainThreadHang, duration: duration)
      scheduleFlush()
    }

    func setEnabled(_ enabled: Bool) {
      guard enabled != isEnabled, !enabled || isAvailable else { return }
      if enabled, defaults.object(forKey: Self.preferenceKey) == nil,
        defaults.object(forKey: Self.sharedChoiceKey) == nil
      {
        defaults.set(true, forKey: Self.newOptInInstallPendingKey)
      }
      storeChoice(enabled)
      apply(enabled)
    }

    private func storeChoice(_ enabled: Bool) {
      defaults.set(enabled, forKey: Self.preferenceKey)
      defaults.set(enabled, forKey: Self.sharedChoiceKey)
    }

    private func apply(_ enabled: Bool) {
      guard enabled != isEnabled, !enabled || isAvailable else { return }
      isEnabled = enabled
      consent = enabled ? UUID() : nil
      if enabled {
        guard observesInput else { return }
        let hangMonitor = MainThreadHangMonitor { [weak self] duration in
          self?.recordMainThreadHang(duration)
        }
        self.hangMonitor = hangMonitor
        if NSApp?.isActive == true { hangMonitor.start() }
        activeObserver = NotificationCenter.default
          .publisher(for: NSApplication.didBecomeActiveNotification)
          .sink { _ in hangMonitor.start() }
        inputMonitor = NSEvent.addLocalMonitorForEvents(
          matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]
        ) { [weak self] event in
          self?.noteInteraction()
          self?.noteInstallActivity()
          return event
        }
        inactiveObserver = NotificationCenter.default
          .publisher(for: NSApplication.didResignActiveNotification)
          .sink { [weak self] _ in
            self?.hangMonitor?.stop()
            self?.endEngagement()
          }
      } else {
        acknowledgeDefaultOnNotice()
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
        inputMonitor = nil
        inactiveObserver = nil
        activeObserver = nil
        terminationObserver = nil
        hangMonitor?.stop()
        hangMonitor = nil
        scheduledFlush?.cancel()
        scheduledFlush = nil
        inFlight?.cancel()
        inFlight = nil
        pending = PendingReports()
        shouldCheckpointHeldReports = false
        defaults.removeObject(forKey: Self.heldReportsKey)
        setEditingCohort(nil)
        defaults.removeObject(forKey: Self.newOptInInstallPendingKey)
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
      pending.features[feature] = min((pending.features[feature] ?? 0) + 1, 10_000)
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
      pending.dictationFailures[category] = min((pending.dictationFailures[category] ?? 0) + 1, 10_000)
      scheduleFlush()
    }

    func recordDictationAttemptStarted(during measurement: Measurement?) {
      guard let measurement, measurement.consent == consent else { return }
      pending.dictationStarts = min(pending.dictationStarts + 1, 10_000)
      scheduleFlush()
    }

    func recordDictationOutcome(_ outcome: Event.DictationOutcome, during measurement: Measurement?) {
      guard let measurement, measurement.consent == consent else { return }
      pending.dictationOutcomes[outcome] = min((pending.dictationOutcomes[outcome] ?? 0) + 1, 10_000)
      scheduleFlush()
    }

    func recordNoteSaveOutcome(
      _ outcome: Event.NoteSaveOutcome, during measurement: Measurement?,
      endedAt: SuspendingClock.Instant = .now
    ) {
      guard let measurement, measurement.consent == consent else { return }
      pending.noteSaveOutcomes[outcome] = min((pending.noteSaveOutcomes[outcome] ?? 0) + 1, 10_000)
      if outcome == .saved {
        addTiming(.noteSaveLatency, duration: measurement.start.duration(to: endedAt))
      }
      scheduleFlush()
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

    func noteInteraction(at instant: SuspendingClock.Instant = .now) {
      guard isEnabled else { return }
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

    func noteInstallActivity(on date: Date = .now) {
      guard isEnabled else { return }
      let day = Self.utcDay(date)
      if let cohort = editingCohort, day - Self.utcDay(cohort.startedAt) >= 7,
        pendingEditingMilestones.isEmpty, !defaults.bool(forKey: Self.newOptInInstallPendingKey)
      {
        setEditingCohort(nil)
      }
      if firstSeenDay == nil {
        let seen = min(installDateEstimate.map(Self.utcDay) ?? day, day)
        firstSeenDay = seen
        defaults.set(seen, forKey: Self.firstSeenDayKey)
      }
      if let lastInstallReportDay, day <= lastInstallReportDay { return }
      if pending.installActivityDays.insert(day).inserted {
        if editingCohort == nil, defaults.bool(forKey: Self.newOptInInstallPendingKey) {
          setEditingCohort(EditingCohort(startedAt: date))
        }
        scheduleFlush()
      }
    }

    func recordHumanNoteSaved(during measurement: Measurement?, on date: Date = .now) {
      guard let measurement, measurement.consent == consent else { return }
      noteInstallActivity(on: date)
      let day = Self.utcDay(date)
      if lastEditingInstallReportDay.map({ day > $0 }) ?? true {
        pending.editingInstallDays.insert(day)
      }
      if var cohort = editingCohort {
        let elapsed = date.timeIntervalSince(cohort.startedAt)
        let offset = day - Self.utcDay(cohort.startedAt)
        if elapsed >= 0, (0...6).contains(offset) {
          if let firstEditDay = cohort.firstEditDay {
            if day > firstEditDay, offset >= 1 {
              cohort.milestones.insert(.repeatEdit)
            }
          } else {
            cohort.firstEditDay = day
            if elapsed < Self.secondsPerDay {
              cohort.milestones.insert(.firstEdit)
            }
          }
          setEditingCohort(cohort)
        }
      }
      if !pending.editingInstallDays.isEmpty || !pendingEditingMilestones.isEmpty { scheduleFlush() }
    }

    private var pendingEditingMilestones: Set<Event.EditingMilestone> {
      guard let cohort = editingCohort, cohort.startAccepted else { return [] }
      return cohort.milestones.subtracting(cohort.attemptedMilestones)
    }

    private func setEditingCohort(_ cohort: EditingCohort?) {
      guard editingCohort != cohort else { return }
      editingCohort = cohort
      if let cohort, let value = try? JSONEncoder().encode(cohort) {
        defaults.set(value, forKey: Self.editingCohortKey)
      } else {
        defaults.removeObject(forKey: Self.editingCohortKey)
      }
    }

    private static func utcDay(_ date: Date) -> Int {
      Int(floor(date.timeIntervalSince1970 / secondsPerDay))
    }

    private static func dateString(_ date: Date) -> String {
      date.ISO8601Format(.iso8601.year().month().day().dateSeparator(.dash))
    }

    private static func dateString(forUTCday day: Int) -> String {
      dateString(Date(timeIntervalSince1970: Double(day) * secondsPerDay))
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
      case .noteSaveLatency: [0.01, 0.05, 0.1, 0.25, 0.5, 1, 2, 5, 15, 60]
      case .appLaunch: [0.25, 0.5, 1, 2, 3, 5, 10, 30]
      case .mainThreadHang: [0.25, 0.5, 1, 2, 5, 10, 30]
      }
      guard pending.timings[metric, default: []].count < 100 else { return }
      let bucket: Event.Bucket = if let bound = ranges.first(where: { seconds <= $0 }) {
        .atMost(bound)
      } else {
        .above(ranges[ranges.count - 1])
      }
      pending.timings[metric, default: []].append(bucket)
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
      !pending.isEmpty || !pendingEditingMilestones.isEmpty
    }

    @discardableResult
    func flush(on date: Date = .now) -> Task<Void, Never>? {
      guard let consent, let upload, inFlight == nil, hasPendingReports, !waitsForDefaultOnNotice
      else { return nil }
      if shouldCheckpointHeldReports {
        shouldCheckpointHeldReports = false
        terminationObserver = nil
        defaults.removeObject(forKey: Self.heldReportsKey)
      }
      var events = pending.features.map { Event.feature($0.key, count: $0.value) }
        + pending.dictationFailures.map { Event.dictationFailure($0.key, count: $0.value) }
        + pending.timings.map { Event.performance($0.key, buckets: $0.value) }
        + pending.dictationOutcomes.map { Event.dictationOutcome($0.key, count: $0.value) }
        + pending.noteSaveOutcomes.map { Event.noteSaveOutcome($0.key, count: $0.value) }
      if pending.dictationStarts > 0 { events.append(.dictationAttemptStarted(count: pending.dictationStarts)) }
      pending.features.removeAll(keepingCapacity: true)
      pending.dictationFailures.removeAll(keepingCapacity: true)
      pending.timings.removeAll(keepingCapacity: true)
      pending.dictationStarts = 0
      pending.dictationOutcomes.removeAll(keepingCapacity: true)
      pending.noteSaveOutcomes.removeAll(keepingCapacity: true)
      let day = Self.dateString(date)
      inFlight = Task { [weak self] in
        guard !Task.isCancelled, self?.consent == consent else { return }
        let cohortStart = self?.appendInstallReports(to: &events)
        let accepted = await upload(day, events)
        if let self, self.consent == consent {
          if let cohortStart, var cohort = self.editingCohort, cohort.startedAt == cohortStart {
            if accepted {
              cohort.startAccepted = true
              self.setEditingCohort(cohort)
            } else {
              self.setEditingCohort(nil)
            }
          }
          self.inFlight = nil
        }
      }
      return inFlight
    }

    private func appendInstallReports(to events: inout [Event]) -> Date? {
      var cohortStart: Date?
      let activityDays = pending.installActivityDays.sorted()
      if let lastDay = activityDays.last {
        events += activityDays.map { day in
          .activeInstall(
            date: Self.dateString(forUTCday: day),
            installAge: Event.InstallAge(days: firstSeenDay.map { day - $0 } ?? 0)
          )
        }
        if let cohort = editingCohort, defaults.bool(forKey: Self.newOptInInstallPendingKey) {
          events.append(.newOptInInstall(date: Self.dateString(cohort.startedAt)))
          cohortStart = cohort.startedAt
          defaults.removeObject(forKey: Self.newOptInInstallPendingKey)
        }
        lastInstallReportDay = lastDay
        defaults.set(lastDay, forKey: Self.lastInstallReportDayKey)
        pending.installActivityDays.removeAll(keepingCapacity: true)
      }
      let editingDays = pending.editingInstallDays.sorted()
      if let lastDay = editingDays.last {
        events += editingDays.map { .editingInstall(date: Self.dateString(forUTCday: $0)) }
        lastEditingInstallReportDay = lastDay
        defaults.set(lastDay, forKey: Self.lastEditingInstallReportDayKey)
        pending.editingInstallDays.removeAll(keepingCapacity: true)
      }
      if var cohort = editingCohort, cohort.startAccepted || cohortStart != nil {
        let cohortDate = Self.dateString(cohort.startedAt)
        let milestones = cohort.milestones.subtracting(cohort.attemptedMilestones)
        events += milestones.sorted { $0.rawValue < $1.rawValue }.map {
          .editingMilestone($0, cohortDate: cohortDate)
        }
        cohort.attemptedMilestones.formUnion(milestones)
        setEditingCohort(cohort)
      }
      return cohortStart
    }
  }

  final class MainThreadHangMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.harryjin.fleck.analytics.hang-monitor", qos: .utility)
    private let threshold: Duration
    private let report: @MainActor (Duration) -> Void
    private var timer: DispatchSourceTimer?
    private var awaitingReply = false

    init(threshold: Duration = .milliseconds(250), report: @escaping @MainActor (Duration) -> Void) {
      self.threshold = threshold
      self.report = report
    }

    func start() {
      queue.async { [self] in
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in self?.ping() }
        timer.resume()
        self.timer = timer
      }
    }

    func stop() {
      queue.async { [self] in
        timer?.cancel()
        timer = nil
        awaitingReply = false
      }
    }

    private func ping() {
      guard !awaitingReply else { return }
      awaitingReply = true
      let sent = SuspendingClock.now
      DispatchQueue.main.async { [self] in
        let delay = sent.duration(to: .now)
        queue.async { [self] in awaitingReply = false }
        guard delay >= threshold, delay < .seconds(60) else { return }
        MainActor.assumeIsolated { report(delay) }
      }
    }

    deinit { timer?.cancel() }
  }
#endif
