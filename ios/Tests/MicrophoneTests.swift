import XCTest
@testable import Oakenkey

@MainActor
final class MicrophoneTests: XCTestCase {
    func testChoiceIsRememberedAndShownWhileAway() {
        let store = ModelStore.shared, before = store.microphone
        defer { store.microphone = before }
        let headset = Microphone(id: "test-headset", name: "Headset", isBuiltIn: false)
        store.microphone = headset
        store.reloadSettings()
        XCTAssertEqual(store.microphone, headset)
        XCTAssertTrue(Microphones.shared.choices(including: headset).contains(headset))
        XCTAssertFalse(Microphones.shared.isConnected(headset))
        store.microphone = nil
        store.reloadSettings()
        XCTAssertNil(store.microphone)
    }

    func testListsTheBuiltInMicrophone() async throws {
        Microphones.shared.refresh()
        for _ in 0..<30 where Microphones.shared.available.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        print("MICS", Microphones.shared.available)
        XCTAssertFalse(Microphones.shared.available.isEmpty)
    }
}
