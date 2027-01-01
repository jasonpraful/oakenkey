import Foundation

enum DictationPostProcessor {
    static func apply(
        _ text: String,
        words: [SpokenPunctuation.TimedWord] = [],
        eouProbability: Double? = nil,
        cleanup: Bool,
        formatLists: Bool = false,
        personalize: (String) -> String = { $0 }
    ) -> String {
        var result = SpokenPunctuation.apply(text, words: words, eouProbability: eouProbability)
        if cleanup { result = TranscriptCleanup.apply(result) }
        result = personalize(result)
        return formatLists ? SpokenList.apply(result) : result
    }
}
