import AppKit
import TipusCore

ScriptHelper.runIfRequested()

if Bundle.main.bundleIdentifier == ProductIdentity.identifier { ProductIdentity.migratePreferences() }
let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
