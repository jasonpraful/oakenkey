import Foundation

enum TranscriptCleanup {
    static func apply(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var result = trimmed
        result = removeFillers(result)
        result = collapseWhitespace(result)
        result = capitalizeStandaloneI(result)
        result = capitalizeSentences(result)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func removeFillers(_ text: String) -> String {
        guard let regex = CachedRegex.make(#"(?i)(?<![\p{L}\p{N}])(?:u+m+|u+h+|e+r+m*|a+h+|h+m+|mm+)(?![\p{L}\p{N}])[,.]?"#) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
    }

    private static func collapseWhitespace(_ text: String) -> String {
        var result = text
        let pairs: [(String, String)] = [
            (#"[ \t]{2,}"#, " "),
            (#"\s+([,.\?!;:…])"#, "$1"),
            (#"([(\u{201C}"])\s+"#, "$1"),
            (#"\s+([)\u{201D}"])"#, "$1"),
            (#"\n{3,}"#, "\n\n"),
            (#"[ \t]+\n"#, "\n"),
            (#"\n[ \t]+"#, "\n"),
        ]
        for (pattern, template) in pairs {
            guard let regex = CachedRegex.make(pattern) else { continue }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }

    private static func capitalizeStandaloneI(_ text: String) -> String {
        guard let regex = CachedRegex.make(#"(?<![\p{L}\p{N}])i(?=([\s'’]|$)|'(m|d|ll|ve|s)\b)"#) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "I")
    }

    private static func capitalizeSentences(_ text: String) -> String {
        var output = ""
        var capitalizeNext = true
        for character in text {
            if capitalizeNext, character.isLetter {
                output.append(contentsOf: String(character).uppercased())
                capitalizeNext = false
            } else {
                output.append(character)
                if ".!?…\n".contains(character) {
                    capitalizeNext = true
                } else if !character.isWhitespace && character != "\"" && character != "“" && character != "'" {
                    capitalizeNext = false
                }
            }
        }
        return output
    }
}
