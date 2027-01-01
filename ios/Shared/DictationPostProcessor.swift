import Foundation

enum DictationPostProcessor {
    static func apply(
        _ text: String,
        words: [SpokenPunctuation.TimedWord] = [],
        eouProbability: Double? = nil,
        cleanup: Bool,
        formatLists: Bool = false
    ) -> String {
        var result = SpokenPunctuation.apply(text, words: words, eouProbability: eouProbability)
        if cleanup { result = TranscriptCleanup.apply(result) }
        return formatLists ? SpokenList.apply(result) : result
    }
}
