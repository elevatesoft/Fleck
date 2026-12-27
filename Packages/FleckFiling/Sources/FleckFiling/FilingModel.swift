public enum FilingError: Error, Equatable {
    case invalidVocabulary
    case invalidNotes
    case invalidModelOutput
    case tooManyTokens
}

/// The model calls the scorer needs. Token rows carry no [CLS], [SEP] or role prefix.
public protocol FilingModel: Sendable {
    /// Unit-length vector for the capture.
    func embed(query: [Int32]) throws -> [Float]
    /// Unit-length vectors, one per note piece.
    func embed(passages: [[Int32]]) throws -> [[Float]]
    /// One relevance logit per passage.
    func rerank(query: [Int32], passages: [[Int32]]) throws -> [Float]
    /// `embed(query:)` for several pieces of one capture, in one batch where the model can.
    func embed(queries: [[Int32]]) throws -> [[Float]]
}

extension FilingModel {
    public func embed(queries: [[Int32]]) throws -> [[Float]] {
        try queries.map { try embed(query: $0) }
    }
}
