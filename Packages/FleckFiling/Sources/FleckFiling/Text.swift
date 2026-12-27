import Foundation

/// Text rules that must behave like the Python reference, code point for code point.
public enum FilingText {
    static func isSpace(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x09...0x0D, 0x1C...0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000: true
        default: false
        }
    }

    static func words(_ text: String) -> [String] {
        text.unicodeScalars.split(whereSeparator: isSpace).map { String(String.UnicodeScalarView($0)) }
    }

    static func trimmed(_ text: String) -> String {
        var scalars = Substring(text).unicodeScalars
        while let first = scalars.first, isSpace(first) { scalars.removeFirst() }
        while let last = scalars.last, isSpace(last) { scalars.removeLast() }
        return String(Substring(scalars))
    }

    static func casefolded(_ text: String) -> String {
        let folded = text.folding(options: .caseInsensitive, locale: nil)
        guard folded.unicodeScalars.contains(where: { cherokee($0) != nil }) else { return folded }
        return String(String.UnicodeScalarView(folded.unicodeScalars.map { cherokee($0) ?? $0 }))
    }

    /// Where Foundation's folding differs from full case folding.
    private static func cherokee(_ s: Unicode.Scalar) -> Unicode.Scalar? {
        switch s.value {
        case 0xAB70...0xABBF: Unicode.Scalar(s.value - 0xAB70 + 0x13A0)
        case 0x13F8...0x13FD: Unicode.Scalar(s.value - 8)
        // Old Cyrillic letter forms fold to the ordinary letters.
        case 0x1C80...0x1C88: Unicode.Scalar([0x432, 0x434, 0x43E, 0x441, 0x442, 0x442, 0x44A, 0x463, 0xA64B][Int(s.value - 0x1C80)])
        default: nil
        }
    }

    /// NFKC, case fold, straight apostrophes, single spaces.
    public static func normalized(_ text: String) -> String {
        let folded = casefolded(text.precomposedStringWithCompatibilityMapping)
        var out = String.UnicodeScalarView()
        var pendingSpace = false
        for scalar in folded.unicodeScalars {
            if isSpace(scalar) {
                pendingSpace = !out.isEmpty
                continue
            }
            if pendingSpace { out.append(" "); pendingSpace = false }
            out.append(scalar == "\u{2019}" ? "'" : scalar)
        }
        return String(out)
    }

    static func same(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.elementsEqual(b.unicodeScalars)
    }

    static func precedes(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.lexicographicallyPrecedes(b.unicodeScalars)
    }

    /// Splits after ".", "!", "?" or ";" when white space follows.
    static func sentences(_ line: String) -> [String] {
        var out: [String] = []
        var current = String.UnicodeScalarView()
        var previous: Unicode.Scalar?
        var skipping = false
        for scalar in line.unicodeScalars {
            if skipping {
                if isSpace(scalar) { continue }
                skipping = false
            } else if isSpace(scalar), let previous, ".!?;".unicodeScalars.contains(previous) {
                out.append(String(current))
                current.removeAll()
                skipping = true
                continue
            }
            current.append(scalar)
            previous = scalar
        }
        out.append(String(current))
        return out
    }

    private static let stopWords: Set<String> = Set("""
    a about after again against all already also am an and any are around as ask at back be been before
    being but by can check could day did do does done down each else even every few find first for from get go going
    good got had has have he her here him his how i if in into is it its just keep last later let like make me might more
    most my need new next not now of off on one only or other our out over please put really remember remind right said
    say see send she should so some still take tell than that the their them then there these they this those through time
    to today tomorrow too up us use want was we week well were what when where which who why will with would yeah yes
    you your um uh actually add note update don didn doesn ll ve re sure something thing stuff same much very bit
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Content-word stems used by the hold checks.
    static func terms(_ text: String) -> Set<String> {
        var result: Set<String> = []
        var word: [UInt8] = []
        func flush() {
            defer { word.removeAll(keepingCapacity: true) }
            guard word.count > 1 else { return }
            let raw = String(decoding: word, as: UTF8.self)
            guard !stopWords.contains(raw) else { return }
            result.insert(stem(raw))
        }
        for scalar in casefolded(text).unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                word.append(UInt8(scalar.value))
            } else {
                flush()
            }
        }
        flush()
        return result
    }

    private static func stem(_ input: String) -> String {
        var w = input
        if w.hasSuffix("ies"), w.count > 4 { return String(w.dropLast(3)) + "y" }
        if w.hasSuffix("s"), w.count > 3, !(w.hasSuffix("ss") || w.hasSuffix("is") || w.hasSuffix("us")) { w.removeLast() }
        if w.hasSuffix("ing"), w.count > 5 { w.removeLast(3) } else if w.hasSuffix("ed"), w.count > 4 { w.removeLast(2) }
        if w.hasSuffix("e"), w.count > 3 { w.removeLast() }
        return w
    }

    // Python's \w and \b treat letters, numbers and "_" as word characters; ICU's defaults also count marks.
    private static let holdPattern: NSRegularExpression = {
        let word = #"[\p{L}\p{N}_]"#
        let open = "(?<!\(word))"
        let close = "(?!\(word))"
        let phrases = [
            "inbox", "scratch that", "i meant", "never ?mind", "wait no", "not that", "i mean", "correction",
            "(?:add|append|file|move|save|write|log) (?:it |this |that )?(?:in|into|under|to)",
            "(?:don't|do not|dont|never) (?:add|file|save|move|log)",
            #"(?:the|my|a) [\p{L}\p{N}_ -]{1,45} (?:note|notebook)"#,
            "switching topics", "one more thing", "separately",
        ].joined(separator: "|")
        return try! NSRegularExpression(pattern: "\(open)(?:\(phrases))\(close)", options: .caseInsensitive)
    }()

    static func hasSpokenIntent(_ normalizedText: String) -> Bool {
        holdPattern.firstMatch(in: normalizedText, range: NSRange(normalizedText.startIndex..., in: normalizedText)) != nil
    }
}
