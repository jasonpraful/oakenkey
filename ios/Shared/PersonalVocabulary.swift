import Foundation
import UIKit

/// A word the recognizer does not know, such as a name or a product.
struct DictionaryEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var word: String
    /// Other ways it comes out, for words that are heard as something quite different.
    var heardAs: [String] = []
}

/// The user's own words. The app edits them and the keyboard reads them.
@MainActor
final class PersonalDictionary: ObservableObject {
    static let shared = PersonalDictionary()
    private static let key = "oakenkey.personalDictionary"

    @Published private(set) var entries: [DictionaryEntry] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = UserDefaults(suiteName: ModelStore.appGroupID) ?? .standard) {
        self.defaults = defaults
        reload()
    }

    /// The keyboard can stay alive while the list changes in the app.
    func reload() {
        let saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([DictionaryEntry].self, from: $0) } ?? []
        if saved != entries { entries = saved }
    }

    func save(_ entry: DictionaryEntry) {
        var entry = entry
        entry.word = entry.word.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.heardAs = entry.heardAs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !entry.word.isEmpty else { return }
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
        entries.sort { $0.word.localizedCaseInsensitiveCompare($1.word) == .orderedAscending }
        store()
    }

    func delete(_ entry: DictionaryEntry) {
        entries.removeAll { $0.id == entry.id }
        store()
    }

    private func store() {
        defaults.set(try? JSONEncoder().encode(entries), forKey: Self.key)
    }
}

/// Puts the user's own words back where the recognizer wrote something that only
/// sounds like them.
enum PersonalVocabulary {
    /// `isKnownWord` protects ordinary words: with "Gaveli" in the dictionary,
    /// "tavelli" is replaced but "gavel" is not.
    static func apply(_ text: String, entries: [DictionaryEntry], isKnownWord: (String) -> Bool) -> String {
        guard !entries.isEmpty, !text.isEmpty else { return text }
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return text }

        struct Match {
            let tokens: Range<Int>
            let word: String
            let distance: Double
            let length: Int
        }
        var known: [String: Bool] = [:]
        func isKnown(_ word: String) -> Bool {
            if let answer = known[word] { return answer }
            let answer = isKnownWord(word)
            known[word] = answer
            return answer
        }

        var matches: [Match] = []
        for entry in entries {
            let target = soundKey(entry.word)
            guard !target.isEmpty else { continue }
            let aliases = entry.heardAs.map(letters).filter { !$0.isEmpty }
            let longest = max(letters(entry.word).count, aliases.map(\.count).max() ?? 0) + 3

            for start in tokens.indices {
                var joined = ""
                for end in start..<tokens.count {
                    if end > start, !tokens[end].followsPrevious { break }
                    joined += tokens[end].letters
                    if joined.count > longest { break }
                    let span = tokens[start...end]
                    let range = start..<(end + 1)

                    if aliases.contains(joined) {
                        matches.append(Match(tokens: range, word: entry.word, distance: -1, length: joined.count))
                        continue
                    }
                    let isSpelledOut = span.count > 1 && span.allSatisfy { $0.letters.count == 1 }
                    // A lone "a" or "I" belongs to the sentence, not to the word beside it.
                    if span.count > 1, !isSpelledOut, span.contains(where: { $0.letters.count == 1 }) { continue }

                    let key = soundKey(joined)
                    let limit = span.count == 1 ? tolerance(target.count) : min(1, tolerance(target.count))
                    guard let distance = distance(key, target, limit: isSpelledOut ? 0 : limit) else { continue }
                    if span.count == 1 {
                        if isKnown(tokens[start].text) { continue }
                    } else if distance > 0, span.allSatisfy({ isKnown($0.text) }) {
                        continue
                    }
                    matches.append(Match(tokens: range, word: entry.word, distance: distance, length: target.count))
                }
            }
        }
        guard !matches.isEmpty else { return text }

        // The closest match wins, then the longest word, then the fewest words used.
        matches.sort {
            ($0.distance, -$0.length, $0.tokens.count, $0.tokens.lowerBound)
                < ($1.distance, -$1.length, $1.tokens.count, $1.tokens.lowerBound)
        }
        var used = Set<Int>()
        var chosen: [Match] = []
        for match in matches where used.isDisjoint(with: match.tokens) {
            used.formUnion(match.tokens)
            chosen.append(match)
        }

        var result = text
        for match in chosen.sorted(by: { $0.tokens.lowerBound > $1.tokens.lowerBound }) {
            let first = tokens[match.tokens.lowerBound], last = tokens[match.tokens.upperBound - 1]
            var word = match.word
            if startsSentence(first.range.lowerBound, in: text), first.text.first?.isUppercase == true,
               word == word.lowercased() {
                word = word.prefix(1).uppercased() + word.dropFirst()
            }
            result.replaceSubrange(first.range.lowerBound..<last.range.upperBound, with: word)
        }
        return result
    }

    /// Asks the system spelling dictionary. With no dictionary for the language,
    /// every word counts as known, so only close spellings of several words,
    /// spelled-out letters and the user's own "heard as" list are replaced.
    @MainActor
    static func systemKnows(_ word: String, language: String?) -> Bool {
        let codes = [language, "en"].compactMap { $0 }
        let available = UITextChecker.availableLanguages
        let usable = codes.compactMap { code in available.first { $0 == code || $0.hasPrefix(code + "_") } }
        guard language == nil || usable.contains(where: { $0.hasPrefix(language!) }) else { return true }
        return usable.contains { dictionary in
            // Names are only right with a capital, ordinary words in either form.
            [word, word.lowercased(), word.capitalized].contains { form in
                checker.rangeOfMisspelledWord(
                    in: form, range: NSRange(location: 0, length: form.utf16.count),
                    startingAt: 0, wrap: false, language: dictionary
                ).location == NSNotFound
            }
        }
    }

    @MainActor private static let checker = UITextChecker()

    // MARK: - Sound

    private struct Token {
        let range: Range<String.Index>
        let text: String
        let letters: String
        /// Only a space or a hyphen stands between this word and the one before.
        let followsPrevious: Bool
    }

    private static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var index = text.startIndex
        while index < text.endIndex {
            guard text[index].isLetter || text[index].isNumber else {
                index = text.index(after: index)
                continue
            }
            let start = index
            while index < text.endIndex, text[index].isLetter || text[index].isNumber { index = text.index(after: index) }
            let word = String(text[start..<index])
            let gap = tokens.last.map { text[$0.range.upperBound..<start] }
            tokens.append(Token(
                range: start..<index, text: word, letters: letters(word),
                followsPrevious: gap == " " || gap == "-"
            ))
        }
        return tokens
    }

    private static func letters(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Spellings that sound alike get the same key.
    static func soundKey(_ text: String) -> String {
        var key = letters(text)
        for (spelling, sound) in [
            ("ph", "f"), ("gh", "g"), ("ck", "k"), ("qu", "kw"), ("ce", "se"), ("ci", "si"), ("cy", "si"),
            ("c", "k"), ("x", "ks"), ("z", "s"), ("ee", "i"), ("ea", "i"), ("ie", "i"), ("ey", "i"), ("y", "i"), ("oo", "u"),
        ] {
            key = key.replacingOccurrences(of: spelling, with: sound)
        }
        // "ch" went through "c" and came out as "kh".
        key = key.replacingOccurrences(of: "kh", with: "ch")
        var collapsed = ""
        for character in key where character != collapsed.last { collapsed.append(character) }
        return collapsed
    }

    /// How different a word may sound. Short words are too easy to confuse.
    private static func tolerance(_ length: Int) -> Double {
        switch length {
        case ..<5: return 0
        case 5: return 1
        case 6...8: return 1.5
        default: return 2
        }
    }

    private static let nearPairs: Set<String> = ["gk", "dt", "bp", "fv", "bv", "mn", "gj", "sz"]

    private static func substitution(_ a: Character, _ b: Character) -> Double {
        if a == b { return 0 }
        let vowels = "aeiou"
        if vowels.contains(a), vowels.contains(b) { return 0.5 }
        return nearPairs.contains(String([a, b].sorted())) ? 0.5 : 1
    }

    /// Edit distance where a swap between similar sounds costs half. Nil above the limit.
    private static func distance(_ a: String, _ b: String, limit: Double) -> Double? {
        if a == b { return 0 }
        let a = Array(a), b = Array(b)
        guard limit > 0, Double(abs(a.count - b.count)) <= limit, !a.isEmpty else { return nil }
        var row = (0...b.count).map(Double.init)
        for i in 1...a.count {
            var previous = row[0]
            row[0] = Double(i)
            for j in 1...b.count {
                let current = row[j]
                row[j] = min(previous + substitution(a[i - 1], b[j - 1]), row[j] + 1, row[j - 1] + 1)
                previous = current
            }
            if row.min()! > limit { return nil }
        }
        return row[b.count] <= limit ? row[b.count] : nil
    }

    private static func startsSentence(_ index: String.Index, in text: String) -> Bool {
        guard let before = text[..<index].last(where: { !$0.isWhitespace || $0 == "\n" }) else { return true }
        return ".!?…\n".contains(before)
    }
}

/// The user's text replacements from Settings → General → Keyboard.
struct TextReplacements: Equatable {
    private(set) var phrases: [String: String] = [:]
    private var longest = 0

    /// iOS hands over contact names in the same list. They only repeat a name with
    /// its capital letter, so dropping those pairs leaves the real replacements.
    init(pairs: [(shortcut: String, phrase: String)] = []) {
        for (shortcut, phrase) in pairs {
            guard !shortcut.isEmpty, !phrase.isEmpty,
                  shortcut.caseInsensitiveCompare(phrase) != .orderedSame else { continue }
            phrases[shortcut.lowercased()] = phrase
            longest = max(longest, shortcut.count)
        }
    }

    /// For typing: the shortcut that ends at the cursor, and what to put there.
    func expansion(before text: String) -> (shortcut: String, phrase: String)? {
        guard !phrases.isEmpty else { return nil }
        for length in stride(from: min(longest, text.count), through: 1, by: -1) {
            let typed = String(text.suffix(length))
            guard let phrase = phrases[typed.lowercased()] else { continue }
            if let before = text.dropLast(length).last, !before.isWhitespace, !"([{\"'“‘".contains(before) { continue }
            return (typed, Self.matchCase(of: typed, in: phrase))
        }
        return nil
    }

    /// For dictation: every shortcut that was said as a word of its own.
    func apply(to text: String) -> String {
        guard !phrases.isEmpty, !text.isEmpty else { return text }
        var result = text
        let spoken = phrases.keys.filter { $0.contains(where: \.isLetter) }.sorted { ($0.count, $1) > ($1.count, $0) }
        guard !spoken.isEmpty, let regex = CachedRegex.make(
            "(?i)(?<![\\p{L}\\p{N}])(?<![\\p{L}\\p{N}]-)(?:\(spoken.map(Self.pattern).joined(separator: "|")))(?!-?[\\p{L}\\p{N}])"
        ) else { return text }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: text), let phrase = phrases[text[range].lowercased()]
                    ?? phrases[text[range].lowercased().filter { $0 != "-" && $0 != "." }] else { continue }
            let typed = String(text[range])
            result.replaceSubrange(range, with: Self.matchCase(of: typed, in: phrase))
        }
        return result
    }

    /// The recognizer writes letters said one by one as "I-R-L".
    private static func pattern(_ shortcut: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: shortcut)
        guard (2...6).contains(shortcut.count), shortcut.allSatisfy(\.isLetter) else { return escaped }
        return escaped + "|" + shortcut.map(String.init).joined(separator: "[-.]")
    }

    /// "Irl" at the start of a sentence becomes "In real life". "IRL" says nothing
    /// about capitals, because that is simply how it is written.
    private static func matchCase(of typed: String, in phrase: String) -> String {
        guard typed.count > 1, typed.first?.isUppercase == true, typed.dropFirst() == typed.dropFirst().lowercased()[...] else { return phrase }
        return phrase.prefix(1).uppercased() + phrase.dropFirst()
    }
}
