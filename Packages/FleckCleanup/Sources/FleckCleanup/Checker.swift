import Foundation

struct Issue: Equatable {
    enum Place: Equatable {
        case none
        case edit(Int)
        case gap(Int, Int)
        case end(String)
    }

    let kind: String
    let place: Place
    let why: String

    init(_ kind: String, _ place: Place, _ why: String = "") {
        self.kind = kind
        self.place = place
        self.why = why
    }
}

enum Checker {
    private static let synonyms: [Set<String>] = [
        "call ring phone",
        "gimme give",
        "mister mr",
        "missus misses mrs",
        "doctor dr",
        "saint st",
        "till until",
        "sorry correction",
        "cm centimeters centimetres centimeter centimetre",
        "mm millimeters millimetres",
        "ml milliliters millilitres",
        "km kilometers kilometres",
        "kg kilos kilograms kilogram",
        "g grams gram",
        "m meters metres",
        "l liters litres",
        "lb lbs pounds pound",
        "oz ounces ounce",
        "bit little slightly",
        "gone been",
        "one person someone somebody",
        "says said say",
        "think reckon guess",
        "though but although",
        "minutes mins min minute",
        "hours hrs hr hour",
        "daily day",
        "collect pick",
        "anymore longer",
        "come arrive coming arriving",
        "get take fetch grab",
        "need must should have ought",
        "go take",
        "etc so on",
        "large big",
        "start begin",
        "buy get",
        "mum mom",
        "kids children",
        "really very"
    ].map(Words.set)
    private static let unitSigns = ["dollar": "$", "buck": "$", "pound": "£", "quid": "£", "euro": "€", "percent": "%", "cent": "¢"]
    private static let reason = Words.set("because since as so for due reason why given")
    private static let questionWords = Words.set("what where when why how who which")
    private static let contrast = Words.set("though although yet only still except however whereas while no not and")
    private static let auxiliary = Words.set("is are was were am do does did can could will would should shall has have had may isn't aren't don't doesn't didn't can't won't")
    private static let flips: Set<[String]> = {
        let bothWays = ["on off", "in out", "up down", "from to", "or and", "before after", "with without", "should must", "was is", "were are"]
        let oneWay = ["from for", "if when", "had has", "had have", "would will"]
        let pairs = (bothWays + oneWay).map { $0.split(separator: " ").map(String.init) }
        return Set(pairs + pairs.prefix(bothWays.count).map { $0.reversed() })
    }()
    static let money = [("$", Pattern(#"\$|\b(?:dollars?|bucks?)\b"#, ignoringCase: true)),
        ("£", Pattern(#"£|\b(?:pounds?|quid)\b"#, ignoringCase: true)), ("€", Pattern(#"€|\beuros?\b"#, ignoringCase: true))]
    private static let minusBefore = Pattern(#"(?:^|\s)[-−][0-9]|\bminus \w"#)
    private static let minusAfter = Pattern(#"[-−–]\s?[0-9]|\bminus\b"#)
    private static let percent = Pattern(#"%|\bper ?cent\b"#)
    private static let filing = Words.set("put file add save write keep under in to for on note notes this it about the my a regarding re")
    private static let subordinate = Words.set("if when whenever unless until because since while although though once after before")
    static let subjects = Words.set("i he she we they you it i'd he'd she'd we'd they'd i've we've they've")
    private static let person: [String: String] = {
        var table: [String: String] = [:]
        for (person, words) in ["1": "i me my mine myself", "1p": "we us our ours", "2": "you your yours",
            "3m": "he him his", "3f": "she her hers", "3p": "they them their theirs"] {
            for word in Words.set(words) { table[word] = person }
        }
        return table
    }()
    private static let asking = Words.set("is are was were am do does did can could will would should shall may might have has had what where when who whose which why how did isn't aren't don't didn't doesn't can't won't wouldn't couldn't any anyone right")
    static let quoteMarks = "\"“”«»"
    private static let aside = Pattern(#"^(?:(?:hey|hi|hello|hold on|hang on|let me (?:check|think|see)|wait|what|what did (?:she|he|they|i) call it|what s it called|and i quote|i quote|quote|unquote|end quote|new note|note|note to self|full stop|period|comma|question mark|oh|you know|i don t know|let s see|let s say|how do i (?:put|say) (?:it|this)|what i d say is|what i mean is|the thing is|as i said|like i said|yes|no|yeah|okay|ok|so|well|and|but|a|an|the|um|uh|er|right|it s|is|i mean|sort of|kind of)(?: |$))+$"#)
    private static let others = Pattern(#"\b(?:we|you|they|he|she) (?:should|needs? to|have to|has to|must|ought to|ve got to|s got to|gotta|could|can)\b|\bsupposed to\b"#)
    static let lowHigh = Pattern(#"\b(?:lower|higher|former|latter|original|earlier|previous|cheaper) (?:one|figure|number|price|quote|amount|time)\b|\bagain\b"#)
    private static let says = Pattern(#"\b(?:said|says|say|saying|goes|going|went|asked|asks|thought|think|thinking|thinks|like|told|yelled|shouted|wrote|texted|called|calls|named|word|words|sign|line|were|was|is|it|after|means|reads|see)\b[^.?!“"]{0,24}$"#, ignoringCase: true)
    private static let restatement = Pattern(#"^[\s,.…—–-]*(?:um|uh|er)?[\s,.…—–-]*(?:the |at |on )?$"#)
    private static let nounAfter = Pattern("[ -]([a-zA-Z]+)")
    private static let quoted = Pattern("“[^“”]*”|\"[^\"]*\"")
    private static let denied = Pattern(#"(?:n't|not|never)\b[^.?!]{0,16}$"#)
    private static let contrasted = Pattern(#"[,.]? (?:but|just|or)\b"#)
    private static let spokenQuote = Pattern(#"\b(?:un)?quote\b"#)
    private static let speaker = Pattern(#"(?:he|she|they)\b"#)

    static func keys(_ split: SplitText) -> [String] { split.words.map(Words.key) }

    private static func alike(_ word: String, _ others: Set<String>) -> Bool {
        synonyms.contains { $0.contains(word) && !$0.isDisjoint(with: others) }
    }

    private static func slice<T>(_ list: [T], _ from: Int, _ to: Int) -> ArraySlice<T> {
        let low = min(max(from, 0), list.count)
        return list[low..<max(low, min(to, list.count))]
    }

    static func align(_ raw: SplitText, _ a: [String], _ b: [String]) -> [EditOp] {
        let back = Alignment.align(a.reversed(), b.reversed()).reversed().map {
            EditOp(tag: $0.tag, i: a.count - $0.k, k: a.count - $0.i, u: b.count - $0.v, v: b.count - $0.u)
        }
        let forward = Alignment.align(a, b)
        return forward.count < back.count && cue(a, raw.gaps, 0, a.count) == nil ? forward : back
    }

    private static let noContext = Words.set("has have had there's there’s having gets get got gives give asks ask wants want needs need shows show finds find leaves leave requires require")

    private static func noSignal(_ a: [String], _ gaps: [String], _ j: Int) -> Bool {
        guard j > 0, !noContext.contains(a[j - 1]) || !gaps[j].strippedOfSpace.isEmpty else { return false }
        var k = j + 1
        while k < a.count, !gaps[k].hasAny(".!?;:"), ["um", "uh", "er"].contains(a[k]) { k += 1 }
        guard k < a.count, !gaps[k].hasAny(".!?;:") else { return false }
        let signal = a[k]
        let next = k + 1 < a.count && !gaps[k + 1].hasAny(".!?;:") ? a[k + 1] : ""
        let earlier = slice(a, j - 4, j)
        let replacement = Values.parse(slice(a, k + 1, k + 4).joined(separator: " ")).first
        func replacesValue() -> Bool {
            guard let replacement, replacement.start == 0 else { return false }
            return Values.parse(earlier.suffix(3).joined(separator: " ")).contains {
                compatible($0, replacement) && !$0.matches(replacement)
            }
        }
        switch signal {
        case "wait":
            guard !["", "for", "until", "till", "time", "times", "list", "lists", "and", "or", "but"].contains(next) else { return false }
            if (gaps[j].hasAny(",—–") || gaps[k].hasAny(",—–")), next != "to" { return true }
            if gaps[j].hasAny(".!?;:") {
                return gaps[k + 1].hasAny(",—–") && Values.parse(a[j - 1]).first?.kind == "weekday"
                    && replacement?.start == 0 && replacement?.kind == "weekday"
            }
            let later = slice(a, k + 1, k + 5)
            if earlier.contains(where: { later.contains($0) && !scopeArticles.contains($0) && !Words.filler.contains($0) }) {
                return true
            }
            return replacesValue()
        case "sorry":
            return gaps[k + 1].hasAny(",—–:") || gaps[k].hasAny(",—–") || (!gaps[j].hasAny(".!?;:") && replacesValue())
        case "actually", "correction":
            return gaps[k + 1].hasAny(",—–:") || gaps[k].hasAny(",—–")
        default:
            return ["i mean", "scratch that", "make that", "make it"].contains(signal + " " + next)
        }
    }

    static func cue(_ a: [String], _ gaps: [String], _ from: Int, _ to: Int) -> (start: Int, end: Int)? {
        func word(_ at: Int) -> String { at >= 0 && at < a.count ? a[at] : "" }
        func spaced(_ at: Int) -> Bool { !gaps[at].strippedOfSpace.isEmpty }
        func isCounterSignal(_ j: Int) -> Bool {
            let before = word(j - 1)
            let next = word(j + 1)
            switch a[j] {
            case "no":
                return ["said", "says", "say", "is", "a", "the", "was", "to", "with", "got"].contains(before) || gaps[j].hasAny("?")
            case "sorry":
                let clockAM = before == "am" && j >= 3 && j + 2 < a.count
                    && word(j - 3) == next && gaps[j - 2] == ":" && gaps[j + 2] == ":"
                    && Int(next).map { (1...12).contains($0) } == true
                    && Int(word(j - 2)).map { (0...59).contains($0) } == true
                    && Int(word(j + 2)).map { (0...59).contains($0) } == true
                if ["i'm", "so", "say", "said", "was", "very", "feel", "be"].contains(before) || (before == "am" && !clockAM) {
                    return true
                }
                if ["about", "for", "to", "if", "that"].contains(next) { return true }
                return (next == "i" && word(j + 2) != "mean" || ["i'm", "i've", "we", "my"].contains(next))
                    && (j == 0 || Words.filler.contains(before))
            case "wait":
                return ["to", "can't", "cannot", "i'll", "we'll", "must", "should", "could", "will", "the", "a", "long"].contains(before)
                    || ["for", "until", "till", "to"].contains(next)
            default:
                return false
            }
        }
        func hit(_ j: Int) -> Int {
            let next = word(j + 1)
            switch a[j] {
            case "no", "nope":
                return noSignal(a, gaps, j) ? 1 : 0
            case "wait":
                let trailsOff = j > 0 && !spaced(j) && spaced(j + 1) && ["minute", "minutes", "hour", "hours", "day", "days", "week", "weeks", "month", "year", "short", "quick"].contains(word(j - 1))
                return trailsOff ? 0 : 1
            case "sorry", "correction", "actually": return 1
            case "rather": return word(j - 1) == "or" ? 1 : 0
            case "scratch", "strike": return next == "that" ? 2 : 0
            case "make": return next == "that" || next == "it" ? 2 : 0
            case "i": return next == "mean" ? 2 : 0
            case "hold", "hang": return next == "on" && !["to", "for", "until", "till"].contains(word(j + 2)) ? 2 : 0
            default: return 0
            }
        }
        var j = from
        while j < to {
            let length = isCounterSignal(j) ? 0 : hit(j)
            guard length > 0 else {
                j += 1
                continue
            }
            var e = j + length
            while e < a.count {
                if ["sorry", "wait", "actually", "um", "uh", "er", "well", "oh", "rather"].contains(a[e])
                    || (a[e] == "no" && !isCounterSignal(e) && hit(e) > 0) {
                    e += 1
                } else if ["make that", "make it", "i mean", "scratch that", "hold on"].contains(a[e] + " " + word(e + 1)) {
                    e += 2
                } else if a[e] == "it's", word(e + 1) == "it" {
                    e += 1
                } else {
                    break
                }
            }
            return (j, e)
        }
        return nil
    }

    private static func startsWithValue(_ a: [String], _ at: Int) -> Bool {
        guard at < a.count, let first = Values.parse(slice(a, at, at + 3).joined(separator: " ")).first else { return false }
        return first.start < 4
    }

    static func noun(_ text: String) -> String {
        guard let word = nounAfter.groups(in: text, anchored: true)?[1].lowercased(), Words.isContent(word) else { return "" }
        return Words.stem(word)
    }

    static func compatible(_ x: Value, _ y: Value) -> Bool {
        let calendar: Set = ["weekday", "day-word", "month", "ordinal"]
        let number: Set = ["number", "time", "pair", "code", "ordinal"]
        return x.kind == y.kind || calendar.isSuperset(of: [x.kind, y.kind]) || number.isSuperset(of: [x.kind, y.kind])
    }

    private static func explained(
        _ raw: String, _ split: SplitText, _ a: [String], _ value: Value, _ rawValues: [Value], _ outValues: [Value]
    ) -> Bool {
        guard let last = split.spans.lastIndex(where: { $0.lowerBound < value.end && $0.upperBound > value.start }) else { return false }
        func kept(_ value: Value) -> Bool { outValues.contains { value.matches($0) } }
        let high = last + 1
        var position = high
        while let found = cue(a, split.gaps, position, min(a.count, high + 14)) {
            let tail = found.end < a.count ? raw.cut(split.spans[found.end].lowerBound) : ""
            let tailValues = Values.parse(tail)
            let between = rawValues.contains {
                $0.start >= value.end && $0.end <= split.spans[found.start].lowerBound && compatible(value, $0)
            }
            let after = tailValues.prefix(3).filter { compatible(value, $0) }
            if let first = after.first {
                let owner = noun(raw.cut(value.end))
                if !owner.isEmpty, owner == noun(tail.cut(first.end)), kept(first) { return true }
            }
            if between, !(after.count > 1 && after.prefix(2).allSatisfy(kept) && after[1].start <= 20),
                cue(a, split.gaps, high, found.start) == nil {
                return false
            }
            for next in tailValues.prefix(2) where next.start <= 34 && compatible(value, next) && kept(next) {
                return !lowHigh.found(in: tail.cut(next.end).lowercased())
            }
            position = found.end
        }
        guard let next = rawValues.first(where: { $0.start >= value.end }), next.start - value.end <= 6, compatible(value, next)
        else { return false }
        let gap = raw.cut(value.end, next.start)
        return restatement.found(in: gap) && (gap.hasAny("…—") || gap.contains(" - ")) && kept(next)
    }

    static func find(_ raw: String, _ out: String, _ destination: String?) -> [Issue] {
        if raw.unicodeScalars.elementsEqual(out.unicodeScalars) { return [] }
        let rs = SplitText(raw)
        let os = SplitText(out)
        guard !rs.words.isEmpty, !os.words.isEmpty, rs.words.count <= 200, os.words.count <= 200 else { return [Issue("bounds", .none)] }
        let a = keys(rs)
        let b = keys(os)
        let ops = align(rs, a, b)
        let stemsA = a.map(Words.stem)
        let stemsB = b.map(Words.stem)
        let countA = counts(a)
        let countB = counts(b)
        let stemCountA = counts(stemsA)
        let stemCountB = counts(stemsB)
        let negativesA = a.filter(Words.isNegative).count
        let negativesB = b.filter(Words.isNegative).count
        let titleStems = Set(keys(SplitText(destination ?? "")).map(Words.stem))
        let anyCue = cue(a, rs.gaps, 0, a.count) != nil
        let rawValues = Values.parse(raw)
        let outValues = Values.parse(out)
        var res: [Issue] = []
        let address = addressProtection(a, rs, b, os, ops)

        func overlaps(_ span: Range<Int>, _ value: Value) -> Bool { span.lowerBound < value.end && span.upperBound > value.start }
        func edit(_ value: Value, inRaw: Bool) -> Issue.Place {
            let index = ops.firstIndex { op in
                let (low, high, spans) = inRaw ? (op.i, op.k, rs.spans) : (op.u, op.v, os.spans)
                return op.tag != .equal && low < high && spans[low].lowerBound < value.end && spans[high - 1].upperBound > value.start
            }
            return index.map(Issue.Place.edit) ?? .none
        }
        func isTopic(_ op: EditOp) -> Bool {
            op.i == 0 && !titleStems.isEmpty && a[op.i..<op.k].allSatisfy {
                titleStems.contains(Words.stem($0)) || Words.filler.contains($0) || filing.contains($0)
                    || Words.function.contains($0) || $0 == "need" || $0 == "want"
            }
        }
        func open(_ words: some Sequence<String>) -> String { words.joined(separator: " ").replacingOccurrences(of: "'", with: " ") }
        func people(_ words: [String]) -> Set<String> {
            Set(words.compactMap { person[String($0.prefix { $0 != "'" })] })
        }
        func unique(_ words: [String], _ other: [String]) -> String? {
            let stems = Set(other.map(Words.stem))
            return words.first {
                let stem = Words.stem($0)
                return Words.isContent($0) && !stems.contains(stem) && stemCountA[stem] == stemCountB[stem]
            }
        }

        let (missing, added) = Values.diff(raw, out)
        var fixed: [Value] = []
        let kept = unchanged(ops)
        let stemSetB = Set(stemsB)
        let withdrawn = repaired(raw, a, b, rs, stemsA, stemSetB, kept, rawValues, outValues, missing)
        if let lonely = orphaned(a, rs.gaps, stemsA, stemSetB, kept) {
            let index = ops.firstIndex { $0.tag != .equal && a[$0.i..<$0.k].contains(lonely) }
            res.append(Issue("dropped", index.map(Issue.Place.edit) ?? .none, lonely))
        }
        for value in missing {
            if !hung(raw, value, rawValues, missing),
                withdrawn.values.contains(value.start) || explained(raw, rs, a, value, rawValues, outValues) {
                fixed.append(value)
                continue
            }
            let place = edit(value, inRaw: true)
            if case .edit(let index) = place, isTopic(ops[index]) { continue }
            res.append(Issue("value-lost", place, value.text))
        }
        for value in added { res.append(Issue("value-added", edit(value, inRaw: false), value.text)) }

        for (n, op) in ops.enumerated() where op.tag != .equal {
            let (i, k, u, v) = (op.i, op.k, op.u, op.v)
            let d = Array(a[i..<k])
            let new = Array(b[u..<v])
            let dSet = Set(d)
            let newSet = Set(new)
            let text = open(d)
            let c = cue(a, rs.gaps, i, k)
            func flag(_ kind: String, _ why: String) { res.append(Issue(kind, .edit(n), why)) }

            if !d.isEmpty, !new.isEmpty, cue(a, rs.gaps, i, min(a.count, k + 12)) == nil {
                let x = Values.parse(raw.cut(rs.spans[i].lowerBound, rs.spans[k - 1].upperBound))
                let y = Values.parse(out.cut(os.spans[u].lowerBound, os.spans[v - 1].upperBound))
                if let x0 = x.first, let y0 = y.first, compatible(x0, y0), added.isEmpty,
                    !x.contains(where: { p in y.contains { p.matches($0) } }) {
                    flag("swap", "\(x0.text)>\(y0.text)")
                }
                let was = i == 0 ? [] : rs.words[i..<k].filter { $0.startsUpper && Words.isContent(Words.key($0)) && countB[Words.key($0)] != nil }
                let now = os.words[u..<v].filter { $0.startsUpper && Words.isContent(Words.key($0)) && countA[Words.key($0)] != nil }
                if let first = was.first, let second = now.first, Set(was.map(Words.key)).isDisjoint(with: now.map(Words.key)) {
                    flag("swap", "\(first)>\(second)")
                }
            }
            var corrected = false
            if let c {
                let before = a[i..<c.start].filter(Words.isContent)
                let values = d.isEmpty ? [] : fixed.filter { rs.spans[i].lowerBound <= $0.start && $0.start < rs.spans[k - 1].upperBound }
                if values.isEmpty {
                    let tail = Set(slice(a, c.end, c.end + 8).map(Words.stem))
                    let shared = slice(a, i - 3, c.start).contains {
                        !Words.filler.contains($0) && !["a", "an", "the", "and", "to", "of", "in", "on", "at", "for", "it"].contains($0)
                            && tail.contains(Words.stem($0))
                    }
                    corrected = before.count <= 3 || shared && before.count <= 7
                    let next = c.end < a.count ? String(a[c.end].prefix { $0 != "'" }) : ""
                    if corrected, !before.isEmpty, subjects.contains(next), next != "it",
                        a[c.start..<c.end].allSatisfy({ ["sorry", "wait", "hold", "hang", "on", "well", "oh"].contains($0) }),
                        !slice(a, i - 3, c.start).contains(where: { Words.isContent($0) && tail.contains(Words.stem($0)) }) {
                        corrected = false
                    }
                } else {
                    corrected = before.allSatisfy { word in
                        stemCountB[Words.stem(word)] != nil
                            || (i..<c.start).contains { p in a[p] == word && values.contains { overlaps(rs.spans[p], $0) } }
                    }
                }
            }
            if isTopic(op) { continue }
            var asides: Set<Int> = []
            for x in i..<k {
                if let y = stride(from: k, to: x, by: -1).first(where: { aside.found(in: open(a[x..<$0])) }) { asides.formUnion(x..<y) }
            }
            let nearStems = slice(stemsB, max(0, u - 4), v + 8)
            if !d.isEmpty, c != nil, u > 0, v < b.count, new.isEmpty,
                d.allSatisfy({ ["no", "sorry", "wait", "um", "uh", "actually"].contains($0) }) {
                let left = os.spans[u - 1].upperBound
                let right = os.spans[v].lowerBound
                if let p = outValues.last(where: { left - 26 <= $0.start && $0.start < left }),
                    let q = outValues.first(where: { right <= $0.start && $0.start < right + 26 }), compatible(p, q), !p.matches(q) {
                    flag("half-corrected", text)
                    continue
                }
            }
            if !dSet.isDisjoint(with: ["want", "need", "wanna"]), new.contains(where: { Words.light.contains($0) && countA[$0] == nil }) {
                flag("added", new.joined(separator: " "))
            }
            var skip = i
            if i == 0, !titleStems.isEmpty {
                while skip < k, titleStems.contains(stemsA[skip]) || Words.filler.contains(a[skip]) || filing.contains(a[skip]) || a[skip] == "one" {
                    skip += 1
                }
                if titleStems.isDisjoint(with: stemsA[i..<skip]) { skip = i }
            }
            for p in skip..<k where !withdrawn.words.contains(p) && !address.dots.contains(p) {
                let w = a[p]
                let stem = stemsA[p]
                let lost = countB[w, default: 0] < countA[w]!
                if let kept = stemCountB[stem], Words.isContent(w) {
                    if kept < stemCountA[stem]!, !anyCue, !slice(a, p + 1, p + 6).contains(w),
                        new.contains(where: { Words.isContent($0) || person[$0] != nil }) {
                        flag("dropped", w)
                    }
                    continue
                }
                if rawValues.contains(where: { overlaps(rs.spans[p], $0) }) { continue }
                if corrected, let c, p < c.end,
                    !(Words.isNegative(w) && w != "no" && a[c.start..<c.end].allSatisfy({ $0 == "actually" })) {
                    continue
                }
                let beforeValue = p + 1 < a.count && rawValues.contains { $0.start == rs.spans[p + 1].lowerBound }
                let next = p + 1 < a.count && rs.gaps[p + 1].strippedOfSpace.isEmpty ? a[p + 1] : ""
                let bareNo = w == "no" && (!next.isEmpty && Words.isContent(next) && !next.hasSuffix("ly") || next == "more" || next == "longer")
                    && (p == 0 || !Words.filler.contains(a[p - 1])) && !(c.map { $0.start <= p && p < $0.end } ?? false)
                if asides.contains(p) && !bareNo && !(w == "what" && beforeValue) || slice(a, p + 1, p + 5).contains(w) && nearStems.contains(stem) { continue }
                if Words.isNegative(w) {
                    if w == "no", c != nil || !rs.gaps[p + 1].strippedOfSpace.isEmpty
                        || p + 1 < a.count && ["i", "it", "i'm", "it's", "we", "the"].contains(a[p + 1]) {
                        continue
                    }
                    if new.contains(where: Words.isNegative) || !lost || negativesB >= negativesA { continue }
                    flag("negation", w)
                    continue
                }
                if Words.hedge[w] != nil {
                    if !lost || newSet.contains(w) { continue }
                    if Words.sameHedge.contains(where: { $0.contains(w) && !$0.isDisjoint(with: newSet) }) { continue }
                    if w == "if", p > 0, a[p - 1] == "or", p + 2 < a.count,
                        (max(0, u - 2)..<max(max(0, u - 2), min(b.count, v + 1))).contains(where: { b[$0] == "or" && slice(b, $0 + 1, $0 + 3).elementsEqual([a[p + 2], a[p + 1]]) }) {
                        continue
                    }
                    if ["before", "after", "most"].contains(w), !new.isEmpty || countB[w] != nil { continue }
                    if ["if", "could", "may"].contains(w),
                        new.isEmpty ? w != "if" : newSet.isDisjoint(with: ["and", "will", "i'll", "we'll", "it'll", "is"]) {
                        continue
                    }
                    flag("hedge", w)
                    continue
                }
                if w == "like" || w == "what", p + 1 < a.count, let value = rawValues.first(where: { $0.start == rs.spans[p + 1].lowerBound }),
                    newSet.isDisjoint(with: ["about", "around"]), !slice(b, max(0, u - 2), v + 2).contains("about") {
                    flag("about", value.text)
                    continue
                }
                if w == "what", asides.contains(p) { continue }
                if w == "too", lost, Set(["also", "as", "either"]).subtracting(a).isDisjoint(with: b) {
                    flag("dropped", w)
                    continue
                }
                if w == "remind" && reminderRequest(a, rs.gaps, p)
                    || w == "me" && p == i && p > 0 && reminderRequest(a, rs.gaps, p - 1) {
                    flag("reminder-request", "remind me")
                    continue
                }
                if w == "remind", p + 1 < a.count, !["me", "myself", "to"].contains(a[p + 1]) {
                    flag("dropped", w)
                    continue
                }
                if ["should", "must", "supposed"].contains(w), p > 0, ["he", "she", "they", "it", "you"].contains(a[p - 1]),
                    countB[w] == nil, !corrected {
                    flag("owner", w)
                    continue
                }
                if w == "because" || w == "cause", !corrected, countB[w] == nil,
                    reason.isDisjoint(with: slice(b, max(0, u - 1), v + 1)), countB["so", default: 0] <= countA["so", default: 0] {
                    flag("dropped", w)
                    continue
                }
                if Words.filler.contains(w) || Words.function.contains(w) || Words.obligation.contains(w) { continue }
                if c != nil && ["make", "that", "sorry", "correction", "scratch", "rather", "wait", "hold", "strike"].contains(w)
                    || (w == "sorry" || w == "wait") && cue(a, rs.gaps, p, p + 1) != nil {
                    continue
                }
                var unit = Substring(w)
                while unit.hasSuffix("s") { unit.removeLast() }
                if let sign = unitSigns[String(unit)], out.contains(sign) || p > 0 && startsWithValue(a, p - 1) { continue }
                if alike(w, newSet.union(Set(slice(b, max(0, u - 1), v + 1)).subtracting(slice(a, max(0, i - 1), k + 1)))) { continue }
                flag("dropped", w)
            }
            if !d.isEmpty, others.found(in: text), !others.found(in: open(new)), !corrected { flag("owner", text) }
            for p in u..<v {
                let w = b[p]
                if !Words.isContent(w), !Words.isNegative(w), Words.hedge[w] == nil {
                    if Words.obligation.contains(w), Words.obligation.isDisjoint(with: a) { flag("added", w) }
                    if w == "but", countB[w]! > countA[w, default: 0], dSet.isDisjoint(with: contrast),
                        cue(a, rs.gaps, max(0, i - 1), min(a.count, k + 1)) == nil,
                        !(p + 1 < b.count && b[p + 1] == (k < a.count ? a[k] : "") && i > 0 && rs.gaps[i].strippedOfSpace.isEmpty) {
                        flag("added", w)
                    }
                    if w == "or", countB[w]! > countA[w, default: 0], anyCue { flag("added", w) }
                    continue
                }
                let stem = stemsB[p]
                if stemCountA[stem] != nil || countA[w] != nil, stemCountB[stem]! <= stemCountA[stem, default: 0] { continue }
                if w.unicodeScalars.contains(where: \.isDigit) || outValues.contains(where: { overlaps(os.spans[p], $0) }) { continue }
                if w == "whether", dSet.contains("if") { continue }
                if Words.hedge[w] != nil {
                    let around = dSet.union(slice(a, max(0, i - 1), k + 1))
                    if Words.sameHedge.contains(where: { $0.contains(w) && !$0.isDisjoint(with: around) }) { continue }
                }
                if Words.isNegative(w) {
                    if !d.contains(where: Words.isNegative), countB[w]! > countA[w, default: 0] { flag("negation", "+" + w) }
                    continue
                }
                if !nearSpelling(w, d), !alike(w, dSet) { flag("added", w) }
            }
            let was = people(d)
            let now = people(new)
            if new.isEmpty, !corrected, c == nil, i > 0, k < a.count, asides.isEmpty,
                (i..<k).contains(where: { p in
                    ["they", "you", "he", "she", "him", "her", "them"].contains(a[p]) && countB[a[p], default: 0] < countA[a[p]]!
                        && !slice(a, p + 1, p + 6).contains(a[p])
                        && !(["and", "but", "then", "so"].contains(a[p - 1]) || p + 1 < a.count && Words.said.contains(a[p + 1]))
                }) {
                flag("dropped", text)
            }
            if d.count == 1, new.count == 1, flips.contains([d[0], new[0]]), !anyCue { flag("swap", "\(d[0])>\(new[0])") }
            if !corrected, !dSet.isDisjoint(with: ["has", "have", "had", "i've", "we've", "he's", "she's", "they've", "you've"]),
                !newSet.isDisjoint(with: ["will", "i'll", "we'll", "he'll", "she'll", "they'll"]) {
                flag("tense", text)
            }
            if !corrected, dSet.isDisjoint(with: ["be", "get", "getting", "being", "need", "needs", "to"]),
                let past = d.first(where: { x in
                    x.hasSuffix("ed") && x.length > 4 && countB[x] == nil && new.contains { y in
                        Words.stem(y) == Words.stem(x) && !y.hasSuffix("ed") && !y.hasSuffix("ing")
                            && x.hasPrefix(String(y.reversed().drop { $0 == "e" }.reversed()))
                    }
                }) {
                flag("tense", past)
            }
            if !corrected, new.isEmpty, d == ["have"], i > 0, k == a.count || a[k] != "have", ["should", "could", "would", "might", "must"].contains(a[i - 1]) {
                flag("tense", "have")
            }
            if d == ["but"] && new.contains("and") && countB["but", default: 0] >= countA["but"]! || d == ["no"] && new == ["but"] {
                flag("swap", "\(d[0])>\(new[0])")
            }
            if d.isEmpty, new == ["is"], i > 0, a[i - 1] == "which", rs.gaps[i].hasAny(",") { flag("added", "is") }
            if ["and i", "and me", "me and", "i and"].contains(text), !corrected { flag("person", text) }
            func isOther(_ word: String) -> Bool { ["he", "she", "they"].contains(base(word)) }
            if new.contains("who"), !d.contains("who"), d.contains(where: isOther), !new.contains(where: isOther) { flag("person", text) }
            if !was.isEmpty, !now.isEmpty, was.isDisjoint(with: now), !corrected { flag("person", text) }
            if d.count == 1, new.count == 1, d[0] != new[0], Words.stem(d[0]) == Words.stem(new[0]), Words.isContent(d[0]),
                d[0].hasSuffix("s") != new[0].hasSuffix("s"), !(d[0] + new[0]).contains("'"),
                !Words.said.contains(d[0]), !Words.said.contains(new[0]) {
                flag("form", "\(d[0])>\(new[0])")
            }
            if dSet.contains("up"), a[k - 1] == "to", k < a.count, rawValues.contains(where: { $0.start == rs.spans[k].lowerBound }) {
                flag("hedge", "up to")
            }
            if !dSet.isDisjoint(with: ["going", "gonna"]), newSet.isDisjoint(with: ["going", "gonna"]),
                !dSet.union(slice(a, i - 1, i)).isDisjoint(with: ["was", "were"]), !corrected {
                flag("plan", text)
            }
            if !d.isEmpty, !new.isEmpty, !anyCue, let x = unique(d, new), let y = unique(new, d) { flag("swap", "\(x)>\(y)") }
        }
        res += address.issues
        res += marks(raw, out, a, rs, b, os, ops, withdrawnWords: withdrawn.words, correctedValues: fixed)
        res += whole(raw, out, a, rs, b, os, rawValues, outValues)
        if negativesB <= negativesA, !anyCue {
            let known = targets(a).map(\.stem)
            for (stem, q) in targets(b) where !known.contains(stem) && stemCountA[stem] == 1 && stemCountB[stem] == 1 {
                let index = ops.firstIndex { $0.tag != .equal && $0.u <= q && q <= $0.v }
                res.append(Issue("negation-moved", index.map(Issue.Place.edit) ?? .none, stem))
            }
        }
        return res
    }

    private static let reminderComplements = Words.set("about of that when if on at")

    private static func reminderRequest(_ words: [String], _ gaps: [String], _ start: Int) -> Bool {
        start + 2 < words.count && words[start] == "remind" && words[start + 1] == "me"
            && reminderComplements.contains(words[start + 2])
            && gaps[(start + 1)...(start + 2)].allSatisfy {
                !$0.isEmpty && $0.strippedOfSpace.isEmpty && !$0.hasAny("\r\n")
            }
    }

    static func losesReminderRequest(_ raw: String, _ out: String) -> Bool {
        guard raw != out, raw.range(of: "remind", options: .caseInsensitive) != nil else { return false }
        func count(_ text: String) -> Int {
            let split = SplitText(text)
            let words = keys(split)
            return words.indices.count { reminderRequest(words, split.gaps, $0) }
        }
        let original = count(raw)
        return original > 0 && count(out) < original
    }

    private static let addressSuffixes = Words.set("com org net edu gov io ai app dev info biz co uk de fr ca au nz us eu")

    private static func addressSpace(_ gap: String) -> Bool {
        !gap.isEmpty && gap.unicodeScalars.allSatisfy(\.isSpace)
    }

    private static func addressLabel(_ word: String) -> Bool {
        !word.isEmpty && word.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) }
    }

    static func losesAddressRecipient(_ raw: String, _ out: String) -> Bool {
        guard raw != out else { return false }
        func roles(_ text: String) -> [[String]: Int] {
            let split = SplitText(text)
            let words = keys(split)
            let gaps = split.gaps
            var result: [[String]: Int] = [:]
            for recipient in words.indices {
                var local = recipient + 1
                guard local < words.count else { break }
                let spokenRecipient = words[local] == "at"
                if spokenRecipient { local += 1 }
                guard local + 1 < words.count, words[recipient] == words[local], addressLabel(words[local]),
                      !(recipient + 1...local).contains(where: { gaps[$0].hasAny(".!?;@") })
                else { continue }
                var host = local + 1
                let written = gaps[host] == "@"
                if !written {
                    guard spokenRecipient, words[host] == "at", host + 1 < words.count,
                          addressSpace(gaps[host]), addressSpace(gaps[host + 1]) else { continue }
                    host += 1
                }
                guard addressLabel(words[host]) else { continue }
                var labels = [words[host]]
                while host + 1 < words.count {
                    var next = host + 1
                    if gaps[next] != "." {
                        guard words[next] == "dot", next + 1 < words.count,
                              addressSpace(gaps[next]), addressSpace(gaps[next + 1]) else { break }
                        next += 1
                    }
                    guard addressLabel(words[next]) else { break }
                    labels.append(words[next])
                    host = next
                }
                if written || (labels.count > 1 && addressSuffixes.contains(words[host])) {
                    result[[words[local]] + labels, default: 0] += 1
                }
            }
            return result
        }
        let before = roles(raw)
        guard !before.isEmpty else { return false }
        let after = roles(out)
        return before.contains { after[$0.key, default: 0] < $0.value }
    }

    private static func addressProtection(
        _ a: [String], _ rs: SplitText, _ b: [String], _ os: SplitText, _ ops: [EditOp]
    ) -> (dots: Set<Int>, issues: [Issue]) {
        var links: [Int: Int] = [:]
        for end in a.indices where addressSuffixes.contains(a[end]) {
            var right = end
            while right > 0 {
                let left: Int
                if rs.gaps[right] == "." {
                    left = right - 1
                } else if right > 1, a[right - 1] == "dot", addressSpace(rs.gaps[right - 1]), addressSpace(rs.gaps[right]) {
                    left = right - 2
                } else {
                    break
                }
                guard addressLabel(a[left]) else { break }
                links[right] = left
                right = left
            }
        }
        guard !links.isEmpty else { return ([], []) }
        var matched: [Int: Int] = [:]
        for op in ops where op.tag == .equal {
            for step in 0..<(op.k - op.i) { matched[op.i + step] = op.u + step }
        }
        var dots: Set<Int> = []
        var issues: [Issue] = []
        for right in links.keys.sorted() {
            let left = links[right]!
            guard let u = matched[left], let v = matched[right], v > u else { continue }
            let spoken = right - left == 2
            if v == u + 1 {
                if spoken { dots.insert(left + 1) }
                guard os.gaps[v] != "." else { continue }
                let gap = spoken ? rs.gaps[left + 1] + rs.words[left + 1] + rs.gaps[right] : "."
                issues.append(Issue("address", .gap(v, right), gap))
            } else if spoken, v == u + 2, b[u + 1] == "dot" {
                for (written, dictated) in [(u + 1, left + 1), (v, right)] where !addressSpace(os.gaps[written]) {
                    issues.append(Issue("address", .gap(written, dictated), rs.gaps[dictated]))
                }
            }
        }
        return (dots, issues)
    }

    private static func whole(
        _ raw: String, _ out: String, _ a: [String], _ rs: SplitText, _ b: [String], _ os: SplitText,
        _ rawValues: [Value], _ outValues: [Value]
    ) -> [Issue] {
        var res: [Issue] = []
        let countA = counts(a)
        let countB = counts(b)
        let names = a.indices.compactMap { i -> (word: String, i: Int, u: Int)? in
            guard countA[a[i]] == 1, countB[a[i]] == 1, rs.words[i].startsUpper, let u = b.firstIndex(of: a[i]),
                os.words[u].startsUpper, Words.isContent(a[i])
            else { return nil }
            return (a[i], i, u)
        }
        for (x, y) in zip(names, names.dropFirst()) where x.u > y.u && y.i - x.i > 1 {
            if Set(a[(x.i + 1)..<y.i].filter(Words.isContent)) == Set(b[(y.u + 1)..<x.u].filter(Words.isContent)),
                (x.i > 0 ? a[x.i - 1] : "") == (y.u > 0 ? b[y.u - 1] : "") {
                res.append(Issue("swap", .none, "\(x.word)<>\(y.word)"))
            }
        }
        func ranges(_ text: String, _ values: [Value]) -> [(Value, Value)] {
            zip(values, values.dropFirst()).filter { ["to", "-", "–"].contains(text.cut($0.end, $1.start).strippedOfSpace.lowercased()) }
        }
        for (x, y) in ranges(raw, rawValues) where !x.matches(y) {
            for (p, q) in ranges(out, outValues) where x.matches(q) && y.matches(p) {
                res.append(Issue("swap", .none, "\(x.text)<>\(y.text)"))
            }
        }
        let turned = Set(routes(b).map { [$0[1], $0[0]] })
        for route in routes(a) where route[0] != route[1] && turned.contains(route) {
            res.append(Issue("swap", .none, "\(route[0])<>\(route[1])"))
        }
        func pairs(_ words: [String]) -> Set<[String]> { Set(zip(words, words.dropFirst()).map { [$0, $1] }) }
        let pairsA = pairs(a)
        let pairsB = pairs(b)
        for i in a.indices.dropLast() where auxiliary.contains(a[i]) {
            guard subjects.contains(a[i + 1]) || ["the", "my", "our", "your", "his", "her", "their", "this", "that"].contains(a[i + 1])
                || rs.words[i + 1].startsUpper
            else { continue }
            let low = stride(from: i, to: 0, by: -1).first { rs.gaps[$0].hasAny(".?!") } ?? 0
            let j = subjects.contains(a[i + 1]) ? i + 1 : i + 2
            if a[low..<i].allSatisfy(Words.filler.contains), j < a.count, !pairsB.contains([a[i], a[i + 1]]),
                pairsB.contains([a[j], a[i]]), !pairsA.contains([a[j], a[i]]) {
                res.append(Issue("question", .none, "turned"))
            }
        }
        let had = Set(money.filter { $0.1.found(in: raw) }.map(\.0))
        let gained = Set(money.filter { $0.1.found(in: out) }.map(\.0)).subtracting(had)
        if !gained.isEmpty {
            res.append(Issue("currency", .none, gained.sorted { $0.unicodeScalars.first!.value < $1.unicodeScalars.first!.value }.joined()))
        }
        let rawLower = raw.lowercased()
        let outLower = out.lowercased()
        if minusBefore.found(in: rawLower), !minusAfter.found(in: outLower) { res.append(Issue("sign", .none, "minus")) }
        if percent.found(in: rawLower), !percent.found(in: outLower) { res.append(Issue("sign", .none, "percent")) }
        if countB["right"] == nil, a.indices.dropFirst().dropLast().contains(where: { i in
            a[i] == "right" && ["the", "my", "his", "her", "your", "their", "turn"].contains(a[i - 1])
                && Words.set("side hand ear eye leg arm foot knee hip lane one at onto fork turn turning").contains(a[i + 1])
        }) {
            res.append(Issue("dropped", .none, "right"))
        }
        return res
    }

    private static func counts(_ words: [String]) -> [String: Int] {
        words.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }

    private static let scopeAuxiliaries = Words.set("am is are was were be been being do does did have has had can could may might will would should must shall")
    private static let scopeArticles = Words.set("a an the")

    private struct NegationScope: Equatable {
        let prefix: [String]
        let tail: [String]

        func matches(_ other: Self) -> Bool {
            let sharedPrefix = min(prefix.count, other.prefix.count)
            let sharedTail = min(tail.count, other.tail.count)
            return prefix.suffix(sharedPrefix).elementsEqual(other.prefix.suffix(sharedPrefix))
                && tail.prefix(sharedTail).elementsEqual(other.tail.prefix(sharedTail))
        }
    }

    static func losesNegation(_ raw: String, _ out: String) -> Bool {
        if raw == out { return false }
        let before = SplitText(raw)
        let a = keys(before)
        guard a.contains(where: Words.isNegative) else { return false }
        let after = SplitText(out)
        let b = keys(after)
        let countA = counts(a.map(Words.stem)), countB = counts(b.map(Words.stem))
        func evidence(_ text: SplitText, _ words: [String], _ source: String)
            -> (anchors: [String: [NegationScope]], nearby: Set<String>, scopedValues: Set<String>, values: Set<String>) {
            var cueWords: Set<Int> = []
            var position = 0
            while let (start, end) = cue(words, text.gaps, position, words.count) {
                cueWords.formUnion(start..<end)
                if start > 0, words[start - 1] == "no", text.gaps[start - 1].hasAny("?"),
                   noSignal(words, text.gaps, start - 1) {
                    cueWords.insert(start - 1)
                }
                position = end
            }
            let values = Values.parse(source)
            var valueWords: [Int: String] = [:]
            var valueIndex = 0
            for q in words.indices {
                let span = text.spans[q]
                while valueIndex < values.count, values[valueIndex].end <= span.lowerBound { valueIndex += 1 }
                if valueIndex < values.count, values[valueIndex].start < span.upperBound {
                    let value = values[valueIndex]
                    valueWords[q] = q > 0 && value.start < text.spans[q - 1].upperBound ? "" : value.forms.sorted().first ?? ""
                } else if q > 0, valueWords[q - 1] != nil, !text.gaps[q].hasAny(".!?;:,"),
                          unitSigns[String(words[q].dropLast(words[q].hasSuffix("s") ? 1 : 0))] != nil {
                    valueWords[q] = ""
                }
            }
            var anchors: [String: [NegationScope]] = [:]
            var nearby: Set<String> = []
            var scopedValues: Set<String> = []
            for p in words.indices where Words.isNegative(words[p]) && !cueWords.contains(p) {
                let word = words[p]
                let kind = word == "no" || word == "without" ? "no"
                    : word == "cannot" || word.hasSuffix("n't") ? "not" : word
                var tail: [String] = []
                var target: String?
                let previous = p > 0 ? words[p - 1] : ""
                let standalone = (word == "no" && ["say", "says", "said"].contains(previous)) || (word == "not" && previous == "if")
                for q in (p + 1)..<min(words.count, p + 5) {
                    if standalone || text.gaps[q].hasAny(".!?;:,") || Words.isNegative(words[q])
                        || ["and", "or", "but", "so", "because"].contains(words[q]) { break }
                    let next = words[q]
                    if let value = valueWords[q] {
                        if !value.isEmpty {
                            tail.append(value)
                            scopedValues.insert(value)
                            if target == nil { target = value }
                        }
                        continue
                    }
                    let stem = Words.stem(next)
                    if !scopeArticles.contains(next) && !Words.filler.contains(next) { tail.append(stem) }
                    if Words.isContent(next) {
                        if target == nil { target = stem }
                        nearby.insert(stem)
                    }
                }
                var prefix: [String] = []
                for q in stride(from: p - 1, through: 0, by: -1) {
                    let previous = words[q]
                    if text.gaps[q + 1].hasAny(".!?;:") || Words.isNegative(words[q])
                        || ["and", "or", "but", "so", "because", "quote", "unquote"].contains(previous)
                        || cueWords.contains(q) { break }
                    if previous == "you", q + 2 <= p, words[q + 1] == "know",
                       text.gaps[q].hasAny(",—–"), text.gaps[q + 2].hasAny(",—–") { continue }
                    if let value = valueWords[q] {
                        if !value.isEmpty { prefix.append(value) }
                        continue
                    }
                    if !scopeAuxiliaries.contains(previous) && !scopeArticles.contains(previous) && !Words.filler.contains(previous)
                        && !(word == "no" && q == p - 1 && previous == "with") {
                        prefix.append(Words.stem(previous))
                        if Words.isContent(previous), p - q <= 4 { nearby.insert(Words.stem(previous)) }
                    }
                }
                let key = target ?? tail.first ?? ""
                let repeated = countA[key, default: 0] > 1 || countB[key, default: 0] > 1
                anchors[kind + "|" + key, default: []].append(NegationScope(prefix: Array(prefix.reversed()), tail: repeated ? tail : []))
            }
            return (anchors, nearby, scopedValues, Set(valueWords.values))
        }
        let prior = evidence(before, a, raw)
        guard !prior.anchors.isEmpty else { return false }
        let later = evidence(after, b, out)
        if !prior.scopedValues.isSubset(of: later.values) { return true }
        for (key, required) in prior.anchors {
            var candidates = later.anchors[key, default: []]
            for scope in required.sorted(by: { $0.prefix.count + $0.tail.count > $1.prefix.count + $1.tail.count }) {
                guard let match = candidates.firstIndex(of: scope) ?? candidates.firstIndex(where: scope.matches) else { return true }
                candidates.remove(at: match)
            }
        }
        return prior.nearby.contains { countB[$0, default: 0] < countA[$0, default: 0] }
    }

    private static func targets(_ a: [String]) -> [(stem: String, at: Int)] {
        var found: [(stem: String, at: Int)] = []
        for p in a.indices where Words.isNegative(a[p]) && a[p] != "nor" {
            guard let q = slice(Array(a.indices), p + 1, p + 5).first(where: { Words.isContent(a[$0]) }) else { continue }
            let stem = Words.stem(a[q])
            if let known = found.firstIndex(where: { $0.stem == stem }) { found[known].at = q } else { found.append((stem, q)) }
        }
        return found
    }

    private static func nearSpelling(_ word: String, _ d: [String]) -> Bool {
        (d + [d.joined()]).contains {
            let longest = max(word.length, $0.length)
            return longest <= 40 && 4 * abs(word.length - $0.length) <= longest && 4 * distance(word, $0) <= longest
        }
    }

    private static func distance(_ x: String, _ y: String) -> Int {
        let b = Array(y.unicodeScalars)
        var row = Array(0...b.count)
        for (i, c) in x.unicodeScalars.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                let cost = min(row[j + 1] + 1, row[j] + 1, diagonal + (c == b[j] ? 0 : 1))
                diagonal = row[j + 1]
                row[j + 1] = cost
            }
        }
        return row[b.count]
    }

    private static func quotesHold(_ out: String, _ ops: [EditOp], _ os: SplitText) -> Bool {
        let spans = quoted.ranges(in: out)
        let marks = out.unicodeScalars.filter { quoteMarks.unicodeScalars.contains($0) }.count
        guard !spans.isEmpty, marks == 2 * spans.count else { return false }
        for span in spans {
            let before = out.cut(0, span.lowerBound)
            if span.lowerBound > 0, !says.found(in: before) { return false }
            if denied.found(in: before) || contrasted.groups(in: out.cut(span.upperBound), anchored: true) != nil { return false }
            let inner = Words.key(out.cut(span.lowerBound + 1, span.upperBound - 1)).unicodeScalars
                .split(whereSeparator: \.isSpace).first.map { String($0) } ?? ""
            if speaker.groups(in: inner, anchored: true) != nil,
                Pattern(#"\b"# + inner.cut(0, 3) + #"\w* (?:said|says|thought)\b[^.?!]*$"#).found(in: Words.key(before)) {
                return false
            }
            for op in ops where (op.tag == .insert || op.tag == .replace) && op.u < op.v {
                if os.spans[op.u].lowerBound < span.upperBound, os.spans[op.v - 1].upperBound > span.lowerBound { return false }
            }
        }
        return true
    }

    private static func asks(_ b: [String], _ bg: [String], _ n: Int) -> Bool {
        let low = stride(from: n - 1, to: 0, by: -1).first { bg[$0].hasAny(".!?;") } ?? 0
        return slice(b, low, low + 4).contains(where: asking.contains) || slice(Array(b.indices), low + 1, n).contains { x in
            asking.contains(b[x]) && (bg[x].hasAny(",")
                || x + 1 < n && (subjects.contains(b[x + 1]) || ["the", "this", "that", "my", "there"].contains(b[x + 1])))
        }
    }

    private static func marks(
        _ raw: String, _ out: String, _ a: [String], _ rs: SplitText, _ b: [String], _ os: SplitText, _ ops: [EditOp],
        withdrawnWords: Set<Int>, correctedValues: [Value]
    ) -> [Issue] {
        var res: [Issue] = []
        var m: [Int: Int] = [:]
        for op in ops where op.tag == .equal { for step in 0..<(op.v - op.u) { m[op.u + step] = op.i + step } }
        let rawEnd = rs.gaps[a.count]
        let outEnd = os.gaps[b.count]
        if m[b.count - 1] == a.count - 1 {
            if rawEnd.hasAny("?"), !outEnd.hasAny("?") { res.append(Issue("question", .end("?"))) }
            if outEnd.hasAny("?"), rawEnd.hasAny("."), !rawEnd.hasAny("?"), !asks(b, os.gaps, b.count) {
                res.append(Issue("question", .end("."), "added"))
            }
        }
        if out.hasAny(quoteMarks), !raw.hasAny(quoteMarks), !spokenQuote.found(in: raw.lowercased()), !quotesHold(out, ops, os) {
            res.append(Issue("quote", .none))
        }
        let ag = rs.gaps
        let bg = os.gaps
        func isWithdrawn(_ word: Int) -> Bool {
            let span = rs.spans[word]
            return withdrawnWords.contains(word)
                || correctedValues.contains { span.lowerBound < $0.end && $0.start < span.upperBound }
        }
        var carriedQuestions: Set<Int> = []
        for n in b.indices.dropFirst() {
            guard let at = m[n], let before = m[n - 1] else { continue }
            let crossed = ((before + 1)...at).filter { ag[$0].hasAny("?") }
            if crossed.contains(where: { !isWithdrawn($0 - 1) }) {
                if !bg[n].hasAny("?") { res.append(Issue("question", .gap(n, at))) }
            } else if !crossed.isEmpty {
                if bg[n].hasAny("?") { res.append(Issue("question", .gap(n, at), "withdrawn")) }
                for gap in crossed {
                    let low = stride(from: gap - 1, to: 0, by: -1).first { ag[$0].hasAny(".!?;") } ?? 0
                    guard let first = (low..<gap).first(where: { !Words.filler.contains(a[$0]) }),
                          auxiliary.contains(a[first]) || questionWords.contains(a[first]),
                          let start = m.first(where: { $0.value == first })?.key, start < n,
                          !bg[(start + 1)..<n].contains(where: { $0.hasAny(".!?;") })
                    else { continue }
                    let end = (n + 1..<bg.count).first { bg[$0].hasAny(".!?;") } ?? b.count
                    guard !bg[end].hasAny("?"), carriedQuestions.insert(end).inserted else { continue }
                    if end == b.count {
                        res.append(Issue("question", .end("?")))
                    } else if let rawEnd = m[end] {
                        res.append(Issue("question", .gap(end, rawEnd)))
                    }
                }
            }
            guard before == at - 1 else { continue }
            if bg[n].hasAny("?"), ag[at].hasAny("."), !ag[at].hasAny("?"), !asks(b, bg, n) { res.append(Issue("question", .gap(n, at), "added")) }
            if ag[at].hasAny(".!?"), !bg[n].hasAny(".!?;:—–") {
                let low = stride(from: at - 1, to: 0, by: -1).first { ag[$0].hasAny(".!?") } ?? 0
                let first = a[low..<at].first { !Words.filler.contains($0) } ?? ""
                let moved = b.indices[1..<n].contains { q in
                    m[q].map { $0 > low && bg[q].hasAny(".!?") && !ag[$0].hasAny(".!?;") } ?? false
                }
                if subordinate.contains(first) && !subordinate.contains(a[at]) && !["and", "but", "so"].contains(a[at])
                    || moved && ["or", "and", "but"].contains(a[at]) {
                    res.append(Issue("scope", .gap(n, at), "joined"))
                }
            }
            if bg[n].strippedOfSpace == ",", ag[at] == " ", n >= 2, b[n - 2] == "no", b[n - 1] == "way", subjects.contains(base(b[n])) {
                res.append(Issue("scope", .gap(n, at), "no way"))
            }
            if ag[at].strippedOfSpace == ",", bg[n] == " ", subjects.contains(b[n]), Words.isContent(b[n - 1]), !Words.said.contains(b[n - 1]),
                !b[max(0, n - 7)..<n].contains(where: subordinate.contains) {
                res.append(Issue("relative", .gap(n, at), "comma"))
            }
            if bg[n].hasAny("?"), !ag[at].hasAny(".?!"), !raw.hasAny("?") {
                let low = stride(from: n - 1, to: 0, by: -1).first { bg[$0].hasAny(".!?;") } ?? 0
                if let word = (low..<max(low, min(n - 1, low + 4))).first(where: { questionWords.contains(b[$0]) }),
                    subjects.contains(base(b[word + 1])),
                    !(low..<max(low, n - 1)).contains(where: { auxiliary.contains(b[$0]) && subjects.contains(base(b[$0 + 1])) }) {
                    res.append(Issue("question", .gap(n, at), "added"))
                }
            }
            guard bg[n].hasAny(".!?;"), !ag[at].hasAny(".!?;,:—–") else { continue }
            let high = b.indices.dropFirst(n + 1).first { bg[$0].hasAny(".!?;") } ?? b.count
            let low = stride(from: n - 1, to: 0, by: -1).first { bg[$0].hasAny(".!?;") } ?? 0
            let segment = Array(b[n..<high])
            let previous = Array(b[low..<n])
            let last = segment[segment.count - 1]
            if segment.count <= 5, subjects.contains(segment[0]), !["too", "again", "now", "today"].contains(last),
                !segment.contains(where: { ["is", "was", "are", "were", "it's"].contains($0) }),
                segment.count <= 3 || ["for", "to", "with", "at", "about", "on", "in", "from", "of"].contains(last) {
                res.append(Issue("relative", .gap(n, at), segment.joined(separator: " ")))
            } else if subordinate.contains(previous[0]), previous.count <= 12, !slice(bg, low + 1, n).contains(where: { $0.hasAny(",") }),
                segment[0] != "and", segment[0] != "but" {
                res.append(Issue("scope", .gap(n, at), previous.prefix(4).joined(separator: " ")))
            } else if segment.count <= 6, ["if", "unless", "until", "because", "when"].contains(segment[0]) {
                res.append(Issue("scope", .gap(n, at), segment.joined(separator: " ")))
            }
        }
        return res
    }
}
