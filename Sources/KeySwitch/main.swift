import AppKit

let app = NSApplication.shared
let delegate = StatusController()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
