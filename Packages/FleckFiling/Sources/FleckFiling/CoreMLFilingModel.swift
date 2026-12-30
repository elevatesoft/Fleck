@preconcurrency import CoreML
import Foundation

/// E5-small-v2 and msmarco-MiniLM-L6 as Core ML programs with enumerated [rows, width] shapes.
/// Each cell of the one input holds `token | segment << 15`, and 0 marks padding.
///
/// Run these on `.cpuAndGPU`. On macOS 27.0 the 32-bit models kill the process when the Neural Engine is allowed,
/// and the CPU alone is several times slower.
public final class CoreMLFilingModel: FilingModel, @unchecked Sendable {
    public static let widths = [32, 64, 128, 256, 512]
    public static let batch = 4

    private enum Kind { case e5, crossEncoder }
    private struct Shape: Hashable {
        let kind: Kind
        let rows: Int
        let width: Int
    }

    // One instance per input shape: the GPU rebuilds its graph, for about 70 ms, each time one instance changes shape.
    // The instances share their weights in memory.
    private var instances: [Shape: MLModel] = [:]
    private let lock = NSLock()
    private let e5: URL
    private let crossEncoder: URL
    private let configuration = MLModelConfiguration()
    private let queryPrefix: [Int32]
    private let passagePrefix: [Int32]

    /// - Parameters: compiled `.mlmodelc` directories.
    public init(e5: URL, crossEncoder: URL, tokenizer: WordPieceTokenizer, computeUnits: MLComputeUnits = .cpuAndGPU) throws {
        self.e5 = e5
        self.crossEncoder = crossEncoder
        configuration.computeUnits = computeUnits
        queryPrefix = tokenizer.tokens("query: ")
        passagePrefix = tokenizer.tokens("passage: ")
        // Loading one of each now reports a broken model at once.
        _ = try instance(Shape(kind: .e5, rows: 1, width: 32))
        _ = try instance(Shape(kind: .crossEncoder, rows: Self.batch, width: 256))
    }

    /// Runs the shapes that short captures and ordinary note pieces use, so the first capture does not build them.
    public func warmUp() throws {
        let token: Int32 = 2000
        for length in [20, 40, 100] { _ = try embed(query: [Int32](repeating: token, count: length)) }
        // A long capture against a full piece needs the widest cross-encoder shapes.
        let long = [Int32](repeating: token, count: 200)
        for rows in [1, Self.batch] {
            _ = try rerank(query: [Int32](repeating: token, count: 100), passages: [[Int32]](repeating: long, count: rows))
        }
        // Short clauses, embedded a batch at a time.
        _ = try embed(queries: [[Int32]](repeating: [Int32](repeating: token, count: 10), count: Self.batch))
        // Short clauses against short notes, and the test call made after a failure.
        for (query, passage) in [(5, 10), (10, 40)] {
            for rows in [1, Self.batch] {
                let passages = [[Int32]](repeating: [Int32](repeating: token, count: passage), count: rows)
                _ = try rerank(query: [Int32](repeating: token, count: query), passages: passages)
            }
        }
        for length in [50, 100, 200] {
            let row = [Int32](repeating: token, count: length)
            for rows in [1, Self.batch] {
                let passages = [[Int32]](repeating: row, count: rows)
                _ = try embed(passages: passages)
                _ = try rerank(query: [Int32](repeating: token, count: 20), passages: passages)
            }
        }
    }

    private func instance(_ shape: Shape) throws -> MLModel {
        lock.lock()
        defer { lock.unlock() }
        if let model = instances[shape] { return model }
        let model = try MLModel(contentsOf: shape.kind == .e5 ? e5 : crossEncoder, configuration: configuration)
        instances[shape] = model
        return model
    }

    /// Compiles an `.mlpackage` once and keeps the result at `destination`.
    public static func compile(package: URL, to destination: URL) async throws -> URL {
        if FileManager.default.fileExists(atPath: destination.path) { return destination }
        let compiled = try await MLModel.compileModel(at: package)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try FileManager.default.moveItem(at: compiled, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: compiled)
            guard FileManager.default.fileExists(atPath: destination.path) else { throw error }
        }
        return destination
    }

    public func embed(query tokens: [Int32]) throws -> [Float] {
        try embed([[101] + queryPrefix + tokens + [102]], kind: .e5)[0]
    }

    public func embed(queries: [[Int32]]) throws -> [[Float]] {
        try embed(queries.map { [101] + queryPrefix + $0 + [102] }, kind: .e5)
    }

    public func embed(passages: [[Int32]]) throws -> [[Float]] {
        try embed(passages.map { [101] + passagePrefix + $0 + [102] }, kind: .e5)
    }

    private func embed(_ sequences: [[Int32]], kind: Kind) throws -> [[Float]] {
        let values = try run(kind, sequences.map { ($0, $0.count) }, outputsPerRow: 384)
        return try values.map { vector in
            let length = vector.reduce(0.0) { $0 + Double($1) * Double($1) }
            guard abs(length - 1) <= 0.001 else { throw FilingError.invalidModelOutput }
            return vector
        }
    }

    public func rerank(query: [Int32], passages: [[Int32]]) throws -> [Float] {
        let lead: [Int32] = [101] + query + [102]
        let scores = try run(.crossEncoder, passages.map { (lead + $0 + [102], lead.count) }, outputsPerRow: 1).map { $0[0] }
        guard scores.allSatisfy(\.isFinite) else { throw FilingError.invalidModelOutput }
        return scores
    }

    /// Runs rows in length order so a short row does not pay for a long neighbour.
    private func run(_ kind: Kind, _ rows: [([Int32], Int)], outputsPerRow: Int) throws -> [[Float]] {
        var result = [[Float]](repeating: [], count: rows.count)
        let order = rows.indices.sorted { rows[$0].0.count < rows[$1].0.count }
        var start = 0
        while start < order.count {
            let size = order.count - start >= Self.batch ? Self.batch : 1
            let chunk = order[start..<start + size]
            let longest = chunk.map { rows[$0].0.count }.max()!
            guard let width = Self.widths.first(where: { $0 >= longest }) else { throw FilingError.tooManyTokens }
            var packed = [Int32](repeating: 0, count: size * width)
            for (row, index) in chunk.enumerated() {
                let (tokens, cut) = rows[index]
                for (position, token) in tokens.enumerated() {
                    packed[row * width + position] = position < cut ? token : token | 1 << 15
                }
            }
            // Without a pool per call, output buffers pile up until Core ML cannot allocate more.
            let values = try autoreleasepool {
                let input = try MLDictionaryFeatureProvider(dictionary: [
                    "tokens": MLMultiArray(MLShapedArray(scalars: packed, shape: [size, width])),
                ])
                let output = try instance(Shape(kind: kind, rows: size, width: width)).prediction(from: input)
                guard let array = output.featureValue(for: "output")?.multiArrayValue, array.count == size * outputsPerRow else {
                    throw FilingError.invalidModelOutput
                }
                return MLShapedArray<Float>(converting: array).scalars
            }
            for (row, index) in chunk.enumerated() {
                result[index] = Array(values[row * outputsPerRow..<(row + 1) * outputsPerRow])
            }
            start += size
        }
        return result
    }
}
