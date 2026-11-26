import AppKit

// Bootstrap the menu bar agent application. LSUIElement in Info.plist keeps
// the app out of the Dock; set the policy explicitly as well for direct
// command-line launches that do not go through the bundled Info.plist.
let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.accessory)
application.run()
