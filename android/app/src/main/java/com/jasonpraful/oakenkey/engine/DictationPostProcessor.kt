package com.jasonpraful.oakenkey.engine

object DictationPostProcessor {
    fun apply(
        text: String,
        words: List<SpokenPunctuation.TimedWord> = emptyList(),
        eouProbability: Double? = null,
        cleanup: Boolean,
        formatLists: Boolean = false,
    ): String {
        var result = SpokenPunctuation.apply(text, words, eouProbability)
        if (cleanup) result = TranscriptCleanup.apply(result)
        return if (formatLists) SpokenList.apply(result) else result
    }
}
