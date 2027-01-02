import UIKit

/// Finds the word someone meant. Spelling comes from the system dictionary. Apple
/// does not share the model behind its own keyboard, so the choice between
/// candidates is made here: keys that sit together and common words come first.
@MainActor
final class Autocorrect {
    struct Result: Equatable {
        /// Replaces the word when it ends. Nil when the word should stay.
        var correction: String?
        /// Other words worth offering, best first.
        var alternatives: [String] = []
    }

    private struct Cached {
        var correction: String?
        var alternatives: [String]?
    }

    private let checker = UITextChecker()
    private let languages: [String]
    private var cache: [String: Cached] = [:]

    init(preferredLanguages: [String] = Locale.preferredLanguages) {
        let available = UITextChecker.availableLanguages
        var found: [String] = []
        for preferred in preferredLanguages {
            let code = preferred.replacingOccurrences(of: "-", with: "_")
            let base = String(code.prefix { $0 != "_" })
            let match = available.first { $0 == code } ?? available.first { $0 == base || $0.hasPrefix(base + "_") }
            if let match, !found.contains(match) { found.append(match) }
        }
        languages = found
    }

    var isEnglishPrimary: Bool { languages.first?.hasPrefix("en") == true }

    func forget() { cache = [:] }

    private var beginnings: [String: [String]] = [:]

    /// Likely words for a beginning, best first, for swipe typing.
    func words(beginningWith prefix: String) -> [String] {
        if let known = beginnings[prefix] { return known }
        guard let language = languages.first else { return [] }
        let range = NSRange(location: 0, length: prefix.utf16.count)
        let found = checker.completions(forPartialWordRange: range, in: prefix, language: language) ?? []
        // Every letter begins some word. Nothing means the dictionary is still loading.
        if found.isEmpty, prefix.count == 1 { return [] }
        if beginnings.count > 3_000 { beginnings = [:] }
        beginnings[prefix] = found
        return found
    }

    /// The first lookup in a process can take most of a second while iOS loads the
    /// dictionary. Done early and elsewhere, so no swipe has to wait for it.
    func warmUp() async {
        guard let language = languages.first else { return }
        await Task.detached(priority: .utility) {
            let checker = UITextChecker()
            for _ in 0..<10 {
                let range = NSRange(location: 0, length: 1)
                if checker.completions(forPartialWordRange: range, in: "t", language: language)?.isEmpty == false { return }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }.value
    }

    /// `own` are words the user added. They are always right as written.
    func check(_ word: String, own: [String] = []) -> Result {
        if let known = cache[word], let alternatives = known.alternatives {
            return Result(correction: known.correction, alternatives: alternatives)
        }
        let result = find(word, own: own, includeAlternatives: true)
        if cache.count > 300 { cache = [:] }
        cache[word] = Cached(correction: result.correction, alternatives: result.alternatives)
        return result
    }

    /// Fast path for word-ending autocorrect: skips completion lookups when
    /// only the replacement word is needed.
    func correction(for word: String, own: [String] = []) -> String? {
        if let known = cache[word] { return known.correction }
        let result = find(word, own: own, includeAlternatives: false)
        if cache.count > 300 { cache = [:] }
        cache[word] = Cached(correction: result.correction, alternatives: nil)
        return result.correction
    }

    private func find(_ word: String, own: [String], includeAlternatives: Bool) -> Result {
        guard !languages.isEmpty, word.contains(where: \.isLetter), !word.contains(where: \.isNumber) else { return Result() }
        if let mine = own.first(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) {
            return Result(correction: mine == word ? nil : mine)
        }
        let lower = word.lowercased()
        // Typed in capitals or with one inside: it is meant that way.
        let isShouting = word.count > 1 && word == word.uppercased() && word != lower
        let hasInnerCapital = word.dropFirst().contains(where: \.isUppercase)
        guard !isShouting, !hasInnerCapital else { return Result() }

        if languages[0].hasPrefix("en"), let fixed = Self.contractions[lower] {
            return Result(correction: matchCase(of: word, fixed), alternatives: includeAlternatives ? completions(word) : [])
        }
        guard word.count > 1 else { return Result() }
        if languages.contains(where: { isSpelledRight(word, $0) }) {
            return Result(alternatives: includeAlternatives ? completions(word) : [])
        }

        let range = NSRange(location: 0, length: word.utf16.count)
        let isEnglish = languages[0].hasPrefix("en")
        let checkerGuesses = checker.guesses(forWordRange: range, in: word, language: languages[0]) ?? []
        let spatialGuesses = isEnglish ? TypingLanguageModel.shared.spatialCandidates(for: lower, limit: 8, cost: Self.cost) : []

        var bestByLower: [String: (word: String, cost: Double)] = [:]
        func consider(_ candidate: String, cost: Double) {
            let key = candidate.lowercased()
            if let existing = bestByLower[key], existing.cost <= cost { return }
            bestByLower[key] = (candidate, cost)
        }

        let hadHyphen = lower.contains("-")
        for (index, candidate) in checkerGuesses.enumerated() {
            let bonus = Self.frequencyBonus(for: candidate, isEnglish: isEnglish)
            let hyphenPenalty = (!hadHyphen && candidate.contains("-")) ? 0.3 : 0
            let cost = Self.cost(lower, candidate.lowercased()) - bonus + Double(min(index, 6)) * 0.05 + hyphenPenalty
            consider(candidate, cost: cost)
        }
        for candidate in spatialGuesses {
            let bonus = Self.frequencyBonus(for: candidate, isEnglish: isEnglish)
            let cost = Self.cost(lower, candidate.lowercased()) - bonus
            consider(candidate, cost: cost)
        }
        for candidate in own {
            consider(candidate, cost: Self.cost(lower, candidate.lowercased()) - 0.4)
        }
        // Missed space between two common words (e.g. "tellme" -> "tell me"),
        // preferred over hyphenated guesses like "tell-me".
        if isEnglish, let split = TypingLanguageModel.shared.splitCompound(lower) {
            consider(split, cost: 0.45)
        }

        let ranked = bestByLower.values.sorted { $0.cost < $1.cost }
        var seen = Set<String>()
        let words = ranked.map { matchCase(of: word, $0.word) }.filter { $0 != word && seen.insert($0).inserted }

        let limit: Double = switch word.count {
        case ...3: 0.7
        case 4...5: 1.2
        case 6...8: 1.7
        default: 2.2
        }
        if let best = ranked.first, best.cost <= limit, let first = words.first {
            return Result(correction: first, alternatives: includeAlternatives ? Array(words.dropFirst().prefix(1)) + completions(word) : [])
        }
        return Result(alternatives: includeAlternatives ? completions(word) + words.prefix(2) : [])
    }

    private static func frequencyBonus(for candidate: String, isEnglish: Bool) -> Double {
        let lower = candidate.lowercased()
        if isEnglish {
            let modelBonus = TypingLanguageModel.shared.frequencyBonus(for: lower)
            if modelBonus > 0 { return modelBonus }
        }
        return common.contains(lower) ? 0.4 : 0
    }

    private func isSpelledRight(_ word: String, _ language: String) -> Bool {
        checker.rangeOfMisspelledWord(
            in: word, range: NSRange(location: 0, length: word.utf16.count),
            startingAt: 0, wrap: false, language: language
        ).location == NSNotFound
    }

    private func completions(_ word: String) -> [String] {
        guard word.count > 1 else { return [] }
        let range = NSRange(location: 0, length: word.utf16.count)
        let found = (checker.completions(forPartialWordRange: range, in: word, language: languages[0]) ?? [])
            .filter { $0.caseInsensitiveCompare(word) != .orderedSame }
        let everyday = found.filter { Self.common.contains($0.lowercased()) }.sorted { $0.count < $1.count }
        let rest = found.prefix(12).filter { !Self.common.contains($0.lowercased()) }
        return (everyday + rest).prefix(3).map { matchCase(of: word, $0) }
    }

    private func matchCase(of typed: String, _ word: String) -> String {
        guard typed.first?.isUppercase == true else { return word }
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    // MARK: - Distance

    private static let keys: [Character: (x: Double, y: Double)] = {
        var map: [Character: (Double, Double)] = [:]
        for (row, letters) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
            for (column, letter) in letters.enumerated() {
                map[letter] = (Double(column) + [0, 0.5, 1.5][row], Double(row))
            }
        }
        return map
    }()

    private static func substitution(_ a: Character, _ b: Character) -> Double {
        if a == b { return 0 }
        guard let p = keys[a], let q = keys[b] else { return 1 }
        return hypot(p.x - q.x, p.y - q.y) < 1.3 ? 0.6 : 1
    }

    /// Typing slips: a neighbouring key, two letters swapped, one missed or doubled.
    static func cost(_ typed: String, _ word: String) -> Double {
        let a = Array(typed), b = Array(word)
        guard !a.isEmpty, !b.isEmpty else { return .infinity }
        func step(_ text: [Character], _ i: Int) -> Double {
            if text[i] == "'" || text[i] == "’" { return 0.1 }
            return i > 0 && text[i - 1] == text[i] ? 0.5 : 0.8
        }
        var table = [[Double]](repeating: [Double](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 1...a.count { table[i][0] = table[i - 1][0] + step(a, i - 1) }
        for j in 1...b.count { table[0][j] = table[0][j - 1] + step(b, j - 1) }
        for i in 1...a.count {
            for j in 1...b.count {
                var best = min(
                    table[i - 1][j - 1] + substitution(a[i - 1], b[j - 1]),
                    table[i - 1][j] + step(a, i - 1),
                    table[i][j - 1] + step(b, j - 1)
                )
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    // "ie" for "ei" is how people misspell, not only how they slip.
                    let isSpellingMixUp = Set([a[i - 1], a[i - 2]]) == ["i", "e"]
                    best = min(best, table[i - 2][j - 2] + (isSpellingMixUp ? 0.3 : 0.6))
                }
                table[i][j] = best
            }
        }
        // People rarely miss the first letter entirely.
        let isSwap = a.count > 1 && b.count > 1 && a[0] == b[1] && a[1] == b[0]
        return table[a.count][b.count] + (a[0] == b[0] || isSwap ? 0 : 0.3)
    }

    // MARK: - English

    /// Some of these are words without the apostrophe, but almost never the word meant.
    private static let contractions = [
        "i": "I", "im": "I'm", "ive": "I've", "dont": "don't", "cant": "can't", "wont": "won't", "didnt": "didn't",
        "doesnt": "doesn't", "isnt": "isn't", "arent": "aren't", "wasnt": "wasn't", "werent": "weren't",
        "havent": "haven't", "hasnt": "hasn't", "hadnt": "hadn't", "couldnt": "couldn't", "wouldnt": "wouldn't",
        "shouldnt": "shouldn't", "youre": "you're", "youve": "you've", "youll": "you'll", "theyre": "they're",
        "theyve": "they've", "theyll": "they'll", "weve": "we've", "thats": "that's", "whats": "what's",
        "heres": "here's", "theres": "there's", "wheres": "where's", "whos": "who's", "hes": "he's", "shes": "she's",
        "lets": "let's", "itll": "it'll", "i'm": "I'm", "i've": "I've", "i'll": "I'll", "i'd": "I'd",
    ]

    private static let common = Set("""
    the be to of and a in that have i it for not on with he as you do at this but his by from they we say her she or an \
    will my one all would there their what so up out if about who get which go me when make can like time no just him \
    know take people into year your good some could them see other than then now look only come its over think also back \
    after use two how our work first well way even new want because any these give day most us is are was were been has \
    had did said got going really very much more here where why too still never always again thanks thank please yes \
    okay hello hey sorry great nice love need help let try maybe today tomorrow tonight morning evening night week month \
    home house food dinner lunch coffee meet meeting talk call phone message send sent email soon later before while \
    through down off same another around every something nothing anything everything someone everyone anyone should \
    must might may being doing made makes making came coming goes went gone done long little big old young small right \
    left next last few many own both those such each between against during without within under does don't can't won't \
    it's i'm that's what's you're they're we're he's she's didn't doesn't isn't wasn't haven't sure already though \
    thought through enough almost probably actually definitely different important happy birthday friend friends family \
    believe receive tell told ask asked feel felt find found keep leave leaving start started stop wait waiting watch \
    play run move live show part place point problem question answer thing things world school life hand man woman \
    children child name number water money car better best bad hard easy early late ready free full open close change \
    check read write wrote buy order pay weather weekend beautiful amazing awesome which whether together tried until
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
}
