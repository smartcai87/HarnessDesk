#if DEBUG
import AppKit
import SwiftUI
import HarnessCore

/// Only ever drives the two local test applications. Never selects the user's apps.
/// Switching must work while Harness Desk is in the background, hide nothing,
/// and leave both windows where they were.
@MainActor
func runSmoke(_ desk: Desk) async {
    var spawned = [NSRunningApplication]()
    func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds:UInt64(seconds * 1_000_000_000)) }
    func finish(_ verdict: String) async {
        for app in spawned { app.terminate() }
        await Interrupted.handBack()
        print(verdict)
        NSApp.terminate(nil)
    }
    let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build")
    var fixtures = [Client]()
    for name in ["FixtureOne","FixtureTwo"] {
        let path = root.appendingPathComponent(name+".app")
        guard let client = Client(path), client.id == "dev.smart.HarnessDesk.Test."+name, client.running == nil else {
            await finish("SKIP - unexpected fixture"); return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.addsToRecentItems = false
        config.activates = false
        guard let app = try? await NSWorkspace.shared.openApplication(at:path,configuration:config) else {
            await finish("Cannot open fixture"); return
        }
        spawned.append(app)
        fixtures.append(client)
    }
    desk.clients = fixtures
    await pause(0.7)
    let a = spawned[0], b = spawned[1]
    let trusted = AXIsProcessTrusted()
    let w1 = TargetWindow.list(in:a).first, w2 = TargetWindow.list(in:b).first
    let oldA = w1?.frame, oldB = w2?.frame
    print("accessibility",trusted,"desk active",NSApp.isActive,"front",NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none","pids",a.processIdentifier,b.processIdentifier)
    var failures = 0
    func check(_ condition: Bool, _ label: String) {
        print(condition ? "OK" : "FAIL", label)
        if !condition { failures += 1 }
    }
    // The first switch goes through the real list: a click on the fixture's row.
    desk.expanded = true
    await pause(0.5)
    func rows(in view: NSView) -> [RowPressView] {
        (view as? RowPressView).map { [$0] } ?? view.subviews.flatMap(rows)
    }
    guard let list = NSApp.windows.first(where: { ($0 as? FloatingPanel)?.keyable == true }),
          let row = list.contentView.map(rows)?.first(where: { $0.id == fixtures[0].id }) else {
        await finish("FAIL - no row for the first fixture"); return
    }
    let point = row.convert(CGPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: list.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        NSApp.postEvent(event, atStart: false)
        await pause(0.05)
    }
    await pause(1.0)
    check(a.isActive && !b.isHidden && !NSRunningApplication.current.isActive, "clicking a row switches from the background")
    check(!desk.expanded && desk.opening == nil, "list closes after the switch")
    desk.show(fixtures[1])
    await pause(1.0)
    check(b.isActive && !a.isHidden, "second switch hides nothing")
    a.hide()
    await pause(0.6)
    let wasHidden = a.isHidden
    desk.show(fixtures[0])
    await pause(1.0)
    if wasHidden { check(a.isActive && !a.isHidden, "hidden app comes back") }
    else { print("SKIP hidden check - the fixture could not be hidden from here") }
    if trusted, let w1, let w2 {
        check(w1.frame == oldA && w2.frame == oldB, "window frames untouched")
        w2.setMinimized(true)
        await pause(0.9)
        let wasMinimized = w2.minimized
        desk.show(fixtures[1])
        await pause(1.3)
        if wasMinimized {
            check(b.isActive && !w2.minimized, "minimized window restored")
            check(w2.frame == oldB, "restored window keeps its frame")
        } else { print("SKIP minimize check - the fixture window could not be minimized") }
    } else { print("SKIP window checks - accessibility unavailable") }
    await finish(failures == 0 ? "PASS" : "FAIL")
}

/// The app the user was in when a check began. A program started from the command
/// line comes to the front by itself, so this is read before it becomes an app.
@MainActor
enum Interrupted {
    static var app: NSRunningApplication?

    /// Gives it the keyboard back, unless the user has gone to another app meanwhile.
    static func handBack() async {
        func isOurs(_ other: NSRunningApplication) -> Bool {
            other.processIdentifier == getpid() || other.bundleIdentifier?.hasPrefix("dev.smart.HarnessDesk.Test.") == true
        }
        guard NSWorkspace.shared.frontmostApplication.map(isOurs) ?? true, let app, !isOurs(app), !app.isTerminated,
              app.bundleIdentifier != nil, let url = app.bundleURL else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}

/// Preferences for checks. Nothing here reaches the disk, so a check leaves no file
/// in the user's Preferences folder however it ends. A removed preferences domain
/// would leave an empty one, and a `defer` does not run once the app is told to quit.
final class ScratchDefaults: UserDefaults {
    private var values = [String: Any]()
    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func double(forKey key: String) -> Double { values[key] as? Double ?? 0 }
    override func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func set(_ value: Double, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
}

/// Renders one view off screen. Materials come out flat: this shows layout, not the final look.
@MainActor
func renderPreview<Content: View>(_ view: Content) async -> Data? {
    let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
    host.frame = CGRect(origin: .zero, size: host.fittingSize)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    try? await Task.sleep(nanoseconds: 200_000_000)
    guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
    host.cacheDisplay(in: host.bounds, to: bitmap)
    return bitmap.representation(using: .png, properties: [:])
}
#endif
