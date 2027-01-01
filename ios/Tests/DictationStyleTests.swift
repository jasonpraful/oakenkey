import XCTest
@testable import Oakenkey

@MainActor
final class DictationStyleTests: XCTestCase {
    private let text = "Hey, are you free? I think Sarah owes 1,200 dollars. NASA called, I'm sure."

    func testEachStyle() {
        XCTAssertEqual(DictationStyle.formal.apply(text), text)
        XCTAssertEqual(DictationStyle.casual.apply(text), "Hey are you free? I think Sarah owes 1,200 dollars. NASA called I'm sure")
        XCTAssertEqual(DictationStyle.veryCasual.apply(text), "hey are you free? i think Sarah owes 1,200 dollars. NASA called i'm sure")
        XCTAssertEqual(DictationStyle.excited.apply("It works. Version 2.5 is out... Great."), "It works! Version 2.5 is out... Great!")
    }

    func testNamesThatStartASentenceKeepTheirCapital() {
        XCTAssertEqual(DictationStyle.veryCasual.apply("Sarah is here. That is good."), "Sarah is here. that is good")
    }

    func testLiveWordsKeepTheirLastFullStop() {
        XCTAssertEqual(DictationStyle.casual.apply("Yes, it is.", isFinished: false), "Yes it is.")
        for style in DictationStyle.allCases {
            XCTAssertEqual(style.apply(style.apply(text)), style.apply(text), "applying twice changes nothing")
        }
    }
}
