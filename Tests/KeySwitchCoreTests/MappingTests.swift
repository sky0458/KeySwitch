import XCTest
@testable import KeySwitchCore

final class MappingTests: XCTestCase {
    func testAppleLeftAndRight() {
        let m = ModifierMapping.apple
        XCTAssertEqual(m.keyCode(55), 58); XCTAssertEqual(m.keyCode(58), 55)
        XCTAssertEqual(m.keyCode(54), 61); XCTAssertEqual(m.keyCode(61), 54)
        XCTAssertEqual(m.keyCode(59), 59); XCTAssertEqual(m.keyCode(62), 62)
    }
    func testGenericOnlyRemoteFlags() {
        let m = ModifierMapping.apple
        XCTAssertEqual(m.flags(0x80000), 0x100000)
        XCTAssertEqual(m.flags(0x100000), 0x80000)
        XCTAssertEqual(m.flags(0), 0)
    }
    func testDeviceDependentFlags() {
        let m = ModifierMapping.apple
        XCTAssertEqual(m.flags(0x80000 | 0x20), 0x100000 | 0x8)
        XCTAssertEqual(m.flags(0x100000 | 0x10), 0x80000 | 0x40)
        XCTAssertEqual(m.flags(0x80000 | 0x20 | 0x40), 0x100000 | 0x8 | 0x10)
    }
    func testBothHeldAndUnrelatedFlags() {
        let m = ModifierMapping.apple
        let flags: UInt64 = 0x80000 | 0x100000 | 0x20000 | 0x40000 | 0x10000 | 0x20 | 0x10 | 0x1 | 0x4
        XCTAssertEqual(m.flags(flags), 0x80000 | 0x100000 | 0x20000 | 0x40000 | 0x10000 | 0x8 | 0x40 | 0x1 | 0x4)
        XCTAssertEqual(m.flags(m.flags(flags)), flags)
    }
    func testDownRepeatUpAndModifierRelease() {
        let t = EventTransformer(mapping: .apple)
        let pressed = InputEvent(kind: .modifier, code: 58, flags: 0x80020)
        let released = InputEvent(kind: .modifier, code: 58, flags: 0)
        XCTAssertEqual(t.transform(pressed), InputEvent(kind: .modifier, code: 55, flags: 0x100008))
        XCTAssertEqual(t.transform(released), InputEvent(kind: .modifier, code: 55, flags: 0))
        for kind in [EventKind.down, .down, .up] {
            XCTAssertEqual(t.transform(InputEvent(kind: kind, code: 8, flags: 0x80000)),
                           InputEvent(kind: kind, code: 8, flags: 0x100000))
        }
    }
    func testPointerFlagsAndControlCommand() {
        let t = EventTransformer(mapping: .windowsShortcuts)
        XCTAssertEqual(t.transform(InputEvent(kind: .pointer, code: 0, flags: 0x40001)).flags, 0x100008)
        XCTAssertEqual(t.transform(InputEvent(kind: .down, code: 62, flags: 0x42000)).code, 54)
        XCTAssertEqual(t.transform(InputEvent(kind: .up, code: 62, flags: 0)).code, 54)
    }
    func testPermutationsAndDecoding() throws {
        XCTAssertEqual(ModifierMapping.choices.count, 6)
        XCTAssertNil(ModifierMapping(control: .control, option: .control, command: .command))
        for mapping in ModifierMapping.choices {
            XCTAssertEqual(Set([mapping.keyCode(55), mapping.keyCode(58), mapping.keyCode(59)]).count, 3)
            XCTAssertEqual(try JSONDecoder().decode(ModifierMapping.self, from: JSONEncoder().encode(mapping)), mapping)
        }
        XCTAssertThrowsError(try JSONDecoder().decode(ModifierMapping.self, from: Data(#"{"control":"control","option":"control","command":"command"}"#.utf8)))
    }
    func testIdentityAndUnrelatedKey() {
        let t = EventTransformer(mapping: .identity)
        let e = InputEvent(kind: .down, code: 0, flags: UInt64.max)
        XCTAssertEqual(t.transform(e), e)
        XCTAssertEqual(ModifierMapping.apple.keyCode(56), 56)
    }
    func testSideFlagsWithoutAggregate() {
        XCTAssertEqual(ModifierMapping.apple.flags(0x20), 0x8)
        XCTAssertEqual(ModifierMapping.windowsShortcuts.flags(0x2000), 0x10)
    }
}
