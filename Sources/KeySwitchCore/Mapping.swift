import Foundation

public struct KeyMapping: Codable, Equatable {
    public let source: UInt64
    public let destination: UInt64

    public init(_ source: UInt64, _ destination: UInt64) {
        self.source = source
        self.destination = destination
    }

    private enum CodingKeys: String, CodingKey {
        case source = "HIDKeyboardModifierMappingSrc"
        case destination = "HIDKeyboardModifierMappingDst"
    }
}

public enum MappingError: LocalizedError {
    case invalidBaseline, noSides, pendingRecovery, changedExternally, verificationFailed, noBootIdentity
    public var errorDescription: String? {
        switch self {
        case .invalidBaseline: return "Existing mapping contains duplicate source keys."
        case .noSides: return "Enable at least one side of the keyboard."
        case .pendingRecovery: return "Restore the existing mapping before applying another profile."
        case .changedExternally: return "Mapping changed outside KeySwitch. Recovery stopped to protect your settings."
        case .verificationFailed: return "System mapping read-back did not match the requested mapping."
        case .noBootIdentity: return "Cannot identify this boot session safely."
        }
    }
}

public enum AppleProfile {
    public static let leftOption: UInt64 = 0x7000000E2
    public static let leftCommand: UInt64 = 0x7000000E3
    public static let rightOption: UInt64 = 0x7000000E6
    public static let rightCommand: UInt64 = 0x7000000E7

    public static func make(from baseline: [KeyMapping], left: Bool, right: Bool) throws -> [KeyMapping] {
        guard left || right else { throw MappingError.noSides }
        guard Set(baseline.map(\.source)).count == baseline.count else { throw MappingError.invalidBaseline }
        var replacements: [KeyMapping] = []
        if left {
            replacements += [KeyMapping(leftOption, leftCommand), KeyMapping(leftCommand, leftOption)]
        }
        if right {
            replacements += [KeyMapping(rightOption, rightCommand), KeyMapping(rightCommand, rightOption)]
        }
        let sources = Set(replacements.map(\.source))
        return baseline.filter { !sources.contains($0.source) } + replacements
    }

    public static func equivalent(_ a: [KeyMapping], _ b: [KeyMapping]) -> Bool {
        func sorted(_ values: [KeyMapping]) -> [KeyMapping] {
            values.sorted {
                $0.source == $1.source ? $0.destination < $1.destination : $0.source < $1.source
            }
        }
        return sorted(a) == sorted(b)
    }
}
