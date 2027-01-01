import XCTest
@testable import Oakenkey

final class PersonalVocabularyTests: XCTestCase {
    private let gaveli = [DictionaryEntry(word: "Gaveli")]

    @MainActor
    private func fix(_ text: String, _ entries: [DictionaryEntry]) -> String {
        PersonalVocabulary.apply(text, entries: entries) { PersonalVocabulary.systemKnows($0, language: "en") }
    }

    @MainActor
    func testReplacesWordsThatSoundAlike() {
        XCTAssertEqual(fix("I work on tavelli every day.", gaveli), "I work on Gaveli every day.")
        XCTAssertEqual(fix("Tavelli's new app, and gavelly, and Gavelli.", gaveli), "Gaveli's new app, and Gaveli, and Gaveli.")
        XCTAssertEqual(fix("Open gav ellie now", gaveli), "Open Gaveli now")
        XCTAssertEqual(fix("It is called G-A-V-E-L-I.", gaveli), "It is called Gaveli.")
        XCTAssertEqual(fix("We moved to cloud flare", [DictionaryEntry(word: "Cloudflare")]), "We moved to Cloudflare")
    }

    @MainActor
    func testLeavesRealWordsAndNeighboursAlone() {
        for text in ["The judge hit the gavel.", "The gavel I bought", "Travel is easy", "I have a list", "We gravely agreed", "Jason travelled by gravel road"] {
            XCTAssertEqual(fix(text, gaveli), text)
        }
        XCTAssertEqual(fix("A tavelli I like", gaveli), "A Gaveli I like")
        XCTAssertEqual(fix("I will go", [DictionaryEntry(word: "Will")]), "I will go")
        XCTAssertEqual(fix("Jason said so", [DictionaryEntry(word: "Mason")]), "Jason said so")
    }

    @MainActor
    func testHeardAsListReplacesRealWordsToo() {
        let entry = [DictionaryEntry(word: "Gaveli", heardAs: ["gavel e", "travel"])]
        XCTAssertEqual(fix("Open travel and gavel e please", entry), "Open Gaveli and Gaveli please")
    }

    @MainActor
    func testKeepsWrittenFormAndSentenceCapital() {
        XCTAssertEqual(fix("Kubectal works. Use kubectal", [DictionaryEntry(word: "kubectl")]), "Kubectl works. Use kubectl")
    }

    func testTextReplacementsSkipContactNames() {
        let list = TextReplacements(pairs: [("irl", "in real life"), ("jason", "Jason"), ("@@", "me@example.com")])
        XCTAssertEqual(list.phrases.count, 2)
        XCTAssertEqual(list.expansion(before: "see you irl")?.phrase, "in real life")
        XCTAssertEqual(list.expansion(before: "Irl")?.phrase, "In real life")
        XCTAssertEqual(list.expansion(before: "IRL")?.phrase, "in real life")
        XCTAssertEqual(list.expansion(before: "mail @@")?.phrase, "me@example.com")
        XCTAssertNil(list.expansion(before: "girl"))
        XCTAssertNil(list.expansion(before: "jason"))
        XCTAssertEqual(list.apply(to: "We met IRL, the girl said."), "We met in real life, the girl said.")
        XCTAssertEqual(list.apply(to: "We met I-R-L."), "We met in real life.")
        XCTAssertEqual(list.apply(to: "C-U-I-R-L and irl-based"), "C-U-I-R-L and irl-based")
    }

    func testDeletionUnits() {
        XCTAssertEqual(DeletionUnit.character.count(before: "hello"), 1)
        XCTAssertEqual(DeletionUnit.word.count(before: "hello there"), 5)
        XCTAssertEqual(DeletionUnit.word.count(before: "hello there  "), 7)
        XCTAssertEqual(DeletionUnit.word.count(before: ""), 1)
    }

    @MainActor
    func testDictionarySavesAndReloads() {
        let defaults = UserDefaults(suiteName: "dictionary-tests")!
        defaults.removePersistentDomain(forName: "dictionary-tests")
        let first = PersonalDictionary(defaults: defaults)
        first.save(DictionaryEntry(word: " Gaveli ", heardAs: ["tavelli", " "]))
        let second = PersonalDictionary(defaults: defaults)
        XCTAssertEqual(second.entries.first?.word, "Gaveli")
        XCTAssertEqual(second.entries.first?.heardAs, ["tavelli"])
        second.delete(second.entries[0])
        first.reload()
        XCTAssertTrue(first.entries.isEmpty)
    }
}
