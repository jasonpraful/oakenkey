import XCTest
@testable import Oakenkey

/// Widths measured on the iPhone 18 Pro and iPhone Duo simulators.
final class KeyboardPlacementTests: XCTestCase {
    func testOrdinaryPhoneIsFullWidth() {
        XCTAssertEqual(KeyboardPlacement(keyboardWidth: 402, screenWidth: 402, isPhone: true), .fullWidth)
    }

    func testClosedDuoHasSystemButtonsOverTheCorners() {
        XCTAssertEqual(KeyboardPlacement(keyboardWidth: 438.67, screenWidth: 466, isPhone: true), .panelUnderSystemButtons)
    }

    func testOpenDuoHasSystemButtonsBeside() {
        XCTAssertEqual(KeyboardPlacement(keyboardWidth: 801, screenWidth: 951, isPhone: true), .panel)
    }

    func testFloatingIPadKeyboardKeepsItsOwnBackground() {
        XCTAssertEqual(KeyboardPlacement(keyboardWidth: 320, screenWidth: 1024, isPhone: false), .fullWidth)
    }
}
