package com.jasonpraful.oakenkey.engine

object EmojiCatalog {
    private data class Command(val phrase: String, val glyph: String)

    private val extraSpokenPhrases = listOf(
        "smiley face" to "😊",
        "smiley" to "😊",
        "smile" to "😊",
        "smiling" to "😊",
        "happy face" to "😊",
        "laughing crying" to "😂",
        "crying laughing" to "😂",
        "laughing" to "😂",
        "lol" to "😂",
        "heart" to "❤️",
        "love" to "❤️",
        "thumbs up" to "👍",
        "thumbs down" to "👎",
        "pray" to "🙏",
        "please" to "🙏",
        "thanks" to "🙏",
        "clap" to "👏",
        "wave" to "👋",
        "hello" to "👋",
        "cool" to "😎",
        "sunglasses" to "😎",
        "think" to "🤔",
        "thinking" to "🤔",
        "fire" to "🔥",
        "party" to "🎉",
        "gift" to "🎁",
        "present" to "🎁",
        "check" to "✅",
        "hundred" to "💯",
        "one hundred" to "💯",
        "star" to "⭐",
        "sparkles" to "✨",
        "wink" to "😉",
        "kiss" to "😘",
        "sad" to "😢",
        "cry" to "😢",
        "crying" to "😢",
        "sobbing" to "😭",
        "angry" to "😡",
        "ok" to "👌",
        "okay" to "👌",
        "peace" to "✌️",
        "strong" to "💪",
        "muscle" to "💪",
        "eyes" to "👀",
        "poop" to "💩",
        "ghost" to "👻",
        "skull" to "💀",
        "dog" to "🐶",
        "cat" to "🐱",
        "coffee" to "☕",
        "pizza" to "🍕",
        "sun" to "☀️",
        "moon" to "🌙",
        "rainbow" to "🌈",
        "birthday" to "🎂",
        "cake" to "🎂",
        "grinning face" to "😀",
        "tears of joy" to "😂",
        "smiling face" to "😊",
        "heart eyes" to "😍",
        "thinking face" to "🤔",
        "folded hands" to "🙏",
        "red heart" to "❤️",
        "party popper" to "🎉",
        "wrapped gift" to "🎁",
        "check mark" to "✅",
        "hundred points" to "💯",
    )

    private val spokenCommands: List<Command> = extraSpokenPhrases
        .map { Command(it.first.lowercase(), it.second) }
        .distinctBy { it.phrase }
        .sortedByDescending { it.phrase.length }

    fun replaceSpokenCommands(text: String): String {
        var result = text
        for (command in spokenCommands) {
            val escaped = Regex.escape(command.phrase)
            result = Regex("(?i)(?<![\\p{L}\\p{N}])$escaped\\s+emojis?(?![\\p{L}\\p{N}])")
                .replace(result, command.glyph)
        }
        return result
    }
}
