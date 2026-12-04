import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

do {
    // Keep the lock alive until the process exits; a second instance must not
    // race the recovery journal or overwrite another instance's mapping.
    let lock = try InstanceLock()
    withExtendedLifetime(lock) {
        let delegate = StatusController()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
} catch {
    let alert = NSAlert()
    alert.messageText = "KeySwitch 无法启动"
    alert.informativeText = error.localizedDescription
    alert.runModal()
}
