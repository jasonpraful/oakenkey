import UIKit

/// The text field, as far as a keyboard can see it.
@MainActor
protocol TypingTarget {
    var textBefore: String { get }
    var textAfter: String { get }
    /// The text around the cursor can stop at a sentence, so this is asked separately.
    var hasText: Bool { get }
    func insertText(_ text: String)
    func deleteBackward()
}

/// Everything that happens around a key press, so typing feels like the system
/// keyboard: corrections, capitals, text replacements and the full stop shortcut.
@MainActor
final class TypingAssistant: ObservableObject {
    struct Suggestion: Equatable, Identifiable {
        enum Role { case typed, correction, other, detail }
        let text: String
        let role: Role
        var id: String { "\(role)-\(text)" }
    }

    struct Options: Equatable {
        var corrects = true
        var suggests = true
        var capitalization: UITextAutocapitalizationType = .sentences
        var usesFullStopShortcut = true
        /// From My Details, for the kind of field being typed in.
        var details: [String] = []
    }

    @Published private(set) var suggestions: [Suggestion] = []
    @Published private(set) var wantsCapital = false
    /// Cached lowercase letters of the word currently being typed. Read on
    /// touch-down with zero IPC so dynamic hit targets never stall typing.
    private(set) var activeWordPrefix: String = ""

    var options = Options()
    var replacements = TextReplacements()
    var ownWords: () -> [String] = { PersonalDictionary.shared.entries.map(\.word) }
    private let autocorrect: Autocorrect
    private let rejected: RejectedCorrections
    private let now: () -> Date

    /// The last automatic change, which backspace takes back.
    private var lastChange: (typed: String, written: String, ending: String)?
    /// A space added after a picked suggestion. Punctuation takes its place.
    private var addedSpace = false
    private var lastSpaceAt = Date.distantPast
    /// The word just swiped, with what it could have been instead.
    private var lastSwipe: (word: String, others: [String])?
    private var refreshing: Task<Void, Never>?

    init(autocorrect: Autocorrect? = nil, rejected: RejectedCorrections? = nil, now: @escaping () -> Date = Date.init) {
        self.autocorrect = autocorrect ?? Autocorrect()
        self.rejected = rejected ?? RejectedCorrections()
        self.now = now
    }

    var capitalizesEverything: Bool { options.capitalization == .allCharacters }

    /// Called when the keyboard opens, and when its settings or the words may be new.
    func start() {
        autocorrect.forget()
        rejected.reload()
        reset()
    }

    /// Something other than the keys changed the text.
    func reset() {
        lastChange = nil
        addedSpace = false
        lastSpaceAt = .distantPast
        lastSwipe = nil
        activeWordPrefix = ""
    }

    // MARK: - Keys

    func warmUpSwiping() async { await autocorrect.warmUp() }

    func swipeWords(_ touches: [CGPoint], keys: [Character: CGPoint]) -> [String] {
        let own = ownWords()
        let decoder = SwipeDecoder(
            completions: { [autocorrect] prefix in
                own.filter { $0.lowercased().hasPrefix(prefix) } + autocorrect.words(beginningWith: prefix)
            },
            keys: keys,
            ownWords: own,
            usesEnglishLexicon: autocorrect.isEnglishPrimary
        )
        return decoder.words(for: touches)
    }

    /// Types the first word. The rest are offered above the keys.
    func swipe(_ words: [String], into target: TypingTarget) {
        guard let word = words.first else { return }
        reset()
        if let last = target.textBefore.last, !last.isWhitespace, !"([{\"“‘/@#".contains(last) { target.insertText(" ") }
        target.insertText(word)
        lastSwipe = (word, Array(words.dropFirst()))
    }

    /// The swiped word, as long as the cursor is still right behind it.
    private func swiped(before target: TypingTarget) -> (word: String, others: [String])? {
        lastSwipe.flatMap { target.textBefore.hasSuffix($0.word) ? $0 : nil }
    }

    func type(_ text: String, into target: TypingTarget) {
        let hadAddedSpace = addedSpace
        addedSpace = false
        let swiped = swiped(before: target)
        lastSwipe = nil

        guard text.count == 1, let key = text.first, Self.endsWord(key) else {
            lastChange = nil
            lastSpaceAt = .distantPast
            // A letter after a swiped word starts the next one.
            if swiped != nil, text.count == 1, text.first?.isLetter == true {
                target.insertText(" ")
                activeWordPrefix = ""
            }
            target.insertText(text)
            if text.count == 1, let ch = text.first, ch.isLetter {
                activeWordPrefix.append(ch.lowercased())
            } else {
                activeWordPrefix = ""
            }
            return
        }
        activeWordPrefix = ""
        if key == " ", turnIntoFullStop(target) { return }
        if hadAddedSpace, key != " ", key != "\n", target.textBefore.hasSuffix(" ") {
            target.deleteBackward()
        } else if swiped == nil {
            finishWord(endingWith: text, in: target)
        } else {
            lastChange = nil
        }
        target.insertText(text)
        lastSpaceAt = key == " " ? now() : .distantPast
    }

    func delete(_ unit: DeletionUnit, in target: TypingTarget) {
        addedSpace = false
        lastSpaceAt = .distantPast
        // A wrong swipe goes in one press, like a single letter would.
        let swiped = swiped(before: target)
        lastSwipe = nil
        if let swiped {
            for _ in swiped.word { target.deleteBackward() }
            return
        }
        if let change = lastChange {
            lastChange = nil
            if target.textBefore.hasSuffix(change.written + change.ending) {
                replace(change.written + change.ending, with: change.typed, in: target)
                rejected.add(change.typed)
                return
            }
        }
        for _ in 0..<unit.count(before: target.textBefore) { target.deleteBackward() }
        activeWordPrefix = Self.currentWord(target)?.lowercased() ?? ""
    }

    func pick(_ suggestion: Suggestion, in target: TypingTarget) {
        activeWordPrefix = ""
        if suggestion.role == .detail {
            // The field may have changed since this was offered.
            guard matchingDetails(target).contains(suggestion.text) else { return }
            reset()
            replace(target.textBefore, with: suggestion.text, in: target)
            return
        }
        guard let word = swiped(before: target)?.word ?? Self.currentWord(target) else { return }
        lastChange = nil
        lastSwipe = nil
        if suggestion.role == .typed {
            if suggestion.text == word, autocorrect.check(word, own: ownWords()).correction != nil { rejected.add(word) }
        } else {
            replace(word, with: suggestion.text, in: target)
        }
        target.insertText(" ")
        addedSpace = true
        lastSpaceAt = now()
    }

    // MARK: - Words

    private func finishWord(endingWith ending: String, in target: TypingTarget) {
        lastChange = nil
        let before = target.textBefore
        if let found = replacements.expansion(before: before), !rejected.contains(found.shortcut) {
            replace(found.shortcut, with: found.phrase, in: target)
            lastChange = (found.shortcut, found.phrase, ending)
            return
        }
        guard options.corrects, let word = Self.currentWord(before: before, after: target.textAfter), !rejected.contains(word),
              let correction = autocorrect.correction(for: word, own: ownWords()) else { return }
        replace(word, with: correction, in: target)
        lastChange = (word, correction, ending)
    }

    private func turnIntoFullStop(_ target: TypingTarget) -> Bool {
        let before = target.textBefore
        guard options.usesFullStopShortcut, now().timeIntervalSince(lastSpaceAt) < 0.8, before.hasSuffix(" "),
              let last = before.dropLast().last, last.isLetter || last.isNumber || ")\"'”’".contains(last) else { return false }
        target.deleteBackward()
        target.insertText(". ")
        lastChange = nil
        lastSpaceAt = .distantPast
        return true
    }

    private func replace(_ old: String, with new: String, in target: TypingTarget) {
        // Only what differs, so the field flickers as little as possible.
        let shared = old.commonPrefix(with: new)
        for _ in 0..<(old.count - shared.count) { target.deleteBackward() }
        let rest = String(new.dropFirst(shared.count))
        if !rest.isEmpty { target.insertText(rest) }
    }

    /// The word being typed, or nil when the cursor is inside one, or when it is
    /// part of an address, a tag or a number.
    static func currentWord(_ target: TypingTarget) -> String? {
        currentWord(before: target.textBefore, after: target.textAfter)
    }

    static func currentWord(before: String, after: String) -> String? {
        if let next = after.first, next.isLetter || next.isNumber { return nil }
        var word = String(before.reversed().prefix { $0.isLetter || $0 == "'" || $0 == "’" }.reversed())
        if let prior = before.dropLast(word.count).last, prior.isNumber || "@#/\\._-:~&=+".contains(prior) { return nil }
        while let first = word.first, !first.isLetter { word.removeFirst() }
        return word.contains(where: \.isLetter) ? word : nil
    }

    private static func endsWord(_ key: Character) -> Bool {
        key.isWhitespace || ".,?!;:)".contains(key)
    }

    // MARK: - What the keyboard shows

    /// Capitals have to be right for the next key, so they are worked out at once.
    /// Spelling can wait until the key press is on screen.
    func refresh(_ target: TypingTarget) {
        let before = target.textBefore
        activeWordPrefix = Self.currentWord(before: before, after: target.textAfter)?.lowercased() ?? ""
        let capital = capitalIsNext(after: before)
        if capital != wantsCapital { wantsCapital = capital }
        refreshing?.cancel()
        refreshing = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(75))
            guard !Task.isCancelled, let self else { return }
            let found = self.currentSuggestions(target)
            if found != self.suggestions { self.suggestions = found }
        }
    }

    func currentSuggestions(_ target: TypingTarget) -> [Suggestion] {
        let details = matchingDetails(target).map { Suggestion(text: $0, role: .detail) }
        guard !details.isEmpty else { return wordSuggestions(target) }
        // A correction about to happen still has to be seen, and be refusable.
        let words = wordSuggestions(target)
        return words.contains { $0.role == .correction } ? Array(details.prefix(1) + words.prefix(2)) : Array(details.prefix(2))
    }

    /// Offered in an empty field, and while what is typed could still become it.
    private func matchingDetails(_ target: TypingTarget) -> [String] {
        let before = target.textBefore
        guard target.textAfter.isEmpty, !before.isEmpty || !target.hasText else { return [] }
        return options.details.filter { $0 != before && $0.lowercased().hasPrefix(before.lowercased()) }
    }

    private func wordSuggestions(_ target: TypingTarget) -> [Suggestion] {
        guard options.suggests else { return [] }
        if let swiped = swiped(before: target) {
            return [Suggestion(text: swiped.word, role: .typed)] + swiped.others.prefix(2).map { Suggestion(text: $0, role: .other) }
        }
        guard let word = Self.currentWord(target) else { return [] }
        let result = autocorrect.check(word, own: ownWords())
        let found = rejected.contains(word) ? nil : result.correction
        let correction = options.corrects ? found : nil
        var list = [Suggestion(text: word, role: .typed)]
        if let correction { list.append(Suggestion(text: correction, role: .correction)) }
        // Without auto-correction the fix is only offered.
        for other in (options.corrects ? [] : [found].compactMap { $0 }) + result.alternatives where list.count < 3 && !list.contains(where: { $0.text == other }) {
            list.append(Suggestion(text: other, role: .other))
        }
        return list
    }

    private func capitalIsNext(after text: String) -> Bool {
        switch options.capitalization {
        case .none: return false
        case .allCharacters: return true
        case .words: return text.last.map(\.isWhitespace) ?? true
        default:
            guard let last = text.last else { return true }
            if last == "\n" { return true }
            guard last.isWhitespace else { return false }
            let end = text.reversed().drop { $0.isWhitespace && $0 != "\n" }.drop { "\"'”’)".contains($0) }.first
            return end.map { ".!?…\n".contains($0) } ?? true
        }
    }
}

/// Words the user took back. They are not corrected again.
@MainActor
final class RejectedCorrections {
    private static let key = "oakenkey.rejectedCorrections"
    private static let limit = 300
    private let defaults: UserDefaults
    private var words: [String]

    init(defaults: UserDefaults = UserDefaults(suiteName: ModelStore.appGroupID) ?? .standard) {
        self.defaults = defaults
        words = defaults.stringArray(forKey: Self.key) ?? []
    }

    func contains(_ word: String) -> Bool { words.contains(word.lowercased()) }

    func add(_ word: String) {
        guard !contains(word) else { return }
        words = (words + [word.lowercased()]).suffix(Self.limit)
        defaults.set(words, forKey: Self.key)
    }

    static func clear(_ defaults: UserDefaults = UserDefaults(suiteName: ModelStore.appGroupID) ?? .standard) {
        defaults.removeObject(forKey: key)
    }

    func reload() { words = defaults.stringArray(forKey: Self.key) ?? [] }
}
