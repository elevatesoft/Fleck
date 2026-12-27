import Foundation

enum Polish {
    private static let subjects = Words.set("i he she we they you it there here")
    private static let subordinate = Words.set("if when whenever unless until because since while although though once after before as where wherever whether what whatever how who which that why whoever till even")
    private static let relative = Words.set("where wherever whether what whatever how who which that why whoever")
    private static let modal = Words.set("is are was were has have had will would can could should must might may does do did isn't aren't wasn't weren't hasn't haven't hadn't won't wouldn't can't couldn't shouldn't doesn't don't didn't")
    private static let finite = modal.union(Words.set("says said wants want needs need keeps goes gets makes looks seems thinks knows comes takes changes runs opens closes starts ends leaves arrives works happens costs"))
    private static let past = Words.set("came went got took made told gave left put ran sent brought found bought met said saw kept lost")
    private static let opening = Words.set("if when whenever unless until because since while although though once after before as case assuming provided given till")
    private static let openingPairs: Set<[String]> = [["now", "that"], ["not", "only"], ["seeing", "as"], ["seeing", "that"]]
    private static let determiners = Words.set("the a an my our his her their your this these those nobody everyone everybody somebody someone nothing everything")
    private static let leading = Words.set("for at on in by from with to of about under over during tomorrow today tonight yesterday monday tuesday wednesday thursday friday saturday sunday next last this also then so and but or well oh okay yes no sometimes maybe otherwise")
    private static let speech = Words.said.union(Words.set("say saying goes went like thinking think thought is was hope guess mean wrote reads"))
    private static let joining: Set<String> = ["and", "but", "so"]
    private static let abbreviation = Pattern(#"(?:\b(?:mr|mrs|ms|dr|st|vs|etc|no|approx|dept|a\.m|p\.m|e\.g|i\.e)|\b[A-Za-z])\.$"#, ignoringCase: true)
    private static let opener = Pattern(#"(?:(?:okay|ok|alright|all right|right|um|uh|wait|hang on|hold on)(?:,|…) *(?:so,? )?|(?:okay|ok) so,? |so,? (?=(?:the|a|an|my|our|his|her|i|i'm|i've|we|we're|he|she|they|it|it's|for|next|basically) ))+(?=[A-Za-z0-9])"#, ignoringCase: true)
    private static let spokenQuote = Pattern(#"\b(said|says|wrote|told me|told us)(?: and I quote|,? quote),? ([^.?!"“”]+)([.?!]?)$"#, ignoringCase: true)
    private static let joinedClause = Pattern(#", (?:and|but|so)\b"#)
    private static let anyway = Pattern(#", anyway(?=[.;]|$)"#)
    private static let startsWithSo = Pattern(#"so\b"#, ignoringCase: true)
    private static let wordAfterComma = Pattern("[^,.?!;:]+, ([A-Za-z']+)")
    private static let contracted = Pattern(#"(?:n't|'(?:ll|d|re|ve|m))$"#)
    private static let limit = 28

    private static func base(_ word: String) -> String { String(word.prefix { $0 != "'" }) }
    private static func isSubject(_ word: String) -> Bool { subjects.contains(base(word)) }
    static func isFinite(_ word: String) -> Bool { finite.contains(word) || contracted.found(in: word) }

    private static func isPurpose(_ lead: String, _ rest: String) -> Bool {
        guard startsWithSo.groups(in: lead, anchored: true) != nil, let word = wordAfterComma.groups(in: rest, anchored: true)?[1]
        else { return false }
        let lower = word.lowercased()
        return word.startsLower && !isSubject(lower) && !joining.contains(lower) && !["or", "which", "who", "not", "though"].contains(lower)
    }

    private static func opened(_ text: String) -> String {
        guard let lead = opener.groups(in: text, anchored: true)?[0] else { return text }
        let rest = text.cut(lead.length)
        return SplitText(rest).words.count > 1 && !isPurpose(lead, rest) ? rest.capitalizedFirst : text
    }

    private struct Clauses {
        let k: [String]
        let g: [String]
        let names: [Bool]

        func start(at p: Int, before n: Int) -> Bool {
            guard p + 1 < n else { return false }
            let w = k[p]
            if ["that's", "there's", "here's", "it's"].contains(w) { return true }
            if w == "there" || w == "here" { return modal.contains(k[p + 1]) }
            if isSubject(w) { return w.contains("'") || !["and", "or", "both", "all"].contains(k[p + 1]) }
            guard determiners.contains(w) || names[p] else { return false }
            for q in (p + 1)..<min(n, p + 7) {
                let x = k[q]
                let near = q <= p + 3
                if g[q].contains(",") { return false }
                if near ? isFinite(x) : modal.contains(x) { return true }
                if x.hasSuffix("'s"), q + 1 < n, k[q + 1].hasSuffix("ing") { return true }
                if subordinate.contains(x) || ["but", "so", "or"].contains(x) || near && ["to", "for"].contains(x) { return false }
            }
            return false
        }

        func isWhole(_ from: Int, _ e: Int) -> Bool {
            let s = joining.contains(k[from]) ? from + 1 : from
            if e - s < 2 { return false }
            if isSubject(k[s]) || ["that", "this", "that's"].contains(k[s]) { return true }
            if k[s] == "not" || k[s] == "no" { return e - s >= 3 }
            if determiners.contains(k[s]), k[(s + 1)..<min(k.count, s + 4)].contains(where: { ["that", "who", "which"].contains($0) }),
                k[s..<e].filter(isFinite).count < 2 {
                return false
            }
            for q in s..<e {
                let w = k[q]
                let before = q > s ? k[q - 1] : ""
                if isFinite(w), !(q - 1 > s && isSubject(before) && !joining.contains(k[q - 2]) && !g[q - 1].contains(",")),
                    !(isSubject(w) && q > s && !joining.contains(before) && !g[q].contains(",")) {
                    return true
                }
                if q > s, past.contains(w) || w.hasSuffix("ed") && w.length > 4, !isSubject(before) { return true }
            }
            return e - s >= 4 && !leading.contains(k[s]) && !determiners.contains(k[s])
        }
    }

    static func polish(_ original: String) -> String {
        var text = opened(original)
        if !text.hasAny(Checker.quoteMarks) {
            text = spokenQuote.replace(in: text) {
                joinedClause.found(in: $0[2]) ? $0[0] : "\($0[1]), “\($0[2].capitalizedFirst)\($0[3].isEmpty ? "." : $0[3])”"
            }
        }
        text = anyway.removed(from: text)
        let split = SplitText(text)
        let words = split.words
        let g = split.gaps
        guard !words.isEmpty, words.count <= 200 else { return text }
        let k = words.map(Words.key)
        let n = k.count
        let names = zip(words, k).map { word, key in
            ("A"..."Z").contains(word.unicodeScalars.first!) && !Words.function.contains(key) && !Words.filler.contains(key)
        }
        let clauses = Clauses(k: k, g: g, names: names)
        let bounds = (0...n).filter { i in
            if i == 0 || i == n || g[i].hasAny("\n?!;:—–…") { return true }
            let mark = String(scalars: g[i].unicodeScalars.prefix { $0 != " " })
            return g[i].hasAny(".") && g[i] != "." && !abbreviation.found(in: words[i - 1] + mark)
        }
        var out = g
        var drop: Set<Int> = []
        var up: Set<Int> = []

        func cut(_ a: Int, _ b: Int, _ cuts: [Int]) {
            if b - a <= limit { return }
            let joins = cuts.filter { $0 - a >= 6 && b - $0 >= 6 }
            let ands = joins.filter { k[$0] == "and" }
            if ands.isEmpty, b - a <= 40 { return }
            guard let j = (ands.isEmpty ? joins : ands).min(by: { (abs(2 * $0 - a - b), $0) < (abs(2 * $1 - a - b), $1) }) else { return }
            if k[j] == "and" {
                drop.insert(j)
                up.insert(j + 1)
            } else {
                up.insert(j)
            }
            out[j] = ". "
            cut(a, j, cuts)
            cut(j, b, cuts)
        }

        for (s, e) in zip(bounds, bounds.dropFirst()) {
            if g[s...e].contains(where: { $0.hasAny(Checker.quoteMarks + "()") }) || g[e].hasAny("?") { continue }
            var last = s
            var segment = s
            var cuts: [Int] = []
            var waiting = subordinate.contains(k[s]) || k[s..<min(e, s + 3)].contains(where: opening.contains)
                || openingPairs.contains(Array(k[s..<min(n, s + 2)]))
                || ["supposing", "providing", "every", "each", "should", "had"].contains(k[s])
            var openedLate = waiting
            for i in (s + 1)..<max(s + 1, e) {
                var comma = out[i] == ", "
                let plain = out[i] == " "
                let w = k[i]
                let previous = k[i - 1]
                let joins = joining.contains(w) && (comma || plain)
                let p = joins ? i + 1 : i
                if p >= n { break }
                if waiting, plain, i - segment >= 4, !joins, isSubject(w), clauses.start(at: i, before: e), !speech.contains(previous),
                    !subordinate.contains(previous), !joining.contains(previous), !["or", "that", "than"].contains(previous),
                    !((i + 1)..<max(i + 1, e)).contains(where: { g[$0].contains(",") && clauses.start(at: $0, before: e) }) {
                    waiting = false
                }
                let told = k[segment..<i].contains(where: Words.said.contains)
                let whole = !waiting && clauses.isWhole(last, i)
                    && !(joining.contains(k[segment]) && segment > last && !clauses.isWhole(segment, i))
                    && !["no", "wait", "sorry", "nope"].contains(previous) && !speech.contains(previous) && !joining.contains(previous)
                    && !Words.filler.contains(previous)
                if comma, !joins, i + 1 < e {
                    let next = ((i + 1)..<e).first { g[$0].contains(",") } ?? e
                    let tag = next - i < 3 || next - i < 4 && ["think", "guess", "mean", "hope", "suppose", "know", "reckon"].contains(k[i + 1])
                    let either = w == "either" && k[i + 1] == "way"
                    let stop = w == "don't" && i + 2 < e || w == "please" && k[i + 1] == "don't"
                    let fresh = Words.said.contains(k[i + 1]) || k[i + 1] == "also" || k[i + 1] == "called"
                    let hangs = openedLate && isSubject(w) || k[last..<i].contains(where: Words.said.contains) && !fresh
                    if whole, clauses.start(at: i, before: e) && !tag && !hangs || either || w == "otherwise" || stop {
                        out[i] = ". "
                        up.insert(i)
                        last = i
                        segment = i
                        cuts = []
                        if either, out[i + 2] == " " { out[i + 2] = ", " }
                        waiting = false
                        openedLate = false
                        continue
                    }
                } else if joins, p + 1 < e, clauses.start(at: p, before: e) {
                    let purpose = w == "so" && (previous == "and" || previous == "just" || k[p].hasSuffix("'ll")
                        || k[(p + 1)..<min(e, p + 5)].contains(where: { $0 == "can" || $0 == "could" })
                        || ["that", "don't", "doesn't", "do", "does", "might", "may", "would", "will", "won't"].contains(k[p + 1]))
                    if plain, !waiting, clauses.isWhole(segment, i), !told, !purpose, i - segment >= 3,
                        !["and", "or", "not", "only"].contains(previous), !isFinite(previous),
                        !(segment..<i).contains(where: {
                            relative.contains(k[$0]) || subordinate.contains(k[$0]) && clauses.start(at: $0 + 1, before: e)
                        }) {
                        out[i] = ", "
                        comma = true
                    }
                    let fresh = base(k[p]) == "i" || Words.said.contains(k[p + 1]) || ["quoted", "also", "called"].contains(k[p + 1])
                    if comma, whole, !(told && w == "and" && !fresh) { cuts.append(i) }
                }
                if comma {
                    if waiting, !joins, !subordinate.contains(w), clauses.start(at: p, before: e) {
                        waiting = false
                    } else if ["if", "when", "whenever", "unless", "once", "although", "while"].contains(k[p]), joins || i - last <= 3,
                        ((i + 2)..<max(i + 2, e)).contains(where: { g[$0].contains(",") }) {
                        waiting = true
                    }
                    segment = i
                }
            }
            cut(last, e, cuts)
        }
        var result = out[0]
        for i in words.indices where !drop.contains(i) {
            result += (up.contains(i) ? words[i].capitalizedFirst : words[i]) + out[i + 1]
        }
        return result
    }
}
