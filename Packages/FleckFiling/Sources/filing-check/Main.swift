import CoreML
import FleckFiling
import Foundation

struct Fixtures: Decodable {
    struct Note: Decodable { let id: String; let title: String; let body: String }
    struct Piece: Decodable { let id: String; let ids: [Int32]; let pair: [Int32] }
    struct Query: Decodable {
        let id: String
        let text: String
        let base: String?
        let eligible: Bool
        let dest: String?
        let lead: Double?
        let modelDest: String?
        let modelLead: Double?
        let scores: [String: [Double]]?
        let tokens: [Int32]
    }
    struct Cell: Decodable {
        let set: String
        let lib: Int
        let size: Int
        let notes: [Note]
        let pieces: [Piece]
        let queries: [Query]
    }
    let cells: [Cell]
}

struct Options {
    var values: [String: String] = [:]
    init(_ arguments: [String]) {
        var index = 0
        while index + 1 < arguments.count {
            values[String(arguments[index].dropFirst(2))] = arguments[index + 1]
            index += 2
        }
    }
    func url(_ key: String) -> URL { URL(fileURLWithPath: values[key]!) }
}

@main
enum Main {
    static func main() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let options = Options(Array(arguments.dropFirst()))
        switch arguments.first {
        case "parity": try await parity(options)
        case "fuzz": try fuzz(options)
        case "bench": try await bench(options)
        case "pipeline": try await pipeline(options)
        case "engine": try await engine(options)
        case "load": try await coldLoad(options)
        case "second": try await second(options)
        case "second-fuzz": try secondFuzz(options)
        case "command-fuzz": try commandFuzz(options)
        case "second-bench": try await secondBench(options)
        default: print("usage: filing-check parity|bench --key value ...")
        }
    }

    static func units(_ name: String) -> MLComputeUnits {
        switch name {
        case "cpu": .cpuOnly
        case "gpu": .cpuAndGPU
        case "ane": .cpuAndNeuralEngine
        default: .all
        }
    }

    static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

    /// Compiles (timed) and loads (timed) the two models.
    static func load(_ options: Options) async throws -> (WordPieceTokenizer, CoreMLFilingModel, [String: Double]) {
        var times: [String: Double] = [:]
        var start = now()
        let tokenizer = try WordPieceTokenizer(vocabularyFile: options.url("vocab"))
        times["tokenizerMs"] = now() - start
        let precision = options.values["precision"]!
        var compiled: [URL] = []
        start = now()
        for kind in ["e5", "ce"] {
            let package = options.url("models").appendingPathComponent("\(kind)-\(precision).mlpackage")
            let destination = options.url("cache").appendingPathComponent("\(kind)-\(precision).mlmodelc")
            compiled.append(try await CoreMLFilingModel.compile(package: package, to: destination))
        }
        times["compileMs"] = now() - start
        start = now()
        let model = try CoreMLFilingModel(e5: compiled[0], crossEncoder: compiled[1], tokenizer: tokenizer,
                                          computeUnits: units(options.values["units"] ?? "gpu"))
        times["loadMs"] = now() - start
        return (tokenizer, model, times)
    }

    static func notes(_ cell: Fixtures.Cell) -> [FilingNote] {
        cell.notes.map { FilingNote(id: $0.id, revision: "1", title: $0.title, body: $0.body) }
    }

    static func fixtures(_ options: Options) throws -> Fixtures {
        try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: options.url("fixtures")))
    }

    struct Fuzz: Decodable {
        struct Row: Decodable {
            let raw: String
            let normalized: String
            let ids: [Int32]
            let rawIDs: [Int32]?
            init(from decoder: Decoder) throws {
                var row = try decoder.unkeyedContainer()
                raw = try row.decode(String.self)
                normalized = try row.decode(String.self)
                ids = try row.decode([Int32].self)
                rawIDs = row.isAtEnd ? nil : try row.decode([Int32].self)
            }
        }
        let points: [Row]
        let texts: [Row]
    }

    static func fuzz(_ options: Options) throws {
        let tokenizer = try WordPieceTokenizer(vocabularyFile: options.url("vocab"))
        let input = try JSONDecoder().decode(Fuzz.self, from: Data(contentsOf: options.url("fixtures")))
        for (name, rows) in [("points", input.points), ("texts", input.texts)] {
            var normalization: [String] = [], tokens: [String] = [], raw: [String] = []
            for row in rows {
                let code = row.raw.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")
                if !FilingText.normalized(name == "points" ? "a" + row.raw + "b" : row.raw).unicodeScalars
                    .elementsEqual(row.normalized.unicodeScalars) { normalization.append(code) }
                if tokenizer.tokens(row.normalized) != row.ids { tokens.append(code) }
                if let ids = row.rawIDs, tokenizer.tokens(row.raw) != ids { raw.append(code) }
            }
            print(name, rows.count, "normalization", normalization.count, "tokens", tokens.count, "rawTokens", raw.count)
            print("  normalization:", normalization.prefix(600).joined(separator: ", "))
            print("  tokens:", tokens.prefix(600).joined(separator: ", "))
        }
    }

    static func parity(_ options: Options) async throws {
        let (tokenizer, model, _) = try await load(options)
        var total = 0, mismatches: [[String: Any]] = []
        var tokenMismatches = 0, pieceCountMismatches = 0
        var leadDrift: [Double] = [], relevanceDrift = 0.0, similarityDrift = 0.0
        var closestMargin = Double.infinity
        var quickDecisions = 0, quickMismatches = 0, quickFiled = 0
        for cell in try fixtures(options).cells {
            let filer = NoteFiler(tokenizer: tokenizer, model: model)
            try await filer.update(notes: notes(cell))
            if await filer.pieceCount != cell.pieces.count { pieceCountMismatches += 1 }
            for query in cell.queries {
                total += 1
                if tokenizer.tokens(FilingText.normalized(query.text)) != query.tokens { tokenMismatches += 1 }
                var destination = query.base
                var lead: Double?
                var scores: [NoteScore] = []
                // Before `assess`, so that `decide` cannot reuse its scores.
                let quick = try await filer.decide(query.text).noteID
                quickDecisions += 1
                if quick != nil { quickFiled += 1 }
                if quick != query.modelDest { quickMismatches += 1 }
                if query.base == nil, query.eligible {
                    let result = try await filer.assess(query.text)
                    scores = result.scores
                    destination = result.decision.noteID
                    switch result.decision {
                    case let .file(_, value): lead = value
                    case let .hold(_, value): lead = value
                    }
                }
                if query.base == nil, let expected = query.lead { closestMargin = min(closestMargin, abs(expected - NoteFiler.cut)) }
                if let lead, let expected = query.lead { leadDrift.append(abs(lead - expected)) }
                if let reference = query.scores {
                    for score in scores {
                        relevanceDrift = max(relevanceDrift, abs(score.relevance - reference[score.noteID]![0]))
                        similarityDrift = max(similarityDrift, abs(score.similarity - reference[score.noteID]![1]))
                    }
                }
                let leadPresenceDiffers = query.base == nil && query.eligible && (lead == nil) != (query.lead == nil)
                if destination != query.dest || leadPresenceDiffers {
                    mismatches.append([
                        "cell": "\(cell.set)-\(cell.lib)-\(cell.size)", "id": query.id,
                        "reference": query.dest ?? "hold", "got": destination ?? "hold",
                        "referenceLead": query.lead.map { $0 as Any } ?? "none", "lead": lead.map { $0 as Any } ?? "none",
                    ])
                }
            }
        }
        leadDrift.sort()
        let report: [String: Any] = [
            "decisions": total, "mismatches": mismatches, "quickDecisions": quickDecisions,
            "quickMismatches": quickMismatches, "quickFiled": quickFiled, "tokenMismatches": tokenMismatches,
            "pieceCountMismatches": pieceCountMismatches, "maxRelevanceDrift": relevanceDrift,
            "maxSimilarityDrift": similarityDrift, "maxLeadDrift": leadDrift.last ?? -1,
            "p99LeadDrift": leadDrift.isEmpty ? -1 : leadDrift[Int(Double(leadDrift.count - 1) * 0.99)],
            "comparedLeads": leadDrift.count, "closestReferenceMarginToCut": closestMargin,
        ]
        print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }

    struct PipelineFixtures: Decodable {
        struct Library: Decodable { let libraryId: String; let notes: [Fixtures.Note] }
        struct Row: Decodable {
            let key: String
            let libraryId: String
            let kind: String
            let text: String
            let rulesDestinations: [String]
            let abstention: String?
            let eligible: Bool
            let stage: String?
            let destinations: [String]
            let resolverReason: String?
            let competingNames: Bool
        }
        let libraries: [Library]
        let rows: [Row]
    }

    /// Stage and destination against pipeline-v1, with the rules' and resolver's answers taken as inputs.
    static func pipeline(_ options: Options) async throws {
        let (tokenizer, model, _) = try await load(options)
        let input = try JSONDecoder().decode(PipelineFixtures.self, from: Data(contentsOf: options.url("fixtures")))
        var filers: [String: NoteFiler] = [:]
        for library in input.libraries {
            let filer = NoteFiler(tokenizer: tokenizer, model: model)
            try await filer.update(notes: library.notes.map {
                FilingNote(id: $0.id, revision: "1", title: $0.title, body: $0.body)
            })
            filers[library.libraryId] = filer
        }
        var mismatches: [[String: Any]] = [], scored = 0, filed = 0
        var closest = Double.infinity
        for row in input.rows {
            var stage: String?, destinations: [String] = [], lead: Double?
            if !row.rulesDestinations.isEmpty {
                (stage, destinations) = ("rules", row.rulesDestinations)
            } else if let reason = row.resolverReason {
                let named = reason == "exact" || reason == "sound"
                let leadIn = LeadInOutcome(namedNoteID: named ? row.destinations.first : nil,
                                           reason: reason, competingNames: row.competingNames)
                if named {
                    (stage, destinations) = ("leadin", row.destinations)
                } else if FilingGate.scorerMayRun(abstention: row.abstention, eligible: row.eligible, leadIn: leadIn) {
                    scored += 1
                    let decision = try await filers[row.libraryId]!.decide(row.text)
                    switch decision {
                    case let .file(noteID, value): (stage, destinations, lead) = ("sections", [noteID], value); filed += 1
                    case let .hold(_, value): lead = value
                    }
                    if let lead { closest = min(closest, abs(lead - NoteFiler.cut)) }
                }
            }
            if stage != row.stage || destinations != row.destinations {
                mismatches.append(["key": row.key, "kind": row.kind, "reference": row.destinations, "got": destinations,
                                   "lead": lead.map { $0 as Any } ?? "none"])
            }
        }
        let report: [String: Any] = ["decisions": input.rows.count, "mismatches": mismatches, "scorerRuns": scored,
                                     "scorerFiled": filed, "closestLeadToCut": closest]
        print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }

    /// Time to a definite answer when the models are absent, broken or still loading.
    static func engine(_ options: Options) async throws {
        let cell = try fixtures(options).cells.first { $0.set == "close" && $0.size == 10 }!
        let filed = cell.queries.first { $0.base == nil && $0.modelDest != nil && $0.modelLead! >= NoteFiler.cut }!
        for name in ["absent", "broken", "good"] {
            let start = now()
            let engine = FilingEngine(directory: options.url("engines").appendingPathComponent(name))
            // Handed over before loading finishes, as at app launch: an empty library first, then the real one.
            engine.index([])
            engine.index(notes(cell))
            let decision = await engine.decide(filed.text)
            let answered = now() - start
            while engine.state == .loading { try? await Task.sleep(for: .milliseconds(5)) }
            let settled = now() - start
            let after = await engine.decide(filed.text)
            print(name, "first answer", decision, String(format: "%.2f ms;", answered), "settled",
                  "\(engine.state)".prefix(120), String(format: "after %.0f ms;", settled),
                  "then", after.noteID ?? "hold", "expected", filed.modelDest!)
        }
    }

    /// One fresh process: compile (when the cache is empty), load, warm up, index 10 notes and file one capture.
    static func coldLoad(_ options: Options) async throws {
        let cell = try fixtures(options).cells.first { $0.set == "close" && $0.size == 10 }!
        let begin = now()
        let (tokenizer, model, times) = try await load(options)
        var report: [String: Any] = times
        var start = now()
        try model.warmUp()
        report["warmUpMs"] = now() - start
        let filer = NoteFiler(tokenizer: tokenizer, model: model)
        start = now()
        try await filer.update(notes: notes(cell))
        report["firstIndex10Ms"] = now() - start
        start = now()
        _ = try await filer.decide(cell.queries[0].text)
        report["firstCaptureMs"] = now() - start
        report["totalMs"] = now() - begin
        print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }

    /// Loads every compiled model in the folder and runs each once on zeros, so their weights are resident.
    static func loadSpeech(_ directory: URL) throws -> [MLModel] {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "mlmodelc" }
            .map { url in
                let model = try MLModel(contentsOf: url, configuration: configuration)
                var inputs: [String: MLFeatureValue] = [:]
                for (name, description) in model.modelDescription.inputDescriptionsByName {
                    guard let constraint = description.multiArrayConstraint else { continue }
                    let array = try MLMultiArray(shape: constraint.shape, dataType: constraint.dataType)
                    for index in 0..<array.count { array[index] = 0 }
                    if name.hasSuffix("length") { array[0] = 1 }
                    inputs[name] = MLFeatureValue(multiArray: array)
                }
                do {
                    _ = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: inputs))
                } catch {
                    FileHandle.standardError.write(Data("speech \(url.lastPathComponent): \(error)\n".utf8))
                }
                return model
            }
    }

    static func cpuMs() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func ms(_ t: timeval) -> Double { Double(t.tv_sec) * 1000 + Double(t.tv_usec) / 1000 }
        return ms(usage.ru_utime) + ms(usage.ru_stime)
    }

    /// Indexes repeatedly at utility priority while the main queue ticks every 8 ms, as typing would.
    static func indexingCost(tokenizer: WordPieceTokenizer, model: any FilingModel,
                             notes: [FilingNote]) async throws -> [String: Double] {
        @MainActor func lateness(for milliseconds: Double) async -> [Double] {
            var late: [Double] = []
            let start = now()
            while now() - start < milliseconds {
                let before = now()
                try? await Task.sleep(for: .milliseconds(8), tolerance: .zero)
                late.append(now() - before - 8)
            }
            return late.sorted()
        }
        let idle = await lateness(for: 2000)
        let cpuStart = cpuMs()
        let start = now()
        let indexing = Task.detached(priority: .utility) {
            var times: [Double] = []
            let begin = now()
            while now() - begin < 2000 {
                let filer = NoteFiler(tokenizer: tokenizer, model: model)
                let each = now()
                try await filer.update(notes: notes)
                times.append(now() - each)
            }
            return times
        }
        let busy = await lateness(for: 2000)
        let times = try await indexing.value.sorted()
        let wall = now() - start
        func p99(_ values: [Double]) -> Double { values[Int(Double(values.count - 1) * 0.99)] }
        return ["fullIndexP50Ms": times[times.count / 2], "cpuPerIndexMs": (cpuMs() - cpuStart) / Double(times.count),
                "cpuCoresBusy": (cpuMs() - cpuStart) / wall,
                "mainLateIdleP99Ms": p99(idle), "mainLateIndexingP99Ms": p99(busy), "mainLateIndexingMaxMs": busy.last!]
    }

    /// The speech encoder's latency alone and while the filing index is rebuilt in a loop.
    static func speechWhileIndexing(_ encoder: MLModel, tokenizer: WordPieceTokenizer, model: any FilingModel,
                                    notes: [FilingNote]) async throws -> [String: Double] {
        var inputs: [String: MLFeatureValue] = [:]
        for (name, description) in encoder.modelDescription.inputDescriptionsByName {
            guard let constraint = description.multiArrayConstraint else { continue }
            let array = try MLMultiArray(shape: constraint.shape, dataType: constraint.dataType)
            for index in 0..<array.count { array[index] = 0 }
            if name.hasSuffix("length") { array[0] = 100 }
            inputs[name] = MLFeatureValue(multiArray: array)
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: inputs)
        func sample() throws -> [Double] {
            var times: [Double] = []
            for _ in 0..<40 {
                let start = now()
                _ = try encoder.prediction(from: provider)
                times.append(now() - start)
            }
            return times.sorted()
        }
        let idle = try sample()
        let indexing = Task.detached(priority: .utility) {
            while !Task.isCancelled {
                try await NoteFiler(tokenizer: tokenizer, model: model).update(notes: notes)
            }
        }
        let busy = try sample()
        indexing.cancel()
        _ = try? await indexing.value
        return ["idleP50": idle[20], "idleP95": idle[37], "indexingP50": busy[20], "indexingP95": busy[37]]
    }

    static func footprint() -> (current: Double, peak: Double) {
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        return (Double(info.ri_phys_footprint) / 1_048_576, Double(info.ri_lifetime_max_phys_footprint) / 1_048_576)
    }

    /// Load times, then warm capture and re-index times at each library size.
    static func bench(_ options: Options) async throws {
        let cells = try fixtures(options).cells
        let baseline = footprint().current
        var speech: [MLModel] = []
        if let directory = options.values["speech"] {
            speech = try loadSpeech(URL(fileURLWithPath: directory))
        }
        let speechMB = footprint().current
        var start = now()
        let (tokenizer, model, loadTimes) = try await load(options)
        var report: [String: Any] = loadTimes
        report["baselineMB"] = baseline
        report["speechLoadedMB"] = speechMB
        report["speechModels"] = speech.count
        let filer = NoteFiler(tokenizer: tokenizer, model: model)
        let first = cells.first { $0.set == "close" && $0.size == 10 }!
        start = now()
        try await filer.update(notes: notes(first))
        _ = try await filer.decide(first.queries[0].text)
        report["firstCaptureWithIndexMs"] = now() - start
        report["readyMs"] = loadTimes.values.reduce(0, +) + (report["firstCaptureWithIndexMs"] as! Double)
        let sizes = (options.values["sizes"] ?? "10,20,50").split(separator: ",").map { Int($0)! }
        for size in sizes {
            var captures: [Double] = [], indexes: [Double] = [], reindexes: [Double] = [], pieces: [Int] = []
            for cell in cells where cell.set == "close" && cell.size == size && cell.lib < Int(options.values["libs"] ?? "6")! {
                let filer = NoteFiler(tokenizer: tokenizer, model: model)
                let library = notes(cell)
                start = now()
                try await filer.update(notes: library)
                indexes.append(now() - start)
                pieces.append(await filer.pieceCount)
                for query in cell.queries { _ = try await filer.decide(query.text) }
                for query in cell.queries {
                    start = now()
                    _ = try await filer.decide(query.text)
                    captures.append(now() - start)
                }
                // one long note (n01) and one short note (n09) change, one at a time
                for (round, position) in [0, 8, 0, 8, 0, 8].enumerated() {
                    var changed = library
                    let note = changed[position]
                    changed[position] = FilingNote(id: note.id, revision: "r\(round)", title: note.title,
                                                   body: note.body + "\nOne more line \(round).")
                    start = now()
                    try await filer.update(notes: changed)
                    reindexes.append(now() - start)
                }
            }
            func percentile(_ values: [Double], _ p: Double) -> Double {
                let sorted = values.sorted()
                return sorted[Int((Double(sorted.count - 1) * p).rounded(.up))]
            }
            let long = reindexes.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
            let short = reindexes.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
            report["notes\(size)"] = [
                "captures": captures.count, "p50": percentile(captures, 0.5), "p95": percentile(captures, 0.95),
                "indexP50": percentile(indexes, 0.5), "reindexLongP50": percentile(long, 0.5),
                "reindexShortP50": percentile(short, 0.5), "reindexMax": reindexes.max()!,
                "pieces": pieces.max()!,
            ] as [String: Any]
        }
        let largest = cells.first { $0.set == "close" && $0.size == 50 }!
        report["indexing50"] = try await indexingCost(tokenizer: tokenizer, model: model, notes: notes(largest))
        if let encoder = speech.first(where: { $0.modelDescription.inputDescriptionsByName["mel"] != nil }) {
            report["speechEncoder"] = try await speechWhileIndexing(encoder, tokenizer: tokenizer, model: model, notes: notes(largest))
        }
        withExtendedLifetime(speech) {}
        report["endMB"] = footprint().current
        report["peakMB"] = footprint().peak
        print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }
}
