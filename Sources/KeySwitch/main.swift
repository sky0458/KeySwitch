import AppKit

let app = NSApplication.shared
let delegate = StatusController()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
