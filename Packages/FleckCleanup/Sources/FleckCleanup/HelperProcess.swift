import Foundation

final class HelperProcess: @unchecked Sendable {
    enum Event: Sendable {
        case ready
        case answer(HelperReply)
        case malformed
        case exited
    }

    private static let lineLimit = 65_536

    let events: AsyncStream<Event>
    private let sink: AsyncStream<Event>.Continuation
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let writer = DispatchQueue(label: "com.fleck.cleanup.helper-input")
    private let lock = NSLock()
    private var buffer = Data()
    private var closed = false
    private var isStopping = false
    private var isKilled = false
    private var hasStarted = false
    private var ended = false
    private var openEnds = 2

    var processIdentifier: Int32 { process.processIdentifier }
    var isRunning: Bool { lock.withLock { hasStarted && !ended } }
    var hasEnded: Bool { lock.withLock { ended } }

    init(helper: URL, model: URL, adapter: URL, copiesAhead: Bool) {
        (events, sink) = AsyncStream.makeStream()
        process.executableURL = helper
        process.arguments = ["--model-directory", model.path, "--adapter-directory", adapter.path] + (copiesAhead ? ["--copy-ahead"] : [])
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        #if canImport(Darwin)
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        #endif
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                self?.closeEnd()
            } else {
                self?.receive(data)
            }
        }
        process.terminationHandler = { [weak self, sink] _ in
            self?.lock.withLock { self?.ended = true }
            self?.closeEnd()
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                sink.yield(.exited)
                sink.finish()
            }
        }
        writer.async { [self] in launch() }
    }

    private func launch() {
        do {
            if lock.withLock({ isStopping }) { throw CancellationError() }
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            lock.withLock { ended = true }
            sink.yield(.exited)
            sink.finish()
            return
        }
        let killNow = lock.withLock {
            hasStarted = true
            return isKilled && !ended
        }
        if killNow { _ = Foundation.kill(process.processIdentifier, SIGKILL) }
    }

    private func closeEnd() {
        let isLast = lock.withLock {
            openEnds -= 1
            return openEnds == 0
        }
        guard isLast else { return }
        sink.yield(.exited)
        sink.finish()
    }

    private func receive(_ data: Data) {
        lock.withLock {
            buffer.append(data)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer = Data(buffer[(newline + 1)...])
                sink.yield(Self.event(line))
            }
            if buffer.count > Self.lineLimit {
                buffer.removeAll()
                sink.yield(.malformed)
            }
        }
    }

    private static func event(_ data: Data) -> Event {
        guard data.count <= lineLimit, let reply = try? JSONDecoder().decode(HelperReply.self, from: data) else {
            return .malformed
        }
        if reply.ready == true { return .ready }
        return reply.id == nil ? .malformed : .answer(reply)
    }

    func cancel(id: String) { send(["cancel": id]) }

    func send(_ message: some Encodable) {
        guard var data = try? JSONEncoder().encode(message) else { return }
        data.append(0x0A)
        writer.async { [self, data] in
            guard !lock.withLock({ closed }) else { return }
            try? input.fileHandleForWriting.write(contentsOf: data)
        }
    }

    func stop(grace: Duration) {
        lock.withLock { isStopping = true }
        writer.async { [self] in
            guard !lock.withLock({ closed }) else { return }
            lock.withLock { closed = true }
            try? input.fileHandleForWriting.close()
        }
        Task.detached { [self] in
            try? await Task.sleep(for: grace)
            kill()
        }
    }

    func kill() {
        let isLive = lock.withLock {
            isKilled = true
            return hasStarted && !ended
        }
        if isLive { _ = Foundation.kill(process.processIdentifier, SIGKILL) }
    }

    func waitForExit() async {
        await Task.detached { [self] in
            let limit = ContinuousClock.now + .seconds(3)
            while !hasEnded, .now < limit { try? await Task.sleep(for: .milliseconds(20)) }
        }.value
    }
}
