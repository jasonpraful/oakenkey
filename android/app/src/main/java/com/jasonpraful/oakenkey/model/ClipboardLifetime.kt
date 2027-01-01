package com.jasonpraful.oakenkey.model

enum class LifetimeUnit(val ms: Long, val largest: Int) {
    Minutes(60_000L, 59),
    Hours(3_600_000L, 23),
    Days(86_400_000L, 30);

    companion object {
        /** The largest unit that fits, so 24 hours reads as 1 day. */
        fun of(ms: Long) = entries.last { ms >= it.ms || it == Minutes }
    }
}

/** Such as "1 day" or "30 minutes". */
fun lifetimeText(ms: Long): String {
    val unit = LifetimeUnit.of(ms)
    val count = ms / unit.ms
    val name = unit.name.lowercase()
    return "$count ${if (count == 1L) name.dropLast(1) else name}"
}
