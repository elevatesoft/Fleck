#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
  import Combine
  import FleckCore
  import FleckFiling
  import Foundation
  import Network
  import os

  /// The filing engine over models that can arrive or be removed while the app runs.
  final class ReloadableFilingEngine: FilingDeciding, Sendable {
    private struct Slot {
      var engine: (any FilingDeciding)?
      /// Installed files are still being checked, which callers treat like loading.
      var checking = false
    }

    private let slot: OSAllocatedUnfairLock<Slot>
    private let load: @Sendable () -> (any FilingDeciding)?

    init(checking: Bool, load: @escaping @Sendable () -> (any FilingDeciding)?) {
      self.load = load
      slot = OSAllocatedUnfairLock(initialState: Slot(engine: nil, checking: checking))
    }

    func reload() {
      let engine = load()
      slot.withLock { $0 = Slot(engine: engine) }
    }

    var current: (any FilingDeciding)? { slot.withLock { $0.engine } }

    var state: FilingEngineState {
      let slot = slot.withLock { $0 }
      if slot.checking { return .loading }
      return slot.engine?.state ?? .missing([])
    }

    func index(_ notes: [FilingNote]) { current?.index(notes) }

    func decide(_ capture: String, history: [FilingFeedback]) async -> FilingDecision {
      guard let engine = current else { return .hold(.unavailable, lead: nil) }
      return await engine.decide(capture, history: history)
    }

    func secondTopicCheck(_ text: String, destination: String, byRules: Bool) async -> SecondTopicResult {
      await secondTopicCheck(text, destination: destination, byRules: byRules, allowingPoorFit: false)
    }

    func secondTopicCheck(
      _ text: String, destination: String, byRules: Bool, allowingPoorFit: Bool
    ) async -> SecondTopicResult {
      // The caller handed its notes over before the check finished, so this capture is held.
      guard let engine = current else { return slot.withLock { $0.checking } ? .notReady : .unusable }
      return await engine.secondTopicCheck(
        text, destination: destination, byRules: byRules, allowingPoorFit: allowingPoorFit)
    }

    func judge(_ capture: String, held: FilingJudgeReason?) async -> String? {
      await current?.judge(capture, held: held)
    }

    func hasStrayPiece(_ text: String, destination: String) async -> Bool {
      await current?.hasStrayPiece(text, destination: destination) ?? true
    }

    func judgeMayReopen(_ text: String, destination: String, held: SecondTopicHold) async -> Bool {
      await current?.judgeMayReopen(text, destination: destination, held: held) ?? false
    }
  }

  /// What the voice model's installer brings along.
  @MainActor
  protocol AdmittedModelCompanion: AnyObject {
    var downloadBytes: Int64 { get }
    var isInstalled: Bool { get }
    /// Holds back quiet downloads while the installer is working.
    func setInstallerActive(_ active: Bool)
    func install(reserve: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws
    func remove() async
  }

  /// Keeps the filing models in step with the voice model: fetched with it, removed with it, and fetched
  /// quietly when only they are missing.
  @MainActor
  final class FilingModelFetcher: AdmittedModelCompanion {
    nonisolated static let retryDelays: [Duration] = [.seconds(15 * 60), .seconds(60 * 60), .seconds(6 * 60 * 60)]
    nonisolated static let busyRecheck: Duration = .seconds(30)
    nonisolated static let busyPoll: Duration = .milliseconds(100)
    static let shared = bundled()

    private static let log = Logger(subsystem: "com.harryjin.fleck", category: "content-filing")

    let store: FilingModelStore
    nonisolated let engine: ReloadableFilingEngine
    private let announcesFiling: Bool
    /// Off in tests that say what the network is.
    private let watchesNetwork: Bool
    private var voiceReady = false
    private var isDictationBusy: @MainActor () -> Bool = { false }
    private var onChange: @MainActor () -> Void = {}
    private var installerActive = false
    private var failures = 0
    private var notBefore: ContinuousClock.Instant?
    private var loop: Task<Void, Never>?
    private var pause: Task<Void, Never>?
    private var kicked = false
    private var monitor: NWPathMonitor?
    private var online = true
    private var network = (online: true, metered: false)
    /// Set when the person asked for this download, so a metered connection may carry it.
    private(set) var usesAnyConnection = false
    private var voiceSubscription: AnyCancellable?
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (Duration?) async -> Void
    /// The installed files match their hashes.
    private(set) var isVerified = false
    var onProgress: @MainActor @Sendable (Int64) -> Void = { _ in }
    var onVerified: @MainActor () -> Void = {}
    var onFailed: @MainActor (any Error) -> Void = { _ in }
    var onRemove: @MainActor () async -> Void = {}

    init(
      store: FilingModelStore,
      now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock().now },
      sleep: @escaping @Sendable (Duration?) async -> Void = {
        try? await Task.sleep(for: $0 ?? .seconds(24 * 60 * 60))
      },
      watchesNetwork: Bool = true,
      announcesFiling: Bool = true,
      makeEngine: @escaping @Sendable (URL) -> (any FilingDeciding)? = { FilingEngine(directory: $0) }
    ) {
      self.store = store
      self.watchesNetwork = watchesNetwork
      self.announcesFiling = announcesFiling
      self.now = now
      self.sleep = sleep
      let directory = store.directory
      let installed = store.isInstalled
      engine = ReloadableFilingEngine(checking: installed) { [store] in
        store.isInstalled ? makeEngine(directory) : nil
      }
      if installed {
        Task.detached(priority: .userInitiated) { [weak self, store, engine] in
          let intact = await store.verifyInstalled()
          engine.reload()
          await self?.checked(intact)
        }
      } else {
        engine.reload()
      }
    }

    private static func bundled() -> FilingModelFetcher? {
      guard let skeleton = Bundle.main.resourceURL?.appendingPathComponent("FilingModelSource", isDirectory: true),
        let recipe = try? FilingModelRecipe.load(from: skeleton.appendingPathComponent("recipe.json")),
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      else { return nil }
      let root = support
        .appendingPathComponent(FleckProductPaths.canonicalDirectoryName, isDirectory: true)
        .appendingPathComponent("FilingModels", isDirectory: true)
      return FilingModelFetcher(store: FilingModelStore(recipe: recipe, skeleton: skeleton, root: root))
    }

    var downloadBytes: Int64 { store.recipe.downloadBytes }
    var isInstalled: Bool { store.isInstalled }

    func setInstallerActive(_ active: Bool) {
      installerActive = active
      if !active { kick() }
    }

    func install(reserve: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws {
      do {
        try await store.install(quiet: false, reserve: reserve, progress: progress)
      } catch {
        if !(error is CancellationError) { _ = failed(error) }
        throw error
      }
      finished()
    }

    func remove() async {
      isVerified = false
      await store.remove()
      await onRemove()
      failures = 0
      notBefore = nil
      engine.reload()
      announce()
    }

    /// Fetches the models quietly whenever the voice model is installed without them.
    func start(
      voice: some Publisher<Bool, Never>, isDictationBusy: @escaping @MainActor () -> Bool,
      onChange: @escaping @MainActor () -> Void
    ) {
      guard loop == nil else { return }
      self.isDictationBusy = isDictationBusy
      self.onChange = onChange
      voiceSubscription = voice.removeDuplicates().sink { [weak self] ready in
        MainActor.assumeIsolated {
          self?.voiceReady = ready
          self?.kick()
        }
      }
      if watchesNetwork {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
          let online = path.status == .satisfied, metered = path.isExpensive || path.isConstrained
          Task { @MainActor in self?.networkChanged(online: online, metered: metered) }
        }
        monitor.start(queue: .global(qos: .utility))
        self.monitor = monitor
      }
      loop = Task { [weak self] in
        while !Task.isCancelled {
          guard let self else { return }
          self.kicked = false
          let delay = await self.attempt()
          await self.wait(delay)
        }
      }
    }

    func stop() {
      voiceSubscription = nil
      monitor?.cancel()
      monitor = nil
      loop?.cancel()
      loop = nil
      pause?.cancel()
    }

    func setUsesAnyConnection(_ allowed: Bool) {
      usesAnyConnection = allowed
      if allowed {
        failures = 0
        notBefore = nil
      }
      networkChanged(online: network.online, metered: network.metered)
      kick()
    }

    private func checked(_ intact: Bool) {
      isVerified = intact && store.isInstalled
      if intact { onVerified() } else { kick() }
    }

    func kick() {
      kicked = true
      pause?.cancel()
    }

    /// A network that comes back is tried at once, whatever pause was running.
    func networkChanged(online: Bool, metered: Bool = false) {
      network = (online, metered)
      let next = online && (!metered || usesAnyConnection)
      let returned = next && !self.online
      self.online = next
      if returned {
        failures = 0
        notBefore = nil
        kick()
      }
    }

    /// One pass. Returns how long to wait before the next, or nil to wait for a kick.
    private func attempt() async -> Duration? {
      guard !installerActive, voiceReady, online, !store.isInstalled else { return nil }
      if let notBefore, now() < notBefore { return now().duration(to: notBefore) }
      guard !isDictationBusy() else { return Self.busyRecheck }
      let install = Task { [store, onProgress, quiet = !usesAnyConnection] in
        try await store.install(quiet: quiet) { received in Task { @MainActor in onProgress(received) } }
      }
      let watch = Task { [isDictationBusy] in
        while !Task.isCancelled {
          if isDictationBusy() {
            install.cancel()
            return true
          }
          try? await Task.sleep(for: Self.busyPoll)
        }
        return false
      }
      defer { watch.cancel() }
      do {
        try await withTaskCancellationHandler {
          try await install.value
        } onCancel: {
          install.cancel()
        }
        // Loading the engine also waits for the dictation to end.
        while voiceReady, isDictationBusy() { try await Task.sleep(for: Self.busyPoll) }
        finished()
        return nil
      } catch {
        watch.cancel()
        if await watch.value { return Self.busyRecheck }
        if error is CancellationError { return nil }
        Self.log.notice("filing model download failed")
        return failed(error)
      }
    }

    private func failed(_ error: any Error) -> Duration {
      onFailed(error)
      let delay = Self.retryDelays[min(failures, Self.retryDelays.count - 1)]
      failures += 1
      notBefore = now().advanced(by: delay)
      return delay
    }

    private func wait(_ delay: Duration?) async {
      guard !kicked, !Task.isCancelled else { return }
      let sleep = sleep
      let task = Task { await sleep(delay) }
      pause = task
      await task.value
      pause = nil
    }

    private func finished() {
      failures = 0
      notBefore = nil
      isVerified = store.isInstalled
      engine.reload()
      announce()
    }

    private func announce() {
      onChange()
      guard announcesFiling else { return }
      NotificationCenter.default.post(name: .fleckFilingModelsChanged, object: nil)
    }
  }
#endif
