import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect:CGRect(x:140,y:180,width:520,height:365),styleMask:[.resizable,.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
window.title = Bundle.main.bundleIdentifier ?? "Test"
window.makeKeyAndOrderFront(nil)

/// A link handed to this app is written beside its bundle, so that a check can
/// read back exactly what arrived.
final class Links: NSObject {
    @objc func open(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let link = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue else { return }
        let file = Bundle.main.bundleURL.deletingPathExtension().appendingPathExtension("link")
        try? Data(link.utf8).write(to: file, options: .atomic)
    }
}
let links = Links()
NSAppleEventManager.shared().setEventHandler(links, andSelector: #selector(Links.open(_:reply:)),
    forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
app.run()
