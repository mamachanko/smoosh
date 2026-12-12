import AppKit

let application = NSApplication.shared
let delegate = SmooshApplication()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
