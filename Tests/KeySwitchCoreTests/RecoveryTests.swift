import XCTest
@testable import KeySwitchCore

private enum Failure: Error { case simulated }
private final class MemoryStore: RecoveryStore {
    var value: RecoveryRecord?
    var failSave = false
    func load() throws -> RecoveryRecord? { value }
    func save(_ record: RecoveryRecord) throws {
        if failSave { throw Failure.simulated }
        value = record
    }
    func clear() throws { value = nil }
}

private final class FakeHID: MappingBackend {
    var values: [UInt64: [KeyMapping]] = [1: [KeyMapping(1, 2)], 2: [KeyMapping(3, 4)]]
    var writes: [UInt64] = []
    var failWrite = false
    var ignoreWrite = false
    var beforeWrite: (() -> Void)?
    func read(device: UInt64) throws -> [KeyMapping] {
        guard let value = values[device] else { throw Failure.simulated }
        return value
    }
    func write(device: UInt64, mapping: [KeyMapping]) throws {
        beforeWrite?()
        writes.append(device)
        if failWrite { throw Failure.simulated }
        if !ignoreWrite { values[device] = mapping }
    }
}

final class RecoveryTests: XCTestCase {
    func testNoWriteUntilApplyAndExactRestoreOnSelectedDevice() throws {
        let hid = FakeHID(), store = MemoryStore()
        let coordinator = MappingCoordinator(backend: hid, store: store, bootID: { "boot" })
        XCTAssertTrue(hid.writes.isEmpty)
        hid.beforeWrite = { XCTAssertNotNil(store.value) }
        try coordinator.apply(device: 1, left: true, right: true)
        XCTAssertEqual(hid.writes, [1])
        XCTAssertEqual(hid.values[2], [KeyMapping(3, 4)])
        try coordinator.restore()
        XCTAssertEqual(hid.values[1], [KeyMapping(1, 2)])
        XCTAssertNil(store.value)
    }

    func testJournalFailurePreventsWrite() {
        let hid = FakeHID(), store = MemoryStore()
        store.failSave = true
        let c = MappingCoordinator(backend: hid, store: store, bootID: { "boot" })
        XCTAssertThrowsError(try c.apply(device: 1, left: true, right: true))
        XCTAssertTrue(hid.writes.isEmpty)
    }

    func testWriteFailureLeavesJournalAndRestoreClearsIt() throws {
        let hid = FakeHID(), store = MemoryStore()
        hid.failWrite = true
        let c = MappingCoordinator(backend: hid, store: store, bootID: { "boot" })
        XCTAssertThrowsError(try c.apply(device: 1, left: true, right: true))
        XCTAssertNotNil(store.value)
        try c.restore()
        XCTAssertNil(store.value)
        XCTAssertEqual(hid.writes, [1])
    }

    func testReadbackMismatchIsNotSuccess() throws {
        let hid = FakeHID(), store = MemoryStore()
        hid.ignoreWrite = true
        let c = MappingCoordinator(backend: hid, store: store, bootID: { "boot" })
        XCTAssertThrowsError(try c.apply(device: 1, left: true, right: true))
        XCTAssertNotNil(store.value)
    }

    func testExternalChangeNotOverwritten() throws {
        let hid = FakeHID(), store = MemoryStore()
        let c = MappingCoordinator(backend: hid, store: store, bootID: { "boot" })
        try c.apply(device: 1, left: true, right: true)
        hid.values[1] = [KeyMapping(5, 6)]
        XCTAssertThrowsError(try c.restore())
        XCTAssertEqual(hid.values[1], [KeyMapping(5, 6)])
        XCTAssertNotNil(store.value)
        XCTAssertEqual(hid.writes, [1])
    }

    func testDifferentBootNeverWritesOldRegistryID() throws {
        let hid = FakeHID(), store = MemoryStore()
        var boot = "old"
        let c = MappingCoordinator(backend: hid, store: store, bootID: { boot })
        try c.apply(device: 1, left: true, right: false)
        boot = "new"
        try c.restore()
        XCTAssertNil(store.value)
        XCTAssertEqual(hid.writes, [1])
    }

    func testDisconnectedDeviceRetainsRecovery() throws {
        let hid = FakeHID(), store = MemoryStore()
        let c = MappingCoordinator(backend: hid, store: store, bootID: { "boot" })
        try c.apply(device: 1, left: true, right: false)
        hid.values[1] = nil
        XCTAssertThrowsError(try c.restore())
        XCTAssertNotNil(store.value)
        XCTAssertThrowsError(try c.apply(device: 2, left: true, right: false))
    }

    func testFileRecoveryRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FileRecoveryStore(url: dir.appendingPathComponent("recovery.json"))
        XCTAssertNil(try store.load())
        let record = RecoveryRecord(bootID: "boot", device: 1, original: [], applied: [KeyMapping(1, 2)])
        try store.save(record)
        XCTAssertEqual(try store.load(), record)
        try store.clear()
        XCTAssertNil(try store.load())
    }
}
