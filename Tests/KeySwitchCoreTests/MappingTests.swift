import XCTest
@testable import KeySwitchCore

final class MappingTests: XCTestCase {
    func testAppleProfileSwapsBothSidesWithoutChangingOtherKeys() throws {
        let unrelated = KeyMapping(0x700000039, 0x700000029)
        let original = [unrelated, KeyMapping(AppleProfile.leftOption, 0x7000000E0)]
        let result = try AppleProfile.make(from: original, left: true, right: true)
        XCTAssertEqual(result.count, 5)
        XCTAssertTrue(result.contains(unrelated))
        XCTAssertTrue(result.contains(KeyMapping(AppleProfile.leftOption, AppleProfile.leftCommand)))
        XCTAssertTrue(result.contains(KeyMapping(AppleProfile.leftCommand, AppleProfile.leftOption)))
        XCTAssertTrue(result.contains(KeyMapping(AppleProfile.rightOption, AppleProfile.rightCommand)))
        XCTAssertTrue(result.contains(KeyMapping(AppleProfile.rightCommand, AppleProfile.rightOption)))
    }

    func testLeftOnlyAndRightOnlyPreserveOtherSide() throws {
        let right = KeyMapping(AppleProfile.rightOption, 42)
        let left = KeyMapping(AppleProfile.leftOption, 43)
        XCTAssertTrue(try AppleProfile.make(from: [right], left: true, right: false).contains(right))
        XCTAssertTrue(try AppleProfile.make(from: [left], left: false, right: true).contains(left))
    }

    func testInvalidProfile() {
        XCTAssertThrowsError(try AppleProfile.make(from: [], left: false, right: false))
        XCTAssertThrowsError(try AppleProfile.make(from: [KeyMapping(1, 2), KeyMapping(1, 3)], left: true, right: false))
    }

    func testEquivalentIgnoresOrderingNotValues() {
        let a = KeyMapping(1, 2), b = KeyMapping(3, 4)
        XCTAssertTrue(AppleProfile.equivalent([a, b], [b, a]))
        XCTAssertFalse(AppleProfile.equivalent([a], [b]))
    }

    func testHIDWireFormat() throws {
        let data = try JSONEncoder().encode([KeyMapping(1, 2)])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Int]])
        XCTAssertEqual(object, [["HIDKeyboardModifierMappingSrc": 1, "HIDKeyboardModifierMappingDst": 2]])
    }
}
