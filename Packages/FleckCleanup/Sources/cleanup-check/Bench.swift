import Darwin
import Foundation
@testable @_spi(Helper) import FleckCleanup

enum Bench {
    struct Row: Decodable {
        let id: String
        let raw: String
        let destination: String?
        let modelText: String
        var request: CleanupRequest { CleanupRequest(raw: raw, rules: raw, destination: destination) }
    }

    static func memory(_ pid: Int32) -> (now: Int, peak: Int) {
        var usage = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard status == 0 else { return (0, 0) }
        return (Int(usage.ri_phys_footprint) >> 20, Int(usage.ri_lifetime_max_phys_footprint) >> 20)
    }

    static func spread(_ times: [Double]) -> String {
        let sorted = times.sorted()
        func at(_ part: Double) -> String { String(format: "%.3f", sorted[max(0, Int((part * Double(sorted.count)).rounded(.up)) - 1)]) }
        let over = [1.0, 1.5, 2.0, 2.5, 3.0, 4.0].map { limit in "\(limit):\(times.filter { $0 > limit }.count)" }
        return "p50 \(at(0.5)) p90 \(at(0.9)) p95 \(at(0.95)) p99 \(at(0.99)) max \(at(1)) over " + over.joined(separator: " ")
    }

    static func raw(_ configuration: CleanupEngine.Configuration, _ rows: [Row]) async throws {
        let clock = ContinuousClock()
        let start = clock.now
        let helper = HelperProcess(
            helper: configuration.helperURL, model: configuration.modelDirectory, adapter: configuration.adapterDirectory,
            copiesAhead: configuration.copiesAhead)
        var events = helper.events.makeAsyncIterator()
        guard case .ready? = await events.next() else { return print("helper did not start") }
        print("load s", (clock.now - start) / .seconds(1), "MiB now, peak", memory(helper.processIdentifier))
        var times: [Double] = []
        var different = 0
        for row in rows {
            let sent = clock.now
            helper.send(HelperJob(id: row.id, request: row.request))
            guard case .answer(let reply)? = await events.next(), reply.id == row.id else { return print("helper stopped at", row.id) }
            times.append((clock.now - sent) / .seconds(1))
            if reply.output.flatMap(CleanupPrompt.parse) != row.modelText {
                different += 1
                if different <= 5 { print("different", row.id, reply.error ?? "") }
            }
        }
        print("raw rows", rows.count, "different", different, "MiB now, peak", memory(helper.processIdentifier))
        print(spread(times))
        try await Task.sleep(for: .seconds(3))
        print("idle after work MiB", memory(helper.processIdentifier).now)
        helper.stop(grace: .seconds(2))
        await helper.waitForExit()
    }

    static func engine(_ configuration: CleanupEngine.Configuration, _ rows: [Row], _ budget: Duration) async throws {
        let engine = CleanupEngine(configuration: configuration)
        let clock = ContinuousClock()
        func clean(_ row: Row, _ limit: Duration) async -> (CleanupResult, Double) {
            let start = clock.now
            let result = await engine.clean(row.request, deadline: start + limit)
            return (result, (clock.now - start) / .seconds(1))
        }
        let first = await clean(rows[0], .seconds(60))
        print("first answer with load s", first.1, "failure", first.0.failure?.rawValue ?? "none")
        guard let helper = await engine.helperProcess else { return print("no helper") }
        var times: [Double] = []
        var failures: [String: Int] = [:]
        var sources: [String: Int] = [:]
        var different = 0
        for row in rows {
            let (result, seconds) = await clean(row, budget)
            times.append(seconds)
            sources[result.source.rawValue, default: 0] += 1
            if let failure = result.failure { failures[failure.rawValue, default: 0] += 1; continue }
            let want = Checker.final(row.raw, row.modelText, row.raw, row.destination)
            if result != CleanupResult(text: want.text, source: want.source, failure: nil, issues: want.issues.map(\.kind)) {
                different += 1
                if different <= 5 { print("different", row.id) }
            }
        }
        print("engine rows", rows.count, "different", different, "failures", failures, "sources", sources)
        print(spread(times))
        try await Task.sleep(for: configuration.idleUnload + .seconds(3))
        print("idle unload ended the helper", !helper.isRunning)
        let again = await clean(rows[1], .seconds(60))
        print("reload answer s", again.1, "failure", again.0.failure?.rawValue ?? "none")
        await engine.unload()
    }

    static func run(_ arguments: [String]) async throws {
        let url = { (index: Int) in URL(fileURLWithPath: arguments[index]) }
        let rows = try String(contentsOf: url(3), encoding: .utf8).split(separator: "\n")
            .map { try JSONDecoder().decode(Row.self, from: Data($0.utf8)) }
        let configuration = CleanupEngine.Configuration(
            helperURL: url(0), modelDirectory: url(1), adapterDirectory: url(2), idleUnload: .seconds(5),
            copiesAhead: ProcessInfo.processInfo.environment["COPY_AHEAD"] != nil)
        if arguments[4] == "raw" {
            try await raw(configuration, rows)
        } else {
            try await engine(configuration, rows, .seconds(Double(arguments[4])!))
        }
    }
}
