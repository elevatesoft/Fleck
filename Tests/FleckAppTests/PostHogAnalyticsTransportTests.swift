import Foundation
import Testing
import os

@testable import FleckApp

struct PostHogAnalyticsTransportTests {
  private let token = "phc_synthetic"

  @Test func qaChannelSuffixesTheReportedVersionAndNothingElseDoes() throws {
    #expect(PostHogAnalyticsTransport.reportedAppVersion(shortVersion: "2.0.0", channel: "qa") == "2.0.0-qa")
    #expect(PostHogAnalyticsTransport.reportedAppVersion(shortVersion: "2.0.0", channel: nil) == "2.0.0")
    #expect(PostHogAnalyticsTransport.reportedAppVersion(shortVersion: "2.0.0", channel: "") == "2.0.0")
    #expect(PostHogAnalyticsTransport.reportedAppVersion(shortVersion: "2.0.0", channel: "QA") == "2.0.0")
    #expect(PostHogAnalyticsTransport.reportedAppVersion(shortVersion: "2.0.0", channel: "release") == "2.0.0")
    #expect(PostHogAnalyticsTransport.reportedAppVersion(shortVersion: nil, channel: "qa") == nil)
    let transport = try #require(PostHogAnalyticsTransport(
      token: token, region: "us",
      appVersion: PostHogAnalyticsTransport.reportedAppVersion(shortVersion: "2.0.0", channel: "qa"),
      osMajorVersion: 15
    ))
    let request = try #require(transport.request(date: "2026-12-03", events: [.feature(.noteCreated, count: 1)]))
    let batch = try #require(try payload(from: request)["batch"] as? [[String: Any]])
    let properties = try #require(batch.first?["properties"] as? [String: Any])
    #expect(properties["app_version"] as? String == "2.0.0-qa")
  }

  @Test func batchesTypedCountsAndBucketsWithoutLinkingRows() throws {
    let transport = try #require(PostHogAnalyticsTransport(
      token: token, region: "eu", appVersion: "1.2.3", osMajorVersion: 15
    ))
    let events: [PostHogAnalyticsTransport.Event] = [
      .feature(.noteCreated, count: 4),
      .feature(.noteOpened, count: 2),
      .dictationFailure(.save, count: 3),
      .performance(.searchLatency, buckets: [.atMost(0.05), .atMost(0.1), .atMost(0.05), .above(60)]),
    ]
    let request = try #require(transport.request(date: "2026-12-03", events: events))
    #expect(request.url?.absoluteString == "https://eu.i.posthog.com/batch/")
    #expect(request.httpMethod == "POST")
    #expect(!request.httpShouldHandleCookies)
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(request.value(forHTTPHeaderField: "User-Agent") == "FleckAnalytics")
    let body = try payload(from: request)
    #expect(Set(body.keys) == ["api_key", "batch"])
    #expect(body["api_key"] as? String == token)
    let batch = try #require(body["batch"] as? [[String: Any]])
    #expect(batch.count == 6)
    var ids = Set<String>()
    for event in batch {
      #expect(Set(event.keys) == ["event", "timestamp", "properties"])
      #expect(event["timestamp"] as? String == "2026-12-03T00:00:00Z")
      let properties = try #require(event["properties"] as? [String: Any])
      let id = try #require(properties["distinct_id"] as? String)
      #expect(UUID(uuidString: id) != nil)
      #expect(ids.insert(id).inserted)
      #expect(properties["$process_person_profile"] as? Bool == false)
      #expect(properties["$geoip_disable"] as? Bool == true)
      #expect(properties["app_version"] as? String == "1.2.3")
      #expect(properties["macos_major_version"] as? Int == 15)
      let allowed: Set<String> = [
        "distinct_id", "$process_person_profile", "$geoip_disable", "app_version",
        "macos_major_version", "count",
      ]
      switch event["event"] as? String {
      case "fleck_note_created":
        #expect(Set(properties.keys) == allowed)
        #expect(properties["count"] as? Int == 4)
      case "fleck_note_opened":
        #expect(Set(properties.keys) == allowed)
        #expect(properties["count"] as? Int == 2)
      case "fleck_app_error":
        #expect(Set(properties.keys) == allowed.union(["failure_category"]))
        #expect(properties["failure_category"] as? String == "save")
        #expect(properties["count"] as? Int == 3)
      case "fleck_search_latency":
        if let upperBound = properties["upper_bound_seconds"] as? Double {
          #expect(Set(properties.keys) == allowed.union(["upper_bound_seconds"]))
          #expect([0.05, 0.1].contains(upperBound))
          #expect(properties["count"] as? Int == (upperBound == 0.05 ? 2 : 1))
        } else {
          #expect(Set(properties.keys) == allowed.union(["lower_bound_seconds"]))
          #expect(properties["lower_bound_seconds"] as? Double == 60)
          #expect(properties["count"] as? Int == 1)
        }
      default:
        Issue.record("Unexpected analytics event")
      }
    }
    let next = try payload(from: #require(transport.request(date: "2026-12-03", events: events)))
    let nextBatch = try #require(next["batch"] as? [[String: Any]])
    let nextIDs = try nextBatch.map { row in
      try #require((row["properties"] as? [String: Any])?["distinct_id"] as? String)
    }
    #expect(ids.isDisjoint(with: nextIDs))
  }

  @Test func installReportsUseInteractionDateWithoutLinkableIdentifiers() throws {
    let transport = try #require(PostHogAnalyticsTransport(
      token: token, region: "us", appVersion: "1.15.0-beta.32", osMajorVersion: 15
    ))
    let request = try #require(transport.request(date: "2026-12-04", events: [
      .activeInstall(date: "2026-12-03", installAge: .firstDay),
      .newOptInInstall(date: "2026-12-03"),
      .activeInstall(date: "2026-12-04", installAge: .firstWeek),
    ]))
    let result = try payload(from: request)
    let batch = try #require(result["batch"] as? [[String: Any]])
    #expect(batch.map { $0["event"] as? String } == [
      "fleck_active_install", "fleck_new_opt_in_install", "fleck_active_install",
    ])
    #expect(batch.map { $0["timestamp"] as? String } == [
      "2026-12-03T00:00:00Z", "2026-12-03T00:00:00Z", "2026-12-04T00:00:00Z",
    ])
    var ids: Set<UUID> = []
    for (index, report) in batch.enumerated() {
      let properties = try #require(report["properties"] as? [String: Any])
      let isActiveInstall = report["event"] as? String == "fleck_active_install"
      #expect(Set(properties.keys) == Set([
        "distinct_id", "app_version", "macos_major_version", "count",
        "$process_person_profile", "$geoip_disable",
      ] + (isActiveInstall ? ["install_age"] : [])))
      if isActiveInstall {
        #expect(properties["install_age"] as? String == (index == 0 ? "day_0" : "days_1_7"))
      }
      #expect(properties["count"] as? Int == 1)
      #expect(properties["$process_person_profile"] as? Bool == false)
      #expect(properties["$geoip_disable"] as? Bool == true)
      let id = try #require(properties["distinct_id"] as? String)
      ids.insert(try #require(UUID(uuidString: id)))
    }
    #expect(ids.count == 3)
  }

  @Test func onlyPublicProjectTokensAndApprovedCloudRegionsAreAccepted() throws {
    for invalid in [nil, "", "phx_personal", "phc_", "phc_abc def"] as [String?] {
      #expect(PostHogAnalyticsTransport(
        token: invalid, region: "us", appVersion: nil, osMajorVersion: 15
      ) == nil)
    }
    for invalid in [nil, "", "https://example.com", "us.example.com"] as [String?] {
      #expect(PostHogAnalyticsTransport(
        token: token, region: invalid, appVersion: nil, osMajorVersion: 15
      ) == nil)
    }
    let transport = try #require(PostHogAnalyticsTransport(
      token: token, region: "us", appVersion: nil, osMajorVersion: 15
    ))
    #expect(transport.request(date: "2026-12-03", events: []) == nil)
  }

  @Test func productOutcomeReportsOnlySendFixedCategoriesAndAnonymousCounts() throws {
    let transport = try #require(PostHogAnalyticsTransport(
      token: token, region: "us", appVersion: "1.15.0-beta.34", osMajorVersion: 15
    ))
    let request = try #require(transport.request(date: "2026-12-10", events: [
      .editingInstall(date: "2026-12-09"),
      .editingMilestone(.repeatEdit, cohortDate: "2026-12-03"),
      .dictationAttemptStarted(count: 7),
      .dictationOutcome(.captureFailed, count: 2),
      .noteSaveOutcome(.failed, count: 1),
    ]))
    let result = try payload(from: request)
    let batch = try #require(result["batch"] as? [[String: Any]])
    #expect(batch.map { $0["event"] as? String } == [
      "fleck_editing_install", "fleck_repeat_edit_days_2_to_7", "fleck_dictation_attempt_started",
      "fleck_dictation_outcome", "fleck_note_save_outcome",
    ])
    #expect(batch.map { $0["timestamp"] as? String } == [
      "2026-12-09T00:00:00Z", "2026-12-03T00:00:00Z", "2026-12-10T00:00:00Z",
      "2026-12-10T00:00:00Z", "2026-12-10T00:00:00Z",
    ])
    let properties = try batch.map { try #require($0["properties"] as? [String: Any]) }
    #expect(properties.map { $0["outcome"] as? String } == [nil, nil, nil, "capture_failed", "failed"])
    #expect(properties.map { $0["count"] as? Int } == [1, 1, 7, 2, 1])
    let allowed: Set<String> = [
      "distinct_id", "app_version", "macos_major_version", "count",
      "$process_person_profile", "$geoip_disable",
    ]
    for (index, row) in properties.enumerated() {
      #expect(Set(row.keys) == (index < 3 ? allowed : allowed.union(["outcome"])))
      #expect(row["$process_person_profile"] as? Bool == false)
      #expect(row["$geoip_disable"] as? Bool == true)
    }
    #expect(Set(properties.compactMap { $0["distinct_id"] as? String }).count == 5)
  }

  @Test func sendUsesOnlyTheMockedEphemeralSession() async throws {
    let (requests, observed) = AsyncStream.makeStream(of: URLRequest.self)
    defer { observed.finish() }
    let transport = try #require(PostHogAnalyticsTransport(
      token: token, region: "us", appVersion: nil, osMajorVersion: 15
    ) { configuration, delegate in
      #expect(configuration.httpCookieStorage == nil)
      #expect(configuration.urlCache == nil)
      #expect(configuration.urlCredentialStorage == nil)
      #expect(!configuration.waitsForConnectivity)
      MockIngest.observed.withLock { $0 = observed }
      configuration.protocolClasses = [MockIngest.self]
      return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    })
    #expect(await transport.send(date: "2026-12-03", events: [.feature(.noteEdited, count: 2)]))
    observed.finish()
    var iterator = requests.makeAsyncIterator()
    let request = try #require(await iterator.next())
    #expect(request.url?.absoluteString == "https://us.i.posthog.com/batch/")
    #expect(request.httpMethod == "POST")
    #expect(!request.httpShouldHandleCookies)
    #expect(request.value(forHTTPHeaderField: "User-Agent") == "FleckAnalytics")
    #expect(await iterator.next() == nil)
  }

  private func payload(from request: URLRequest) throws -> [String: Any] {
    let body = try #require(request.httpBody)
    return try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
  }
}

private final class MockIngest: URLProtocol, @unchecked Sendable {
  static let observed = OSAllocatedUnfairLock<AsyncStream<URLRequest>.Continuation?>(initialState: nil)

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    Self.observed.withLock {
      $0?.yield(request)
      $0 = nil
    }
    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}
