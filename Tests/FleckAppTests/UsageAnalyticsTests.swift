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
        #expect(analytics.flush() == nil)
        #expect(await mock.batches.isEmpty)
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
        analytics.setEnabled(true)
        analytics.record(.noteCreated)
        analytics.record(.noteCreated)
        analytics.record(.noteEdited)
        analytics.record(.noteEdited)
        analytics.endEngagement()
        let start = SuspendingClock.now
        analytics.noteInteraction(at: start)
        analytics.noteInteraction(at: start.advanced(by: .seconds(12)))
        analytics.noteInteraction(at: start.advanced(by: .seconds(300)))
        analytics.endEngagement()

        let upload = try #require(analytics.flush(on: Date(timeIntervalSince1970: 0)))
        await upload.value
        let batch = try #require(await mock.batches.first)
        #expect(batch.date == "1970-01-01")
        #expect(batch.events.count == 3)
        #expect(batch.events.contains(.feature(.noteCreated, count: 2)))
        #expect(batch.events.contains(.feature(.noteEdited, count: 1)))
        #expect(batch.events.contains(.performance(.activeSession, buckets: [.atMost(15)])))
        #expect(analytics.flush() == nil)
      }
    }

    @Test func reportsIdleOncePerIdlePeriodOnlyForAVisibleForegroundWindow() async throws {
      try await withAnalytics { analytics, _, mock in
        analytics.setEnabled(true)
        let start = SuspendingClock.now
        analytics.noteInteraction(at: start)
        analytics.noteForegroundIdle(isVisible: true, at: start.advanced(by: .seconds(29)))
        analytics.noteForegroundIdle(isVisible: false, at: start.advanced(by: .seconds(31)))
        #expect(analytics.flush() == nil)
        analytics.noteForegroundIdle(isVisible: true, at: start.advanced(by: .seconds(32)))
        analytics.noteForegroundIdle(isVisible: true, at: start.advanced(by: .seconds(40)))
        let upload = try #require(analytics.flush())
        await upload.value
        let batch = try #require(await mock.batches.first)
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

    @Test func reportsOneActiveInstallPerInteractionDayAndOnlyOneNewOptIn() async throws {
      try await withAnalytics { analytics, defaults, mock in
        let beforeMidnight = Date(timeIntervalSince1970: 86_399)
        let midnight = Date(timeIntervalSince1970: 86_400)
        analytics.noteInstallActivity(on: beforeMidnight)
        analytics.setEnabled(true)
        #expect(analytics.flush(on: midnight) == nil)
        analytics.noteInstallActivity(on: beforeMidnight)
        analytics.noteInstallActivity(on: beforeMidnight)
        analytics.noteInstallActivity(on: midnight)
        let first = try #require(analytics.flush(on: midnight))
        await first.value

        let batch = try #require(await mock.batches.first)
        #expect(batch.events == [
          .activeInstall(date: "1970-01-01", installAge: .firstDay),
          .activeInstall(date: "1970-01-02", installAge: .firstWeek),
          .newOptInInstall(date: "1970-01-01"),
        ])

        let relaunched = UsageAnalytics(defaults: defaults, upload: { date, events in
          await mock.send(date, events)
        })
        relaunched.noteInstallActivity(on: midnight)
        #expect(relaunched.flush(on: midnight) == nil)
        relaunched.setEnabled(false)
        relaunched.setEnabled(true)
        relaunched.noteInstallActivity(on: midnight)
        #expect(relaunched.flush(on: midnight) == nil)

        let followingDay = midnight.addingTimeInterval(86_400)
        relaunched.noteInstallActivity(on: followingDay)
        let next = try #require(relaunched.flush(on: followingDay))
        await next.value
        #expect(await mock.batches.last?.events == [.activeInstall(date: "1970-01-03", installAge: .firstWeek)])
      }
    }

    @Test(arguments: [true, false])
    func existingConsentHistoryDoesNotCountAsANewOptIn(previouslyEnabled: Bool) async throws {
      try await withAnalytics { _, defaults, mock in
        defaults.set(previouslyEnabled, forKey: UsageAnalytics.preferenceKey)
        let updated = UsageAnalytics(defaults: defaults, upload: { date, events in
          await mock.send(date, events)
        })
        updated.setEnabled(true)
        let day = Date(timeIntervalSince1970: 0)
        updated.noteInstallActivity(on: day)
        let upload = try #require(updated.flush(on: day))
        await upload.value
        #expect(await mock.batches.first?.events == [.activeInstall(date: "1970-01-01", installAge: .firstDay)])
      }
    }

    @Test func revocationDropsPendingInstallActivityWithoutBackfillingIt() async throws {
      try await withAnalytics { analytics, defaults, mock in
        let firstDay = Date(timeIntervalSince1970: 0)
        let secondDay = firstDay.addingTimeInterval(86_400)
        analytics.setEnabled(true)
        analytics.noteInstallActivity(on: firstDay)
        analytics.setEnabled(false)
        #expect(analytics.flush(on: firstDay) == nil)
        let relaunched = UsageAnalytics(defaults: defaults, upload: { date, events in
          await mock.send(date, events)
        })
        relaunched.setEnabled(true)
        #expect(relaunched.flush(on: secondDay) == nil)
        relaunched.noteInstallActivity(on: secondDay)
        let upload = try #require(relaunched.flush(on: secondDay))
        await upload.value
        #expect(await mock.batches.first?.events == [.activeInstall(date: "1970-01-02", installAge: .firstWeek)])
      }
    }

    @Test func editingInstallAndCohortCountsSurviveRelaunchWithoutDoubleCounting() async throws {
      try await withAnalytics { analytics, defaults, mock in
        let firstUse = Date(timeIntervalSince1970: 86_399)
        let firstSave = firstUse.addingTimeInterval(2)
        analytics.setEnabled(true)
        analytics.noteInstallActivity(on: firstUse)
        let measurement = analytics.beginMeasurement()
        analytics.recordHumanNoteSaved(during: measurement, on: firstSave)
        analytics.recordHumanNoteSaved(during: measurement, on: firstSave)
        let firstUpload = try #require(analytics.flush(on: firstSave))
        await firstUpload.value
        #expect(await mock.batches.first?.events == [
          .activeInstall(date: "1970-01-01", installAge: .firstDay),
          .activeInstall(date: "1970-01-02", installAge: .firstWeek),
          .newOptInInstall(date: "1970-01-01"),
          .editingInstall(date: "1970-01-02"),
          .editingMilestone(.firstEdit, cohortDate: "1970-01-01"),
        ])

        let relaunched = UsageAnalytics(defaults: defaults, upload: { date, events in
          await mock.send(date, events)
        })
        let newMeasurement = relaunched.beginMeasurement()
        relaunched.recordHumanNoteSaved(during: newMeasurement, on: firstSave)
        #expect(relaunched.flush(on: firstSave) == nil)
        let repeatSave = firstSave.addingTimeInterval(86_400)
        relaunched.recordHumanNoteSaved(during: newMeasurement, on: repeatSave)
        let repeatUpload = try #require(relaunched.flush(on: repeatSave))
        await repeatUpload.value
        #expect(await mock.batches.last?.events == [
          .activeInstall(date: "1970-01-03", installAge: .firstWeek),
          .editingInstall(date: "1970-01-03"),
          .editingMilestone(.repeatEdit, cohortDate: "1970-01-01"),
        ])

        let thirdSave = repeatSave.addingTimeInterval(86_400)
        relaunched.recordHumanNoteSaved(during: newMeasurement, on: thirdSave)
        let thirdUpload = try #require(relaunched.flush(on: thirdSave))
        await thirdUpload.value
        #expect(await mock.batches.last?.events == [
          .activeInstall(date: "1970-01-04", installAge: .firstWeek), .editingInstall(date: "1970-01-04"),
        ])
      }
    }

    @Test func lateFirstEditDoesNotActivateAndRepeatWindowClosesAfterDaySeven() async throws {
      try await withAnalytics { analytics, _, mock in
        let firstUse = Date(timeIntervalSince1970: 60)
        let endOfFirst24Hours = firstUse.addingTimeInterval(86_400)
        let dayEight = firstUse.addingTimeInterval(7 * 86_400)
        analytics.setEnabled(true)
        analytics.noteInstallActivity(on: firstUse)
        let measurement = analytics.beginMeasurement()
        analytics.recordHumanNoteSaved(during: measurement, on: endOfFirst24Hours)
        let initial = try #require(analytics.flush(on: endOfFirst24Hours))
        await initial.value
        analytics.recordHumanNoteSaved(during: measurement, on: dayEight)
        let later = try #require(analytics.flush(on: dayEight))
        await later.value
        #expect(await mock.batches.first?.events == [
          .activeInstall(date: "1970-01-01", installAge: .firstDay), .activeInstall(date: "1970-01-02", installAge: .firstWeek),
          .newOptInInstall(date: "1970-01-01"), .editingInstall(date: "1970-01-02"),
        ])
        #expect(await mock.batches.last?.events == [
          .activeInstall(date: "1970-01-08", installAge: .firstWeek), .editingInstall(date: "1970-01-08"),
        ])
      }
    }

    @Test func shortFirstUseWithoutAnUploadDoesNotResetTheCohortOnRelaunch() async throws {
      try await withAnalytics { analytics, defaults, mock in
        let firstUse = Date(timeIntervalSince1970: 0)
        analytics.setEnabled(true)
        analytics.noteInstallActivity(on: firstUse)
        let relaunched = UsageAnalytics(defaults: defaults, upload: { date, events in
          await mock.send(date, events)
        })
        let lateEdit = firstUse.addingTimeInterval(2 * 86_400)
        relaunched.recordHumanNoteSaved(during: relaunched.beginMeasurement(), on: lateEdit)
        let upload = try #require(relaunched.flush(on: lateEdit))
        await upload.value
        #expect(await mock.batches.first?.events == [
          .activeInstall(date: "1970-01-03", installAge: .firstWeek),
          .newOptInInstall(date: "1970-01-01"),
          .editingInstall(date: "1970-01-03"),
        ])
      }
    }

    @Test func unacceptedCohortStartDoesNotEmitMilestonesInLaterBatches() async throws {
      try await withAnalytics { _, defaults, mock in
        let analytics = UsageAnalytics(defaults: defaults, uploadWithReceipt: { date, events in
          await mock.send(date, events)
          return false
        })
        let firstUse = Date(timeIntervalSince1970: 86_399)
        analytics.setEnabled(true)
        analytics.noteInstallActivity(on: firstUse)
        let initial = try #require(analytics.flush(on: firstUse))
        await initial.value
        #expect(await mock.batches.first?.events == [
          .activeInstall(date: "1970-01-01", installAge: .firstDay), .newOptInInstall(date: "1970-01-01"),
        ])

        let relaunched = UsageAnalytics(defaults: defaults, upload: { date, events in
          await mock.send(date, events)
        })
        let firstEdit = firstUse.addingTimeInterval(2)
        let repeatEdit = firstEdit.addingTimeInterval(86_400)
        let measurement = relaunched.beginMeasurement()
        relaunched.recordHumanNoteSaved(during: measurement, on: firstEdit)
        relaunched.recordHumanNoteSaved(during: measurement, on: repeatEdit)
        let upload = try #require(relaunched.flush(on: repeatEdit))
        await upload.value
        #expect(await mock.batches.last?.events == [
          .activeInstall(date: "1970-01-02", installAge: .firstWeek), .activeInstall(date: "1970-01-03", installAge: .firstWeek),
          .editingInstall(date: "1970-01-02"), .editingInstall(date: "1970-01-03"),
        ])
      }
    }

    @Test func revocationDropsEditingCohortAndRejectsOldOutcomeMeasurements() async throws {
      try await withAnalytics { analytics, defaults, mock in
        let firstUse = Date(timeIntervalSince1970: 0)
        let nextDay = firstUse.addingTimeInterval(86_400)
        analytics.setEnabled(true)
        let oldMeasurement = analytics.beginMeasurement()
        analytics.recordHumanNoteSaved(during: oldMeasurement, on: firstUse)
        let initial = try #require(analytics.flush(on: firstUse))
        await initial.value
        analytics.setEnabled(false)
        let relaunched = UsageAnalytics(defaults: defaults, upload: { date, events in
          await mock.send(date, events)
        })
        relaunched.setEnabled(true)
        relaunched.recordHumanNoteSaved(during: oldMeasurement, on: nextDay)
        relaunched.recordDictationAttemptStarted(during: oldMeasurement)
        relaunched.recordDictationOutcome(.inserted, during: oldMeasurement)
        relaunched.recordNoteSaveOutcome(.saved, during: oldMeasurement)
        #expect(relaunched.flush(on: nextDay) == nil)
        relaunched.recordHumanNoteSaved(during: relaunched.beginMeasurement(), on: nextDay)
        let repeatUpload = try #require(relaunched.flush(on: nextDay))
        await repeatUpload.value
        #expect(await mock.batches.last?.events == [
          .activeInstall(date: "1970-01-02", installAge: .firstWeek), .editingInstall(date: "1970-01-02"),
        ])
      }
    }

    @Test func outcomeReportsAreAggregatedAndOnlyCommittedSavesContributeDuration() async throws {
      try await withAnalytics { analytics, _, mock in
        analytics.setEnabled(true)
        let measurement = analytics.beginMeasurement()
        analytics.recordDictationAttemptStarted(during: measurement)
        analytics.recordDictationAttemptStarted(during: measurement)
        analytics.recordDictationOutcome(.noSpeech, during: measurement)
        analytics.recordDictationOutcome(.inserted, during: measurement)
        analytics.recordNoteSaveOutcome(.failed, during: measurement)
        analytics.recordNoteSaveOutcome(.saved, during: measurement)
        let upload = try #require(analytics.flush())
        await upload.value
        let batch = try #require(await mock.batches.first)
        #expect(batch.events.count == 6)
        #expect(batch.events.contains(.dictationAttemptStarted(count: 2)))
        #expect(batch.events.contains(.dictationOutcome(.noSpeech, count: 1)))
        #expect(batch.events.contains(.dictationOutcome(.inserted, count: 1)))
        #expect(batch.events.contains(.noteSaveOutcome(.failed, count: 1)))
        #expect(batch.events.contains(.noteSaveOutcome(.saved, count: 1)))
        #expect(batch.events.contains {
          if case .performance(.noteSaveLatency, let buckets) = $0 { return buckets.count == 1 }
          return false
        })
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
        analytics.setEnabled(true)
        for step in [0, 1000, 1100, 1200, 1300] {
          analytics.recordUnacknowledgedSearchAction(burst: &burst,
            at: start.advanced(by: .milliseconds(step)))
        }
        let upload = try #require(analytics.flush())
        await upload.value
        #expect(await mock.batches.first?.events == [.feature(.searchRepeatedWhilePending, count: 1)])

        analytics.setEnabled(false)
        analytics.setEnabled(true)
        analytics.recordUnacknowledgedSearchAction(burst: &burst, at: start.advanced(by: .seconds(2)))
        #expect(analytics.flush() == nil)
      }
    }

    @Test func failureCategoriesAggregateAndRevocationClearsPendingFailures() async throws {
      try await withAnalytics { analytics, _, mock in
        analytics.setEnabled(true)
        let attempt = try #require(analytics.beginMeasurement())
        analytics.recordDictationFailure(.capture, during: attempt)
        analytics.recordDictationFailure(.capture, during: attempt)
        let upload = try #require(analytics.flush())
        await upload.value
        #expect(await mock.batches.first?.events == [.dictationFailure(.capture, count: 2)])
        analytics.recordDictationFailure(.save, during: attempt)
        analytics.setEnabled(false)
        analytics.setEnabled(true)
        analytics.recordDictationFailure(.save, during: attempt)
        #expect(analytics.flush() == nil)
      }
    }
  }
#endif
