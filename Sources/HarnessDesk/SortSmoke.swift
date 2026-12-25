#if DEBUG
import AppKit
import HarnessCore

/// Post local mouse events to the debug window only. No real app is activated.
@MainActor
func runSortSmoke() async {
    let defaults = ScratchDefaults()
    let model = Desk(preferences: defaults)
    // The model is deliberately not live, so even an accidental click switches nothing.
    let original = model.clients.map(\.id)
    guard original.count >= 4 else { print("SKIP: needs four installed test apps"); NSApp.terminate(nil); return }
    var report = Report()
    report.count = 2
    model.reports[.codex] = report
    let view = ClickThroughHosting(rootView: ListView(desk: model))
    let window = NSWindow(contentRect:CGRect(x:120,y:160,width:BallPlacement.listWidth,height:420),
                          styleMask:[.titled],backing:.buffered,defer:false)
    window.title = "Sort check"
    window.contentView = view
    window.orderFrontRegardless()
    func pause(_ duration: Double) async { try? await Task.sleep(nanoseconds: UInt64(duration * 1e9)) }
    func find(_ parent: NSView, _ id: String) -> RowPressView? {
        if let row = parent as? RowPressView, row.id == id { return row }
        for child in parent.subviews { if let result = find(child, id) { return result } }
        return nil
    }
    func center(_ id: String) -> CGPoint {
        guard let row = find(view, id) else { fatalError("Missing row") }
        return row.convert(CGPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
    }
    func mouse(_ type: NSEvent.EventType, at location: CGPoint) {
        let event = NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],
                  timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                  context:nil,eventNumber:1,clickCount:1,pressure:type == .leftMouseUp ? 0 : 1)!
        NSApp.postEvent(event,atStart:false)
    }
    func escape() {
        let key = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
            context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53)!
        NSApp.postEvent(key,atStart:false)
    }
    var failures = 0
    func check(_ condition: Bool, _ label: String) {
        print(condition ? "OK" : "FAIL", label)
        if !condition { failures += 1 }
    }
    await pause(0.5)
    let from = center(original[0]), to = center(original[3])
    mouse(.leftMouseDown, at: from)
    await pause(0.41)
    check(model.trackingRow && model.drag?.source == 0, "hold to lift")
    mouse(.leftMouseDragged, at: to)
    await pause(0.2)
    check(model.drag?.destination == 3 && model.clients.map(\.id) == original, "preview before commit")
    mouse(.leftMouseUp, at: to)
    await pause(0.32)
    var expected = original
    expected.insert(expected.removeFirst(), at:3)
    check(!model.trackingRow && model.drag == nil && model.clients.map(\.id) == expected, "drop")
    check(model.reports[.codex]?.count == 2, "unread retained")
    check(Desk(preferences: defaults).clients.map(\.id) == expected, "order restored from preferences")
    let bottom = center(original[0]), top = center(expected[0])
    mouse(.leftMouseDown, at: bottom)
    await pause(0.4)
    mouse(.leftMouseDragged, at: top)
    await pause(0.17)
    check(model.drag?.destination == 0, "drag upward")
    escape()
    await pause(0.1)
    mouse(.leftMouseUp, at: top)
    await pause(0.28)
    check(!model.trackingRow && model.drag == nil && model.clients.map(\.id) == expected, "escape rolls back")
    var taps = 0
    find(view, original[0])?.click = { taps += 1 }
    mouse(.leftMouseDown, at: bottom)
    await pause(0.05)
    mouse(.leftMouseUp, at: bottom)
    await pause(0.1)
    check(taps == 1 && !model.trackingRow, "short click")
    model.editing = true
    await pause(0.2)
    let first = center(expected[0]), fourth = center(original[0])
    mouse(.leftMouseDown, at: fourth)
    await pause(0.41)
    mouse(.leftMouseDragged, at: first)
    await pause(0.12)
    mouse(.leftMouseUp, at: first)
    await pause(0.27)
    check(model.clients.map(\.id) == original && model.editing, "reorder in manage mode")
    // Fill a short viewport with system apps so an off-screen move requires scrolling.
    let system = URL(fileURLWithPath: "/System/Applications")
    let apps = (try? FileManager.default.contentsOfDirectory(at: system, includingPropertiesForKeys:nil)) ?? []
    let extra = apps.filter { $0.pathExtension == "app" }.compactMap { Client($0) }
    model.clients += extra.prefix(18)
    model.editing = false
    await pause(0.25)
    if let firstRow = find(view, original[0]), let clip = firstRow.enclosingScrollView?.contentView {
        let pt = center(original[0])
        let end = clip.convert(CGPoint(x: clip.bounds.midX, y: clip.isFlipped ? clip.bounds.maxY-6 : clip.bounds.minY+6), to:nil)
        mouse(.leftMouseDown, at: pt)
        await pause(0.4)
        mouse(.leftMouseDragged, at: end)
        await pause(0.15)
        let initial = model.drag?.destination ?? 0
        await pause(0.62)
        check((model.drag?.destination ?? 0) > initial, "auto-scroll for long lists")
        mouse(.leftMouseUp, at: CGPoint(x: end.x + 330, y: end.y))
        await pause(0.2)
        check(model.drag == nil && model.clients.first?.id == original[0], "drop outside cancels")
    } else { check(false, "scroll view found") }
    print(failures == 0 ? "PASS" : "FAILURES: \(failures)")
    if failures > 0 { exit(1) }
    NSApp.terminate(nil)
}
#endif
