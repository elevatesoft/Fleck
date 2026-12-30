/// Splits one note into pieces that each fit the models.
struct PieceSplitter {
    let tokenizer: WordPieceTokenizer

    static let pieceTokens = 200
    static let headWords = 20
    static let titleTokens = 100

    struct Piece {
        let tokens: [Int32]
        /// Title and text together, as the cross-encoder reads them.
        let pair: [Int32]
    }

    func pieces(title rawTitle: String, body: String) -> [Piece] {
        var title = FilingText.normalized(rawTitle)
        if !title.isEmpty, tokenizer.tokens(title).count > Self.titleTokens {
            title = clip(title, limit: Self.titleTokens, words: Self.titleTokens)
        }
        let flat = FilingText.normalized(body)
        if flat.isEmpty || FilingText.same(flat, title) || FilingText.terms(flat).isEmpty { return [] }
        return chunks(title: title, body: body).compactMap { chunk in
            let text = FilingText.normalized(chunk)
            if text.isEmpty || FilingText.terms(text).isEmpty { return nil }
            return Piece(tokens: tokenizer.tokens(text),
                         pair: tokenizer.tokens(title.isEmpty ? text : title + ". " + text))
        }
    }

    private func clip(_ text: String, limit: Int, words: Int) -> String {
        var parts = Array(FilingText.words(text).prefix(words))
        while !parts.isEmpty, tokenizer.tokens(FilingText.normalized(parts.joined(separator: " "))).count > limit {
            parts.removeLast()
        }
        return parts.joined(separator: " ")
    }

    func chunks(title: String, body: String) -> [String] {
        func size(_ text: String) -> Int {
            tokenizer.tokens(title + ". " + FilingText.normalized(text)).count
        }
        if size(body) <= Self.pieceTokens { return [body] }
        var out: [String] = []
        var head = ""
        var current: [String] = []
        var lead: String { head.isEmpty ? "" : head + ". " }
        func flush() {
            if !current.isEmpty { out.append(lead + current.joined(separator: " ")) }
            current.removeAll()
        }
        func add(_ piece: String) {
            if !current.isEmpty, size(lead + (current + [piece]).joined(separator: " ")) > Self.pieceTokens { flush() }
            current.append(piece)
        }
        for rawLine in body.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = FilingText.trimmed(String(String.UnicodeScalarView(rawLine)))
            if line.isEmpty { continue }
            if line.unicodeScalars.first == "#" {
                flush()
                head = String(String.UnicodeScalarView(line.unicodeScalars.drop { $0 == "#" || $0 == " " }))
                if tokenizer.tokens(FilingText.normalized(head.isEmpty ? "x" : head)).count > Self.headWords * 2 {
                    head = clip(head, limit: Self.headWords * 2, words: Self.headWords)
                }
                continue
            }
            for sentence in FilingText.sentences(line) {
                if size(lead + sentence) <= Self.pieceTokens {
                    add(sentence)
                    continue
                }
                flush()
                for word in FilingText.words(sentence) where size(lead + word) <= Self.pieceTokens {
                    add(word)
                }
                flush()
            }
        }
        flush()
        return out
    }
}
