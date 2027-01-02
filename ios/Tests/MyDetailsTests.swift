import XCTest
@testable import Oakenkey

@MainActor
final class MyDetailsTests: XCTestCase {
    private final class Field: TypingTarget {
        var textBefore = ""
        var textAfter = ""
        var hiddenText = false
        var hasText: Bool { hiddenText || !(textBefore + textAfter).isEmpty }
        func insertText(_ text: String) { textBefore += text }
        func deleteBackward() { if !textBefore.isEmpty { textBefore.removeLast() } }
    }

    private let sample = MyDetails(
        firstName: "Ada ", lastName: "Byron", email: "ada@example.com", otherEmail: "work@example.com", phone: "0123",
        street: "1 St. James Sq", city: "London", postalCode: "SW1Y 4JH", country: "UK"
    )

    private func assistant(_ details: [String]) -> TypingAssistant {
        let defaults = UserDefaults(suiteName: "details-tests")!
        defaults.removePersistentDomain(forName: "details-tests")
        let assistant = TypingAssistant(
            autocorrect: Autocorrect(preferredLanguages: ["en-GB"]), rejected: RejectedCorrections(defaults: defaults)
        )
        assistant.ownWords = { [] }
        assistant.replacements = TextReplacements()
        assistant.options.details = details
        return assistant
    }

    func testMatchesTheKindOfField() {
        XCTAssertEqual(sample.values(for: .name), ["Ada Byron"])
        XCTAssertEqual(sample.values(for: .givenName), ["Ada"])
        XCTAssertEqual(sample.values(for: .emailAddress), ["ada@example.com", "work@example.com"])
        XCTAssertEqual(sample.values(for: .username), ["ada@example.com", "work@example.com"])
        XCTAssertEqual(sample.values(for: .fullStreetAddress), ["1 St. James Sq", "1 St. James Sq, London, SW1Y 4JH, UK"])
        XCTAssertEqual(sample.values(for: nil, keyboard: .emailAddress).first, "ada@example.com")
        XCTAssertEqual(sample.values(for: nil), [])
        XCTAssertEqual(sample.values(for: .organizationName), [], "not filled in")
        for type in [UITextContentType.password, .newPassword, .oneTimeCode, .creditCardNumber] {
            XCTAssertEqual(sample.values(for: type, keyboard: .emailAddress), [])
        }
        XCTAssertEqual(MyDetails(city: "London").values(for: .fullStreetAddress), [], "a city is not an address")
    }

    func testOffersWhileItStillFitsAndFinishesIt() {
        let field = Field()
        let assistant = assistant(sample.values(for: .emailAddress))
        XCTAssertEqual(assistant.currentSuggestions(field).map(\.text), ["ada@example.com", "work@example.com"])
        field.textBefore = "AD"
        let offered = assistant.currentSuggestions(field)
        XCTAssertEqual(offered.first, .init(text: "ada@example.com", role: .detail))
        assistant.pick(offered[0], in: field)
        XCTAssertEqual(field.textBefore, "ada@example.com", "no space after it")
        XCTAssertFalse(assistant.currentSuggestions(field).contains { $0.role == .detail })
    }

    func testLeavesOtherTextAlone() {
        let field = Field()
        let assistant = assistant(["ada@example.com"])
        let offered = assistant.currentSuggestions(field)[0]
        field.textBefore = "bob"
        assistant.pick(offered, in: field)
        XCTAssertEqual(field.textBefore, "bob")
        field.textBefore = ""
        field.hiddenText = true
        XCTAssertEqual(assistant.currentSuggestions(field), [], "iOS can hide the sentence before")
        field.hiddenText = false
        field.textAfter = "x"
        XCTAssertEqual(assistant.currentSuggestions(field), [])
    }

    func testKeepsAPendingCorrectionInView() {
        let field = Field()
        field.textBefore = "teh"
        XCTAssertEqual(assistant(["Teh House"]).currentSuggestions(field).map(\.role), [.detail, .typed, .correction])
    }

    func testStoreSavesAndDeletes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("my-details.json")
        let store = MyDetailsStore(directory: directory)
        store.save(sample)
        XCTAssertEqual(MyDetailsStore(directory: directory).details, sample)
        XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        store.save(MyDetails())
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
