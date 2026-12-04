import XCTest
@testable import KeySwitchCore

private final class V2Backend: MappingBackend {
    var values: [UInt64: [KeyMapping]] = [1: [], 2: []]
    var fail: UInt64?
    func read(device: UInt64) throws -> [KeyMapping] {
        guard let value = values[device] else { throw MappingError.verificationFailed }; return value
    }
    func write(device: UInt64, mapping: [KeyMapping]) throws {
        if fail == device { throw MappingError.verificationFailed }; values[device] = mapping
    }
}

final class V2Tests: XCTestCase {
    private func withRecovery(_ work: (MultiRecovery, V2Backend, URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let backend = V2Backend()
        let legacy = dir.appendingPathComponent("legacy.json")
        let multi = MultiRecovery(directory: dir.appendingPathComponent("transactions"), legacy: legacy, backend: backend, boot: { "boot" })
        try work(multi, backend, legacy)
    }
    func testDeviceIsolation() throws {
        try withRecovery { m, b, _ in
            try m.apply(.apple(), to: 1); try m.apply(.apple(), to: 2)
            b.fail = 1
            XCTAssertThrowsError(try m.restore(1))
            try m.restore(2)
            XCTAssertEqual(try m.ids(), [1])
            XCTAssertEqual(b.values[2], [])
        }
    }
    func testSwitchFromOriginalNotPreviousProfile() throws {
        try withRecovery { m, b, _ in
            let original = [KeyMapping(0x700000039, 0x700000029)]
            b.values[1] = original
            try m.apply(.apple(), to: 1)
            let next = Profile(name: "Left", rules: [KeyMapping(AppleProfile.leftOption, AppleProfile.leftCommand)])
            try m.apply(next, to: 1)
            XCTAssertEqual(b.values[1], try next.plan(from: original))
            try m.restore(1); XCTAssertEqual(b.values[1], original)
        }
    }
    func testRetirementRequiresProof() throws {
        try withRecovery { m, b, _ in
            try m.apply(.apple(), to: 1); b.values[1] = nil
            XCTAssertThrowsError(try m.restore(1))
            try m.retireRemovedService(1, confirmedRemoved: false)
            XCTAssertNotNil(try m.record(1))
            try m.retireRemovedService(1, confirmedRemoved: true)
            XCTAssertNil(try m.record(1))
        }
    }
    func testLegacyMigration() throws {
        try withRecovery { m, b, legacy in
            let old = RecoveryRecord(bootID: "boot", device: 1, original: [], applied: try Profile.apple().plan(from: []))
            try FileRecoveryStore(url: legacy).save(old)
            b.values[1] = old.applied
            try m.migrate(); try m.migrate()
            XCTAssertEqual(try m.record(1), old)
            XCTAssertNil(try FileRecoveryStore(url: legacy).load())
            try m.restore(1); XCTAssertEqual(b.values[1], [])
        }
    }
    func testExternalConflictRetained() throws {
        try withRecovery { m, b, _ in
            try m.apply(.apple(), to: 1)
            b.values[1] = [KeyMapping(1, 2)]
            XCTAssertThrowsError(try m.restore(1))
            XCTAssertNotNil(try m.record(1))
        }
    }
    func testStrongIdentityOnlyUniqueBluetooth() {
        let a = Keyboard(id: 1, name: "K", transport: "Bluetooth", builtIn: false, vendorID: 1, productID: 2, serial: "abc")
        let b = Keyboard(id: 2, name: "K", transport: "Bluetooth", builtIn: false, vendorID: 1, productID: 2, serial: "abc")
        let usb = Keyboard(id: 3, name: "K", transport: "USB", builtIn: false, vendorID: 1, productID: 2, serial: "abc")
        XCTAssertEqual(DeviceMatcher.unique(a.identity, among: [b], saved: [a.identity])?.id, 2)
        XCTAssertNil(DeviceMatcher.unique(a.identity, among: [a,b], saved: [a.identity]))
        XCTAssertNil(DeviceMatcher.unique(a.identity, among: [b], saved: [a.identity,b.identity]))
        XCTAssertNil(DeviceMatcher.unique(usb.identity, among: [usb], saved: [usb.identity]))
    }
    func testSafeImportDisablesAutomation() throws {
        var c = Configuration()
        let k = Keyboard(id: 1, name: "K", transport: "USB", builtIn: false)
        let d = SavedDevice(identity: k.identity, autoReconnect: true, lastActive: true)
        c.devices = [d]; c.target = d.id; c.restoreOnLaunch = true
        let imported = try c.safeImport()
        XCTAssertNil(imported.target); XCTAssertFalse(imported.restoreOnLaunch)
        XCTAssertFalse(imported.devices[0].autoReconnect); XCTAssertFalse(imported.devices[0].lastActive)
    }
    func testInvalidProfileAndDuplicateHotkeys() {
        var c = Configuration(); c.profiles.append(Profile(name: "Bad", rules: [KeyMapping(1, 2)]))
        XCTAssertThrowsError(try c.validated())
        c = Configuration(); c.restoreShortcut = c.toggleShortcut
        XCTAssertThrowsError(try c.validated())
    }
    func testNoChangeDoesNotCreateJournal() throws {
        try withRecovery { m, b, _ in
            let profile = Profile.apple()
            b.values[1] = try profile.plan(from: [])
            try m.apply(profile, to: 1)
            XCTAssertNil(try m.record(1))
            XCTAssertEqual(b.values[1], try profile.plan(from: []))
        }
    }
    func testIdentityRuleRemovesOnlyMatchingBaselineEntry() throws {
        let original = [KeyMapping(AppleProfile.leftOption, AppleProfile.leftCommand), KeyMapping(1, 2)]
        let profile = Profile(name: "Identity", rules: [KeyMapping(AppleProfile.leftOption, AppleProfile.leftOption)])
        XCTAssertEqual(try profile.plan(from: original), [KeyMapping(1, 2)])
    }
    func testConfigRoundTripAndInvalidData() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("config.json")
        let store = ConfigurationStore(url: url)
        XCTAssertNil(try store.load())
        var c = Configuration(); c.restoreOnLaunch = true
        try store.save(c); XCTAssertEqual(try store.load(), c)
        try Data("invalid".utf8).write(to: url)
        XCTAssertThrowsError(try store.load())
    }
    func testMigrationConflictDoesNotDeleteLegacy() throws {
        try withRecovery { m, _, legacy in
            try m.apply(.apple(), to: 1)
            let original = RecoveryRecord(bootID: "boot", device: 1, original: [KeyMapping(1, 2)], applied: [])
            try FileRecoveryStore(url: legacy).save(original)
            XCTAssertThrowsError(try m.migrate())
            XCTAssertEqual(try FileRecoveryStore(url: legacy).load(), original)
        }
    }
}
