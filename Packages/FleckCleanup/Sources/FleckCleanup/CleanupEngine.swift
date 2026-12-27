import Foundation

public struct CleanupRequest: Sendable {
    public let raw: String
    public let rules: String
    public let destination: String?

    public init(raw: String, rules: String, destination: String?) {
        self.raw = raw
        self.rules = rules
        self.destination = destination
    }
}

public struct CleanupResult: Sendable, Equatable {
    public enum Source: String, Codable, Sendable {
        case model, mended, settled, rebuilt, rules, light, rulesPlain, rulesUnchecked, empty, bounds
    }

    public enum Failure: String, Sendable {
        case notInstalled, loading, timedOut, cancelled, tooLong, helperFailed, badOutput
    }

    public let text: String
    public let source: Source
    public let failure: Failure?
    public let issues: [String]
}

public actor CleanupEngine {
    public struct Configuration: Sendable {
        public let helperURL: URL
        public let modelDirectory: URL
        public let adapterDirectory: URL
        public let idleUnload: Duration
        public let copiesAhead: Bool
        var recordingHold: Duration = .seconds(120)
        var loadLimit: Duration = .seconds(30)

        public init(
            helperURL: URL, modelDirectory: URL, adapterDirectory: URL, idleUnload: Duration, copiesAhead: Bool = false
        ) {
            self.helperURL = helperURL
            self.modelDirectory = modelDirectory
            self.adapterDirectory = adapterDirectory
            self.idleUnload = idleUnload
            self.copiesAhead = copiesAhead
        }

        var isInstalled: Bool {
            FileManager.default.isExecutableFile(atPath: helperURL.path)
                && FileManager.default.fileExists(atPath: modelDirectory.appendingPathComponent("model.safetensors").path)
                && FileManager.default.fileExists(atPath: adapterDirectory.appendingPathComponent("adapters.safetensors").path)
        }
    }

    public static var isOnByDefault: Bool { true }

    private struct Job {
        let id: String
        let request: CleanupRequest
        let continuation: CheckedContinuation<CleanupResult, Never>
        let timer: Task<Void, Never>
    }

    private let configuration: Configuration
    private var helper: HelperProcess?
    private var isReady = false
    private var waiting: [Job] = []
    private var active: Job?
    private var busy: String?
    private var idle: Task<Void, Never>?
    private var heldUntil: ContinuousClock.Instant?
    private var mayRelaunch = false
    private var retiring: [HelperProcess] = []

    public init(configuration: Configuration) { self.configuration = configuration }

    deinit { helper?.stop(grace: .seconds(2)) }

    var helperProcess: HelperProcess? { helper }

    public func prewarm() async {
        guard configuration.isInstalled else { return }
        heldUntil = .now + configuration.recordingHold
        mayRelaunch = true
        launchIfNeeded()
        scheduleUnload()
    }

    public func clean(_ request: CleanupRequest, deadline: ContinuousClock.Instant) async -> CleanupResult {
        heldUntil = nil
        guard CleanupPrompt.wordCount(request.raw) <= CleanupPrompt.wordLimit else {
            scheduleUnload()
            return Self.unanswered(request, .tooLong)
        }
        guard configuration.isInstalled else { return Self.unanswered(request, .notInstalled) }
        launchIfNeeded()
        idle?.cancel()
        let id = UUID().uuidString
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let timer = Task { [weak self] in
                    guard (try? await Task.sleep(until: deadline, clock: .continuous)) != nil else { return }
                    await self?.expire(id)
                }
                waiting.append(Job(
                    id: id, request: request, continuation: continuation, timer: timer))
                sendNext()
            }
        } onCancel: {
            Task { await self.fail(id, .cancelled) }
        }
    }

    public func unload() async {
        for job in waiting + (active.map { [$0] } ?? []) { fail(job.id, .cancelled) }
        heldUntil = nil
        drop(grace: .seconds(2))
        for helper in retiring { await helper.waitForExit() }
    }

    private static func unanswered(_ request: CleanupRequest, _ failure: CleanupResult.Failure) -> CleanupResult {
        CleanupResult(text: request.rules.isEmpty ? request.raw : request.rules, source: .rulesPlain, failure: failure, issues: [])
    }

    private func expire(_ id: String) { fail(id, isReady ? .timedOut : .loading) }

    private func fail(_ id: String, _ failure: CleanupResult.Failure) { finish(id) { Self.unanswered($0, failure) } }

    private func finish(_ id: String, _ result: (CleanupRequest) -> CleanupResult) {
        let job: Job
        if let current = active, current.id == id {
            job = current
            active = nil
            if busy == id { abandon(id) }
        } else if let index = waiting.firstIndex(where: { $0.id == id }) {
            job = waiting.remove(at: index)
        } else {
            return
        }
        job.timer.cancel()
        job.continuation.resume(returning: result(job.request))
        if active == nil, waiting.isEmpty { scheduleUnload() }
    }

    private func abandon(_ id: String) {
        guard let helper else { return }
        helper.cancel(id: id)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            await self?.endIfStuck(id)
        }
    }

    private func endIfStuck(_ id: String) {
        guard busy == id else { return }
        drop(grace: .zero)
        resumeWaiting()
    }

    private func sendNext() {
        guard isReady, busy == nil, active == nil, let helper, !waiting.isEmpty else { return }
        let job = waiting.removeFirst()
        active = job
        busy = job.id
        helper.send(HelperJob(id: job.id, request: job.request))
    }

    private func launchIfNeeded() {
        guard helper == nil else { return }
        let started = HelperProcess(
            helper: configuration.helperURL, model: configuration.modelDirectory, adapter: configuration.adapterDirectory,
            copiesAhead: configuration.copiesAhead)
        helper = started
        Task { [weak self] in
            for await event in started.events { await self?.handle(event, from: started) }
        }
        let limit = configuration.loadLimit
        Task { [weak self, weak started] in
            try? await Task.sleep(for: limit)
            if let started { await self?.endIfNotReady(started) }
        }
    }

    private func endIfNotReady(_ started: HelperProcess) {
        guard started === helper, !isReady else { return }
        replaceHelper()
    }

    private func handle(_ event: HelperProcess.Event, from source: HelperProcess) {
        guard source === helper else { return }
        switch event {
        case .ready where !isReady:
            isReady = true
            sendNext()
        case .answer(let reply) where reply.id == busy:
            guard let id = busy else { return }
            busy = nil
            if reply.error != nil, active?.id == id { return replaceHelper() }
            if let text = reply.text, let source = reply.source, !text.isEmpty {
                finish(id) { _ in CleanupResult(text: text, source: source, failure: nil, issues: reply.issues ?? []) }
            } else {
                fail(id, .badOutput)
            }
            sendNext()
        default:
            replaceHelper()
        }
    }

    private func replaceHelper() {
        let wasReady = isReady
        drop(grace: .zero)
        if let active { fail(active.id, .helperFailed) }
        if wasReady {
            resumeWaiting()
        } else {
            for job in waiting { fail(job.id, .helperFailed) }
        }
    }

    private func resumeWaiting() {
        if waiting.isEmpty {
            guard mayRelaunch, let heldUntil, heldUntil > .now else { return }
            mayRelaunch = false
        }
        launchIfNeeded()
        if waiting.isEmpty { scheduleUnload() }
    }

    private func drop(grace: Duration) {
        idle?.cancel()
        if let helper {
            helper.stop(grace: grace)
            retiring.removeAll(where: \.hasEnded)
            retiring.append(helper)
        }
        helper = nil
        isReady = false
        busy = nil
    }

    private func scheduleUnload() {
        idle?.cancel()
        guard helper != nil else { return }
        let delay = max(configuration.idleUnload, heldUntil.map { $0 - .now } ?? .zero)
        idle = Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            await self?.unloadIfIdle()
        }
    }

    private func unloadIfIdle() {
        guard !Task.isCancelled, active == nil, waiting.isEmpty else { return }
        drop(grace: .seconds(2))
    }
}
