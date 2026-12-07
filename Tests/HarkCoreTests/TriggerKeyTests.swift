import XCTest
@testable import HarkCore

final class TriggerKeyTests: XCTestCase {
    private func roundTrip(_ key: TriggerKey) throws -> TriggerKey {
        var s = HarkSettings()
        s.triggerKey = key
        let data = try JSONEncoder().encode(s)
        return try JSONDecoder().decode(HarkSettings.self, from: data).triggerKey
    }

    func testPresetsSaveAsTheirOldStrings() throws {
        for preset in TriggerKey.presets {
            let json = String(data: try JSONEncoder().encode(preset), encoding: .utf8)
            XCTAssertEqual(json, "\"\(preset.id)\"")
            XCTAssertEqual(try roundTrip(preset), preset)
        }
        let old = #"{"triggerKey":"rightCommand"}"#.data(using: .utf8)!
        XCTAssertEqual(try JSONDecoder().decode(HarkSettings.self, from: old).triggerKey, .rightCommand)
    }

    func testCustomKeyRoundTrips() throws {
        let f13 = TriggerKey(keyCode: 105)
        XCTAssertEqual(f13, .custom(CustomKey(keyCode: 105, character: nil)))
        XCTAssertEqual(try roundTrip(f13), f13)
        let section = TriggerKey(keyCode: 10, character: "§")
        XCTAssertEqual(try roundTrip(section), section)
    }

    func testUnknownValueFallsBackToDefault() throws {
        let json = #"{"triggerKey":"leftPinky"}"#.data(using: .utf8)!
        XCTAssertEqual(try JSONDecoder().decode(HarkSettings.self, from: json).triggerKey, .fn)
    }

    func testAPresetKeyCodeIsThePreset() throws {
        XCTAssertEqual(TriggerKey(keyCode: 61), .rightOption)
        XCTAssertEqual(TriggerKey(keyCode: 63), .fn)
        XCTAssertFalse(TriggerKey(keyCode: 61).isCustom)
        // Also when it was saved as a custom key (hand-edited settings).
        let json = #"{"triggerKey":{"custom":{"keyCode":63}}}"#.data(using: .utf8)!
        XCTAssertEqual(try JSONDecoder().decode(HarkSettings.self, from: json).triggerKey, .fn)
    }

    func testNamesAndKinds() {
        XCTAssertEqual(KeyNames.name(for: 55), "Left Command")
        XCTAssertEqual(KeyNames.keycap(for: 55), "left ⌘")
        XCTAssertEqual(KeyNames.compactKeycap(for: 55), "⌘")
        XCTAssertTrue(TriggerKey(keyCode: 55).isModifier)
        XCTAssertEqual(KeyNames.keycap(for: TriggerKey.rightOption.keyCode), "right ⌥")

        XCTAssertEqual(KeyNames.name(for: 105), "F13")
        XCTAssertEqual(KeyNames.keycap(for: 82), "keypad 0")
        XCTAssertNil(KeyNames.compactKeycap(for: 105))
        XCTAssertFalse(TriggerKey(keyCode: 105).isModifier)

        // Shift and Caps Lock can't be the dictation key: not modifiers it can be held on.
        for code in KeyNames.shiftKeys.union([KeyNames.capsLock]) {
            XCTAssertFalse(KeyNames.isModifier(code))
        }
    }

    func testARecordedCharacterIsStoredAsShown() {
        XCTAssertNil(KeyNames.name(for: 0))
        XCTAssertEqual(TriggerKey(keyCode: 0, character: "a").character, "A")
        XCTAssertEqual(TriggerKey(keyCode: 50, character: " ").character, "?")
        XCTAssertNil(TriggerKey.fn.character)
    }
}
