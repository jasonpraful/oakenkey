import Foundation

struct EmojiItem: Hashable, Identifiable {
    var id: String { glyph }
    let glyph: String
    let name: String
    let keywords: [String]
}

enum EmojiCatalog {
    static let items: [EmojiItem] = [
        item("😀", "grinning face", ["grin", "smile", "happy"]),
        item("😃", "smiley", ["smile", "happy", "smiling face"]),
        item("😄", "smile", ["happy", "grin"]),
        item("😁", "beaming face", ["grin", "smile"]),
        item("😆", "laughing", ["laugh", "happy"]),
        item("😅", "grinning sweat", ["nervous", "relief"]),
        item("🤣", "rolling on the floor laughing", ["rofl", "laugh"]),
        item("😂", "tears of joy", ["crying laughing", "lol", "laugh"]),
        item("🙂", "slightly smiling face", ["smile"]),
        item("🙃", "upside down face", ["silly"]),
        item("😉", "winking face", ["wink"]),
        item("😊", "smiling face", ["smiley", "blush", "happy"]),
        item("😇", "smiling face with halo", ["angel", "innocent"]),
        item("🥰", "smiling face with hearts", ["love", "adore"]),
        item("😍", "heart eyes", ["love", "crush"]),
        item("🤩", "star struck", ["wow", "excited"]),
        item("😘", "blowing a kiss", ["kiss"]),
        item("😗", "kissing face", ["kiss"]),
        item("😚", "kissing closed eyes", ["kiss"]),
        item("😋", "savoring food", ["yum", "tongue"]),
        item("😛", "face with tongue", ["tongue"]),
        item("😜", "winking tongue", ["joke"]),
        item("🤪", "zany face", ["crazy", "goofy"]),
        item("😝", "squinting tongue", ["tongue"]),
        item("🤑", "money mouth", ["rich"]),
        item("🤗", "hugging face", ["hug"]),
        item("🤭", "hand over mouth", ["oops", "giggle"]),
        item("🤫", "shushing face", ["quiet", "secret"]),
        item("🤔", "thinking face", ["think", "hmm"]),
        item("🤐", "zipper mouth", ["secret", "quiet"]),
        item("🤨", "raised eyebrow", ["skeptical"]),
        item("😐", "neutral face", ["meh"]),
        item("😑", "expressionless", ["blank"]),
        item("😶", "face without mouth", ["silent"]),
        item("😏", "smirking face", ["smirk"]),
        item("😒", "unamused face", ["annoyed"]),
        item("🙄", "rolling eyes", ["eyeroll"]),
        item("😬", "grimacing face", ["awkward"]),
        item("🤥", "lying face", ["pinocchio"]),
        item("😌", "relieved face", ["relief"]),
        item("😔", "pensive face", ["sad"]),
        item("😪", "sleepy face", ["tired"]),
        item("🤤", "drooling face", ["hungry"]),
        item("😴", "sleeping face", ["sleep", "zzz"]),
        item("😷", "face with mask", ["sick", "mask"]),
        item("🤒", "thermometer face", ["sick", "fever"]),
        item("🤕", "head bandage", ["hurt", "injured"]),
        item("🤢", "nauseated face", ["sick"]),
        item("🤮", "vomiting face", ["sick"]),
        item("🤧", "sneezing face", ["sick"]),
        item("🥵", "hot face", ["heat"]),
        item("🥶", "cold face", ["freezing"]),
        item("🥴", "woozy face", ["dizzy"]),
        item("😵", "dizzy face", ["knocked out"]),
        item("🤯", "exploding head", ["mind blown", "shocked"]),
        item("🤠", "cowboy hat face", ["cowboy"]),
        item("🥳", "partying face", ["party", "celebrate"]),
        item("😎", "smiling face with sunglasses", ["cool", "sunglasses"]),
        item("🤓", "nerd face", ["geek"]),
        item("🧐", "monocle face", ["inspect"]),
        item("😕", "confused face", ["confused"]),
        item("😟", "worried face", ["worried"]),
        item("🙁", "slightly frowning face", ["sad"]),
        item("😮", "face with open mouth", ["surprised"]),
        item("😯", "hushed face", ["surprised"]),
        item("😲", "astonished face", ["shocked"]),
        item("😳", "flushed face", ["embarrassed"]),
        item("🥺", "pleading face", ["please", "puppy eyes"]),
        item("😦", "frowning open mouth", ["surprised"]),
        item("😧", "anguished face", ["shocked"]),
        item("😨", "fearful face", ["scared"]),
        item("😰", "anxious sweat", ["nervous"]),
        item("😥", "sad relieved", ["disappointed"]),
        item("😢", "crying face", ["sad", "tear"]),
        item("😭", "loudly crying face", ["sob", "sad"]),
        item("😱", "screaming face", ["scream", "fear"]),
        item("😖", "confounded face", ["frustrated"]),
        item("😣", "persevering face", ["struggle"]),
        item("😞", "disappointed face", ["sad"]),
        item("😓", "downcast sweat", ["sad"]),
        item("😩", "weary face", ["tired"]),
        item("😫", "tired face", ["exhausted"]),
        item("🥱", "yawning face", ["bored", "tired"]),
        item("😤", "steam from nose", ["frustrated", "triumph"]),
        item("😡", "pouting face", ["angry", "mad"]),
        item("😠", "angry face", ["mad"]),
        item("🤬", "swearing face", ["angry"]),
        item("😈", "smiling devil", ["devil"]),
        item("👿", "angry devil", ["devil"]),
        item("💀", "skull", ["dead"]),
        item("💩", "pile of poo", ["poop"]),
        item("🤡", "clown face", ["clown"]),
        item("👻", "ghost", ["halloween"]),
        item("👽", "alien", ["ufo"]),
        item("🤖", "robot", ["bot"]),
        item("🎃", "jack o lantern", ["halloween", "pumpkin"]),
        item("😺", "grinning cat", ["cat"]),
        item("😸", "grinning cat smile", ["cat"]),
        item("😹", "cat tears of joy", ["cat", "laugh"]),
        item("😻", "heart eyes cat", ["cat", "love"]),
        item("👍", "thumbs up", ["yes", "approve", "like"]),
        item("👎", "thumbs down", ["no", "dislike"]),
        item("👏", "clapping hands", ["clap", "bravo"]),
        item("🙌", "raising hands", ["hooray", "celebrate"]),
        item("🙏", "folded hands", ["pray", "please", "thanks"]),
        item("👋", "waving hand", ["wave", "hello", "bye"]),
        item("🤝", "handshake", ["deal"]),
        item("✌️", "victory hand", ["peace"]),
        item("🤞", "crossed fingers", ["luck"]),
        item("🤟", "love you gesture", ["love"]),
        item("🤘", "sign of the horns", ["rock"]),
        item("👌", "ok hand", ["okay"]),
        item("🤌", "pinched fingers", ["italian"]),
        item("👈", "backhand index pointing left", ["left"]),
        item("👉", "backhand index pointing right", ["right"]),
        item("👆", "backhand index pointing up", ["up"]),
        item("👇", "backhand index pointing down", ["down"]),
        item("☝️", "index pointing up", ["one"]),
        item("✋", "raised hand", ["stop"]),
        item("🤚", "raised back of hand", ["hand"]),
        item("🖐️", "hand with fingers splayed", ["five"]),
        item("🖖", "vulcan salute", ["spock"]),
        item("💪", "flexed biceps", ["strong", "muscle"]),
        item("👀", "eyes", ["look", "see"]),
        item("❤️", "red heart", ["heart", "love"]),
        item("🧡", "orange heart", ["heart"]),
        item("💛", "yellow heart", ["heart"]),
        item("💚", "green heart", ["heart"]),
        item("💙", "blue heart", ["heart"]),
        item("💜", "purple heart", ["heart"]),
        item("🖤", "black heart", ["heart"]),
        item("🤍", "white heart", ["heart"]),
        item("💔", "broken heart", ["heartbreak"]),
        item("💕", "two hearts", ["love"]),
        item("💖", "sparkling heart", ["love"]),
        item("💗", "growing heart", ["love"]),
        item("💘", "heart with arrow", ["cupid"]),
        item("💝", "heart with ribbon", ["gift heart"]),
        item("💯", "hundred points", ["100", "perfect"]),
        item("💢", "anger symbol", ["angry"]),
        item("💥", "collision", ["boom"]),
        item("💫", "dizzy", ["star"]),
        item("💦", "sweat droplets", ["water"]),
        item("💨", "dashing away", ["fast"]),
        item("🔥", "fire", ["lit", "hot"]),
        item("⭐", "star", ["favorite"]),
        item("🌟", "glowing star", ["sparkle"]),
        item("✨", "sparkles", ["shine"]),
        item("🎉", "party popper", ["party", "celebrate"]),
        item("🎊", "confetti ball", ["party"]),
        item("🎈", "balloon", ["party"]),
        item("🎁", "wrapped gift", ["present", "birthday"]),
        item("🎂", "birthday cake", ["cake", "birthday"]),
        item("✅", "check mark", ["check", "done"]),
        item("❌", "cross mark", ["x", "no"]),
        item("⚠️", "warning", ["caution"]),
        item("❓", "question mark ornament", ["question"]),
        item("❗", "exclamation mark ornament", ["exclamation"]),
        item("💤", "zzz", ["sleep"]),
        item("☀️", "sun", ["sunny"]),
        item("🌙", "crescent moon", ["moon", "night"]),
        item("🌈", "rainbow", ["pride"]),
        item("☁️", "cloud", ["cloudy"]),
        item("❄️", "snowflake", ["snow", "cold"]),
        item("☕", "hot beverage", ["coffee", "tea"]),
        item("🍕", "pizza", ["food"]),
        item("🍔", "hamburger", ["burger", "food"]),
        item("🍟", "french fries", ["fries"]),
        item("🌮", "taco", ["food"]),
        item("🍣", "sushi", ["food"]),
        item("🍎", "red apple", ["apple", "fruit"]),
        item("🍺", "beer mug", ["beer"]),
        item("🍷", "wine glass", ["wine"]),
        item("🎵", "musical note", ["music"]),
        item("🎶", "musical notes", ["music"]),
        item("📱", "mobile phone", ["phone"]),
        item("💻", "laptop", ["computer"]),
        item("📷", "camera", ["photo"]),
        item("📌", "pushpin", ["pin"]),
        item("📎", "paperclip", ["clip"]),
        item("📝", "memo", ["note", "write"]),
        item("📚", "books", ["book", "study"]),
        item("🚗", "car", ["auto"]),
        item("✈️", "airplane", ["plane", "flight"]),
        item("🏠", "house", ["home"]),
        item("🐶", "dog face", ["dog", "puppy"]),
        item("🐱", "cat face", ["cat", "kitty"]),
        item("🐭", "mouse face", ["mouse"]),
        item("🐰", "rabbit face", ["bunny"]),
        item("🐻", "bear", ["bear"]),
        item("🐼", "panda", ["panda"]),
        item("🐸", "frog", ["frog"]),
        item("🐵", "monkey face", ["monkey"]),
        item("🙈", "see no evil", ["monkey"]),
        item("🙉", "hear no evil", ["monkey"]),
        item("🙊", "speak no evil", ["monkey"]),
        item("🌹", "rose", ["flower"]),
        item("🌸", "cherry blossom", ["flower"]),
        item("⚽", "soccer ball", ["football"]),
        item("🏀", "basketball", ["ball"]),
        item("🎮", "video game", ["game"]),
        item("🏆", "trophy", ["win"]),
    ]

    static let popular: [EmojiItem] = [
        "😊", "😂", "❤️", "👍", "🙏", "🔥", "🎉", "😍", "😭", "👏", "😎", "🤔", "💯", "✨", "🙌", "✅",
    ].compactMap { glyph in items.first { $0.glyph == glyph } }

    private static let extraSpokenPhrases: [(phrase: String, glyph: String)] = [
        ("smiley face", "😊"),
        ("smiley", "😊"),
        ("smile", "😊"),
        ("smiling", "😊"),
        ("happy face", "😊"),
        ("laughing crying", "😂"),
        ("crying laughing", "😂"),
        ("laughing", "😂"),
        ("lol", "😂"),
        ("heart", "❤️"),
        ("love", "❤️"),
        ("thumbs up", "👍"),
        ("thumbs down", "👎"),
        ("pray", "🙏"),
        ("please", "🙏"),
        ("thanks", "🙏"),
        ("clap", "👏"),
        ("wave", "👋"),
        ("hello", "👋"),
        ("cool", "😎"),
        ("sunglasses", "😎"),
        ("think", "🤔"),
        ("thinking", "🤔"),
        ("fire", "🔥"),
        ("party", "🎉"),
        ("gift", "🎁"),
        ("present", "🎁"),
        ("check", "✅"),
        ("hundred", "💯"),
        ("one hundred", "💯"),
        ("star", "⭐"),
        ("sparkles", "✨"),
        ("wink", "😉"),
        ("kiss", "😘"),
        ("sad", "😢"),
        ("cry", "😢"),
        ("crying", "😢"),
        ("sobbing", "😭"),
        ("angry", "😡"),
        ("ok", "👌"),
        ("okay", "👌"),
        ("peace", "✌️"),
        ("strong", "💪"),
        ("muscle", "💪"),
        ("eyes", "👀"),
        ("poop", "💩"),
        ("ghost", "👻"),
        ("skull", "💀"),
        ("dog", "🐶"),
        ("cat", "🐱"),
        ("coffee", "☕"),
        ("pizza", "🍕"),
        ("sun", "☀️"),
        ("moon", "🌙"),
        ("rainbow", "🌈"),
        ("birthday", "🎂"),
        ("cake", "🎂"),
    ]

    private static let spokenCommands: [(phrase: String, glyph: String)] = {
        var commands: [(phrase: String, glyph: String)] = extraSpokenPhrases
        for item in items {
            commands.append((item.name, item.glyph))
            for keyword in item.keywords {
                commands.append((keyword, item.glyph))
            }
        }
        var seen = Set<String>()
        return commands
            .map { (phrase: $0.phrase.lowercased(), glyph: $0.glyph) }
            .filter { seen.insert($0.phrase).inserted }
            .sorted { $0.phrase.count > $1.phrase.count }
    }()

    static func search(_ query: String) -> [EmojiItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return popular.isEmpty ? Array(items.prefix(32)) : popular }
        return items.filter { item in
            item.name.contains(needle)
                || item.glyph == needle
                || item.keywords.contains { $0.contains(needle) }
        }
    }

    static func replaceSpokenCommands(in text: String) -> String {
        var result = text
        for command in spokenCommands {
            result = replaceSpokenPhrase(result, phrase: command.phrase, glyph: command.glyph)
        }
        return result
    }

    private static func item(_ glyph: String, _ name: String, _ keywords: [String]) -> EmojiItem {
        EmojiItem(glyph: glyph, name: name, keywords: keywords)
    }

    private static func replaceSpokenPhrase(_ text: String, phrase: String, glyph: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: phrase)
        guard let regex = CachedRegex.make("(?i)(?<![\\p{L}\\p{N}])\(escaped)\\s+emojis?(?![\\p{L}\\p{N}])") else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(
            in: text,
            range: range,
            withTemplate: NSRegularExpression.escapedTemplate(for: glyph)
        )
    }
}
