import Foundation
@testable @_spi(Helper) import FleckCleanup

enum Parity {
    struct Final: Decodable {
        let raw: String
        let proposal: String?
        let rules: String?
        let destination: String?
        let saved: String
        let how: String
        let issues: [[String]]
    }

    struct Text: Decodable {
        let text: String
        let polish: String
        let settle: String
        let light: String
        let parse: [[Item]]
    }

    enum Item: Decodable, Equatable {
        case number(Int), text(String), list([String])
        init(from decoder: Decoder) throws {
            let box = try decoder.singleValueContainer()
            if let number = try? box.decode(Int.self) {
                self = .number(number)
            } else if let text = try? box.decode(String.self) {
                self = .text(text)
            } else {
                self = .list(try box.decode([String].self))
            }
        }
    }

    struct Diff: Decodable {
        let raw: String
        let output: String
        let lost: [String]
        let added: [String]
    }

    static func same(_ a: [String], _ b: [String]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
    }

    static func each<Row: Decodable>(_ url: URL, _ matches: (Row) -> String?) throws {
        var rows = 0
        var different = 0
        for line in try Data(contentsOf: url).split(separator: 0x0A) {
            rows += 1
            if let detail = matches(try JSONDecoder().decode(Row.self, from: Data(line))) {
                different += 1
                if different <= 8 { print(String(decoding: line, as: UTF8.self).prefix(1200), "\n  swift:", detail) }
            }
        }
        print(url.lastPathComponent, "rows", rows, "different", different)
    }

    static func flat(_ item: Item) -> [String] {
        switch item {
        case .number(let number): ["\(number)"]
        case .text(let text): [text]
        case .list(let list): list
        }
    }

    static func run(_ folder: URL) throws {
        let names = ["rules-plain": "rulesPlain", "rules-unchecked": "rulesUnchecked"]
        try each(folder.appendingPathComponent("final.jsonl")) { (row: Final) in
            let got = Checker.final(row.raw, row.proposal ?? "", row.rules ?? "", row.destination)
            let issues = got.issues.flatMap { [$0.kind, $0.why] }
            return same([got.text, got.source.rawValue] + issues, [row.saved, names[row.how] ?? row.how] + row.issues.flatMap(\.self))
                ? nil : "\(got.text) | \(got.source) | \(issues)"
        }
        try each(folder.appendingPathComponent("text.jsonl")) { (row: Text) in
            let parsed = Values.parse(row.text).flatMap { value in
                ["\(value.start)", "\(value.end)", value.kind]
                    + value.forms.sorted { $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) } + [value.text]
            }
            let got = [Polish.polish(row.text), Checker.settle(row.text), Checker.light(row.text)]
            return same(got + parsed, [row.polish, row.settle, row.light] + row.parse.flatMap { $0.flatMap(flat) }) ? nil : "\(got) \(parsed)"
        }
        try each(folder.appendingPathComponent("diff.jsonl")) { (row: Diff) in
            let got = Values.diff(row.raw, row.output)
            return same(got.missing.map(\.text) + ["|"] + got.extra.map(\.text), row.lost + ["|"] + row.added)
                ? nil : "\(got.missing.map(\.text)) \(got.extra.map(\.text))"
        }
    }
}
