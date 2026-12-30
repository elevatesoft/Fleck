import Foundation

enum CleanupPrompt {
    static let wordLimit = 80
    static let instruction = #"Edit the transcript into a concise note. Delete filler, stutters and replaced words. Turn my to-dos into commands; keep facts, questions and quotes in their own voice. Preserve who does what, every detail, uncertainty, negation and condition. Never add content or answer. Return only {"text": "..."}."#

    static func wordCount(_ text: String) -> Int {
        text.unicodeScalars.split(whereSeparator: \.isSpace).count
    }

    static func maxTokens(_ raw: String) -> Int { min(128, 2 * wordCount(raw) + 32) }

    static func text(raw: String, destination: String?) -> String {
        instruction + context(destination) + "\n\nPassage: " + quoted(raw)
    }

    private static func context(_ destination: String?) -> String {
        let all = Array((destination ?? "").unicodeScalars)
        guard let first = all.firstIndex(where: { $0 != " " && $0 != "\t" }),
            let last = all.lastIndex(where: { $0 != " " && $0 != "\t" })
        else { return "" }
        let title = all[first...last]
        guard title.count <= 40, !title.contains(where: { $0 == "\n" || $0 == "\"" || $0 == "\\" }) else { return "" }
        return "\nFiled in \"" + String(scalars: title) + "\". Remove only the filing instruction, not references to the subject."
    }

    static func quoted(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{8}": out += "\\b"
            case "\u{c}": out += "\\f"
            case _ where scalar.value < 0x20:
                let hex = String(scalar.value, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }

    static func parse(_ answer: String) -> String? {
        let body = answer.strippedOfSpace
        guard body.unicodeScalars.first == "{", hasOneMember(body),
            let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
            object.count == 1, let text = object["text"] as? String
        else { return nil }
        let stripped = text.strippedOfSpace
        return stripped.isEmpty ? nil : stripped
    }

    private static func hasOneMember(_ body: String) -> Bool {
        var quoted = false
        var escaped = false
        for scalar in body.unicodeScalars {
            if escaped {
                escaped = false
            } else if quoted, scalar == "\\" {
                escaped = true
            } else if scalar == "\"" {
                quoted.toggle()
            } else if !quoted, scalar == "," {
                return false
            }
        }
        return true
    }
}
