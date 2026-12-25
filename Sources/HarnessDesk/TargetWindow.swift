import AppKit
import ApplicationServices

/// A window of a listed app. Harness Desk never moves or resizes one.
struct TargetWindow: Identifiable, @unchecked Sendable {
    let element: AXUIElement
    var id: Int { Int(bitPattern: CFHash(element)) }

    private func attribute(_ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }
    var title: String { attribute(kAXTitleAttribute) as? String ?? "" }
    var minimized: Bool { attribute(kAXMinimizedAttribute) as? Bool == true }
    var main: Bool { attribute(kAXMainAttribute) as? Bool == true }
    var standard: Bool {
        let role = attribute(kAXSubroleAttribute) as? String
        return role == kAXStandardWindowSubrole || role == kAXDialogSubrole || role == nil
    }
    func setMinimized(_ flag: Bool) {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString,
                                     flag ? kCFBooleanTrue : kCFBooleanFalse)
    }
    func raise() {
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }
    static func list(in app: NSRunningApplication) -> [TargetWindow] {
        guard AXIsProcessTrusted() else { return [] }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.25)
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &result) == .success,
              let windows = result as? [AXUIElement] else { return [] }
        return windows.compactMap {
            AXUIElementSetMessagingTimeout($0, 0.25)
            let win = TargetWindow(element: $0)
            return win.standard ? win : nil
        }
    }

    #if DEBUG
    /// Only the switching check reads geometry, to prove that it was left alone.
    var frame: CGRect? {
        guard let p = attribute(kAXPositionAttribute), let s = attribute(kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
    #endif
}
