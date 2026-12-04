import XCTest
@testable import KeySwitchCore

final class ModifierSequenceTests: XCTestCase {
    func testHeldCommandRepeatedTabAndRelease() {
        var s = ModifierSequence(mapping: .apple)
        XCTAssertEqual(s.process(.init(kind: .modifier, code: 58, flags: 0x80020)), [.init(kind: .modifier, code: 55, flags: 0x100008)])
        for _ in 0..<5 {
            XCTAssertEqual(s.process(.init(kind: .down, code: 48, flags: 0)), [.init(kind: .down, code: 48, flags: 0x100008)])
            XCTAssertEqual(s.process(.init(kind: .up, code: 48, flags: 0)), [.init(kind: .up, code: 48, flags: 0x100008)])
        }
        XCTAssertEqual(s.process(.init(kind: .modifier, code: 58, flags: 0)), [.init(kind: .modifier, code: 55, flags: 0)])
        XCTAssertFalse(s.hasHeldModifiers)
    }
    func testFlagOnlyInjectionHasBalancedEdges() {
        var s = ModifierSequence(mapping: .apple)
        XCTAssertEqual(s.process(.init(kind: .down, code: 48, flags: 0x80000)), [
            .init(kind: .modifier, code: 55, flags: 0x100008),
            .init(kind: .down, code: 48, flags: 0x100008)])
        XCTAssertEqual(s.process(.init(kind: .up, code: 48, flags: 0x80000)), [.init(kind: .up, code: 48, flags: 0x100008)])
        XCTAssertEqual(s.process(.init(kind: .up, code: 48, flags: 0)), [
            .init(kind: .modifier, code: 55, flags: 0), .init(kind: .up, code: 48, flags: 0)])
    }
    func testBothSidesReleaseIndependently() {
        var s = ModifierSequence(mapping: .apple)
        _ = s.process(.init(kind: .modifier, code: 58, flags: 0x80020))
        XCTAssertEqual(s.process(.init(kind: .modifier, code: 61, flags: 0x80060)), [.init(kind: .modifier, code: 54, flags: 0x100018)])
        XCTAssertEqual(s.process(.init(kind: .modifier, code: 58, flags: 0x80040)), [.init(kind: .modifier, code: 55, flags: 0x100010)])
        XCTAssertEqual(s.process(.init(kind: .modifier, code: 61, flags: 0)), [.init(kind: .modifier, code: 54, flags: 0)])
    }
    func testExplicitDownUpAndEmergencyRelease() {
        var s = ModifierSequence(mapping: .apple)
        _ = s.process(.init(kind: .down, code: 61, flags: 0))
        XCTAssertEqual(s.process(.init(kind: .down, code: 48, flags: 0x20000)), [.init(kind: .down, code: 48, flags: 0x120010)])
        XCTAssertEqual(s.releaseAll(), [.init(kind: .modifier, code: 54, flags: 0x20000)])
        XCTAssertTrue(s.releaseAll().isEmpty)
        XCTAssertFalse(s.hasHeldModifiers)
        _ = s.process(.init(kind: .down, code: 58, flags: 0))
        XCTAssertEqual(s.process(.init(kind: .up, code: 58, flags: 0)), [.init(kind: .modifier, code: 55, flags: 0)])
    }
    func testOrdinaryShortcutAndPointer() {
        var s = ModifierSequence(mapping: .apple)
        _ = s.process(.init(kind: .modifier, code: 58, flags: 0x80020))
        XCTAssertEqual(s.process(.init(kind: .down, code: 8, flags: 0x80020)), [.init(kind: .down, code: 8, flags: 0x100008)])
        XCTAssertEqual(s.process(.init(kind: .pointer, flags: 0)), [.init(kind: .pointer, flags: 0x100008)])
        XCTAssertEqual(s.process(.init(kind: .modifier, code: 58, flags: 0)), [.init(kind: .modifier, code: 55, flags: 0)])
    }
    func testAggregateOnlyTwoSides() {
        var s = ModifierSequence(mapping: .apple)
        _ = s.process(.init(kind: .modifier, code: 58, flags: 0x80000))
        _ = s.process(.init(kind: .modifier, code: 61, flags: 0x80000))
        XCTAssertEqual(s.process(.init(kind: .modifier, code: 58, flags: 0x80000)), [.init(kind: .modifier, code: 55, flags: 0x100010)])
        XCTAssertEqual(s.process(.init(kind: .modifier, code: 61, flags: 0)), [.init(kind: .modifier, code: 54, flags: 0)])
    }
}
