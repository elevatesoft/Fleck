import Foundation

/// Uncased BERT WordPiece, shared by both models.
public struct WordPieceTokenizer: Sendable {
    private let vocabulary: [String: Int32]
    private static let unknown: Int32 = 100

    public init(vocabularyFile: URL) throws {
        let text = try String(contentsOf: vocabularyFile, encoding: .utf8)
        var vocabulary: [String: Int32] = [:]
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true { lines.removeLast() }
        for (index, line) in lines.enumerated() { vocabulary[String(line)] = Int32(index) }
        guard vocabulary.count == 30522, vocabulary["[CLS]"] == 101, vocabulary["[SEP]"] == 102 else {
            throw FilingError.invalidVocabulary
        }
        self.vocabulary = vocabulary
    }

    public func tokens(_ text: String) -> [Int32] {
        var ids: [Int32] = []
        var word: [Unicode.Scalar] = []
        func flush() {
            if !word.isEmpty { append(word, to: &ids); word.removeAll(keepingCapacity: true) }
        }
        for scalar in Self.cleaned(text).decomposedStringWithCanonicalMapping.unicodeScalars {
            if Self.contains(TokenizerTables.removed, scalar) { continue }
            for lowered in scalar.properties.lowercaseMapping.unicodeScalars {
                if Self.contains(TokenizerTables.space, lowered) {
                    flush()
                } else if Self.contains(TokenizerTables.split, lowered) {
                    flush()
                    append([lowered], to: &ids)
                } else {
                    word.append(lowered)
                }
            }
        }
        flush()
        return ids
    }

    /// Controls go before decomposition and ideographs are set apart, as BERT's normalizer does.
    private static func cleaned(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if contains(TokenizerTables.space, scalar) {
                out.append(" ")
            } else if contains(TokenizerTables.removed, scalar), scalar.properties.generalCategory != .nonspacingMark {
                continue
            } else if contains(TokenizerTables.split, scalar) {
                out.append(" "); out.append(scalar); out.append(" ")
            } else {
                out.append(scalar)
            }
        }
        return String(out)
    }

    /// Binary search over sorted inclusive [low, high] pairs.
    private static func contains(_ ranges: [UInt32], _ scalar: Unicode.Scalar) -> Bool {
        var low = 0
        var high = ranges.count / 2
        while low < high {
            let middle = (low + high) / 2
            if ranges[2 * middle + 1] < scalar.value { low = middle + 1 } else { high = middle }
        }
        return 2 * low < ranges.count && ranges[2 * low] <= scalar.value
    }

    private func append(_ word: [Unicode.Scalar], to ids: inout [Int32]) {
        guard word.count <= 100 else { ids.append(Self.unknown); return }
        var pieces: [Int32] = []
        var start = 0
        while start < word.count {
            var end = word.count
            var found: Int32?
            while end > start {
                var candidate = String.UnicodeScalarView()
                if start > 0 { candidate.append("#"); candidate.append("#") }
                candidate.append(contentsOf: word[start..<end])
                let key = String(candidate)
                if let id = vocabulary[key] { found = id; break }
                end -= 1
            }
            guard let found else { ids.append(Self.unknown); return }
            pieces.append(found)
            start = end
        }
        ids.append(contentsOf: pieces)
    }
}
