import Foundation

struct PostHogAnalyticsTransport: Sendable {
  enum Event: Equatable, Sendable {
    enum Feature: String, Codable, Sendable {
      case noteCreated = "note_created"
      case noteOpened = "note_opened"
      case noteEdited = "note_edited"
      case noteSearched = "note_searched"
      case dictationCompleted = "dictation_completed"
      case notesViewed = "notes_viewed"
      case settingsViewed = "settings_viewed"
      case repeatedSettingsBack = "confusion_repeated_back_nav"
      case shortcutConflict = "confusion_form_error"
      case foregroundIdle = "confusion_long_idle"
      case dictationHelpViewed = "help_content_viewed"
      case searchNoResults = "search_no_results"
      case searchResultOpened = "search_result_opened"
      case searchRepeatedWhilePending = "search_repeated_while_pending"
      case dictationAbandoned = "feature_abandoned"
      case dictationNoSpeech = "dictation_no_speech"
    }

    enum FailureCategory: String, Codable, Sendable {
      case capture, save
    }

    enum DictationOutcome: String, Codable, Sendable {
      case inserted
      case cancelled
      case noSpeech = "no_speech"
      case captureFailed = "capture_failed"
      case insertionFailed = "insertion_failed"
    }

    enum NoteSaveOutcome: String, Codable, Sendable {
      case saved, failed
    }

    enum EditingMilestone: String, Hashable, Codable, Sendable {
      case firstEdit = "first_edit_within_24h"
      case repeatEdit = "repeat_edit_days_2_to_7"
    }

    enum Metric: String, Codable, Sendable {
      case activeSession = "active_session"
      case searchLatency = "search_latency"
      case dictationFinalization = "dictation_finalization"
      case noteSaveLatency = "note_save_latency"
      case appLaunch = "app_launch"
      case mainThreadHang = "main_thread_hang"
    }

    enum InstallAge: String, Sendable {
      case firstDay = "day_0"
      case firstWeek = "days_1_7"
      case firstMonth = "days_8_30"
      case older = "days_31_plus"

      init(days: Int) {
        self = switch days {
        case ...0: .firstDay
        case 1...7: .firstWeek
        case 8...30: .firstMonth
        default: .older
        }
      }
    }

    enum Bucket: Hashable, Codable, Sendable {
      case atMost(Double)
      case above(Double)
    }

    case feature(Feature, count: Int)
    case dictationFailure(FailureCategory, count: Int)
    case performance(Metric, buckets: [Bucket])
    case activeInstall(date: String, installAge: InstallAge)
    case newOptInInstall(date: String)
    case editingInstall(date: String)
    case editingMilestone(EditingMilestone, cohortDate: String)
    case dictationAttemptStarted(count: Int)
    case dictationOutcome(DictationOutcome, count: Int)
    case noteSaveOutcome(NoteSaveOutcome, count: Int)
  }

  typealias SessionFactory = @Sendable (URLSessionConfiguration, any URLSessionTaskDelegate) -> URLSession

  private let token: String
  private let endpoint: URL
  private let appVersion: String?
  private let osMajorVersion: Int
  private let makeSession: SessionFactory

  init?(
    token: String?,
    region: String?,
    appVersion: String?,
    osMajorVersion: Int,
    makeSession: @escaping SessionFactory = { configuration, delegate in
      URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }
  ) {
    guard let token, token.hasPrefix("phc_"), token.count > 4,
      token.dropFirst(4).allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }),
      let region, ["eu", "us"].contains(region),
      let endpoint = URL(string: "https://\(region).i.posthog.com/batch/")
    else { return nil }
    self.token = token
    self.endpoint = endpoint
    self.appVersion = appVersion
    self.osMajorVersion = osMajorVersion
    self.makeSession = makeSession
  }

  static func reportedAppVersion(shortVersion: String?, channel: String?) -> String? {
    guard let shortVersion else { return nil }
    return channel == "qa" ? shortVersion + "-qa" : shortVersion
  }

  func request(date: String, events: [Event]) -> URLRequest? {
    guard !events.isEmpty else { return nil }
    let batch = events.flatMap { event -> [Report] in
      switch event {
      case .feature(let feature, let count):
        return [report("fleck_\(feature.rawValue)", date: date, count: count)]
      case .dictationFailure(let category, let count):
        return [report("fleck_app_error", date: date, count: count, failureCategory: category)]
      case .performance(let metric, let buckets):
        return Dictionary(grouping: buckets, by: { $0 }).map { bucket, samples in
          report("fleck_\(metric.rawValue)", date: date, count: samples.count, bucket: bucket)
        }
      case .activeInstall(let day, let installAge):
        return [report("fleck_active_install", date: day, count: 1, installAge: installAge)]
      case .newOptInInstall(let day):
        return [report("fleck_new_opt_in_install", date: day, count: 1)]
      case .editingInstall(let day):
        return [report("fleck_editing_install", date: day, count: 1)]
      case .editingMilestone(let milestone, let day):
        return [report("fleck_\(milestone.rawValue)", date: day, count: 1)]
      case .dictationAttemptStarted(let count):
        return [report("fleck_dictation_attempt_started", date: date, count: count)]
      case .dictationOutcome(let outcome, let count):
        return [report("fleck_dictation_outcome", date: date, count: count, outcome: outcome.rawValue)]
      case .noteSaveOutcome(let outcome, let count):
        return [report("fleck_note_save_outcome", date: date, count: count, outcome: outcome.rawValue)]
      }
    }
    guard !batch.isEmpty, let body = try? JSONEncoder().encode(Payload(apiKey: token, batch: batch))
    else { return nil }

    var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
    request.httpMethod = "POST"
    request.httpBody = body
    request.httpShouldHandleCookies = false
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("FleckAnalytics", forHTTPHeaderField: "User-Agent")
    return request
  }

  @discardableResult
  func send(date: String, events: [Event]) async -> Bool {
    guard !Task.isCancelled, let request = request(date: date, events: events) else { return false }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.httpCookieAcceptPolicy = .never
    configuration.httpShouldSetCookies = false
    configuration.urlCache = nil
    configuration.urlCredentialStorage = nil
    configuration.timeoutIntervalForRequest = 10
    configuration.waitsForConnectivity = false

    let session = makeSession(configuration, RedirectBlocker())
    defer { session.invalidateAndCancel() }
    guard !Task.isCancelled,
      let (_, response) = try? await session.data(for: request),
      let status = (response as? HTTPURLResponse)?.statusCode
    else { return false }
    return (200..<300).contains(status)
  }

  private func report(
    _ name: String, date: String, count: Int, bucket: Event.Bucket? = nil,
    failureCategory: Event.FailureCategory? = nil, outcome: String? = nil,
    installAge: Event.InstallAge? = nil
  ) -> Report {
    var lowerBound: Double?
    var upperBound: Double?
    switch bucket {
    case .atMost(let seconds): upperBound = seconds
    case .above(let seconds): lowerBound = seconds
    case nil: break
    }
    return Report(
      event: name,
      timestamp: "\(date)T00:00:00Z",
      properties: Properties(
        distinctID: UUID().uuidString.lowercased(),
        appVersion: appVersion,
        osMajorVersion: osMajorVersion,
        count: count,
        lowerBoundSeconds: lowerBound,
        upperBoundSeconds: upperBound,
        failureCategory: failureCategory?.rawValue,
        outcome: outcome,
        installAge: installAge?.rawValue
      )
    )
  }

  private struct Payload: Encodable {
    let apiKey: String
    let batch: [Report]

    enum CodingKeys: String, CodingKey {
      case apiKey = "api_key"
      case batch
    }
  }

  private struct Report: Encodable {
    let event: String
    let timestamp: String
    let properties: Properties
  }

  private struct Properties: Encodable {
    let distinctID: String
    let appVersion: String?
    let osMajorVersion: Int
    let count: Int
    let lowerBoundSeconds: Double?
    let upperBoundSeconds: Double?
    let failureCategory: String?
    let outcome: String?
    let installAge: String?
    let processPersonProfile = false
    let disableGeoIP = true

    enum CodingKeys: String, CodingKey {
      case distinctID = "distinct_id"
      case appVersion = "app_version"
      case osMajorVersion = "macos_major_version"
      case count
      case lowerBoundSeconds = "lower_bound_seconds"
      case upperBoundSeconds = "upper_bound_seconds"
      case failureCategory = "failure_category"
      case outcome
      case installAge = "install_age"
      case processPersonProfile = "$process_person_profile"
      case disableGeoIP = "$geoip_disable"
    }
  }
}

private final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
    task.cancel()
  }
}
