import Foundation

struct Pattern: @unchecked Sendable {
    private let regex: NSRegularExpression

    init(_ pattern: String, ignoringCase: Bool = false) {
        var options: NSRegularExpression.Options = .useUnixLineSeparators
        if ignoringCase { options.insert(.caseInsensitive) }
        regex = try! NSRegularExpression(pattern: Self.english(pattern), options: options)
    }

    private static func english(_ pattern: String) -> String {
        let word = "A-Za-z0-9_"
        let edge = "(?:(?<=[\(word)])(?![\(word)])|(?<![\(word)])(?=[\(word)]))"
        var out = ""
        var escaped = false
        var inClass = false
        for character in pattern {
            if escaped {
                escaped = false
                switch character {
                case "b": out += edge
                case "w": out += inClass ? word : "[\(word)]"
                case "s": out += inClass ? " \\t-\\r" : "[ \\t-\\r]"
                default: out += "\\" + String(character)
                }
            } else if character == "\\" {
                escaped = true
            } else {
                if character == "[" { inClass = true }
                if character == "]" { inClass = false }
                out.append(character)
            }
        }
        return out
    }

    func groups(in text: String, anchored: Bool = false) -> [String]? {
        let whole = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, options: anchored ? .anchored : [], range: whole).map { Self.groups($0, text) }
    }

    func found(in text: String) -> Bool { groups(in: text) != nil }

    func ranges(in text: String) -> [Range<Int>] {
        let scalars = text.unicodeScalars
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            let start = scalars.distance(from: scalars.startIndex, to: range.lowerBound)
            return start..<(start + scalars.distance(from: range.lowerBound, to: range.upperBound))
        }
    }

    func replace(in text: String, limit: Int = .max, _ body: ([String]) -> String) -> String {
        replacePlaced(in: text, limit: limit) { groups, _ in body(groups) }
    }

    func replacePlaced(in text: String, limit: Int = .max, _ body: ([String], _ isAtStart: Bool) -> String) -> String {
        var out = String.UnicodeScalarView()
        var last = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).prefix(limit) {
            guard let range = Range(match.range, in: text) else { continue }
            out.append(contentsOf: text.unicodeScalars[last..<range.lowerBound])
            out.append(contentsOf: body(Self.groups(match, text), match.range.location == 0).unicodeScalars)
            last = range.upperBound
        }
        out.append(contentsOf: text.unicodeScalars[last...])
        return String(out)
    }

    func removed(from text: String) -> String { replace(in: text) { _ in "" } }

    private static func groups(_ match: NSTextCheckingResult, _ text: String) -> [String] {
        (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text.unicodeScalars[$0]) } ?? "" }
    }
}

extension String {
    var length: Int { unicodeScalars.count }
    var startsLower: Bool { unicodeScalars.first?.properties.isLowercase ?? false }
    var startsUpper: Bool { unicodeScalars.first?.properties.isUppercase ?? false }

    var capitalizedFirst: String {
        guard let first = unicodeScalars.first else { return "" }
        return first.properties.uppercaseMapping + cut(1)
    }

    func cut(_ from: Int, _ to: Int = .max) -> String {
        guard to > max(0, from) else { return "" }
        return String(scalars: unicodeScalars.dropFirst(max(0, from)).prefix(to - max(0, from)))
    }

    func hasAny(_ characters: String) -> Bool { unicodeScalars.contains { characters.unicodeScalars.contains($0) } }
}
