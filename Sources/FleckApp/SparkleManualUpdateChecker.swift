#if canImport(Sparkle)
import Foundation
import Sparkle

@MainActor
final class SparkleManualUpdateChecker: NSObject, AppUpdateChecking, SPUUpdaterDelegate {
  private let configuration: AppUpdateConfiguration
  private let currentIdentity: AppUpdateCurrentIdentity
  private let hostBundle: Bundle
  private lazy var userDriver = ManualUpdateUserDriver(hostBundle: hostBundle, delegate: nil)
  private lazy var updater = SPUUpdater(
    hostBundle: hostBundle,
    applicationBundle: hostBundle,
    userDriver: userDriver,
    delegate: self
  )
  private var assessments: [AppUpdateCandidateAssessment]?
  private var signedAppcastLoaded = false
  private var result: AppUpdateResult?
  private var completion: (@MainActor (AppUpdateResult) -> Void)?

  init?(
    configuration: AppUpdateConfiguration,
    currentIdentity: AppUpdateCurrentIdentity,
    hostBundle: Bundle = .main
  ) {
    let distribution = configuration.distribution
    guard AppUpdateConfiguration(
      infoDictionary: hostBundle.infoDictionary, distribution: distribution
    ) == configuration,
      AppUpdateCurrentIdentity(
        infoDictionary: hostBundle.infoDictionary,
        bundleIdentifier: hostBundle.bundleIdentifier,
        distribution: distribution
      ) == currentIdentity
    else { return nil }

    self.configuration = configuration
    self.currentIdentity = currentIdentity
    self.hostBundle = hostBundle
    super.init()
  }

  var canCheckForUpdates: Bool { completion == nil }

  func startManualCheck(
    onEvent: @escaping @MainActor (AppUpdateEvent) -> Void,
    completion: @escaping @MainActor (AppUpdateResult) -> Void
  ) {
    guard canCheckForUpdates else {
      completion(.error)
      return
    }

    self.completion = completion
    assessments = nil
    signedAppcastLoaded = false
    result = nil
    userDriver.approvedItem = nil
    userDriver.approvedInformation = nil
    userDriver.onEvent = onEvent
    userDriver.didInstall = false
    let updater = self.updater
    updater.automaticallyChecksForUpdates = false
    updater.sendsSystemProfile = false
    guard updater.feedURL?.absoluteString == configuration.distribution.feedURL.absoluteString,
      !updater.automaticallyChecksForUpdates,
      !updater.automaticallyDownloadsUpdates,
      !updater.sendsSystemProfile
    else {
      finish(.verificationFailure)
      return
    }

    do {
      try updater.start()
      guard updater.canCheckForUpdates else {
        finish(.error)
        return
      }
      updater.checkForUpdates()
    } catch {
      finish(Self.classify(error as NSError))
    }
  }

  func feedURLString(for updater: SPUUpdater) -> String? {
    configuration.distribution.feedURL.absoluteString
  }

  func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
    guard updater === self.updater, completion != nil, updateCheck == .updates else {
      throw Self.updateError(.error)
    }
  }

  func allowedChannels(for updater: SPUUpdater) -> Set<String> { ["stable"] }

  func allowedSystemProfileKeys(for updater: SPUUpdater) -> [String]? { [] }

  func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool {
    false
  }

  func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
    guard updater === self.updater, completion != nil else { return }
    let items = appcast.items
    guard appcast.signingValidationStatus == .succeeded,
      !items.isEmpty,
      !AppUpdateAppcastPolicy.hasAmbiguousDuplicateItemVersions(items.map(\.versionString))
    else {
      result = .verificationFailure
      return
    }
    signedAppcastLoaded = true
    assessments = items.map(assess)
    if assessments?.contains(.verificationFailure) == true {
      result = .verificationFailure
    }
  }

  func updater(
    _ updater: SPUUpdater,
    shouldProceedWithUpdate item: SUAppcastItem,
    updateCheck: SPUUpdateCheck
  ) throws {
    guard updater === self.updater, completion != nil, updateCheck == .updates,
      result == nil, case .newer(var information) = assess(item)
    else {
      result = .verificationFailure
      throw Self.updateError(.verificationFailure)
    }
    userDriver.approvedItem = item
    let properties = item.propertiesDictionary
    if let title = properties["fleck:summaryTitle"] as? String {
      let bullets = (1...3).compactMap { properties["fleck:summary\($0)"] as? String }
      information.notes = BundledReleaseNotes(version: information.productVersion, title: title, bullets: bullets)
    }
    userDriver.approvedInformation = information
  }

  func updater(
    _ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
    forUpdate item: SUAppcastItem, state: SPUUserUpdateState
  ) {
    guard updater === self.updater, completion != nil, result == nil else { return }
    if item !== userDriver.approvedItem {
      result = .verificationFailure
    } else if choice != .install {
      result = .cancelled
    }
  }

  func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
    guard updater === self.updater, completion != nil else { return }
    if result == nil {
      result = noUpdateResult(error as NSError)
    }
  }

  func updater(
    _ updater: SPUUpdater,
    didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
    error: (any Error)?
  ) {
    guard updater === self.updater, completion != nil, updateCheck == .updates else { return }
    if result == .verificationFailure {
      finish(.verificationFailure)
    } else if let error, result != .current {
      finish(Self.classify(error as NSError))
    } else {
      finish(result ?? (userDriver.didInstall ? .completed : .cancelled))
    }
  }

  private func noUpdateResult(_ error: NSError) -> AppUpdateResult {
    guard error.domain == SUSparkleErrorDomain, error.code == 1001,
      let rawReason = error.userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber,
      let reasonValue = Int32(exactly: rawReason.intValue),
      let reason = SPUNoUpdateFoundReason(rawValue: reasonValue)
    else { return Self.classify(error) }

    let reasonForPolicy: AppUpdateNoUpdateReason
    switch reason {
    case .onLatestVersion: reasonForPolicy = .latestVersion
    case .onNewerThanLatestVersion: reasonForPolicy = .newerThanLatestVersion
    case .systemIsTooOld, .systemIsTooNew, .hardwareDoesNotSupportARM64:
      reasonForPolicy = .incompatible
    case .unknown: reasonForPolicy = .unknown
    @unknown default: reasonForPolicy = .unknown
    }

    let latestItem = error.userInfo[SPULatestAppcastItemFoundKey] as? SUAppcastItem
    return AppUpdateNoUpdatePolicy.result(
      reason: reasonForPolicy,
      candidate: latestItem.map(assess),
      feedCandidates: assessments ?? []
    )
  }

  private func assess(_ item: SUAppcastItem) -> AppUpdateCandidateAssessment {
    guard item.deltaUpdates?.isEmpty != false, !item.isCriticalUpdate else {
      return .verificationFailure
    }
    let properties = item.propertiesDictionary
    let enclosure = properties["enclosure"] as? [String: Any]
    return AppUpdateCandidatePolicy.assess(
      AppUpdateCandidateMetadata(
        productVersion: properties["fleck:productVersion"] as? String ?? "",
        displayVersion: item.displayVersionString,
        bundleVersion: item.versionString,
        buildID: properties["fleck:buildID"] as? String ?? "",
        bundleIdentifier: properties["fleck:bundleIdentifier"] as? String ?? "",
        buildFlavor: properties["fleck:buildFlavor"] as? String ?? "",
        minimumSystemVersion: item.minimumSystemVersion,
        channel: item.channel,
        fileURL: item.fileURL,
        contentLength: item.contentLength,
        enclosureSignature: enclosure?["sparkle:edSignature"] as? String,
        installationType: item.installationType,
        isDeltaUpdate: item.isDeltaUpdate,
        isInformationOnlyUpdate: item.isInformationOnlyUpdate,
        supportsCurrentOS: item.minimumOperatingSystemVersionIsOK
          && item.maximumOperatingSystemVersionIsOK,
        supportsArm64: item.arm64HardwareRequirementIsOK,
        hardwareRequirements: item.hardwareRequirements,
        feedSignatureValidated: signedAppcastLoaded,
        itemFeedSignatureValidated: item.signingValidationStatus == .succeeded
      ),
      against: currentIdentity,
      distribution: configuration.distribution
    )
  }

  static func classify(_ error: NSError) -> AppUpdateResult {
    if AppUpdateErrorPolicy.containsSparkleSignatureFailure(in: error, domain: SUSparkleErrorDomain)
    {
      return .verificationFailure
    }
    if AppUpdateErrorPolicy.containsCancellation(in: error)
      || (error.domain == SUSparkleErrorDomain && error.code == 4007)
    {
      return .cancelled
    }
    if error.domain == SUSparkleErrorDomain && (error.code == 1003 || error.code == 1005) {
      return .invalidInstallLocation
    }
    return .error
  }

  fileprivate static func updateError(_ result: AppUpdateResult) -> NSError {
    NSError(
      domain: "Fleck.AppUpdateController",
      code: 1,
      userInfo: [
        NSLocalizedDescriptionKey: result == .verificationFailure
          ? "The update could not be verified." : "No compatible signed update could be confirmed."
      ]
    )
  }

  private func finish(_ result: AppUpdateResult) {
    let callback = completion
    completion = nil
    userDriver.clearSession()
    callback?(result)
  }
}

enum ManualUpdateOfferPolicy {
  static func rejectionChoice(
    approved: Bool, userInitiated: Bool, stage: SPUUserUpdateStage
  ) -> SPUUserUpdateChoice? {
    approved && userInitiated && stage == .notDownloaded ? nil : .dismiss
  }
}

@MainActor
private final class ManualUpdateUserDriver: SPUStandardUserDriver {
  var approvedItem: SUAppcastItem?
  var approvedInformation: AppUpdateInformation?
  var onEvent: (@MainActor (AppUpdateEvent) -> Void)?
  var didInstall = false
  private var expectedLength: UInt64 = 0
  private var downloadedLength: UInt64 = 0
  private var cancel: (() -> Void)?

  func clearSession() {
    approvedItem = nil
    approvedInformation = nil
    onEvent = nil
    cancel = nil
  }

  override func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}

  override func showUpdateFound(
    with appcastItem: SUAppcastItem,
    state: SPUUserUpdateState,
    reply: @escaping (SPUUserUpdateChoice) -> Void
  ) {
    if let rejection = ManualUpdateOfferPolicy.rejectionChoice(
      approved: appcastItem === approvedItem, userInitiated: state.userInitiated, stage: state.stage
    ) {
      reply(rejection)
      return
    }
    guard let approvedInformation, let onEvent else {
      reply(.dismiss)
      return
    }
    onEvent(.available(approvedInformation, decide: { install in
      reply(install ? .install : .dismiss)
    }))
  }

  override func showUpdateNotFoundWithError(
    _ error: any Error,
    acknowledgement: @escaping () -> Void
  ) {
    acknowledgement()
  }

  override func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
    acknowledgement()
  }

  override func showDownloadInitiated(cancellation: @escaping () -> Void) {
    expectedLength = 0
    downloadedLength = 0
    cancel = cancellation
    publishProgress()
  }

  override func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
    expectedLength = expectedContentLength
    publishProgress()
  }

  override func showDownloadDidReceiveData(ofLength length: UInt64) {
    let (total, overflow) = downloadedLength.addingReportingOverflow(length)
    downloadedLength = overflow ? .max : total
    publishProgress()
  }

  private func publishProgress() {
    guard cancel != nil else { return }
    let progress = expectedLength > 0 ? min(1, Double(downloadedLength) / Double(expectedLength)) : nil
    onEvent?(.downloading(progress, cancel: { [weak self] in
      guard let self, let cancel = self.cancel else { return }
      self.cancel = nil
      cancel()
    }))
  }

  override func showDownloadDidStartExtractingUpdate() {
    cancel = nil
    onEvent?(.verifying)
  }

  override func showExtractionReceivedProgress(_ progress: Double) {}

  override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
    guard let onEvent else {
      reply(.dismiss)
      return
    }
    onEvent(.ready(installAndRelaunch: { reply(.install) }))
  }

  override func showInstallingUpdate(
    withApplicationTerminated applicationTerminated: Bool,
    retryTerminatingApplication: @escaping () -> Void
  ) {
    if applicationTerminated {
      onEvent?(.installing)
    } else {
      onEvent?(.ready(installAndRelaunch: { retryTerminatingApplication() }))
    }
  }

  override func showUpdateInstalledAndRelaunched(
    _ relaunched: Bool, acknowledgement: @escaping () -> Void
  ) {
    didInstall = true
    acknowledgement()
  }
}
#endif
