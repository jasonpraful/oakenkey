import XCTest
@testable import Oakenkey

/// Widths measured on the iPhone 18 Pro and iPhone Duo simulators.
final class KeyboardPlacementTests: XCTestCase {
    func testOrdinaryPhoneIsFullWidth() {
        XCTAssertEqual(KeyboardPlacement(keyboardWidth: 402, screenWidth: 402, isPhone: true, needsGlobe: false), .fullWidth)
    }

    func testClosedDuoHasSystemButtonsOverTheCorners() {
        XCTAssertEqual(KeyboardPlacement(keyboardWidth: 438.67, screenWidth: 466, isPhone: true, needsGlobe: false), .panelUnderSystemButtons)
    }

    func testOpenDuoHasSystemButtonsBeside() {
        XCTAssertEqual(KeyboardPlacement(keyboardWidth: 801, screenWidth: 951, isPhone: true, needsGlobe: false), .panel)
    }

    func testFloatingIPadKeyboardKeepsItsOwnBackground() {
        XCTAssertEqual(KeyboardPlacement(keyboardWidth: 320, screenWidth: 1024, isPhone: false, needsGlobe: false), .fullWidth)
    }

    /// The iPhone Duo on the desk draws no buttons of its own, unlike the simulator.
    func testCornersAreFreeWhenTheKeyboardHasToBringTheGlobe() {
        XCTAssertEqual(KeyboardPlacement(keyboardWidth: 447, screenWidth: 461, isPhone: true, needsGlobe: true), .panel)
        XCTAssertEqual(KeyboardPlacement(keyboardWidth: 447, screenWidth: 461, isPhone: true, needsGlobe: false), .panelUnderSystemButtons)
    }
}
