package com.jasonpraful.oakenkey.engine

object TranscriptCleanup {
    fun apply(text: String): String {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return ""
        var result = trimmed
        result = removeFillers(result)
        result = collapseWhitespace(result)
        result = capitalizeStandaloneI(result)
        result = capitalizeSentences(result)
        return result.trim()
    }

    private fun removeFillers(text: String): String =
        Regex("(?i)(?<![\\p{L}\\p{N}])(?:u+m+|u+h+|e+r+m*|a+h+|h+m+|mm+)(?![\\p{L}\\p{N}])[,.]?")
            .replace(text, " ")

    private fun collapseWhitespace(text: String): String {
        var result = text
        val pairs = listOf(
            "[ \\t]{2,}" to " ",
            "\\s+([,.\\?!;:…])" to "$1",
            "([(\\u201C\"])\\s+" to "$1",
            "\\s+([)\\u201D\"])" to "$1",
            "\\n{3,}" to "\n\n",
            "[ \\t]+\\n" to "\n",
            "\\n[ \\t]+" to "\n",
        )
        for ((pattern, template) in pairs) result = Regex(pattern).replace(result, template)
        return result
    }

    private fun capitalizeStandaloneI(text: String): String =
        Regex("(?<![\\p{L}\\p{N}])i(?=([\\s'’]|$)|'(m|d|ll|ve|s)\\b)").replace(text, "I")

    private fun capitalizeSentences(text: String): String {
        val output = StringBuilder()
        var capitalizeNext = true
        for (character in text) {
            if (capitalizeNext && character.isLetter()) {
                output.append(character.uppercaseChar())
                capitalizeNext = false
            } else {
                output.append(character)
                if (character in ".!?…\n") {
                    capitalizeNext = true
                } else if (!character.isWhitespace() && character != '"' && character != '“' && character != '\'') {
                    capitalizeNext = false
                }
            }
        }
        return output.toString()
    }
}
