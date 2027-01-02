import XCTest
@testable import Oakenkey

@MainActor
final class TypingAssistantTests: XCTestCase {
    private final class Field: TypingTarget {
        var textBefore = ""
        var textAfter = ""
        var hiddenText = false
        var hasText: Bool { hiddenText || !(textBefore + textAfter).isEmpty }
        func insertText(_ text: String) { textBefore += text }
        func deleteBackward() { if !textBefore.isEmpty { textBefore.removeLast() } }
    }

    private var clock = Date(timeIntervalSince1970: 0)
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "typing-tests")
        defaults.removePersistentDomain(forName: "typing-tests")
        clock = Date(timeIntervalSince1970: 0)
    }

    private func makeAssistant(own: [String] = []) -> TypingAssistant {
        let assistant = TypingAssistant(
            autocorrect: Autocorrect(preferredLanguages: ["en-GB"]),
            rejected: RejectedCorrections(defaults: defaults), now: { self.clock }
        )
        assistant.ownWords = { own }
        return assistant
    }

    private func write(_ text: String, _ assistant: TypingAssistant, _ field: Field) {
        for key in text {
            clock += 1
            assistant.type(String(key), into: field)
        }
    }

    private func typed(_ text: String, own: [String] = []) -> String {
        let field = Field()
        write(text, makeAssistant(own: own), field)
        return field.textBefore
    }

    func testCorrectsSlipsWhenTheWordEnds() {
        for (slip, fixed) in [
            ("teh ", "the "), ("becuase ", "because "), ("i dont ", "I don't "), ("recieve ", "receive "), ("tomorow ", "tomorrow "),
            ("helko ", "hello "), ("Teh ", "The "), ("wierd.", "weird."), ("definately, ", "definitely, "), ("thsi ", "this "), ("im ", "I'm "),
        ] {
            XCTAssertEqual(typed(slip), fixed)
        }
        XCTAssertEqual(typed("teh"), "teh", "nothing changes before the word ends")
    }

    func testLeavesOtherTextAlone() {
        for text in ["hello ", "NASA ", "iPhone ", "gavel ", "me@gmial.com ", "#teh ", "x2y ", "we were there ", "colour ", "ok "] {
            XCTAssertEqual(typed(text), text)
        }
        XCTAssertEqual(typed("gaveli ", own: ["Gaveli"]), "Gaveli ")
        XCTAssertEqual(typed("Gaveli ", own: ["Gaveli"]), "Gaveli ")
    }

    func testDeleteTakesTheCorrectionBackForGood() {
        let field = Field(), assistant = makeAssistant()
        write("see teh ", assistant, field)
        XCTAssertEqual(field.textBefore, "see the ")
        assistant.delete(.character, in: field)
        XCTAssertEqual(field.textBefore, "see teh")
        assistant.delete(.character, in: field)
        XCTAssertEqual(field.textBefore, "see te")
        write("h teh ", assistant, field)
        XCTAssertEqual(field.textBefore, "see teh teh ")
    }

    func testDeleteIsOrdinaryAfterTypingOn() {
        let field = Field(), assistant = makeAssistant()
        write("teh c", assistant, field)
        assistant.delete(.character, in: field)
        assistant.delete(.character, in: field)
        XCTAssertEqual(field.textBefore, "the")
    }

    func testDeleteTakesATextReplacementBack() {
        let field = Field(), assistant = makeAssistant()
        assistant.replacements = TextReplacements(pairs: [("irl", "in real life")])
        write("irl ", assistant, field)
        XCTAssertEqual(field.textBefore, "in real life ")
        assistant.delete(.character, in: field)
        XCTAssertEqual(field.textBefore, "irl")
    }

    func testSuggestionsAndPicking() {
        let field = Field(), assistant = makeAssistant()
        write("teh", assistant, field)
        let bar = assistant.currentSuggestions(field)
        XCTAssertEqual(bar.first, .init(text: "teh", role: .typed))
        XCTAssertEqual(bar.dropFirst().first, .init(text: "the", role: .correction))
        assistant.pick(bar[1], in: field)
        XCTAssertEqual(field.textBefore, "the ")
        write(".", assistant, field)
        XCTAssertEqual(field.textBefore, "the.", "the added space makes way")
        XCTAssertTrue(assistant.currentSuggestions(field).isEmpty)
    }

    func testPickingTheTypedWordKeepsIt() {
        let field = Field(), assistant = makeAssistant()
        write("teh", assistant, field)
        assistant.pick(.init(text: "teh", role: .typed), in: field)
        write("teh ", assistant, field)
        XCTAssertEqual(field.textBefore, "teh teh ")
    }

    func testDoubleSpaceMakesAFullStop() {
        let field = Field(), assistant = makeAssistant()
        write("hello ", assistant, field)
        clock += 0.2
        assistant.type(" ", into: field)
        XCTAssertEqual(field.textBefore, "hello. ")
        XCTAssertEqual(typed("hello  "), "hello  ", "slow spaces stay spaces")
    }

    func testCapitals() {
        let field = Field(), assistant = makeAssistant()
        for (text, capital) in [("", true), ("Hi", false), ("Hi ", false), ("Hi. ", true), ("Hi.", false), ("(Hi!) ", true), ("Hi\n", true)] {
            field.textBefore = text
            assistant.refresh(field)
            XCTAssertEqual(assistant.wantsCapital, capital, text)
        }
        assistant.options.capitalization = .none
        field.textBefore = ""
        assistant.refresh(field)
        XCTAssertFalse(assistant.wantsCapital)
    }

    func testDoesNothingInsideAWordOrWhenOff() {
        let field = Field(), assistant = makeAssistant()
        field.textBefore = "teh"
        field.textAfter = "re"
        assistant.type(" ", into: field)
        XCTAssertEqual(field.textBefore, "teh ")
        field.textBefore = "teh"
        field.textAfter = ""
        assistant.options.corrects = false
        assistant.type(" ", into: field)
        XCTAssertEqual(field.textBefore, "teh ")
    }

    func testSpellingIsFastEnoughForEveryKey() {
        let autocorrect = Autocorrect(preferredLanguages: ["en-GB"])
        _ = autocorrect.check("warm")
        let start = Date()
        let words = ["definately", "tomorow", "becuase", "recieve", "helko", "thsi", "wierd", "accomodate", "seperate", "untill"]
        for word in words { _ = autocorrect.check(word) }
        let each = Date().timeIntervalSince(start) / Double(words.count)
        print("SPELLING ms per word:", each * 1000)
        XCTAssertLessThan(each, 0.05)
    }

    func testSuggestionsAndCorrectionsTurnOffSeparately() {
        let field = Field(), assistant = makeAssistant()
        assistant.options.corrects = false
        write("teh", assistant, field)
        XCTAssertEqual(assistant.currentSuggestions(field).prefix(2).map(\.text), ["teh", "the"])
        XCTAssertFalse(assistant.currentSuggestions(field).contains { $0.role == .correction })
        write(" ", assistant, field)
        XCTAssertEqual(field.textBefore, "teh ")
        assistant.options = .init(corrects: true, suggests: false)
        write("teh", assistant, field)
        XCTAssertTrue(assistant.currentSuggestions(field).isEmpty)
        write(" ", assistant, field)
        XCTAssertEqual(field.textBefore, "teh the ")
    }

    // MARK: - Swiping

    /// A line through the letters of a word, with the corners cut a little.
    private func line(_ word: String, _ keys: [Character: CGPoint]) -> [CGPoint] {
        var points = SwipeDecoder.resample(word.compactMap { keys[$0] }, 50)
        for index in 1..<(points.count - 1) {
            points[index].x = (points[index - 1].x + points[index].x + points[index + 1].x) / 3
            points[index].y = (points[index - 1].y + points[index].y + points[index + 1].y) / 3
        }
        return points
    }

    private var keys: [Character: CGPoint] {
        TypingKeysView.centers(width: 390).mapValues { CGPoint(x: $0.x / 39.6, y: $0.y / 39.6) }
    }

    func testSwipedLinesBecomeWords() async {
        let assistant = makeAssistant(own: ["Gaveli"])
        await assistant.warmUpSwiping()
        for word in ["hello", "the", "what", "tomorrow", "keyboard", "please", "meeting", "thanks", "because", "family"] {
            XCTAssertEqual(assistant.swipeWords(line(word, keys), keys: keys).first?.lowercased(), word)
        }
        XCTAssertEqual(assistant.swipeWords(line("gaveli", keys), keys: keys).first, "Gaveli")
    }

    func testFirstSwipesAreQuick() async {
        let assistant = makeAssistant()
        await assistant.warmUpSwiping()
        let started = Date()
        let words = ["hello", "tomorrow", "keyboard", "probably", "nothing", "garden"]
        for word in words { _ = assistant.swipeWords(line(word, keys), keys: keys) }
        let each = Date().timeIntervalSince(started) / Double(words.count)
        print("swipe seconds each:", each)
        XCTAssertLessThan(each, 0.5)
    }

    func testSwipedWordsGetSpacesAndDeleteAtOnce() {
        let field = Field(), assistant = makeAssistant()
        assistant.swipe(["hello", "help"], into: field)
        assistant.swipe(["there", "three"], into: field)
        XCTAssertEqual(field.textBefore, "hello there")
        XCTAssertEqual(assistant.currentSuggestions(field).map(\.text), ["there", "three"])
        assistant.delete(.character, in: field)
        XCTAssertEqual(field.textBefore, "hello ")
        assistant.swipe(["there", "three"], into: field)
        assistant.pick(assistant.currentSuggestions(field)[1], in: field)
        XCTAssertEqual(field.textBefore, "hello three ")
        assistant.swipe(["cats"], into: field)
        assistant.type(".", into: field)
        XCTAssertEqual(field.textBefore, "hello three cats.")
        assistant.swipe(["So"], into: field)
        assistant.type("i", into: field)
        XCTAssertEqual(field.textBefore, "hello three cats. So i")
    }
}
