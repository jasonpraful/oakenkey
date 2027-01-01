package com.jasonpraful.oakenkey.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import java.io.File

/**
 * Recent dictations and copied text, kept only on this device. The app and the keyboard
 * share one process, but each rereads [file] because they hold separate instances.
 */
class ClipboardHistory(
    private val file: File,
    private val isEnabled: () -> Boolean,
    private val lifetimeMs: () -> Long = { DEFAULT_LIFETIME_MS },
    private val now: () -> Long = System::currentTimeMillis,
) {
    @Serializable
    data class Item(
        val text: String,
        val fromDictation: Boolean,
        val date: Long,
        val pinned: Boolean = false,
    )

    /** Pinned first, then newest. */
    val items: List<Item>
        get() = load().sortedWith(compareByDescending<Item> { it.pinned }.thenByDescending { it.date })

    fun textToPaste(): String? {
        if (superseded) return null
        return latest?.takeIf { now() - latestAt < lifetimeMs() } ?: load().maxByOrNull { it.date }?.text
    }

    /** Something newer was copied that must not be kept, so Paste has to read the clipboard. */
    fun supersede() {
        latest = null
        superseded = true
    }

    /** Deletes what has expired. */
    fun removeExpired() {
        if (now() - latestAt >= lifetimeMs()) latest = null
        load()
    }

    fun record(text: String, fromDictation: Boolean) {
        if (text.isBlank()) return
        // Our own "Also Copy to Clipboard" comes back as a copy. Keep it a dictation.
        if (!fromDictation && text == latest) return
        latest = text
        latestAt = now()
        superseded = false
        if (!isEnabled() || text.length > MAX_CHARACTERS) return
        val existing = load()
        val pinned = existing.any { it.text == text && it.pinned }
        save(existing.filter { it.text != text } + Item(text, fromDictation, now(), pinned))
    }

    fun togglePin(item: Item) =
        save(load().map { if (it.text == item.text) it.copy(pinned = !it.pinned) else it })

    fun delete(item: Item) {
        if (latest == item.text) latest = null
        save(load().filter { it.text != item.text })
    }

    fun clear() {
        latest = null
        file.delete()
    }

    private fun load(): List<Item> {
        val stored = runCatching { Json.decodeFromString(serializer, file.readText()) }.getOrDefault(emptyList())
        val kept = prune(stored)
        if (kept.size != stored.size) save(kept)
        return kept
    }

    private fun save(items: List<Item>) {
        val kept = prune(items)
        if (kept.isEmpty()) file.delete() else file.writeText(Json.encodeToString(serializer, kept))
    }

    private fun prune(items: List<Item>): List<Item> {
        val (pinned, rest) = items.partition { it.pinned }
        return pinned + rest.filter { now() - it.date < lifetimeMs() }.sortedByDescending { it.date }.take(MAX_UNPINNED)
    }

    companion object {
        const val MAX_UNPINNED = 20
        const val DEFAULT_LIFETIME_MS = 24 * 60 * 60 * 1000L

        /**
         * What Paste inserts. Kept apart from the items so it works with history turned
         * off, and shared so clearing the history in the app also clears it here.
         */
        @Volatile
        private var latest: String? = null

        @Volatile
        private var latestAt = 0L

        @Volatile
        private var superseded = false

        private const val MAX_CHARACTERS = 20_000
        private val serializer = ListSerializer(Item.serializer())
    }
}
