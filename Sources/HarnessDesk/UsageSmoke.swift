#if DEBUG
import AppKit
import HarnessCore

/// Walks a model through a stretch of use and reads back what was kept. The
/// history lives in a temporary folder and the preferences are isolated. The
/// model is not live, so no listed app is opened or switched to.
@MainActor
func runUsageSmoke() async {
    let fm = FileManager.default
    let defaults = ScratchDefaults()
    let folder = fm.temporaryDirectory.appendingPathComponent("dev.smart.HarnessDesk.usage-test." + UUID().uuidString)
    let file = folder.appendingPathComponent("usage.sqlite")
    // Not in a `defer`: that would not run once the app is told to quit.
    func tidy() { try? fm.removeItem(at: folder) }
    var failures = 0
    func check(_ condition: Bool, _ label: String) {
        print(condition ? "OK" : "FAIL", label)
        if !condition { failures += 1 }
    }
    let model = Desk(preferences: defaults, usage: file)
    guard let watched = model.clients.first(where: { $0.source != nil }), let source = watched.source,
          let other = model.clients.first(where: { $0.id != watched.id }) else {
        print("SKIP: needs two listed apps, one of them a supported client")
        tidy()
        NSApp.terminate(nil)
        return
    }
    /// What the file holds once every pending write has landed.
    func kept(_ desk: Desk? = nil) -> [String] {
        (desk ?? model).recorder.close()
        let events = (try? UsageStore(file: file).events()) ?? []
        _ = (desk ?? model).recorder.open()
        return events.map { event in
            let app = event.app.map { $0 == watched.id ? "watched" : ($0 == other.id ? "other" : "?") }
            return [event.kind.rawValue, app].compactMap { $0 }.joined(separator: " ")
        }
    }
    var result = Report()
    result.count = 2

    check(!model.recording && !defaults.bool(forKey: Desk.recordingKey), "history is off until it is switched on")
    _ = model.updateFocus(watched.id)
    model.updateRunning([watched.id])
    model.reports[source] = result
    model.read()
    model.recorder.expire()
    model.recorder.close()
    check(!fm.fileExists(atPath: folder.path), "nothing is written while it is off")

    check(model.setRecording(true) && model.recording && defaults.bool(forKey: Desk.recordingKey), "switching it on is remembered")
    check(kept() == ["record.start", "app.open watched", "focus watched"], "a history opens with what is true at that moment")
    let mode = (try? fm.attributesOfItem(atPath: file.path)[.posixPermissions]) as? Int
    check(mode == 0o600, "the file is private to the user")

    _ = model.updateFocus("com.apple.finder")
    _ = model.updateFocus("com.apple.finder")
    model.updateRunning([watched.id, other.id])
    _ = model.updateFocus(other.id)
    model.updateRunning([other.id])
    model.reports[source] = result
    model.read(watched)
    model.read(watched)
    check(Array(kept().dropFirst(3)) == ["focus", "app.open other", "focus other", "app.quit watched", "read watched"],
          "focus, running apps and marking as read are noted once each")

    check(model.setRecording(false) && !model.recording && !defaults.bool(forKey: Desk.recordingKey), "switching it off is remembered")
    let closed = (try? UsageStore(file: file).events().map(\.kind.rawValue)) ?? []
    _ = model.updateFocus(watched.id)
    model.recorder.close()
    let after = (try? UsageStore(file: file).events().map(\.kind.rawValue)) ?? []
    check(closed.last == "record.stop" && after == closed, "the history says where it stops, and stays as it was")

    // What has outlived its keep goes even while recording is off.
    let old = Date().addingTimeInterval(-UsageStore.retention - 86400)
    try? UsageStore(file: file).append([UsageEvent(.focus, at: old, app: "long.ago")])
    let aged = (try? UsageStore(file: file).events().count) ?? 0
    model.recorder.expire()
    model.recorder.close()
    let fresh = (try? UsageStore(file: file).events().map(\.kind.rawValue)) ?? []
    check(aged == closed.count + 1 && fresh == closed, "old lines are dropped on schedule, recording or not")

    // The next launch finds the setting and carries on in the same file.
    defaults.set(true, forKey: Desk.recordingKey)
    let next = Desk(preferences: defaults, usage: file)
    next.updateRunning([other.id])
    check(next.setRecording(defaults.bool(forKey: Desk.recordingKey)), "a later launch can open the same history")
    let resumed = kept(next)
    check(resumed.count == closed.count + 2 && Array(resumed.suffix(2)) == ["record.start", "app.open other"],
          "it adds to what was kept before")

    check(next.eraseUsage() && next.recording, "clearing keeps recording on")
    check(kept(next) == ["record.start", "app.open other"], "clearing leaves only a fresh beginning")

    // Removing an app is noted for itself. The app is still running and nothing was read.
    next.updateRunning([other.id, watched.id])
    next.reports[source] = result
    if let listed = next.clients.first(where: { $0.id == watched.id }) { next.remove(listed) }
    let removed = kept(next)
    check(removed.contains("app.open watched") && removed.contains("app.remove watched")
          && !removed.contains("read watched") && !removed.contains("app.quit watched"),
          "leaving the list is not mistaken for quitting or reading")

    next.stop()
    let ended = (try? UsageStore(file: file).events().map(\.kind.rawValue)) ?? []
    check(ended.last == "record.stop" && !next.recording, "quitting closes the history")

    // The query the README gives, run the way a reader would run it.
    let query = Process()
    let output = Pipe()
    query.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    query.arguments = [file.path, "SELECT datetime(at,'unixepoch','localtime'), kind, app, session, proposed FROM events ORDER BY id DESC LIMIT 20"]
    query.standardOutput = output
    try? query.run()
    query.waitUntilExit()
    let rows = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.split(separator: "\n") ?? []
    check(query.terminationStatus == 0 && rows.count == ended.count && rows.first?.hasSuffix("|record.stop|||") == true,
          "the query in the README reads the file")

    // The launch path, for a few seconds: the setting is found, the apps that are
    // really running and in front are noted, and turn changes arrive from the reader.
    let second = folder.appendingPathComponent("live.sqlite")
    let live = Desk(preferences: defaults, usage: second)
    live.start()
    try? await Task.sleep(nanoseconds: 6_000_000_000)
    let seen = live.running, front = live.focusedID
    live.stop()
    let lines = (try? UsageStore(file: second).events()) ?? []
    let turns: Set<UsageEvent.Kind> = [.turnStarted, .approvalAsked, .questionAsked, .answered, .turnEnded, .turnStopped]
    let listed = Set(live.clients.map(\.id))
    print("live:", Dictionary(grouping: lines, by: \.kind.rawValue).mapValues(\.count).sorted { $0.key < $1.key })
    check(lines.first?.kind == .recordingStarted && lines.last?.kind == .recordingStopped, "a launch with the setting on records from start to quit")
    check(Set(lines.filter { $0.kind == .appOpened }.compactMap(\.app)) == seen, "the listed apps that are running are noted")
    check(front == nil || lines.contains { $0.kind == .focus && $0.app == front }, "so is the listed app in front")
    check(lines.allSatisfy { line in
        let known = line.app.map(listed.contains) ?? true
        return known && (line.session != nil) == turns.contains(line.kind)
            && (line.session == nil || line.app.flatMap(Source.init(rawValue:)) != nil)
    }, "every line is about a listed app, and only turns name a session")

    // The dialog is the only way in, so it is opened for real and its own buttons are pressed.
    // It is started from the run loop, as a menu action is, and not from this task: the
    // main queue has to keep delivering while it is up, here as in the app.
    func ask(_ desk: Desk) { RunLoop.main.perform { MainActor.assumeIsolated { desk.configureUsage() } } }
    func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }
    /// Says what the dialog on screen shows, then presses one of its buttons.
    func press(_ title: String) async -> (text: String, buttons: Set<String>) {
        var waited = 0
        while NSApp.modalWindow == nil, waited < 60 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            waited += 1
        }
        guard let window = NSApp.modalWindow, let content = window.contentView else { return ("", []) }
        let buttons = views(NSButton.self, in: content).filter { !$0.isHidden && !$0.title.isEmpty }
        let text = views(NSTextField.self, in: content).map(\.stringValue).joined(separator: "\n")
        buttons.first { $0.title == title }?.performClick(nil)
        waited = 0
        while NSApp.modalWindow === window, waited < 60 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            waited += 1
        }
        return (text, Set(buttons.map(\.title)))
    }
    let third = folder.appendingPathComponent("dialog.sqlite")
    func stored() -> [String] { (try? UsageStore(file: third).events().map(\.kind.rawValue)) ?? [] }
    defaults.set(false, forKey: Desk.recordingKey)
    let asked = Desk(preferences: defaults, usage: third)

    ask(asked)
    var shown = await press("取消")
    check(shown.buttons == ["开启记录", "取消"] && shown.text.contains("没有在记录") && shown.text.contains(third.path)
          && shown.text.contains("不记录提示词") && shown.text.contains("\(Int(UsageStore.retention / 86400)) 天"),
          "the dialog says what is kept, where and for how long before anything is recorded")
    check(!asked.recording && !fm.fileExists(atPath: third.path), "cancelling leaves history off and writes nothing")

    ask(asked)
    _ = await press("开启记录")
    check(asked.recording && defaults.bool(forKey: Desk.recordingKey), "its first button switches history on")

    ask(asked)
    shown = await press("清空记录…")
    check(shown.buttons == ["关闭记录", "取消", "清空记录…"] && shown.text.contains("正在记录") && shown.text.contains("已有 1 条"),
          "while recording it offers to stop or to clear, and says how much there is")
    shown = await press("取消")
    asked.recorder.close()
    check(shown.buttons == ["清空", "取消"] && shown.text.contains("无法恢复") && stored() == ["record.start"],
          "clearing asks first, and cancelling there deletes nothing")
    _ = asked.recorder.open()

    _ = asked.updateFocus(other.id)
    ask(asked)
    _ = await press("清空记录…")
    _ = await press("清空")
    asked.recorder.close()
    check(asked.recording && stored() == ["record.start", "focus"], "confirming clears the history and starts it again")
    _ = asked.recorder.open()

    ask(asked)
    _ = await press("关闭记录")
    check(!asked.recording && !defaults.bool(forKey: Desk.recordingKey) && stored().last == "record.stop",
          "the same button switches it off and keeps the file")

    ask(asked)
    shown = await press("清空记录…")
    _ = await press("清空")
    check(shown.buttons == ["开启记录", "取消", "清空记录…"] && !fm.fileExists(atPath: third.path) && !asked.recording,
          "history that is off can still be cleared, and stays off")

    let nowhere = Desk(preferences: defaults, usage: URL(fileURLWithPath: "/dev/null/usage.sqlite"))
    check(!nowhere.setRecording(true) && !nowhere.recording, "a history that cannot be written is reported, not assumed")
    check(!Desk(preferences: defaults).setRecording(true), "a model without a file never records")

    tidy()
    print(failures == 0 ? "PASS" : "FAILURES: \(failures)")
    if failures > 0 { exit(1) }
    NSApp.terminate(nil)
}
#endif
