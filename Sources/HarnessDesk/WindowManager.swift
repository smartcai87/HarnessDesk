import AppKit
import ApplicationServices

enum Layout {
    static let sidebar: CGFloat = 224
    static let header: CGFloat = 54
    static let gap: CGFloat = 8

    static func stage(for frame: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: frame.minX + sidebar + gap, y: primaryTop - frame.maxY + header,
               width: frame.width - sidebar - 2 * gap, height: frame.height - header - gap).integral
    }
}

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
    var fullScreen: Bool { attribute("AXFullScreen") as? Bool == true }
    var standard: Bool {
        let role = attribute(kAXSubroleAttribute) as? String
        return role == kAXStandardWindowSubrole || role == kAXDialogSubrole || role == nil
    }
    var frame: CGRect? {
        guard let p = attribute(kAXPositionAttribute), let s = attribute(kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
    func setMinimized(_ flag: Bool) {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString,
                                     flag ? kCFBooleanTrue : kCFBooleanFalse)
    }
    func raise() {
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }
    func move(to box: CGRect) {
        var point = box.origin, size = box.size
        guard let position = AXValueCreate(.cgPoint, &point), let sizeValue = AXValueCreate(.cgSize, &size) else { return }
        // macOS animates AX writes for apps with enhanced UI enabled. A position
        // write during a resize can freeze the window at an intermediate size.
        // Keep the app's preference intact and let its first animation finish.
        let needsResize = frame?.size != size
        if needsResize {
            let resize = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
            if resize == .success && frame?.origin != point {
                // If the initial origin limits growth, re-apply size at the destination.
                Thread.sleep(forTimeInterval:0.29)
            }
        }
        if frame?.origin != point {
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position)
            if needsResize && frame?.size != size {
                Thread.sleep(forTimeInterval:0.29)
                AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
            }
        }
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
}

/// Only modifies apps on the user's list. Retains original geometry in RAM until release.
final class WindowManager {
    private struct Original {
        let window: TargetWindow
        let rect: CGRect
        let minimized: Bool
        let owner: NSRunningApplication
    }
    private var originals: [Original] = []
    private let motion = DispatchQueue(label: "dev.smart.HarnessDesk.geometry", qos: .userInitiated)
    private var pending: [Int: DispatchWorkItem] = [:]
    private var hidden: [pid_t: NSRunningApplication] = [:]
    private var originallyHidden: [pid_t: NSRunningApplication] = [:]
    private var selected: [pid_t: TargetWindow] = [:]

    func reveal(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        if app.isHidden && hidden[pid] == nil { originallyHidden[pid] = app }
        hidden.removeValue(forKey: pid)
        if app.isHidden { app.unhide() }
        NSApp.yieldActivation(to: app)
        app.activate(options: [])
    }

    func hideOthers(_ bundleIDs: Set<String>, except id: String?) {
        for other in NSWorkspace.shared.runningApplications {
            guard let bundle = other.bundleIdentifier, bundleIDs.contains(bundle), bundle != id,
                  !other.isTerminated, !other.isHidden, other.processIdentifier != getpid() else { continue }
            // hide() can return false when the request was scheduled but hasn't finished.
            hidden[other.processIdentifier] = other
            other.hide()
        }
    }

    func choose(_ app: NSRunningApplication, windows: [TargetWindow], preferred: TargetWindow?) -> TargetWindow? {
        if let preferred, let match = windows.first(where: { CFEqual($0.element, preferred.element) }) { return match }
        if let main = windows.first(where: { $0.main && !$0.minimized }) { return main }
        if let prior = selected[app.processIdentifier],
           let match = windows.first(where: { CFEqual($0.element, prior.element) }) { return match }
        return windows.first(where: { !$0.minimized }) ?? windows.first
    }

    func place(_ win: TargetWindow, of app: NSRunningApplication, in rect: CGRect, raise: Bool = true,
               check: @escaping (String?) -> Void) -> String? {
        guard !win.fullScreen else { return "请先退出目标 App 的全屏模式，再点「重新对齐」。" }
        guard let old = win.frame, old.width > 0, old.height > 0 else { return "无法读取窗口大小，请重新对齐。" }
        if !originals.contains(where: { CFEqual($0.window.element, win.element) }) {
            originals.append(Original(window: win, rect: old, minimized: win.minimized, owner: app))
        }
        selected[app.processIdentifier] = win
        if win.minimized { win.setMinimized(false) }
        var proposed = rect
        if app.bundleIdentifier == "dev.smart.Orbit" {
            proposed.size.width = min(rect.width, 420)
            proposed.origin.x = (rect.midX - proposed.width * 0.5).rounded()
        }
        if raise { win.raise() }
        let destination = proposed
        if old != destination {
            pending[win.id]?.cancel()
            let job = DispatchWorkItem {
                win.move(to: destination)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.35) {
                    guard let actual = win.frame else { return }
                    if abs(actual.minX - destination.minX) > 5 || abs(actual.minY - destination.minY) > 5 {
                        check("窗口位置受限，请退出全屏或重新对齐。")
                    } else if actual.width > rect.width + 5 || actual.height > rect.height + 5 {
                        check("请放大主窗口以容纳这个 App。")
                    } else { check(nil) }
                }
            }
            pending[win.id] = job
            motion.async(execute:job)
        }
        return nil
    }

    func restore() {
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
        motion.sync {} // Finish an in-flight AX write before putting back the original bounds.
        for (_, app) in hidden where !app.isTerminated && app.isHidden && originallyHidden[app.processIdentifier] == nil {
            app.unhide()
        }
        if AXIsProcessTrusted() {
            let valid = originals.filter { !$0.owner.isTerminated }
            DispatchQueue.concurrentPerform(iterations:valid.count) { index in
                let item = valid[index]
                guard !item.window.fullScreen, item.window.frame != nil else { return }
                item.window.move(to: item.rect)
                if item.minimized { item.window.setMinimized(true) }
            }
        }
        for (_, app) in originallyHidden where !app.isTerminated && !app.isHidden { app.hide() }
        originals.removeAll()
        hidden.removeAll()
        originallyHidden.removeAll()
        selected.removeAll()
    }
}
