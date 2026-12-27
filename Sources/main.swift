import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// Starts without a Dock icon, even when the bundle has no Info.plist to say so. The config can turn it on.
app.setActivationPolicy(.accessory)
app.run()
