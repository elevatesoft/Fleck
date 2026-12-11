#if os(macOS)
  import Foundation
  import Testing

  @testable import FleckApp

  @MainActor
  struct UsageAnalyticsTests {
    private actor MockIngest {
      struct Batch: Sendable {
        let date: String
        let events: [UsageAnalytics.Event]
      }

      private(set) var batches: [Batch] = []

      func send(_ date: String, _ events: [UsageAnalytics.Event]) {
        batches.append(Batch(date: date, events: events))
      }
    }

    private func withAnalytics(
      _ test: @MainActor (UsageAnalytics, UserDefaults, MockIngest) async throws -> Void
    ) async throws {
      let suite = "FleckUsageAnalyticsTests-\(UUID())"
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let mock = MockIngest()
      let analytics = UsageAnalytics(defaults: defaults, upload: { date, events in
        await mock.send(date, events)
      })
      defer { analytics.setEnabled(false) }
      try await test(analytics, defaults, mock)
    }

    @Test func disabledByDefaultAndAnUnconfiguredBuildCannotEnableCollection() async throws {
      try await withAnalytics { analytics, defaults, mock in
        #expect(!analytics.isEnabled)
        #expect(analytics.beginMeasurement() == nil)
        analytics.record(.noteCreated)
        #expect(analytics.flush() == nil)
        #expect(await mock.batches.isEmpty)

        analytics.setEnabled(true)
        #expect(defaults.bool(forKey: UsageAnalytics.preferenceKey))
        let unavailable = UsageAnalytics(defaults: defaults, upload: nil)
        #expect(!unavailable.isAvailable)
        #expect(!unavailable.isEnabled)
        unavailable.setEnabled(true)
        #expect(!unavailable.isEnabled)
      }
    }

    @Test func revocationDropsUnsentDataAndInvalidatesOldMeasurements() async throws {
      try await withAnalytics { analytics, defaults, mock in
        analytics.setEnabled(true)
        let pending = try #require(analytics.beginMeasurement())
        analytics.record(.noteCreated)
        analytics.setEnabled(false)
        #expect(!defaults.bool(forKey: UsageAnalytics.preferenceKey))
        #expect(analytics.flush() == nil)

        analytics.setEnabled(true)
        #expect(analytics.beginMeasurement(during: nil) == nil)
        #expect(analytics.beginMeasurement(during: pending) == nil)
        analytics.complete(pending, feature: .noteSearched, metric: .searchLatency)
        let upload = try #require(analytics.flush())
        await upload.value
        let events = try #require(await mock.batches.first?.events)
        #expect(events.count == 1)
        #expect(events.contains { if case .newOptInInstall = $0 { true } else { false } })
      }
    }

    @Test func revocationCancelsAnUploadThatAlreadyStarted() async throws {
      let suite = "FleckUsageAnalyticsTests-\(UUID())"
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let (started, signal) = AsyncStream.makeStream(of: Void.self)
      let analytics = UsageAnalytics(defaults: defaults, upload: { _, _ in
        signal.yield()
        signal.finish()
        try? await Task.sleep(for: .seconds(60))
      })
      analytics.setEnabled(true)
      analytics.record(.noteCreated)
      let upload = try #require(analytics.flush())
      var start = started.makeAsyncIterator()
      _ = await start.next()

      analytics.setEnabled(false)
      #expect(upload.isCancelled)
      await upload.value
      #expect(analytics.flush() == nil)
    }

    @Test func countsFeaturesAndReportsOnlyBucketedTimeBetweenInteractions() async throws {
      try await withAnalytics { analytics, _, mock in
        let date = Date(timeIntervalSince1970: 0)
        analytics.setEnabled(true, on: date)
        analytics.record(.noteCreated)
        analytics.record(.noteCreated)
        analytics.record(.noteEdited)
        analytics.record(.noteEdited)
        analytics.endEngagement()
        let start = SuspendingClock.now
        analytics.noteInteraction(at: start, on: date)
        analytics.noteInteraction(at: start.advanced(by: .seconds(12)), on: date)
        analytics.noteInteraction(at: start.advanced(by: .seconds(300)), on: date)
        analytics.endEngagement()

        let upload = try #require(analytics.flush(on: Date(timeIntervalSince1970: 0)))
        await upload.value
        let batch = try #require(await mock.batches.first)
        #expect(batch.date == "1970-01-01")
        #expect(batch.events.count == 5)
        #expect(batch.events.contains(.feature(.noteCreated, count: 2)))
        #expect(batch.events.contains(.feature(.noteEdited, count: 1)))
        #expect(batch.events.contains(.performance(.activeSession, buckets: [.atMost(15)])))
        #expect(batch.events.contains(.activeInstall(date: "1970-01-01")))
        #expect(batch.events.contains(.newOptInInstall(date: "1970-01-01")))
        #expect(analytics.flush() == nil)
      }
    }

    @Test func reportsIdleOncePerIdlePeriodOnlyForAVisibleForegroundWindow() async throws {
      try await withAnalytics { analytics, _, mock in
        let date = Date(timeIntervalSince1970: 0)
        analytics.setEnabled(true, on: date)
        let start = SuspendingClock.now
        analytics.noteInteraction(at: start, on: date)
        analytics.noteForegroundIdle(isVisible: true, at: start.advanced(by: .seconds(29)))
        analytics.noteForegroundIdle(isVisible: false, at: start.advanced(by: .seconds(31)))
        let initialUpload = try #require(analytics.flush())
        await initialUpload.value
        #expect(await mock.batches.first?.events == [
          .newOptInInstall(date: "1970-01-01"), .activeInstall(date: "1970-01-01"),
        ])
        analytics.noteForegroundIdle(isVisible: true, at: start.advanced(by: .seconds(32)))
        analytics.noteForegroundIdle(isVisible: true, at: start.advanced(by: .seconds(40)))
        let upload = try #require(analytics.flush())
        await upload.value
        let batch = try #require(await mock.batches.last)
        #expect(batch.events == [.feature(.foregroundIdle, count: 1)])
      }
    }

    @Test func savedConsentRestoresAcrossRuntimeInstances() async throws {
      try await withAnalytics { analytics, defaults, mock in
        analytics.setEnabled(true)
        let relaunched = UsageAnalytics(defaults: defaults, upload: { date, events in
          await mock.send(date, events)
        })
        #expect(relaunched.isEnabled)
        relaunched.setEnabled(false)
        let optedOut = UsageAnalytics(defaults: defaults, upload: { _, _ in })
        #expect(!optedOut.isEnabled)
      }
    }

    @Test func retryBurstsCountOnceAndResetWithConsent() async throws {
      try await withAnalytics { analytics, _, mock in
        var burst = UsageAnalytics.RetryBurst()
        let start = SuspendingClock.now
        for step in 0..<3 {
          analytics.recordUnacknowledgedSearchAction(burst: &burst,
            at: start.advanced(by: .milliseconds(step * 100)))
        }
        #expect(analytics.flush() == nil)
        analytics.setEnabled(true, on: Date(timeIntervalSince1970: 0))
        for step in [0, 1000, 1100, 1200, 1300] {
          analytics.recordUnacknowledgedSearchAction(burst: &burst,
            at: start.advanced(by: .milliseconds(step)))
        }
        let upload = try #require(analytics.flush())
        await upload.value
        #expect(await mock.batches.first?.events == [
          .feature(.searchRepeatedWhilePending, count: 1), .newOptInInstall(date: "1970-01-01"),
        ])

        analytics.setEnabled(false)
        analytics.setEnabled(true)
        analytics.recordUnacknowledgedSearchAction(burst: &burst, at: start.advanced(by: .seconds(2)))
        #expect(analytics.flush() == nil)
      }
    }

    @Test func failureCategoriesAggregateAndRevocationClearsPendingFailures() async throws {
      try await withAnalytics { analytics, _, mock in
        analytics.setEnabled(true, on: Date(timeIntervalSince1970: 0))
        let attempt = try #require(analytics.beginMeasurement())
        analytics.recordDictationFailure(.capture, during: attempt)
        analytics.recordDictationFailure(.capture, during: attempt)
        let upload = try #require(analytics.flush())
        await upload.value
        #expect(await mock.batches.first?.events == [
          .dictationFailure(.capture, count: 2), .newOptInInstall(date: "1970-01-01"),
        ])
        analytics.recordDictationFailure(.save, during: attempt)
        analytics.setEnabled(false)
        analytics.setEnabled(true)
        analytics.recordDictationFailure(.save, during: attempt)
        #expect(analytics.flush() == nil)
      }
    }

    @Test func legacyOptInDoesNotAuthorizeNewReportsAndOldCohortStateIsCleared() async throws {
      let suite = "FleckUsageAnalyticsTests-\(UUID())"
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      defaults.set(true, forKey: "FleckPostHogAnalyticsConsentV1")
      defaults.set(Data([1, 2, 3]), forKey: "FleckAnalyticsEditingCohort")
      defaults.set(true, forKey: "FleckAnalyticsNewOptInInstallPending")
      let mock = MockIngest()
      let analytics = UsageAnalytics(defaults: defaults, upload: { date, events in
        await mock.send(date, events)
      })
      #expect(!analytics.isEnabled)
      #expect(analytics.beginMeasurement() == nil)
      #expect(defaults.object(forKey: "FleckPostHogAnalyticsConsentV1") == nil)
      #expect(defaults.object(forKey: "FleckAnalyticsEditingCohort") == nil)
      #expect(defaults.object(forKey: "FleckAnalyticsNewOptInInstallPending") == nil)
      #expect(analytics.flush() == nil)
      #expect(await mock.batches.isEmpty)
    }

    @Test func dailyCountsDeduplicateAcrossRelaunchAndReconsent() async throws {
      try await withAnalytics { analytics, defaults, mock in
        let day = Date(timeIntervalSince1970: 86_399)
        let tomorrow = day.addingTimeInterval(1)
        analytics.setEnabled(true, on: day)
        let edit = try #require(analytics.beginMeasurement())
        analytics.noteInteraction(on: day)
        analytics.recordHumanNoteSaved(during: edit, on: day)
        analytics.recordHumanNoteSaved(during: edit, on: day)
        await analytics.flush(on: day)?.value
        #expect(await mock.batches.first?.events == [
          .newOptInInstall(date: "1970-01-01"),
          .activeInstall(date: "1970-01-01"),
          .editingInstall(date: "1970-01-01"),
        ])

        analytics.setEnabled(false)
        let relaunched = UsageAnalytics(defaults: defaults, upload: { date, events in
          await mock.send(date, events)
        })
        defer { relaunched.setEnabled(false) }
        relaunched.setEnabled(true, on: day)
        let fresh = try #require(relaunched.beginMeasurement())
        relaunched.noteInteraction(on: day)
        relaunched.recordHumanNoteSaved(during: fresh, on: day)
        relaunched.recordHumanNoteSaved(during: edit, on: tomorrow)
        #expect(relaunched.flush(on: day) == nil)
        relaunched.recordHumanNoteSaved(during: fresh, on: tomorrow)
        await relaunched.flush(on: tomorrow)?.value
        #expect(await mock.batches.last?.events == [
          .activeInstall(date: "1970-01-02"),
          .editingInstall(date: "1970-01-02"),
        ])
      }
    }

    @Test func relaunchBeforeFlushRetainsOnlyTheOriginalConsentDay() async throws {
      try await withAnalytics { analytics, defaults, mock in
        let optedIn = Date(timeIntervalSince1970: 0)
        let nextDay = optedIn.addingTimeInterval(86_400)
        analytics.setEnabled(true, on: optedIn)
        let relaunched = UsageAnalytics(defaults: defaults, upload: { date, events in
          await mock.send(date, events)
        })
        defer { relaunched.setEnabled(false) }
        let upload = try #require(relaunched.flush(on: nextDay))
        await upload.value
        #expect(await mock.batches.first?.events == [.newOptInInstall(date: "1970-01-01")])
        #expect(relaunched.flush(on: nextDay) == nil)
      }
    }

    @Test func saveTimingUsesOnlyCoarseSuccessfulSaveBuckets() async throws {
      try await withAnalytics { analytics, _, mock in
        let date = Date(timeIntervalSince1970: 0)
        analytics.setEnabled(true, on: date)
        let measurement = try #require(analytics.beginMeasurement())
        let now = SuspendingClock.now
        analytics.recordNoteSaveOutcome(.failed, during: measurement, endedAt: now)
        analytics.recordNoteSaveOutcome(
          .saved, during: measurement, endedAt: now.advanced(by: .seconds(1)))
        analytics.recordNoteSaveOutcome(
          .saved, during: measurement, endedAt: now.advanced(by: .seconds(20)))
        await analytics.flush(on: date)?.value
        let events = try #require(await mock.batches.first?.events)
        #expect(events.count == 4)
        #expect(events.contains(.noteSaveOutcome(.failed, count: 1)))
        #expect(events.contains(.noteSaveOutcome(.saved, count: 2)))
        #expect(events.contains(.performance(.noteSaveLatency, buckets: [.atMost(2), .above(10)])))
      }
    }
  }
#endif
