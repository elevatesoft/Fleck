#if os(macOS)
  import Foundation
  import Testing

  @testable import FleckApp

  @MainActor
  struct UsageAnalyticsDefaultOnTests {
    private actor Ingest {
      struct Batch: Sendable {
        let events: [UsageAnalytics.Event]
      }

      private(set) var batches: [Batch] = []

      func send(_ events: [UsageAnalytics.Event]) {
        batches.append(Batch(events: events))
      }
    }

    private func withDefaults(_ test: @MainActor (UserDefaults, Ingest) async throws -> Void) async throws {
      let suite = "FleckUsageAnalyticsDefaultOnTests-\(UUID())"
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      try await test(defaults, Ingest())
    }

    private func analytics(
      _ defaults: UserDefaults, _ ingest: Ingest, enabledByDefault: Bool = true
    ) -> UsageAnalytics {
      UsageAnalytics(defaults: defaults, uploadWithReceipt: { _, events in
        await ingest.send(events)
        return true
      }, enabledByDefault: enabledByDefault)
    }

    @Test func anonymousReportsStartOnWithANoticeThatShowsUntilAcknowledged() async throws {
      try await withDefaults { defaults, ingest in
        let first = analytics(defaults, ingest)
        #expect(first.isEnabled)
        #expect(first.showsDefaultOnNotice)
        #expect(defaults.bool(forKey: UsageAnalytics.preferenceKey))

        let relaunched = analytics(defaults, ingest)
        #expect(relaunched.showsDefaultOnNotice)
        relaunched.acknowledgeDefaultOnNotice()
        #expect(!relaunched.showsDefaultOnNotice)
        #expect(!analytics(defaults, ingest).showsDefaultOnNotice)
      }
    }

    @Test func aFreshInstallKeepsItsNoticeCopyAfterRelaunch() async throws {
      try await withDefaults { defaults, ingest in
        let first = analytics(defaults, ingest)
        first.noteFreshInstall()
        #expect(first.defaultOnNoticeMessage == "Fleck shares anonymous usage counts and speed.")

        let relaunched = analytics(defaults, ingest)
        #expect(relaunched.showsDefaultOnNotice)
        #expect(relaunched.defaultOnNoticeMessage == first.defaultOnNoticeMessage)
      }
    }

    @Test func anUpdateKeepsTheExistingNoticeCopy() async throws {
      try await withDefaults { defaults, ingest in
        let updated = analytics(defaults, ingest)
        #expect(updated.showsDefaultOnNotice)
        #expect(updated.defaultOnNoticeMessage == "Fleck now shares anonymous usage counts and speed.")
      }
    }

    @Test func anExplicitChoiceOrAnUnconfiguredBuildIsNeverOverriddenByTheDefault() async throws {
      try await withDefaults { defaults, ingest in
        defaults.set(false, forKey: UsageAnalytics.preferenceKey)
        let optedOut = analytics(defaults, ingest)
        #expect(!optedOut.isEnabled)
        #expect(!optedOut.showsDefaultOnNotice)
      }
      try await withDefaults { defaults, ingest in
        defaults.set(true, forKey: UsageAnalytics.preferenceKey)
        let optedIn = analytics(defaults, ingest)
        #expect(optedIn.isEnabled)
        #expect(!optedIn.showsDefaultOnNotice)
        optedIn.setEnabled(false)
      }
      try await withDefaults { defaults, ingest in
        defaults.removeObject(forKey: UsageAnalytics.preferenceKey)
        let unconfigured = UsageAnalytics(
          defaults: defaults, uploadWithReceipt: nil, enabledByDefault: true
        )
        #expect(!unconfigured.isEnabled)
        #expect(defaults.object(forKey: UsageAnalytics.preferenceKey) == nil)
        #expect(!analytics(defaults, ingest, enabledByDefault: false).isEnabled)
      }
    }

    @Test func aChoiceStoredBy115OrABetaIsKeptAndAnOffAlwaysWins() async throws {
      let saved: [(shared: Bool?, own: Bool?, enabled: Bool, sharedAfter: Bool?)] = [
        (false, nil, false, false), (true, nil, true, true), (nil, nil, true, nil),
        (nil, false, false, false), (nil, true, true, nil),
        (false, true, false, false), (true, false, false, false),
      ]
      for choice in saved {
        try await withDefaults { defaults, ingest in
          if let shared = choice.shared { defaults.set(shared, forKey: UsageAnalytics.sharedChoiceKey) }
          if let own = choice.own { defaults.set(own, forKey: UsageAnalytics.preferenceKey) }
          let updated = analytics(defaults, ingest)
          #expect(updated.isEnabled == choice.enabled, "\(choice)")
          #expect(updated.showsDefaultOnNotice == (choice.shared == nil && choice.own == nil), "\(choice)")
          #expect(
            defaults.object(forKey: UsageAnalytics.sharedChoiceKey) as? Bool == choice.sharedAfter,
            "\(choice)")
          if !choice.enabled {
            updated.record(.noteCreated)
            await updated.flush()?.value
            #expect(await ingest.batches.isEmpty, "\(choice)")
          }
        }
      }
    }

    @Test func anOffSurvivesGoingBackTo115AndAChoiceFrom115CountsNoNewInstall() async throws {
      try await withDefaults { defaults, ingest in
        defaults.set(false, forKey: UsageAnalytics.preferenceKey)
        _ = analytics(defaults, ingest)
        defaults.removeObject(forKey: UsageAnalytics.preferenceKey)
        #expect(!analytics(defaults, ingest).isEnabled)
      }
      try await withDefaults { defaults, ingest in
        defaults.set(true, forKey: UsageAnalytics.sharedChoiceKey)
        #expect(analytics(defaults, ingest).isEnabled)
        #expect(defaults.object(forKey: "FleckAnalyticsNewOptInInstallPending") == nil)
      }
    }

    @Test func aChoiceMadeInSettingsIsStoredWhere115ReadsIt() async throws {
      try await withDefaults { defaults, ingest in
        let reports = analytics(defaults, ingest)
        #expect(defaults.object(forKey: UsageAnalytics.sharedChoiceKey) == nil)
        for enabled in [false, true] {
          reports.setEnabled(enabled)
          #expect(defaults.object(forKey: UsageAnalytics.sharedChoiceKey) as? Bool == enabled)
          #expect(defaults.object(forKey: UsageAnalytics.preferenceKey) as? Bool == enabled)
        }
      }
    }

    @Test func turningReportsOffHidesTheNoticeAndKeepsThemOff() async throws {
      try await withDefaults { defaults, ingest in
        let first = analytics(defaults, ingest)
        first.setEnabled(false)
        #expect(!first.showsDefaultOnNotice)
        let relaunched = analytics(defaults, ingest)
        #expect(!relaunched.isEnabled)
        #expect(!relaunched.showsDefaultOnNotice)
      }
    }

    @Test func theDefaultHoldsCountsAndTimingsUntilTheNoticeIsPresented() async throws {
      try await withDefaults { defaults, ingest in
        let reports = analytics(defaults, ingest)
        reports.noteFreshInstall()
        reports.record(.noteCreated)
        reports.recordMainThreadHang(.milliseconds(300))
        #expect(reports.flush() == nil)
        #expect(await ingest.batches.isEmpty)

        reports.noteDefaultOnNoticePresented()
        #expect(reports.showsDefaultOnNotice)
        await reports.flush()?.value
        let events = try #require(await ingest.batches.last?.events)
        #expect(events.count == 2)
        #expect(events.contains(.feature(.noteCreated, count: 1)))
        #expect(events.contains(.performance(.mainThreadHang, buckets: [.atMost(0.5)])))
        reports.setEnabled(false)
      }
    }

    @Test func relaunchDoesNotReleaseReportsUntilTheNoticeWasPresented() async throws {
      try await withDefaults { defaults, ingest in
        let day = Date(timeIntervalSince1970: 3_600)
        let first = analytics(defaults, ingest)
        first.record(.noteCreated)
        first.recordMainThreadHang(.milliseconds(300))
        first.noteInstallActivity(on: day)
        first.checkpointHeldReports()

        let resumed = analytics(defaults, ingest)
        resumed.record(.notesViewed)
        #expect(resumed.flush() == nil)
        #expect(await ingest.batches.isEmpty)
        resumed.noteDefaultOnNoticePresented()
        resumed.checkpointHeldReports()

        let reopened = analytics(defaults, ingest)
        #expect(reopened.showsDefaultOnNotice)
        await reopened.flush(on: day)?.value
        let events = try #require(await ingest.batches.last?.events)
        #expect(events.count == 4)
        #expect(events.contains(.feature(.noteCreated, count: 1)))
        #expect(events.contains(.feature(.notesViewed, count: 1)))
        #expect(events.contains(.performance(.mainThreadHang, buckets: [.atMost(0.5)])))
        #expect(events.contains(.activeInstall(date: "1970-01-01", installAge: .firstDay)))

        let subsequentLaunch = analytics(defaults, ingest)
        #expect(subsequentLaunch.flush() == nil)
        reopened.setEnabled(false)
      }
    }

    @Test func aLaterLaunchDoesNotCheckpointRegularReports() async throws {
      for explicitOptIn in [false, true] {
        try await withDefaults { defaults, ingest in
          if explicitOptIn {
            defaults.set(true, forKey: UsageAnalytics.sharedChoiceKey)
          } else {
            analytics(defaults, ingest).noteDefaultOnNoticePresented()
          }
          let regular = analytics(defaults, ingest)
          regular.record(.notesViewed)
          regular.checkpointHeldReports()
          #expect(analytics(defaults, ingest).flush() == nil)
        }
      }
    }

    @Test func optingOutBeforePresentationDropsTheHeldReports() async throws {
      try await withDefaults { defaults, ingest in
        let first = analytics(defaults, ingest)
        first.record(.noteCreated)
        first.checkpointHeldReports()

        let reports = analytics(defaults, ingest)
        #expect(reports.flush() == nil)
        reports.setEnabled(false)
        reports.noteDefaultOnNoticePresented()
        #expect(!reports.showsDefaultOnNotice)
        #expect(reports.flush() == nil)

        let optedBackIn = analytics(defaults, ingest)
        optedBackIn.setEnabled(true)
        optedBackIn.record(.notesViewed)
        await optedBackIn.flush()?.value
        #expect(await ingest.batches.flatMap(\.events) == [.feature(.notesViewed, count: 1)])
        optedBackIn.setEnabled(false)
      }
    }

    @Test func existingChoicesAndAcknowledgedNoticesDoNotDelayReports() async throws {
      try await withDefaults { defaults, ingest in
        defaults.set(true, forKey: UsageAnalytics.sharedChoiceKey)
        let optedIn = analytics(defaults, ingest)
        optedIn.record(.notesViewed)
        await optedIn.flush()?.value
        #expect(await ingest.batches.last?.events == [.feature(.notesViewed, count: 1)])
        optedIn.setEnabled(false)
      }
      try await withDefaults { defaults, ingest in
        let previous = analytics(defaults, ingest)
        previous.acknowledgeDefaultOnNotice()
        let updated = analytics(defaults, ingest)
        #expect(!updated.showsDefaultOnNotice)
        updated.record(.notesViewed)
        await updated.flush()?.value
        #expect(await ingest.batches.last?.events == [.feature(.notesViewed, count: 1)])
        updated.setEnabled(false)
      }
    }

    @Test func defaultOnReportsCountOnlyFreshInstallsAsNew() async throws {
      try await withDefaults { defaults, ingest in
        let day = Date(timeIntervalSince1970: 0)
        let upgraded = analytics(defaults, ingest)
        upgraded.noteDefaultOnNoticePresented()
        upgraded.noteAppLaunch(installedAt: day.addingTimeInterval(-30 * 86_400), launchDuration: nil, now: day)
        upgraded.noteInstallActivity(on: day)
        await upgraded.flush(on: day)?.value
        #expect(await ingest.batches.last?.events == [.activeInstall(date: "1970-01-01", installAge: .firstMonth)])
        upgraded.setEnabled(false)
      }
      try await withDefaults { defaults, ingest in
        let day = Date(timeIntervalSince1970: 3_600)
        let fresh = analytics(defaults, ingest)
        fresh.noteDefaultOnNoticePresented()
        fresh.noteAppLaunch(installedAt: day.addingTimeInterval(-60), launchDuration: nil, now: day)
        fresh.noteInstallActivity(on: day)
        await fresh.flush(on: day)?.value
        #expect(await ingest.batches.last?.events == [
          .activeInstall(date: "1970-01-01", installAge: .firstDay), .newOptInInstall(date: "1970-01-01"),
        ])
        fresh.setEnabled(false)
      }
    }

    @Test func aDayAlreadyCountedBy115IsNotCountedAgainAfterUpdating() async throws {
      try await withDefaults { defaults, ingest in
        let day = Date(timeIntervalSince1970: 86_400)
        defaults.set(1, forKey: "FleckAnalyticsV2LastActiveDay")
        let updated = analytics(defaults, ingest)
        updated.noteDefaultOnNoticePresented()
        updated.noteInstallActivity(on: day)
        await updated.flush(on: day)?.value
        #expect(await ingest.batches.isEmpty)
        updated.setEnabled(false)
      }
    }

    @Test func launchAndMainThreadHangsAreReportedAsTimingRanges() async throws {
      try await withDefaults { defaults, ingest in
        let reports = analytics(defaults, ingest)
        reports.noteDefaultOnNoticePresented()
        reports.noteAppLaunch(installedAt: nil, launchDuration: .milliseconds(700))
        reports.noteAppLaunch(installedAt: nil, launchDuration: .seconds(500))
        reports.recordMainThreadHang(.milliseconds(300))
        await reports.flush()?.value
        let events = try #require(await ingest.batches.last?.events)
        #expect(Set(events.map { "\($0)" }) == [
          "\(UsageAnalytics.Event.performance(.appLaunch, buckets: [.atMost(1)]))",
          "\(UsageAnalytics.Event.performance(.mainThreadHang, buckets: [.atMost(0.5)]))",
        ])

        reports.setEnabled(false)
        reports.noteAppLaunch(installedAt: nil, launchDuration: .milliseconds(700))
        reports.recordMainThreadHang(.seconds(1))
        #expect(reports.flush() == nil)
      }
    }

    @Test func activeInstallReportsCarryABroadInstallAgeFromTheEarliestKnownDay() async throws {
      try await withDefaults { defaults, ingest in
        let day: (Int) -> Date = { Date(timeIntervalSince1970: Double($0) * 86_400 + 3_600) }
        let reports = analytics(defaults, ingest)
        reports.noteDefaultOnNoticePresented()
        reports.noteAppLaunch(installedAt: day(100), launchDuration: nil)
        reports.noteInstallActivity(on: day(110))
        await reports.flush(on: day(110))?.value
        reports.noteInstallActivity(on: day(140))
        await reports.flush(on: day(140))?.value

        let relaunched = analytics(defaults, ingest)
        relaunched.noteAppLaunch(installedAt: day(139), launchDuration: nil)
        relaunched.noteInstallActivity(on: day(141))
        await relaunched.flush(on: day(141))?.value

        let installs = await ingest.batches.flatMap(\.events).filter {
          if case .activeInstall = $0 { true } else { false }
        }
        #expect(installs == [
          .activeInstall(date: "1970-04-21", installAge: .firstMonth),
          .activeInstall(date: "1970-05-21", installAge: .older),
          .activeInstall(date: "1970-05-22", installAge: .older),
        ])
        relaunched.setEnabled(false)
      }
    }

    @Test func installAgeBucketsUseWholeDays() {
      #expect(UsageAnalytics.Event.InstallAge(days: 0) == .firstDay)
      #expect(UsageAnalytics.Event.InstallAge(days: -3) == .firstDay)
      #expect(UsageAnalytics.Event.InstallAge(days: 1) == .firstWeek)
      #expect(UsageAnalytics.Event.InstallAge(days: 7) == .firstWeek)
      #expect(UsageAnalytics.Event.InstallAge(days: 8) == .firstMonth)
      #expect(UsageAnalytics.Event.InstallAge(days: 30) == .firstMonth)
      #expect(UsageAnalytics.Event.InstallAge(days: 31) == .older)
    }
  }
#endif
