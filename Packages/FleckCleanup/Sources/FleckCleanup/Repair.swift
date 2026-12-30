import Foundation

extension Checker {
    private static let linking = Words.set("at on in to for by from about around the a an is was of only just like")
    private static let lowerNounAfter = Pattern("[ -]([a-z]+)")
    private static let lowerWordAfter = Pattern(" ([a-z]+)")
    private static let wordAfter = Pattern("[ -]?([a-z]+)")
    private static let quoteOpen = Pattern(#"([,:]?) ?[“"]([A-Z])(?=[a-z'’ ])"#)
    private static let quoteClose = Pattern(#"([.,!?])[”"](?= [a-z])"#)
    private static let quotes = Pattern(#"[“”"]"#)
    private static let anyQuote = Pattern("[\"“”«»]")
    private static let place = Pattern(#"\b(?:in|at|on) $"#)
    private static let leadingFiller = Pattern(#"^(?:(?:um|uh|er|okay|so|right|well)\b[,.…]?\s*)+"#, ignoringCase: true)
    private static let trailingFiller = Pattern(#"(?:[,…—–-]*\s*\b(?:um|uh|er)\b)+$"#, ignoringCase: true)
    private static let innerFiller = Pattern(#",? \b(?:um|uh|er)\b,?"#, ignoringCase: true)
    private static let dashes = Pattern("[…—–]+")
    private static let leadingMarks = Pattern(#"^[\s,;:—–-]+"#)
    private static let trailingMarks = Pattern(#"(?:[\s,;:—–-]|\b(?:and|a|but|um|uh)\b)+$"#)
    private static let correctedClock = Pattern(
        #"(^|\bat[ \t]+)([0-9]{1,2})(?:[ \t]+|:)([0-5][0-9])([ \t]+(?:am|pm)\b)?((?:[ \t]*,[ \t]*|[ \t]+)sorry(?:[ \t]*,[ \t]*|[ \t]+))\2(?:[ \t]+|:)([0-5][0-9])([ \t]+(?:am|pm)\b)?(?=$|[,.!?;]|[ \t]+(?:on|at|today|tomorrow|tonight)\b)"#,
        ignoringCase: true
    )
    private static let possessiveEnd = Pattern("['’]s$")
    private static let possessiveStart = Pattern(#"['’]s\b"#)
    private static let spanJoin = Pattern("^ ?(?:to|until|till|and|-|–) ?(?:the )?\\z")
    private static let filed = Pattern("(?:For|At|In|On|Under) (?:the |my |our )?([^,:.]+)[,:] (?=[A-Za-z0-9])")
    private static let headingCommands = Words.set("add buy call check email finish get include order pay pick remind remove review save send schedule update write")
    private static let headingContinuation = Words.set("am is are was were has have had can could will would should may might must costs contains means includes which whose that and or")
    private static let resumedRecipient = Pattern(
        #"(\bfor[ \t]+)(?:mom|mum|dad|mother|father)[.,][ \t]+sorry,?[ \t]+i[ \t]+mean,?[ \t]+(mom|mum|dad|mother|father)(?=$|[.!?])"#,
        ignoringCase: true
    )
    private static let beforeIll = Words.set("been being feel feels feeling felt very seriously too quite not got fell")
    private static let afterIll = Words.set("ill and but so or because since as if when while though although until till after before with from on in at to of for during by last yesterday today tonight tomorrow again right now this that all the a my his her our their i he she we they it")
    private static let beforeShed = Words.set("the a my our your his her their this that new old garden tool bike")
    private static let sentenceMark = Pattern("[.?!]")
    private static let sentenceEnd = Pattern(#"[.?!]\s*$"#)
    private static let sentenceStart = Pattern(#"([.?!]\s+)([a-z])"#)
    private static let lightOpening = Pattern(#"^(?:(?:um|uh|er|erm)\b[,.…]?\s*|(?:okay|ok|so|right)[,.…]\s*)+(?=[A-Za-z0-9])"#, ignoringCase: true)
    private static let lightFiller = Pattern(#"(?:,\s*|\s+)(?:um|uh|er|erm|uhh|umm)\b(?:,|…)?(?=\s|[.?!]|$)"#, ignoringCase: true)
    private static let loneI = Pattern(#"(?<![A-Za-z0-9'’])i(?![A-Za-z0-9])"#)
    private static let stutter = Pattern(#"(?<![^ ])([A-Za-z0-9']+)((?:,? \1(?![^ ,.;:?!]))+)"#, ignoringCase: true)

    static func undo(_ raw: String, _ out: String, _ issue: Issue) -> String? {
        let rs = SplitText(raw)
        let os = SplitText(out)
        if issue.kind == "quote" {
            let opened = quoteOpen.replace(in: out) { " " + ($0[2] == "I" ? "I" : $0[2].lowercased()) }
            return quotes.removed(from: quoteClose.replace(in: opened) { ".,".contains($0[1]) ? "," : $0[1] })
        }
        if issue.kind == "about" {
            let wanted = Values.parse("at " + issue.why)
            for value in Values.parse(out) where value.text.lowercased() == issue.why.lowercased() || wanted.contains(where: value.matches) {
                if value.start > 0, out.cut(value.start - 1, value.start).hasAny("£$€") {
                    return out.cut(0, value.start - 1) + "about " + out.cut(value.start - 1)
                }
                let around = ["time", "month", "weekday", "day-word"].contains(value.kind)
                let before = out.cut(0, value.start)
                let rest = out.cut(value.start)
                let word = around ? "around " : "about "
                let plain = value.start > 0 || rest.startsLower || rest.unicodeScalars.first!.isDigit
                return (around ? place.removed(from: before) : before) + (plain ? word : word.capitalizedFirst) + rest
            }
            return nil
        }
        if issue.kind == "currency" { return Pattern("[" + issue.why + #"]\s?(?=[0-9])"#).removed(from: out) }
        switch issue.place {
        case .none:
            return nil
        case .end(let mark):
            let end = os.spans[os.spans.count - 1].upperBound
            let tail = out.cut(end)
            return out.cut(0, end) + (sentenceMark.found(in: tail) ? sentenceMark.replace(in: tail, limit: 1) { _ in mark } : mark + tail)
        case .gap(let n, let k):
            if issue.kind == "question", issue.why == "withdrawn" {
                return out.cut(0, os.spans[n - 1].upperBound) + " " + out.cut(os.spans[n].lowerBound)
            }
            if issue.kind == "address" {
                return out.cut(0, os.spans[n - 1].upperBound) + issue.why + rs.words[k] + out.cut(os.spans[n].upperBound)
            }
            var word = os.words[n]
            if Words.key(word) == Words.key(rs.words[k]), rs.words[k].startsLower { word = rs.words[k] }
            var gap = rs.gaps[k]
            if gap.hasAny(".!?") { word = word.capitalizedFirst }
            if base(Words.key(word)) == "i" { word = "I" + word.cut(1) }
            if issue.kind == "question", issue.why.isEmpty || gap.hasAny(".") {
                gap = issue.why.isEmpty ? "? " : ". "
                word = word.capitalizedFirst
            }
            return out.cut(0, os.spans[n - 1].upperBound) + gap + word + out.cut(os.spans[n].upperBound)
        case .edit(let index):
            let a = keys(rs)
            let b = keys(os)
            let ops = align(rs, a, b)
            let (i, u) = (ops[index].i, ops[index].u)
            var n = index
            while n + 2 < ops.count, ops[n + 1].k - ops[n + 1].i <= 2, ops[n + 2].tag != .equal,
                !Set(a[i..<ops[n].k]).isDisjoint(with: b[ops[n + 2].u..<ops[n + 2].v]) {
                n += 2
            }
            let (k, v) = (ops[n].k, ops[n].v)
            let left = u > 0 ? out.cut(0, os.spans[u - 1].upperBound) : ""
            if i == k {
                let gap = i > 0 && i < rs.words.count ? rs.gaps[i] : v == os.words.count ? os.gaps[v] : ""
                let rest = v < os.words.count ? out.cut(os.spans[v].lowerBound) : ""
                return left.isEmpty ? rest.capitalizedFirst : left + gap + rest
            }
            var piece = raw.cut(rs.spans[i].lowerBound, rs.spans[k - 1].upperBound)
            if !piece.lowercased().hasPrefix("like") { piece = leadingFiller.removed(from: piece) }
            piece = innerFiller.removed(from: trailingFiller.removed(from: piece))
            if piece.isEmpty { return nil }
            piece = loneI.replace(in: piece) { _ in "I" }
            var right = out.cut(v < os.words.count ? os.spans[v].lowerBound : os.spans.last!.upperBound)
            var leftGap = u > 0 ? rs.gaps[i] : ""
            if u > 0, u < os.words.count, os.gaps[u].hasAny(".!?"), !rs.gaps[i].hasAny(".!?") {
                leftGap = os.gaps[u].unicodeScalars.last!.isSpace ? os.gaps[u] : os.gaps[u] + " "
                piece = piece.capitalizedFirst
            }
            if u == 0 { piece = piece.capitalizedFirst }
            guard v < os.words.count else { return left + leftGap + piece + right }
            var rightGap = k < rs.words.count ? rs.gaps[k] : os.gaps[v]
            let word = os.words[v]
            if k < rs.words.count, !rightGap.hasAny(".!?"), Words.key(word) == Words.key(rs.words[k]), rs.words[k].startsLower {
                right = rs.words[k] + right.cut(word.length)
            }
            if k + 1 < rs.words.count, v + 1 < os.words.count, b[v] == a[k], word.startsUpper, word != right.cut(0, word.length),
                rs.gaps[k + 1] == " ", os.gaps[v + 1] == ", " {
                right = right.cut(0, word.length) + right.cut(word.length + 1)
            }
            if rightGap.strippedOfSpace == "…" { rightGap = dashes.replace(in: rightGap) { _ in "," } }
            return left + leftGap + piece + rightGap + right
        }
    }

    static func mend(_ raw: String, _ out: String, _ destination: String?) -> (text: String?, first: [Issue]) {
        let first = find(raw, out, destination)
        if first.count > 12 { return (nil, first) }
        var current = out
        var left = first
        for _ in 0..<6 {
            if left.isEmpty { return (current, first) }
            var best: (text: String, issues: [Issue])?
            for issue in left {
                guard let text = undo(raw, current, issue), !text.isEmpty, text != current else { continue }
                let issues = find(raw, text, destination)
                if issues.count < best?.issues.count ?? left.count { best = (text, issues) }
            }
            guard let best else { return (nil, first) }
            current = best.text
            left = best.issues
        }
        return (left.isEmpty ? current : nil, first)
    }

    static func settle(_ text: String) -> String {
        var text = text
        for _ in 0..<4 {
            guard let next = settleOnce(text), next != text else { return text }
            text = next
        }
        return text
    }

    private static func settleOnce(_ text: String) -> String? {
        if text.hasAny(quoteMarks) { return nil }
        let split = SplitText(text)
        let gaps = split.gaps
        let spans = split.spans
        let a = keys(split)
        var position = 0
        while let (j, e) = cue(a, gaps, position, a.count) {
            position = e
            if j == 0 || e >= a.count { continue }
            let said = a[j..<e]
            if said.allSatisfy({ $0 == "actually" || $0 == "well" }) { continue }
            let detached = !gaps[j].strippedOfSpace.isEmpty
            if said.elementsEqual(["no"]), detached, gaps[e].strippedOfSpace.isEmpty {
                let rest = text.cut(spans[e].lowerBound)
                if let value = Values.parse(rest).first, value.start == 0,
                    let word = lowerWordAfter.groups(in: rest.cut(value.end), anchored: true)?[1], Words.isContent(word) {
                    continue
                }
            }
            if said.contains("make"), said.allSatisfy({ ["make", "that", "it"].contains($0) }) {
                let low = stride(from: j, to: 0, by: -1).first { gaps[$0].hasAny(".?!") } ?? 0
                if !detached || a[low..<j].contains(where: { ["if", "unless", "when", "whenever", "once"].contains($0) }) { continue }
            }
            var f = e
            while f < a.count, f < e + 2, linking.contains(a[f]) { f += 1 }
            let base = spans[e].lowerBound
            let head = text.cut(0, spans[j - 1].upperBound)
            let later = Values.parse(text.cut(base))
            if f < a.count, let new = later.first, new.start <= spans[f].lowerBound - base {
                let whole = chain(text.cut(base), later, new)
                let newText = text.cut(base + whole.start, base + whole.end)
                let tail = text.cut(base + whole.end)
                if possessiveEnd.found(in: newText) || possessiveStart.groups(in: tail, anchored: true) != nil { continue }
                func noun(_ text: String) -> String {
                    let word = lowerNounAfter.groups(in: text, anchored: true)?[1] ?? ""
                    return Words.isContent(word) ? word : ""
                }
                let unit = noun(tail)
                let unitStem = Words.stem(unit)
                let olds = Values.parse(head).filter { compatible($0, new) && !$0.matches(new) }
                func owner(_ value: Value) -> String { Words.stem(noun(head.cut(value.end))) }
                if said.contains("make") {
                    var fit = unit.isEmpty ? [] : olds.filter { owner($0) == unitStem }
                    if fit.isEmpty, unit.isEmpty || olds.allSatisfy({ owner($0).isEmpty }) { fit = olds }
                    let near = fit.filter { CleanupPrompt.wordCount(head.cut($0.end)) <= 12 }
                    guard let old = near.last else { continue }
                    if near.count != 1, !unit.isEmpty || head.cut(old.end).hasAny(".?!") { continue }
                    let rest = leadingMarks.removed(from: !unit.isEmpty && owner(old) == unitStem ? tail.cut(unit.length + 1) : tail)
                    let body = trailingMarks.removed(from: head.cut(old.end) + (gaps[j].hasAny(".?!") ? gaps[j] : ""))
                    let bodyEnds = body.cut(body.length - 1).hasAny(".?!")
                    let joined: String
                    if rest.isEmpty || rest.cut(0, 1).hasAny(".?!") {
                        joined = body + (body.isEmpty || bodyEnds ? rest.cut(1) : rest)
                    } else if bodyEnds {
                        joined = body + " " + rest.capitalizedFirst
                    } else {
                        joined = body + ", " + rest
                    }
                    return head.cut(0, old.start) + newText + joined
                }
                let clause = a.indices.dropFirst(e + 1).first {
                    !gaps[$0].strippedOfSpace.isEmpty || ["and", "but", "so", "because"].contains(a[$0])
                } ?? a.count
                if a[e..<clause].contains(where: Polish.isFinite) { continue }
                guard var old = olds.last else { continue }
                let heads = Values.parse(head)
                let wide = chain(head, heads, old)
                if wide != (old.start, old.end), heads.contains(where: {
                    $0.end <= wide.start && spanJoin.found(in: head.cut($0.end, wide.start).lowercased())
                }) {
                    continue
                }
                old = Value(start: wide.start, end: wide.end, kind: old.kind, forms: old.forms, text: old.text)
                let gap = head.cut(old.end)
                if CleanupPrompt.wordCount(gap) > 2 || (gap + gaps[j]).hasAny(".?!") { continue }
                let left = head.cut(0, old.start)
                let name = owner(old)
                if !name.isEmpty, unitStem != name {
                    let next = wordAfter.groups(in: tail, anchored: true)?[1] ?? ""
                    if ["and", "with", "for", "at", "on", "in", "because", "so", "to", "from"].contains(next)
                        || tail.strippedOfSpace.isEmpty || tail.cut(0, 1).hasAny(",.;") {
                        return left + newText + gap + tail
                    }
                    continue
                }
                if !gap.strippedOfSpace.isEmpty, name.isEmpty { continue }
                return left + newText + tail
            }
            if gaps[j].hasAny(".?!") { continue }
            let w = a[e]
            guard Words.isContent(w) || subjects.contains(w) || ["for", "to", "on", "at", "with", "from"].contains(w) else { continue }
            for p in stride(from: j - 1, to: max(-1, j - 7), by: -1) {
                if gaps[(p + 1)...j].contains(where: { $0.hasAny(".?!;") }) { break }
                if a[p] == w, subjects.contains(w) {
                    let later = Set(a.dropFirst(e + 1).prefix(7).map(Words.stem))
                    if said.allSatisfy({ ["sorry", "actually", "well"].contains($0) })
                        || !a[(p + 1)..<j].contains(where: { Words.isContent($0) && later.contains(Words.stem($0)) }) {
                        continue
                    }
                }
                if a[p] == w { return text.cut(0, spans[p].upperBound) + text.cut(spans[e].upperBound) }
            }
        }
        return nil
    }

    static func rebuild(_ raw: String, _ out: String) -> String {
        let rs = SplitText(raw)
        let os = SplitText(out)
        var m: [Int: Int] = [:]
        for op in align(rs, keys(rs), keys(os)) where op.tag == .equal {
            for step in 0..<(op.k - op.i) { m[op.i + step] = op.u + step }
        }
        let rawQuotes = raw.hasAny(quoteMarks)
        var s = ""
        for (p, original) in rs.words.enumerated() {
            var word = original
            var gap = rs.gaps[p]
            let q = m[p]
            if let q, p == 0 ? q == 0 : m[p - 1] == q - 1 { gap = os.gaps[q] }
            if gap.hasAny(quoteMarks), !rawQuotes { gap = anyQuote.removed(from: rs.gaps[p]) }
            if let q {
                let keep = os.words[q].startsUpper && word.startsLower && !sentenceEnd.found(in: s + gap)
                    && Words.key(word) != "i" && os.gaps[q].hasAny(".?!") && !s.isEmpty
                if !keep { word = os.words[q] }
            }
            s += gap + word
        }
        s += m[rs.words.count - 1] == os.words.count - 1 ? os.gaps[os.words.count] : rs.gaps[rs.words.count]
        s = sentenceStart.replace(in: s) { $0[1] + $0[2].uppercased() }
        if Words.key(rs.words[0]) != Words.key(os.words[0]) {
            let opening = Pattern("(?<=[a-z,] )" + NSRegularExpression.escapedPattern(for: os.words[0]) + #"\b"#)
            s = opening.replace(in: s, limit: 1) {
                raw.contains($0[0].lowercased()) && !raw.contains($0[0]) && $0[0] != "I" ? $0[0].lowercased() : $0[0]
            }
        }
        return light(s)
    }

    static func light(_ raw: String) -> String {
        var text = lightFiller.removed(from: lightOpening.removed(from: raw))
        text = stutter.replacePlaced(in: text) { groups, isAtStart in
            let word = groups[1]
            let lower = word.lowercased()
            let repeats = groups[2].unicodeScalars.split { $0 == " " || $0 == "," }.map { String($0) }
            let meant = ["very", "really", "no", "had", "that", "bye", "so"].contains(lower) || word.isDigits
                || groups[2].contains(",") && !["i", "the", "a", "and", "we", "but", "to", "my", "our"].contains(lower)
                || repeats.contains { $0 != word && !(isAtStart && $0 == lower && Words.function.contains(lower)) }
                || !isAtStart && word.startsUpper && word != "I"
            return meant ? groups[0] : word
        }
        text = settle(text).strippedOfSpace.capitalizedFirst
        return text.unicodeScalars.last?.isWord == true ? text + "." : text
    }

    private static func commas(_ raw: String, _ text: String) -> String {
        let rs = SplitText(raw)
        let os = SplitText(text)
        let a = keys(rs)
        var gaps = os.gaps
        var ends: Set<Int> = []
        var position = 0
        while let found = cue(a, rs.gaps, position, a.count) {
            position = found.end
            ends.insert(rs.gaps.indices.dropFirst(position + 1).first { !rs.gaps[$0].strippedOfSpace.isEmpty } ?? 0)
        }
        for op in align(rs, a, keys(os)) where op.tag == .equal {
            for step in 1..<max(1, op.k - op.i) where !ends.contains(op.i + step) && rs.gaps[op.i + step] == ", " && os.gaps[op.u + step] == " " {
                gaps[op.u + step] = ", "
            }
        }
        return gaps[0] + zip(os.words, gaps.dropFirst()).map { $0 + $1 }.joined()
    }

    private static func better(_ raw: String, _ old: String, _ new: String, _ destination: String?) -> String {
        new != old && find(raw, new, destination).count <= find(raw, old, destination).count ? new : old
    }

    private static func restored(_ raw: String, _ out: String) -> String {
        let written = keys(SplitText(out))
        let marked = Dictionary(written.filter { $0.contains("'") }.map { ($0.replacingOccurrences(of: "'", with: ""), $0) }) { $1 }
        let said = Set(written)
        let split = SplitText(raw)
        let heard = keys(split)
        func isOwnWord(_ at: Int, _ full: String) -> Bool {
            let before = at > 0 ? heard[at - 1] : ""
            if heard[at] == "ill" { return beforeIll.contains(before) || at + 1 == heard.count || afterIll.contains(heard[at + 1]) }
            if heard[at] == "shed" { return beforeShed.contains(before) }
            return ["were", "well", "its"].contains(heard[at])
                && heard.count { $0 == heard[at] || $0 == full } > written.count { $0 == full }
        }
        return split.gaps[0] + zip(split.words, split.gaps.dropFirst()).enumerated().map { index, pair in
            let (word, gap) = pair
            guard let full = marked[heard[index]], !said.contains(heard[index]), !isOwnWord(index, full) else { return word + gap }
            let at = base(full).length
            return word.cut(0, at) + "'" + word.cut(at) + gap
        }.joined()
    }

    private static func unfiled(_ text: String, _ destination: String?) -> String {
        guard let destination else { return text }
        let title = keys(SplitText(destination))
        guard !title.isEmpty, title != ["inbox"] else { return text }
        if let found = filed.groups(in: text, anchored: true), keys(SplitText(found[1])) == title {
            let rest = text.cut(found[0].length)
            if SplitText(rest).words.count >= 3 { return rest.capitalizedFirst }
        }
        let split = SplitText(text)
        let words = keys(split)
        let wrapped = words.starts(with: ["add", "to"])
        let start = wrapped ? 2 : 0
        let end = start + title.count
        guard end < words.count, words[start..<end].elementsEqual(title),
              split.gaps[0].strippedOfSpace.isEmpty, !headingContinuation.contains(words[end])
        else { return text }
        let separator = split.gaps[end]
        guard separator.unicodeScalars.allSatisfy({ $0.isSpace || ",.:—–".unicodeScalars.contains($0) }),
              wrapped || separator.hasAny(",.:—–") || headingCommands.contains(words[end])
        else { return text }
        return text.cut(split.spans[end].lowerBound).capitalizedFirst
    }

    static func final(
        _ raw: String, _ out: String, _ rules: String, _ destination: String?
    ) -> (text: String, source: CleanupResult.Source, issues: [Issue]) {
        var saved = checked(raw, out, rules, destination)
        let original = rules.strippedOfSpace.isEmpty ? raw : rules
        if saved.source != .empty, saved.source != .bounds,
            (saved.text == original ? !out.strippedOfSpace.isEmpty && losesNegation(raw, out) : losesNegation(raw, saved.text)) {
            let issues = saved.issues.contains { $0.kind == "negation" } ? saved.issues : saved.issues + [Issue("negation", .none)]
            saved = (original, .rules, issues)
        }
        let isRules = [.empty, .bounds, .rules, .rulesPlain, .rulesUnchecked].contains(saved.source)
        if !isRules && !rules.strippedOfSpace.isEmpty && unsure(raw, saved.text) {
            saved = (rules, .rules, saved.issues)
        }
        if saved.source != .empty, saved.source != .bounds, losesAddressRecipient(raw, saved.text) {
            let safe = losesAddressRecipient(raw, original) || losesNegation(raw, original) ? raw : original
            saved = (safe, .rules, saved.issues + [Issue("address-recipient", .none)])
        }
        if saved.source != .empty, saved.source != .bounds {
            saved.text = unfiled(saved.text, destination)
            if !raw.hasAny(quoteMarks), !saved.text.hasAny(quoteMarks), resumedRecipient.found(in: raw) {
                saved.text = resumedRecipient.replace(in: saved.text) { $0[1] + $0[2] }
            }
        }
        return saved
    }

    private static func checked(
        _ spoken: String, _ out: String, _ rules: String, _ destination: String?
    ) -> (text: String, source: CleanupResult.Source, issues: [Issue]) {
        if SplitText(spoken).words.isEmpty { return (spoken, .empty, []) }
        if [spoken, out, rules].contains(where: { $0.length > 8192 || SplitText($0).words.count > 200 }) {
            return (rules.isEmpty ? spoken : rules, .bounds, [])
        }
        let restoredSpeech = restored(spoken, out)
        let raw = atomicCorrectedClocks(restoredSpeech)
        let plainRules = rules.isEmpty ? restoredSpeech : rules
        var first: [Issue] = []
        var fallbacks: [(String, CleanupResult.Source)] = []
        if !SplitText(out).words.isEmpty {
            let mended = mend(raw, out, destination)
            first = mended.first
            if let text = mended.text {
                let done = settle(text)
                let settles = done != text && find(raw, done, destination).isEmpty
                var saved = settles ? done : text
                if !first.isEmpty { saved = better(raw, saved, commas(raw, saved), destination) }
                saved = better(raw, saved, Polish.polish(saved), destination)
                return (saved, settles ? .settled : first.isEmpty ? .model : .mended, first)
            }
            fallbacks.append((rebuild(raw, out), .rebuilt))
        }
        fallbacks += [(settle(atomicCorrectedClocks(rules)), .rules), (light(raw), .light), (rules, .rulesPlain)]
        for (text, source) in fallbacks where !text.isEmpty && find(raw, text, destination).isEmpty {
            return (better(raw, text, Polish.polish(text), destination), source, first)
        }
        return (losesReminderRequest(raw, plainRules) ? raw : plainRules, .rulesUnchecked, first)
    }

    private static func atomicCorrectedClocks(_ text: String) -> String {
        guard !text.hasAny(quoteMarks) else { return text }
        return correctedClock.replace(in: text) { match in
            let maximumHour = match[4].isEmpty && match[7].isEmpty ? 23 : 12
            guard let hour = Int(match[2]), (1...maximumHour).contains(hour),
                  match[3] != match[6] || match[4].lowercased() != match[7].lowercased()
            else { return match[0] }
            return match[1] + match[2] + ":" + match[3] + match[4] + match[5] + match[2] + ":" + match[6] + match[7]
        }
    }
}
