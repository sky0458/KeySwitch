import Foundation

public struct Shortcut: Codable, Equatable {
    public let code: UInt32
    public let control: Bool
    public init?(code: UInt32, control: Bool = false) {
        guard Self.functionKeys.contains(code) else { return nil }
        self.code = code; self.control = control
    }
    public static let functionKeys: [UInt32] = [122,120,99,118,96,97,98,100,101,109,103,111]
    public static let defaultToggle = Shortcut(code: 111)!
    public static let defaultStop = Shortcut(code: 103)!
    public var valid: Bool { Self.functionKeys.contains(code) }
    public var label: String { (control ? "⌃" : "") + "⇧F\((Self.functionKeys.firstIndex(of: code) ?? 0) + 1)" }
    public var carbonModifiers: UInt32 { 512 | (control ? 4096 : 0) }
    public func compatible(with mapping: ModifierMapping) -> Bool { !control || mapping.control == .control }
}
