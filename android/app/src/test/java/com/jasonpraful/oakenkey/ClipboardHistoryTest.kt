package com.jasonpraful.oakenkey

import com.jasonpraful.oakenkey.model.ClipboardHistory
import com.jasonpraful.oakenkey.model.lifetimeText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class ClipboardHistoryTest {
    @get:Rule val folder = TemporaryFolder()
    private var clock = 1_000_000_000L
    private var enabled = true
    private var lifetime = ClipboardHistory.DEFAULT_LIFETIME_MS
    private val file get() = File(folder.root, "history.json")
    private fun history() = ClipboardHistory(file, { enabled }, { lifetime }, { clock })

    @Before fun reset() = history().clear()

    @Test fun pastesWhicheverIsNewer() {
        val history = history()
        history.record("dictated", fromDictation = true)
        history.record("dictated", fromDictation = false) // our own auto-copy
        assertEquals(listOf(true), history.items.map { it.fromDictation })
        history.record("copied", fromDictation = false)
        assertEquals("copied", history.textToPaste())
    }

    @Test fun keepsTwentyForADayAndPinsForever() {
        val history = history()
        history.record("pinned", fromDictation = true)
        history.togglePin(history.items[0])
        repeat(30) { clock++; history.record("item $it", fromDictation = true) }
        assertEquals(21, history.items.size)
        assertEquals("pinned", history.items[0].text)
        assertEquals("item 29", history.items[1].text)
        clock += lifetime
        assertEquals(listOf("pinned"), history().items.map { it.text })
    }

    @Test fun offKeepsNothingButStillPastes() {
        enabled = false
        val history = history()
        history.record("secret", fromDictation = true)
        assertFalse(file.exists())
        assertEquals("secret", history.textToPaste())
        history().clear() // from the app's own instance
        assertNull(history.textToPaste())
    }

    @Test fun sensitiveCopyIsNotReplacedByOlderText() {
        val history = history()
        history.record("dictated", fromDictation = true)
        history.supersede()
        assertNull(history.textToPaste()) // the keyboard reads the clipboard instead
        assertEquals(listOf("dictated"), history.items.map { it.text })
        history.record("newer", fromDictation = true)
        assertEquals("newer", history.textToPaste())
    }

    @Test fun expiredTextIsDeletedFromDiskAndNotPasted() {
        val history = history()
        history.record("old", fromDictation = true)
        clock += lifetime + 1
        assertNull(history.textToPaste())
        history.removeExpired()
        assertFalse(file.exists())
    }

    @Test fun shorterLifetimeAppliesToWhatIsAlreadyKept() {
        val history = history()
        history.record("old", fromDictation = true)
        clock += 600_000
        history.record("new", fromDictation = true)
        lifetime = 300_000
        assertEquals(listOf("new"), history.items.map { it.text })
        assertEquals(listOf("5 minutes", "1 day", "23 hours"), listOf(lifetime, 86_400_000L, 82_800_000L).map(::lifetimeText))
    }
}
