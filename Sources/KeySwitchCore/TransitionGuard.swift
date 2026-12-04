import Foundation

/// Memory-only bookkeeping. No input history, timestamps, text or file writes.
public struct TransitionGuard {
    private var held = Set<UInt16>()
    private var lastFlags: UInt64 = 0
    // Shift and Fn are not remapped, but mode changes during a chord are avoided.
    public static let momentaryMask: UInt64 = 0x20000 | 0x40000 | 0x80000 | 0x100000 | 0x800000
    public init() {}
    public mutating func observe(_ input: InputEvent) {
        lastFlags = input.flags
        switch input.kind {
        case .down: if Modifier.containing(input.code) == nil { held.insert(input.code) }
        case .up: held.remove(input.code)
        case .modifier, .pointer: break
        }
    }
    public func canChange(systemFlags: UInt64) -> Bool {
        held.isEmpty && (lastFlags | systemFlags) & Self.momentaryMask == 0
    }
    public mutating func reset() { held.removeAll(); lastFlags = 0 }
}
