import UIKit

/// The text field, as far as a keyboard can see it.
@MainActor
protocol TypingTarget {
    var textBefore: String { get }
    var textAfter: String { get }
    func insertText(_ text: String)
    func deleteBackward()
}

/// Everything that happens around a key press, so typing feels like the system
/// keyboard: corrections, capitals, text replacements and the full stop shortcut.
@MainActor
final class TypingAssistant: ObservableObject {
    struct Suggestion: Equatable, Identifiable {
        enum Role { case typed, correction, other }
        let text: String
        let role: Role
        var id: String { "\(role)-\(text)" }
    }

    struct Options: Equatable {
        var corrects = true
        var capitalization: UITextAutocapitalizationType = .sentences
        var usesFullStopShortcut = true
    }

    @Published private(set) var suggestions: [Suggestion] = []
    @Published private(set) var wantsCapital = false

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
    }

    // MARK: - Keys

    func type(_ text: String, into target: TypingTarget) {
        let hadAddedSpace = addedSpace
        addedSpace = false

        guard text.count == 1, let key = text.first, Self.endsWord(key) else {
            lastChange = nil
            lastSpaceAt = .distantPast
            target.insertText(text)
            return
        }
        if key == " ", turnIntoFullStop(target) { return }
        if hadAddedSpace, key != " ", key != "\n", target.textBefore.hasSuffix(" ") {
            target.deleteBackward()
        } else {
            finishWord(endingWith: text, in: target)
        }
        target.insertText(text)
        lastSpaceAt = key == " " ? now() : .distantPast
    }

    func delete(_ unit: DeletionUnit, in target: TypingTarget) {
        addedSpace = false
        lastSpaceAt = .distantPast
        if let change = lastChange {
            lastChange = nil
            if target.textBefore.hasSuffix(change.written + change.ending) {
                replace(change.written + change.ending, with: change.typed, in: target)
                rejected.add(change.typed)
                return
            }
        }
        for _ in 0..<unit.count(before: target.textBefore) { target.deleteBackward() }
    }

    func pick(_ suggestion: Suggestion, in target: TypingTarget) {
        guard let word = Self.currentWord(target) else { return }
        lastChange = nil
        if suggestion.role == .typed {
            rejected.add(word)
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
        if let found = replacements.expansion(before: target.textBefore), !rejected.contains(found.shortcut) {
            replace(found.shortcut, with: found.phrase, in: target)
            lastChange = (found.shortcut, found.phrase, ending)
            return
        }
        guard options.corrects, let word = Self.currentWord(target), !rejected.contains(word),
              let correction = autocorrect.check(word, own: ownWords()).correction else { return }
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
        if let next = target.textAfter.first, next.isLetter || next.isNumber { return nil }
        let before = target.textBefore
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
        let capital = capitalIsNext(after: target.textBefore)
        if capital != wantsCapital { wantsCapital = capital }
        refreshing?.cancel()
        refreshing = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled, let self else { return }
            let found = self.currentSuggestions(target)
            if found != self.suggestions { self.suggestions = found }
        }
    }

    func currentSuggestions(_ target: TypingTarget) -> [Suggestion] {
        guard options.corrects, let word = Self.currentWord(target) else { return [] }
        let result = autocorrect.check(word, own: ownWords())
        let correction = rejected.contains(word) ? nil : result.correction
        var list = [Suggestion(text: word, role: .typed)]
        if let correction { list.append(Suggestion(text: correction, role: .correction)) }
        for other in result.alternatives where list.count < 3 && !list.contains(where: { $0.text == other }) {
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
