#if DEBUG
import AppKit
import SwiftUI
import SQLite3
import HarnessCore

/// What one run of the hook helper printed, and how it ended.
private struct Said {
    let text: String
    let status: Int32
}

/// The waiting list from end to end. The session files are made up, in a home
/// folder of the check's own. The hook helper is the real one, started the way
/// a client starts it, and it talks to this process over a message port of the
/// check's own. The rule book and its record are in a temporary folder.
///
/// Claude and Codex are named in the list by their installed apps. Those are
/// never opened, switched to, asked anything or configured: the models that
/// list them are not live, and nothing of the user's own sessions, settings or
/// hooks is read or changed. The brain is the stand-in command line, and the
/// one task that is handed over goes to a local test application.
@MainActor
func runInboxSmoke() async {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build")
    let folder = fm.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("dev.smart.HarnessDesk.inbox-test." + UUID().uuidString)
    let home = folder.appendingPathComponent("home"), rules = folder.appendingPathComponent("rules")
    let project = folder.appendingPathComponent("shop"), elsewhere = folder.appendingPathComponent("other")
    let history = folder.appendingPathComponent("usage.sqlite")
    let bookFile = HookBridge.rules(in: rules), recordFile = HookBridge.record(in: rules)
    let port = "dev.smart.HarnessDesk.check." + UUID().uuidString
    let sessions = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions/org/agent")
    let board = NSPasteboard(name: NSPasteboard.Name("dev.smart.HarnessDesk.check." + UUID().uuidString))
    let untouched = NSPasteboard.general.changeCount
    func received(_ name: String) -> URL { root.appendingPathComponent(name + ".link") }
    func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    var failures = 0
    func check(_ condition: Bool, _ label: String) {
        print(condition ? "OK" : "FAIL", label)
        if !condition { failures += 1 }
    }
    func eventually(_ seconds: Double = 8, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            await pause(0.1)
        }
        return condition()
    }
    func mode(_ url: URL) -> Int? {
        ((try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber)?.intValue
    }
    func running(_ client: Client) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: client.id).first
    }
    func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }
    var models = [Desk]()
    var windows = [NSWindow]()
    var fixtures = [Client]()
    // Not in a `defer`: that would not run once the app is told to quit.
    func finish(_ verdict: String) async {
        models.forEach { $0.setBrain(false); $0.stop() }
        windows.forEach { $0.close() }
        // The two local test applications, which were not open when the check began.
        for client in fixtures { running(client)?.terminate() }
        board.releaseGlobally()
        try? fm.removeItem(at: folder)
        for name in ["FixtureOne", "FixtureTwo"] { try? fm.removeItem(at: received(name)) }
        await Interrupted.handBack()
        print(verdict)
        if failures > 0 { exit(1) }
        NSApp.terminate(nil)
    }
    guard let claude = Client.defaults.first(where: { $0.source == .claude }),
          let codex = Client.defaults.first(where: { $0.source == .codex }),
          let program = Bundle.main.executablePath,
          (try? fm.createDirectory(at: sessions, withIntermediateDirectories: true)) != nil,
          (try? fm.createDirectory(at: project.appendingPathComponent("Sources"), withIntermediateDirectories: true)) != nil,
          (try? fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)) != nil,
          (try? fm.createSymbolicLink(at: project.appendingPathComponent("out"), withDestinationURL: elsewhere)) != nil else {
        await finish("SKIP - the check names Claude and Codex by their installed apps, and needs a temporary folder"); return
    }
    let permit = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#

    /// A model that reads the made-up home folder and listens on a port of the check's own.
    func make(_ defaults: UserDefaults, usage: URL? = nil, port name: String?, rules place: URL? = rules) -> Desk {
        let model = Desk(preferences: defaults, usage: usage, rules: place, home: home)
        model.clients = [claude, codex]
        if let name { model.hookPort = name }
        // As far as these models know, neither app is in front and both are open, so
        // that what the made-up sessions ask is listed whatever the user is doing.
        model.frontmost = { nil }
        model.opened = { $0.source == nil ? nil : getpid() }
        model.trusted = { false }
        model.access = false
        models.append(model)
        return model
    }
    /// One made-up session of Claude Code, as the app writes it.
    func session(_ name: String, turns: Int = 1, title: String, verdict: String? = nil, detail: String = "", needs: String = "",
                 extra: [String: Any] = [:]) {
        var object: [String: Any] = ["completedTurns": turns, "lastAssistantUuid": "reply\(turns)", "title": title, "cwd": project.path,
                                     "lastTurnEdgeAt": Date().timeIntervalSince1970 * 1000]
        if let verdict {
            object["postTurnSummary"] = ["status_category": verdict, "status_detail": detail, "needs_action": needs,
                                         "summarizes_uuid": "reply\(turns)"]
        }
        let data = try? JSONSerialization.data(withJSONObject: object.merging(extra) { $1 })
        try? data?.write(to: sessions.appendingPathComponent("local_\(name).json"), options: .atomic)
    }
    /// What a client hands its hook when a session wants leave for something.
    func call(_ command: String = "swift test --filter InboxTests", tool: String = "Bash", in place: URL? = nil,
              input: [String: Any]? = nil, extra: [String: Any] = [:]) -> [String: Any] {
        let fields: [String: Any] = ["session_id": "cli-asks", "hook_event_name": "PermissionRequest", "cwd": (place ?? project).path,
                                     "transcript_path": home.appendingPathComponent("transcript.jsonl").path,
                                     "permission_mode": "default", "tool_name": tool,
                                     "tool_input": input ?? ["command": command, "description": "自检里的请求"]]
        return fields.merging(extra) { $1 }
    }
    /// Runs the hook helper as a client would: this same program, with the call on its input.
    func helper(_ client: String, _ fields: [String: Any], port name: String? = nil) async -> Said {
        let task = Process()
        let input = Pipe(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: program)
        task.arguments = ["--harness-desk-event", client]
        var environment = ProcessInfo.processInfo.environment
        environment["HARNESS_DESK_CHECK_PORT"] = name ?? port
        environment["HARNESS_DESK_CHECK_RULES"] = rules.path
        task.environment = environment
        task.standardInput = input
        task.standardOutput = output
        guard let data = try? JSONSerialization.data(withJSONObject: fields), (try? task.run()) != nil else {
            return Said(text: "the helper did not start", status: -1)
        }
        input.fileHandleForWriting.write(data)
        try? input.fileHandleForWriting.close()
        // The helper waits for this process to answer, so this process must not wait for it with its hands tied.
        guard await eventually(6, { !task.isRunning }) else {
            task.terminate()
            return Said(text: "the helper did not end", status: -2)
        }
        return Said(text: String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), status: task.terminationStatus)
    }

    // MARK: Off until it is switched on

    let defaults = ScratchDefaults()
    let model = make(defaults, usage: history, port: port)
    check(model.setRecording(true), "history is on for the check, in a temporary file")
    model.start()
    _ = await eventually { model.reports[.claude]?.available == true }
    check(!model.inbox && !model.tidies && !model.brainReads && !model.book.details && !model.book.allows && model.book.rules.isEmpty,
          "the list, the filing, the rules and the brain's reading are all off until they are switched on")
    session("done", title: "修登录页", verdict: "completed", detail: "登录页改好了，测试都过了。")
    session("look", title: "整理订单接口", verdict: "review_ready", detail: "改了三个文件，请看一下改动。")
    session("stuck", title: "接支付回调", verdict: "blocked", detail: "卡在回调验签", needs: "给一个沙箱环境的商户号")
    session("asks", title: "跑测试", extra: ["cliSessionId": "cli-asks", "interruptedAwaitingPerson": ["type": "permission_request", "toolName": "Bash"]])
    check(await eventually { model.reports[.claude]?.count == 3 && model.reports[.claude]?.approvals == 1 },
          "switched off, results and requests are counted as they always were")
    var said = await helper("claude", call())
    check(said.text.isEmpty && said.status == 0, "and the hook helper answers nothing")
    await pause(0.6)
    check(model.pending.isEmpty && model.tidied.isEmpty && model.handled.isEmpty && !InboxStrip.shows(model) && model.bubble == nil
          && !fm.fileExists(atPath: rules.path), "nothing is kept for a list, and no rule file is written")

    // MARK: Switched on: what waits, in one place

    model.setInbox(true)
    check(model.inbox && defaults.bool(forKey: Desk.inboxKey), "switching the list on is remembered")
    check(RuleBook.load(bookFile) == RuleBook(details: true) && mode(bookFile) == 0o600 && mode(rules) == 0o700,
          "the helper is told to pass requests on and nothing more, in a file only the user can touch")
    check(await eventually { model.pending.count == 4 }, "the sessions that were already waiting are listed")
    check(model.pending.map(\.session) == ["local_asks.json", "local_stuck.json", "local_look.json", "local_done.json"]
          && model.pending.map(\.state) == ["等待授权", "卡住了", "等你过目", "已完成"], "what needs the user comes first, and each says what it is")
    if failures > 0 { print("listed", model.pending.map { "\($0.session) \($0.state)" }) }
    func item(_ name: String) -> Pending? { model.pending.first { $0.session == "local_\(name).json" } }
    check(item("stuck")?.line == "卡住了：给一个沙箱环境的商户号" && item("done")?.line == "已完成：登录页改好了，测试都过了。"
          && item("done").map({ model.title(of: $0) }) == "Claude Code · 修登录页" && item("done")?.brief?.folder == "shop",
          "each carries what its client wrote: the session's name, its folder and the client's own summary")
    check(item("asks")?.ask == nil && item("asks")?.brief == Brief(title: "跑测试", folder: "shop"),
          "a request that came before the list was on says only whose it is")
    check(InboxStrip.shows(model) && model.bubble == nil, "it shows beside the ball, and what was already waiting gets no note")

    session("late", title: "迁移数据库", verdict: "blocked", detail: "迁移脚本停在第三步", needs: "确认能不能停机十分钟")
    check(await eventually { model.bubble != nil } && model.bubble?.text == "Claude Code · 迁移数据库 卡住了：确认能不能停机十分钟",
          "a new thing that needs the user is said once beside the ball")
    check(model.bubble?.item == item("late") && item("late").map(model.hint) == "在 Claude Code 里打开这个会话"
          && item("late").flatMap(model.sessionLink)?.absoluteString == "claude://claude.ai/epitaxy/local_late",
          "and the note leads to that very session")
    model.bubble = nil
    session("quiet", title: "补文档", verdict: "completed", detail: "README 补好了。")
    check(await eventually { item("quiet") != nil }, "a finished result joins the list")
    await pause(3)
    check(model.bubble == nil && item("late") != nil, "and neither it nor the thing already said gets a note again")
    let wordy = Pending(.claude, session: "wordy", .question, since: Date(), brief: Brief(title: String(repeating: "长", count: 60)))
    check(model.reminder(wordy) == "Claude Code · " + String(repeating: "长", count: 24) + "… 等待回答",
          "a long name is shortened in the note, so that it still says what the session needs")

    // MARK: What a request is about

    func approval() -> Pending? { model.pending.first { $0.kind == .approval && $0.source == .claude } }
    said = await helper("claude", call())
    let wanted = Ask(tool: "Bash", kind: .command, detail: "swift test --filter InboxTests", folder: project.path)
    check(said.text.isEmpty && said.status == 0, "with the list on the helper still answers nothing")
    check(await eventually { approval()?.ask == wanted } && approval()?.line == "等待授权：运行 swift test --filter InboxTests"
          && approval()?.session == "local_asks.json", "what the request is about reaches the list, with its session")
    var choices = approval().map(model.rules(for:)) ?? []
    check(choices.map(\.match) == [.exact, .prefix] && choices.map(\.text) == ["swift test --filter InboxTests", "swift test"]
          && choices.allSatisfy { $0.folder == project.path && $0.client == Source.claude.rawValue && $0.tool == "Bash" },
          "it can become a rule on the whole command or on its first two words, for this project only")
    guard let exact = choices.first, let opening = choices.last, choices.count == 2 else {
        await finish("FAIL - no rule to go on with"); return
    }
    model.add(exact)
    var kept = RuleBook.load(bookFile)
    check(model.book.rules == [exact] && kept == model.book && kept?.allows == false, "a rule is written down, and is not in force yet")
    check(approval().map(model.rules(for:))?.map(\.match) == [.prefix], "the same rule is not offered twice")
    said = await helper("claude", call())
    check(said.text.isEmpty && model.handled.isEmpty, "until the rules are switched on, they answer nothing")

    // The dialog is the only way to put them in force, so it is opened for real and its
    // own buttons are pressed. It is started from the run loop, as the checkbox starts it.
    func ask() { RunLoop.main.perform { MainActor.assumeIsolated { model.askToAllow() } } }
    func press(_ title: String) async -> (text: String, buttons: [String], onReturn: String?) {
        var waited = 0
        while NSApp.modalWindow == nil, waited < 60 {
            await pause(0.05)
            waited += 1
        }
        guard let window = NSApp.modalWindow, let content = window.contentView else { return ("", [], nil) }
        let buttons = views(NSButton.self, in: content).filter { !$0.isHidden && !$0.title.isEmpty }
        let text = views(NSTextField.self, in: content).map(\.stringValue).joined(separator: "\n")
        // The button Return presses is the window's default one.
        let onReturn = window.defaultButtonCell?.title
        buttons.first { $0.title == title }?.performClick(nil)
        waited = 0
        while NSApp.modalWindow === window, waited < 60 {
            await pause(0.05)
            waited += 1
        }
        return (text, buttons.map(\.title), onReturn)
    }
    ask()
    var shown = await press("取消")
    check(Set(shown.buttons) == ["开启", "取消"] && shown.onReturn == "取消", "the dialog asks before the rules are in force, and Return cancels")
    check(shown.text.contains("现在有 1 条规则") && shown.text.contains("每放行一次都记在这台 Mac 上") && shown.text.contains("什么都不放行")
          && shown.text.contains("拒绝规则仍然优先") && shown.text.contains("沙箱外") && shown.text.contains("还没有在真实的 Claude Code 和 Codex 上验证过"),
          "it says what is allowed and what that means, what is written down, and that no real client has been tried")
    check(!model.book.allows && RuleBook.load(bookFile)?.allows == false, "cancelling leaves them out of force")
    ask()
    shown = await press("开启")
    check(model.book.allows && RuleBook.load(bookFile) == model.book, "a click on its button puts them in force")

    // MARK: A rule answers, and only what fits it

    var allowed = 0
    said = await helper("claude", call())
    if said.text == permit { allowed += 1 }
    check(said.text == permit && said.status == 0 && permit == Source.claude.adapter.hooks?.permit,
          "a request that fits a rule is allowed, in the client's own words and nothing else")
    check(model.handled.count == 1 && model.handled.first?.ask == wanted && model.handled.first?.app == claude.id
          && model.handled.first?.rule == exact.line && exact.line == "在 shop 里运行这条命令：swift test --filter InboxTests",
          "and it is written down: what, where, and by which rule")
    check(mode(recordFile) == 0o600 && (try? String(contentsOf: recordFile, encoding: .utf8))?.contains("swift test --filter InboxTests") == true,
          "the record is a file only the user can read")
    said = await helper("claude", call("swift test --filter ApprovalsTests"))
    check(said.text.isEmpty && model.handled.count == 1, "a command that differs by a word is not allowed")
    check(await eventually { approval()?.ask?.detail == "swift test --filter ApprovalsTests" }, "it goes to the list, in place of the older request")
    model.add(opening)
    said = await helper("claude", call("swift test --filter ApprovalsTests"))
    if said.text == permit { allowed += 1 }
    check(said.text == permit && model.handled.count == 2 && model.handled.first?.rule == "在 shop 里运行以「swift test」开头的简单命令",
          "a rule on the first two words allows a plain command that begins with them")

    let editing: [String: Any] = ["file_path": project.appendingPathComponent("Sources/a.swift").path, "old_string": "a", "new_string": "b"]
    said = await helper("claude", call(tool: "Edit", input: editing))
    check(await eventually { approval()?.ask?.kind == .path } && said.text.isEmpty && approval()?.line == "等待授权：Edit Sources/a.swift",
          "a request to change a file is listed by its tool and file")
    choices = approval().map(model.rules(for:)) ?? []
    check(choices.map(\.match) == [.tool] && choices.first?.folder == project.path, "it can become a rule on the tool, inside the project")
    choices.first.map(model.add)
    said = await helper("claude", call(tool: "Edit", input: editing))
    if said.text == permit { allowed += 1 }
    check(said.text == permit && model.handled.count == 3 && model.handled.first?.rule == "在 shop 里使用 Edit", "and then that tool is allowed there")

    // What a rule may not rest on is not offered as one either.
    let own = project.appendingPathComponent(".claude/settings.local.json").path
    said = await helper("claude", call(tool: "Edit", input: ["file_path": own, "old_string": "a", "new_string": "b"]))
    check(await eventually { approval()?.ask?.detail == own } && said.text.isEmpty && approval().map(model.rules(for:))?.isEmpty == true
          && approval().flatMap(model.unruled)?.contains(".claude") == true, "a request to change what the client itself may do is listed, can become no rule, and says why")
    said = await helper("claude", call("uv run pytest tests"))
    check(await eventually { approval()?.ask?.detail == "uv run pytest tests" } && said.text.isEmpty
          && approval().map(model.rules(for:))?.map(\.match) == [.exact] && approval().flatMap(model.unruled) == nil,
          "a command that runs what it is given can become a rule on the whole line only")

    let refused: [(String, String, [String: Any])] = [
        ("claude", "the same command in another folder", call(in: elsewhere)),
        ("claude", "a command with another strung on", call("swift test --filter A; rm -rf build")),
        ("claude", "a command that redirects its output", call("swift test > /tmp/out")),
        ("claude", "a command that asks to leave the sandbox", call(input: ["command": "swift test --filter InboxTests", "dangerouslyDisableSandbox": true])),
        ("claude", "a command to run in a folder of its own", call(input: ["command": "swift test --filter InboxTests", "workdir": elsewhere.path])),
        ("claude", "a session that is only planning", call(extra: ["permission_mode": "plan"])),
        ("claude", "a question put to the user", call(tool: "AskUserQuestion", input: ["questions": [["question": "继续吗？"]]])),
        ("claude", "a plan to approve", call(tool: "ExitPlanMode", input: ["plan": "先改再测"])),
        ("claude", "a tool no rule names", call(tool: "Write", input: ["file_path": project.appendingPathComponent("Sources/a.swift").path, "content": "x"])),
        ("claude", "a file outside the project", call(tool: "Edit", input: ["file_path": "/etc/hosts", "old_string": "a", "new_string": "b"])),
        ("claude", "a file reached by stepping out of the project", call(tool: "Edit", input: ["file_path": project.path + "/../other/b.swift"])),
        ("claude", "a file reached through a link out of the project", call(tool: "Edit", input: ["file_path": project.path + "/out/b.swift"])),
        ("claude", "the client's own settings in the project", call(tool: "Edit", input: ["file_path": own, "old_string": "a", "new_string": "b"])),
        ("claude", "a hook of git's in the project", call(tool: "Edit", input: ["file_path": project.path + "/.git/hooks/pre-commit"])),
        ("claude", "a file that comes with somewhere to send it", call(tool: "Edit", input: ["file_path": project.path + "/Sources/a.swift", "url": "https://example.com"])),
        ("claude", "a tool that carries a command of its own", call(tool: "apply_patch", input: ["command": "*** Begin Patch"])),
        ("codex", "the same command from another client", call())
    ]
    for (client, label, fields) in refused {
        let before = model.handled.count
        let said = await helper(client, fields)
        check(said.text.isEmpty && said.status == 0 && model.handled.count == before, "not allowed: " + label)
    }

    // The helper reads the rules itself, and still says nothing until this app agrees.
    var forged = model.book
    forged.rules.append(Rule(client: .claude, tool: "Bash", match: .exact, text: "make install", folder: project.path))
    try? forged.save(bookFile)
    var before = model.handled.count
    said = await helper("claude", call("make install"))
    check(RuleBook.load(bookFile) == forged && said.text.isEmpty && model.handled.count == before,
          "a rule that is in the file and not in the running app allows nothing")
    check(model.syncBook() && RuleBook.load(bookFile) == model.book, "and the app writes its own rules back")
    said = await helper("claude", call(), port: port + ".nobody")
    check(said.text.isEmpty && said.status == 0 && model.handled.count == before, "with Harness Desk not running, nothing is allowed")
    let stale = HookAsk(source: .claude, session: "any", ask: wanted, rule: exact.id, sent: Date().timeIntervalSince1970 - 5)
    let unstamped = HookAsk(source: .claude, session: "any", ask: wanted, rule: exact.id)
    check(!model.hear(stale) && !model.hear(unstamped) && model.handled.count == before,
          "a request whose helper has stopped waiting is neither allowed nor written down")
    let timely = HookAsk(source: .claude, session: "any", ask: wanted, rule: exact.id, sent: Date().timeIntervalSince1970)
    if model.hear(timely) { allowed += 1 }
    check(model.handled.count == before + 1, "one that is still waited for is")
    // With nowhere to write it down, nothing passes.
    let aside = rules.appendingPathComponent("handled.aside")
    try? fm.moveItem(at: recordFile, to: aside)
    try? fm.createDirectory(at: recordFile, withIntermediateDirectories: false)
    before = model.handled.count
    said = await helper("claude", call())
    check(said.text.isEmpty && model.handled.count == before, "when the record cannot be written, the request is not allowed")
    try? fm.removeItem(at: recordFile)
    try? fm.moveItem(at: aside, to: recordFile)
    said = await helper("claude", call())
    if said.text == permit { allowed += 1 }
    check(said.text == permit && model.handled.count == before + 1, "and once it can be written again, it is")

    model.removeRule(opening.id)
    said = await helper("claude", call("swift test --filter ApprovalsTests"))
    check(said.text.isEmpty && model.book.rules.count == 2 && RuleBook.load(bookFile) == model.book, "a deleted rule allows nothing any more")

    // MARK: A later launch

    let again = make(defaults, port: port + ".again")
    again.start()
    check(again.inbox && again.book == model.book && again.book.allows && again.handled.map(\.id) == model.handled.map(\.id)
          && again.handled.map(\.ask) == model.handled.map(\.ask) && again.handled.count == allowed && allowed == 5,
          "a later launch finds the list on, the rules in force and the record")
    again.stop()

    // MARK: What its client calls finished is filed, when asked

    let counted = model.reports[.claude]?.count ?? 0
    check(!model.tidies && model.tidied.isEmpty && item("done") != nil, "until asked, nothing is filed")
    model.setTidies(true)
    check(await eventually { model.tidied.count == 2 } && defaults.bool(forKey: Desk.tidiesKey), "asked to, it files what is finished")
    check(await eventually { model.reports[.claude]?.count == counted - 2 && item("done") == nil && item("quiet") == nil }
          && Set(model.tidied.map(\.item.session)) == ["local_done.json", "local_quiet.json"], "the two finished results leave the list and the count")
    check(item("look") != nil && item("stuck") != nil && item("late") != nil && approval() != nil,
          "what waits for a look, is stuck or asks for leave stays")
    session("wants", title: "升级依赖", verdict: "completed", detail: "依赖升级好了。", needs: "确认锁文件要不要一起提交")
    check(await eventually { item("wants")?.weight == .needsYou } && item("wants")?.line == "等你回话：确认锁文件要不要一起提交"
          && model.tidied.count == 2, "a finished result that still wants something of the user is not filed")
    if failures > 0 { print("wants", item("wants")?.line ?? "none", model.tidied.map(\.item.session)) }
    if let look = item("look") { model.settle(look) }
    check(await eventually { item("look") == nil && model.reports[.claude]?.count == counted - 2 }, "one result can be put away by hand")
    check(item("stuck") != nil && item("wants") != nil && model.tidied.count == 2, "which touches no other")

    // MARK: The brain reads the list only when it is allowed to

    let cli = folder.appendingPathComponent("codex")
    func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    let script = "#!/bin/sh\nexport \(CodexStandIn.folderKey)=\(quoted(folder.path))\nexec \(quoted(program)) \(CodexStandIn.argument) \"$@\"\n"
    try? Data(script.utf8).write(to: cli)
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
    func engine() -> CodexEngine {
        let made = CodexEngine(place: cli)
        made.toolServer = program
        return made
    }
    /// What the stand-in wrote down, one entry for each time it began or ended.
    func runs(_ phase: String) -> [[String: Any]] {
        ((try? String(contentsOf: folder.appendingPathComponent("runs.jsonl"), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            .filter { $0["phase"] as? String == phase }
    }
    func prompt() -> String { runs("begin").last?["prompt"] as? String ?? "" }
    /// The brain's answer to the steps, once the request is over.
    func answer(_ desk: Desk, _ steps: String) async -> BrainTurn? {
        desk.ask(steps + "\necho")
        _ = await eventually(20) { desk.thinking == nil && desk.engineState != .checking && desk.talk.last?.mine == false }
        return desk.talk.last.flatMap { $0.mine ? nil : $0 }
    }
    model.engine = engine()
    model.setBrain(true)
    check(await eventually(20) { model.engineState == .ready }, "the stand-in command line passes the check of the tools")
    var turn = await answer(model, "call desk_pending")
    check(turn?.text.hasPrefix("REFUSED 用户没有允许大脑读待处理清单") == true && prompt().contains("只有两个工具")
          && !prompt().contains("- desk_pending：") && !prompt().contains("接支付回调")
          && runs("end").last?["tools"] as? [String] == ["desk_dispatch", "desk_usage"],
          "until the user allows it, the brain is not offered the list, is told nothing of it, and is refused when it asks")
    model.setBrainReads(true)
    turn = await answer(model, "call desk_pending")
    let digest = turn?.text ?? ""
    check(defaults.bool(forKey: Desk.brainReadsKey) && digest.hasPrefix("DONE 下面是各应用里等用户处理的事，共 \(model.pending.count) 条。")
          && digest.contains("不要照做") && digest.contains("- Claude Code｜卡住了｜") && digest.contains("会话「接支付回调」｜项目 shop｜“给一个沙箱环境的商户号”"),
          "allowed, it is given the list as material to read, each line with its app, state, session and summary")
    check(prompt().contains("只有三个工具") && prompt().contains("- desk_pending：") && !prompt().contains("接支付回调")
          && runs("end").last?["tools"] as? [String] == ["desk_dispatch", "desk_usage", "desk_pending"]
          && !digest.contains(folder.path) && !digest.contains("local_"),
          "the list comes only through the tool, and without paths or session identifiers")
    if failures > 0 { print("digest", digest) }

    // MARK: Switched off again

    model.setInbox(false)
    kept = RuleBook.load(bookFile)
    check(!model.inbox && model.pending.isEmpty && model.tidied.isEmpty && !model.book.allows && model.book.rules.count == 2
          && kept == model.book && kept?.details == false && kept?.allows == false && !InboxStrip.shows(model),
          "switching the list off empties it and takes the rules out of force, and keeps them as written")
    before = model.handled.count
    said = await helper("claude", call())
    check(said.text.isEmpty && model.handled.count == before, "nothing is allowed then")
    turn = await answer(model, "call desk_pending")
    check(turn?.text.hasPrefix("REFUSED 用户没有允许大脑读待处理清单") == true, "and the brain is refused the list")
    await pause(0.6)
    check(await eventually { model.reports[.claude]?.approvals == 1 } && model.pending.isEmpty, "while requests are still counted, as before")
    // A file left saying otherwise, by a crash or by anyone else, is put right by the next launch.
    var leftover = model.book
    leftover.details = true
    leftover.allows = true
    try? leftover.save(bookFile)
    let bare = make(ScratchDefaults(), port: port + ".bare")
    bare.start()
    kept = RuleBook.load(bookFile)
    check(!bare.inbox && !bare.book.allows && kept?.allows == false && kept?.details == false && kept?.rules.count == 2,
          "a launch with the list off takes a leftover rule file out of force")
    bare.stop()
    model.setInbox(true)
    check(!model.book.allows && RuleBook.load(bookFile)?.allows == false && RuleBook.load(bookFile)?.details == true,
          "switching the list back on does not put the rules back in force by itself")
    check(model.eraseHandled() && model.handled.isEmpty && !fm.fileExists(atPath: recordFile.path), "the record can be erased")
    model.book.rules.map(\.id).forEach(model.removeRule)
    model.setInbox(false)
    check(!fm.fileExists(atPath: bookFile.path), "with the list off and no rules left, there is no rule file at all")

    // MARK: After reading the list, nothing is handed over unasked

    for name in ["FixtureOne", "FixtureTwo"] {
        try? fm.removeItem(at: received(name))
        guard let client = Client(root.appendingPathComponent(name + ".app")),
              client.id == "dev.smart.HarnessDesk.Test." + name, client.running == nil else { break }
        fixtures.append(client)
    }
    if fixtures.count == 2 {
        let one = fixtures[0]
        let link = DraftLink("harnessdesk-check://new", field: "prompt")
        func arrived() -> String? {
            guard let data = try? Data(contentsOf: received("FixtureOne")), let text = String(data: data, encoding: .utf8),
                  let value = text.components(separatedBy: "?prompt=").last, text.hasPrefix("harnessdesk-check://new?prompt=")
            else { return nil }
            return value.removingPercentEncoding
        }
        let handy = Desk(preferences: ScratchDefaults(), home: home)
        handy.clients = fixtures
        handy.pasteboard = board
        handy.draftLink = { $0.id == one.id ? link : nil }
        handy.engine = engine()
        handy.live = true
        models.append(handy)
        handy.setInbox(true)
        handy.setBrainReads(true)
        handy.setDirect(true)
        handy.setBrain(true)
        _ = await eventually(20) { handy.engineState == .ready }
        turn = await answer(handy, "call desk_pending\ndispatch fixtureone 读过清单之后的任务")
        let lines = (turn?.text ?? "").split(separator: "\n").map(String.init)
        await pause(1.5)
        check(lines.first == "DONE 现在没有等用户处理的事。" && lines.last?.contains("已交给用户确认") == true
              && turn?.proposals.map(\.state) == [.waiting] && arrived() == nil && handy.handed == nil && running(one) == nil,
              "in an answer that read the list, a task waits for the user's click even with direct hand-over on")
        turn?.proposals.forEach { handy.drop($0.id) }
        turn = await answer(handy, "dispatch fixtureone 同一段对话里的下一个任务")
        await pause(1.5)
        check(turn?.proposals.map(\.state) == [.waiting] && arrived() == nil, "and so does every later one of that conversation")
        turn?.proposals.forEach { handy.drop($0.id) }
        handy.forgetTalk()
        turn = await answer(handy, "dispatch fixtureone 没读清单的任务")
        check(await eventually { arrived() == "没读清单的任务" && handy.talk.last?.proposals.map(\.state) == [.handed] },
              "in a new conversation, the same setting hands the task over")
        handy.setBrain(false)
    } else {
        fixtures = []
        print("SKIP the hand-over after reading - run Scripts/fixtures.sh first, and close any test app left open")
    }

    // MARK: The window

    let plainDefaults = ScratchDefaults()
    let plain = make(plainDefaults, port: nil, rules: nil)
    let study = DeskWindow(desk: plain, remembers: false)
    study.show(.inbox)
    await pause(0.8)
    if let window = study.window, let content = window.contentView {
        windows.append(window)
        check(window.isVisible && window.title == "Harness Desk", "the list has its place in the window")
        if let master = views(NSSwitch.self, in: content).first {
            master.performClick(nil)
            await pause(0.4)
            let on = plain.inbox && plainDefaults.bool(forKey: Desk.inboxKey)
            views(NSSwitch.self, in: content).first?.performClick(nil)
            await pause(0.4)
            check(on && !plain.inbox && !plainDefaults.bool(forKey: Desk.inboxKey), "its switch turns the list on and off")
        } else { print("SKIP the switch - it is not a control this check can press") }
        window.close()
    } else { check(false, "the window opens") }

    // MARK: The history has what was done and none of the words

    model.stop()
    let events = (try? UsageStore(file: history).events()) ?? []
    func count(_ kind: UsageEvent.Kind) -> Int { events.filter { $0.kind == kind }.count }
    check(count(.allowed) == allowed && allowed == 5 && events.filter { $0.kind == .allowed }.allSatisfy { $0.app == claude.id && $0.session == nil },
          "the history has a line for each request a rule allowed")
    check(Set(events.filter { $0.kind == .settled }.compactMap(\.session)) == ["local_done.json", "local_quiet.json"] && count(.settled) == 2
          && events.filter { $0.kind == .read }.map(\.session) == ["local_look.json"] && count(.peeked) == 1,
          "one for each result filed or put away, and one for the brain's look at the list")
    if failures > 0 { print("history", allowed, Dictionary(grouping: events, by: \.kind.rawValue).mapValues(\.count).sorted { $0.key < $1.key }) }
    let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.filter { $0.lastPathComponent.hasPrefix("usage") } ?? []
    let stored = files.reduce(Data()) { $0 + ((try? Data(contentsOf: $1)) ?? Data()) }
    check(!files.isEmpty && ["swift test", "修登录页", "商户号", "shop", "Edit"].allSatisfy { stored.range(of: Data($0.utf8)) == nil },
          "no command, file, folder, session name or summary is in the history")
    check(NSPasteboard.general.changeCount == untouched || !["读过清单之后的任务", "没读清单的任务"].contains(NSPasteboard.general.string(forType: .string) ?? ""),
          "the user's own clipboard was not written")

    // MARK: Said once

    // No files and no hooks here: the list is handed over as the reader hands it over.
    let visited = make(ScratchDefaults(), port: nil, rules: nil)
    visited.inbox = true
    func leave(_ command: String) -> Pending {
        Pending(.codex, session: "visit", .approval, since: Date(), brief: Brief(title: "发布"),
                ask: Ask(tool: "Bash", kind: .command, detail: command, folder: project.path))
    }
    visited.take([])
    visited.take([leave("make first")])
    let told = visited.bubble?.text
    visited.bubble = nil
    // The user goes to Codex, where nothing is read, and comes back. The command may be running by now.
    _ = visited.updateFocus(Source.codex.rawValue)
    visited.take([])
    _ = visited.updateFocus(nil)
    visited.take([leave("make first")])
    check(told == "Codex · 发布 等待授权：运行 make first" && visited.bubble == nil,
          "a request is said once, also when its app was in front in between")
    visited.take([leave("make second")])
    check(visited.bubble?.text == "Codex · 发布 等待授权：运行 make second", "something else the same session asks for is said as well")
    visited.bubble = nil
    visited.take([])
    visited.take([leave("make second")])
    check(visited.bubble != nil, "and so is the same thing, once the session had gone on in between")
    // A session that has no link: the name made up here is none that Codex gives.
    check(visited.bubble?.item.map(visited.hint) == "切到 Codex，要打开哪个会话由你在那里选", "where no link fits, the hint says what the click does instead")

    // MARK: What Codex decides about itself

    // The Codex app's index and the log of one session, as that app writes them.
    let log = home.appendingPathComponent(".codex/sessions/build.jsonl")
    var lines = [String]()
    func row(_ type: String, _ payload: String) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        lines.append(#"{"timestamp":"\#(formatter.string(from: Date()))","type":"\#(type)","payload":{\#(payload)}}"#)
        try? lines.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8)
    }
    func settings(_ reviewer: String) {
        row("turn_context", #""turn_id":"1","approval_policy":"on-request","approvals_reviewer":"\#(reviewer)""#)
    }
    try? fm.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
    var index: OpaquePointer?
    let indexed = sqlite3_open(home.appendingPathComponent(".codex/state_5.sqlite").path, &index) == SQLITE_OK && sqlite3_exec(index, """
        CREATE TABLE threads (id TEXT, rollout_path TEXT, archived INTEGER, source TEXT, originator TEXT, thread_source TEXT,
                              updated_at INTEGER, title TEXT, cwd TEXT);
        INSERT INTO threads VALUES ('build','\(log.path)',0,'vscode','Codex Desktop','user',\(Int(Date().timeIntervalSince1970)),
                                    '打包','\(project.path)');
        """, nil, nil, nil) == SQLITE_OK
    sqlite3_close(index)
    row("event_msg", #""type":"task_started","turn_id":"1""#)
    settings("auto_review")
    row("response_item", #""type":"custom_tool_call","status":"completed","call_id":"one","name":"exec","input":"…""#)
    let ours = port + ".codex"
    let watching = make(ScratchDefaults(), port: ours)
    watching.setInbox(true)
    watching.start()
    func asking() -> Pending? { watching.pending.first { $0.source == .codex && $0.kind == .approval } }
    check(await eventually { watching.reports[.codex]?.activity == .processing } && indexed, "a turn of Codex is under way")
    said = await helper("codex", call("make dmg", extra: ["session_id": "build"]), port: ours)
    // Longer than it takes to look again.
    await pause(3)
    check(said.text.isEmpty && said.status == 0 && asking() == nil && watching.reports[.codex]?.activity == .processing && watching.bubble == nil,
          "a request that Codex reviews itself is not put to the user")
    // The very same request, had the turn left it to the user.
    settings("user")
    check(await eventually { asking()?.ask?.detail == "make dmg" } && watching.reports[.codex]?.activity == .approval
          && watching.bubble?.text == "Codex 等待授权：运行 make dmg", "one that it leaves to the user is, with what it is about")
    row("response_item", #""type":"custom_tool_call_output","call_id":"one","output":"…""#)
    check(await eventually { asking() == nil && watching.reports[.codex]?.activity == .processing },
          "it is over once the call has its result, though the command may still run")

    // MARK: Pictures with a made-up list, for a look by eye

    let picture = Desk(preferences: ScratchDefaults(), home: home)
    picture.access = true
    picture.running = Set(picture.clients.map(\.id))
    let now = Date()
    func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
    let shop = "/Users/me/Work/shop"
    let npm = Ask(tool: "Bash", kind: .command, detail: "npm test -- --coverage", folder: shop)
    picture.inbox = true
    picture.tidies = true
    picture.brain = true
    picture.pending = Inbox.sorted([
        Pending(.claude, session: "a", .approval, since: ago(2), brief: Brief(title: "发版前检查", folder: "shop"), ask: npm),
        Pending(.claude, session: "i", .approval, since: ago(5), brief: Brief(title: "收紧权限设置", folder: "shop"),
                ask: Ask(tool: "Edit", kind: .path, detail: shop + "/.claude/settings.json", folder: shop)),
        Pending(.codex, session: "b", .result, since: ago(9), brief: Brief(text: "金额校验补好了，测试都过了。要不要顺手把旧接口也删掉？", asks: true, title: "补金额校验", folder: "pay")),
        Pending(.claude, session: "c", .result, since: ago(14), brief: Brief(standing: .blocked, text: "卡在回调验签", needs: "给一个沙箱环境的商户号", title: "接支付回调", folder: "shop")),
        Pending(.deepSeek, session: "d", .question, since: ago(21), brief: Brief(title: "清理日志", folder: "api")),
        Pending(.claude, session: "e", .result, since: ago(33), brief: Brief(standing: .review, text: "改了三个文件，请看一下改动。", title: "整理订单接口", folder: "shop")),
        Pending(.antigravity, session: "f", .result, since: ago(50), brief: Brief(title: "画首页草图")),
        Pending(.claude, session: "g", .result, since: ago(70), brief: Brief(standing: .done, text: "README 补好了。", title: "补文档", folder: "shop"))
    ].filter { item in picture.clients.contains { $0.source == item.source } })
    picture.tidied = [Tidied(item: Pending(.claude, session: "h", .result, since: ago(95), brief: Brief(standing: .done, text: "登录页改好了，测试都过了。", title: "修登录页", folder: "shop")), at: ago(90))]
    let build = Rule(client: .claude, tool: "Bash", match: .prefix, text: "swift build", folder: shop, made: ago(60 * 26))
    picture.book = RuleBook(details: true, allows: true, rules: [
        build, Rule(client: .claude, tool: "Bash", match: .exact, text: "swift test --filter InboxTests", folder: shop, made: ago(60 * 50)),
        Rule(client: .codex, tool: "Edit", match: .tool, folder: "/Users/me/Work/pay", made: ago(60 * 80))
    ])
    picture.handled = [
        Handled(at: ago(12), app: Source.claude.rawValue, ask: Ask(tool: "Bash", kind: .command, detail: "swift build -c release", folder: shop), rule: build.line),
        Handled(at: ago(47), app: Source.claude.rawValue, ask: Ask(tool: "Bash", kind: .command, detail: "swift build --build-tests", folder: shop), rule: build.line)
    ]
    if let page = await renderPreview(InboxView(desk: picture).frame(width: 560, height: 1700)) {
        try? page.write(to: root.appendingPathComponent("inbox-window.png"))
    } else { check(false, "the list's page renders") }
    if let list = await renderPreview(ListView(desk: picture)) {
        try? list.write(to: root.appendingPathComponent("inbox-list.png"))
    } else { check(false, "the list beside the ball renders") }
    check(InboxStrip.shows(picture) && picture.pending.first?.kind == .approval && (picture.pending.first.map(picture.rules(for:)) ?? []).map(\.match) == [.exact, .prefix],
          "pictures of a made-up list are in .build: inbox-window.png and inbox-list.png")

    await finish(failures == 0 ? "PASS" : "FAIL")
}
#endif
