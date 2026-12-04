import XCTest
@testable import KeySwitchCore

final class TransitionTests: XCTestCase {
    func testWaitUntilModifierReleasedEvenIfOrdinaryKeyUpMissing() {
        var g = TransitionGuard()
        g.observe(InputEvent(kind: .down, code: 8, flags: 0x80000))
        XCTAssertFalse(g.canChange(systemFlags: 0))
        g.observe(InputEvent(kind: .modifier, code: 58, flags: 0))
        XCTAssertTrue(g.canChange(systemFlags: 0))
        g.observe(InputEvent(kind: .up, code: 8, flags: 0))
        XCTAssertTrue(g.canChange(systemFlags: 0))
    }
    func testRepeatAndRelease() {
        var g = TransitionGuard()
        for _ in 0..<10 { g.observe(InputEvent(kind: .down, code: 3, flags: 0)) }
        g.observe(InputEvent(kind: .up, code: 3, flags: 0))
        XCTAssertTrue(g.canChange(systemFlags: 0))
    }
    func testSystemFlagsAndReset() {
        var g = TransitionGuard()
        XCTAssertTrue(g.canChange(systemFlags: 0x20000))
        XCTAssertFalse(g.canChange(systemFlags: 0x80000))
        g.observe(InputEvent(kind: .modifier, code: 55, flags: 0x100000))
        XCTAssertFalse(g.canChange(systemFlags: 0))
        g.reset()
        XCTAssertTrue(g.canChange(systemFlags: 0))
        g.observe(InputEvent(kind: .pointer, flags: 0x100000))
        XCTAssertFalse(g.canChange(systemFlags: 0))
    }
    func testModifierKeyDownNotTrackedAsOrdinaryKey() {
        var g = TransitionGuard()
        g.observe(InputEvent(kind: .down, code: 58, flags: 0x80000))
        g.observe(InputEvent(kind: .modifier, code: 58, flags: 0))
        XCTAssertTrue(g.canChange(systemFlags: 0))
    }
    func testMissingOrdinaryReleaseAndShiftHotkey() {
        var g = TransitionGuard()
        g.observe(InputEvent(kind: .down, code: 111, flags: 0x20000))
        XCTAssertTrue(g.canChange(systemFlags: 0x20000))
        g.observe(InputEvent(kind: .down, code: 8, flags: 0))
        XCTAssertTrue(g.canChange(systemFlags: 0))
        g.observe(InputEvent(kind: .pointer, flags: 0x80000))
        XCTAssertFalse(g.canChange(systemFlags: 0))
        g.observe(InputEvent(kind: .pointer, flags: 0))
        XCTAssertTrue(g.canChange(systemFlags: 0))
    }
    func testHotkeyChoices() {
        XCTAssertEqual(Shortcut.defaultToggle.label, "⇧F12")
        XCTAssertEqual(Shortcut.defaultStop.label, "⇧F11")
        XCTAssertNil(Shortcut(code: 0))
        let c = Shortcut(code: 111, control: true)!
        XCTAssertEqual(c.carbonModifiers, 4608)
        XCTAssertTrue(c.compatible(with: .apple))
        XCTAssertFalse(c.compatible(with: .windowsShortcuts))
        XCTAssertTrue(Shortcut.defaultToggle.compatible(with: .windowsShortcuts))
        XCTAssertTrue(c.valid)
    }
}
