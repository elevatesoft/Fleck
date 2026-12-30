extension Unicode.Scalar {
    var isWord: Bool {
        switch properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: properties.numericType != nil
        }
    }

    var isDigit: Bool { properties.numericType == .decimal || properties.numericType == .digit }

    var isSpace: Bool {
        switch value {
        case 0x09...0x0D, 0x1C...0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F,
            0x205F, 0x3000:
            true
        default: false
        }
    }
}

extension String {
    init(scalars: some Sequence<Unicode.Scalar>) {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        self.init(view)
    }

    var strippedOfSpace: String {
        let all = Array(unicodeScalars)
        guard let first = all.firstIndex(where: { !$0.isSpace }),
            let last = all.lastIndex(where: { !$0.isSpace })
        else { return "" }
        return String(scalars: all[first...last])
    }

    var isDigits: Bool { !isEmpty && unicodeScalars.allSatisfy(\.isDigit) }
}

struct SplitText {
    var words: [String] = []
    var gaps: [String] = []
    var spans: [Range<Int>] = []

    init(_ text: String) {
        let all = Array(text.unicodeScalars)
        var last = 0
        var at = 0
        while at < all.count {
            guard all[at].isWord else {
                at += 1
                continue
            }
            let start = at
            while at < all.count {
                if all[at].isWord {
                    at += 1
                } else if all[at] == "'" || all[at] == "\u{2019}", at + 1 < all.count, all[at + 1].isWord {
                    at += 2
                } else {
                    break
                }
            }
            words.append(String(scalars: all[start..<at]))
            gaps.append(String(scalars: all[last..<start]))
            spans.append(start..<at)
            last = at
        }
        gaps.append(String(scalars: all[last...]))
    }
}

enum Words {
    static let filler = set("um uh uhh umm uhm erm er eh hmm hm mm mmm ah oh okay ok so well right yeah yep like just really please basically actually literally honestly anyway now then see look listen know mean course")
    static let light = set("go going get getting come put take let make doing done having")
    static let function = set("a an the this that these those it its it's that's there there's is are was were be been being am i'm and or but nor of to in on at by for with from as into onto up out off over i me my you your he she we they him her us them his their our he's she's they're we're you're i've i'll i'd we'll we've we'd who which whose what's will would do does did have has had 's s if when one ones because cause since while then than also too it'll").union(light).union(["got"])
    static let obligation = set("need needs want wanna gotta got should must ought remember remind note self let forget gonna going hope")
    static let negation = set("no not never none nobody nothing nowhere neither nor cannot without hardly barely")
    static let said = set("said says say told tells asked asks thinks thought reckons wants mentioned promised")
    static let hedge: [String: String] = ["apparently": "h", "maybe": "h", "probably": "h", "might": "h", "possibly": "h", "perhaps": "h", "supposedly": "h", "reportedly": "h", "presumably": "h", "allegedly": "h", "think": "h", "guess": "h", "reckon": "h", "reckons": "h", "suppose": "h", "thinks": "h", "believe": "h", "seems": "h", "likely": "h", "could": "h", "may": "h", "about": "q", "around": "q", "roughly": "q", "almost": "q", "nearly": "q", "approximately": "q", "least": "q", "most": "q", "only": "o", "still": "o", "yet": "o", "until": "c", "unless": "c", "except": "c", "without": "n", "before": "c", "after": "c", "if": "c"]
    static let sameHedge: [Set<String>] = [["like","what","about","around","roughly","approximately","maybe","say","ish"], ["think","probably","reckon","guess","maybe","perhaps","possibly","might","suppose"], ["if","whether","when","while","once"], ["until","till","til"], ["only","just"], ["because","since","as","cause"], ["supposed","apparently","supposedly"], ["nearly","almost"]]

    static func set(_ list: String) -> Set<String> { Set(list.split(separator: " ").map(String.init)) }

    static func key(_ word: String) -> String {
        String(scalars: word.lowercased().unicodeScalars.map { $0 == "\u{2019}" ? "'" : $0 })
    }

    static func isNegative(_ word: String) -> Bool { negation.contains(word) || word.hasSuffix("n't") }

    static func stem(_ word: String) -> String {
        var letters = Array(word.unicodeScalars)
        func ends(_ suffix: String) -> Bool { letters.suffix(suffix.unicodeScalars.count).elementsEqual(suffix.unicodeScalars) }
        for ending in ["'s", "'re", "'ve", "'ll", "'d", "'m"] where ends(ending) {
            letters.removeLast(ending.count)
            break
        }
        for ending in ["ing", "ied", "ies", "ed", "es", "s", "er", "ly", "e", "y"]
        where ends(ending) && letters.count - ending.count >= 3 {
            letters.removeLast(ending.count)
            break
        }
        if letters.count > 3, letters[letters.count - 1] == letters[letters.count - 2] { letters.removeLast() }
        return String(scalars: letters)
    }

    static func isContent(_ word: String) -> Bool {
        !function.contains(word) && !filler.contains(word) && !obligation.contains(word)
            && !isNegative(word) && hedge[word] == nil
    }
}
