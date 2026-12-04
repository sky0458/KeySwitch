import Foundation
import HIDBridge
import KeySwitchCore

struct Keyboard: Codable {
    let id: UInt64
    let name: String
    let transport: String
    let builtIn: Bool

    var label: String {
        "\(name) · \(transport)\(builtIn ? " · 内置" : "") · #\(String(id, radix: 16))"
    }
}

enum HIDFailure: LocalizedError {
    case permission, unavailable, write
    var errorDescription: String? {
        switch self {
        case .permission: return "请在系统设置 → 隐私与安全性 → 输入监控中授权 KeySwitch，必要时重新启动应用。"
        case .unavailable: return "无法读取键盘服务或映射。请确认设备仍连接，且输入监控权限有效。"
        case .write: return "系统拒绝键盘映射写入。已保留恢复记录。"
        }
    }
}

struct HIDBackend: MappingBackend {
    private func requirePermission() throws {
        guard KSHasInputPermission() else { throw HIDFailure.permission }
    }

    func keyboards() throws -> [Keyboard] {
        try requirePermission()
        guard let data = KSKeyboardList() else { throw HIDFailure.unavailable }
        return try JSONDecoder().decode([Keyboard].self, from: data).sorted {
            if $0.builtIn != $1.builtIn { return !$0.builtIn }
            return $0.label < $1.label
        }
    }

    func read(device: UInt64) throws -> [KeyMapping] {
        try requirePermission()
        guard let data = KSReadMapping(device) else { throw HIDFailure.unavailable }
        return try JSONDecoder().decode([KeyMapping].self, from: data)
    }

    func write(device: UInt64, mapping: [KeyMapping]) throws {
        try requirePermission()
        guard KSWriteMapping(device, try JSONEncoder().encode(mapping)) else { throw HIDFailure.write }
    }
}
