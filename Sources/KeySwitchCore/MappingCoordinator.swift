import Foundation

public protocol MappingBackend {
    func read(device: UInt64) throws -> [KeyMapping]
    func write(device: UInt64, mapping: [KeyMapping]) throws
}

public struct RecoveryRecord: Codable, Equatable {
    public let bootID: String
    public let device: UInt64
    public let original: [KeyMapping]
    public let applied: [KeyMapping]
}

public protocol RecoveryStore {
    func load() throws -> RecoveryRecord?
    func save(_ record: RecoveryRecord) throws
    func clear() throws
}

public final class FileRecoveryStore: RecoveryStore {
    private let url: URL
    public init(url: URL) { self.url = url }

    public func load() throws -> RecoveryRecord? {
        do {
            return try JSONDecoder().decode(RecoveryRecord.self, from: Data(contentsOf: url))
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return nil
        }
    }

    public func save(_ record: RecoveryRecord) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: url, options: .atomic)
    }

    public func clear() throws {
        do { try FileManager.default.removeItem(at: url) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError {}
    }
}

/// Synchronous coordinator; caller serializes access on the main thread.
public final class MappingCoordinator {
    private let backend: MappingBackend
    private let store: RecoveryStore
    private let bootID: () -> String?

    public init(backend: MappingBackend, store: RecoveryStore, bootID: @escaping () -> String?) {
        self.backend = backend
        self.store = store
        self.bootID = bootID
    }

    public func pending() throws -> RecoveryRecord? { try store.load() }

    private func currentBoot() throws -> String {
        guard let id = bootID(), !id.isEmpty else { throw MappingError.noBootIdentity }
        return id
    }

    public func apply(device: UInt64, left: Bool, right: Bool) throws {
        guard try store.load() == nil else { throw MappingError.pendingRecovery }
        let boot = try currentBoot()
        let original = try backend.read(device: device)
        let applied = try AppleProfile.make(from: original, left: left, right: right)
        let record = RecoveryRecord(bootID: boot, device: device, original: original, applied: applied)
        // Write-ahead journal: never modify HID before the recovery record exists.
        try store.save(record)
        guard try AppleProfile.equivalent(backend.read(device: device), original) else {
            try store.clear()
            throw MappingError.changedExternally
        }
        try backend.write(device: device, mapping: applied)
        guard try AppleProfile.equivalent(backend.read(device: device), applied) else {
            throw MappingError.verificationFailed
        }
    }

    public func restore() throws {
        guard let record = try store.load() else { return }
        guard record.bootID == (try currentBoot()) else {
            // HID mappings do not survive a reboot; registry IDs are boot-scoped.
            try store.clear()
            return
        }
        let current = try backend.read(device: record.device)
        if AppleProfile.equivalent(current, record.original) {
            try store.clear()
            return
        }
        guard AppleProfile.equivalent(current, record.applied) else { throw MappingError.changedExternally }
        try backend.write(device: record.device, mapping: record.original)
        guard try AppleProfile.equivalent(backend.read(device: record.device), record.original) else {
            throw MappingError.verificationFailed
        }
        try store.clear()
    }
}
