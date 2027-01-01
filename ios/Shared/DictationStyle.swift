import UIKit

/// How a transcript is written down. The words stay the same. Only capitals and
/// punctuation change.
enum DictationStyle: String, CaseIterable, Identifiable {
    case formal, casual, veryCasual, excited

    var id: Self { self }

    var name: String {
        switch self {
        case .formal: return "Formal"
        case .casual: return "Casual"
        case .veryCasual: return "Very Casual"
        case .excited: return "Excited"
        }
    }

    var summary: String {
        switch self {
        case .formal: return "Capitals and full punctuation"
        case .casual: return "Capitals, less punctuation"
        case .veryCasual: return "No capitals, less punctuation"
        case .excited: return "More exclamation marks"
        }
    }

    static let sample = "Hey, are you free for lunch tomorrow? Let’s do 12 if that works for you."

    /// `isFinished` is false for live words, which may not be the end of a sentence.
    @MainActor
    func apply(_ text: String, isFinished: Bool = true) -> String {
        switch self {
        case .formal:
            return text
        case .casual:
            return Self.lighten(text, isFinished: isFinished)
        case .veryCasual:
            return Self.lowercaseStarts(Self.lighten(text, isFinished: isFinished))
        case .excited:
            return text.replacingOccurrences(of: #"(?<![.\d])\.(?=\s|$)"#, with: "!", options: .regularExpression)
        }
    }

    /// Drops commas and the last full stop, as people do in messages. Commas
    /// inside numbers stay.
    private static func lighten(_ text: String, isFinished: Bool) -> String {
        let result = text.replacingOccurrences(of: #",(?=\s|$)"#, with: "", options: .regularExpression)
        guard isFinished else { return result }
        return result.replacingOccurrences(of: #"(?<!\.)\.\s*$"#, with: "", options: .regularExpression)
    }

    /// Lowercases the first word of each sentence and "I", but leaves names and
    /// abbreviations, which the dictionary does not know in small letters.
    @MainActor
    private static func lowercaseStarts(_ text: String) -> String {
        guard let regex = CachedRegex.make(#"(?:^|[.!?…]\s+|\n\s*(?:\d+[.)]\s+|[-•]\s+)?)(\p{Lu}[\p{L}'’]*)|\b(I)(?=$|[\s,.!?'’])"#) else { return text }
        var result = text
        let found = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in found.reversed() {
            let group = match.range(at: 1).location == NSNotFound ? 2 : 1
            guard let range = Range(match.range(at: group), in: result) else { continue }
            let word = String(result[range])
            let lower = word.lowercased()
            let isPronoun = word.prefix { $0 != "'" && $0 != "’" } == "I"
            guard isPronoun || (word.dropFirst() == lower.dropFirst() && isOrdinary(lower)) else { continue }
            result.replaceSubrange(range, with: lower)
        }
        return result
    }

    @MainActor private static let checker = UITextChecker()

    @MainActor
    private static func isOrdinary(_ word: String) -> Bool {
        if PersonalDictionary.shared.entries.contains(where: { $0.word.lowercased() == word && $0.word != word }) { return false }
        let plain = word.replacingOccurrences(of: "’", with: "'")
        return checker.rangeOfMisspelledWord(
            in: plain, range: NSRange(location: 0, length: plain.utf16.count), startingAt: 0, wrap: false, language: "en_US"
        ).location == NSNotFound
    }
}
