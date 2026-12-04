import Foundation

public struct Profile: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var rules: [KeyMapping]
    public init(id: UUID = UUID(), name: String, rules: [KeyMapping]) {
        self.id = id; self.name = name; self.rules = rules
    }
    public static let appleID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    public static let allowedKeys = Set((0xE0...0xE7).map { UInt64(0x700000000) + UInt64($0) } + [0x700000039, 0x700000029])
    public static func apple(left: Bool = true, right: Bool = true) -> Profile {
        Profile(id: appleID, name: "Apple", rules: (try? AppleProfile.make(from: [], left: left, right: right)) ?? [])
    }
    public func plan(from original: [KeyMapping]) throws -> [KeyMapping] {
        guard !rules.isEmpty, rules.allSatisfy({ Self.allowedKeys.contains($0.source) && Self.allowedKeys.contains($0.destination) }),
              Set(rules.map(\.source)).count == rules.count,
              Set(original.map(\.source)).count == original.count else { throw MappingError.invalidBaseline }
        let sources = Set(rules.map(\.source))
        return original.filter { !sources.contains($0.source) } + rules.filter { $0.source != $0.destination }
    }
}

public struct SavedDevice: Codable, Equatable, Identifiable {
    public var id: UUID
    public var identity: DeviceIdentity
    public var profileID: UUID
    public var autoReconnect: Bool
    public var lastActive: Bool
    public init(id: UUID = UUID(), identity: DeviceIdentity, profileID: UUID = Profile.appleID,
                autoReconnect: Bool = false, lastActive: Bool = false) {
        self.id = id; self.identity = identity; self.profileID = profileID
        self.autoReconnect = autoReconnect; self.lastActive = lastActive
    }
}

public struct Shortcut: Codable, Equatable {
    public var code: UInt32
    public var modifiers: UInt32
    public var label: String
    public init(code: UInt32, modifiers: UInt32, label: String) {
        self.code = code; self.modifiers = modifiers; self.label = label
    }
    // Carbon controlKey (4096) and shiftKey (512); no remapped Cmd/Option.
    public var valid: Bool { code <= 127 && modifiers & 4096 != 0 && modifiers & ~UInt32(4608) == 0 && !label.isEmpty && label.count <= 40 }
}

public struct Configuration: Codable, Equatable {
    public var version = 2
    public var profiles: [Profile] = [Profile.apple()]
    public var devices: [SavedDevice] = []
    public var target: UUID?
    public var toggleShortcut: Shortcut? = Shortcut(code: 111, modifiers: 4608, label: "⌃⇧F12")
    public var restoreShortcut: Shortcut? = Shortcut(code: 103, modifiers: 4608, label: "⌃⇧F11")
    public var restoreOnLaunch = false
    public var debugLogging = false

    public init() {}
    public func validated() throws -> Configuration {
        guard version == 2, profiles.count <= 100, devices.count <= 200,
              Set(profiles.map(\.id)).count == profiles.count, Set(devices.map(\.id)).count == devices.count,
              profiles.contains(where: { $0.id == Profile.appleID }),
              profiles.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 80 }),
              devices.allSatisfy({ d in profiles.contains(where: { $0.id == d.profileID }) }),
              target == nil || devices.contains(where: { $0.id == target }),
              toggleShortcut?.valid != false, restoreShortcut?.valid != false else { throw ConfigurationError.invalid }
        if let a = toggleShortcut, let b = restoreShortcut, a.code == b.code && a.modifiers == b.modifiers { throw ConfigurationError.invalid }
        for p in profiles { _ = try p.plan(from: []) }
        return self
    }
    public func safeImport() throws -> Configuration {
        var copy = try validated()
        copy.restoreOnLaunch = false
        copy.target = nil
        for i in copy.devices.indices {
            copy.devices[i].autoReconnect = false
            copy.devices[i].lastActive = false
        }
        return copy
    }
}

public enum ConfigurationError: LocalizedError {
    case invalid
    public var errorDescription: String? { "配置格式、版本、映射规则或快捷键冲突无效。" }
}

public final class ConfigurationStore {
    private let url: URL
    public init(url: URL) { self.url = url }
    public func load() throws -> Configuration? {
        do { return try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: url)).validated() }
        catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoSuchFileError { return nil }
    }
    public func save(_ config: Configuration) throws {
        let validated = try config.validated()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(validated).write(to: url, options: .atomic)
    }
}
