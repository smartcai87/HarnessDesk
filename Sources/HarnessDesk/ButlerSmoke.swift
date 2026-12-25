#if DEBUG
import AppKit
import SwiftUI
import HarnessCore

/// The check's own clock. Declared out here: a type declared inside the check
/// makes the compiler misjudge which of its variables change.
private final class Ticker { var ticks = 0 }

/// Walks the butler through its rules. The only apps it gives leave to quit, and
/// the only apps it quits, are the two local test applications. The user's apps
/// appear in models that are not live, which can neither switch nor quit, and
/// none of them is ever given leave. Preferences and history are the check's own.
@MainActor
func runButlerSmoke() async {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build")
    let folder = fm.temporaryDirectory.appendingPathComponent("dev.smart.HarnessDesk.butler-test." + UUID().uuidString)
    func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    var failures = 0
    func check(_ condition: Bool, _ label: String) {
        print(condition ? "OK" : "FAIL", label)
        if !condition { failures += 1 }
    }
    func app(_ client: Client) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: client.id).first
    }
    func eventually(_ seconds: Double = 6, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            await pause(0.1)
        }
        return condition()
    }
    var fixtures = [Client]()
    var windows = [NSWindow]()
    // Not in a `defer`: that would not run once the app is told to quit.
    func finish(_ verdict: String) async {
        for client in fixtures { app(client)?.terminate() }
        windows.forEach { $0.close() }
        try? fm.removeItem(at: folder)
        await Interrupted.handBack()
        print(verdict)
        if failures > 0 { exit(1) }
        NSApp.terminate(nil)
    }
    for name in ["FixtureOne", "FixtureTwo"] {
        guard let client = Client(root.appendingPathComponent(name + ".app")),
              client.id == "dev.smart.HarnessDesk.Test." + name, client.running == nil else {
            await finish("SKIP - run Scripts/fixtures.sh first, and close any test app left open"); return
        }
        fixtures.append(client)
    }
    let one = fixtures[0], two = fixtures[1]
    func open(_ client: Client) async -> Bool {
        let quiet = NSWorkspace.OpenConfiguration()
        quiet.addsToRecentItems = false
        quiet.activates = false
        return (try? await NSWorkspace.shared.openApplication(at: client.url, configuration: quiet)) != nil
    }

    // MARK: Off until it is switched on

    let plainDefaults = ScratchDefaults()
    let plain = Desk(preferences: plainDefaults)
    check(!plain.butler && plain.idleHours == 4 && plain.retirees.isEmpty, "the butler is off until it is switched on")
    let listed = plain.clients.map(\.id)
    plain.running = Set(listed)
    for _ in 0..<300 { plain.tend() }
    plain.poll()
    await pause(1.2)
    check(plain.quotas.isEmpty && plain.memory.isEmpty && plain.quiet.isEmpty && plain.advice.isEmpty
          && plain.closing == nil && plain.butlerLine() == nil,
          "switched off, it reads nothing, counts nothing and says nothing")
    check(plain.clients.allSatisfy { plain.quotaBrief($0) == nil && plain.restLine($0) == nil && plain.memoryLine($0) == nil },
          "and no row shows any of it")

    // Switched on, it reads what the clients on this Mac wrote down. What is
    // there depends on the Mac, so this part is reported and not judged.
    plain.running = []
    plain.setButler(true)
    check(plain.butler && plainDefaults.bool(forKey: Desk.butlerKey), "switching it on is remembered")
    _ = await eventually(4) { plain.sampled != .distantPast }
    for client in plain.clients where client.source != nil {
        print("this Mac:", client.label, "-", plain.quotaBrief(client)?.text ?? "no limits read",
              "-", client.source?.adapter.quotaCoverage ?? "")
    }
    check(plain.sampled != .distantPast && plain.quotas.keys.allSatisfy { $0.adapter.showsQuota },
          "limits come only from clients that write them down")
    plain.setButler(false)
    check(!plain.butler && !plainDefaults.bool(forKey: Desk.butlerKey) && plain.quotas.isEmpty && plain.memory.isEmpty,
          "switching it off forgets what was read")

    // MARK: Rules that need no app to be open

    let probe = Desk(preferences: ScratchDefaults())
    probe.butler = true
    let watched = probe.clients.filter { $0.source != nil }
    probe.running = Set(probe.clients.map(\.id))
    var calm = Report()
    calm.available = true
    for source in Source.allCases { probe.reports[source] = calm }
    let start = Date()
    let ticker = Ticker()
    let clock = { start.addingTimeInterval(Double(ticker.ticks) * 30) }
    probe.time = clock
    /// Half a minute passes for the model, without anyone waiting for it.
    func step(_ desk: Desk, _ count: Int = 1) {
        for _ in 0..<count {
            ticker.ticks += 1
            desk.tend()
        }
    }
    /// Lets time pass until something comes true. False when it did not within `limit` half minutes.
    func until(_ desk: Desk, _ limit: Int, _ done: () -> Bool) -> Bool {
        for _ in 0..<limit where !done() { step(desk) }
        return done()
    }
    probe.tend()
    step(probe, 20)
    check(probe.clients.allSatisfy { probe.quiet[$0.id] == 10 }, "every open app that is not in front is counted, ten minutes in ten minutes")
    if let first = watched.first, let source = first.source {
        // A read that fails keeps the count where it is. Work that is seen starts it again.
        probe.reports[source]?.available = false
        step(probe, 20)
        let held = probe.quiet[first.id] == 10 && probe.stateLine(first).hasPrefix("状态暂不可用")
        probe.reports[source]?.available = true
        step(probe, 20)
        let resumed = probe.quiet[first.id] == 20
        probe.reports[source]?.active = 1
        step(probe)
        check(held && resumed && probe.quiet[first.id] == 0 && probe.stateLine(first).hasPrefix(Activity.processing.label),
              "a state that cannot be read holds the count, and a turn under way ends it")
        probe.reports[source]?.active = 0
    }
    for client in probe.clients where !(client.source?.adapter.showsWork ?? false) {
        probe.setRetires(client, true)
    }
    check(probe.retirees.isEmpty && probe.clients.contains { !probe.canRetire($0) },
          "an app whose turns cannot be seen cannot be given leave to be quit")
    if let codex = probe.clients.first(where: { $0.source == .codex }) {
        func week(_ used: Double, _ left: TimeInterval) -> Quota {
            Quota(windows: [Quota.Window(minutes: 10080, used: used, resets: start.addingTimeInterval(left))], asOf: start)
        }
        probe.quotas[.codex] = week(41, 3 * 86400)
        step(probe)
        check(probe.advice.isEmpty && probe.bubble == nil && probe.quotaBrief(codex)?.text == "周 41%" && probe.quotaBrief(codex)?.level == .fine,
              "a limit with room to spare is shown and not remarked on")
        probe.quotas[.codex] = week(86, 3 * 86400)
        step(probe)
        let said = probe.bubble?.text
        check(said?.contains("周额度已用 86%") == true && probe.quotaBrief(codex)?.level == .tight, "a limit that runs low is said beside the ball")
        if case .advice(let text, _)? = probe.butlerLine() { check(text == said, "and stays in the list for as long as it is true") }
        else { check(false, "and stays in the list for as long as it is true") }
        probe.bubble = nil
        probe.quotas[.codex] = week(88, 3 * 86400)
        step(probe, 3)
        check(probe.bubble == nil, "the same thing is said once")
        probe.offer = Proposal(app: codex.id, name: codex.label, task: "自检", why: nil)
        probe.quotas[.codex] = week(96, 3 * 86400)
        step(probe)
        let waited = probe.bubble == nil
        probe.offer = nil
        step(probe)
        check(waited && probe.bubble?.text.contains("96%") == true && probe.quotaBrief(codex)?.level == .critical,
              "nearly used up is said again, once no proposal has the place")
        probe.bubble = nil
        probe.quotas[.codex] = week(3, -60)
        step(probe)
        check(probe.advice.isEmpty && probe.quotaBrief(codex) == nil && probe.quotaDetails(codex) == nil,
              "a window that has reset since is no longer shown")
    } else { print("SKIP limit wording - Codex is not in the default list on this Mac") }

    // MARK: A rest, a notice, and a quit, on the test apps only

    guard await open(one), await open(two) else { await finish("Cannot open the test apps"); return }
    await pause(0.8)
    let defaults = ScratchDefaults()
    let history = folder.appendingPathComponent("usage.sqlite")
    let model = Desk(preferences: defaults, usage: history)
    model.clients = fixtures
    model.live = true
    model.time = clock
    // The first test app stands in for a client whose turns can be seen.
    model.showsWork = { $0.id == one.id }
    check(model.setRecording(true), "history is on for the check, in a temporary file")
    let controller = BallController(desk: model, preferences: defaults)
    controller.present()
    await pause(0.5)
    model.expanded = false
    func sync() { model.updateRunning(Set(fixtures.filter { app($0)?.isTerminated == false }.map(\.id))) }
    sync()
    model.setButler(true)
    model.setIdleHours(3)
    check(model.idleHours == 4, "only the offered lengths of rest are taken")
    model.setIdleHours(1)
    model.setRetires(two, true)
    model.setRetires(one, true)
    check(model.retirees == [one.id] && defaults.stringArray(forKey: Desk.retireKey) == [one.id] && defaults.integer(forKey: Desk.idleKey) == 1,
          "leave to quit is given per app, and remembered")
    step(model, 119)
    check(model.closing == nil && model.restLine(two) == nil && model.quiet[one.id] == 59, "nothing is said before the hour is up")
    step(model, 2)
    let first = model.closing
    check(first?.id == one.id && first?.quiet ?? 0 >= 3600 && model.butlerLine() == first.map(ButlerLine.closing),
          "after an hour of rest the app with leave gets a notice")
    check(model.restLine(two)?.hasSuffix("没到前台") == true && model.restLine(one)?.hasPrefix("已闲置 1 小时") == true,
          "rows say what is known: one has rested, the other has only not been in front")
    await pause(0.4)
    let warning = controller.warning
    check(warning.isVisible && !warning.isKeyWindow && !controller.bubble.isVisible, "the notice is up beside the ball and does not take the keyboard")
    if let screen = controller.ball.screen {
        let disc = controller.ball.frame.insetBy(dx: BallPlacement.inset, dy: BallPlacement.inset)
        check(screen.visibleFrame.contains(warning.frame) && warning.frame.maxX <= disc.minX, "it sits where the list opens")
    }
    func height(_ name: String) -> CGFloat {
        NSHostingView(rootView: ClosingView(desk: model, closing: Closing(id: "", name: name, quiet: 3600, at: Date()))).fittingSize.height
    }
    check(height("An App Whose Name Goes On Beyond The Width Of The List") > height("Fixture") + 10, "a long name gets its second line")
    if let image = await renderPreview(ClosingView(desk: model, closing: first ?? Closing(id: "", name: "", quiet: 0, at: Date())).padding(12)) {
        try? image.write(to: root.appendingPathComponent("preview-butler-notice.png"))
    }
    controller.setHidden(true)
    await pause(0.3)
    check(warning.isVisible && !controller.ball.isVisible, "hiding the ball does not hide the notice")
    controller.setHidden(false)
    await pause(0.3)
    model.bubble = Note("任务已复制，在 FixtureTwo 里粘贴后发送")
    await pause(0.3)
    let ahead = controller.bubble.isVisible && !warning.isVisible
    model.offer = Proposal(app: two.id, name: two.label, task: "自检", why: nil)
    await pause(0.1)
    let kept = controller.bubble.isVisible && !controller.offer.isVisible
    check(await eventually(8) { warning.isVisible } && ahead && !controller.bubble.isVisible && model.closing == first,
          "a note on what was just done is said first, and then the notice is back")
    check(kept && !controller.offer.isVisible, "a proposal that comes meanwhile takes the place of neither")
    model.offer = nil
    model.bubble = Note("任务已复制，在 FixtureTwo 里粘贴后发送")
    await pause(0.2)
    controller.setHidden(true)
    await pause(0.2)
    check(warning.isVisible && !controller.bubble.isVisible && !controller.ball.isVisible, "hiding the ball meanwhile brings it back at once")
    controller.setHidden(false)
    await pause(0.2)
    step(model, 5)
    check(model.closing == first && app(one)?.isTerminated == false && warning.isVisible,
          "the notice gives the app five minutes, and it is still open half way")

    // "Not now" is pressed for real, on a panel that is not the key window.
    func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }
    func click(_ window: NSWindow, at point: CGPoint) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
            NSApp.postEvent(event, atStart: false)
            await pause(0.08)
        }
        await pause(0.3)
    }
    if let button = warning.contentView.map({ views(NSButton.self, in: $0) })?.first {
        await click(warning, at: button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil))
    } else {
        await click(warning, at: CGPoint(x: warning.frame.width - 36, y: warning.frame.height / 2))
    }
    check(model.closing == nil && model.quiet[one.id] == 0 && !warning.isVisible, "a click on its button keeps the app and takes the notice down")
    step(model, 118)
    check(model.closing == nil && app(one)?.isTerminated == false, "a kept app gets a whole hour again")
    step(model, 3)
    check(model.closing?.id == one.id, "and then a new notice")

    // The list says the same under its task row, and the notice makes way for it.
    model.expanded = true
    await pause(0.4)
    check(!warning.isVisible && controller.list.isVisible && model.butlerLine() == model.closing.map(ButlerLine.closing),
          "with the list open, the notice is a line in the list")
    if let image = await renderPreview(ListView(desk: model)) { try? image.write(to: root.appendingPathComponent("preview-butler-closing.png")) }
    model.expanded = false
    await pause(0.4)
    check(warning.isVisible, "and comes back beside the ball when the list closes")

    // Anything that ends the rest, or the leave, takes the notice down.
    model.setIdleHours(2)
    check(model.closing == nil, "asking for a longer rest takes the notice back")
    model.setIdleHours(1)
    check(model.closing?.id == one.id, "the shorter rest brings it up again")
    model.setRetires(one, false)
    check(model.closing == nil && model.retirees.isEmpty, "so does taking the leave back")
    model.setRetires(one, true)
    _ = model.updateFocus(one.id)
    step(model)
    check(model.closing == nil && model.quiet[one.id] == 0 && model.stateLine(one).hasPrefix("在前台"), "an app that comes to the front is in use")
    _ = model.updateFocus(nil)
    step(model, 60)
    check(model.closing == nil && model.quiet[one.id] == 29, "and its rest starts from nothing")

    // The last look: an app that is in front when its time is up is not quit,
    // even if the model has not heard yet that it came forward.
    let second = until(model, 70) { model.closing != nil }
    model.show(one)
    check(await eventually { app(one)?.isActive == true }, "the first test app is brought to the front")
    _ = await eventually { model.opening == nil }
    let passed = until(model, 15) { model.closing == nil }
    await pause(1.0)
    check(second && passed && app(one)?.isTerminated == false && model.quiet[one.id] == 0 && model.retired.isEmpty,
          "an app found in front at the last moment is left alone")

    // Now for real: the app rests behind the other one, the notice runs out, and it is asked to quit.
    model.show(two)
    check(await eventually { app(two)?.isActive == true }, "the second test app takes the front")
    _ = await eventually { model.opening == nil }
    check(until(model, 130) { model.closing != nil } && model.closing?.id == one.id, "the resting app gets its notice")
    let third = model.closing
    step(model, 8)
    check(model.closing == third && app(one)?.isTerminated == false, "it is not quit before the notice runs out")
    step(model, 3)
    check(await eventually { app(one) == nil || app(one)?.isTerminated == true }, "when it runs out, the app quits")
    check(app(two)?.isTerminated == false, "the app without leave stays open")
    check(model.closing == nil && model.bubble?.text.contains("已请它退出") == true, "a note says that it was asked to quit")
    await pause(0.4)
    check(controller.bubble.isVisible && !warning.isVisible, "the note takes the place of the notice")
    sync()
    check(model.retired == [one.id] && model.stateLine(one) == "闲置后已退出" && !model.running.contains(one.id),
          "its row says why it is closed")
    if let image = await renderPreview(ListView(desk: model)) { try? image.write(to: root.appendingPathComponent("preview-butler-retired.png")) }
    step(model, 200)
    check(model.closing == nil && app(two)?.isTerminated == false, "an app that is not open is not given a notice")
    guard await open(one) else { await finish("Cannot reopen the first test app"); return }
    await pause(0.6)
    sync()
    check(model.retired.isEmpty && model.stateLine(one) != "闲置后已退出", "opening it again clears that")

    // By hand, from a row or the window: the same polite request.
    let bystander = Desk(preferences: ScratchDefaults())
    bystander.clients = fixtures
    bystander.quit(two)
    await pause(0.8)
    check(app(two)?.isTerminated == false, "a model that is not live quits nothing")
    model.quit(two)
    check(await eventually { app(two) == nil || app(two)?.isTerminated == true }, "quitting by hand asks the app to quit")
    sync()
    check(model.retired.isEmpty, "an app quit by hand is not said to have been quit for resting")

    // The history has a line for the quit that the butler asked for, and the week's sums count it.
    model.recorder.close()
    let lines = ((try? UsageStore(file: history).events()) ?? []).map { event -> String in
        event.kind.rawValue + (event.app == one.id ? " one" : event.app == two.id ? " two" : "")
    }
    _ = model.recorder.open()
    let asked = lines.firstIndex(of: "app.retire one"), gone = lines.lastIndex(of: "app.quit one")
    check(lines.filter { $0 == "app.retire one" }.count == 1 && asked != nil && gone != nil && asked! < gone!
          && !lines.contains("app.retire two") && lines.contains("app.quit two"),
          "the history notes the one quit the butler asked for, before the app is seen gone")
    model.loadWeek()
    check(await eventually { model.week != nil } && model.week?.apps[one.id]?.retired == 1 && model.week?.apps[two.id]?.retired == 0,
          "and the week's sums count it")
    check(model.week?.apps[one.id].map(model.weekLine)?.contains("闲置后退出 1 次") == true, "in words too")

    // MARK: The timer's own path, for a few seconds

    let timedDefaults = ScratchDefaults()
    timedDefaults.set(true, forKey: Desk.butlerKey)
    let timed = Desk(preferences: timedDefaults)
    timed.clients = fixtures
    timed.start()
    check(timed.butler, "a later launch finds the butler switched on")
    check(await eventually(8) { timed.quiet[one.id] != nil && timed.memory[one.id] ?? 0 > 0 },
          "left to its timer, it counts the open app's rest and reads its memory")
    print("test app memory:", timed.memoryLine(one) ?? "none", "- own process:", Wording.memory(MemoryProbe.footprints(["self": getpid()])["self"] ?? 0))
    check(MemoryProbe.footprints(["self": getpid()])["self"] ?? 0 > 4 * 1_048_576 && MemoryProbe.footprints([:]).isEmpty
          && MemoryProbe.footprints(["gone": 99_999_999])["gone"] == 0, "memory is read for live processes only")
    timed.setButler(false)

    // MARK: The week in sums, from a history made for the check

    let weekFile = folder.appendingPathComponent("week.sqlite")
    let now = Date()
    func event(_ kind: UsageEvent.Kind, _ hoursAgo: Double, _ app: String? = nil, _ session: String? = nil, proposed: String? = nil) -> UsageEvent {
        UsageEvent(kind, at: now.addingTimeInterval(-hoursAgo * 3600), app: app, session: session, proposed: proposed)
    }
    // A sitting ten days ago is outside the week. One three days ago is inside.
    let sittings = [
        event(.recordingStarted, 240), event(.appOpened, 240, one.id), event(.focus, 240, one.id), event(.turnEnded, 239, one.id, "old"),
        event(.recordingStopped, 238),
        event(.recordingStarted, 72), event(.appOpened, 72, one.id), event(.appOpened, 72, two.id), event(.focus, 72, one.id),
        event(.turnStarted, 71.5, one.id, "a"), event(.approvalAsked, 71.4, one.id, "a"), event(.answered, 71.2, one.id, "a"),
        event(.turnEnded, 71, one.id, "a"), event(.picked, 70.95, one.id), event(.dispatched, 70.9, two.id, proposed: one.id), event(.focus, 70, two.id),
        event(.turnStarted, 69.9, one.id, "b"), event(.turnEnded, 69.5, one.id, "b"), event(.focus, 69, one.id),
        event(.screenOff, 68), event(.screenOn, 60), event(.focus, 59), event(.appQuit, 58, two.id), event(.recordingStopped, 52)
    ]
    do {
        try UsageStore(file: weekFile).append(sittings)
    } catch { check(false, "the made-up history could be written") }
    let reader = Desk(preferences: ScratchDefaults(), usage: weekFile)
    reader.clients = fixtures
    reader.loadWeek(now: now)
    check(await eventually { reader.week != nil }, "a week is summed from a history that is not being kept right now")
    if let week = reader.week, let a = week.apps[one.id], let b = week.apps[two.id] {
        check(abs(week.covered - 20 * 3600) < 1 && a.turns == 2 && abs(a.working - 0.9 * 3600) < 1 && a.asks == 1 && a.answered == 1
              && abs(a.waited - 720) < 1 && abs(a.front - 4 * 3600) < 1 && abs(a.open - 20 * 3600) < 1,
              "it counts the sitting inside the week and leaves the older one out")
        check(a.seen == 1 && abs(a.unseen - 1800) < 1 && b.dispatches == 1 && abs(b.front - 3600) < 1 && abs(b.open - 14 * 3600) < 1,
              "results left waiting, hand-overs and time in front are each put to their app")
        let rows = reader.weekRows(week)
        check(rows.map(\.id) == [one.id, two.id] && reader.weekLine(a) == "2 个回合，共处理 54 分钟 · 停下来问你 1 次，平均等 12 分钟 · 结果平均 30 分钟后才看 · 大脑提议 1 次 · 被你改交给 \(two.label) 1 次"
              && reader.weekLine(b) == "派活 1 次", "each app's week reads as one line")
        check(week.findings.map(reader.finding) == ["用得最多的是 \(one.label)，在前台 4 小时"], "what stands out is said in a sentence")
    } else { check(false, "the week has both test apps") }
    let empty = Desk(preferences: ScratchDefaults(), usage: folder.appendingPathComponent("none.sqlite"))
    empty.week = reader.week
    empty.loadWeek()
    check(await eventually { empty.week == nil } && !fm.fileExists(atPath: folder.appendingPathComponent("none.sqlite").path),
          "with no history there is no week, and asking for one creates no file")

    // MARK: The window

    let keeper = DeskWindow(desk: model, remembers: false)
    keeper.show(.butler)
    await pause(0.8)
    if let window = keeper.window, let content = window.contentView {
        windows.append(window)
        check(window.isVisible && window.title == "Harness Desk" && window.styleMask.contains([.titled, .closable, .resizable]) && !(window is NSPanel),
              "the butler has its place in an ordinary window")
        if let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: root.appendingPathComponent("preview-butler-live.png"))
        }
        let toggles = views(NSSwitch.self, in: content)
        if let master = toggles.first {
            master.performClick(nil)
            await pause(0.4)
            let off = !model.butler && !defaults.bool(forKey: Desk.butlerKey)
            views(NSSwitch.self, in: content).first?.performClick(nil)
            await pause(0.4)
            check(off && model.butler && defaults.bool(forKey: Desk.butlerKey), "its switch turns the butler off and on")
        } else { print("SKIP the switch - it is not a control this check can press") }
        // A box shows its state by what it draws. A push button and a menu do not.
        let boxes = views(NSButton.self, in: content).filter {
            !($0 is NSPopUpButton) && ($0.cell as? NSButtonCell)?.showsStateBy.contains(.contentsCellMask) == true
        }
        if let box = boxes.first {
            // This box takes mouse events, not an action, so it is clicked the way the notice's button was.
            let before = model.retirees
            let spot = box.convert(CGPoint(x: box.bounds.midX, y: box.bounds.midY), to: nil)
            await click(window, at: spot)
            // A window that was not the key window may keep the first click for itself.
            if model.retirees == before { await click(window, at: spot) }
            check(model.retirees != before && defaults.stringArray(forKey: Desk.retireKey) == model.retirees.sorted() && boxes.count == 1,
                  "the one app that may be quit has a box for it, and a click on the box takes the leave back")
        } else { print("SKIP the leave box - this check cannot find it") }
        if let lengths = views(NSPopUpButton.self, in: content).first, let item = lengths.item(withTitle: "2 小时") {
            lengths.select(item)
            if let action = lengths.action { NSApp.sendAction(action, to: lengths.target, from: lengths) }
            item.menu?.performActionForItem(at: lengths.indexOfSelectedItem)
            await pause(0.4)
            check(model.idleHours == 2 && defaults.integer(forKey: Desk.idleKey) == 2, "the length of rest is chosen from its menu")
        } else { print("SKIP the length menu - it is not a control this check can press") }
        window.close()
    } else { check(false, "the butler window opens") }

    // MARK: Pictures with made-up figures, for a look by eye

    // This model has the user's apps in it. It is not live and is never started.
    let shown = Desk(preferences: ScratchDefaults())
    shown.butler = true
    shown.quotas[.codex] = Quota(windows: [
        Quota.Window(minutes: 300, used: 38, resets: now.addingTimeInterval(2.2 * 3600)),
        Quota.Window(minutes: 10080, used: 86, resets: now.addingTimeInterval(2.6 * 86400))
    ], plan: "plus", asOf: now.addingTimeInterval(-1500))
    let ids = shown.clients.map(\.id)
    shown.running = Set(ids)
    for source in Source.allCases { shown.reports[source] = calm }
    shown.quiet = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, [12, 310, 0, 95, 505, 1500][$0 % 6]) })
    shown.memory = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, UInt64([1433, 2210, 640, 3120, 180, 95][$0 % 6]) * 1_048_576) })
    shown.advice = shown.quotas[.codex].map { Advice.about($0, app: Source.codex.rawValue, now: now) } ?? []
    if ids.count >= 2 {
        let a = ids[0], b = ids[1]
        shown.week = UsageReport([
            event(.recordingStarted, 150), event(.appOpened, 150, a), event(.appOpened, 150, b), event(.focus, 150, a),
            event(.turnStarted, 149, a, "s1"), event(.approvalAsked, 148.9, a, "s1"), event(.answered, 148.7, a, "s1"),
            event(.turnEnded, 148, a, "s1"), event(.picked, 147.1, a), event(.dispatched, 147, b, proposed: a), event(.focus, 146.8, b), event(.focus, 146.5, a),
            event(.picked, 146.3, a), event(.dispatched, 146.2, ids.last, proposed: a), event(.picked, 146.1, b), event(.dispatched, 146.1, b, proposed: b),
            event(.turnStarted, 146, b, "s2"), event(.turnEnded, 145, b, "s2"), event(.read, 143, b),
            event(.turnStarted, 140, a, "s3"), event(.questionAsked, 139.8, a, "s3"), event(.answered, 139.5, a, "s3"),
            event(.turnEnded, 139, a, "s3"), event(.focus, 138), event(.focus, 120, a), event(.screenOff, 118),
            event(.screenOn, 100), event(.retired, 90, b), event(.appQuit, 90, b), event(.focus, 60), event(.recordingStopped, 30)
        ], from: now.addingTimeInterval(-7 * 86400), to: now, live: false)
    }
    for (name, view) in [("butler-list", AnyView(ListView(desk: shown))),
                         ("butler-window", AnyView(ButlerView(desk: shown).frame(width: 540, height: 1500)))] {
        if let image = await renderPreview(view) { try? image.write(to: root.appendingPathComponent("preview-\(name).png")) }
    }
    shown.setButler(false)
    if let image = await renderPreview(ButlerView(desk: shown).frame(width: 540, height: 620)) {
        try? image.write(to: root.appendingPathComponent("preview-butler-off.png"))
    }
    timed.stop()
    model.stop()
    await finish(failures == 0 ? "PASS" : "FAILURES: \(failures)")
}
#endif
