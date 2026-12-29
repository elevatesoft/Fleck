import CoreML
import Foundation
import os

public enum FilingEngineState: Sendable, Equatable {
    case loading
    case ready
    /// A model or vocabulary file is not at the given path.
    case missing([String])
    case failed(String)
}

/// What the app holds: loads the models in the background and never makes a caller wait for them.
///
/// Until `state` is `.ready`, `decide` returns `.hold(.unavailable)` at once, so the shipping rules and Inbox carry on.
/// The models always run on `.cpuAndGPU`; see `CoreMLFilingModel`.
public final class FilingEngine: Sendable {
    private struct Status {
        var state = FilingEngineState.loading
        var filer: NoteFiler?
        /// The newest library not yet indexed. An older one is never applied after it.
        var pending: [FilingNote]?
        var indexing: Task<Void, Never>?
        /// Libraries handed over, and the number of the newest one indexed.
        var handed = 0
        var indexed = 0
        /// The newest library had empty or repeated ids, so the notes indexed are out of date.
        var rejected = false
    }

    private let status = OSAllocatedUnfairLock(initialState: Status())

    public var state: FilingEngineState { status.withLock { $0.state } }

    /// A ready engine around any model, for tests.
    init(filer: NoteFiler) {
        status.withLock {
            $0.filer = filer
            $0.state = .ready
        }
    }

    /// - Parameter directory: holds `e5.mlmodelc`, `ce.mlmodelc` and `vocab.txt`.
    public init(directory: URL) {
        let files = ["e5.mlmodelc", "ce.mlmodelc", "vocab.txt"]
        let absent = files.filter { !FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
        if !absent.isEmpty {
            status.withLock { $0.state = .missing(absent) }
            return
        }
        let status = status
        // Loading blocks its thread for seconds, so it stays off Swift's shared async threads. Captures go unfiled
        // until it ends, and at utility priority a busy Mac stretches it from about 5 s to most of a minute.
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let tokenizer = try WordPieceTokenizer(vocabularyFile: directory.appendingPathComponent("vocab.txt"))
                let model = try CoreMLFilingModel(e5: directory.appendingPathComponent("e5.mlmodelc"),
                                                  crossEncoder: directory.appendingPathComponent("ce.mlmodelc"),
                                                  tokenizer: tokenizer)
                try model.warmUp()
                let filer = NoteFiler(tokenizer: tokenizer, model: model)
                status.withLock {
                    $0.filer = filer
                    $0.state = .ready
                    Self.drain(status, &$0)
                }
            } catch {
                status.withLock {
                    $0.state = .failed(String(describing: error))
                    $0.pending = nil
                }
            }
        }
    }

    /// Hands over the whole library after it changes. Returns at once and may be called from any thread,
    /// including before the engine is ready; only the newest library is indexed, at utility priority.
    public func index(_ notes: [FilingNote]) {
        status.withLock {
            guard $0.state == .loading || $0.state == .ready else { return }
            $0.pending = notes
            $0.handed += 1
            Self.drain(status, &$0)
        }
    }

    private static func drain(_ status: OSAllocatedUnfairLock<Status>, _ current: inout Status) {
        guard current.indexing == nil, current.pending != nil, let filer = current.filer else { return }
        current.indexing = Task.detached(priority: .utility) {
            while let (notes, number) = status.withLock({ state -> ([FilingNote], Int)? in
                guard let notes = state.pending else {
                    state.indexing = nil
                    return nil
                }
                state.pending = nil
                return (notes, state.handed)
            }) {
                // A rejected library leaves the previous index; a failed model call is retried by the next capture.
                let rejected: Bool
                do {
                    try await filer.update(notes: notes)
                    rejected = false
                } catch {
                    rejected = error as? FilingError == .invalidNotes
                    await retire(filer, status)
                }
                status.withLock {
                    $0.indexed = number
                    $0.rejected = rejected
                }
            }
        }
    }

    /// Waits for a library handed to `index` before this call, never for loading.
    public func decide(_ capture: String, history: [FilingFeedback] = []) async -> FilingDecision {
        let (filer, indexing) = status.withLock { ($0.filer, $0.indexing) }
        guard let filer else { return .hold(.unavailable, lead: nil) }
        await indexing?.value
        do {
            return try await filer.decide(capture, history: history)
        } catch {
            await Self.retire(filer, status)
            return .hold(.unavailable, lead: nil)
        }
    }

    /// `NoteFiler.scores` once a library handed to `index` is in; nil when the engine cannot answer.
    public func scores(_ text: String) async -> [NoteScore]? {
        let (filer, indexing) = status.withLock { ($0.filer, $0.indexing) }
        guard let filer else { return nil }
        await indexing?.value
        do {
            return try await filer.scores(text)
        } catch {
            await Self.retire(filer, status)
            return nil
        }
    }

    /// `NoteFiler.judge` once a library handed to `index` is in; nil keeps the capture in Inbox.
    public func judge(_ capture: String, held: FilingJudgeReason?) async -> String? {
        let (filer, indexing) = status.withLock { ($0.filer, $0.indexing) }
        guard let filer, let head = FilingJudgeHead.shipped else { return nil }
        await indexing?.value
        do {
            return try await filer.judge(capture, held: held, head: head)?.noteID
        } catch {
            await Self.retire(filer, status)
            return nil
        }
    }

    /// Whether the judge may look again at a capture the second-topic check held.
    public func judgeMayReopen(_ text: String, destination: String, held: SecondTopicHold) async -> Bool {
        switch held {
        case .namesAnotherNote:
            return true
        case .piecePoorFit:
            guard let filer = status.withLock({ $0.filer }) else { return false }
            do {
                return try await !filer.pointsElsewhereFirst(text, destination: destination)
            } catch {
                await Self.retire(filer, status)
                return false
            }
        case .correction, .pieceElsewhere, .notIndexed, .failedCall:
            return false
        }
    }

    /// `NoteFiler.hasStrayPiece`; true when it cannot answer, which keeps the capture in Inbox.
    public func hasStrayPiece(_ text: String, destination: String) async -> Bool {
        let (filer, indexing) = status.withLock { ($0.filer, $0.indexing) }
        guard let filer else { return true }
        await indexing?.value
        do {
            return try await filer.hasStrayPiece(text, destination: destination)
        } catch {
            await Self.retire(filer, status)
            return true
        }
    }

    /// The second-topic check. Unlike `decide`, it waits for loading and for every library handed to `index`
    /// before this call. It has no time limit of its own: cancel the task to stop it, which returns `.notReady`.
    public func secondTopicCheck(_ text: String, destination: String, byRules: Bool) async -> SecondTopicResult {
        await secondTopicCheck(text, destination: destination, byRules: byRules, allowingPoorFit: false)
    }

    /// The second-topic check with the verified-opening poor-fit policy. `allowingPoorFit` skips the
    /// early poor-fit return and still runs the full elsewhere check.
    public func secondTopicCheck(
        _ text: String, destination: String, byRules: Bool, allowingPoorFit: Bool
    ) async -> SecondTopicResult {
        let wanted = status.withLock { $0.handed }
        var hurried = false
        while true {
            let (state, filer, indexed, indexing) = status.withLock { ($0.state, $0.filer, $0.indexed, $0.indexing) }
            switch state {
            case .missing, .failed:
                return .unusable
            case .loading, .ready:
                break
            }
            if Task.isCancelled { return .notReady }
            if let filer, indexed >= wanted {
                if status.withLock({ $0.rejected }) { return .hold(.notIndexed) }
                do {
                    let hold = try await filer.secondTopicHold(
                        text, destination: destination, byRules: byRules, allowingPoorFit: allowingPoorFit)
                    return hold.map { .hold($0) } ?? .file
                } catch is CancellationError {
                    return .notReady
                } catch {
                    return await Self.retire(filer, status) ? .unusable : .hold(.failedCall)
                }
            }
            // Indexing runs at utility priority; someone is waiting on it now.
            if let indexing, !hurried {
                hurried = true
                Task(priority: .userInitiated) { await indexing.value }
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Gives up on the engine when its models are broken. Returns whether it did.
    @discardableResult
    private static func retire(_ filer: NoteFiler, _ status: OSAllocatedUnfairLock<Status>) async -> Bool {
        guard await filer.modelsBroken else { return false }
        status.withLock {
            $0.state = .failed("model calls keep failing")
            $0.filer = nil
            $0.pending = nil
        }
        return true
    }
}
