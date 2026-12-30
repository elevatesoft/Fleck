import Foundation
import Testing

#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Sparkle)
import Sparkle
#endif

@testable import FleckApp

private let fixturePublicKey = "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c"
private let currentBuildID = "4c6bf7d2-406f-4d2a-b4ea-0927f0378666"

private func buildIdentityInfo(
  buildNumber: String = "10204",
  bundleVersion: String = "2.2.3"
) -> [String: Any] {
  [
    "CFBundleIdentifier": "com.harryjin.fleck",
    "CFBundleVersion": bundleVersion,
    "CFBundleShortVersionString": "1.5.9",
    "FleckVersion": "1.5.9",
    "FleckBuildNumber": buildNumber,
    "FleckBuildID": currentBuildID,
    "FleckBuildDate": "2026-09-11T14:30:00Z",
    "FleckSourceCommit": String(repeating: "a", count: 40),
    "FleckSourceTree": String(repeating: "b", count: 40),
    "FleckBuildFlavor": "public-stable",
    "FleckBuildConfiguration": "Release",
    "FleckCandidateStatus": "Public stable release",
    "FleckAppleDictationOnly": true,
    "FleckDevelopmentAccess": false,
  ]
}

func stableUpdateFixtureInfo() -> [String: Any] {
  buildIdentityInfo().merging([
    "SUFeedURL": "https://raw.githubusercontent.com/elevatesoft/Fleck/main/appcast.xml",
    "SUPublicEDKey": data(hex: fixturePublicKey)!.base64EncodedString(),
    "SURequireSignedFeed": true,
    "SUVerifyUpdateBeforeExtraction": true,
    "SUSignedFeedFailureExpirationInterval": NSNumber(value: 0),
    "SUEnableAutomaticChecks": false,
    "SUAutomaticallyUpdate": false,
    "SUAllowsAutomaticUpdates": false,
    "SUEnableSystemProfiling": false,
    "SUEnableJavaScript": false,
    "SUShowReleaseNotes": false,
  ]) { _, value in value }
}

private func currentUpdateIdentity() -> AppUpdateCurrentIdentity? {
  AppUpdateCurrentIdentity(
    infoDictionary: buildIdentityInfo(), bundleIdentifier: "com.harryjin.fleck"
  )
}

private func candidate(
  productVersion: String = "1.6.0",
  displayVersion: String? = nil,
  bundleVersion: String = "2.2.4",
  buildID: String = "17198fcc-995c-4333-a0c5-2598e2aa538b",
  bundleIdentifier: String = "com.harryjin.fleck",
  buildFlavor: String = "public-stable",
  minimumSystemVersion: String? = "13.0",
  channel: String? = "stable",
  fileURL: URL? = nil,
  contentLength: UInt64 = 128,
  enclosureSignature: String? = Data(repeating: 0, count: 64).base64EncodedString(),
  installationType: String? = "application",
  isDeltaUpdate: Bool = false,
  isInformationOnlyUpdate: Bool = false,
  supportsCurrentOS: Bool = true,
  supportsArm64: Bool = true,
  hardwareRequirements: Set<String> = ["arm64"],
  feedSignatureValidated: Bool = true,
  itemFeedSignatureValidated: Bool = true
) -> AppUpdateCandidateMetadata {
  AppUpdateCandidateMetadata(
    productVersion: productVersion,
    displayVersion: displayVersion ?? productVersion,
    bundleVersion: bundleVersion,
    buildID: buildID,
    bundleIdentifier: bundleIdentifier,
    buildFlavor: buildFlavor,
    minimumSystemVersion: minimumSystemVersion,
    channel: channel,
    fileURL: fileURL ?? AppUpdateDistribution.publicStable.archiveURL(
      productVersion: productVersion,
      buildNumber: AppUpdateBundleVersion.buildNumber(for: bundleVersion) ?? 0
    ),
    contentLength: contentLength,
    enclosureSignature: enclosureSignature,
    installationType: installationType,
    isDeltaUpdate: isDeltaUpdate,
    isInformationOnlyUpdate: isInformationOnlyUpdate,
    supportsCurrentOS: supportsCurrentOS,
    supportsArm64: supportsArm64,
    hardwareRequirements: hardwareRequirements,
    feedSignatureValidated: feedSignatureValidated,
    itemFeedSignatureValidated: itemFeedSignatureValidated
  )
}

private func data(hex: String) -> Data? {
  let bytes = Array(hex.utf8)
  guard bytes.count.isMultiple(of: 2) else { return nil }
  var result: [UInt8] = []
  result.reserveCapacity(bytes.count / 2)
  for index in stride(from: 0, to: bytes.count, by: 2) {
    guard let byte = UInt8(String(decoding: bytes[index..<(index + 2)], as: UTF8.self), radix: 16) else {
      return nil
    }
    result.append(byte)
  }
  return Data(result)
}

@MainActor
final class MockUpdateChecker: AppUpdateChecking {
  var canCheckForUpdates = true
  private(set) var startCount = 0
  private var completion: (@MainActor (AppUpdateResult) -> Void)?
  private var onEvent: (@MainActor (AppUpdateEvent) -> Void)?

  func startManualCheck(
    onEvent: @escaping @MainActor (AppUpdateEvent) -> Void,
    completion: @escaping @MainActor (AppUpdateResult) -> Void
  ) {
    startCount += 1
    self.onEvent = onEvent
    self.completion = completion
  }

  func emit(_ event: AppUpdateEvent) { onEvent?(event) }

  func finish(_ result: AppUpdateResult) {
    completion?(result)
  }
}

@Test func AppUpdateConfigurationRequiresTheExactSecurityPolicy() {
  let valid = stableUpdateFixtureInfo()
  #expect(AppUpdateConfiguration(infoDictionary: valid) != nil)

  var wrongBooleanType = valid
  wrongBooleanType["SURequireSignedFeed"] = 1
  #expect(AppUpdateConfiguration(infoDictionary: wrongBooleanType) == nil)

  var wrongBooleanValue = valid
  wrongBooleanValue["SUEnableAutomaticChecks"] = true
  #expect(AppUpdateConfiguration(infoDictionary: wrongBooleanValue) == nil)

  var wrongExpiryType = valid
  wrongExpiryType["SUSignedFeedFailureExpirationInterval"] = false
  #expect(AppUpdateConfiguration(infoDictionary: wrongExpiryType) == nil)

  var wrongExpiryValue = valid
  wrongExpiryValue["SUSignedFeedFailureExpirationInterval"] = NSNumber(value: 1)
  #expect(AppUpdateConfiguration(infoDictionary: wrongExpiryValue) == nil)

  var wrongKey = valid
  wrongKey["SUPublicEDKey"] = Data(repeating: 0, count: 31).base64EncodedString()
  #expect(AppUpdateConfiguration(infoDictionary: wrongKey) == nil)
}

@Test func AppUpdateErrorPolicyFindsSparkleSignatureErrorsInABoundedChain() {
  let sparkleDomain = "test.sparkle"
  let signatureError = NSError(domain: sparkleDomain, code: 3001)
  let validationError = NSError(domain: sparkleDomain, code: 3002)
  let wrappedError = NSError(
    domain: "test.wrapper",
    code: 1,
    userInfo: [NSUnderlyingErrorKey: signatureError]
  )

  #expect(
    AppUpdateErrorPolicy.containsSparkleSignatureFailure(
      in: wrappedError,
      domain: sparkleDomain
    )
  )
  #expect(
    AppUpdateErrorPolicy.containsSparkleSignatureFailure(
      in: validationError,
      domain: sparkleDomain
    )
  )
  #expect(
    !AppUpdateErrorPolicy.containsSparkleSignatureFailure(
      in: NSError(domain: sparkleDomain, code: 3003),
      domain: sparkleDomain
    )
  )
  #expect(
    !AppUpdateErrorPolicy.containsSparkleSignatureFailure(
      in: NSError(domain: "test.other", code: 3001),
      domain: sparkleDomain
    )
  )

  var tooDeep = signatureError
  for depth in 0..<8 {
    tooDeep = NSError(
      domain: "test.wrapper.\(depth)",
      code: depth,
      userInfo: [NSUnderlyingErrorKey: tooDeep]
    )
  }
  #expect(
    !AppUpdateErrorPolicy.containsSparkleSignatureFailure(
      in: tooDeep,
      domain: sparkleDomain
    )
  )
}

@Test func AppUpdateErrorPolicyFindsCancellationInAnUnderlyingError() {
  let cancellation = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
  let wrappedCancellation = NSError(
    domain: "test.wrapper",
    code: 1,
    userInfo: [NSUnderlyingErrorKey: cancellation]
  )

  #expect(AppUpdateErrorPolicy.containsCancellation(in: cancellation))
  #expect(AppUpdateErrorPolicy.containsCancellation(in: wrappedCancellation))
  #expect(
    AppUpdateErrorPolicy.containsCancellation(
      in: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
    )
  )
  #expect(!AppUpdateErrorPolicy.containsCancellation(in: NSError(domain: "test.other", code: 1)))
}

@Test @MainActor func AppUpdateControllerKeepsVerificationFailureAgainstLaterSuccess() {
  let checker = MockUpdateChecker()
  let controller = AppUpdateController(
    infoDictionary: stableUpdateFixtureInfo(),
    bundleIdentifier: "com.harryjin.fleck",
    checkerFactory: { _, _ in checker }
  )
  controller.checkForUpdates()
  checker.finish(.verificationFailure)
  checker.finish(.completed)
  #expect(controller.state == .verificationFailure("The update could not be verified."))
}

@Test @MainActor func AppUpdateControllerMapsCancellationToAnHonestNonInstallState() {
  let checker = MockUpdateChecker()
  let controller = AppUpdateController(
    infoDictionary: stableUpdateFixtureInfo(),
    bundleIdentifier: "com.harryjin.fleck",
    checkerFactory: { _, _ in checker }
  )

  controller.checkForUpdates()
  checker.finish(.cancelled)

  #expect(controller.state == .cancelled)
  #expect(controller.statusText == "The update was cancelled.")
}

@Test func AppUpdateAppcastPolicyRejectsDuplicateStableItemVersionsAsAmbiguous() {
  #expect(!AppUpdateAppcastPolicy.hasAmbiguousDuplicateItemVersions(["2.2.4", "2.2.3"]))
  #expect(AppUpdateAppcastPolicy.hasAmbiguousDuplicateItemVersions(["2.2.4", "2.2.4"]))
}

#if canImport(Sparkle)
@Test(arguments: [
  (SUSparkleErrorDomain, 1005, true),
  (SUSparkleErrorDomain, 1003, true),
  (NSURLErrorDomain, NSURLErrorNotConnectedToInternet, false),
  (NSURLErrorDomain, 1005, false),
])
@MainActor func AppUpdateCheckFailureShowsTheCorrectAdvice(domain: String, code: Int, isLocationError: Bool) {
  let checker = MockUpdateChecker()
  let controller = AppUpdateController(
    infoDictionary: stableUpdateFixtureInfo(),
    bundleIdentifier: "com.harryjin.fleck",
    checkerFactory: { _, _ in checker }
  )

  controller.checkForUpdates()
  checker.finish(SparkleManualUpdateChecker.classify(NSError(domain: domain, code: code)))

  #expect(controller.failurePhase == .checking)
  if isLocationError {
    #expect(controller.state == .invalidInstallLocation)
    #expect(controller.checkFailureDetail == "Move Fleck to your Applications folder, then open it again to check for updates.")
  } else {
    #expect(controller.state == .error("The update could not be completed."))
    #expect(controller.checkFailureDetail == "Check your connection, then try again.")
  }
}

@Test func AppUpdateOfferRejectsResumesWithoutSkippingPreviouslyApprovedInstalls() {
  #expect(ManualUpdateOfferPolicy.rejectionChoice(
    approved: true, userInitiated: true, stage: .notDownloaded
  ) == nil)
  #expect(ManualUpdateOfferPolicy.rejectionChoice(
    approved: false, userInitiated: true, stage: .installing
  ) == .dismiss)
  #expect(ManualUpdateOfferPolicy.rejectionChoice(
    approved: true, userInitiated: true, stage: .downloaded
  ) == .dismiss)
  #expect(ManualUpdateOfferPolicy.rejectionChoice(
    approved: true, userInitiated: false, stage: .notDownloaded
  ) == .dismiss)
}
#endif

@Test func AppUpdateConfigurationRestrictsFeedOwnershipAndURLShape() {
  let invalidURLs = [
    "http://raw.githubusercontent.com/elevatesoft/Fleck/main/appcast.xml",
    "https://raw.githubusercontent.com.evil.invalid/elevatesoft/Fleck/main/appcast.xml",
    "https://attacker@raw.githubusercontent.com/elevatesoft/Fleck/main/appcast.xml",
    "https://raw.githubusercontent.com/elevatesoft/Fleck/main/appcast.xml?token=value",
    "https://raw.githubusercontent.com/elevatesoft/Fleck/main/appcast.xml#fragment",
    "https://raw.githubusercontent.com/elevatesoft/Fleck/main/%61ppcast.xml",
    "https://raw.githubusercontent.com/elevatesoft/Fleck/preview/appcast.xml",
    "https://raw.githubusercontent.com/elevatesoft/fleck/main/appcast.xml",
    "https://raw.githubusercontent.com/exterminatorrat/fleck/main/appcast.xml",
    "https://github.com/elevatesoft/Fleck/raw/main/appcast.xml",
  ]

  for url in invalidURLs {
    var info = stableUpdateFixtureInfo()
    info["SUFeedURL"] = url
    #expect(AppUpdateConfiguration(infoDictionary: info) == nil)
  }

  #expect(AppUpdateConfiguration(infoDictionary: stableUpdateFixtureInfo()) != nil)
}

@Test func AppUpdateIdentityRequiresCanonicalVersionBuildAndBundleIdentity() {
  #expect(currentUpdateIdentity() != nil)
  #expect(AppUpdateBundleVersion.bundleVersion(for: 10_204) == "2.2.3")
  #expect(AppUpdateBundleVersion.buildNumber(for: "2.2.3") == 10_204)
  #expect(AppUpdateBundleVersion.buildNumber(for: "02.2.3") == nil)
  #expect(AppUpdateSemanticVersion("1.6.0-beta.1")! < AppUpdateSemanticVersion("1.6.0-beta.2")!)
  #expect(AppUpdateSemanticVersion("1.6.0")! > AppUpdateSemanticVersion("1.6.0-beta.2")!)
  #expect(AppUpdateSemanticVersion("01.6.0") == nil)
  #expect(AppUpdateSemanticVersion("1.6.0-beta.01") == nil)
  #expect(AppUpdateSemanticVersion("1.6.0+build.1") == nil)

  let mismatchedMapping = AppUpdateCurrentIdentity(
    infoDictionary: buildIdentityInfo(buildNumber: "10", bundleVersion: "2.2.3"),
    bundleIdentifier: "com.harryjin.fleck"
  )
  #expect(mismatchedMapping == nil)

  let wrongBundle = AppUpdateCurrentIdentity(
    infoDictionary: buildIdentityInfo(),
    bundleIdentifier: "com.example.other"
  )
  #expect(wrongBundle == nil)
}

@Test func AppUpdateIdentityRejectsPrivatePreviewAndUnstampedBuilds() {
  let changes: [(String, Any?)] = [
    ("FleckBuildFlavor", "development"),
    ("FleckVersion", "1.5.9-beta.1"),
    ("CFBundleShortVersionString", "1.5.8"),
    ("FleckAppleDictationOnly", "false"),
    ("FleckAppleDictationOnly", nil),
    ("FleckDevelopmentAccess", true),
    ("FleckDevelopmentAccess", nil),
    ("FleckBuildConfiguration", "Debug"),
    ("FleckCandidateStatus", "Candidate"),
    ("FleckBaselineRecordID", "private-registry"),
  ]
  for appleDictationOnly in [true, false] {
    for (key, value) in changes {
      var info = buildIdentityInfo()
      info["FleckAppleDictationOnly"] = appleDictationOnly
      info[key] = value
      #expect(AppUpdateCurrentIdentity(
        infoDictionary: info, bundleIdentifier: "com.harryjin.fleck"
      ) == nil, "\(key)")
    }
  }
}

@Test func AppUpdateIdentityAcceptsBothShippedEditions() {
  for appleDictationOnly in [true, false] {
    var info = buildIdentityInfo()
    info["FleckAppleDictationOnly"] = appleDictationOnly
    #expect(AppUpdateCurrentIdentity(
      infoDictionary: info, bundleIdentifier: "com.harryjin.fleck"
    ) != nil, "Apple Speech only: \(appleDictationOnly)")
  }
}

#if canImport(Sparkle)
@Test @MainActor func AppUpdateControllerHasASparkleCheckerInEveryEdition() throws {
  let factory = try #require(Mirror(reflecting: AppUpdateController()).descendant("checkerFactory"))
  #expect(String(describing: factory) != "nil")
}
#endif

@Test @MainActor func AppUpdateControllerIsInertUntilAnExplicitCheckAndSingleFlight() {
  let checker = MockUpdateChecker()
  var factoryCalls = 0
  let controller = AppUpdateController(
    infoDictionary: stableUpdateFixtureInfo(),
    bundleIdentifier: "com.harryjin.fleck",
    checkerFactory: { _, _ in
      factoryCalls += 1
      return checker
    }
  )

  #expect(controller.state == .idle)
  #expect(controller.canCheckForUpdates)
  #expect(factoryCalls == 0)
  #expect(checker.startCount == 0)

  controller.checkForUpdates()
  #expect(controller.state == .checking)
  #expect(factoryCalls == 1)
  #expect(checker.startCount == 1)
  #expect(!controller.canCheckForUpdates)

  controller.checkForUpdates()
  #expect(factoryCalls == 1)
  #expect(checker.startCount == 1)

  checker.finish(.completed)
  #expect(controller.state == .completed)
  #expect(controller.statusText == "The update completed.")
  #expect(controller.canCheckForUpdates)
}

@Test @MainActor func AppUpdateControllerIgnoresStaleAndRepeatedCallbacks() {
  var checkers: [MockUpdateChecker] = []
  let controller = AppUpdateController(
    infoDictionary: stableUpdateFixtureInfo(),
    bundleIdentifier: "com.harryjin.fleck",
    checkerFactory: { _, _ in
      let checker = MockUpdateChecker()
      checkers.append(checker)
      return checker
    }
  )

  controller.checkForUpdates()
  let firstChecker = checkers[0]
  firstChecker.finish(.current)
  #expect(controller.state == .current)
  #expect(controller.statusText == "No newer compatible release is listed in the signed feed.")

  controller.checkForUpdates()
  #expect(checkers.count == 2)
  firstChecker.emit(.available(AppUpdateInformation(productVersion: "1.6.0", bundleVersion: "2.2.4")) { _ in })
  firstChecker.finish(.error)
  #expect(controller.state == .checking)

  checkers[1].finish(.error)
  #expect(controller.state == .error("The update could not be completed."))
}

@Test @MainActor func AppUpdateReviewRequiresOneAffirmativeChoiceForTheExactOffer() throws {
  let checker = MockUpdateChecker()
  let controller = AppUpdateController(
    infoDictionary: stableUpdateFixtureInfo(), bundleIdentifier: "com.harryjin.fleck",
    checkerFactory: { _, _ in checker }
  )
  let offer = AppUpdateInformation(productVersion: "1.6.0", bundleVersion: "2.2.4")
  var decisions: [Bool] = []
  var relaunchCount = 0
  let owner = UUID()
  let otherWindow = UUID()
  controller.checkForUpdates()
  checker.emit(.available(offer) { decisions.append($0) })
  #expect(try #require(controller.beginReview(owner: owner)) == offer)
  #expect(controller.beginReview(owner: otherWindow) == nil)
  controller.endReview(owner: otherWindow, install: true)
  checker.emit(.downloading(0.1) {})
  checker.emit(.ready { relaunchCount += 1 })
  #expect(decisions.isEmpty)
  #expect(controller.state == .available(offer))

  controller.endReview(owner: owner, install: true)
  controller.endReview(owner: owner, install: true)
  #expect(decisions == [true])
  #expect(checker.startCount == 1)
  #expect(controller.state == .downloading(nil))
  checker.emit(.downloading(0.25) {})
  #expect(controller.state == .downloading(0.25))
  checker.emit(.verifying)
  #expect(controller.state == .verifying)
  checker.emit(.ready { relaunchCount += 1 })
  controller.dismissBanner()
  #expect(controller.bannerDismissed)
  #expect(controller.state == .ready)
  #expect(relaunchCount == 0)
  controller.installAndRelaunch()
  controller.installAndRelaunch()
  #expect(relaunchCount == 1)
  #expect(controller.state == .installing)
}

@Test @MainActor func AppUpdateDeclineCancelAndRetryNeverReuseConsent() {
  let checker = MockUpdateChecker()
  let controller = AppUpdateController(
    infoDictionary: stableUpdateFixtureInfo(), bundleIdentifier: "com.harryjin.fleck",
    checkerFactory: { _, _ in checker }
  )
  let offer = AppUpdateInformation(productVersion: "1.6.0", bundleVersion: "2.2.4")
  let owner = UUID()
  var decisions: [Bool] = []
  var cancellations = 0
  controller.checkForUpdates()
  checker.emit(.available(offer) { decisions.append($0) })
  _ = controller.beginReview(owner: owner)
  controller.endReview(owner: owner, install: false)
  #expect(controller.bannerDismissed)
  #expect(decisions == [false])
  checker.finish(.cancelled)

  controller.checkForUpdates()
  checker.emit(.available(offer) { decisions.append($0) })
  _ = controller.beginReview(owner: owner)
  controller.endReview(owner: owner, install: true)
  checker.emit(.downloading(nil) { cancellations += 1 })
  controller.cancelUpdateDownload()
  checker.emit(.downloading(0.5) { cancellations += 1 })
  controller.cancelUpdateDownload()
  #expect(cancellations == 1)
  checker.finish(.error)
  #expect(controller.failurePhase == .downloading(nil))

  controller.checkForUpdates()
  checker.emit(.available(offer) { decisions.append($0) })
  #expect(controller.failurePhase == nil)
  #expect(!controller.bannerDismissed)
  #expect(decisions == [false, true])
  controller.dismissBanner()
  #expect(decisions == [false, true, false])
}

@Test @MainActor func AppWhatsNewTracksTheInstalledVersionWithoutAnUpdater() throws {
  let suite = "FleckTests.WhatsNew.\(UUID())"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  func launch(_ version: String, hasSummary: Bool = true) -> AppUpdateController {
    AppUpdateController(
      infoDictionary: ["CFBundleShortVersionString": version, "FleckVersion": version],
      bundleIdentifier: "com.harryjin.fleck", checkerFactory: nil,
      releaseNotes: {
        hasSummary ? BundledReleaseNotes(version: $0, title: "Write", bullets: ["Changes"]) : nil
      }, defaults: defaults
    )
  }

  #expect(launch("1.0.0-beta.1").installedNotes == nil)
  #expect(launch("1.0.0").claimWhatsNew() == nil)
  let next = launch("1.1.0")
  #expect(!next.canCheckForUpdates)
  #expect(next.claimWhatsNew()?.version == "1.1.0")
  #expect(next.claimWhatsNew() == nil)
  #expect(next.installedNotes?.version == "1.1.0")
  #expect(launch("1.0.0").claimWhatsNew() == nil)
  #expect(launch("1.1.0").claimWhatsNew() == nil)
  #expect(launch("1.2.0", hasSummary: false).claimWhatsNew() == nil)
  #expect(launch("1.2.0").claimWhatsNew() == nil)
}

@Test func BundledReleaseNotesReadsOnlyTheExactBoundedPlainTextVersion() {
  let data = Data(#"{"version":"1.2.3","title":"The changes","bullets":["One change"]}"#.utf8)
  #expect(BundledReleaseNotes.decode(data, version: "1.2.3")?.bullets == ["One change"])
  #expect(BundledReleaseNotes.decode(data, version: "1.2.4") == nil)
  #expect(BundledReleaseNotes.decode(data + Data(repeating: 32, count: 4096), version: "1.2.3") == nil)
  #expect(BundledReleaseNotes(version: "1.2.3", title: "Title", bullets: ["<a>"]) == nil)
  #expect(BundledReleaseNotes.fullNotesURL(for: "1.2.3")?.absoluteString
    == "https://github.com/elevatesoft/Fleck/releases/tag/v1.2.3")
  #expect(BundledReleaseNotes.fullNotesURL(for: "1.2.3-beta.1") == nil)
}

@Test @MainActor func AppWhatsNewDefersInstalledSummaryUntilNeeded() throws {
  let suite = "FleckTests.DeferredWhatsNew.\(UUID())"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  var loads: [String] = []
  func launch(_ version: String, recordedVersion: String? = nil, missing: Bool = false)
    -> AppUpdateController
  {
    AppUpdateController(
      infoDictionary: ["CFBundleShortVersionString": version, "FleckVersion": recordedVersion ?? version],
      bundleIdentifier: "com.harryjin.fleck", checkerFactory: nil,
      releaseNotes: {
        loads.append($0)
        return missing ? nil : BundledReleaseNotes(version: $0, title: "Write", bullets: ["Changes"])
      }, defaults: defaults
    )
  }

  let first = launch("1.1.0")
  let same = launch("1.1.0")
  let downgrade = launch("1.0.0")
  #expect(first.claimWhatsNew() == nil)
  #expect(same.claimWhatsNew() == nil)
  #expect(downgrade.claimWhatsNew() == nil)
  #expect(launch("1.2.0-beta.1").installedNotes == nil)
  #expect(launch("1.2.0", recordedVersion: "1.3.0").installedNotes == nil)
  #expect(loads.isEmpty)
  #expect(same.installedNotes?.version == "1.1.0")
  #expect(same.installedNotes?.version == "1.1.0")
  #expect(loads == ["1.1.0"])

  let upgrade = launch("1.2.0")
  #expect(loads == ["1.1.0", "1.2.0"])
  #expect(upgrade.hasPendingWhatsNew)
  #expect(upgrade.claimWhatsNew()?.version == "1.2.0")
  #expect(!upgrade.hasPendingWhatsNew)
  #expect(upgrade.claimWhatsNew() == nil)
  #expect(upgrade.installedNotes?.version == "1.2.0")
  #expect(loads == ["1.1.0", "1.2.0"])

  let missing = launch("1.3.0", missing: true)
  #expect(!missing.hasPendingWhatsNew)
  #expect(missing.installedNotes == nil)
  #expect(launch("1.3.0").claimWhatsNew() == nil)
  #expect(loads == ["1.1.0", "1.2.0", "1.3.0"])
}

@Test @MainActor func AppUpdateControllerRejectsInvalidConfigurationOrIdentityWithoutCreatingChecker() {
  var factoryCalls = 0
  var invalidInfo = stableUpdateFixtureInfo()
  invalidInfo.removeValue(forKey: "SUFeedURL")
  let invalidConfiguration = AppUpdateController(
    infoDictionary: invalidInfo,
    bundleIdentifier: "com.harryjin.fleck",
    checkerFactory: { _, _ in
      factoryCalls += 1
      return MockUpdateChecker()
    }
  )

  #expect(!invalidConfiguration.canCheckForUpdates)
  #expect(invalidConfiguration.state == .unavailable("Update checking is unavailable."))
  invalidConfiguration.checkForUpdates()
  #expect(factoryCalls == 0)

  var incompleteIdentity = stableUpdateFixtureInfo()
  incompleteIdentity.removeValue(forKey: "FleckBuildID")
  let invalidIdentity = AppUpdateController(
    infoDictionary: incompleteIdentity,
    bundleIdentifier: "com.harryjin.fleck",
    checkerFactory: { _, _ in
      factoryCalls += 1
      return MockUpdateChecker()
    }
  )
  #expect(!invalidIdentity.canCheckForUpdates)
  invalidIdentity.checkForUpdates()
  #expect(factoryCalls == 0)
}

@Test func AppUpdateCandidatePolicyRequiresAuthenticatedSupportedStableApplicationArchives() throws {
  let current = try #require(currentUpdateIdentity())
  let valid = candidate()
  #expect(valid.fileURL?.absoluteString
    == "https://github.com/elevatesoft/Fleck/releases/download/v1.6.0/Fleck.1.6.0.Build.10205-arm64.zip")
  #expect(
    AppUpdateCandidatePolicy.assess(valid, against: current)
      == .newer(AppUpdateInformation(productVersion: "1.6.0", bundleVersion: "2.2.4"))
  )

  let olderStable = candidate(productVersion: "1.5.0", bundleVersion: "2.2.2")
  #expect(AppUpdateCandidatePolicy.assess(olderStable, against: current) == .notNewer)

  let malformed = [
    candidate(productVersion: "1.6.0-beta.0", bundleVersion: "2.2.4"),
    candidate(productVersion: "1.6.0-beta.2", channel: "stable"),
    candidate(productVersion: "1.6.0-beta.2", bundleVersion: "2.2.3"),
    candidate(productVersion: "1.6.0-beta.1", bundleVersion: "2.2.4"),
    candidate(buildID: "not-a-uuid"),
    candidate(bundleIdentifier: "com.example.other"),
    candidate(buildFlavor: "other"),
    candidate(channel: "beta"),
    candidate(channel: nil),
    candidate(displayVersion: "1.10.0"),
    candidate(fileURL: URL(string: "https://example.invalid/Fleck.zip")),
    candidate(fileURL: URL(string:
      "https://github.com/exterminatorrat/fleck/releases/download/v1.6.0/Fleck.1.6.0.Build.10205-arm64.zip")),
    candidate(fileURL: URL(string:
      "https://github.com/elevatesoft/Fleck/releases/latest/download/Fleck.1.6.0.Build.10205-arm64.zip")),
    candidate(fileURL: URL(string:
      "https://github.com/elevatesoft/Fleck/releases/download/v1.6.1/Fleck.1.6.0.Build.10205-arm64.zip")),
    candidate(fileURL: URL(string:
      "https://github.com/elevatesoft/Fleck/releases/download/v1.6.0/Fleck%201.6.0%20Build%2010205-arm64.zip")),
    candidate(contentLength: 0),
    candidate(enclosureSignature: nil),
    candidate(installationType: "package"),
    candidate(isDeltaUpdate: true),
    candidate(isInformationOnlyUpdate: true),
    candidate(feedSignatureValidated: false),
    candidate(itemFeedSignatureValidated: false),
    candidate(minimumSystemVersion: nil),
    candidate(minimumSystemVersion: "unknown"),
    candidate(minimumSystemVersion: "14.0.0-beta.1"),
  ]
  for item in malformed {
    #expect(AppUpdateCandidatePolicy.assess(item, against: current) == .verificationFailure)
  }

  #expect(
    AppUpdateCandidatePolicy.assess(candidate(supportsCurrentOS: false), against: current)
      == .incompatible
  )
  #expect(
    AppUpdateCandidatePolicy.assess(candidate(supportsArm64: false), against: current)
      == .incompatible
  )
  #expect(
    AppUpdateCandidatePolicy.assess(candidate(hardwareRequirements: ["x86_64"]), against: current)
      == .incompatible
  )
  #expect(
    AppUpdateCandidatePolicy.assess(candidate(hardwareRequirements: []), against: current)
      == .incompatible
  )
}

@Test func AppUpdateCandidatePolicyAcceptsOperatingSystemVersionFormats() throws {
  let current = try #require(currentUpdateIdentity())
  let expected = AppUpdateCandidateAssessment.newer(
    AppUpdateInformation(productVersion: "1.6.0", bundleVersion: "2.2.4")
  )
  for minimumOS in ["13", "13.0", "13.0.0", "14.2.1"] {
    #expect(
      AppUpdateCandidatePolicy.assess(
        candidate(minimumSystemVersion: minimumOS),
        against: current
      ) == expected
    )
  }
  for minimumOS in ["", "13.", "13..0", "13.0.0.1", "013.0", "13.-1", "13.0-beta.1"] {
    #expect(
      AppUpdateCandidatePolicy.assess(
        candidate(minimumSystemVersion: minimumOS),
        against: current
      ) == .verificationFailure
    )
  }
}

@Test func AppUpdateNoUpdateRequiresSupportedAuthenticatedMetadataProvingNoNewerItem() {
  let current = currentUpdateIdentity()!
  let latestStableListed = candidate(productVersion: "1.5.0", bundleVersion: "2.2.2")
  let latestStableAssessment = AppUpdateCandidatePolicy.assess(latestStableListed, against: current)
  #expect(
    AppUpdateNoUpdatePolicy.result(
      reason: .newerThanLatestVersion,
      candidate: latestStableAssessment,
      feedCandidates: [latestStableAssessment]
    ) == .current
  )

  #expect(
    AppUpdateNoUpdatePolicy.result(
      reason: .unknown,
      candidate: latestStableAssessment,
      feedCandidates: [latestStableAssessment]
    ) == .error
  )
  #expect(
    AppUpdateNoUpdatePolicy.result(
      reason: .incompatible,
      candidate: latestStableAssessment,
      feedCandidates: [latestStableAssessment]
    ) == .error
  )
  #expect(
    AppUpdateNoUpdatePolicy.result(
      reason: .latestVersion,
      candidate: nil,
      feedCandidates: []
    ) == .error
  )
  #expect(
    AppUpdateNoUpdatePolicy.result(
      reason: .newerThanLatestVersion,
      candidate: .incompatible,
      feedCandidates: [.incompatible]
    ) == .error
  )
  #expect(
    AppUpdateNoUpdatePolicy.result(
      reason: .latestVersion,
      candidate: .verificationFailure,
      feedCandidates: [.verificationFailure]
    ) == .verificationFailure
  )
  #expect(
    AppUpdateNoUpdatePolicy.result(
      reason: .latestVersion,
      candidate: .newer(AppUpdateInformation(productVersion: "1.6.0", bundleVersion: "2.2.4")),
      feedCandidates: [
        .notNewer,
        .newer(AppUpdateInformation(productVersion: "1.6.0", bundleVersion: "2.2.4")),
      ]
    ) == .error
  )
}

#if canImport(CryptoKit)
@Test func RFC8032PublicFixtureSignatureSanityNotSparkleFeedVerification() throws {
  let publicKeyBytes = try #require(data(hex: fixturePublicKey))
  let signature = try #require(
    data(
      hex: "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"
    )
  )
  let publicKey = try #require(
    try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyBytes)
  )
  let message = Data([0x72])
  #expect(publicKey.isValidSignature(signature, for: message))
  #expect(!publicKey.isValidSignature(signature, for: Data([0x73])))
  var changedSignature = signature
  changedSignature[0] ^= 1
  #expect(!publicKey.isValidSignature(changedSignature, for: message))

  let otherPublicKeyBytes = try #require(
    data(hex: "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
  )
  let otherPublicKey = try #require(
    try? Curve25519.Signing.PublicKey(rawRepresentation: otherPublicKeyBytes)
  )
  #expect(!otherPublicKey.isValidSignature(signature, for: message))
}
#endif
