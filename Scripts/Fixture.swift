import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect:CGRect(x:140,y:180,width:520,height:365),styleMask:[.resizable,.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
window.title = Bundle.main.bundleIdentifier ?? "Test"
window.makeKeyAndOrderFront(nil)
app.run()
