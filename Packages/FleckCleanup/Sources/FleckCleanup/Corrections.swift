import Foundation

extension Checker {
    private static let leadIn = Words.set("let's lets instead just rather only better")
    private static let clause = Words.set("and but so because though although then")
    private static let strongCue = Words.set("no nope scratch strike rather correction")
    private static let pointing = Words.set("it's its they're theyre that's thats")
    private static let small = Words.set("a an the my his her our their to at on in for with from by")
    private static let anotherNumber = Pattern(",? (?:and|or) [0-9]|, [0-9]")

    static func base(_ word: String) -> String { String(word.prefix { $0 != "'" }) }

    static func chain(_ text: String, _ values: [Value], _ value: Value) -> (start: Int, end: Int) {
        let dated: Set = ["number", "ordinal", "month", "pair"]
        func tied(_ p: Value, _ q: Value) -> Bool {
            let gap = text.cut(p.end, q.start).lowercased()
            return ["-", "–", " by ", " x "].contains(gap)
                || (gap == " of " || gap == " ") && dated.contains(p.kind) && q.kind == "month"
                || (gap == " " || gap == " the ") && p.kind == "month" && dated.contains(q.kind)
        }
        guard let at = values.firstIndex(where: { $0.start == value.start }) else { return (value.start, value.end) }
        var low = at
        while low > 0, tied(values[low - 1], values[low]) { low -= 1 }
        var high = at
        while high + 1 < values.count, tied(values[high], values[high + 1]) { high += 1 }
        return (low == at ? value.start : values[low].start, high == at ? value.end : values[high].end)
    }

    static func unchanged(_ ops: [EditOp]) -> Set<Int> {
        Set(ops.filter { $0.tag == .equal }.flatMap { Array($0.i..<$0.k) })
    }

    static func repaired(
        _ raw: String, _ a: [String], _ b: [String], _ rs: SplitText, _ stemsA: [String], _ stemsB: Set<String>, _ kept: Set<Int>,
        _ rawValues: [Value], _ outValues: [Value], _ missing: [Value]
    ) -> (words: Set<Int>, values: Set<Int>) {
        let n = a.count
        let spans = rs.spans
        let gaps = rs.gaps
        var words: Set<Int> = []
        var values: Set<Int> = []
        var position = 0
        while let (j, e) = cue(a, gaps, position, n) {
            position = e
            if j == 0 || e >= n { continue }
            if (j..<e).contains(where: { kept.contains($0) && ["no", "sorry", "wait", "actually", "scratch", "correction"].contains(a[$0]) }) { continue }
            var s = j
            while s > 0, j - s < 16, !gaps[s].hasAny(".?!;") { s -= 1 }
            var q = e
            if a[e] == "not", let stop = ((e + 1)..<max(e + 1, min(n, e + 5))).first(where: { gaps[$0].hasAny(",.;") }),
                a[(e + 1)..<stop].contains(where: { Words.isContent($0) && a[s..<j].contains($0) }) {
                q = stop
                let denied = a[(e + 1)..<stop]
                if denied.contains(where: { word in
                    Words.isContent(word) && a[s..<j].contains(word)
                        && b.count { $0 == word } >= a.count { $0 == word } - denied.count { $0 == word }
                }) {
                    continue
                }
            }
            let limit = min(n, q + 12)
            let f = ((q + 1)..<max(q + 1, limit)).first { x in
                gaps[x].unicodeScalars.contains { !" -\u{2010}\u{2011}–".unicodeScalars.contains($0) } || clause.contains(a[x])
            } ?? limit
            func inside(_ value: Value, _ low: Int, _ high: Int) -> Bool {
                low < high && spans[low].lowerBound <= value.start && value.start < spans[high - 1].upperBound
            }
            let newValues = rawValues.filter { inside($0, q, f) }
            func isValue(_ p: Int) -> Bool {
                rawValues.contains { spans[p].lowerBound < $0.end && spans[p].upperBound > $0.start }
            }
            let after = (q..<f).filter { Words.isContent(a[$0]) && !leadIn.contains(a[$0]) && !isValue($0) }
            var last = j - 1
            while last > s, clause.contains(a[last]) { last -= 1 }
            let start = stride(from: last, to: s, by: -1).first { gaps[$0].hasAny(",:") || clause.contains(a[$0]) } ?? s
            func lives(_ p: Int) -> Bool {
                kept.contains(p) || stemsB.contains(stemsA[p])
                    && !a.indices.contains { $0 != p && !(start <= $0 && $0 < j) && kept.contains($0) && stemsA[$0] == stemsA[p] }
            }
            if after.isEmpty && newValues.isEmpty || !after.allSatisfy(lives)
                || !newValues.allSatisfy({ value in outValues.contains { value.matches($0) } }) {
                continue
            }
            if let first = newValues.first, lowHigh.found(in: raw.cut(first.end).lowercased()) { continue }
            let strong = a[j..<e].contains(where: strongCue.contains) || a[q..<f].contains("instead")
            let points = pointing.contains(a[q]) && after.count + newValues.count == 1
            if subjects.contains(base(a[q])), !strong, !points { continue }
            let gone = (s..<j).filter { Words.isContent(a[$0]) && !stemsB.contains(stemsA[$0]) && !isValue($0) }
            let old = rawValues.filter { inside($0, s, j) }
            let oldEnd = old.map(\.end).max() ?? 0
            if !newValues.isEmpty, after.isEmpty, gone.contains(where: { spans[$0].lowerBound < oldEnd }) { continue }
            let owners = Set(a[s..<j].map(base))
            if (q..<min(q + 2, f)).contains(where: { a[$0].hasSuffix("'s") && owners.contains(a[$0].cut(0, a[$0].length - 2)) }) { continue }
            if let first = newValues.first, first.start == spans[q].lowerBound,
                missing.contains(where: { value in gone.contains { (value.end...(value.end + 1)).contains(spans[$0].lowerBound) } }),
                noun(raw.cut(first.end)).isEmpty {
                continue
            }
            let swaps = strong && !gone.isEmpty && gone[0] >= start && f - q > 1 && !small.contains(a[q]) && !rs.words[q].startsUpper
            guard swaps || gone.count <= max(1, after.count) else { continue }
            words.formUnion(gone)
            if swaps { words.formUnion(start..<j) }
            words.formUnion(j..<q)
            words.formUnion((q..<f).filter { leadIn.contains(a[$0]) })
            let lost = missing.filter { value in
                if inside(value, s, f) {
                    return value.start < spans[j - 1].upperBound || old.contains { $0.text.lowercased() == value.text.lowercased() }
                }
                return value.start >= spans[f - 1].upperBound && old.contains(where: value.matches)
                    && !missing.contains { value.matches($0) && old.contains($0) }
            }
            let anchored = lost.contains { value in newValues.contains(where: value.matches) }
            var left = newValues
            for value in lost.reversed() {
                guard let at = left.firstIndex(where: value.matches) ?? left.firstIndex(where: { compatible(value, $0) }) else { continue }
                if !anchored, old.contains(where: { $0.start >= value.end && compatible(value, $0) && !lost.contains($0) }) { continue }
                left.remove(at: at)
                values.insert(value.start)
            }
        }
        for (x, y) in zip(rawValues, rawValues.dropFirst()) where raw.cut(x.end, y.start) == ", " && y.text.contains(":") {
            if x.text == String(y.text.prefix { $0 != ":" }), anotherNumber.groups(in: raw.cut(y.end), anchored: true) == nil {
                values.insert(x.start)
            }
        }
        return (words, values)
    }

    private static let grouping = Words.set("for after before with during until about because of")
    private static let placing = Words.set("at on in to from by")
    private static let softCue = Words.set("actually well oh um uh er rather that it")

    static func unsure(_ raw: String, _ saved: String) -> Bool {
        let rs = SplitText(raw)
        let a = keys(rs)
        let b = keys(SplitText(saved))
        let n = a.count
        let spans = rs.spans
        let gaps = rs.gaps
        let stemsA = a.map(Words.stem)
        let stemsB = Set(b.map(Words.stem))
        let missing = Values.diff(raw, saved).missing
        let values = Values.parse(raw)
        let now = Values.parse(saved)
        let kept = unchanged(align(rs, a, b))
        func countA(_ word: String) -> Int { a.count { $0 == word } }
        func countB(_ word: String) -> Int { b.count { $0 == word } }
        var position = 0
        while let (j, e) = cue(a, gaps, position, n) {
            position = e
            let words = Set(a[j..<e]).subtracting(softCue)
            if j == 0 || e >= n || words.isEmpty
                || words == ["i", "mean"] && (!gaps[e].strippedOfSpace.isEmpty || subjects.contains(base(a[e])))
                || words.contains(where: { countB($0) >= countA($0) })
                || words.isSubset(of: ["wait", "hold", "on"]) && ["and", "but", "or", "so", "is", "are", "was", "were"].contains(a[j - 1]) {
                continue
            }
            var s = j
            while s > 0, j - s < 16, !gaps[s].hasAny(".?!;") { s -= 1 }
            let lost = missing.filter { spans[s].lowerBound <= $0.start && $0.start < spans[j - 1].upperBound }
            var last = j - 1
            while last > s, clause.contains(a[last]) { last -= 1 }
            s = stride(from: last, to: s, by: -1).first { gaps[$0].hasAny(",:") || clause.contains(a[$0]) } ?? s
            let limit = min(n, e + 12)
            let f = ((e + 1)..<max(e + 1, limit)).first { x in
                gaps[x].unicodeScalars.contains { !" -\u{2010}\u{2011}–".unicodeScalars.contains($0) } || clause.contains(a[x])
            } ?? limit
            let before = (s..<j).filter { Words.isContent(a[$0]) }
            let after = (e..<f).filter { Words.isContent(a[$0]) && !leadIn.contains(a[$0]) }
            guard let nearest = before.last, !after.isEmpty, !after.contains(where: { stemsA[$0] == stemsA[nearest] }) else { continue }
            let old = values.filter { spans[s].lowerBound <= $0.start && $0.start < spans[j - 1].upperBound }
            if !b.joined(separator: " ").contains("instead of"), lost.isEmpty,
                old.allSatisfy({ value in now.count(where: value.matches) >= values.count(where: value.matches) }),
                before.allSatisfy({ p in
                    kept.contains(p) || countB(a[p]) >= countA(a[p])
                        || old.contains { $0.start <= spans[p].lowerBound && spans[p].lowerBound < $0.end }
                }) {
                return true
            }
            let gone = before.filter { p in
                !stemsB.contains(stemsA[p]) && !lost.contains { $0.start <= spans[p].lowerBound && spans[p].lowerBound < $0.end }
            }
            if gone.count > 1, a[e..<f].contains(where: { ["one", "ones"].contains($0) && b.contains($0) }) { return true }
            if a[e..<min(f, e + 6)].contains("it"), b.contains("it"), !before.suffix(3).contains(where: { stemsB.contains(stemsA[$0]) }) {
                return true
            }
            if !before.contains(where: { stemsB.contains(stemsA[$0]) }), subjects.contains(base(a[e])) || leadIn.contains(a[e]) { continue }
            for p in gone + lost.compactMap({ value in spans.firstIndex { $0.upperBound > value.start } }) {
                let q = stride(from: p - 1, through: max(s, p - 4), by: -1).first { grouping.contains(a[$0]) || placing.contains(a[$0]) }
                if let q, grouping.contains(a[q]), countB(a[q]) < countA(a[q]), !a[e..<f].contains(a[q]) { return true }
            }
            if lost.contains(where: { $0.kind == "month" }),
                !Values.parse(raw.cut(spans[e].lowerBound, spans[f - 1].upperBound)).contains(where: { $0.kind == "month" }) {
                return true
            }
            if money.contains(where: { $0.1.found(in: raw) && !$0.1.found(in: saved) }) { return true }
        }
        return false
    }

    static func hung(_ raw: String, _ value: Value, _ rawValues: [Value], _ missing: [Value]) -> Bool {
        func counts(_ value: Value) -> Bool { value.kind == "number" || value.kind == "time" }
        guard value.kind == "day-word", let at = rawValues.firstIndex(of: value),
            let time = rawValues.first(where: {
                $0.end < value.start && counts($0) && [" in the ", " at "].contains(raw.cut($0.end, value.start).lowercased())
            })
        else { return false }
        return !missing.contains(time) && !rawValues.prefix(at + 3).contains { $0.start > value.end && counts($0) }
    }

    static func orphaned(_ a: [String], _ gaps: [String], _ stemsA: [String], _ stemsB: Set<String>, _ kept: Set<Int>) -> String? {
        guard let (j, e) = cue(a, gaps, 0, a.count), j > 0, e < a.count, !(j..<e).contains(where: kept.contains),
            let p = (e..<min(a.count, e + 4)).first(where: { ["him", "her", "them", "their", "his"].contains(a[$0]) }),
            kept.contains(p), !(e..<p).contains(where: { $0 > e + 1 && Words.isContent(a[$0]) })
        else { return nil }
        let last = (0..<j).filter { Words.isContent(a[$0]) }.suffix(3)
        guard let nearest = last.last, !last.contains(where: { stemsB.contains(stemsA[$0]) }) else { return nil }
        return a[nearest]
    }

    static func routes(_ a: [String]) -> [[String]] {
        a.indices.compactMap { i in
            func next(_ from: Int, _ to: Int, _ matches: (String) -> Bool) -> Int? {
                (from..<max(from, min(a.count, to))).first { matches(a[$0]) }
            }
            guard a[i] == "from", let x = next(i + 1, i + 4, Words.isContent), let to = next(x + 1, x + 5, { $0 == "to" }),
                let y = next(to + 1, to + 4, Words.isContent)
            else { return nil }
            return [a[x], a[y]]
        }
    }
}
