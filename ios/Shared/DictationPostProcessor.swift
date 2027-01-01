import Foundation

enum DictationPostProcessor {
    static func apply(
        _ text: String,
        words: [SpokenPunctuation.TimedWord] = [],
        eouProbability: Double? = nil,
        cleanup: Bool
    ) -> String {
        let formatted = SpokenPunctuation.apply(text, words: words, eouProbability: eouProbability)
        return cleanup ? TranscriptCleanup.apply(formatted) : formatted
    }

    static func apply(_ text: String, cleanup: Bool) -> String {
        let formatted = SpokenPunctuation.apply(text)
        return cleanup ? TranscriptCleanup.apply(formatted) : formatted
    }
}
