import Combine
import CoreFoundation
import Foundation

#if canImport(CryptoKit)
import CryptoKit
#endif

struct AppUpdateInformation: Equatable, Sendable {
  let productVersion: String
  let bundleVersion: String
  var notes: BundledReleaseNotes? = nil
}

enum AppUpdateEvent {
  case available(AppUpdateInformation, decide: @MainActor (Bool) -> Void)
  case downloading(Double?, cancel: @MainActor () -> Void)
  case verifying
  case ready(installAndRelaunch: @MainActor () -> Void)
  case installing
}

enum AppUpdateResult: Equatable, Sendable {
  case current
  case completed
  case error
  case invalidInstallLocation
  case verificationFailure
  case cancelled
}

enum AppUpdateErrorPolicy {
  static func containsSparkleSignatureFailure(in error: NSError, domain: String) -> Bool {
    contains(in: error) { candidate in
      candidate.domain == domain && (candidate.code == 3001 || candidate.code == 3002)
    }
  }

  static func containsCancellation(in error: NSError) -> Bool {
    contains(in: error) { candidate in
      (candidate.domain == NSURLErrorDomain && candidate.code == NSURLErrorCancelled)
        || (candidate.domain == NSCocoaErrorDomain && candidate.code == NSUserCancelledError)
    }
  }

  private static func contains(in error: NSError, matching predicate: (NSError) -> Bool) -> Bool {
    var currentError: NSError? = error
    for _ in 0..<8 {
      guard let candidate = currentError else { return false }
      if predicate(candidate) { return true }
      currentError = candidate.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return false
  }
}

enum AppUpdateAppcastPolicy {
  static func hasAmbiguousDuplicateItemVersions(_ versionStrings: [String]) -> Bool {
    Set(versionStrings).count != versionStrings.count
  }
}

enum AppUpdateState: Equatable, Sendable {
  case unavailable(String)
  case idle
  case checking
  case available(AppUpdateInformation)
  case downloading(Double?)
  case verifying
  case ready
  case installing
  case current
  case completed
  case error(String)
  case invalidInstallLocation
  case verificationFailure(String)
  case cancelled
}

@MainActor
protocol AppUpdateChecking: AnyObject {
  var canCheckForUpdates: Bool { get }
  func startManualCheck(
    onEvent: @escaping @MainActor (AppUpdateEvent) -> Void,
    completion: @escaping @MainActor (AppUpdateResult) -> Void
  )
}

struct AppUpdateDistribution: Equatable, Sendable {
  let bundleIdentifier: String
  let feedURL: URL
  let releasesURL: URL

  static let publicStable = AppUpdateDistribution(
    bundleIdentifier: "com.harryjin.fleck",
    feedURL: URL(string: "https://raw.githubusercontent.com/elevatesoft/Fleck/main/appcast.xml")!,
    releasesURL: URL(string: "https://github.com/elevatesoft/Fleck/releases/download/")!
  )

  func archiveURL(productVersion: String, buildNumber: UInt64) -> URL {
    releasesURL
      .appendingPathComponent("v\(productVersion)")
      .appendingPathComponent("Fleck.\(productVersion).Build.\(buildNumber)-arm64.zip")
  }
}

struct AppUpdateConfiguration: Equatable, Sendable {
  let distribution: AppUpdateDistribution
  let publicKey: Data

  init?(
    infoDictionary: [String: Any]?,
    distribution: AppUpdateDistribution = .publicStable
  ) {
    guard let infoDictionary,
      let rawFeedURL = infoDictionary["SUFeedURL"] as? String,
      rawFeedURL == distribution.feedURL.absoluteString,
      let rawPublicKey = infoDictionary["SUPublicEDKey"] as? String,
      let publicKey = Self.validatedPublicKey(rawPublicKey)
    else { return nil }

    let booleanPolicies: [(key: String, value: Bool)] = [
      ("SURequireSignedFeed", true),
      ("SUVerifyUpdateBeforeExtraction", true),
      ("SUEnableAutomaticChecks", false),
      ("SUAutomaticallyUpdate", false),
      ("SUAllowsAutomaticUpdates", false),
      ("SUEnableSystemProfiling", false),
      ("SUEnableJavaScript", false),
      ("SUShowReleaseNotes", false),
    ]
    guard booleanPolicies.allSatisfy({ policy in
      Self.plistBoolean(infoDictionary[policy.key]) == policy.value
    }),
      let expiration = infoDictionary["SUSignedFeedFailureExpirationInterval"] as? NSNumber,
      CFGetTypeID(expiration as CFTypeRef) != CFBooleanGetTypeID(),
      expiration.compare(NSNumber(value: 0)) == .orderedSame,
      infoDictionary["SUPublicDSAKey"] == nil,
      infoDictionary["SUPublicDSAKeyFile"] == nil
    else { return nil }

    self.distribution = distribution
    self.publicKey = publicKey
  }

  static func plistBoolean(_ object: Any?) -> Bool? {
    guard let value = object as? NSNumber,
      CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
    else { return nil }
    return value.boolValue
  }

  private static func validatedPublicKey(_ value: String) -> Data? {
    guard let data = Data(base64Encoded: value),
      data.count == 32,
      data.base64EncodedString() == value
    else { return nil }

    #if canImport(CryptoKit)
    guard (try? Curve25519.Signing.PublicKey(rawRepresentation: data)) != nil else {
      return nil
    }
    #endif

    return data
  }
}

struct AppUpdateCurrentIdentity: Equatable, Sendable {
  let productVersion: AppUpdateSemanticVersion
  let buildNumber: UInt64
  let buildID: UUID
  let bundleIdentifier: String
  let buildFlavor: String

  init?(
    infoDictionary info: [String: Any]?,
    bundleIdentifier: String?,
    distribution: AppUpdateDistribution = .publicStable
  ) {
    let identity = BuildIdentity(infoDictionary: info, bundleIdentifier: bundleIdentifier)
    guard let info,
      bundleIdentifier == distribution.bundleIdentifier,
      info["CFBundleIdentifier"] as? String == distribution.bundleIdentifier,
      AppUpdateConfiguration.plistBoolean(info["FleckAppleDictationOnly"]) == true,
      AppUpdateConfiguration.plistBoolean(info["FleckDevelopmentAccess"]) == false,
      identity.isPackaged,
      let productVersionString = identity.productVersion,
      let productVersion = AppUpdateSemanticVersion(productVersionString),
      !productVersion.isPrerelease,
      info["CFBundleShortVersionString"] as? String == productVersionString,
      let buildNumberString = identity.buildNumber,
      let buildNumber = UInt64(buildNumberString),
      String(buildNumber) == buildNumberString,
      let bundleVersion = identity.bundleVersion,
      AppUpdateBundleVersion.bundleVersion(for: buildNumber) == bundleVersion,
      let buildIDString = identity.buildID,
      let buildID = Self.validatedUUID(buildIDString),
      let buildDate = identity.buildDate,
      ISO8601DateFormatter().date(from: buildDate) != nil,
      let sourceCommit = identity.sourceCommit,
      Self.matches(sourceCommit, pattern: #"^[0-9a-f]{40}$"#),
      let sourceTree = identity.sourceTree,
      Self.matches(sourceTree, pattern: #"^[0-9a-f]{40}$"#),
      identity.flavor == BuildIdentity.publicStableFlavor,
      identity.configuration == "Release",
      identity.candidateStatus == "Public stable release",
      info["FleckBaselineManifestSHA256"] == nil,
      info["FleckBaselineRecordID"] == nil,
      info["FleckBaselineRegistryStatus"] == nil,
      info["FleckInputBuildID"] == nil,
      info["FleckInputManifestSHA256"] == nil,
      info["FleckInputReceiptID"] == nil,
      info["FleckInputReceiptSHA256"] == nil
    else { return nil }

    self.productVersion = productVersion
    self.buildNumber = buildNumber
    self.buildID = buildID
    self.bundleIdentifier = distribution.bundleIdentifier
    self.buildFlavor = BuildIdentity.publicStableFlavor
  }

  static func validatedUUID(_ value: String) -> UUID? {
    guard matches(
      value,
      pattern: #"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"#
    ), let uuid = UUID(uuidString: value) else { return nil }
    return uuid
  }

  fileprivate static func matches(_ value: String, pattern: String) -> Bool {
    value.range(of: pattern, options: .regularExpression) == value.startIndex..<value.endIndex
  }
}

struct AppUpdateSemanticVersion: Equatable, Comparable, Sendable {
  private let major: UInt64
  private let minor: UInt64
  private let patch: UInt64
  private let prerelease: [String]

  var isPrerelease: Bool { !prerelease.isEmpty }

  init?(_ value: String) {
    let pattern = #"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$"#
    guard AppUpdateCurrentIdentity.matches(value, pattern: pattern) else { return nil }

    let versionParts = value.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
    let core = versionParts[0].split(separator: ".", omittingEmptySubsequences: false)
    guard core.count == 3,
      let major = UInt64(core[0]),
      let minor = UInt64(core[1]),
      let patch = UInt64(core[2])
    else { return nil }

    let prerelease = versionParts.count == 2
      ? versionParts[1].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
      : []
    guard !prerelease.contains(where: { identifier in
      identifier.allSatisfy(\.isNumber)
        && identifier.count > 1
        && identifier.first == "0"
    }) else { return nil }

    self.major = major
    self.minor = minor
    self.patch = patch
    self.prerelease = prerelease
  }

  static func < (lhs: Self, rhs: Self) -> Bool {
    if lhs.major != rhs.major { return lhs.major < rhs.major }
    if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
    if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
    if lhs.prerelease.isEmpty != rhs.prerelease.isEmpty {
      return !lhs.prerelease.isEmpty
    }

    for (left, right) in zip(lhs.prerelease, rhs.prerelease) where left != right {
      let leftIsNumber = left.allSatisfy(\.isNumber)
      let rightIsNumber = right.allSatisfy(\.isNumber)
      switch (leftIsNumber, rightIsNumber) {
      case (true, true):
        return left.count == right.count ? left < right : left.count < right.count
      case (true, false):
        return true
      case (false, true):
        return false
      case (false, false):
        return left < right
      }
    }

    return lhs.prerelease.count < rhs.prerelease.count
  }
}

enum AppUpdateBundleVersion {
  static func bundleVersion(for buildNumber: UInt64) -> String? {
    guard buildNumber > 0 else { return nil }
    let zeroBased = buildNumber - 1
    let first = 1 + zeroBased / 10_000
    guard first <= 9_999 else { return nil }
    let second = (zeroBased / 100) % 100
    let third = zeroBased % 100
    return "\(first).\(second).\(third)"
  }

  static func buildNumber(for value: String) -> UInt64? {
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3,
      parts.allSatisfy({ $0.range(of: #"^(0|[1-9][0-9]*)$"#, options: .regularExpression) != nil }),
      let first = UInt64(parts[0]),
      let second = UInt64(parts[1]),
      let third = UInt64(parts[2]),
      (1...9_999).contains(first),
      second < 100,
      third < 100
    else { return nil }

    let number = (first - 1) * 10_000 + second * 100 + third + 1
    guard bundleVersion(for: number) == value else { return nil }
    return number
  }
}

struct AppUpdateCandidateMetadata: Equatable, Sendable {
  let productVersion: String
  let displayVersion: String
  let bundleVersion: String
  let buildID: String
  let bundleIdentifier: String
  let buildFlavor: String
  let minimumSystemVersion: String?
  let channel: String?
  let fileURL: URL?
  let contentLength: UInt64
  let enclosureSignature: String?
  let installationType: String?
  let isDeltaUpdate: Bool
  let isInformationOnlyUpdate: Bool
  let supportsCurrentOS: Bool
  let supportsArm64: Bool
  let hardwareRequirements: Set<String>
  let feedSignatureValidated: Bool
  let itemFeedSignatureValidated: Bool
}

enum AppUpdateCandidateAssessment: Equatable, Sendable {
  case newer(AppUpdateInformation)
  case notNewer
  case incompatible
  case verificationFailure
}

enum AppUpdateNoUpdateReason: Equatable, Sendable {
  case latestVersion
  case newerThanLatestVersion
  case incompatible
  case unknown
}

enum AppUpdateCandidatePolicy {
  static func assess(
    _ candidate: AppUpdateCandidateMetadata,
    against current: AppUpdateCurrentIdentity,
    distribution: AppUpdateDistribution = .publicStable
  ) -> AppUpdateCandidateAssessment {
    guard candidate.feedSignatureValidated, candidate.itemFeedSignatureValidated else {
      return .verificationFailure
    }

    guard candidate.bundleIdentifier == current.bundleIdentifier,
      candidate.buildFlavor == current.buildFlavor,
      let minimumSystemVersion = candidate.minimumSystemVersion,
      AppUpdateCurrentIdentity.matches(
        minimumSystemVersion,
        pattern: #"^(0|[1-9][0-9]*)(?:\.(0|[1-9][0-9]*)){0,2}$"#
      ),
      candidate.channel == "stable",
      let productVersion = AppUpdateSemanticVersion(candidate.productVersion),
      !productVersion.isPrerelease,
      candidate.displayVersion == candidate.productVersion,
      let buildNumber = AppUpdateBundleVersion.buildNumber(for: candidate.bundleVersion),
      let buildID = AppUpdateCurrentIdentity.validatedUUID(candidate.buildID),
      candidate.fileURL?.absoluteString == distribution.archiveURL(
        productVersion: candidate.productVersion, buildNumber: buildNumber
      ).absoluteString,
      candidate.contentLength > 0,
      hasCanonicalSignature(candidate.enclosureSignature),
      candidate.installationType == "application",
      !candidate.isDeltaUpdate,
      !candidate.isInformationOnlyUpdate
    else { return .verificationFailure }

    guard candidate.supportsCurrentOS,
      candidate.supportsArm64,
      candidate.hardwareRequirements == ["arm64"]
    else { return .incompatible }

    let productVersionComparison: ComparisonResult
    if productVersion == current.productVersion {
      productVersionComparison = .orderedSame
    } else if productVersion < current.productVersion {
      productVersionComparison = .orderedAscending
    } else {
      productVersionComparison = .orderedDescending
    }
    let buildNumberComparison: ComparisonResult
    if buildNumber == current.buildNumber {
      buildNumberComparison = .orderedSame
    } else if buildNumber < current.buildNumber {
      buildNumberComparison = .orderedAscending
    } else {
      buildNumberComparison = .orderedDescending
    }

    if buildID == current.buildID,
      productVersionComparison != .orderedSame || buildNumberComparison != .orderedSame
    {
      return .verificationFailure
    }

    switch (productVersionComparison, buildNumberComparison) {
    case (.orderedSame, .orderedSame):
      return buildID == current.buildID ? .notNewer : .verificationFailure
    case (.orderedAscending, .orderedAscending):
      return .notNewer
    case (.orderedDescending, .orderedDescending):
      guard buildID != current.buildID else { return .verificationFailure }
      return .newer(
        AppUpdateInformation(
          productVersion: candidate.productVersion,
          bundleVersion: candidate.bundleVersion
        )
      )
    default:
      return .verificationFailure
    }
  }

  private static func hasCanonicalSignature(_ value: String?) -> Bool {
    guard let value,
      let signature = Data(base64Encoded: value),
      signature.count == 64
    else { return false }
    return signature.base64EncodedString() == value
  }
}

enum AppUpdateNoUpdatePolicy {
  static func result(
    reason: AppUpdateNoUpdateReason,
    candidate: AppUpdateCandidateAssessment?,
    feedCandidates: [AppUpdateCandidateAssessment]
  ) -> AppUpdateResult {
    guard reason == .latestVersion || reason == .newerThanLatestVersion,
      let candidate
    else { return .error }

    if candidate == .verificationFailure || feedCandidates.contains(.verificationFailure) {
      return .verificationFailure
    }
    guard feedCandidates.contains(.notNewer) else { return .error }

    switch candidate {
    case .notNewer:
      if feedCandidates.contains(where: { assessment in
        if case .newer = assessment { return true }
        return false
      }) {
        return .error
      }
      return .current
    case .verificationFailure:
      return .verificationFailure
    case .newer, .incompatible:
      return .error
    }
  }
}

typealias AppUpdateCheckerFactory = @MainActor (
  AppUpdateConfiguration,
  AppUpdateCurrentIdentity
) -> (any AppUpdateChecking)?

@MainActor
final class AppUpdateController: ObservableObject {
  @Published private(set) var state: AppUpdateState
  @Published private(set) var bannerDismissed = false
  @Published private(set) var availableVersion: String?
  @Published private(set) var failurePhase: AppUpdateState?
  @Published private var reviewOwner: UUID?
  private(set) lazy var installedNotes: BundledReleaseNotes? = loadInstalledNotes?()
  private let loadInstalledNotes: (() -> BundledReleaseNotes?)?
  private let notesHistory: InstalledReleaseNotesHistory
  private(set) var hasPendingWhatsNew = false
  private var offerDecision: (@MainActor (Bool) -> Void)?
  private var cancelDownload: (@MainActor () -> Void)?
  private var relaunch: (@MainActor () -> Void)?
  private var downloadCancellationRequested = false

  private let configuration: AppUpdateConfiguration?
  private let currentIdentity: AppUpdateCurrentIdentity?
  private let checkerFactory: AppUpdateCheckerFactory?
  private var activeChecker: (any AppUpdateChecking)?
  private var activeCheckID: UUID?

  convenience init() {
    #if canImport(Sparkle) && FLECK_APPLE_DICTATION_ONLY
    self.init(
      infoDictionary: Bundle.main.infoDictionary,
      bundleIdentifier: Bundle.main.bundleIdentifier,
      checkerFactory: { configuration, identity in
        SparkleManualUpdateChecker(
          configuration: configuration,
          currentIdentity: identity
        )
      }
    )
    #else
    self.init(
      infoDictionary: Bundle.main.infoDictionary,
      bundleIdentifier: Bundle.main.bundleIdentifier,
      checkerFactory: nil
    )
    #endif
  }

  init(
    infoDictionary: [String: Any]?,
    bundleIdentifier: String?,
    checkerFactory: AppUpdateCheckerFactory?,
    releaseNotes: @escaping (String) -> BundledReleaseNotes? = { BundledReleaseNotes.installed(version: $0) },
    defaults: UserDefaults = .standard
  ) {
    self.configuration = AppUpdateConfiguration(infoDictionary: infoDictionary)
    self.currentIdentity = AppUpdateCurrentIdentity(
      infoDictionary: infoDictionary, bundleIdentifier: bundleIdentifier
    )
    self.checkerFactory = checkerFactory
    let history = InstalledReleaseNotesHistory(defaults: defaults)
    notesHistory = history
    let stableVersion: String?
    if let version = infoDictionary?["CFBundleShortVersionString"] as? String,
      let semanticVersion = AppUpdateSemanticVersion(version), !semanticVersion.isPrerelease,
      infoDictionary?["FleckVersion"] as? String == version {
      stableVersion = version
      loadInstalledNotes = { releaseNotes(version) }
    } else {
      stableVersion = nil
      loadInstalledNotes = nil
    }
    self.state = configuration != nil && currentIdentity != nil && checkerFactory != nil
      ? .idle
      : .unavailable("Update checking is unavailable.")
    if let version = stableVersion {
      hasPendingWhatsNew = history.isPending(version: version, hasSummary: installedNotes != nil)
    }
  }

  var canCheckForUpdates: Bool {
    configuration != nil && currentIdentity != nil && checkerFactory != nil
      && activeCheckID == nil
  }

  var canReview: Bool {
    reviewOwner == nil && offerDecision != nil
  }

  var canCancelDownload: Bool { cancelDownload != nil }

  var checkFailureDetail: String {
    state == .invalidInstallLocation ? statusText : "Check your connection, then try again."
  }

  var statusText: String {
    switch state {
    case .unavailable(let message), .error(let message), .verificationFailure(let message):
      return message
    case .invalidInstallLocation:
      return "Move Fleck to your Applications folder, then open it again to check for updates."
    case .idle:
      return "Check for signed Fleck updates."
    case .checking:
      return "Checking for signed updates…"
    case .available(let update):
      return "Fleck \(update.productVersion) is available."
    case .downloading:
      return "Downloading update"
    case .verifying:
      return "Verifying update"
    case .ready:
      return "Update ready. Installs the next time you quit Fleck."
    case .installing:
      return "Installing update"
    case .current:
      return "No newer compatible release is listed in the signed feed."
    case .completed:
      return "The update completed."
    case .cancelled:
      return "The update was cancelled."
    }
  }

  func claimWhatsNew() -> BundledReleaseNotes? {
    guard hasPendingWhatsNew, let installedNotes else { return nil }
    hasPendingWhatsNew = false
    notesHistory.markShown(installedNotes.version)
    return installedNotes
  }

  func beginReview(owner: UUID) -> AppUpdateInformation? {
    guard canReview, case .available(let update) = state else { return nil }
    reviewOwner = owner
    return update
  }

  func endReview(owner: UUID, install: Bool) {
    guard reviewOwner == owner, let offerDecision else { return }
    reviewOwner = nil
    self.offerDecision = nil
    if install {
      state = .downloading(nil)
    } else {
      bannerDismissed = true
    }
    offerDecision(install)
  }

  func cancelUpdateDownload() {
    guard case .downloading = state, let cancelDownload else { return }
    downloadCancellationRequested = true
    self.cancelDownload = nil
    cancelDownload()
  }

  func installAndRelaunch() {
    guard case .ready = state, let relaunch else { return }
    self.relaunch = nil
    state = .installing
    bannerDismissed = false
    relaunch()
  }

  func dismissBanner() {
    if case .available = state {
      guard reviewOwner == nil, let offerDecision else { return }
      self.offerDecision = nil
      bannerDismissed = true
      offerDecision(false)
    } else {
      bannerDismissed = true
    }
  }

  func checkForUpdates() {
    guard canCheckForUpdates,
      let configuration,
      let currentIdentity,
      let checkerFactory
    else { return }

    let checkID = UUID()
    activeCheckID = checkID
    state = .checking
    bannerDismissed = false
    availableVersion = nil
    failurePhase = nil
    downloadCancellationRequested = false

    guard let checker = checkerFactory(configuration, currentIdentity) else {
      complete(.error, checkID: checkID)
      return
    }
    guard checker.canCheckForUpdates else {
      complete(.error, checkID: checkID)
      return
    }

    activeChecker = checker
    checker.startManualCheck(onEvent: { [weak self, weak checker] event in
      guard let self, let checker, self.activeCheckID == checkID,
        self.activeChecker === checker
      else { return }
      self.receive(event)
    }) { [weak self, weak checker] result in
      guard let self,
        let checker,
        self.activeCheckID == checkID,
        self.activeChecker === checker
      else { return }

      self.complete(result, checkID: checkID)
    }
  }

  private func receive(_ event: AppUpdateEvent) {
    switch event {
    case .available(let information, let decide):
      guard state == .checking else { return }
      availableVersion = information.productVersion
      offerDecision = decide
      state = .available(information)
    case .downloading(let progress, let cancel):
      guard case .downloading = state, !downloadCancellationRequested else { return }
      cancelDownload = cancel
      state = .downloading(progress.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil })
    case .verifying:
      guard case .downloading = state, !downloadCancellationRequested else { return }
      cancelDownload = nil
      state = .verifying
    case .ready(let installAndRelaunch):
      guard state == .verifying || state == .installing else { return }
      relaunch = installAndRelaunch
      state = .ready
    case .installing:
      guard state == .verifying || state == .ready || state == .installing else { return }
      relaunch = nil
      state = .installing
    }
  }

  private func complete(_ result: AppUpdateResult, checkID: UUID) {
    guard activeCheckID == checkID else { return }
    activeCheckID = nil
    activeChecker = nil
    offerDecision = nil
    cancelDownload = nil
    relaunch = nil
    reviewOwner = nil

    switch result {
    case .current:
      state = .current
    case .completed:
      state = .completed
    case .error:
      failurePhase = state
      bannerDismissed = false
      state = .error("The update could not be completed.")
    case .invalidInstallLocation:
      failurePhase = state
      bannerDismissed = false
      state = .invalidInstallLocation
    case .verificationFailure:
      failurePhase = state
      bannerDismissed = false
      state = .verificationFailure("The update could not be verified.")
    case .cancelled:
      state = .cancelled
    }
  }
}
