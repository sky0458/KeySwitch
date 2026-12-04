import AppKit
import Darwin

// One process per user; share the historical lock path to avoid double remapping.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

func run() throws {
    let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/KeySwitch")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appendingPathComponent("instance.lock").path
    let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
    guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    defer { close(fd) }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "已有 KeySwitch 正在运行，或无法取得独占锁。"])
    }
    let delegate = StatusController()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
do { try run() }
catch {
    let alert = NSAlert()
    alert.messageText = "KeySwitch 无法启动"
    alert.informativeText = error.localizedDescription
    alert.runModal()
}
