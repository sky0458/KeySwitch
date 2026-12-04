import Foundation

/// Quartz virtual key codes and NX device-dependent modifier masks.
public enum Modifier: String, Codable, CaseIterable, Identifiable {
    case control, option, command
    public var id: String { rawValue }
    public var title: String {
        switch self { case .control: return "Control"; case .option: return "Option"; case .command: return "Command" }
    }
    public var left: UInt16 {
        switch self { case .control: return 59; case .option: return 58; case .command: return 55 }
    }
    public var right: UInt16 {
        switch self { case .control: return 62; case .option: return 61; case .command: return 54 }
    }
    public var aggregate: UInt64 {
        switch self { case .control: return 0x40000; case .option: return 0x80000; case .command: return 0x100000 }
    }
    public var leftFlag: UInt64 {
        switch self { case .control: return 0x1; case .option: return 0x20; case .command: return 0x8 }
    }
    public var rightFlag: UInt64 {
        switch self { case .control: return 0x2000; case .option: return 0x40; case .command: return 0x10 }
    }
    public var allFlags: UInt64 { aggregate | leftFlag | rightFlag }
    public static func containing(_ code: UInt16) -> Modifier? {
        allCases.first { $0.left == code || $0.right == code }
    }
}

public struct ModifierMapping: Codable, Equatable, Identifiable {
    public let control: Modifier
    public let option: Modifier
    public let command: Modifier
    public init?(control: Modifier, option: Modifier, command: Modifier) {
        guard Set([control, option, command]).count == 3 else { return nil }
        self.control = control; self.option = option; self.command = command
    }
    private enum CodingKeys: String, CodingKey { case control, option, command }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let value = Self(control: try c.decode(Modifier.self, forKey: .control),
            option: try c.decode(Modifier.self, forKey: .option),
            command: try c.decode(Modifier.self, forKey: .command)) else {
            throw DecodingError.dataCorruptedError(forKey: .control, in: c, debugDescription: "Mapping must be a permutation")
        }
        self = value
    }
    public static let identity = Self(control: .control, option: .option, command: .command)!
    public static let apple = Self(control: .control, option: .command, command: .option)!
    public static let windowsShortcuts = Self(control: .command, option: .option, command: .control)!
    public static let choices: [Self] = Modifier.allCases.flatMap { a in
        Modifier.allCases.flatMap { b in Modifier.allCases.compactMap { c in Self(control: a, option: b, command: c) } }
    }
    public var id: String { "\(control.rawValue)-\(option.rawValue)-\(command.rawValue)" }
    public var title: String {
        if self == .apple { return "Apple 布局：Option ↔ Command" }
        if self == .identity { return "原样传递" }
        if self == .windowsShortcuts { return "Windows 习惯：Control ↔ Command" }
        return "Ctrl → \(control.title), Option → \(option.title), Cmd → \(command.title)"
    }
    public func target(_ modifier: Modifier) -> Modifier {
        switch modifier { case .control: return control; case .option: return option; case .command: return command }
    }
    public func keyCode(_ code: UInt16) -> UInt16 {
        guard let source = Modifier.containing(code) else { return code }
        let destination = target(source)
        return source.left == code ? destination.left : destination.right
    }
    public func flags(_ flags: UInt64) -> UInt64 {
        let mappedMask = Modifier.allCases.reduce(UInt64(0)) { $0 | $1.allFlags }
        var result = flags & ~mappedMask
        // Read exclusively from the original bits: a swap is never applied twice.
        for source in Modifier.allCases {
            let destination = target(source)
            if flags & source.aggregate != 0 { result |= destination.aggregate }
            if flags & source.leftFlag != 0 { result |= destination.leftFlag }
            if flags & source.rightFlag != 0 { result |= destination.rightFlag }
        }
        return result
    }
}

public enum EventKind: Equatable { case down, up, modifier, pointer }
public struct InputEvent: Equatable {
    public var kind: EventKind
    public var code: UInt16
    public var flags: UInt64
    public init(kind: EventKind, code: UInt16 = 0, flags: UInt64) {
        self.kind = kind; self.code = code; self.flags = flags
    }
}
public struct EventTransformer {
    public var mapping: ModifierMapping
    public init(mapping: ModifierMapping) { self.mapping = mapping }
    public func transform(_ input: InputEvent) -> InputEvent {
        var output = input
        output.flags = mapping.flags(input.flags)
        if input.kind != .pointer { output.code = mapping.keyCode(input.code) }
        return output
    }
}
