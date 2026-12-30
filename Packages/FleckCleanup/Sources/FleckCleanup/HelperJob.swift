@_spi(Helper) public struct HelperJob: Codable, Sendable {
    public let id: String
    let raw: String
    let rules: String
    let destination: String?

    init(id: String, request: CleanupRequest) {
        self.id = id
        raw = request.raw
        rules = request.rules
        destination = request.destination
    }

    public var isWithinLimit: Bool { CleanupPrompt.wordCount(raw) <= CleanupPrompt.wordLimit }
    public var prompt: String { CleanupPrompt.text(raw: raw, destination: destination) }
    public var passage: String { CleanupPrompt.quoted(raw) }
    public var maxTokens: Int { CleanupPrompt.maxTokens(raw) }

    public func reply(to output: String) -> HelperReply {
        guard let written = CleanupPrompt.parse(output) else { return HelperReply(id: id, output: output) }
        let saved = Checker.final(raw, written, rules, destination)
        return HelperReply(id: id, output: output, text: saved.text, source: saved.source, issues: saved.issues.map(\.kind))
    }
}

@_spi(Helper) public struct HelperReply: Codable, Sendable {
    var ready: Bool?
    var id: String?
    var output: String?
    var text: String?
    var source: CleanupResult.Source?
    var issues: [String]?
    var error: String?

    public static let ready = HelperReply(ready: true)
    public static func failed(_ id: String, _ error: String) -> HelperReply { HelperReply(id: id, error: error) }
}
