import Foundation

/// Turns spoken dictation commands into punctuation, line breaks, and emails.
/// TinyASR writes automatic sentence punctuation, but command words often
/// survive as text, and "hyphen" is frequently heard as "Haifen" or "Haif".
enum SpokenPunctuation {
    private static let aliases: [(pattern: String, replacement: String)] = [
        ("haifen", "hyphen"),
        ("hyphin", "hyphen"),
        ("high fen", "hyphen"),
        ("highfin", "hyphen"),
        ("haif", "hyphen"),
        ("disclose quotes", "close quotes"),
        ("disclose quote", "close quote"),
        ("unquote", "close quotes"),
        ("end of quote", "close quotes"),
        ("next line", "new line"),
        ("newline", "new line"),
        ("next paragraph", "new paragraph"),
        ("forward slash", "/"),
        ("back slash", "\\"),
        ("backslash", "\\"),
    ]

    private static let phrases: [(pattern: String, replacement: String)] = [
        ("new paragraph", "\n\n"),
        ("new line", "\n"),
        ("question mark", "?"),
        ("exclamation mark", "!"),
        ("exclamation point", "!"),
        ("open quotes", "\u{201C}"),
        ("open quote", "\u{201C}"),
        ("close quotes", "\u{201D}"),
        ("close quote", "\u{201D}"),
        ("end quote", "\u{201D}"),
        ("end quotes", "\u{201D}"),
        ("dot dot dot", "…"),
        ("semi colon", ";"),
        ("semicolon", ";"),
        ("ellipsis", "…"),
        ("apostrophe", "'"),
        ("hyphen", "-"),
        ("comma", ","),
        ("colon", ":"),
        ("dash", "-"),
    ]

    private static let trailingMarks: [(pattern: String, replacement: String)] = [
        ("full stop", "."),
        ("period", "."),
    ]

    struct TimedWord {
        let text: String
        let start: Double
        let end: Double
        let join: Bool
    }

    static func words(from raw: Any?) -> [TimedWord] {
        guard let items = raw as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let text = item["text"] as? String else { return nil }
            return TimedWord(
                text: text,
                start: doubleValue(item["start"]),
                end: doubleValue(item["end"]),
                join: (item["join"] as? Bool) ?? false
            )
        }
    }

    static func eouProbability(from raw: Any?) -> Double? {
        guard let item = raw as? [String: Any] else { return nil }
        let value = doubleValue(item["p"])
        return value > 0 ? value : nil
    }

    static func apply(_ text: String, words: [TimedWord] = [], eouProbability: Double? = nil) -> String {
        let source: String
        if words.isEmpty {
            source = text
        } else {
            source = rewriteIsolatedCommands(words)
        }
        let formatted = applyText(source.isEmpty ? text : source)
        return finishSentence(formatted, eouProbability: eouProbability)
    }

    static func apply(_ text: String) -> String {
        applyText(text)
    }

    private static func applyText(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.trimmingCharacters(in: .newlines).isEmpty else { return "" }

        var result = trimmed
        for (pattern, replacement) in aliases {
            result = replaceCommand(result, pattern: pattern, replacement: replacement, trailingOnly: false)
        }
        for (pattern, replacement) in phrases {
            result = replaceCommand(result, pattern: pattern, replacement: replacement, trailingOnly: false)
        }
        result = replaceIsolatedQuoteCommands(result)
        for (pattern, replacement) in trailingMarks {
            result = replaceCommand(result, pattern: pattern, replacement: replacement, trailingOnly: true)
        }

        result = formatEmails(result)
        result = EmojiCatalog.replaceSpokenCommands(in: result)
        result = tidy(result)
        return closeUnmatchedQuotes(result)
    }

    private static func mentionsEmail(_ text: String) -> Bool {
        text.range(of: #"\b(e-?mail|mail address)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func replaceCommand(
        _ text: String,
        pattern: String,
        replacement: String,
        trailingOnly: Bool
    ) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: pattern)
        let suffix = trailingOnly ? "\\s*$" : "(?![\\p{L}\\p{N}])"
        guard let regex = CachedRegex.make("(?i)(?<![\\p{L}\\p{N}])\(escaped)\(suffix)") else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
    }

    /// Converts a bare "quote" only when it is used as a dictation mark,
    /// such as "hey, quote, this is..." rather than "quote the source".
    private static func replaceIsolatedQuoteCommands(_ text: String) -> String {
        var result = text
        let pairs: [(String, String)] = [
            ("(?i)(?<![\\p{L}\\p{N}])quotes?(?![\\p{L}\\p{N}])(?=\\s*[,:]|\\s*$)", "\u{201C}"),
            ("(?i)(?<=[,:]\\s)quotes?(?![\\p{L}\\p{N}])", "\u{201C}"),
        ]
        for (pattern, template) in pairs {
            guard let regex = CachedRegex.make(pattern) else { continue }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }

    private static func formatEmails(_ text: String) -> String {
        var result = text
        let allowBareAt = mentionsEmail(text) || text.range(of: #"\bdot\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        guard allowBareAt else { return result }
        let dotted = CachedRegex.make("(?i)\\b([a-z0-9._%+-]+)\\s+at\\s+([a-z0-9-]+(?:\\s+dot\\s+|\\.)[a-z0-9.-]+)\\b")
        if let dotted {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = dotted.stringByReplacingMatches(in: result, range: range, withTemplate: "$1@$2")
        }
        if let dots = CachedRegex.make("(?i)([a-z0-9-])\\s+dot\\s+([a-z]{2,})") {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = dots.stringByReplacingMatches(in: result, range: range, withTemplate: "$1.$2")
        }
        if let email = CachedRegex.make("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}") {
            let ns = result as NSString
            let matches = email.matches(in: result, range: NSRange(location: 0, length: ns.length)).reversed()
            for match in matches {
                let raw = ns.substring(with: match.range).lowercased()
                result = (result as NSString).replacingCharacters(in: match.range, with: raw)
            }
        }
        return result
    }

    private static func tidy(_ text: String) -> String {
        var result = text
        let pairs: [(String, String)] = [
            ("[ \\t]+([,\\.\\?\\!;:…])", "$1"),
            ("([\\(\u{201C}\"])[ \\t]*[,:][ \\t]*", "$1"),
            ("([\\(\u{201C}\"])[ \\t]+", "$1"),
            ("[ \\t]+([\\)\u{201D}\"])", "$1"),
            (",\\s*([\\)\u{201D}\"])", "$1"),
            ("[ \\t]*-[ \\t,]*", "-"),
            ("/[ \\t]+", "/"),
            ("[ \\t]{2,}", " "),
            ("[ \\t]+\\n", "\n"),
            ("\\n[ \\t,\\.]+", "\n"),
            ("\\n{3,}", "\n\n"),
        ]
        for (pattern, template) in pairs {
            guard let regex = CachedRegex.make(pattern) else { continue }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        result = result.trimmingCharacters(in: .whitespaces)
        // TinyASR sometimes finishes a completed sentence with an ASCII ellipsis.
        if result.hasSuffix("..."), result.dropLast(3).last?.isLetter == true {
            result = String(result.dropLast(3)) + "."
        }
        return result
    }

    /// If dictation opened a quote and the closer was dropped, finish the quote
    /// at the next line break or at the end of the transcript.
    private static func closeUnmatchedQuotes(_ text: String) -> String {
        var output = ""
        var open = false
        for character in text {
            if character == "\u{201C}" {
                if open { output.append("\u{201D}") }
                open = true
                output.append(character)
            } else if character == "\u{201D}" {
                open = false
                output.append(character)
            } else if character == "\n", open {
                output.append("\u{201D}")
                open = false
                output.append(character)
            } else {
                output.append(character)
            }
        }
        if open { output.append("\u{201D}") }
        return output
    }

    /// Converts spoken commands only when timestamps show the phrase was
    /// isolated by a pause, or when it sits at the end of the utterance.
    private static func rewriteIsolatedCommands(_ words: [TimedWord]) -> String {
        guard !words.isEmpty else { return "" }
        var output: [TimedWord] = []
        var index = 0
        var quoteOpen = false
        let commands = commandPhrases()
        while index < words.count {
            if words[index].text == "\n" || words[index].text == "\n\n" {
                output.append(words[index])
                index += 1
                continue
            }
            var matched = false
            for command in commands {
                let count = command.tokens.count
                guard index + count <= words.count else { continue }
                let slice = Array(words[index..<(index + count)])
                if slice.contains(where: { $0.text == "\n" || $0.text == "\n\n" }) { continue }
                let spoken = slice.map { bare($0.text) }
                guard spoken == command.tokens else { continue }
                let isolated = isIsolated(words, start: index, count: count)
                let atEnd = index + count == words.count
                if command.trailingOnly {
                    guard atEnd else { continue }
                } else {
                    guard isolated || atEnd else { continue }
                }
                var replacement = command.replacement
                if command.tokens == ["quote"] || command.tokens == ["quotes"] {
                    replacement = quoteOpen ? "\u{201D}" : "\u{201C}"
                    quoteOpen.toggle()
                }
                output.append(
                    TimedWord(
                        text: replacement,
                        start: slice.first?.start ?? 0,
                        end: slice.last?.end ?? 0,
                        join: replacement != "\u{201C}" && (replacement.first?.isPunctuation == true || replacement.hasPrefix("\n"))
                    )
                )
                index += count
                matched = true
                break
            }
            if !matched {
                output.append(words[index])
                index += 1
            }
        }
        return join(output)
    }

    private static func commandPhrases() -> [(tokens: [String], replacement: String, trailingOnly: Bool)] {
        var items: [(tokens: [String], replacement: String, trailingOnly: Bool)] = []
        for (pattern, replacement) in phrases {
            items.append((pattern.split(separator: " ").map(String.init), replacement, false))
        }
        for (pattern, replacement) in trailingMarks {
            items.append((pattern.split(separator: " ").map(String.init), replacement, true))
        }
        items.append((["quote"], "\u{201C}", false))
        items.append((["quotes"], "\u{201C}", false))
        return items.sorted { $0.tokens.count > $1.tokens.count }
    }

    private static func isIsolated(_ words: [TimedWord], start: Int, count: Int) -> Bool {
        let first = words[start]
        let last = words[start + count - 1]
        let pauseBefore = start == 0 || (first.start - words[start - 1].end) >= 0.22
        let afterIndex = start + count
        let pauseAfter = afterIndex >= words.count || (words[afterIndex].start - last.end) >= 0.22
        return pauseBefore && pauseAfter
    }

    private static func join(_ words: [TimedWord]) -> String {
        var result = ""
        for (index, word) in words.enumerated() {
            if word.text == "\n" || word.text == "\n\n" {
                result += word.text
                continue
            }
            if index > 0, !word.join, !result.hasSuffix("\n"), !result.isEmpty {
                result += " "
            }
            result += word.text
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func finishSentence(_ text: String, eouProbability: Double?) -> String {
        guard let eouProbability, !text.isEmpty else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return text }
        let terminals = CharacterSet(charactersIn: ".!?…。？！")
        let endsSentence = String(last).unicodeScalars.allSatisfy { terminals.contains($0) }
        if eouProbability > 0.5, !endsSentence {
            return text + "."
        }
        return text
    }

    private static func bare(_ text: String) -> String {
        text.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)).lowercased()
    }

    private static func doubleValue(_ raw: Any?) -> Double {
        if let value = raw as? Double { return value }
        if let value = raw as? NSNumber { return value.doubleValue }
        if let value = raw as? String { return Double(value) ?? 0 }
        return 0
    }
}

/// Compiling the same punctuation and emoji patterns on every transcript pass
/// stalls the keyboard. Keep one compiled copy of each pattern.
enum CachedRegex {
    private static let lock = NSLock()
    private static var cache: [String: NSRegularExpression] = [:]

    static func make(_ pattern: String) -> NSRegularExpression? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[pattern] { return cached }
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        cache[pattern] = regex
        return regex
    }
}
