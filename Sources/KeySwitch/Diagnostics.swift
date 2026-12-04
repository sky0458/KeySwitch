import Foundation
import OSLog

final class Diagnostics {
    private let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/KeySwitch")
    private let logger = Logger(subsystem: "io.github.sky0458.KeySwitch", category: "lifecycle")
    var debug = false
    var file: URL { dir.appendingPathComponent("keyswitch.log") }
    func log(_ message: String, level: String = "INFO") {
        guard level != "DEBUG" || debug else { return }
        // No raw keyboard events, serial numbers or user configuration content.
        logger.log("\(level, privacy: .public) \(message, privacy: .private)")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fm = FileManager.default
            if let bytes = (try? fm.attributesOfItem(atPath: file.path)[.size]) as? NSNumber, bytes.intValue >= 1_048_576 {
                let previous = dir.appendingPathComponent("keyswitch.1.log")
                if fm.fileExists(atPath: previous.path) { try fm.removeItem(at: previous) }
                try fm.moveItem(at: file, to: previous)
            }
            let line = "\(ISO8601DateFormatter().string(from: Date())) [\(level)] \(message)\n"
            if !fm.fileExists(atPath: file.path) { try Data().write(to: file, options: .atomic) }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd(); try handle.write(contentsOf: Data(line.utf8))
        } catch { logger.error("Diagnostic file write failed") }
    }
}
