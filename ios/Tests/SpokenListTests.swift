import XCTest
@testable import Oakenkey

final class SpokenListTests: XCTestCase {
    private func assertUnchanged(_ text: String, line: UInt = #line) {
        XCTAssertEqual(SpokenList.apply(text), text, line: line)
    }

    /// The transcript from the bug report: no pauses were written and "two" became "to".
    func testMisheardListFromBugReport() {
        XCTAssertEqual(
            SpokenList.apply("One close simulator to can you tell me if all the work in this thread has been fully completed? If yes, settle yourself."),
            "1. Close simulator\n2. Can you tell me if all the work in this thread has been fully completed? If yes, settle yourself."
        )
    }

    func testPunctuatedList() {
        XCTAssertEqual(
            SpokenList.apply("One, close the simulator. Two, tell me if it is done. Three, settle the thread."),
            "1. Close the simulator.\n2. Tell me if it is done.\n3. Settle the thread."
        )
    }

    /// From a screen recording on the phone: no pause after "two" and "three", and the
    /// recognizer lost "four" entirely.
    func testRunOnListWithDroppedNumber() {
        XCTAssertEqual(
            SpokenList.apply("This is another test, this is to test to see how the bullet points work. One, this is fine, two this is maybe okay three this can be further improved. Actually, this is getting better. Five? Yes, this is fine."),
            "This is another test, this is to test to see how the bullet points work.\n1. This is fine\n2. This is maybe okay\n3. This can be further improved. Actually, this is getting better.\n5. Yes, this is fine."
        )
        XCTAssertEqual(
            SpokenList.apply("1, this is okay, 2, this is not okay 3, this may be okay, 4, this is absolutely not okay."),
            "1. This is okay\n2. This is not okay\n3. This may be okay\n4. This is absolutely not okay."
        )
    }

    func testSpokenCryingEmoji() {
        XCTAssertEqual(EmojiCatalog.replaceSpokenCommands(in: "there's a crying emoji, and"), "there's a 😢, and")
        XCTAssertEqual(EmojiCatalog.replaceSpokenCommands(in: "a crying laughing emoji"), "a 😂")
        XCTAssertEqual(EmojiCatalog.replaceSpokenCommands(in: "the baby is crying"), "the baby is crying")
    }

    func testKeepsIntroductionOnItsOwnLine() {
        XCTAssertEqual(
            SpokenList.apply("Here is the plan: one, buy milk, two, call the bank, and three, go home."),
            "Here is the plan:\n1. Buy milk\n2. Call the bank\n3. Go home."
        )
    }

    func testSentenceInitialInstructionsWithoutPauses() {
        XCTAssertEqual(SpokenList.apply("One call the bank. Two book a table."), "1. Call the bank.\n2. Book a table.")
    }

    func testNamedMarkersAndDigits() {
        XCTAssertEqual(SpokenList.apply("Number one, speed. Number two, accuracy."), "1. Speed.\n2. Accuracy.")
        XCTAssertEqual(SpokenList.apply("1. Speed. 2. Accuracy."), "1. Speed.\n2. Accuracy.")
    }

    func testAlreadyFormattedListIsStable() {
        let once = SpokenList.apply("One, buy milk. Two, call the bank.")
        XCTAssertEqual(SpokenList.apply(once), once)
    }

    func testProseIsLeftAlone() {
        assertUnchanged("One man left. Two stayed.")
        assertUnchanged("One of them wants to do it. Two people can't.")
        assertUnchanged("One idea is to do it tomorrow, or to call them.")
        assertUnchanged("One close friend told me to please call.")
        assertUnchanged("One reason I like it too is that it works.")
        assertUnchanged("I have one dog and two cats.")
        assertUnchanged("At one, I have lunch. At two, I have a call.")
        assertUnchanged("One, two, three, testing.")
        assertUnchanged("I'll take one, and two for her.")
        assertUnchanged("One day I want to go to Japan.")
        assertUnchanged("One more thing, can you send it to me?")
        assertUnchanged("Send one to Anna. Two, please, for me.")
        assertUnchanged("One, this is late. I have two this week and three this month.")
        assertUnchanged("One, this is better. Of the two this is my favorite.")
        assertUnchanged("One, this is fine. We left at two this was too late.")
        assertUnchanged("")
    }

    func testRunsAsPartOfDictation() {
        XCTAssertEqual(
            DictationPostProcessor.apply("One, um, buy milk. Two, call the bank.", cleanup: true, formatLists: true),
            "1. Buy milk.\n2. Call the bank."
        )
        XCTAssertEqual(
            DictationPostProcessor.apply("One, buy milk. Two, call the bank.", cleanup: false, formatLists: false),
            "One, buy milk. Two, call the bank."
        )
    }
}
