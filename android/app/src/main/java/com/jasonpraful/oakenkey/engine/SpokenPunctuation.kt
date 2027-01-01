package com.jasonpraful.oakenkey.engine

import org.json.JSONArray

object SpokenPunctuation {
    data class TimedWord(
        val text: String,
        val start: Double,
        val end: Double,
        val join: Boolean,
    )

    private val aliases = listOf(
        "haifen" to "hyphen",
        "hyphin" to "hyphen",
        "high fen" to "hyphen",
        "highfin" to "hyphen",
        "haif" to "hyphen",
        "disclose quotes" to "close quotes",
        "disclose quote" to "close quote",
        "unquote" to "close quotes",
        "end of quote" to "close quotes",
        "next line" to "new line",
        "newline" to "new line",
        "next paragraph" to "new paragraph",
        "forward slash" to "/",
        "back slash" to "\\",
        "backslash" to "\\",
    )

    private val phrases = listOf(
        "new paragraph" to "\n\n",
        "new line" to "\n",
        "question mark" to "?",
        "exclamation mark" to "!",
        "exclamation point" to "!",
        "open quotes" to "\u201C",
        "open quote" to "\u201C",
        "close quotes" to "\u201D",
        "close quote" to "\u201D",
        "end quote" to "\u201D",
        "end quotes" to "\u201D",
        "dot dot dot" to "…",
        "semi colon" to ";",
        "semicolon" to ";",
        "ellipsis" to "…",
        "apostrophe" to "'",
        "hyphen" to "-",
        "comma" to ",",
        "colon" to ":",
        "dash" to "-",
    )

    private val trailingMarks = listOf(
        "full stop" to ".",
        "period" to ".",
    )

    fun wordsFrom(arr: JSONArray?): List<TimedWord> {
        if (arr == null) return emptyList()
        val out = mutableListOf<TimedWord>()
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            out += TimedWord(
                text = obj.optString("text"),
                start = obj.optDouble("start", 0.0),
                end = obj.optDouble("end", 0.0),
                join = obj.optBoolean("join", false),
            )
        }
        return out
    }

    fun apply(text: String, words: List<TimedWord> = emptyList(), eouProbability: Double? = null): String {
        val source = if (words.isEmpty()) text else rewriteIsolatedCommands(words).ifEmpty { text }
        return finishSentence(applyText(source), eouProbability)
    }

    private fun applyText(text: String): String {
        val trimmed = text.trim()
        if (trimmed.trim('\n').isEmpty()) return ""
        var result = trimmed
        for ((pattern, replacement) in aliases) result = replaceCommand(result, pattern, replacement, false)
        for ((pattern, replacement) in phrases) result = replaceCommand(result, pattern, replacement, false)
        result = replaceIsolatedQuotes(result)
        for ((pattern, replacement) in trailingMarks) result = replaceCommand(result, pattern, replacement, true)
        result = formatEmails(result)
        result = EmojiCatalog.replaceSpokenCommands(result)
        result = tidy(result)
        return closeUnmatchedQuotes(result)
    }

    private fun rewriteIsolatedCommands(words: List<TimedWord>): String {
        if (words.isEmpty()) return ""
        val commands = buildList {
            phrases.forEach { add(Triple(it.first.split(" "), it.second, false)) }
            trailingMarks.forEach { add(Triple(it.first.split(" "), it.second, true)) }
            add(Triple(listOf("quote"), "\u201C", false))
            add(Triple(listOf("quotes"), "\u201C", false))
        }.sortedByDescending { it.first.size }
        val output = mutableListOf<TimedWord>()
        var index = 0
        var quoteOpen = false
        while (index < words.size) {
            val current = words[index]
            if (current.text == "\n" || current.text == "\n\n") {
                output += current
                index += 1
                continue
            }
            var matched = false
            for ((tokens, replacement, trailingOnly) in commands) {
                if (index + tokens.size > words.size) continue
                val slice = words.subList(index, index + tokens.size)
                if (slice.any { it.text == "\n" || it.text == "\n\n" }) continue
                if (slice.map { bare(it.text) } != tokens) continue
                val atEnd = index + tokens.size == words.size
                if (trailingOnly) {
                    if (!atEnd) continue
                } else if (!isIsolated(words, index, tokens.size) && !atEnd) {
                    continue
                }
                val mark = if (tokens == listOf("quote") || tokens == listOf("quotes")) {
                    val chosen = if (quoteOpen) "\u201D" else "\u201C"
                    quoteOpen = !quoteOpen
                    chosen
                } else {
                    replacement
                }
                output += TimedWord(
                    text = mark,
                    start = slice.first().start,
                    end = slice.last().end,
                    join = mark != "\u201C" && (mark.startsWith("\n") || mark.firstOrNull()?.isLetterOrDigit() == false),
                )
                index += tokens.size
                matched = true
                break
            }
            if (!matched) {
                output += current
                index += 1
            }
        }
        return join(output)
    }

    private fun isIsolated(words: List<TimedWord>, start: Int, count: Int): Boolean {
        val first = words[start]
        val last = words[start + count - 1]
        val pauseBefore = start == 0 || first.start - words[start - 1].end >= 0.22
        val after = start + count
        val pauseAfter = after >= words.size || words[after].start - last.end >= 0.22
        return pauseBefore && pauseAfter
    }

    fun join(words: List<TimedWord>): String {
        val sb = StringBuilder()
        for ((index, word) in words.withIndex()) {
            if (word.text == "\n" || word.text == "\n\n") {
                sb.append(word.text)
                continue
            }
            if (index > 0 && !word.join && sb.isNotEmpty() && !sb.endsWith("\n")) sb.append(' ')
            sb.append(word.text)
        }
        return sb.toString().trim()
    }

    private fun finishSentence(text: String, eouProbability: Double?): String {
        if (eouProbability == null || text.isEmpty() || eouProbability <= 0.5) return text
        val trimmed = text.trim()
        val last = trimmed.lastOrNull() ?: return text
        return if (last in ".!?…。？！") text else "$text."
    }

    private fun bare(text: String): String =
        text.trim { !it.isLetterOrDigit() }.lowercase()

    private fun replaceCommand(text: String, pattern: String, replacement: String, trailingOnly: Boolean): String {
        val suffix = if (trailingOnly) "\\s*$" else "(?![\\p{L}\\p{N}])"
        val regex = Regex("(?i)(?<![\\p{L}\\p{N}])${Regex.escape(pattern)}$suffix")
        return regex.replace(text, replacement)
    }

    private fun replaceIsolatedQuotes(text: String): String {
        var result = text
        val pairs = listOf(
            Regex("(?i)(?<![\\p{L}\\p{N}])quotes?(?![\\p{L}\\p{N}])(?=\\s*[,:]|\\s*$)") to "\u201C",
            Regex("(?i)(?<=[,:]\\s)quotes?(?![\\p{L}\\p{N}])") to "\u201C",
        )
        for ((regex, replacement) in pairs) result = regex.replace(result, replacement)
        return result
    }

    private fun mentionsEmail(text: String): Boolean =
        Regex("\\b(e-?mail|mail address)\\b", RegexOption.IGNORE_CASE).containsMatchIn(text)

    private fun formatEmails(text: String): String {
        var result = text
        val allowBareAt = mentionsEmail(text) || Regex("\\bdot\\b", RegexOption.IGNORE_CASE).containsMatchIn(text)
        if (!allowBareAt) return result
        result = Regex("(?i)\\b([a-z0-9._%+-]+)\\s+at\\s+([a-z0-9-]+(?:\\s+dot\\s+|\\.)[a-z0-9.-]+)\\b")
            .replace(result, "$1@$2")
        result = Regex("(?i)([a-z0-9-])\\s+dot\\s+([a-z]{2,})").replace(result, "$1.$2")
        return Regex("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}").replace(result) { it.value.lowercase() }
    }

    private fun tidy(text: String): String {
        var result = text
        val pairs = listOf(
            "[ \\t]+([,\\.\\?\\!;:…])" to "$1",
            "([\\(\u201C\"])[ \\t]*[,:][ \\t]*" to "$1",
            "([\\(\u201C\"])[ \\t]+" to "$1",
            "[ \\t]+([\\)\u201D\"])" to "$1",
            ",\\s*([\\)\u201D\"])" to "$1",
            "[ \\t]*-[ \\t,]*" to "-",
            "/[ \\t]+" to "/",
            "[ \\t]{2,}" to " ",
            "[ \\t]+\\n" to "\n",
            "\\n[ \\t,\\.]+" to "\n",
            "\\n{3,}" to "\n\n",
        )
        for ((pattern, template) in pairs) result = Regex(pattern).replace(result, template)
        return result.trim()
    }

    private fun closeUnmatchedQuotes(text: String): String {
        val output = StringBuilder()
        var open = false
        for (character in text) {
            when {
                character == '\u201C' -> {
                    if (open) output.append('\u201D')
                    open = true
                    output.append(character)
                }
                character == '\u201D' -> {
                    open = false
                    output.append(character)
                }
                character == '\n' && open -> {
                    output.append('\u201D')
                    open = false
                    output.append(character)
                }
                else -> output.append(character)
            }
        }
        if (open) output.append('\u201D')
        return output.toString()
    }
}
