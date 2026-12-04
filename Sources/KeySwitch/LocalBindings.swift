import Foundation
import KeySwitchCore
import HIDBridge

/// Boot-scoped registry bindings never leave the local machine in exports.
struct LocalBindings: Codable {
    var boot: String
    var ids: [UUID: UInt64] = [:]
    static func load(_ url: URL) -> LocalBindings {
        let current = KSBootID() ?? ""
        guard !current.isEmpty, let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(Self.self, from: data), value.boot == current else {
            return LocalBindings(boot: current)
        }
        return value
    }
    func save(_ url: URL) throws {
        guard !boot.isEmpty, KSBootID() == boot else { throw MappingError.noBootIdentity }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
