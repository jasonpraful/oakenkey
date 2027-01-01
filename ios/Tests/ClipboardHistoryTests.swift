import XCTest
@testable import Oakenkey

@MainActor
final class ClipboardHistoryTests: XCTestCase {
    private var directory: URL!
    private var defaults: UserDefaults!
    private var pasteboard: UIPasteboard!
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var locked = false
    private let suite = "ClipboardHistoryTests"

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        pasteboard = UIPasteboard.withUniqueName()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        UIPasteboard.remove(withName: pasteboard.name)
    }

    private func makeHistory() -> ClipboardHistory {
        ClipboardHistory(directory: directory, defaults: defaults, pasteboard: pasteboard, now: { self.clock }, isLocked: { self.locked })
    }

    private func makeFullHistory() -> ClipboardHistory {
        let history = makeHistory()
        history.scope = .everything
        return history
    }

    func testPasteUsesDictationUntilSomethingNewerIsCopied() {
        let history = makeFullHistory()
        history.recordDictation("dictated", alsoCopy: false)
        XCTAssertEqual(history.textToPaste(), "dictated")
        pasteboard.string = "copied"
        XCTAssertEqual(history.textToPaste(), "copied")
        clock += 1
        history.recordDictation("dictated again", alsoCopy: false)
        XCTAssertEqual(history.textToPaste(), "dictated again")
    }

    func testOlderClipboardDoesNotBeatANewDictation() {
        pasteboard.string = "old copy"
        let history = makeHistory()
        history.recordDictation("dictated", alsoCopy: false)
        XCTAssertEqual(history.textToPaste(), "dictated")
    }

    func testAutoCopiedDictationIsNotRecordedTwice() {
        let history = makeHistory()
        history.recordDictation("hello", alsoCopy: true)
        XCTAssertEqual(pasteboard.string, "hello")
        XCTAssertEqual(history.textToPaste(), "hello")
        XCTAssertEqual(history.items.map(\.source), [.dictation])
    }

    func testKeepsTwentyAndPins() {
        let history = makeHistory()
        history.recordDictation("keep me", alsoCopy: false)
        history.togglePin(history.items[0])
        for index in 0..<30 {
            clock += 1
            history.recordDictation("item \(index)", alsoCopy: false)
        }
        XCTAssertEqual(history.items.count, 21)
        XCTAssertEqual(history.sortedItems.first?.text, "keep me")
        XCTAssertEqual(history.sortedItems[1].text, "item 29")
    }

    func testExpiresAfterADayExceptPinned() {
        let history = makeHistory()
        history.recordDictation("pinned", alsoCopy: false)
        history.togglePin(history.items[0])
        history.recordDictation("temporary", alsoCopy: false)
        clock += ClipboardHistory.defaultLifetime + 1
        XCTAssertEqual(makeHistory().items.map(\.text), ["pinned"])
    }

    func testSharedBetweenAppAndKeyboard() {
        let app = makeHistory(), keyboard = makeHistory()
        keyboard.recordDictation("from keyboard", alsoCopy: false)
        app.recordDictation("from app", alsoCopy: false)
        XCTAssertEqual(Set(app.items.map(\.text)), ["from keyboard", "from app"])
    }

    func testTurningOffDeletesHistoryButPasteStillWorks() throws {
        let history = makeHistory()
        history.recordDictation("secret", alsoCopy: false)
        history.scope = .off
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
        history.recordDictation("still pastes", alsoCopy: false)
        XCTAssertTrue(history.items.isEmpty)
        XCTAssertEqual(history.textToPaste(), "still pastes")
    }

    func testClearingOrTurningOffInTheAppReachesARunningKeyboard() {
        let app = makeHistory(), keyboard = makeHistory()
        keyboard.recordDictation("private", alsoCopy: false)
        app.clear()
        XCTAssertNil(keyboard.textToPaste())
        app.scope = .off
        keyboard.reload()
        keyboard.recordDictation("not kept", alsoCopy: false)
        XCTAssertTrue(keyboard.items.isEmpty)
    }

    func testLockedPhoneShowsNothingAndKeepsTheFile() async {
        let history = makeHistory()
        history.recordDictation("private", alsoCopy: false)
        locked = true
        pasteboard.string = "copied"
        XCTAssertNil(history.textToPaste())
        let preview = await history.pastePreview()
        XCTAssertEqual(preview, .nothing)
        history.reload()
        XCTAssertTrue(history.items.isEmpty)
        history.recordDictation("said while locked", alsoCopy: false)
        locked = false
        history.reload()
        XCTAssertEqual(history.items.map(\.text), ["private"])
    }

    func testConcealedCopyPastesButIsNotKept() {
        let history = makeFullHistory()
        history.recordDictation("dictated", alsoCopy: false)
        pasteboard.items = [["public.utf8-plain-text": "hunter2", "org.nspasteboard.ConcealedType": ""]]
        history.importNewCopy()
        XCTAssertEqual(history.textToPaste(), "hunter2")
        XCTAssertEqual(history.items.map(\.text), ["dictated"])
    }

    func testLatestTextExpiresWithHistoryOff() {
        let history = makeHistory()
        history.scope = .off
        history.recordDictation("old", alsoCopy: false)
        clock += ClipboardHistory.defaultLifetime + 1
        XCTAssertNil(history.textToPaste())
    }

    func testClearedTextIsNotPasted() {
        let history = makeHistory()
        history.recordDictation("gone", alsoCopy: false)
        history.clear()
        XCTAssertNil(history.textToPaste())
    }

    func testPreviewMatchesPasteWithoutShowingUnreadCopies() async {
        let history = makeFullHistory()
        var preview = await history.pastePreview()
        XCTAssertEqual(preview, .nothing)
        history.recordDictation("first line\nsecond", alsoCopy: false)
        preview = await history.pastePreview()
        XCTAssertEqual(preview, .text("first line second"))
        pasteboard.string = "secret"
        preview = await history.pastePreview()
        XCTAssertEqual(preview, .copied)
        XCTAssertEqual(history.textToPaste(), "secret")
        preview = await history.pastePreview()
        XCTAssertEqual(preview, .text("secret"))
    }

    func testShorterLifetimeDeletesAtOnceAndReachesARunningKeyboard() {
        let app = makeHistory(), keyboard = makeHistory()
        keyboard.recordDictation("old", alsoCopy: false)
        clock += 600
        keyboard.recordDictation("new", alsoCopy: false)
        app.lifetime = 300
        XCTAssertEqual(app.items.map(\.text), ["new"])
        keyboard.reload()
        XCTAssertEqual(keyboard.lifetime, 300)
        XCTAssertEqual(keyboard.items.map(\.text), ["new"])
        XCTAssertEqual(makeHistory().lifetimeText, "5 minutes")
    }

    func testLongerLifetimeOutlastsADay() {
        let history = makeHistory()
        history.lifetime = 7 * 86_400
        history.recordDictation("kept", alsoCopy: false)
        clock += 6 * 86_400
        XCTAssertEqual(makeHistory().items.map(\.text), ["kept"])
        clock += 86_400
        XCTAssertTrue(makeHistory().items.isEmpty)
    }

    func testItemExpiresWhileTheKeyboardStaysOpen() async {
        let history = makeHistory()
        history.lifetime = 60
        history.recordDictation("brief", alsoCopy: false)
        clock += 61
        let preview = await history.pastePreview()
        XCTAssertEqual(preview, .nothing)
        XCTAssertTrue(history.items.isEmpty)
    }

    func testDictationsOnlyPastesCopiesWithoutKeepingThem() async {
        let history = makeHistory()
        XCTAssertEqual(history.scope, .dictations)
        history.recordDictation("dictated", alsoCopy: false)
        pasteboard.string = "copied"
        await history.importQuietly()
        history.importNewCopy()
        XCTAssertEqual(history.textToPaste(), "copied")
        XCTAssertEqual(history.textToPaste(), "copied", "still the newest the second time")
        XCTAssertEqual(history.items.map(\.text), ["dictated"])
    }

    func testAllAppsSavesCopiesWithoutATap() async {
        let history = makeFullHistory()
        pasteboard.string = "copied elsewhere"
        await history.importQuietly()
        XCTAssertEqual(history.items.map(\.text), ["copied elsewhere"])
        pasteboard.items = [["public.utf8-plain-text": "hunter2", "org.nspasteboard.ConcealedType": ""]]
        await history.importQuietly()
        XCTAssertEqual(history.items.map(\.text), ["copied elsewhere"])
        locked = true
        pasteboard.string = "while locked"
        await history.importQuietly()
        locked = false
        history.reload()
        XCTAssertEqual(history.items.map(\.text), ["copied elsewhere"])
    }

    func testHistoryTurnedOffBeforeTheChoiceStaysOff() {
        defaults.set(false, forKey: "oakenkey.clipboardHistoryEnabled")
        XCTAssertEqual(makeHistory().scope, .off)
    }

    func testChoiceMadeInTheAppReachesAnOpenKeyboardAtOnce() async {
        let app = makeFullHistory(), keyboard = makeHistory()
        XCTAssertEqual(keyboard.scope, .everything)
        app.scope = .dictations
        pasteboard.string = "private copy"
        await keyboard.importQuietly()
        keyboard.importNewCopy()
        XCTAssertTrue(keyboard.items.isEmpty)
        app.scope = .off
        keyboard.recordDictation("not kept", alsoCopy: false)
        XCTAssertTrue(keyboard.items.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }
}
