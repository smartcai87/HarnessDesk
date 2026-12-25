#if DEBUG
import AppKit
import SwiftUI
import HarnessCore

/// Hands tasks to the two local test applications and to nothing else: through a
/// link of their own, and through a clipboard made for the check. The user's
/// apps, clipboard, preferences and history are left alone.
@MainActor
func runHandoffSmoke() async {
    let fm = FileManager.default
    let defaults = ScratchDefaults()
    let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build")
    let folder = fm.temporaryDirectory.appendingPathComponent("dev.smart.HarnessDesk.handoff-test." + UUID().uuidString)
    let history = folder.appendingPathComponent("usage.sqlite")
    let board = NSPasteboard(name: NSPasteboard.Name("dev.smart.HarnessDesk.check." + UUID().uuidString))
    let untouched = NSPasteboard.general.changeCount
    func received(_ name: String) -> URL { root.appendingPathComponent(name + ".link") }
    func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    var failures = 0
    func check(_ condition: Bool, _ label: String) {
        print(condition ? "OK" : "FAIL", label)
        if !condition { failures += 1 }
    }
    func running(_ client: Client) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: client.id).first
    }
    /// Waits for it to come true, for as long as a slow launch may take.
    func eventually(_ seconds: Double = 6, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            await pause(0.1)
        }
        return condition()
    }
    func front() -> String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none" }
    var fixtures = [Client]()
    // Not in a `defer`: that would not run once the app is told to quit.
    func finish(_ verdict: String) async {
        for client in fixtures { running(client)?.terminate() }
        board.releaseGlobally()
        try? fm.removeItem(at: folder)
        for name in ["FixtureOne", "FixtureTwo"] { try? fm.removeItem(at: received(name)) }
        await Interrupted.handBack()
        print(verdict)
        if failures > 0 { exit(1) }
        NSApp.terminate(nil)
    }
    for name in ["FixtureOne", "FixtureTwo"] {
        try? fm.removeItem(at: received(name))
        guard let client = Client(root.appendingPathComponent(name + ".app")),
              client.id == "dev.smart.HarnessDesk.Test." + name, client.running == nil else {
            await finish("SKIP - run Scripts/fixtures.sh first, and close any test app left open"); return
        }
        fixtures.append(client)
    }
    let one = fixtures[0], two = fixtures[1]
    // The first test app is left closed: a link has to be able to start its app.
    let quiet = NSWorkspace.OpenConfiguration()
    quiet.addsToRecentItems = false
    quiet.activates = false
    guard (try? await NSWorkspace.shared.openApplication(at: two.url, configuration: quiet)) != nil else {
        await finish("Cannot open the second test app"); return
    }
    await pause(0.6)

    // A model that is not live hands nothing over.
    let idle = Desk(preferences: ScratchDefaults())
    idle.clients = fixtures
    idle.pasteboard = board
    idle.task = "不该出现"
    idle.dispatch()
    await pause(0.3)
    check(board.string(forType: .string) == nil && idle.task == "不该出现" && idle.handed == nil,
          "a model that is not live hands nothing over")

    let link = DraftLink("harnessdesk-check://new", field: "prompt")
    let model = Desk(preferences: defaults, usage: history)
    // The app that takes a draft is listed second, and is still the first choice.
    model.clients = [two, one]
    model.pasteboard = board
    model.draftLink = { $0.id == one.id ? link : nil }
    model.live = true
    check(model.setRecording(true), "history is on for the check, in a temporary file")
    let controller = BallController(desk: model, preferences: defaults)
    let list = controller.list
    controller.present()
    await pause(0.6)
    check(model.target?.id == one.id, "the first choice is an app that takes a draft")
    let editor = list.firstResponder as? NSTextView
    check(model.expanded && list.isKeyWindow && editor != nil, "the open list puts the caret in the task line")

    // Typed text reaches the model, and Return hands it over.
    let first = "派活自检 1：C++ & C#，100% #2？\n第二行"
    editor?.insertText(first, replacementRange: NSRange(location: NSNotFound, length: 0))
    await pause(0.3)
    check(model.task == first, "what is typed in the list is the task")
    func press(_ code: UInt16, _ characters: String) async {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: list.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        NSApp.postEvent(event, atStart: false)
        await pause(0.1)
    }
    await press(36, "\r")
    func arrived(_ name: String) -> String? {
        guard let data = try? Data(contentsOf: received(name)), let text = String(data: data, encoding: .utf8),
              let value = text.components(separatedBy: "?prompt=").last, text.hasPrefix("harnessdesk-check://new?prompt=")
        else { return nil }
        return value.removingPercentEncoding
    }
    check(await eventually { arrived("FixtureOne") == first }, "Return hands the task to the app as a link, character for character")
    check(await eventually { running(one)?.isActive == true }, "the link starts a closed app and brings it forward")
    await pause(0.5)
    check(!NSRunningApplication.current.isActive && front() == one.id, "Harness Desk stays in the background")
    check(model.task.isEmpty && model.handed == Handed(task: first, name: one.label, pasted: false, at: model.handed?.at ?? .distantPast),
          "the line is cleared and the task is kept for copying")
    check(!model.expanded && !list.isVisible, "the list closes after the hand-over")
    check(model.bubble?.text.contains("已填入") == true && controller.bubble.isVisible && !controller.bubble.isKeyWindow,
          "a note beside the ball says the task waits in a new session")
    if let screen = controller.ball.screen {
        let note = controller.bubble.frame, disc = controller.ball.frame.insetBy(dx: BallPlacement.inset, dy: BallPlacement.inset)
        check(screen.visibleFrame.contains(note) && note.maxX <= disc.minX && abs(note.midY - disc.midY) <= 1 && note.height < 40,
              "the note is one line beside the ball")
        print("note", note, "disc", disc)
        // Words that take three lines. The panel has to grow with them, or the first and the last are cut off.
        let said = model.bubble
        model.bubble = Note("Codex · 把订单导出改成按月分文件 等待授权：运行 npm run export -- --from 2026-01-01 --to 2026-01-31 --out build/orders-january.csv",
                            about: Pending(.codex, session: "", .approval, since: Date()))
        await pause(0.3)
        let long = controller.bubble.frame
        check(long.width == BallPlacement.listWidth && long.height > 55 && screen.visibleFrame.contains(long) && long.maxX <= disc.minX,
              "a long note is as high as its three lines")
        print("long note", long)
        model.bubble = said
        await pause(0.2)
    }
    check(board.string(forType: .string) == nil, "a task that went by link stays off the clipboard")

    // The longest task a link is trusted with goes through whole. One more character does not go by link.
    let long = String(repeating: "长", count: link.limit - 1) + "尾"
    model.task = long
    model.dispatch()
    check(await eventually { arrived("FixtureOne") == long }, "a task of \(link.limit) characters arrives whole")
    model.task = long + "多"
    model.dispatch()
    check(await eventually { model.handed?.pasted == true } && arrived("FixtureOne") == long && board.string(forType: .string) == long + "多",
          "a longer one goes to the clipboard instead")

    // An app without a link: the task is copied and the app comes forward.
    model.aim(at: two)
    check(model.target?.id == two.id && defaults.string(forKey: "dispatchTarget") == two.id, "the chosen app is remembered")
    model.expanded = true
    await pause(0.4)
    check(!controller.bubble.isVisible && model.bubble == nil, "opening the list takes the note away")
    check(list.isKeyWindow && list.firstResponder is NSTextView, "the caret is back in the task line each time the list opens")
    let second = "派活自检 2：没有链接的应用"
    model.task = "  \n" + second + " \n"
    model.dispatch()
    check(await eventually { running(two)?.isActive == true } && !fm.fileExists(atPath: received("FixtureTwo").path),
          "an app without a link comes forward and is sent none")
    check(board.string(forType: .string) == second, "its task is copied instead, trimmed")
    check(model.task.isEmpty && model.handed?.task == second && model.handed?.pasted == true && model.bubble?.text.contains("已复制") == true,
          "the note says to paste it there")

    // The usual case: the app is open somewhere behind, and the link brings it forward.
    let third = "派活自检 3：后台的应用"
    model.aim(at: one)
    model.task = third
    // A second Return before the first hand-over lands must not hand the task over twice.
    model.dispatch()
    model.dispatch()
    check(await eventually { arrived("FixtureOne") == third }, "an app that is open behind gets the link")
    check(await eventually { running(one)?.isActive == true && front() == one.id }, "and comes forward with it")
    model.aim(at: two)
    model.task = second
    model.dispatch()
    check(await eventually { running(two)?.isActive == true && model.handed?.task == second }, "an app that is open behind comes forward for a copied task")

    // Pictures of the row after a hand-over, with a task being typed, and of the note, for a look by eye.
    for (name, typed) in [("handed", ""), ("typing", "把登录页的报错修掉，改完跑一遍测试，再把改动列给我")] {
        model.task = typed
        if let image = await renderPreview(ListView(desk: model)) {
            try? image.write(to: root.appendingPathComponent("preview-\(name).png"))
        }
    }
    model.task = ""
    if let image = await renderPreview(BubbleView(note: model.bubble ?? Note("")).padding(12)) {
        try? image.write(to: root.appendingPathComponent("preview-note.png"))
    }

    // The last task can be copied again, and is forgotten after a while.
    board.clearContents()
    board.setString("别的内容", forType: .string)
    model.expanded = true
    await pause(0.4)
    model.copyHanded()
    await pause(0.3)
    check(board.string(forType: .string) == second, "the last task can be copied again")
    check(!list.isVisible && controller.bubble.isVisible && model.bubble?.text.contains("已复制上一条") == true,
          "the list makes way for the note that says so")
    model.forgetHanded(now: Date().addingTimeInterval(Desk.keepsHanded - 5))
    let stillKept = model.handed != nil
    model.forgetHanded(now: Date().addingTimeInterval(Desk.keepsHanded + 5))
    check(stillKept && model.handed == nil, "it is forgotten after ten minutes")

    // Nothing to hand over.
    let before = board.changeCount
    model.task = " \n "
    model.dispatch()
    await pause(0.4)
    check(board.changeCount == before && model.handed == nil, "blank text is not a task")

    // The history has one line per hand-over, and none of the words.
    model.stop()
    let events = (try? UsageStore(file: history).events()) ?? []
    let lines = events.filter { $0.kind == .dispatched }.map { $0.app == one.id ? "one" : ($0.app == two.id ? "two" : "?") }
    check(lines == ["one", "one", "one", "two", "one", "two"] && !events.contains { $0.kind == .switched },
          "the history has one line for each hand-over, and one for a Return pressed twice")
    let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    let stored = files.reduce(Data()) { $0 + ((try? Data(contentsOf: $1)) ?? Data()) }
    check(!files.isEmpty && ["派活自检", "没有链接", "长长长"].allSatisfy { stored.range(of: Data($0.utf8)) == nil },
          "no word of a task is in the history")
    // Something copied by hand during the check also moves the count. Only a task of ours there is a failure.
    let mine = NSPasteboard.general.changeCount != untouched
        && [first, second, third, long, long + "多"].contains(NSPasteboard.general.string(forType: .string) ?? "")
    check(!mine, "the user's own clipboard was not written")

    // The note leaves by itself.
    await pause(6.5)
    check(model.bubble == nil && !controller.bubble.isVisible, "the note leaves by itself")
    controller.setHidden(true)

    // A note about a waiting session leads to it. The test apps stand in for two
    // clients here: one has a link for a session, the other has none. A third
    // stands for an app that is gone by the time it is asked for. macOS is not
    // asked for that one: it would put up a window of its own.
    try? fm.removeItem(at: received("FixtureOne"))
    let places = ScratchDefaults(), trips = folder.appendingPathComponent("trips.sqlite")
    places.set(0.4, forKey: "ballLift")
    let lost = folder.appendingPathComponent("Gone.app"), inside = lost.appendingPathComponent("Contents")
    try? fm.createDirectory(at: inside, withIntermediateDirectories: true)
    (try? PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "dev.smart.HarnessDesk.Test.Gone", "CFBundlePackageType": "APPL"],
                                         format: .xml, options: 0)).map { try? $0.write(to: inside.appendingPathComponent("Info.plist")) }
    guard var gone = Client(lost) else { await finish("Cannot make the app that is gone"); return }
    try? fm.removeItem(at: lost)
    var linked = one, plain = two
    linked.source = .codex
    plain.source = .antigravity
    gone.source = .deepSeek
    let visits = Desk(preferences: ScratchDefaults(), usage: trips, home: folder.appendingPathComponent("nobody"))
    visits.clients = [plain, linked, gone]
    visits.sessionLink = { $0.source == .codex ? URL(string: "harnessdesk-check://threads/" + $0.session) : nil }
    visits.live = true
    visits.inbox = true
    check(visits.setRecording(true), "history is on for the visits too")
    let side = BallController(desk: visits, preferences: places)
    side.present()
    func shown(_ name: String) -> String? { try? String(contentsOf: received(name), encoding: .utf8) }
    func waits(_ source: Source, _ session: String) -> Pending {
        Pending(source, session: session, .question, since: Date(), brief: Brief(title: "补金额校验"))
    }
    func click(_ window: NSWindow, at point: CGPoint? = nil) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point ?? CGPoint(x: window.frame.width / 2, y: window.frame.height / 2),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
            NSApp.postEvent(event, atStart: false)
            await pause(0.05)
        }
    }
    visits.take([])
    visits.take([waits(.codex, "s-1")])
    await pause(0.6)
    check(side.bubble.isVisible && visits.bubble?.item?.session == "s-1" && !NSRunningApplication.current.isActive,
          "a waiting session is said beside the ball")
    await click(side.bubble)
    check(await eventually { shown("FixtureOne") == "harnessdesk-check://threads/s-1" && front() == one.id },
          "a click on the note brings its app forward and hands it the session's link")
    check(await eventually(2) { visits.bubble == nil && !side.bubble.isVisible } && !NSRunningApplication.current.isActive,
          "the note goes, and Harness Desk stays in the background")
    // The history has its line when macOS answers, which may take longer than the switch.
    _ = await eventually { visits.opening == nil }
    visits.take([waits(.codex, "s-1"), waits(.antigravity, "s-2")])
    await pause(0.6)
    check(visits.bubble?.item?.session == "s-2", "the next one is said in its turn")
    await click(side.bubble)
    check(await eventually { front() == two.id && visits.opening == nil } && shown("FixtureTwo") == nil,
          "an app without such a link is only brought forward")
    _ = await eventually { visits.bubble == nil }
    visits.take([waits(.codex, "s-1"), waits(.antigravity, "s-2"), waits(.deepSeek, "s-3")])
    await pause(0.6)
    let last = visits.bubble?.item?.session
    await click(side.bubble)
    let told = await eventually(1) { visits.bubble?.text.contains("打开失败") == true }
    await pause(1)
    check(last == "s-3" && told && visits.bubble?.item == nil && side.bubble.isVisible && side.bubble.ignoresMouseEvents,
          "an app that is not there any more is said beside the ball at once, and the words stay up")
    // The button in the window does the same as the note.
    try? fm.removeItem(at: received("FixtureOne"))
    let page = FloatingPanel.make(CGSize(width: 440, height: 160), keyable: false)
    page.contentView = ClickThroughHosting(rootView: PendingRow(desk: visits, item: waits(.codex, "s-4"), now: Date()).frame(width: 440))
    page.orderFrontRegardless()
    await pause(0.4)
    func buttons(in view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons) }
    let go = page.contentView.map(buttons)?.first { $0.isBordered && !($0 is NSPopUpButton) }
    await click(page, at: go.map { $0.convert(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: nil) })
    check(await eventually { shown("FixtureOne") == "harnessdesk-check://threads/s-4" && visits.opening == nil },
          "the button in the waiting list hands over the session's link too")
    page.orderOut(nil)
    visits.stop()
    let went = ((try? UsageStore(file: trips).events()) ?? []).filter { $0.kind == .switched }
    check(went.map(\.app) == [one.id, two.id, one.id] && went.map(\.session) == ["s-1", nil, "s-4"],
          "the history names the session whose link was handed over, and leaves out an opening that failed")
    side.setHidden(true)
    await finish(failures == 0 ? "PASS" : "FAILURES: \(failures)")
}
#endif
