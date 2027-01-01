package com.jasonpraful.oakenkey.engine

object DictationPostProcessor {
    fun apply(
        text: String,
        words: List<SpokenPunctuation.TimedWord> = emptyList(),
        eouProbability: Double? = null,
        cleanup: Boolean,
    ): String {
        val formatted = SpokenPunctuation.apply(text, words, eouProbability)
        return if (cleanup) TranscriptCleanup.apply(formatted) else formatted
    }

    fun apply(text: String, cleanup: Boolean): String {
        val formatted = SpokenPunctuation.apply(text)
        return if (cleanup) TranscriptCleanup.apply(formatted) else formatted
    }
}
