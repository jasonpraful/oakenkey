package com.jasonpraful.oakenkey.engine

/**
 * Turns a spoken list into a numbered one: "One, close the simulator. Two, tell me if it
 * is done" becomes "1. Close the simulator." and "2. Tell me if it is done".
 *
 * The recognizer often writes "two" as "to" and drops the pause after a number, so a
 * marker is only accepted when the words around it could not be ordinary prose.
 * Keep `SpokenList.swift` in step with this file.
 */
object SpokenList {
    /** [start] until [end] are the tokens it replaces, with any lead-in and punctuation. */
    private class Marker(val value: Int, val start: Int, val end: Int)

    private val numbers = mapOf(
        "one" to 1, "two" to 2, "three" to 3, "four" to 4, "five" to 5,
        "six" to 6, "seven" to 7, "eight" to 8, "nine" to 9, "ten" to 10,
    )
    private val soundalikes = mapOf("to" to 2, "too" to 2, "for" to 4, "ate" to 8)
    private val leadIns = setOf("number", "point", "step", "item")

    /** None of these can follow the preposition "to" or "for", so "to can you" was "two, can you". */
    private val clauseStarts = setOf(
        "can", "could", "would", "should", "does", "did", "i'm", "i'd", "i'll", "i've",
        "we're", "we'll", "let's", "there's", "it's", "don't",
    )

    /**
     * "two this is maybe okay" starts an item, while "two this week" does not. The words in
     * [numberOwners] claim the number for the phrase before it: "of the two this is best".
     */
    private val subjects = setOf("this", "it", "there")
    private val verbs = setOf(
        "is", "was", "are", "were", "has", "had", "can", "could", "will", "would", "should",
        "may", "might", "must", "needs", "isn't", "wasn't", "can't", "won't", "doesn't",
    )
    private val numberOwners = setOf(
        "the", "these", "those", "of", "at", "by", "for", "to", "in", "about", "around",
        "have", "has", "had", "last", "first", "other", "or",
    )

    /** Words that open an instruction, so "One call the bank" lists and "One man left" does not. */
    private val instructions = setOf(
        "please", "add", "ask", "book", "bring", "build", "buy", "call", "cancel", "change",
        "check", "clean", "close", "create", "delete", "do", "email", "fill", "find", "finish",
        "fix", "get", "give", "go", "help", "install", "keep", "make", "move", "open", "order",
        "pay", "pick", "push", "put", "read", "remove", "rename", "reply", "review", "run",
        "schedule", "send", "set", "settle", "show", "start", "stop", "submit", "take", "talk",
        "tell", "test", "turn", "update", "upload", "use", "wash", "write",
    )

    fun apply(text: String): String {
        val tokens = tokenize(text)
        val markers = findMarkers(tokens)
        if (markers.size < 2) return text
        val lines = mutableListOf<String>()
        val intro = tokens.subList(0, markers[0].start).joinToString("").trim()
        if (intro.isNotEmpty()) lines += intro
        markers.forEachIndexed { index, marker ->
            val end = markers.getOrNull(index + 1)?.start ?: tokens.size
            // A comma before the next marker belonged to the spoken pause.
            val body = tokens.subList(marker.end, end).joinToString("").trim().trimEnd(',', ';', ':', '-')
            lines += "${marker.value}. ${body.replaceFirstChar { it.uppercaseChar() }}"
        }
        return lines.joinToString("\n")
    }

    private fun findMarkers(tokens: List<String>): List<Marker> {
        val words = tokens.indices.filter { isWord(tokens[it]) }
        for (start in words.indices) {
            val found = mutableListOf(marker(1, start, words, tokens) ?: continue)
            for (position in words.indices) {
                if (words[position] <= found.last().end) continue
                val expected = found.last().value + 1
                val next = marker(expected, position, words, tokens)
                    // The recognizer can lose one number in a list that is clearly under way.
                    ?: if (found.size >= 3) marker(expected + 1, position, words, tokens, strict = true) else null
                next?.let { found += it }
            }
            if (found.size >= 2) return found
        }
        return emptyList()
    }

    /** [strict] takes only a number that stands alone at the start of a sentence. */
    private fun marker(
        value: Int, position: Int, words: List<Int>, tokens: List<String>, strict: Boolean = false,
    ): Marker? {
        fun word(index: Int) = tokens[words[index]].lowercase().replace('’', '\'')
        fun between(from: Int, to: Int) = tokens.subList(words[from] + 1, words[to]).joinToString("")

        var current = position
        // "and two, ..." closes a list; the "and" goes with the marker.
        if (value > 1 && word(current) == "and" && current + 1 < words.size) current += 1
        val named = word(current) in leadIns && current + 1 < words.size
        if (named) current += 1

        val isNumber = numbers[word(current)] == value || word(current) == value.toString()
        if (!isNumber && soundalikes[word(current)] != value) return null
        if (current + 1 >= words.size) return null

        val next = word(current + 1)
        // "One, two, three" is counting.
        if (next in numbers || next.toIntOrNull() != null) return null

        val paused = between(current, current + 1).any { it in ",.:;)-" || (value > 1 && it == '?') }
        val pauseBefore = if (position == 0) "." else between(position - 1, position)
        val startsSentence = pauseBefore.any { it in ".!?…:\n" }
        val startsClause = startsSentence || ',' in pauseBefore

        val owned = position > 0 && word(position - 1) in numberOwners
        val opensClause = !owned && next in subjects && current + 2 < words.size && word(current + 2) in verbs

        val accepted = when {
            strict -> isNumber && startsSentence && paused
            named -> startsClause || paused
            value == 1 -> startsClause && (paused || next in instructions || next in clauseStarts)
            isNumber -> (startsClause && (paused || next in instructions)) ||
                next in clauseStarts || opensClause || (paused && next in instructions)
            else -> next in clauseStarts || (startsSentence && paused)
        }
        return if (accepted) Marker(value, words[position], words[current + 1]) else null
    }

    /** Splits into words and the runs between them, so joining restores the text. */
    private fun tokenize(text: String): List<String> {
        val tokens = mutableListOf<String>()
        val current = StringBuilder()
        var inWord = false
        for (character in text) {
            val wordCharacter = character.isLetterOrDigit() || (inWord && character in "'’")
            if (wordCharacter != inWord && current.isNotEmpty()) {
                tokens += current.toString()
                current.clear()
            }
            inWord = wordCharacter
            current.append(character)
        }
        if (current.isNotEmpty()) tokens += current.toString()
        return tokens
    }

    private fun isWord(token: String) = token.first().isLetterOrDigit()
}
