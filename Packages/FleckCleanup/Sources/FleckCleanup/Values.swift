import Foundation

struct Value: Equatable {
    let start: Int
    let end: Int
    let kind: String
    let forms: Set<String>
    let text: String

    func matches(_ other: Value) -> Bool { !forms.isDisjoint(with: other.forms) }
}

private struct Token {
    let word: String
    let start: Int
    let end: Int
    let raw: String
}

enum Values {
    private static let units = Dictionary(uniqueKeysWithValues: "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen"
        .split(separator: " ").enumerated().map { (String($1), $0) })
    private static let tens = Dictionary(uniqueKeysWithValues: "twenty thirty forty fifty sixty seventy eighty ninety"
        .split(separator: " ").enumerated().map { (String($1), 20 + 10 * $0) })
    private static let big: [String: Double] = ["hundred": 100, "thousand": 1000, "million": 1e6, "billion": 1e9]
    private static let ordinals: [String: Int] = {
        var table = Dictionary(uniqueKeysWithValues: "first second third fourth fifth sixth seventh eighth ninth tenth eleventh twelfth thirteenth fourteenth fifteenth sixteenth seventeenth eighteenth nineteenth"
            .split(separator: " ").enumerated().map { (String($1), $0 + 1) })
        table["twentieth"] = 20
        table["thirtieth"] = 30
        return table
    }()
    private static let days: [String: String] = {
        var table: [String: String] = [:]
        for (day, names) in ["mon": "monday", "tue": "tuesday tues", "wed": "wednesday", "thu": "thursday thurs thur",
            "fri": "friday", "sat": "saturday", "sun": "sunday"] {
            table[day] = day
            for name in names.split(separator: " ") {
                table[String(name)] = day
                if name.hasSuffix("day") { table[name + "s"] = day }
            }
        }
        return table
    }()
    private static let months: [String: String] = {
        var table = ["sept": "sep"]
        for name in "january february march april may june july august september october november december".split(separator: " ") {
            table[String(name)] = String(name.prefix(3))
            table[String(name.prefix(3))] = String(name.prefix(3))
        }
        return table
    }()
    private static let dayWords = Words.set("today tomorrow tonight yesterday weekend morning afternoon evening noon midday midnight mornings afternoons evenings weekends")
    private static let risky = Words.set("may march mar sat sun dec jan mon wed fri jun jul")
    private static let minutes = ["five": 5, "ten": 10, "twenty": 20, "quarter": 15, "half": 30]
    private static let notCounting = Words.set("the this that which no another any every each some other blue red green big small little old new last next first second only right left good")
    private static let measures = Words.set("k m g kg km cm mm ml l ft in lb lbs oz mg min mins hr hrs h p")

    private static let punctuation = Set("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~‐‑–—…‘’“”£€¢".unicodeScalars)

    private static func tokens(_ all: [Unicode.Scalar]) -> [Token] {
        func letter(_ at: Int) -> Bool {
            at < all.count && (("a"..."z").contains(all[at]) || ("A"..."Z").contains(all[at]))
        }
        func digit(_ at: Int) -> Bool { at < all.count && ("0"..."9").contains(all[at]) }
        var found: [Token] = []
        var at = 0
        while at < all.count {
            let start = at
            if letter(at) {
                while letter(at) { at += 1 }
                while at < all.count, all[at] == "'" || all[at] == "\u{2019}", letter(at + 1) {
                    at += 1
                    while letter(at) { at += 1 }
                }
            } else if digit(at) {
                while digit(at) { at += 1 }
                while at < all.count, ".,:/".unicodeScalars.contains(all[at]), digit(at + 1) {
                    at += 1
                    while digit(at) { at += 1 }
                }
            } else if punctuation.contains(all[at]) {
                at += 1
            } else {
                at += 1
                continue
            }
            let raw = String(scalars: all[start..<at])
            found.append(Token(word: Words.key(raw), start: start, end: at, raw: raw))
        }
        return found
    }

    private static func format(_ number: Double) -> String {
        var text = withVaList([number]) { arguments in
            var buffer = [CChar](repeating: 0, count: 400)
            vsnprintf(&buffer, buffer.count, "%.4f", arguments)
            return String(cString: buffer)
        }
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    private static func clock(_ hour: Int, _ minute: Int) -> String {
        "t:\((hour + 11) % 12 + 1):\(minute < 10 ? "0" : "")\(minute)"
    }

    private static func ascii(_ digits: String) -> String {
        String(scalars: digits.unicodeScalars.map { scalar in
            guard scalar.isDigit, let value = scalar.properties.numericValue else { return scalar }
            return Unicode.Scalar(UInt8(48 + Int(value)))
        })
    }

    private static func isDecimal(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        return parts.count <= 2 && parts.allSatisfy(\.isDigits)
    }

    private static func withoutGrouping(_ text: String) -> String {
        guard text.contains(",") else { return text }
        let halves = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let groups = halves[0].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard halves.count <= 2, halves.allSatisfy({ !$0.isEmpty }), halves.count == 1 || halves[1].isDigits,
            groups.count > 1, groups.allSatisfy(\.isDigits), (1...3).contains(groups[0].unicodeScalars.count),
            groups.dropFirst().allSatisfy({ $0.unicodeScalars.count == 3 })
        else { return text }
        return text.replacingOccurrences(of: ",", with: "")
    }

    private static func trimmedInteger(_ digits: String) -> String {
        let trimmed = ascii(digits).drop { $0 == "0" }
        return trimmed.isEmpty ? "0" : String(trimmed)
    }

    static func parse(_ text: String) -> [Value] {
        let all = Array(text.unicodeScalars)
        let list = tokens(all)
        let n = list.count
        var out: [Value] = []
        func word(_ at: Int) -> String { at >= 0 && at < n ? list[at].word : "" }
        func touching(_ at: Int) -> Bool { list[at].start == list[at - 1].end }
        func glued(_ at: Int) -> Bool {
            at < n && (touching(at) || all[list[at - 1].end..<list[at].start].allSatisfy(\.isSpace))
        }
        func skip(_ at: Int) -> Int {
            at + 1 < n && ["-", "\u{2010}", "\u{2011}"].contains(word(at)) && touching(at) && touching(at + 1)
                ? at + 1 : at
        }
        func small(_ at: Int) -> (Int?, Int) {
            if let ten = tens[word(at)] {
                let next = skip(at + 1)
                if let unit = units[word(next)], (1...9).contains(unit) { return (ten + unit, next + 1) }
                return (ten, at + 1)
            }
            if let unit = units[word(at)] { return (unit, at + 1) }
            return (nil, at)
        }
        func cardinal(_ start: Int) -> (Double?, Int) {
            var (first, at) = small(start)
            if first == nil {
                guard word(start) == "a", big[word(start + 1)] != nil else { return (nil, start) }
                first = 1
                at = start + 1
            }
            var value = Double(first!)
            var total = 0.0
            var scaled = false
            while true {
                let next = skip(at)
                if word(next) == "hundred" {
                    value *= 100
                    at = next + 1
                    scaled = true
                } else if let scale = big[word(next)] {
                    total += value * scale
                    value = 0
                    at = next + 1
                    scaled = true
                } else {
                    let (more, end) = small(scaled && word(next) == "and" ? next + 1 : next)
                    guard scaled, let more, value.truncatingRemainder(dividingBy: 100) == 0, value == 0 || more < 100
                    else { break }
                    value += Double(more)
                    at = end
                }
            }
            return (total + value, at)
        }
        func put(_ from: Int, _ to: Int, _ kind: String, _ forms: Set<String>) {
            let range = list[from].start..<list[to - 1].end
            out.append(Value(start: range.lowerBound, end: range.upperBound, kind: kind, forms: forms, text: String(scalars: all[range])))
        }

        var i = 0
        while i < n {
            var t = word(i)
            if t.hasSuffix("'s") {
                let base = String(t.dropLast(2))
                if days[base] != nil || months[base] != nil || dayWords.contains(base) { t = base }
            }
            let next = word(i + 1)
            let previous = word(i - 1)
            let previousDigit = previous.unicodeScalars.first?.isDigit ?? false
            let nextDigit = next.unicodeScalars.first?.isDigit ?? false

            if var mins = minutes[t] {
                var j = i + 1
                if t == "twenty", next == "five" {
                    mins = 25
                    j = i + 2
                }
                if word(j) == "minutes" { j += 1 }
                if j + 1 < n, ["past", "to", "after", "till"].contains(word(j)), word(j) != "after" || mins == 15 || mins == 30 {
                    var (hour, end) = small(j + 1)
                    if hour == nil, word(j + 1).isDigits {
                        hour = Int(ascii(word(j + 1)))
                        end = j + 2
                    }
                    if let hour, (1...12).contains(hour) {
                        let before = word(j) == "to" || word(j) == "till"
                        let time = before ? clock(hour == 1 ? 12 : hour - 1, 60 - mins) : clock(hour, mins)
                        if before, [5, 10, 20].contains(mins) {
                            put(i, j, "pair", ["n:\(mins)", mins < 13 ? clock(mins, 0) : "n:20", time])
                            put(j + 1, end, "pair", ["n:\(hour)", clock(hour, 0), time])
                        } else {
                            put(i, end, "time", [time])
                        }
                        i = end
                        continue
                    }
                }
            }
            if t == "half" || t == "quarter" {
                if t == "half", next == "a", word(i + 2) == "dozen" {
                    put(i, i + 3, "number", ["n:6"])
                    i += 3
                    continue
                }
                if t == "half", let hour = units[next], (1...12).contains(hour) {
                    put(i, i + 2, "time", [clock(hour, 30)])
                    i += 2
                    continue
                }
                if !["and", "other", "better", "first", "second", "last"].contains(previous),
                    !["past", "to", "term", "time", "decent"].contains(next),
                    t == "half" || previous == "a" || previous == "three" {
                    put(i, i + 1, "number", [t == "half" ? "n:0.5" : "n:0.25"])
                }
                i += 1
                continue
            }
            if t == "dozen" || t == "couple" {
                put(i, i + 1, "number", t == "dozen" ? ["n:12"] : ["n:2", "w:couple"])
                i += 1
                continue
            }

            var forms: Set<String> = []
            var end = i
            var kind = "number"
            if t.unicodeScalars.first!.isDigit {
                end = i + 1
                if end < n, touching(end), word(end).utf8.allSatisfy({ (97...122).contains($0) }) {
                    let suffix = word(end)
                    if ["st", "nd", "rd", "th"].contains(suffix), t.isDigits {
                        put(i, end + 1, "ordinal", ["o:" + trimmedInteger(t)])
                        i = end + 1
                        continue
                    }
                    if suffix != "am", suffix != "pm" {
                        if measures.contains(suffix) {
                            let plain = t.replacingOccurrences(of: ",", with: "")
                            if isDecimal(plain), let number = Double(ascii(plain)) {
                                put(i, end + 1, "number", ["n:" + format(number * (suffix == "k" ? 1000 : 1))])
                            }
                        } else {
                            put(i, end + 1, "code", ["c:" + (t + suffix).uppercased()])
                        }
                        i = end + 1
                        continue
                    }
                }
                if t.contains(":") {
                    let parts = t.split(separator: ":", omittingEmptySubsequences: false).map { Int(ascii(String($0))) }
                    if parts.count == 2, let hour = parts[0], let minute = parts[1], hour < 25, minute < 60 {
                        forms = [clock(hour == 0 ? 12 : hour, minute)]
                    } else {
                        forms = ["c:" + t]
                    }
                    kind = "time"
                } else if t.contains("/") {
                    forms = ["c:" + t]
                } else {
                    let plain = withoutGrouping(t)
                    if plain.length > 15 {
                        forms = ["c:" + plain]
                    } else if isDecimal(plain), let number = Double(ascii(plain)) {
                        forms = ["n:" + format(number)]
                        let digits = ascii(plain)
                        if digits.count > 1, digits.hasPrefix("0") { forms = ["c:" + plain] }
                        if let whole = Int(digits) {
                            if plain == t, (100...1259).contains(whole), whole % 100 < 60 {
                                forms.insert(clock(whole / 100, whole % 100))
                            }
                            if (1...12).contains(whole) { forms.insert(clock(whole, 0)) }
                        } else {
                            let parts = digits.split(separator: ".").map(String.init)
                            if parts.count == 2, parts[0].count <= 2, parts[1].count == 2, let hour = Int(parts[0]),
                                let minute = Int(parts[1]), minute < 60, (1...12).contains(hour) {
                                forms.insert(clock(hour, minute))
                            }
                        }
                        if let scale = big[word(end)] {
                            forms = ["n:" + format(number * scale)]
                            end += 1
                        }
                    } else {
                        forms = ["c:" + t]
                    }
                }
            } else if t == "a", big[next] != nil {
                let (number, stop) = cardinal(i)
                forms = ["n:" + format(number!)]
                end = stop
            } else if units[t] != nil || tens[t] != nil
                || t == "oh" && glued(i + 1) && glued(i + 2) && (units[next] ?? 10) < 10 && (units[word(i + 2)] ?? 10) < 10 {
                if t == "one" {
                    let counted = previous == "and" && (out.last.map { $0.end >= list[i - 1].start - 1 } ?? false)
                    let joins = (next == "and" || next == "or") && i + 2 < n
                        && (units[word(i + 2)] != nil || word(i + 2) == "a" || word(i + 2) == "half")
                    let pronoun = notCounting.contains(previous)
                        || ["of", "another", "who", "that", "which", "with", "is", "was", "and", "on", "in", "at", "from", "for", "or"].contains(next) && !joins
                        || ["blue", "ones", "someone"].contains(previous)
                        || ["", ".", ",", "?", "!", ";"].contains(next)
                            && !["at", "by", "until", "till", "to", "for", "around", "about", "before", "after", "past", "than", "just", "only"].contains(previous)
                    if !counted, pronoun {
                        i += 1
                        continue
                    }
                }
                var (number, stop) = t == "oh" ? (0, i + 1) : cardinal(i)
                forms = ["n:" + format(number!)]
                var digits = ""
                var k = i
                while k < n, let digit = word(k) == "oh" ? 0 : units[word(k)], digit < 10, k == i || glued(k) {
                    digits += String(digit)
                    k += 1
                }
                if digits.count >= 3 {
                    forms = ["c:" + digits]
                    if !digits.hasPrefix("0") {
                        forms.insert("n:" + format(Double(digits)!))
                        if digits.count == 3, let whole = Int(digits), whole % 100 < 60 {
                            forms.insert(clock(whole / 100, whole % 100))
                        }
                    }
                    stop = k
                    number = nil
                } else if let value = number {
                    var j = skip(stop)
                    if word(j) == "point", units[word(j + 1)] != nil {
                        k = j + 1
                        var decimals = ""
                        while let digit = units[word(k)], digit < 10 {
                            decimals += String(digit)
                            k += 1
                        }
                        if !decimals.isEmpty {
                            var scaled = Double("\(format(value)).\(decimals)")!
                            if let scale = big[word(k)] {
                                scaled *= scale
                                k += 1
                            }
                            forms = ["n:" + format(scaled)]
                            stop = k
                            number = nil
                        }
                    } else if ["pounds", "pound", "dollars", "euros", "quid", "bucks"].contains(word(j)), let cents = small(j + 1).0, (10..<100).contains(cents),
                        ["", ".", ",", "?", "!", ";", "and", "a", "an", "each", "for", "per", "at", "on", "to", "plus", "from", "but", "so", "or", "the", "including", "with"]
                            .contains(word(small(j + 1).1)) {
                        forms = ["n:" + format(value + Double(cents) / 100)]
                        stop = small(j + 1).1
                        number = nil
                    } else if j < n, glued(j), (1...99).contains(value) {
                        var (more, after) = cardinal(j)
                        let zero = word(j) == "oh" && (1...9).contains(units[word(j + 1)] ?? 0)
                        if zero {
                            more = Double(units[word(j + 1)]!)
                            after = j + 2
                        }
                        if let more, word(j) != "a", zero || (10...99).contains(more) {
                            forms = ["n:" + format(value * 100 + more), "n:" + format(value + more / 100)]
                            if value <= 23, more < 60 { forms.insert(clock(Int(value), Int(more))) }
                            stop = after
                            number = nil
                        }
                    }
                    if let value = number {
                        j = skip(stop)
                        if value >= 20, value < 100, value.truncatingRemainder(dividingBy: 10) == 0,
                            let ordinal = ordinals[word(j)], ordinal < 10 {
                            put(i, j + 1, "ordinal", ["o:\(Int(value) + ordinal)"])
                            i = j + 1
                            continue
                        }
                        if (1...12).contains(value) { forms.insert(clock(Int(value), 0)) }
                    }
                }
                end = stop
                if let value = number, word(end) == "and", word(end + 1) == "a", ["half", "quarter"].contains(word(end + 2)) {
                    forms = ["n:" + format(value + (word(end + 2) == "half" ? 0.5 : 0.25))]
                    end += 3
                }
            } else if let ordinal = ordinals[t] {
                let aside = t == "second" && (["a", "one", "per", "every", "thirty"].contains(previous) || next == "of" || next == "thought")
                    || t == "first" && ["thing", "of", "then", "and", ","].contains(next)
                if !aside { put(i, i + 1, "ordinal", ["o:\(ordinal)"]) }
                i += 1
                continue
            } else if days[t] != nil || months[t] != nil {
                let capital = ("A"..."Z").contains(list[i].raw.unicodeScalars.first!)
                let near = previousDigit || nextDigit || ordinals[next] != nil || tens[next] != nil
                    || ["in", "next", "last", "by", "until", "since", "from", "on", "of", "every"].contains(previous)
                let month = (t == "may" || t == "march")
                    && (["in", "of", "by", "until", "since", "next", "last"].contains(previous) || previousDigit)
                if !risky.contains(t)
                    || capital && (i > 0 && ![".", "?", "!"].contains(previous) || near)
                    || near && !["sat", "may", "sun", "march"].contains(t)
                    || month {
                    if let day = days[t] {
                        put(i, i + 1, "weekday", ["d:" + day])
                    } else {
                        put(i, i + 1, "month", ["m:" + months[t]!])
                    }
                }
                i += 1
                continue
            } else if dayWords.contains(t) {
                let name = t == "midday" ? "noon" : t.hasSuffix("s") ? String(t.dropLast()) : t
                let isTime = name == "noon" || name == "midnight"
                put(i, i + 1, isTime ? "time" : "day-word", isTime ? ["w:" + name, clock(12, 0)] : ["w:" + name])
                i += 1
                continue
            } else if t.utf8.count <= 3, nextDigit, touching(i + 1),
                list[i].raw.utf8.allSatisfy({ (65...90).contains($0) }) {
                put(i, i + 2, "code", ["c:" + (t + next).uppercased()])
                i += 2
                continue
            }
            if forms.isEmpty, t.utf8.count == 1, ("A"..."Z").contains(list[i].raw.unicodeScalars.first!), !["a", "i", "o"].contains(t),
                glued(i + 1), ordinals[next] == nil, next != "a" {
                let (number, stop) = next.isDigits ? (nil, i + 2) : cardinal(i + 1)
                if let digits = next.isDigits ? trimmedInteger(next) : number.map(format) {
                    put(i, stop, "code", ["c:" + t.uppercased() + digits])
                    i = stop
                    continue
                }
            }
            if forms.isEmpty {
                i += 1
                continue
            }
            let dotted = ["a", "p", "ap"].contains(word(end)) && word(end + 1) == "." && word(end + 2) == "m" && end + 3 < n
            if ["am", "pm", "o'clock"].contains(word(end)) || dotted {
                let times = forms.filter { $0.hasPrefix("t") }
                if !times.isEmpty { forms = times }
                kind = "time"
                end = min(end + (dotted ? 4 : 1), n)
            }
            if months[word(end)] != nil || months[previous] != nil || previous == "the" && months[word(i - 2)] != nil {
                for form in forms where form.hasPrefix("n:") {
                    if let day = Int(form.dropFirst(2)), day < 32 { forms.insert("o:\(day)") }
                }
            }
            put(i, end, kind, forms)
            i = max(end, i + 1)
        }
        return out
    }

    static func match(_ a: [Value], _ b: [Value]) -> [(raw: Int, out: Int)] {
        var owner: [Int: Int] = [:]
        var claimed: [Int] = []
        func claim(_ i: Int, _ seen: inout Set<Int>) -> Bool {
            let order = b.indices.sorted { (abs($0 - i), $0) < (abs($1 - i), $1) }
            for j in order where !seen.contains(j) && a[i].matches(b[j]) {
                seen.insert(j)
                if owner[j] == nil || claim(owner[j]!, &seen) {
                    if owner[j] == nil { claimed.append(j) }
                    owner[j] = i
                    return true
                }
            }
            return false
        }
        for i in a.indices {
            var seen: Set<Int> = []
            _ = claim(i, &seen)
        }
        return claimed.map { (owner[$0]!, $0) }
    }

    private static let betweenTimeAndPart = Pattern("^ (?:in the |at |this |tomorrow |tomorrow in the )?\\z")
    private static let halfDay = Pattern(#"([ap])\.?m\.?$"#, ignoringCase: true)
    private static let partsOfDay = [("a", Pattern(#"\b(?:mornings?|breakfast|dawn|am|a\.m)\b"#, ignoringCase: true)),
        ("p", Pattern(#"\b(?:afternoons?|evenings?|nights?|tonight|dinner|supper|noon|pm|p\.m)\b"#, ignoringCase: true))]

    static func diff(_ raw: String, _ out: String) -> (missing: [Value], extra: [Value]) {
        let a = parse(raw)
        let b = parse(out)
        let pairs = match(a, b)
        var (missing, extra) = compare(raw, out, a, b, pairs)
        func half(_ value: Value) -> String { halfDay.groups(in: value.text)?[1].lowercased() ?? "" }
        func parts(_ text: String) -> [String] { partsOfDay.filter { $0.1.found(in: text) }.map(\.0) }
        let said = parts(raw)
        let written = parts(out)
        for (i, j) in pairs {
            let x = half(a[i])
            let y = half(b[j])
            if x == y { continue }
            if !x.isEmpty, !(y.isEmpty && written.contains(x)) { missing.append(a[i]) }
            if !y.isEmpty, !x.isEmpty || !said.contains(y) { extra.append(b[j]) }
        }
        missing.removeAll { value in
            guard let part = ["morning": "a", "afternoon": "p", "evening": "p", "night": "p"][value.text.lowercased()] else { return false }
            return pairs.contains { half(b[$0.out]) == part && betweenTimeAndPart.found(in: raw.cut(a[$0.raw].end, value.start).lowercased()) }
        }
        return (missing, extra)
    }

    private static func compare(
        _ raw: String, _ out: String, _ a: [Value], _ b: [Value], _ matched: [(raw: Int, out: Int)]
    ) -> (missing: [Value], extra: [Value]) {
        let pairs = Dictionary(uniqueKeysWithValues: matched.map { ($0.raw, $0.out) })
        let back = Dictionary(uniqueKeysWithValues: matched.map { ($0.out, $0.raw) })
        func counts(_ text: String) -> [String: Int] {
            var table: [String: Int] = [:]
            var current = ""
            for scalar in text.lowercased().unicodeScalars {
                if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                    current.unicodeScalars.append(scalar)
                } else if !current.isEmpty {
                    table[current, default: 0] += 1
                    current = ""
                }
            }
            if !current.isEmpty { table[current, default: 0] += 1 }
            return table
        }
        let rawWords = counts(raw)
        let outWords = counts(out)
        func left(_ x: [Value], _ y: [Value], _ pairs: [Int: Int], _ own: [String: Int], _ other: [String: Int]) -> [Value] {
            x.indices.filter { i in
                if pairs[i] != nil { return false }
                if x[i].kind == "pair" {
                    for k in [i - 1, i + 1] where x.indices.contains(k) && x[k].kind == "pair" {
                        if let j = pairs[k], y[j].kind == "time", x[k].matches(x[i]) { return false }
                    }
                }
                let word = x[i].text.lowercased()
                return !(["one", "first", "second", "a", "half", "quarter"].contains(word)
                    && other[word, default: 0] >= own[word, default: 0])
            }.map { x[$0] }
        }
        return (left(a, b, pairs, rawWords, outWords), left(b, a, back, outWords, rawWords))
    }
}
