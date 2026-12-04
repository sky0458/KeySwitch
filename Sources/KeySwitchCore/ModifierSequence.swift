import Foundation

/// Tracks explicit modifier edges separately from per-event flag snapshots.
/// A Tab key-up must never release an explicitly held Command.
public struct ModifierSequence {
    public let mapping: ModifierMapping
    private var explicit = Set<UInt16>()
    private var emitted = Set<UInt16>()
    private var lastOtherFlags: UInt64 = 0
    private static let mask = Modifier.allCases.reduce(UInt64(0)) { $0 | $1.allFlags }
    public init(mapping: ModifierMapping) { self.mapping = mapping }

    public var hasHeldModifiers: Bool { !explicit.isEmpty || !emitted.isEmpty }

    private func flags(for codes: Set<UInt16>, other: UInt64) -> UInt64 {
        var result = other & ~Self.mask
        for code in codes {
            guard let m = Modifier.containing(code) else { continue }
            result |= m.aggregate | (code == m.left ? m.leftFlag : m.rightFlag)
        }
        return result
    }

    private func snapshot(_ flags: UInt64, _ m: Modifier) -> Set<UInt16> {
        var result = Set<UInt16>()
        if flags & m.leftFlag != 0 { result.insert(m.left) }
        if flags & m.rightFlag != 0 { result.insert(m.right) }
        if result.isEmpty && flags & m.aggregate != 0 { result.insert(m.left) }
        return result
    }

    /// Output includes explicit flagsChanged edges followed by the original
    /// non-modifier event, if any. No ordinary key codes are retained.
    public mutating func process(_ input: InputEvent) -> [InputEvent] {
        lastOtherFlags = input.flags & ~Self.mask
        let source = input.kind == .pointer ? nil : Modifier.containing(input.code)
        if let m = source {
            switch input.kind {
            case .down: explicit.insert(input.code)
            case .up: explicit.remove(input.code)
            case .modifier:
                let sides = input.flags & (m.leftFlag | m.rightFlag)
                if sides != 0 {
                    explicit.remove(m.left); explicit.remove(m.right)
                    if sides & m.leftFlag != 0 { explicit.insert(m.left) }
                    if sides & m.rightFlag != 0 { explicit.insert(m.right) }
                } else if input.flags & m.aggregate == 0 {
                    explicit.remove(m.left); explicit.remove(m.right)
                } else if explicit.contains(input.code) {
                    // Aggregate-only event for one side released while another remains.
                    if explicit.contains(input.code == m.left ? m.right : m.left) { explicit.remove(input.code) }
                } else {
                    explicit.insert(input.code)
                }
            case .pointer: break
            }
        }

        var wanted = explicit
        for m in Modifier.allCases {
            // An explicit edge owns its family until an actual release.
            if explicit.contains(m.left) || explicit.contains(m.right) || source == m { continue }
            // Flag-only injection is supported, but an absent flag only releases
            // a modifier inferred from flags, never an explicitly held one.
            wanted.formUnion(snapshot(input.flags, m))
        }
        let target = Set(wanted.map { mapping.keyCode($0) })
        var output = reconcile(target, other: lastOtherFlags)
        if source == nil {
            var event = input
            event.flags = flags(for: emitted, other: lastOtherFlags)
            output.append(event)
        }
        return output
    }

    private mutating func reconcile(_ target: Set<UInt16>, other: UInt64) -> [InputEvent] {
        var result: [InputEvent] = []
        for code in emitted.subtracting(target).sorted() {
            emitted.remove(code)
            result.append(InputEvent(kind: .modifier, code: code, flags: flags(for: emitted, other: other)))
        }
        for code in target.subtracting(emitted).sorted() {
            emitted.insert(code)
            result.append(InputEvent(kind: .modifier, code: code, flags: flags(for: emitted, other: other)))
        }
        return result
    }

    public mutating func releaseAll() -> [InputEvent] {
        explicit.removeAll()
        return reconcile([], other: lastOtherFlags)
    }
}
