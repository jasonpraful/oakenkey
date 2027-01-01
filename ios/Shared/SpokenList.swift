import Foundation

/// Turns a spoken list into a numbered one: "One, close the simulator. Two, tell
/// me if it is done" becomes "1. Close the simulator." and "2. Tell me if it is done".
///
/// The recognizer often writes "two" as "to" and drops the pause after a number, so
/// a marker is only accepted when the words around it could not be ordinary prose.
/// Keep `SpokenList.kt` in step with this file.
enum SpokenList {
    private struct Marker {
        let value: Int
        /// The tokens it replaces, including a lead-in and the punctuation after it.
        let range: Range<Int>
    }

    private static let numbers: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
        "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
    ]
    private static let soundalikes: [String: Int] = ["to": 2, "too": 2, "for": 4, "ate": 8]
    private static let leadIns: Set<String> = ["number", "point", "step", "item"]

    /// None of these can follow the preposition "to" or "for", so "to can you" was "two, can you".
    private static let clauseStarts: Set<String> = [
        "can", "could", "would", "should", "does", "did", "i'm", "i'd", "i'll", "i've",
        "we're", "we'll", "let's", "there's", "it's", "don't",
    ]
    /// "two this is maybe okay" starts an item, while "two this week" does not. The words
    /// in `numberOwners` claim the number for the phrase before it: "of the two this is best".
    private static let subjects: Set<String> = ["this", "it", "there"]
    private static let verbs: Set<String> = [
        "is", "was", "are", "were", "has", "had", "can", "could", "will", "would", "should",
        "may", "might", "must", "needs", "isn't", "wasn't", "can't", "won't", "doesn't",
    ]
    private static let numberOwners: Set<String> = [
        "the", "these", "those", "of", "at", "by", "for", "to", "in", "about", "around",
        "have", "has", "had", "last", "first", "other", "or",
    ]
    /// Words that open an instruction. They let "One call the bank. Two book a table"
    /// through while "One man left. Two stayed." is left alone.
    private static let instructions: Set<String> = [
        "please", "add", "ask", "book", "bring", "build", "buy", "call", "cancel", "change",
        "check", "clean", "close", "create", "delete", "do", "email", "fill", "find", "finish",
        "fix", "get", "give", "go", "help", "install", "keep", "make", "move", "open", "order",
        "pay", "pick", "push", "put", "read", "remove", "rename", "reply", "review", "run",
        "schedule", "send", "set", "settle", "show", "start", "stop", "submit", "take", "talk",
        "tell", "test", "turn", "update", "upload", "use", "wash", "write",
    ]

    static func apply(_ text: String) -> String {
        let tokens = tokenize(text)
        let markers = findMarkers(in: tokens)
        guard markers.count >= 2 else { return text }

        var lines: [String] = []
        let intro = tokens[..<markers[0].range.lowerBound].joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !intro.isEmpty { lines.append(intro) }
        for (index, marker) in markers.enumerated() {
            let end = index + 1 < markers.count ? markers[index + 1].range.lowerBound : tokens.count
            var body = tokens[marker.range.upperBound..<end].joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // A comma before the next marker belonged to the spoken pause.
            while let last = body.last, ",;:-".contains(last) { body.removeLast() }
            lines.append("\(marker.value). \(capitalized(body))")
        }
        return lines.joined(separator: "\n")
    }

    private static func findMarkers(in tokens: [String]) -> [Marker] {
        let words = tokens.indices.filter { isWord(tokens[$0]) }
        for start in words.indices {
            guard let first = marker(1, at: start, words: words, tokens: tokens) else { continue }
            var found = [first]
            for position in words.indices where words[position] > found[found.count - 1].range.upperBound {
                let expected = found[found.count - 1].value + 1
                if let next = marker(expected, at: position, words: words, tokens: tokens) {
                    found.append(next)
                } else if found.count >= 3,
                          let next = marker(expected + 1, at: position, words: words, tokens: tokens, strict: true) {
                    // The recognizer can lose one number in a list that is clearly under way.
                    found.append(next)
                }
            }
            if found.count >= 2 { return found }
        }
        return []
    }

    /// `strict` takes only a number that stands alone at the start of a sentence.
    private static func marker(
        _ value: Int, at position: Int, words: [Int], tokens: [String], strict: Bool = false
    ) -> Marker? {
        var current = position
        // "and two, ..." closes a list; the "and" goes with the marker.
        if value > 1, bare(tokens[words[current]]) == "and", current + 1 < words.count { current += 1 }
        let named = leadIns.contains(bare(tokens[words[current]])) && current + 1 < words.count
        if named { current += 1 }

        let word = bare(tokens[words[current]])
        let isNumber = numbers[word] == value || word == String(value)
        guard isNumber || soundalikes[word] == value, current + 1 < words.count else { return nil }

        let next = bare(tokens[words[current + 1]])
        // "One, two, three" is counting.
        if numbers[next] != nil || Int(next) != nil { return nil }

        let pauseAfter = tokens[(words[current] + 1)..<words[current + 1]].joined()
        let paused = pauseAfter.contains { ",.:;)-".contains($0) || (value > 1 && $0 == "?") }
        let pauseBefore = position == 0
            ? "."
            : tokens[(words[position - 1] + 1)..<words[position]].joined()
        let startsSentence = pauseBefore.contains { ".!?…:\n".contains($0) }
        let startsClause = startsSentence || pauseBefore.contains(",")

        let owned = position > 0 && numberOwners.contains(bare(tokens[words[position - 1]]))
        let opensClause = !owned && subjects.contains(next) && current + 2 < words.count
            && verbs.contains(bare(tokens[words[current + 2]]))

        let accepted: Bool
        if strict {
            accepted = isNumber && startsSentence && paused
        } else if named {
            accepted = startsClause || paused
        } else if value == 1 {
            accepted = startsClause && (paused || instructions.contains(next) || clauseStarts.contains(next))
        } else if isNumber {
            accepted = (startsClause && (paused || instructions.contains(next)))
                || clauseStarts.contains(next)
                || opensClause
                || (paused && instructions.contains(next))
        } else {
            accepted = clauseStarts.contains(next) || (startsSentence && paused)
        }
        guard accepted else { return nil }
        return Marker(value: value, range: words[position]..<words[current + 1])
    }

    /// Splits into words and the runs between them, so joining restores the text.
    private static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inWord = false
        for character in text {
            let wordCharacter = character.isLetter || character.isNumber || (inWord && "'’".contains(character))
            if wordCharacter != inWord, !current.isEmpty {
                tokens.append(current)
                current = ""
            }
            inWord = wordCharacter
            current.append(character)
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    private static func isWord(_ token: String) -> Bool {
        token.first.map { $0.isLetter || $0.isNumber } ?? false
    }

    private static func bare(_ token: String) -> String {
        token.lowercased().replacingOccurrences(of: "’", with: "'")
    }

    private static func capitalized(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }
}
