#if DEBUG
import AppKit
import HarnessCore

/// Drives the ball and its list with local events and isolated preferences.
/// The model is not live, so no listed app is opened or switched to.
@MainActor
func runBallSmoke() async {
    let defaults = ScratchDefaults()
    func pause(_ duration: Double) async { try? await Task.sleep(nanoseconds: UInt64(duration * 1e9)) }
    var failures = 0
    func check(_ condition: Bool, _ label: String) {
        print(condition ? "OK" : "FAIL", label)
        if !condition { failures += 1 }
    }
    guard let screen = NSScreen.main else { print("SKIP: no display"); NSApp.terminate(nil); return }
    let visible = screen.visibleFrame
    let model = Desk(preferences: defaults)
    let controller = BallController(desk: model, preferences: defaults)
    let ball = controller.ball, list = controller.list
    func handle() -> BallHandleView? {
        func find(_ parent: NSView) -> BallHandleView? {
            if let view = parent as? BallHandleView { return view }
            for child in parent.subviews { if let found = find(child) { return found } }
            return nil
        }
        return ball.contentView.flatMap(find)
    }
    func mouse(_ type: NSEvent.EventType, in window: NSWindow, at location: CGPoint) {
        let event = NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],
                  timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                  context:nil,eventNumber:1,clickCount:1,pressure:type == .leftMouseUp ? 0 : 1)!
        NSApp.postEvent(event,atStart:false)
    }
    func click() async {
        guard let view = handle() else { check(false, "ball handle found"); return }
        let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        mouse(.leftMouseDown, in: ball, at: point)
        await pause(0.05)
        mouse(.leftMouseUp, in: ball, at: point)
        await pause(0.25)
    }
    func front() -> pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    let before = front()
    controller.present()
    await pause(0.4)
    let disc = ball.frame.insetBy(dx: BallPlacement.inset, dy: BallPlacement.inset)
    check(ball.isVisible && !ball.isKeyWindow && disc.maxX == visible.maxX - BallPlacement.margin, "ball rests on the right edge")
    check(model.expanded && list.isVisible, "first launch opens the list once")
    check(defaults.object(forKey: "ballLift") != nil, "first placement is remembered")
    // A key panel flips NSApp.isActive, yet the app in front stays where it was.
    check(list.isKeyWindow && front() == before, "list takes the keyboard without changing the app in front")
    check(visible.contains(list.frame) && list.frame.maxX <= disc.minX && list.frame.maxY == disc.maxY, "list opens beside the ball")
    check(list.frame.width == BallPlacement.listWidth && list.frame.height > 80, "list is sized to its rows")
    print("list", list.frame, "ball", ball.frame, "clients", model.clients.count)
    let closed = list.frame.height
    model.editing = true
    await pause(0.3)
    check(list.frame.height > closed && list.frame.maxY == disc.maxY, "manage mode grows the list downward")
    await click()
    check(!model.expanded && !list.isVisible && !model.editing, "clicking the ball closes the list and leaves manage mode")
    await click()
    check(model.expanded && list.isVisible && list.isKeyWindow, "clicking again reopens it")
    let escape = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],
        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:list.windowNumber,
        context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53)!
    NSApp.postEvent(escape,atStart:false)
    await pause(0.25)
    check(!model.expanded && !list.isVisible, "escape closes the list")
    model.expanded = true
    await pause(0.2)
    list.resignKey()
    await pause(0.2)
    check(!model.expanded && !list.isVisible, "losing the keyboard closes the list")
    // A drop anywhere left of the middle snaps to the left edge and is remembered.
    ball.setFrameOrigin(CGPoint(x: visible.minX + 240, y: visible.minY + 180))
    handle()?.drop?()
    await pause(0.5)
    let left = ball.frame.insetBy(dx: BallPlacement.inset, dy: BallPlacement.inset)
    check(left.minX == visible.minX + BallPlacement.margin && abs(ball.frame.minY - (visible.minY + 180)) <= 1, "drop snaps to the nearer edge")
    model.expanded = true
    await pause(0.25)
    check(list.frame.minX >= left.maxX && visible.contains(list.frame), "list follows the ball to the left side")
    model.expanded = false
    let again = BallController(desk: Desk(preferences: defaults), preferences: defaults)
    again.present()
    await pause(0.3)
    check(again.ball.frame == ball.frame && !again.list.isVisible, "placement restored, no second introduction")
    again.ball.orderOut(nil)
    // The file panel has to be reachable even though no click activated the app.
    model.expanded = true
    await pause(0.2)
    model.add()
    await pause(0.7)
    let picker = NSApp.windows.compactMap { $0 as? NSOpenPanel }.first { $0.isVisible }
    check(picker != nil && !model.expanded, "adding an app closes the list and shows the file panel")
    print("file panel level", picker?.level.rawValue ?? -1, "app in front unchanged", front() == before)
    picker?.cancel(nil)
    await pause(0.4)
    check(!model.expanded && model.clients.count == Desk(preferences: defaults).clients.count, "cancelling adds nothing")
    controller.setHidden(true)
    await pause(0.2)
    check(!ball.isVisible && defaults.bool(forKey: "ballHidden"), "ball can be hidden")
    controller.reveal()
    await pause(0.25)
    check(ball.isVisible && list.isVisible && !controller.hidden, "reveal brings the ball back with its list")

    // The note. One about a waiting session takes a click, any other lets it through.
    model.expanded = false
    await pause(0.2)
    let note = controller.bubble, away = CGPoint(x: visible.minX - 4000, y: visible.minY - 4000)
    var pointer = away
    func onIt() -> CGPoint { CGPoint(x: note.frame.midX, y: note.frame.midY) }
    controller.pointer = { pointer }
    model.bubble = Note("已复制上一条任务，可以去粘贴了")
    await pause(0.7)
    check(note.isVisible && note.ignoresMouseEvents, "clicks pass through a note that leads nowhere")
    // Opening an item asks for its link only if its client is listed.
    let known = model.clients.compactMap(\.source).first
    let waits = Pending(known ?? .codex, session: "waits", .question, since: Date(), brief: Brief(title: "补金额校验"))
    let asks = Note(model.reminder(waits), about: waits)
    var inFront = front()
    model.bubble = asks
    await pause(0.15)
    check(note.isVisible && note.ignoresMouseEvents, "a click already on its way when a note comes up still passes")
    await pause(0.5)
    check(!note.ignoresMouseEvents && !note.isKeyWindow && front() == inFront, "then the note takes a click, and not the keyboard")
    pointer = onIt()
    await pause(6.5)
    check(note.isVisible && model.bubble == asks, "it does not leave from under a pointer that has just come to it")
    pointer = away
    await pause(1.4)
    check(!note.isVisible && model.bubble == nil, "and leaves once the pointer is gone")
    pointer = onIt()
    model.bubble = asks
    await pause(5.5)
    let stood = note.isVisible
    await pause(1.2)
    check(stood && !note.isVisible && model.bubble == nil, "a pointer that only lies there does not hold it")
    // A double click, right after the pointer has come to the note.
    inFront = front()
    pointer = away
    model.bubble = asks
    await pause(0.6)
    pointer = onIt()
    var asked = 0
    model.sessionLink = { _ in asked += 1; return nil }
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp] {
        mouse(type, in: note, at: CGPoint(x: note.frame.width / 2, y: note.frame.height / 2))
        await pause(0.05)
    }
    check(asked == (known == nil ? 0 : 1) && note.isVisible && !note.ignoresMouseEvents && !note.isKeyWindow,
          "a double click opens the session once, and hits nothing behind the note")
    await pause(0.6)
    check(!note.isVisible && model.bubble == nil && front() == inFront, "then it goes, and a model that is not live opens nothing")
    model.bubble = asks
    await pause(0.1)
    model.bubble = Note("已复制上一条任务，可以去粘贴了")
    await pause(0.6)
    check(note.isVisible && note.ignoresMouseEvents, "clicks pass through a plain note that takes its place")
    model.bubble = nil
    // A mark that moves is up for as long as a session works, which can be hours.
    // Playing it must not keep the app itself busy.
    func used() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
    func part(of window: NSWindow) -> MotionView? {
        func find(_ parent: NSView) -> MotionView? { (parent as? MotionView) ?? parent.subviews.lazy.compactMap(find).first }
        return window.contentView.flatMap(find)
    }
    /// Whether the moving part of the mark in a window has got further a few moments later.
    func moves(in window: NSWindow) async -> Bool {
        guard let shape = part(of: window)?.shape, let first = shape.presentation()?.transform else { return false }
        for _ in 0..<4 {
            await pause(0.1)
            if let now = shape.presentation()?.transform, hypot(now.m11 - first.m11, now.m12 - first.m12) > 0.1 { return true }
        }
        return false
    }
    /// The share of one processor this process takes over the next seconds.
    func share() async -> Double {
        await pause(0.6)
        let before = used(), clock = ProcessInfo.processInfo.systemUptime
        await pause(2.5)
        return (used() - before) / (ProcessInfo.processInfo.systemUptime - clock)
    }
    if let source = known {
        var works = Report(), asks = Report()
        works.active = 1
        asks.approvals = 1
        model.expanded = false
        let still = await share()
        model.reports[source] = works
        let turning = await share()
        check(await moves(in: ball), "while a session works the mark on the ball turns")
        controller.setHidden(true)
        await pause(0.5)
        controller.setHidden(false)
        await pause(0.3)
        check(ball.isVisible, "the ball is back after it was hidden")
        check(await moves(in: ball), "and its mark still turns")
        ball.appearance = NSAppearance(named: .darkAqua)
        await pause(0.3)
        let dark = part(of: ball)?.shape.strokeColor
        ball.appearance = NSAppearance(named: .aqua)
        await pause(0.3)
        check(dark != nil && dark != part(of: ball)?.shape.strokeColor, "its colour follows the appearance")
        ball.appearance = nil
        model.reports[source] = asks
        let pulsing = await share()
        check(await moves(in: ball), "while one waits for leave it swells")
        model.reports[source] = works
        model.expanded = true
        let both = await share()
        let listed = await moves(in: list)
        check(listed || !list.isVisible, "the mark in the list turns too")
        print(String(format: "processor: still %.1f%%, turning %.1f%%, pulsing %.1f%%, with the list open %.1f%%",
                     still * 100, turning * 100, pulsing * 100, both * 100))
        check(max(turning, pulsing, both) < still + 0.03, "a mark that turns or pulses takes the app next to nothing")
        model.expanded = false
    } else { print("SKIP the marks: no supported client is listed") }
    print(failures == 0 ? "PASS" : "FAILURES: \(failures)")
    if failures > 0 { exit(1) }
    NSApp.terminate(nil)
}
#endif
