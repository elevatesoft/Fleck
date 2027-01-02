@preconcurrency import AVFAudio
import CoreAudio
import Foundation
import FleckCore
@preconcurrency import Speech

enum DictationFailure: Error, Equatable {
  case unavailable
  case permissionDenied
  case noSpeech
  case transcriptionFailed
  case saveFailed
  case interrupted
}

extension DictationFailure: LocalizedError {
  var errorDescription: String? {
    switch self {
    case .unavailable:
      "On-device speech recognition is unavailable."
    case .permissionDenied:
      "Microphone or Speech Recognition access is denied."
    case .noSpeech:
      "No speech was detected."
    case .transcriptionFailed:
      "Speech recognition could not transcribe the recording."
    case .saveFailed:
      "The dictation could not be saved."
    case .interrupted:
      "Dictation was interrupted."
    }
  }
}

enum MicrophoneSelection: Equatable, Sendable {
  case automatic
  case selected(uid: String)
  case fallbackToAutomatic(settingsCopy: String)
}

enum AudioBufferTools {
  private final class InputSupply: @unchecked Sendable {
    var wasSupplied = false
  }

  enum BufferError: Error {
    case allocationFailed
    case conversionFailed
  }

  static func copy(_ source: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
    guard let result = AVAudioPCMBuffer(
      pcmFormat: source.format,
      frameCapacity: source.frameLength
    ) else {
      throw BufferError.allocationFailed
    }
    result.frameLength = source.frameLength
    let sourceBuffers = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
    let resultBuffers = UnsafeMutableAudioBufferListPointer(result.mutableAudioBufferList)
    for index in 0..<min(sourceBuffers.count, resultBuffers.count) {
      let byteCount = Int(sourceBuffers[index].mDataByteSize)
      guard let sourceData = sourceBuffers[index].mData,
            let resultData = resultBuffers[index].mData
      else { continue }
      resultData.copyMemory(from: sourceData, byteCount: byteCount)
      resultBuffers[index].mDataByteSize = sourceBuffers[index].mDataByteSize
    }
    return result
  }

  static func normalizedRMS(_ buffer: AVAudioPCMBuffer) -> Float {
    guard buffer.format.commonFormat == .pcmFormatFloat32,
          let channels = buffer.floatChannelData,
          buffer.frameLength > 0
    else { return 0 }
    let channelCount = Int(buffer.format.channelCount)
    let frameCount = Int(buffer.frameLength)
    var squareSum: Float = 0
    for channel in 0..<channelCount {
      for frame in 0..<frameCount {
        let sample = channels[channel][frame]
        squareSum += sample * sample
      }
    }
    let rms = sqrt(squareSum / Float(channelCount * frameCount))
    return min(max(rms, 0), 1)
  }

  static func convert(
    _ source: AVAudioPCMBuffer,
    using converter: AVAudioConverter,
    to outputFormat: AVAudioFormat
  ) throws -> AVAudioPCMBuffer {
    let ratio = outputFormat.sampleRate / source.format.sampleRate
    let capacity = AVAudioFrameCount(ceil(Double(source.frameLength) * ratio)) + 1
    guard let result = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
      throw BufferError.allocationFailed
    }
    let inputSupply = InputSupply()
    var conversionError: NSError?
    let status = converter.convert(to: result, error: &conversionError) { _, inputStatus in
      if inputSupply.wasSupplied {
        inputStatus.pointee = .noDataNow
        return nil
      }
      inputSupply.wasSupplied = true
      inputStatus.pointee = .haveData
      return source
    }
    guard conversionError == nil, status != .error else {
      throw conversionError ?? BufferError.conversionFailed
    }
    return result
  }
}

enum AppleSpeechLocale {
  static func containsEquivalent(_ target: Locale, in installed: [Locale]) -> Bool {
    let target = Locale.Components(identifier: target.identifier).languageComponents
    return installed.contains {
      let candidate = Locale.Components(identifier: $0.identifier).languageComponents
      return candidate.languageCode == target.languageCode
        && candidate.script == target.script
        && candidate.region == target.region
    }
  }
}

enum AppleSpeechAssetStatus: Equatable, Sendable {
  case unsupported
  case supported
  case downloading
  case installed
}

struct AppleSpeechAssetReservation: Sendable {
  let locale: Locale
  let ownsReservation: Bool
}

struct AppleSpeechAssetReadiness: Sendable {
  private let equivalentLocale: @Sendable (Locale) async -> Locale?
  private let reserveLocale: @Sendable (Locale) async throws -> Bool
  private let releaseLocale: @Sendable (Locale) async -> Void

  init(
    equivalentLocale: @escaping @Sendable (Locale) async -> Locale?,
    reserveLocale: @escaping @Sendable (Locale) async throws -> Bool,
    releaseLocale: @escaping @Sendable (Locale) async -> Void
  ) {
    self.equivalentLocale = equivalentLocale
    self.reserveLocale = reserveLocale
    self.releaseLocale = releaseLocale
  }

  @available(macOS 26.0, *)
  static var system: Self {
    Self(
      equivalentLocale: { locale in
        await DictationTranscriber.supportedLocale(equivalentTo: locale)
      },
      reserveLocale: { locale in
        try await AssetInventory.reserve(locale: locale)
      },
      releaseLocale: { locale in
        _ = await AssetInventory.release(reservedLocale: locale)
      }
    )
  }

  func equivalentLocale(for requestedLocale: Locale) async -> Locale? {
    await equivalentLocale(requestedLocale)
  }

  func release(
    _ reservation: AppleSpeechAssetReservation,
    diagnostics: AppleSpeechDiagnostics? = nil
  ) async {
    guard reservation.ownsReservation else { return }
    diagnostics?.record(
      .reservationRelease,
      .begin,
      reservationOwned: true
    )
    await releaseLocale(reservation.locale)
    diagnostics?.record(
      .reservationRelease,
      .success,
      reservationOwned: true
    )
  }

  func reserveAndVerify(
    locale: Locale,
    status: @escaping @Sendable () async -> AppleSpeechAssetStatus,
    shouldContinue: @escaping @Sendable () async -> Bool = { !Task.isCancelled },
    diagnostics: AppleSpeechDiagnostics? = nil
  ) async throws -> AppleSpeechAssetReservation {
    diagnostics?.record(.reservation, .begin)
    guard await shouldContinue() else {
      diagnostics?.record(.reservation, .cancelled)
      throw CancellationError()
    }

    let didReserve: Bool
    do {
      didReserve = try await reserveLocale(locale)
    } catch is CancellationError {
      diagnostics?.record(.reservation, .cancelled)
      throw CancellationError()
    } catch {
      diagnostics?.record(.reservation, .failure, error: error)
      throw DictationFailure.unavailable
    }
    let reservation = AppleSpeechAssetReservation(
      locale: locale,
      ownsReservation: didReserve
    )
    diagnostics?.record(
      .reservation,
      .success,
      reservationOwned: reservation.ownsReservation
    )

    guard await shouldContinue() else {
      diagnostics?.record(.reservation, .cancelled, reservationOwned: reservation.ownsReservation)
      await release(reservation, diagnostics: diagnostics)
      throw CancellationError()
    }
    diagnostics?.record(.reservedStatus, .begin, reservationOwned: reservation.ownsReservation)
    let observedStatus = await status()
    guard observedStatus == .installed else {
      diagnostics?.record(
        .reservedStatus,
        .failure,
        reservationOwned: reservation.ownsReservation,
        assetStatus: observedStatus
      )
      await release(reservation, diagnostics: diagnostics)
      throw DictationFailure.unavailable
    }
    diagnostics?.record(
      .reservedStatus,
      .success,
      reservationOwned: reservation.ownsReservation,
      assetStatus: observedStatus
    )
    guard await shouldContinue() else {
      diagnostics?.record(.reservation, .cancelled, reservationOwned: reservation.ownsReservation)
      await release(reservation, diagnostics: diagnostics)
      throw CancellationError()
    }
    return reservation
  }
}

@available(macOS 26.0, *)
private extension AssetInventory.Status {
  var appleSpeechAssetStatus: AppleSpeechAssetStatus {
    switch self {
    case .unsupported:
      .unsupported
    case .supported:
      .supported
    case .downloading:
      .downloading
    case .installed:
      .installed
    @unknown default:
      .unsupported
    }
  }
}

final class BoundedAudioIngress: @unchecked Sendable {
  let buffers: AsyncThrowingStream<AVAudioPCMBuffer, Error>
  private let continuation: AsyncThrowingStream<AVAudioPCMBuffer, Error>.Continuation
  private let lock = NSLock()
  private var terminated = false

  init(capacity: Int) {
    var continuation: AsyncThrowingStream<AVAudioPCMBuffer, Error>.Continuation?
    buffers = AsyncThrowingStream(bufferingPolicy: .bufferingNewest(capacity)) {
      continuation = $0
    }
    self.continuation = continuation!
  }

  @discardableResult
  func yield(_ buffer: AVAudioPCMBuffer) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard !terminated else { return false }
    switch continuation.yield(buffer) {
    case .enqueued:
      return true
    case .dropped:
      terminated = true
      continuation.finish(throwing: DictationFailure.transcriptionFailed)
      return false
    case .terminated:
      terminated = true
      return false
    @unknown default:
      terminated = true
      continuation.finish(throwing: DictationFailure.transcriptionFailed)
      return false
    }
  }

  func finish() {
    lock.lock()
    defer { lock.unlock() }
    guard !terminated else { return }
    terminated = true
    continuation.finish()
  }

  func fail(_ error: Error) {
    lock.lock()
    defer { lock.unlock() }
    guard !terminated else { return }
    terminated = true
    continuation.finish(throwing: error)
  }
}

enum AppleSpeechAudioPump {
  static func drain(
    _ ingress: BoundedAudioIngress,
    consume: @escaping @Sendable (sending AVAudioPCMBuffer) async -> Void
  ) async throws {
    for try await buffer in ingress.buffers {
      await consume(buffer)
    }
  }
}

final class CoalescingLevelRelay: @unchecked Sendable {
  private let sink: @MainActor (Float) async -> Void
  private let lock = NSLock()
  private var latest: Float?
  private var deliveryPending = false

  init(sink: @escaping @MainActor (Float) async -> Void) {
    self.sink = sink
  }

  func submit(_ level: Float) {
    lock.lock()
    latest = level
    let shouldSchedule = !deliveryPending
    deliveryPending = true
    lock.unlock()

    guard shouldSchedule else { return }
    Task { @MainActor in
      await deliverLatest()
    }
  }

  @MainActor
  private func deliverLatest() async {
    let level = lock.withLock {
      defer { latest = nil }
      return latest
    }

    if let level {
      await sink(level)
    }

    let shouldSchedule = lock.withLock {
      let shouldSchedule = latest != nil
      if !shouldSchedule {
        deliveryPending = false
      }
      return shouldSchedule
    }

    guard shouldSchedule else { return }
    Task { @MainActor in
      await deliverLatest()
    }
  }
}

enum AudioTapIngress {
  static func makeHandler(for ingress: BoundedAudioIngress) -> AVAudioNodeTapBlock {
    { buffer, _ in
      do {
        _ = ingress.yield(try AudioBufferTools.copy(buffer))
      } catch {
        ingress.fail(DictationFailure.transcriptionFailed)
      }
    }
  }

  static func makeHandler(
    for ingress: BoundedAudioIngress,
    diagnostics: AppleSpeechDiagnostics?,
    holdAuthorization: DictationHoldAuthorization? = nil
  ) -> AVAudioNodeTapBlock {
    guard diagnostics != nil || holdAuthorization != nil else { return makeHandler(for: ingress) }
    return { buffer, _ in
      guard holdAuthorization?.isAudioOpen != false else { return }
      diagnostics?.observeTapBuffer(frameLength: buffer.frameLength)
      do {
        _ = ingress.yield(try AudioBufferTools.copy(buffer))
      } catch {
        ingress.fail(DictationFailure.transcriptionFailed)
      }
    }
  }
}

protocol AppleSpeechSession: AnyObject, Sendable {
  func configureHoldAuthorization(_ authorization: DictationHoldAuthorization?) async
  var supportsOnDeviceRecognition: Bool { get async }

  func start(
    provisional: (@MainActor @Sendable (String) -> Void)?,
    level: (@MainActor @Sendable (Float) -> Void)?
  ) async throws
  func finish() async throws -> String?
  func cancel() async
  func releaseResources() async
}

extension AppleSpeechSession {
  func configureHoldAuthorization(_ authorization: DictationHoldAuthorization?) async {}
}

protocol AppleSpeechDiagnosticSession: AppleSpeechSession {
  func configureDiagnostics(_ diagnostics: AppleSpeechDiagnostics) async
}

@MainActor
protocol AppleSpeechInterruptionSource: AnyObject {
  func start(_ handler: @escaping @MainActor @Sendable () -> Void)
  func stop()
}

@MainActor
private final class SystemAppleSpeechInterruptionSource: AppleSpeechInterruptionSource {
  private var token: NSObjectProtocol?

  func start(_ handler: @escaping @MainActor @Sendable () -> Void) {
    stop()
    token = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange,
      object: nil,
      queue: nil
    ) { _ in
      Task { @MainActor in handler() }
    }
  }

  func stop() {
    guard let token else { return }
    NotificationCenter.default.removeObserver(token)
    self.token = nil
  }
}

@MainActor
final class AppleSpeechCapture: SpeechEngine {
  var holdAuthorization: DictationHoldAuthorization?
  private static var diagnosticAttemptOrdinal = 0

  let kind: DictationSpeechEngine = .standard

  private let requestPermission: () async -> DictationPermissionResult
  private let makeSession: () async throws -> any AppleSpeechSession
  private let interruptions: any AppleSpeechInterruptionSource
  private let liveFeedbackEnabled: Bool
  private let diagnosticsEnabled: Bool
  private let diagnosticSink: @Sendable (AppleSpeechDiagnosticReceipt) -> Void
  private var session: (any AppleSpeechSession)?
  private var diagnostics: AppleSpeechDiagnostics?
  private var terminalFailure: DictationFailure?
  private var terminalCommandIssued = false
  private var interruptionObservationActive = false

  init(
    requestPermission: @escaping () async -> DictationPermissionResult,
    makeSession: @escaping () async throws -> any AppleSpeechSession,
    interruptions: any AppleSpeechInterruptionSource = SystemAppleSpeechInterruptionSource(),
    liveFeedbackEnabled: Bool = true,
    diagnosticsEnabled: Bool = false,
    diagnosticSink: @escaping @Sendable (AppleSpeechDiagnosticReceipt) -> Void =
      AppleSpeechDiagnostics.log
  ) {
    self.requestPermission = requestPermission
    self.makeSession = makeSession
    self.interruptions = interruptions
    self.liveFeedbackEnabled = liveFeedbackEnabled
    self.diagnosticsEnabled = diagnosticsEnabled
    self.diagnosticSink = diagnosticSink
  }

  convenience init(
    microphoneUID: String? = nil,
    permissions: DictationPermissionController = .init(),
    microphoneSelectionChanged: @escaping @MainActor (MicrophoneSelection) -> Void = { _ in },
    liveFeedbackEnabled: Bool = true,
    diagnosticsEnabled: Bool? = nil
  ) {
    self.init(
      requestPermission: {
        await permissions.requestAccess(after: .toolbarMicrophone)
      },
      makeSession: {
        if #available(macOS 26.0, *) {
          return ModernAppleSpeechSession(
            microphoneUID: microphoneUID,
            microphoneSelectionChanged: microphoneSelectionChanged
          )
        }
        return LegacyAppleSpeechSession(
          microphoneUID: microphoneUID,
          microphoneSelectionChanged: microphoneSelectionChanged
        )
      },
      interruptions: SystemAppleSpeechInterruptionSource(),
      liveFeedbackEnabled: liveFeedbackEnabled,
      diagnosticsEnabled: diagnosticsEnabled ?? AppleSpeechDiagnostics.isEnabledInEnvironment
    )
  }

  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws {
    guard session == nil else { throw DictationFailure.unavailable }
    let attemptDiagnostics: AppleSpeechDiagnostics?
    if diagnosticsEnabled {
      Self.diagnosticAttemptOrdinal =
        Self.diagnosticAttemptOrdinal == .max
        ? 0
        : Self.diagnosticAttemptOrdinal + 1
      attemptDiagnostics = AppleSpeechDiagnostics(
        attempt: Self.diagnosticAttemptOrdinal,
        sink: diagnosticSink
      )
    } else {
      attemptDiagnostics = nil
    }
    attemptDiagnostics?.record(.permission, .begin)
    guard case .granted = await requestPermission() else {
      attemptDiagnostics?.record(.permission, .failure)
      exportDiagnostics(attemptDiagnostics)
      throw DictationFailure.permissionDenied
    }
    attemptDiagnostics?.record(.permission, .success)
    #if FLECK_APPLE_DICTATION_ONLY
    try Task.checkCancellation()
    #else
    if holdAuthorization != nil { try Task.checkCancellation() }
    #endif
    attemptDiagnostics?.record(.sessionConstruction, .begin)
    let session: any AppleSpeechSession
    do {
      session = try await makeSession()
    } catch {
      attemptDiagnostics?.recordFailure(.sessionConstruction, error: error)
      exportDiagnostics(attemptDiagnostics)
      throw error
    }
    attemptDiagnostics?.record(.sessionConstruction, .success)
    if let holdAuthorization {
      await session.configureHoldAuthorization(holdAuthorization)
    }
    if let attemptDiagnostics,
      let diagnosticSession = session as? any AppleSpeechDiagnosticSession
    {
      await diagnosticSession.configureDiagnostics(attemptDiagnostics)
    }
    attemptDiagnostics?.record(.deviceSupport, .begin)
    guard await session.supportsOnDeviceRecognition else {
      attemptDiagnostics?.record(.deviceSupport, .failure)
      attemptDiagnostics?.record(.release, .begin)
      await session.releaseResources()
      attemptDiagnostics?.record(.release, .success)
      exportDiagnostics(attemptDiagnostics)
      throw DictationFailure.unavailable
    }
    attemptDiagnostics?.record(.deviceSupport, .success)
    self.session = session
    diagnostics = attemptDiagnostics
    terminalFailure = nil
    terminalCommandIssued = false
    do {
      #if FLECK_APPLE_DICTATION_ONLY
      try Task.checkCancellation()
      #else
      if holdAuthorization != nil { try Task.checkCancellation() }
      #endif
      try await session.start(
        provisional: liveFeedbackEnabled ? provisional : nil,
        level: liveFeedbackEnabled ? level : nil
      )
      guard self.session === session, !terminalCommandIssued else {
        throw CancellationError()
      }
      interruptionObservationActive = true
      interruptions.start { [weak self] in
        Task { @MainActor [weak self] in
          await self?.interrupt()
        }
      }
    } catch {
      if error is CancellationError {
        attemptDiagnostics?.record(.cancel, .cancelled)
      }
      await release(session, diagnostics: attemptDiagnostics)
      exportDiagnostics(attemptDiagnostics)
      throw error
    }
  }

  func finish() async throws -> String? {
    if let terminalFailure { throw terminalFailure }
    guard let session else { throw DictationFailure.unavailable }
    let attemptDiagnostics = diagnostics
    attemptDiagnostics?.record(.finish, .begin)
    terminalCommandIssued = true
    do {
      let text = try await session.finish()
      attemptDiagnostics?.record(.finish, .success)
      await release(session, diagnostics: attemptDiagnostics)
      if let terminalFailure { throw terminalFailure }
      exportDiagnostics(attemptDiagnostics)
      return text?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    } catch {
      attemptDiagnostics?.recordFailure(.finish, error: error)
      await release(session, diagnostics: attemptDiagnostics)
      exportDiagnostics(attemptDiagnostics)
      throw terminalFailure ?? error
    }
  }

  func cancel() async {
    guard let session else { return }
    let attemptDiagnostics = diagnostics
    if !terminalCommandIssued {
      terminalCommandIssued = true
      attemptDiagnostics?.record(.cancel, .begin)
      await session.cancel()
      attemptDiagnostics?.record(.cancel, .success)
    }
    await release(session, diagnostics: attemptDiagnostics)
    exportDiagnostics(attemptDiagnostics)
  }

  func releaseResources() async {
    guard let session else { return }
    let attemptDiagnostics = diagnostics
    if !terminalCommandIssued {
      terminalCommandIssued = true
      attemptDiagnostics?.record(.cancel, .begin)
      await session.cancel()
      attemptDiagnostics?.record(.cancel, .success)
    }
    await release(session, diagnostics: attemptDiagnostics)
    exportDiagnostics(attemptDiagnostics)
  }

  private func interrupt() async {
    guard terminalFailure == nil, let session else { return }
    let attemptDiagnostics = diagnostics
    terminalFailure = .interrupted
    attemptDiagnostics?.record(.cancel, .begin)
    if !terminalCommandIssued {
      terminalCommandIssued = true
    }
    await session.cancel()
    attemptDiagnostics?.record(.cancel, .success)
    await release(session, diagnostics: attemptDiagnostics)
    exportDiagnostics(attemptDiagnostics)
  }

  private func release(
    _ candidate: any AppleSpeechSession,
    diagnostics: AppleSpeechDiagnostics?
  ) async {
    guard let session, session === candidate else { return }
    diagnostics?.record(.release, .begin)
    stopInterruptionObservation()
    await candidate.releaseResources()
    diagnostics?.record(.release, .success)
    guard self.session === candidate else { return }
    self.session = nil
  }

  private func exportDiagnostics(_ expected: AppleSpeechDiagnostics?) {
    expected?.export()
    guard let expected, self.diagnostics === expected else { return }
    self.diagnostics = nil
  }

  private func stopInterruptionObservation() {
    guard interruptionObservationActive else { return }
    interruptionObservationActive = false
    interruptions.stop()
  }
}

private extension String {
  var nilIfEmpty: String? { isEmpty ? nil : self }
}

enum CoreAudioMicrophone {
  /// The saved microphone to record from, or no input when the Mac's own should be used.
  static func select(
    savedUID: String?,
    open: (String) -> (any ChosenMicrophoneInput)?
  ) -> (selection: MicrophoneSelection, input: (any ChosenMicrophoneInput)?) {
    guard let savedUID else { return (.automatic, nil) }
    guard let input = open(savedUID) else {
      return (
        .fallbackToAutomatic(
          settingsCopy: "The saved microphone is unavailable. Using Automatic."
        ),
        nil
      )
    }
    return (.selected(uid: savedUID), input)
  }

  @Sendable static func open(uid: String) -> (any ChosenMicrophoneInput)? {
    guard let deviceID = deviceID(for: uid), hasInputChannels(deviceID) else { return nil }
    return CoreAudioMicrophoneInput(deviceID: deviceID)
  }

  /// Ends the dictation the way sleep does, so what was already said is kept.
  @Sendable static func reportLost() {
    NotificationCenter.default.post(name: .fleckDictationAudioInputInterrupted, object: nil)
  }

  static let changeAddresses = [
    AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyDeviceIsAlive,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    ),
    AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyNominalSampleRate,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    ),
  ]

  static func isAlive(_ id: AudioDeviceID) -> Bool {
    var address = changeAddresses[0]
    var alive: UInt32 = 0
    var byteCount = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(id, &address, 0, nil, &byteCount, &alive) == noErr
      && alive != 0
  }

  static func sampleRate(of id: AudioDeviceID) -> Double? {
    var address = changeAddresses[1]
    var sampleRate: Double = 0
    var byteCount = UInt32(MemoryLayout<Double>.size)
    guard AudioObjectGetPropertyData(id, &address, 0, nil, &byteCount, &sampleRate) == noErr,
      sampleRate > 0
    else { return nil }
    return sampleRate
  }

  private static func deviceID(for uid: String) -> AudioDeviceID? {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain
    )
    var deviceUID = uid as CFString
    var deviceID = AudioDeviceID(kAudioObjectUnknown)
    var byteCount = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = withUnsafePointer(to: &deviceUID) { deviceUIDPointer in
      AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject),
        &address,
        UInt32(MemoryLayout<CFString>.size),
        deviceUIDPointer,
        &byteCount,
        &deviceID
      )
    }
    guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
    return deviceID
  }

  private static func hasInputChannels(_ id: AudioDeviceID) -> Bool {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyStreamConfiguration,
      mScope: kAudioDevicePropertyScopeInput,
      mElement: kAudioObjectPropertyElementMain
    )
    var byteCount: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &byteCount) == noErr else {
      return false
    }
    let raw = UnsafeMutableRawPointer.allocate(
      byteCount: Int(byteCount),
      alignment: MemoryLayout<AudioBufferList>.alignment
    )
    defer { raw.deallocate() }
    guard AudioObjectGetPropertyData(id, &address, 0, nil, &byteCount, raw) == noErr else {
      return false
    }
    let buffers = UnsafeMutableAudioBufferListPointer(
      raw.assumingMemoryBound(to: AudioBufferList.self)
    )
    return buffers.contains { $0.mNumberChannels > 0 }
  }
}

actor LegacyAppleSpeechSession: AppleSpeechSession {
  private var holdAuthorization: DictationHoldAuthorization?

  func configureHoldAuthorization(_ authorization: DictationHoldAuthorization?) async {
    holdAuthorization = authorization
  }

  private let makeAudioEngine: @Sendable () -> AVAudioEngine
  private let makeRecognizer: @Sendable () -> SFSpeechRecognizer?
  private let microphoneUID: String?
  private let microphoneSelectionChanged: @MainActor (MicrophoneSelection) -> Void
  private let openMicrophone: @Sendable (String) -> (any ChosenMicrophoneInput)?
  private let microphoneLost: @Sendable () -> Void
  private var chosenMicrophone: (any ChosenMicrophoneInput)?
  private var recognizer: SFSpeechRecognizer?
  private var audioEngine: AVAudioEngine?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var recognitionTask: SFSpeechRecognitionTask?
  private var ingress: BoundedAudioIngress?
  private var ingressWorker: Task<Void, Never>?
  private var provisional: (@MainActor @Sendable (String) -> Void)?
  private var terminal: Result<String?, Error>?
  private var finishContinuation: CheckedContinuation<String?, Error>?
  private var tapInstalled = false
  private var didEndAudio = false
  private var didCancelRecognition = false
  private var terminationRequested = false

  var supportsOnDeviceRecognition: Bool {
    prepareFrameworkObjects()
    return recognizer?.supportsOnDeviceRecognition == true
  }

  init(
    microphoneUID: String?,
    microphoneSelectionChanged: @escaping @MainActor (MicrophoneSelection) -> Void,
    makeAudioEngine: @escaping @Sendable () -> AVAudioEngine = { AVAudioEngine() },
    makeRecognizer: @escaping @Sendable () -> SFSpeechRecognizer? = {
      SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    },
    openMicrophone: @escaping @Sendable (String) -> (any ChosenMicrophoneInput)? =
      CoreAudioMicrophone.open,
    microphoneLost: @escaping @Sendable () -> Void = CoreAudioMicrophone.reportLost
  ) {
    self.openMicrophone = openMicrophone
    self.microphoneLost = microphoneLost
    self.makeAudioEngine = makeAudioEngine
    self.makeRecognizer = makeRecognizer
    self.microphoneUID = microphoneUID
    self.microphoneSelectionChanged = microphoneSelectionChanged
  }

  func start(
    provisional: (@MainActor @Sendable (String) -> Void)?,
    level: (@MainActor @Sendable (Float) -> Void)?
  ) async throws {
    guard !terminationRequested else { throw CancellationError() }
    prepareFrameworkObjects()
    guard let audioEngine, let recognizer, recognizer.supportsOnDeviceRecognition else {
      throw DictationFailure.unavailable
    }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.requiresOnDeviceRecognition = true
    let reportsPartialResults = provisional != nil
    request.shouldReportPartialResults = reportsPartialResults
    request.taskHint = .dictation
    self.request = request
    self.provisional = provisional
    let levelRelay = level.map { CoalescingLevelRelay(sink: $0) }
    terminal = nil
    didEndAudio = false
    didCancelRecognition = false

    let microphone = CoreAudioMicrophone.select(savedUID: microphoneUID, open: openMicrophone)
    chosenMicrophone = microphone.input
    await microphoneSelectionChanged(microphone.selection)
    guard !terminationRequested else { throw CancellationError() }
    let ingress = BoundedAudioIngress(capacity: holdAuthorization == nil ? 8 : 64)
    self.ingress = ingress
    ingressWorker = Task { [weak self, holdAuthorization] in
      if let holdAuthorization {
        guard await holdAuthorization.waitForAcceptance() else { return }
      }
      do {
        try await AppleSpeechAudioPump.drain(ingress) { [weak self] buffer in
          await self?.consume(buffer, levelRelay: levelRelay)
        }
      } catch {
        await self?.resolve(.failure(error))
      }
    }
    let tap = AudioTapIngress.makeHandler(
      for: ingress, diagnostics: nil, holdAuthorization: holdAuthorization
    )
    if chosenMicrophone == nil { try installTap(tap, on: audioEngine) }
    startRecognition(recognizer, request: request)
    do {
      if let chosenMicrophone {
        do {
          try chosenMicrophone.start(tap: tap, lost: microphoneLost)
        } catch {
          self.chosenMicrophone = nil
          try installTap(tap, on: audioEngine)
        }
      }
      if chosenMicrophone == nil {
        audioEngine.prepare()
        try audioEngine.start()
      }
    } catch {
      stopAudio()
      holdAuthorization?.cancel()
      ingress.finish()
      await ingressWorker?.value
      cancelRecognitionOnce()
      recognitionTask = nil
      self.request = nil
      throw error
    }
  }

  private func installTap(
    _ tap: @escaping AVAudioNodeTapBlock, on audioEngine: AVAudioEngine
  ) throws {
    let inputNode = audioEngine.inputNode
    let format = inputNode.inputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      throw DictationFailure.unavailable
    }
    inputNode.installTap(onBus: 0, bufferSize: 1_024, format: format, block: tap)
    tapInstalled = true
  }

  func finish() async throws -> String? {
    stopAudio()
    ingress?.finish()
    await ingressWorker?.value
    endAudioOnce()
    if let terminal {
      return try terminal.get()
    }
    return try await withCheckedThrowingContinuation { continuation in
      finishContinuation = continuation
    }
  }

  func replay(_ samples: [Float], sampleRate: Int) async throws -> String? {
    try Task.checkCancellation()
    guard !terminationRequested, SFSpeechRecognizer.authorizationStatus() == .authorized,
      let recognizer = makeRecognizer(), recognizer.isAvailable,
      recognizer.supportsOnDeviceRecognition,
      let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate),
        channels: 1, interleaved: false
      )
    else { throw DictationFailure.unavailable }

    self.recognizer = recognizer
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.requiresOnDeviceRecognition = true
    request.shouldReportPartialResults = false
    request.taskHint = .dictation
    self.request = request
    startRecognition(recognizer, request: request)
    for lower in stride(from: 0, to: samples.count, by: sampleRate) {
      try Task.checkCancellation()
      guard !terminationRequested else { throw CancellationError() }
      let count = min(sampleRate, samples.count - lower)
      guard let buffer = AVAudioPCMBuffer(
        pcmFormat: format, frameCapacity: AVAudioFrameCount(count)
      ), let channel = buffer.floatChannelData?[0]
      else { throw DictationFailure.transcriptionFailed }
      buffer.frameLength = AVAudioFrameCount(count)
      samples.withUnsafeBufferPointer { samples in
        if let source = samples.baseAddress {
          channel.update(from: source.advanced(by: lower), count: count)
        }
      }
      request.append(buffer)
    }
    return try await finish()
  }

  static func canReplayOnDevice(
    makeRecognizer: () -> SFSpeechRecognizer? = {
      SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }
  ) -> Bool {
    guard SFSpeechRecognizer.authorizationStatus() == .authorized,
      let recognizer = makeRecognizer()
    else { return false }
    return recognizer.isAvailable && recognizer.supportsOnDeviceRecognition
  }

  static func replayAuthorized(_ samples: [Float], sampleRate: Int) async throws -> String? {
    let session = LegacyAppleSpeechSession(microphoneUID: nil, microphoneSelectionChanged: { _ in })
    do {
      let text = try await withTaskCancellationHandler {
        try await session.replay(samples, sampleRate: sampleRate)
      } onCancel: {
        Task { await session.cancel() }
      }
      await session.releaseResources()
      try Task.checkCancellation()
      return text
    } catch {
      await session.releaseResources()
      throw error
    }
  }

  private func startRecognition(
    _ recognizer: SFSpeechRecognizer,
    request: SFSpeechAudioBufferRecognitionRequest
  ) {
    let reportsPartialResults = request.shouldReportPartialResults
    recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
      let isFinal = result?.isFinal == true
      let text = isFinal || reportsPartialResults ? result?.bestTranscription.formattedString : nil
      let errorCode = (error as NSError?)?.code
      guard text != nil || errorCode != nil else { return }
      Task { [weak self] in
        await self?.receive(text: text, isFinal: isFinal, errorCode: errorCode)
      }
    }
  }

  func cancel() async {
    terminationRequested = true
    holdAuthorization?.cancel()
    stopAudio()
    ingress?.finish()
    await ingressWorker?.value
    cancelRecognitionOnce()
    resolve(.success(nil))
  }

  func releaseResources() async {
    terminationRequested = true
    holdAuthorization?.cancel()
    stopAudio()
    ingress?.finish()
    await ingressWorker?.value
    if terminal == nil {
      cancelRecognitionOnce()
      resolve(.success(nil))
    }
    recognitionTask = nil
    request = nil
    recognizer = nil
    audioEngine = nil
    ingress = nil
    ingressWorker = nil
    provisional = nil
  }

  private func receive(text: String?, isFinal: Bool, errorCode: Int?) async {
    if let text {
      if isFinal {
        resolve(.success(text))
      } else {
        await provisional?(text)
      }
    }
    if let errorCode {
      if errorCode == 1_110 {
        resolve(.success(nil))
      } else {
        resolve(.failure(DictationFailure.transcriptionFailed))
      }
    }
  }

  private func consume(
    _ buffer: sending AVAudioPCMBuffer,
    levelRelay: CoalescingLevelRelay?
  ) {
    request?.append(buffer)
    if let levelRelay {
      levelRelay.submit(AudioBufferTools.normalizedRMS(buffer))
    }
  }

  private func resolve(_ result: Result<String?, Error>) {
    guard terminal == nil else { return }
    terminal = result
    stopAudio()
    if let finishContinuation {
      self.finishContinuation = nil
      finishContinuation.resume(with: result)
    }
  }

  private func stopAudio() {
    chosenMicrophone?.stop()
    chosenMicrophone = nil
    guard let audioEngine else { return }
    if tapInstalled {
      audioEngine.inputNode.removeTap(onBus: 0)
      tapInstalled = false
    }
    if audioEngine.isRunning {
      audioEngine.stop()
    }
  }

  private func endAudioOnce() {
    guard !didEndAudio else { return }
    didEndAudio = true
    request?.endAudio()
  }

  private func cancelRecognitionOnce() {
    guard !didCancelRecognition else { return }
    didCancelRecognition = true
    recognitionTask?.cancel()
  }

  private func prepareFrameworkObjects() {
    guard !terminationRequested, audioEngine == nil else { return }
    audioEngine = makeAudioEngine()
    recognizer = makeRecognizer()
  }
}

@available(macOS 26.0, *)
private struct ModernAnalyzerInputSequence: AsyncSequence, @unchecked Sendable {
  typealias Element = AnalyzerInput

  struct AsyncIterator: AsyncIteratorProtocol {
    var buffers: AsyncThrowingStream<AVAudioPCMBuffer, Error>.Iterator
    let convert: @Sendable (AVAudioPCMBuffer) async throws -> AnalyzerInput

    mutating func next() async throws -> AnalyzerInput? {
      guard let buffer = try await buffers.next() else { return nil }
      return try await convert(buffer)
    }
  }

  let buffers: AsyncThrowingStream<AVAudioPCMBuffer, Error>
  let convert: @Sendable (AVAudioPCMBuffer) async throws -> AnalyzerInput

  func makeAsyncIterator() -> AsyncIterator {
    .init(buffers: buffers.makeAsyncIterator(), convert: convert)
  }
}

@available(macOS 26.0, *)
private actor ModernAppleSpeechSession: AppleSpeechDiagnosticSession {
  private var holdAuthorization: DictationHoldAuthorization?
  private var holdReleaseTask: Task<Void, Never>?

  func configureHoldAuthorization(_ authorization: DictationHoldAuthorization?) async {
    holdAuthorization = authorization
  }

  private let locale = Locale(identifier: "en-US")
  private let microphoneUID: String?
  private let microphoneSelectionChanged: @MainActor (MicrophoneSelection) -> Void
  private let assetReadiness: AppleSpeechAssetReadiness
  private var chosenMicrophone: (any ChosenMicrophoneInput)?
  private var diagnostics: AppleSpeechDiagnostics?
  private var audioEngine: AVAudioEngine?
  private var analyzer: SpeechAnalyzer?
  private var converter: AVAudioConverter?
  private var analyzerFormat: AVAudioFormat?
  private var ownedReservation: AppleSpeechAssetReservation?
  private var ingress: BoundedAudioIngress?
  private var analysisTask: Task<Void, Never>?
  private var resultsTask: Task<Void, Never>?
  private var provisional: (@MainActor @Sendable (String) -> Void)?
  private var levelRelay: CoalescingLevelRelay?
  private var transcript = AppleSpeechTranscriptAssembler()
  private var terminalError: Error?
  private var tapInstalled = false
  private var didBeginFirstInputBuffer = false
  private var didRecordInputBufferOutcome = false
  private var didFinalize = false
  private var didCancelAnalyzer = false
  private var didRecordFirstConversion = false
  private var terminationRequested = false

  var supportsOnDeviceRecognition: Bool { true }

  init(
    microphoneUID: String?,
    microphoneSelectionChanged: @escaping @MainActor (MicrophoneSelection) -> Void,
    assetReadiness: AppleSpeechAssetReadiness = .system
  ) {
    self.microphoneUID = microphoneUID
    self.microphoneSelectionChanged = microphoneSelectionChanged
    self.assetReadiness = assetReadiness
  }

  func configureDiagnostics(_ diagnostics: AppleSpeechDiagnostics) {
    self.diagnostics = diagnostics
  }

  func start(
    provisional: (@MainActor @Sendable (String) -> Void)?,
    level: (@MainActor @Sendable (Float) -> Void)?
  ) async throws {
    guard !terminationRequested else { throw CancellationError() }
    let audioEngine = AVAudioEngine()
    self.audioEngine = audioEngine

    diagnostics?.record(.supportedLocale, .begin)
    guard let transcriberLocale = await assetReadiness.equivalentLocale(for: locale) else {
      diagnostics?.record(.supportedLocale, .failure)
      throw DictationFailure.unavailable
    }
    diagnostics?.record(.supportedLocale, .success)
    guard canContinue() else { throw CancellationError() }

    let microphone = CoreAudioMicrophone.select(
      savedUID: microphoneUID, open: CoreAudioMicrophone.open
    )
    chosenMicrophone = microphone.input
    await microphoneSelectionChanged(microphone.selection)
    guard canContinue() else { throw CancellationError() }
    diagnostics?.record(.inputFormat, .begin)
    let naturalFormat = microphone.input?.format ?? audioEngine.inputNode.inputFormat(forBus: 0)
    diagnostics?.record(.inputFormat, .success, format: AppleSpeechDiagnosticFormat(naturalFormat))
    let ingress = BoundedAudioIngress(capacity: holdAuthorization == nil ? 8 : 128)
    self.ingress = ingress
    if let holdAuthorization, holdAuthorization.isAudioOpen {
      try startAudio(audioEngine, format: naturalFormat, ingress: ingress)
      holdReleaseTask = Task { [weak self] in
        guard await holdAuthorization.waitForAudioStop() else { return }
        await self?.stopShortcutAudio()
      }
    } else if holdAuthorization != nil {
      ingress.finish()
    }
    let transcriber = DictationTranscriber(
      locale: transcriberLocale,
      preset: .progressiveShortDictation
    )
    let modules: [any SpeechModule] = [transcriber]

    let reservation = try await assetReadiness.reserveAndVerify(
      locale: transcriberLocale,
      status: {
        await AssetInventory.status(forModules: modules).appleSpeechAssetStatus
      },
      shouldContinue: { [weak self] in
        guard let self else { return false }
        return await self.canContinue()
      },
      diagnostics: diagnostics
    )

    if reservation.ownsReservation {
      self.ownedReservation = reservation
    }
    guard canContinue() else {
      await releaseOwnedReservation()
      throw CancellationError()
    }

    diagnostics?.record(.bestFormat, .begin, format: AppleSpeechDiagnosticFormat(naturalFormat))
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(
      compatibleWith: modules,
      considering: naturalFormat
    ) else {
      diagnostics?.record(.bestFormat, .failure)
      throw DictationFailure.unavailable
    }
    diagnostics?.record(.bestFormat, .success, format: AppleSpeechDiagnosticFormat(format))
    guard canContinue() else { throw CancellationError() }

    let analyzer = SpeechAnalyzer(
      modules: modules,
      options: .init(priority: .userInitiated, modelRetention: .whileInUse)
    )
    self.analyzer = analyzer
    guard canContinue() else {
      await cancelAnalyzerOnce()
      throw CancellationError()
    }
    diagnostics?.record(.analyzerPrepare, .begin, format: AppleSpeechDiagnosticFormat(format))
    do {
      try await analyzer.prepareToAnalyze(in: format)
    } catch {
      diagnostics?.recordFailure(.analyzerPrepare, error: error)
      throw error
    }
    diagnostics?.record(.analyzerPrepare, .success, format: AppleSpeechDiagnosticFormat(format))
    guard canContinue() else {
      await cancelAnalyzerOnce()
      throw CancellationError()
    }

    diagnostics?.record(.converter, .begin, format: AppleSpeechDiagnosticFormat(format))
    guard let converter = AVAudioConverter(from: naturalFormat, to: format) else {
      diagnostics?.record(.converter, .failure)
      throw DictationFailure.unavailable
    }
    diagnostics?.record(.converter, .success, format: AppleSpeechDiagnosticFormat(format))
    let levelRelay = level.map { CoalescingLevelRelay(sink: $0) }
    self.converter = converter
    analyzerFormat = format
    self.ingress = ingress
    self.provisional = provisional
    self.levelRelay = levelRelay
    transcript = AppleSpeechTranscriptAssembler()
    terminalError = nil
    let diagnostics = diagnostics
    let convert: @Sendable (AVAudioPCMBuffer) async throws -> AnalyzerInput
    if let diagnostics {
      convert = { [weak self, diagnostics] buffer in
        guard let self else { throw CancellationError() }
        return try await self.diagnosticAnalyzerInput(for: buffer, diagnostics: diagnostics)
      }
    } else {
      convert = { [weak self] buffer in
        guard let self else { throw CancellationError() }
        return try await self.analyzerInput(for: buffer)
      }
    }
    let inputs = ModernAnalyzerInputSequence(buffers: ingress.buffers, convert: convert)

    analysisTask = Task { [weak self, diagnostics, holdAuthorization] in
      if let holdAuthorization {
        guard await holdAuthorization.waitForAcceptance() else { return }
      }
      diagnostics?.record(.analyzerStart, .begin)
      do {
        try await analyzer.start(inputSequence: inputs)
        diagnostics?.record(.analyzerStart, .success)
      } catch {
        diagnostics?.recordFailure(.analyzerStart, error: error)
        await self?.fail(error)
      }
    }
    let reportsPartialResults = provisional != nil
    resultsTask = Task { [weak self, diagnostics] in
      diagnostics?.record(.resultsTermination, .begin)
      do {
        for try await result in transcriber.results {
          let isFinal = result.isFinal
          guard isFinal || reportsPartialResults else { continue }
          let text = String(result.text.characters)
          await self?.receive(text: text, isFinal: isFinal)
        }
        diagnostics?.record(.resultsTermination, .success)
      } catch {
        diagnostics?.recordFailure(.resultsTermination, error: error)
        await self?.fail(error)
      }
    }

    if holdAuthorization == nil {
      do {
        try startAudio(audioEngine, format: naturalFormat, ingress: ingress)
      } catch {
        await analysisTask?.value
        await cancelAnalyzerOnce()
        throw error
      }
    }
  }

  private func startAudio(
    _ audioEngine: AVAudioEngine,
    format: AVAudioFormat,
    ingress: BoundedAudioIngress
  ) throws {
    diagnostics?.record(.tapInstallation, .begin, format: AppleSpeechDiagnosticFormat(format))
    let tap = AudioTapIngress.makeHandler(
      for: ingress, diagnostics: diagnostics, holdAuthorization: holdAuthorization
    )
    if chosenMicrophone == nil { try installTap(tap, on: audioEngine, format: format) }
    diagnostics?.record(.tapInstallation, .success)
    if let diagnostics {
      diagnostics.record(.firstInputBuffer, .begin)
      didBeginFirstInputBuffer = true
    }
    if let chosenMicrophone {
      diagnostics?.record(.engineStart, .begin)
      do {
        try chosenMicrophone.start(tap: tap, lost: CoreAudioMicrophone.reportLost)
        diagnostics?.record(.engineStart, .success)
        return
      } catch {
        diagnostics?.recordFailure(.engineStart, error: error)
        self.chosenMicrophone = nil
        try installTap(tap, on: audioEngine, format: audioEngine.inputNode.inputFormat(forBus: 0))
      }
    }
    diagnostics?.record(.enginePrepare, .begin)
    audioEngine.prepare()
    diagnostics?.record(.enginePrepare, .success)
    diagnostics?.record(.engineStart, .begin)
    do {
      try audioEngine.start()
    } catch {
      diagnostics?.recordFailure(.engineStart, error: error)
      stopShortcutAudio()
      throw error
    }
    diagnostics?.record(.engineStart, .success)
  }

  private func installTap(
    _ tap: @escaping AVAudioNodeTapBlock, on audioEngine: AVAudioEngine, format: AVAudioFormat
  ) throws {
    guard format.sampleRate > 0, format.channelCount > 0 else {
      stopShortcutAudio()
      throw DictationFailure.unavailable
    }
    audioEngine.inputNode.installTap(onBus: 0, bufferSize: 1_024, format: format, block: tap)
    tapInstalled = true
  }

  private func stopShortcutAudio() {
    holdReleaseTask?.cancel()
    holdReleaseTask = nil
    stopAudio()
    ingress?.finish()
  }

  func finish() async throws -> String? {
    stopShortcutAudio()
    await analysisTask?.value
    if let terminalError {
      await cancelAnalyzerOnce()
      resultsTask?.cancel()
      await resultsTask?.value
      throw terminalError
    }
    do {
      try await finalizeAnalyzerOnce()
    } catch {
      terminalError = error
      await cancelAnalyzerOnce()
      resultsTask?.cancel()
      await resultsTask?.value
      throw error
    }
    await resultsTask?.value
    if let terminalError { throw terminalError }
    return transcript.displayText().nilIfEmpty
  }

  func cancel() async {
    terminationRequested = true
    holdAuthorization?.cancel()
    stopShortcutAudio()
    await cancelAnalyzerOnce()
    analysisTask?.cancel()
    resultsTask?.cancel()
    await analysisTask?.value
    await resultsTask?.value
  }

  func releaseResources() async {
    terminationRequested = true
    holdAuthorization?.cancel()
    stopShortcutAudio()
    await analysisTask?.value
    if !didFinalize && !didCancelAnalyzer {
      await cancelAnalyzerOnce()
    }
    if didCancelAnalyzer {
      analysisTask?.cancel()
      resultsTask?.cancel()
    }
    await analysisTask?.value
    await resultsTask?.value
    await releaseOwnedReservation()
    analysisTask = nil
    resultsTask = nil
    ingress = nil
    analyzer = nil
    audioEngine = nil
    converter = nil
    analyzerFormat = nil
    provisional = nil
    levelRelay = nil
    transcript = AppleSpeechTranscriptAssembler()
    terminalError = nil
  }

  /// The input differs from the one first asked for when the chosen microphone can't start.
  private func converter(for buffer: AVAudioPCMBuffer) -> AVAudioConverter? {
    guard let current = converter, let analyzerFormat else { return nil }
    if current.inputFormat.sampleRate != buffer.format.sampleRate
      || current.inputFormat.channelCount != buffer.format.channelCount
    {
      converter = AVAudioConverter(from: buffer.format, to: analyzerFormat)
    }
    return converter
  }

  private func analyzerInput(for buffer: AVAudioPCMBuffer) throws -> AnalyzerInput {
    guard let converter = converter(for: buffer), let analyzerFormat else {
      throw CancellationError()
    }
    let converted = try AudioBufferTools.convert(
      buffer,
      using: converter,
      to: analyzerFormat
    )
    if let levelRelay {
      levelRelay.submit(AudioBufferTools.normalizedRMS(buffer))
    }
    return AnalyzerInput(buffer: converted)
  }

  private func diagnosticAnalyzerInput(
    for buffer: AVAudioPCMBuffer,
    diagnostics: AppleSpeechDiagnostics
  ) throws -> AnalyzerInput {
    guard let converter = converter(for: buffer), let analyzerFormat else {
      throw CancellationError()
    }
    recordFirstTapBufferIfAvailable(using: diagnostics)
    let converted: AVAudioPCMBuffer
    if didRecordFirstConversion {
      converted = try AudioBufferTools.convert(
        buffer,
        using: converter,
        to: analyzerFormat
      )
    } else {
      didRecordFirstConversion = true
      diagnostics.record(.firstConversion, .begin)
      do {
        converted = try AudioBufferTools.convert(
          buffer,
          using: converter,
          to: analyzerFormat
        )
      } catch {
        diagnostics.recordFailure(.firstConversion, error: error)
        throw error
      }
      diagnostics.record(.firstConversion, .success)
    }
    if let levelRelay {
      levelRelay.submit(AudioBufferTools.normalizedRMS(buffer))
    }
    return AnalyzerInput(buffer: converted)
  }

  private func receive(text: String, isFinal: Bool) async {
    if isFinal {
      transcript.appendFinal(text)
    }
    if let provisional {
      await provisional(transcript.displayText(provisional: isFinal ? "" : text))
    }
  }

  private func canContinue() -> Bool {
    !terminationRequested && !Task.isCancelled
  }

  private func releaseOwnedReservation() async {
    guard let ownedReservation else { return }
    self.ownedReservation = nil
    await assetReadiness.release(ownedReservation, diagnostics: diagnostics)
  }

  private func fail(_ error: Error) {
    terminalError = error
    stopAudio()
  }

  private func stopAudio() {
    chosenMicrophone?.stop()
    chosenMicrophone = nil
    guard let audioEngine else { return }
    if tapInstalled {
      audioEngine.inputNode.removeTap(onBus: 0)
      tapInstalled = false
    }
    if audioEngine.isRunning {
      audioEngine.stop()
    }
    if let diagnostics {
      recordFirstTapBufferAtStop(using: diagnostics)
    }
  }

  private func recordFirstTapBufferIfAvailable(using diagnostics: AppleSpeechDiagnostics) {
    guard didBeginFirstInputBuffer,
      !didRecordInputBufferOutcome,
      let observation = diagnostics.tapObservation()
    else { return }
    didRecordInputBufferOutcome = true
    diagnostics.record(
      .firstInputBuffer,
      .success,
      elapsedMilliseconds: observation.elapsedMilliseconds,
      bufferCount: observation.bufferCount,
      firstFrameLengthZero: observation.firstFrameLengthZero
    )
  }

  private func recordFirstTapBufferAtStop(using diagnostics: AppleSpeechDiagnostics) {
    guard didBeginFirstInputBuffer,
      !didRecordInputBufferOutcome
    else { return }
    didRecordInputBufferOutcome = true
    guard let observation = diagnostics.drainTapObservation() else {
      diagnostics.record(.firstInputBuffer, terminationRequested ? .cancelled : .failure)
      return
    }
    diagnostics.record(
      .firstInputBuffer,
      .success,
      elapsedMilliseconds: observation.elapsedMilliseconds,
      bufferCount: observation.bufferCount,
      firstFrameLengthZero: observation.firstFrameLengthZero
    )
  }

  private func finalizeAnalyzerOnce() async throws {
    guard !didFinalize else { return }
    didFinalize = true
    try await analyzer?.finalizeAndFinishThroughEndOfInput()
  }

  private func cancelAnalyzerOnce() async {
    guard !didCancelAnalyzer else { return }
    didCancelAnalyzer = true
    await analyzer?.cancelAndFinishNow()
  }
}

struct AppleSpeechTranscriptAssembler {
  private var finalizedWords: [String] = []

  mutating func appendFinal(_ text: String) {
    finalizedWords = Self.merge(finalizedWords, with: Self.words(in: text))
  }

  func displayText(provisional: String = "") -> String {
    Self.merge(finalizedWords, with: Self.words(in: provisional))
      .joined(separator: " ")
  }

  private static func words(in text: String) -> [String] {
    text.split(whereSeparator: \.isWhitespace).map(String.init)
  }

  private static func merge(_ first: [String], with second: [String]) -> [String] {
    guard !first.isEmpty else { return second }
    guard !second.isEmpty else { return first }
    let maximumOverlap = min(8, first.count, second.count)
    if maximumOverlap >= 2 {
      for count in stride(from: maximumOverlap, through: 2, by: -1) {
        let suffix = first.suffix(count)
        let prefix = second.prefix(count)
        guard zip(suffix, prefix).allSatisfy({
          $0.0.caseInsensitiveCompare($0.1) == .orderedSame
        }) else { continue }
        return first + second.dropFirst(count)
      }
    }
    return first + second
  }
}
