import Foundation
@testable @_spi(Helper) import FleckCleanup

struct Row: Codable {
    let a: String
    let b: String
    let rules: String?
    let dest: String?
}

struct Dump: Codable {
    struct Item: Codable {
        let start: Int
        let end: Int
        let kind: String
        let forms: [String]
        let text: String
    }
    let words: [String]
    let gaps: [String]
    let spans: [[Int]]
    let stems: [String]
    let content: [Bool]
    let values: [Item]
    let missing: [String]
    let extra: [String]
    let ops: [[String]]
    let saved: String
    let source: String
    let issues: [[String]]
}

if CommandLine.arguments.count == 7, CommandLine.arguments[1] == "bench" {
    try await Bench.run(Array(CommandLine.arguments.dropFirst(2)))
    exit(0)
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "parity" {
    try Parity.run(URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

while let line = readLine() {
    let row = try JSONDecoder().decode(Row.self, from: Data(line.utf8))
    let split = SplitText(row.a)
    let keys = split.words.map(Words.key)
    let diff = Values.diff(row.a, row.b)
    let final = Checker.final(row.a, row.b, row.rules ?? "", row.dest)
    let dump = Dump(
        words: split.words, gaps: split.gaps, spans: split.spans.map { [$0.lowerBound, $0.upperBound] },
        stems: keys.map(Words.stem), content: keys.map(Words.isContent),
        values: Values.parse(row.a).map { .init(start: $0.start, end: $0.end, kind: $0.kind, forms: $0.forms.sorted { $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) }, text: $0.text) },
        missing: diff.missing.map(\.text), extra: diff.extra.map(\.text),
        ops: Alignment.align(keys, SplitText(row.b).words.map(Words.key)).map { [$0.tag.rawValue, "\($0.i)", "\($0.k)", "\($0.u)", "\($0.v)"] },
        saved: final.text, source: final.source.rawValue, issues: final.issues.map { [$0.kind, $0.why] })
    FileHandle.standardOutput.write(try JSONEncoder().encode(dump) + Data("\n".utf8))
}
