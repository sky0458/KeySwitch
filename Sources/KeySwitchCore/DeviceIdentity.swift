import Foundation

public struct Keyboard: Codable, Equatable, Identifiable {
    public let id: UInt64
    public let name: String
    public let transport: String
    public let builtIn: Bool
    public let vendorID: UInt64?
    public let productID: UInt64?
    public let serial: String?
    public let locationID: UInt64?

    public init(id: UInt64, name: String, transport: String, builtIn: Bool,
                vendorID: UInt64? = nil, productID: UInt64? = nil, serial: String? = nil, locationID: UInt64? = nil) {
        self.id = id; self.name = name; self.transport = transport; self.builtIn = builtIn
        self.vendorID = vendorID; self.productID = productID; self.serial = serial; self.locationID = locationID
    }
    public var label: String { "\(name) · \(transport) · #\(String(id, radix: 16))" }
    public var identity: DeviceIdentity {
        DeviceIdentity(name: name, transport: transport, builtIn: builtIn, vendorID: vendorID,
                       productID: productID, serial: serial, locationID: locationID)
    }
}

public struct DeviceIdentity: Codable, Equatable {
    public let name: String
    public let transport: String
    public let builtIn: Bool
    public let vendorID: UInt64?
    public let productID: UInt64?
    public let serial: String?
    public let locationID: UInt64?

    // A model, port or receiver is not a physical keyboard identity.
    public func strongMatch(_ other: DeviceIdentity) -> Bool {
        guard !builtIn, !other.builtIn, let vendorID, vendorID != 0, let productID, productID != 0,
              let serial, !serial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              serial != "0", serial.lowercased() != "unknown",
              transport != "Unknown", transport == other.transport else { return false }
        // A receiver serial may be shared by different physical keyboards.
        guard transport.caseInsensitiveCompare("Bluetooth") == .orderedSame ||
              transport.caseInsensitiveCompare("Bluetooth Low Energy") == .orderedSame else { return false }
        return vendorID == other.vendorID && productID == other.productID && serial == other.serial
    }
}

public enum DeviceMatcher {
    public static func unique(_ identity: DeviceIdentity, among devices: [Keyboard],
                              saved: [DeviceIdentity]) -> Keyboard? {
        let matches = devices.filter { identity.strongMatch($0.identity) }
        guard matches.count == 1, saved.filter({ identity.strongMatch($0) }).count == 1 else { return nil }
        return matches[0]
    }
}
