import Foundation

/// One durable transaction per HID service, so failures are isolated.
public final class MultiRecovery {
    private let directory: URL
    private let legacy: FileRecoveryStore
    private let backend: MappingBackend
    private let boot: () -> String?
    public init(directory: URL, legacy: URL, backend: MappingBackend, boot: @escaping () -> String?) {
        self.directory = directory; self.legacy = FileRecoveryStore(url: legacy)
        self.backend = backend; self.boot = boot
    }

    private func store(_ device: UInt64) -> FileRecoveryStore {
        FileRecoveryStore(url: directory.appendingPathComponent("\(device).json"))
    }

    public func migrate() throws {
        guard let old = try legacy.load() else { return }
        let target = store(old.device)
        if let existing = try target.load() {
            guard existing == old else { throw MappingError.pendingRecovery }
        } else { try target.save(old) }
        try legacy.clear()
    }

    public func ids() throws -> [UInt64] {
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            return try urls.filter { $0.pathExtension == "json" }.map {
                guard let id = UInt64($0.deletingPathExtension().lastPathComponent) else { throw ConfigurationError.invalid }
                return id
            }.sorted()
        } catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoSuchFileError { return [] }
    }

    public func record(_ id: UInt64) throws -> RecoveryRecord? {
        let value = try store(id).load()
        if let value, value.device != id { throw ConfigurationError.invalid }
        return value
    }

    private func bootID() throws -> String {
        guard let value = boot(), !value.isEmpty else { throw MappingError.noBootIdentity }
        return value
    }

    public func apply(_ profile: Profile, to device: UInt64) throws {
        let boot = try bootID()
        // Restore previous profile first. Each write is independently journaled.
        if try record(device) != nil { try restore(device) }
        let original = try backend.read(device: device)
        let applied = try profile.plan(from: original)
        guard !AppleProfile.equivalent(original, applied) else { return }
        let journal = store(device)
        try journal.save(RecoveryRecord(bootID: boot, device: device, original: original, applied: applied))
        guard try AppleProfile.equivalent(backend.read(device: device), original) else {
            try journal.clear(); throw MappingError.changedExternally
        }
        try backend.write(device: device, mapping: applied)
        guard try AppleProfile.equivalent(backend.read(device: device), applied) else { throw MappingError.verificationFailed }
    }

    public func restore(_ device: UInt64) throws {
        guard let entry = try record(device) else { return }
        let journal = store(device)
        guard entry.bootID == (try bootID()) else { try journal.clear(); return }
        let current = try backend.read(device: device)
        if !AppleProfile.equivalent(current, entry.original) {
            guard AppleProfile.equivalent(current, entry.applied) else { throw MappingError.changedExternally }
            try backend.write(device: device, mapping: entry.original)
            guard try AppleProfile.equivalent(backend.read(device: device), entry.original) else { throw MappingError.verificationFailed }
        }
        try journal.clear()
    }

    /// Caller must prove that the exact registry service was removed, not merely that read failed.
    public func retireRemovedService(_ device: UInt64, confirmedRemoved: Bool) throws {
        guard confirmedRemoved, try record(device) != nil else { return }
        try store(device).clear()
    }

    public func isApplied(_ device: UInt64) throws -> Bool {
        guard let entry = try record(device) else { return false }
        guard entry.bootID == (try bootID()) else { throw MappingError.pendingRecovery }
        guard try AppleProfile.equivalent(backend.read(device: device), entry.applied) else { throw MappingError.changedExternally }
        return true
    }
}

public enum DeviceMappingState: String {
    case original = "DEF", apple = "MAC", custom = "CUS", offline = "OFF", applying = "…", error = "!"
}
