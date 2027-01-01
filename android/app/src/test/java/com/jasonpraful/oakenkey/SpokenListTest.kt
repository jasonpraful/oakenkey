package com.jasonpraful.oakenkey

import com.jasonpraful.oakenkey.engine.DictationPostProcessor
import com.jasonpraful.oakenkey.engine.EmojiCatalog
import com.jasonpraful.oakenkey.engine.SpokenList
import org.junit.Assert.assertEquals
import org.junit.Test

/** Covers the same rules as SpokenListTests.swift. */
class SpokenListTest {
    private fun check(spoken: String, expected: String) = assertEquals(expected, SpokenList.apply(spoken))

    @Test fun formatsLists() {
        check(
            "One close simulator to can you tell me if all the work in this thread has been fully completed? If yes, settle yourself.",
            "1. Close simulator\n2. Can you tell me if all the work in this thread has been fully completed? If yes, settle yourself.",
        )
        check(
            "One, close the simulator. Two, tell me if it is done. Three, settle the thread.",
            "1. Close the simulator.\n2. Tell me if it is done.\n3. Settle the thread.",
        )
        check(
            "Here is the plan: one, buy milk, two, call the bank, and three, go home.",
            "Here is the plan:\n1. Buy milk\n2. Call the bank\n3. Go home.",
        )
        check("One call the bank. Two book a table.", "1. Call the bank.\n2. Book a table.")
        check("Number one, speed. Number two, accuracy.", "1. Speed.\n2. Accuracy.")
        check("1. Speed.\n2. Accuracy.", "1. Speed.\n2. Accuracy.")
        // From a screen recording: run-on numbers, and "four" lost by the recognizer.
        check(
            "This is another test, this is to test to see how the bullet points work. One, this is fine, two this is maybe okay three this can be further improved. Actually, this is getting better. Five? Yes, this is fine.",
            "This is another test, this is to test to see how the bullet points work.\n1. This is fine\n2. This is maybe okay\n3. This can be further improved. Actually, this is getting better.\n5. Yes, this is fine.",
        )
        // What the recognizer wrote for the same request spoken without pauses, and with them.
        check("One close simulator 2, can you tell me if it is done?", "1. Close simulator\n2. Can you tell me if it is done?")
        check("1. Close the simulator. 2. Can you tell me if it is done?", "1. Close the simulator.\n2. Can you tell me if it is done?")
    }

    @Test fun leavesProseAlone() {
        for (text in listOf(
            "One man left. Two stayed.",
            "One of them wants to do it. Two people can't.",
            "One idea is to do it tomorrow, or to call them.",
            "One close friend told me to please call.",
            "One reason I like it too is that it works.",
            "I have one dog and two cats.",
            "At one, I have lunch. At two, I have a call.",
            "One, two, three, testing.",
            "I'll take one, and two for her.",
            "One more thing, can you send it to me?",
            "Send one to Anna. Two, please, for me.",
            "One, this is late. I have two this week and three this month.",
            "One, this is better. Of the two this is my favorite.",
            "One, this is fine. We left at two this was too late.",
            "",
        )) check(text, text)
    }

    @Test fun convertsSpokenCryingEmoji() {
        assertEquals("there's a 😢, and", EmojiCatalog.replaceSpokenCommands("there's a crying emoji, and"))
        assertEquals("the baby is crying", EmojiCatalog.replaceSpokenCommands("the baby is crying"))
    }

    @Test fun runsAsPartOfDictation() = assertEquals(
        "1. Buy milk.\n2. Call the bank.",
        DictationPostProcessor.apply("One, um, buy milk. Two, call the bank.", cleanup = true, formatLists = true),
    )
}
