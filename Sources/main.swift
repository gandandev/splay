import AppKit

// The updater runs a new version this way first, to see that it starts at all.
if CommandLine.arguments.contains(Updater.selfCheck) { exit(0) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
