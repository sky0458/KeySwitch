import Foundation

/// Only modifiers change across modes. Ordinary keys are never tracked: remote
/// clients or global shortcuts may consume keyUp, leaving an unbounded stale set.
public struct TransitionGuard {
    private var lastFlags: UInt64 = 0
    public static let momentaryMask: UInt64 = 0x20000 | 0x40000 | 0x80000 | 0x100000 | 0x800000
    public static let remappedMask: UInt64 = 0x40000 | 0x80000 | 0x100000
    public init() {}
    public mutating func observe(_ input: InputEvent) { lastFlags = input.flags }
    public func canChange(systemFlags: UInt64) -> Bool {
        // Shift/Fn are unchanged by every supported mapping, including hotkeys.
        (lastFlags | systemFlags) & Self.remappedMask == 0
    }
    public mutating func reset() { lastFlags = 0 }
}
