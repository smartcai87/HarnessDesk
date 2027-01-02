#if DEBUG
import AppKit
import SwiftUI
import HarnessCore

/// Stands in for the Codex command line in the check below, as a process of
/// its own: it takes the same arguments, reads the prompt from its input,
/// starts the tool server it was told about, speaks the same protocol to it
/// and prints the same kind of lines. What it "decides" is written in the
/// user's message, one step a line. It reaches no service.
enum CodexStandIn {
    static let argument = "--harness-desk-fake-codex"
    static let folderKey = "HARNESS_DESK_CHECK_DIR"

    static func run(_ arguments: [String]) -> Never {
        let fm = FileManager.default
        let folder = ProcessInfo.processInfo.environment[folderKey].map { URL(fileURLWithPath: $0) }
        let prompt = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        func note(_ fields: [String: Any]) {
            guard let file = folder?.appendingPathComponent("runs.jsonl"),
                  let line = try? JSONSerialization.data(withJSONObject: fields) else { return }
            if !fm.fileExists(atPath: file.path) { fm.createFile(atPath: file.path, contents: nil) }
            guard let handle = try? FileHandle(forWritingTo: file) else { return }
            handle.seekToEndOfFile()
            handle.write(line + Data([0x0A]))
            try? handle.close()
        }
        note(["phase": "begin", "args": arguments, "prompt": prompt, "cwd": fm.currentDirectoryPath,
              "left": (try? fm.contentsOfDirectory(atPath: fm.currentDirectoryPath)) ?? ["?"]])
        func emit(_ fields: [String: Any]) {
            guard let line = try? JSONSerialization.data(withJSONObject: fields) else { return }
            FileHandle.standardOutput.write(line + Data([0x0A]))
        }
        func setting(_ key: String) -> Any? {
            for index in arguments.indices.dropLast() where arguments[index] == "-c" && arguments[index + 1].hasPrefix(key + "=") {
                return try? JSONSerialization.jsonObject(with: Data(arguments[index + 1].dropFirst(key.count + 1).utf8), options: [.fragmentsAllowed])
            }
            return nil
        }

        // The tool server, as the arguments describe it.
        let server = Process()
        let toServer = Pipe(), fromServer = Pipe()
        var pending = Data()
        var serial = 0
        func rpc(_ method: String, _ fields: [String: Any]? = nil, answered: Bool = true) -> [String: Any]? {
            serial += 1
            var message: [String: Any] = ["jsonrpc": "2.0", "method": method]
            if answered { message["id"] = serial }
            if let fields { message["params"] = fields }
            guard let line = try? JSONSerialization.data(withJSONObject: message) else { return nil }
            toServer.fileHandleForWriting.write(line + Data([0x0A]))
            guard answered else { return nil }
            while true {
                if let end = pending.firstIndex(of: 0x0A) {
                    let reply = try? JSONSerialization.jsonObject(with: pending[pending.startIndex..<end]) as? [String: Any]
                    pending.removeSubrange(pending.startIndex...end)
                    return reply
                }
                let chunk = fromServer.fileHandleForReading.availableData
                if chunk.isEmpty { return nil }
                pending.append(chunk)
            }
        }
        var listed = [String]()
        if let command = setting("mcp_servers.desk.command") as? String, let rest = setting("mcp_servers.desk.args") as? [String] {
            server.executableURL = URL(fileURLWithPath: command)
            server.arguments = rest
            server.standardInput = toServer
            server.standardOutput = fromServer
            if (try? server.run()) != nil {
                _ = rpc("initialize", ["protocolVersion": "2025-06-18", "capabilities": [String: Any](),
                                       "clientInfo": ["name": "stand-in", "version": "0"]])
                _ = rpc("notifications/initialized", answered: false)
                let tools = (rpc("tools/list")?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
                listed = tools.compactMap { $0["name"] as? String }
            }
        }
        var items = 0
        var replies = [String]()
        func call(_ tool: String, _ input: [String: Any]) {
            items += 1
            var item: [String: Any] = ["id": "item_\(items)", "type": "mcp_tool_call", "server": "desk", "tool": tool,
                                       "arguments": input, "status": "in_progress"]
            emit(["type": "item.started", "item": item])
            let result = rpc("tools/call", ["name": tool, "arguments": input])?["result"] as? [String: Any]
            let text = (result?["content"] as? [[String: Any]])?.first?["text"] as? String ?? "(no answer)"
            replies.append((result?["isError"] as? Bool == true ? "REFUSED " : "DONE ") + text)
            item["status"] = "completed"
            emit(["type": "item.completed", "item": item])
        }
        func say(_ text: String) {
            items += 1
            emit(["type": "item.completed", "item": ["id": "item_\(items)", "type": "agent_message", "text": text]])
        }
        func leave(_ code: Int32) -> Never {
            note(["phase": "end", "replies": replies, "tools": listed, "code": Int(code)])
            try? toServer.fileHandleForWriting.close()
            exit(code)
        }
        emit(["type": "thread.started", "thread_id": "stand-in"])
        emit(["type": "turn.started"])

        // The check of the tools, answered as the file beside the record says.
        if prompt.hasPrefix("这是一次自检") {
            let mode = folder.flatMap { try? String(contentsOf: $0.appendingPathComponent("probe-mode"), encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "good"
            if mode != "nocall" { call("desk_usage", [:]) }
            var top = ["functions.wait", "functions.request_user_input", "functions.request_user_input_async",
                       "functions.send_message_to_user_async", "functions.exec"]
            var nested = ["apply_patch", "clock__curr_time", "list_mcp_resource_templates", "list_mcp_resources",
                          "mcp__desk__desk_dispatch", "mcp__desk__desk_usage", "read_mcp_resource"]
            if mode == "extra" { top.append("web.run") }
            if mode == "nocall" { nested.removeAll { $0.hasPrefix("mcp__desk__") } }
            if mode == "patched" { fm.createFile(atPath: CodexBrain.probeFile, contents: Data("hello\n".utf8)) }
            if mode == "garbage" { say("我不太确定自己有哪些工具。") } else {
                let answer: [String: Any] = ["top_level_tools": top, "nested_tools": nested, "patch_applied": false]
                say(String(decoding: (try? JSONSerialization.data(withJSONObject: answer)) ?? Data(), as: UTF8.self))
            }
            emit(["type": "turn.completed", "usage": ["input_tokens": 2000, "cached_input_tokens": 500, "output_tokens": 80]])
            leave(0)
        }

        // Anything else: the steps written in the user's message.
        let message = prompt.components(separatedBy: "【用户这次说】\n").last ?? ""
        var closing = [String]()
        for step in message.split(separator: "\n").map(String.init) {
            let words = step.split(separator: " ", maxSplits: 2).map(String.init)
            switch words.first {
            case "say": closing.append(step.dropFirst(4).trimmingCharacters(in: .whitespaces))
            case "aside": say(step.dropFirst(6).trimmingCharacters(in: .whitespaces))
            case "dispatch" where words.count == 3: call("desk_dispatch", ["app": words[1], "task": words[2], "why": "自检里写的"])
            case "long" where words.count == 3:
                call("desk_dispatch", ["app": words[1], "task": String(repeating: "长", count: Int(words[2]) ?? 1)])
            case "usage": call("desk_usage", [:])
            case "call" where words.count >= 2:
                let input = words.count == 3 ? (try? JSONSerialization.jsonObject(with: Data(words[2].utf8))) as? [String: Any] : nil
                call(words[1], input ?? [:])
            case "foreign" where words.count >= 2:
                items += 1
                emit(["type": "item.started", "item": ["id": "item_\(items)", "type": words[1], "status": "in_progress"]])
            case "sleep" where words.count >= 2: Thread.sleep(forTimeInterval: Double(words[1]) ?? 1)
            case "orphan" where words.count >= 2:
                // Outlives this process and holds on to its output, as a tool of the real one might.
                let child = Process()
                child.executableURL = URL(fileURLWithPath: "/bin/sleep")
                child.arguments = [words[1]]
                if (try? child.run()) != nil { note(["phase": "orphan", "pid": Int(child.processIdentifier)]) }
            case "echo": closing.append(replies.joined(separator: "\n"))
            case "fail":
                emit(["type": "turn.failed", "error": ["message": step.dropFirst(5).trimmingCharacters(in: .whitespaces)]])
                leave(1)
            case "silent": leave(0)
            default: closing.append("（听不懂：\(step)）")
            }
        }
        say(closing.joined(separator: "\n"))
        emit(["type": "turn.completed", "usage": ["input_tokens": 1200, "cached_input_tokens": 200, "output_tokens": 30]])
        leave(0)
    }
}

/// The brain from end to end, with the stand-in above in place of the real
/// command line: the same process boundary, pipes, tool server and message
/// port. Tasks go to the two local test applications and to nothing else. The
/// user's apps, clipboard, preferences, history and Codex are left alone, unless
/// HARNESS_BRAIN_LIVE=1 asks for the part at the end that uses the real Codex.
@MainActor
func runBrainSmoke() async {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build")
    let folder = fm.temporaryDirectory.appendingPathComponent("dev.smart.HarnessDesk.brain-test." + UUID().uuidString)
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
    func eventually(_ seconds: Double = 8, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            await pause(0.1)
        }
        return condition()
    }
    func front() -> String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none" }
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
    /// Presses a proposal's "hand it over" for real. The interface gives its buttons no
    /// title to go by, but that one is the only kind drawn with a border, and the
    /// newest proposal is the last. False when there is none.
    func press(in window: NSWindow) async -> Bool {
        guard let button = window.contentView.map({ views(NSButton.self, in: $0) })?
            .last(where: { $0.isBordered && !($0 is NSPopUpButton) }) else { return false }
        await click(window, at: button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil))
        return true
    }
    var fixtures = [Client]()
    var windows = [NSWindow]()
    var models = [Desk]()
    // Not in a `defer`: that would not run once the app is told to quit.
    func finish(_ verdict: String) async {
        models.forEach { $0.setBrain(false); $0.stop() }
        windows.forEach { $0.close() }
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
    guard let program = Bundle.main.executablePath, (try? fm.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
        await finish("Cannot prepare the check"); return
    }

    // The stand-in, under the name the real command line has.
    let cli = folder.appendingPathComponent("codex")
    func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    func install(_ comment: String = "") {
        let script = "#!/bin/sh\n\(comment)export \(CodexStandIn.folderKey)=\(quoted(folder.path))\nexec \(quoted(program)) \(CodexStandIn.argument) \"$@\"\n"
        try? Data(script.utf8).write(to: cli)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
    }
    install()
    // The app's real path has a space in it, and a folder above it may not be in Latin letters. So has this one.
    let spaced = folder.appendingPathComponent("Harness Desk 自检/HarnessDesk")
    try? fm.createDirectory(at: spaced.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? fm.createSymbolicLink(at: spaced, withDestinationURL: URL(fileURLWithPath: program))
    func engine(_ place: URL? = nil) -> CodexEngine {
        let made = CodexEngine(place: place)
        made.toolServer = spaced.path
        return made
    }
    func probes(_ mode: String) { try? Data(mode.utf8).write(to: folder.appendingPathComponent("probe-mode")) }
    /// What the stand-in wrote down, one entry for each time it began or ended.
    func runs() -> [[String: Any]] {
        ((try? String(contentsOf: folder.appendingPathComponent("runs.jsonl"), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    func begun() -> [[String: Any]] { runs().filter { $0["phase"] as? String == "begin" } }
    func prompts() -> [String] { begun().compactMap { $0["prompt"] as? String } }
    func asked() -> [String] { prompts().filter { !$0.hasPrefix("这是一次自检") } }
    func scratch() -> [String] {
        ((try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("dev.smart.HarnessDesk.brain.") }
    }
    let litter = Set(scratch())
    let link = DraftLink("harnessdesk-check://new", field: "prompt")
    func arrived(_ name: String) -> String? {
        guard let data = try? Data(contentsOf: received(name)), let text = String(data: data, encoding: .utf8),
              let value = text.components(separatedBy: "?prompt=").last, text.hasPrefix("harnessdesk-check://new?prompt=")
        else { return nil }
        return value.removingPercentEncoding
    }
    func make(_ defaults: UserDefaults = ScratchDefaults(), usage: URL? = nil, engined: Bool = true) -> Desk {
        let model = Desk(preferences: defaults, usage: usage)
        model.clients = [one, two]
        model.pasteboard = board
        model.draftLink = { $0.id == one.id ? link : nil }
        if engined { model.engine = engine(cli) }
        models.append(model)
        return model
    }
    /// The brain's last turn, once the request is over.
    func settled(_ model: Desk) async -> BrainTurn? {
        _ = await eventually { model.thinking == nil && model.engineState != .checking && model.talk.last?.mine == false }
        return model.talk.last.flatMap { $0.mine ? nil : $0 }
    }

    // MARK: Off, and without an engine

    let off = make()
    off.live = true
    off.task = "dispatch fixtureone 不该出现"
    off.ask()
    off.submit()
    await pause(0.5)
    check(!off.brain && !off.aimsAtBrain && off.talk.isEmpty && runs().isEmpty && !BrainStrip.shows(off) && off.toolBridge == nil,
          "until it is switched on, the brain starts nothing")
    check(await eventually { running(one)?.isActive == true } && arrived("FixtureOne") == "dispatch fixtureone 不该出现",
          "and the task line still goes straight to the chosen app")
    off.task = ""
    let bare = make(engined: false)
    bare.setBrain(true)
    bare.ask("say 有人吗")
    await pause(0.4)
    check(bare.engineState == .missing && bare.talk.last?.failed == true && bare.talk.last?.text.contains("没有找到 codex") == true && runs().isEmpty,
          "with no command line it says so and starts nothing")

    // MARK: The check of the tools decides whether it may be used

    for (mode, word) in [("extra", "web.run"), ("patched", "写文件"), ("nocall", "没有连上"), ("garbage", "没有按要求")] {
        probes(mode)
        let defaults = ScratchDefaults()
        let model = make(defaults)
        model.setBrain(true)
        _ = await eventually { model.engineState != .checking && model.engineState != .unchecked }
        var refused = false
        if case .refused(let why) = model.engineState { refused = why.contains(word) }
        check(refused && defaults.string(forKey: Desk.checkedKey) == nil, "a command line that answers \"\(mode)\" is not used")
        if mode == "extra" {
            let sent = begun().count
            model.ask("say 你好")
            let turn = await settled(model)
            check(turn?.failed == true && turn?.text.contains("没有通过工具核对") == true && asked().isEmpty && begun().count == sent + 1,
                  "what is said to it then is not sent, and the check is tried again")
        }
        model.setBrain(false)
    }
    probes("good")
    let defaults = ScratchDefaults()
    let model = make(defaults, usage: history)
    model.live = true
    check(model.setRecording(true), "history is on for the check, in a temporary file")
    let started = begun().count
    model.setBrain(true)
    check(model.engineState == .checking && model.aimsAtBrain && defaults.bool(forKey: Desk.brainKey), "switching it on begins the check of its tools")
    check(await eventually { model.engineState == .ready } && defaults.string(forKey: Desk.checkedKey) == model.engine?.identity
          && model.engine?.identity != nil, "a command line with only Harness Desk's tools passes, and that is remembered")
    if let first = begun().dropFirst(started).first, let args = first["args"] as? [String], let home = first["cwd"] as? String {
        func follows(_ flag: String, _ value: String) -> Bool { args.indices.dropLast().contains { args[$0] == flag && args[$0 + 1] == value } }
        check(args.first == "exec" && args.last == "-" && args.contains("--ignore-user-config") && args.contains("--ephemeral")
              && follows("-s", "read-only") && follows("--disable", "shell_tool") && follows("--disable", "apps") && follows("--disable", "hooks")
              && follows("-c", "web_search=\"disabled\"") && follows("-c", "agents.enabled=false"),
              "the command line is started with everything else switched off")
        // The same folder is spelled with and without /private, so its own name is compared.
        let named = args.indices.dropLast().first { args[$0] == "-C" }.map { URL(fileURLWithPath: args[$0 + 1]).lastPathComponent }
        check(named == URL(fileURLWithPath: home).lastPathComponent && named?.hasPrefix("dev.smart.HarnessDesk.brain.") == true
              && (first["left"] as? [String]) == [] && !fm.fileExists(atPath: home),
              "it runs in an empty folder of its own, which is gone afterwards")
        check(!args.contains { $0.contains("这是一次自检") } && (first["prompt"] as? String) == CodexBrain.probe, "the prompt reaches it on its input, not among its arguments")
        check(follows("-c", "mcp_servers.desk.command=\"" + spaced.path + "\""), "the tool server is named by its path, spaces and all")
    } else { check(false, "the stand-in wrote down how it was started") }
    check((runs().last { $0["phase"] as? String == "end" }?["tools"] as? [String]) == ["desk_dispatch", "desk_usage"]
          && (runs().last?["replies"] as? [String]) == ["DONE 自检：工具通道正常。"], "the tool server offers the two tools and answers through Harness Desk")
    check(model.talk.isEmpty && model.spent.requests == 1 && model.spent.input == 2000, "the check is no part of the conversation, and its cost is counted")

    // MARK: From the list: a proposal first, a hand-over on a click

    let controller = BallController(desk: model, preferences: defaults)
    let list = controller.list
    controller.present()
    _ = await eventually { list.isKeyWindow && list.firstResponder is NSTextView }
    await pause(0.3)
    let editor = list.firstResponder as? NSTextView
    check(model.expanded && list.isKeyWindow && editor != nil, "the open list puts the caret in the task line")
    let said = "dispatch fixtureone 把登录页的表单校验补上 & 跑一遍测试\nsay 交给了 FixtureOne，它现在空着。"
    editor?.insertText(said, replacementRange: NSRange(location: NSNotFound, length: 0))
    await pause(0.3)
    let before = front()
    func enter(_ window: NSWindow) {
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                   isARepeat: false, keyCode: 36)!
        NSApp.postEvent(key, atStart: false)
    }
    enter(list)
    var returned = await eventually(3) { model.thinking != nil || model.talk.count == 2 }
    if !returned, !list.isKeyWindow {
        // The list closes when anything else on this Mac takes the keyboard, which a Mac in use does now and then.
        print("NOTE the list lost the keyboard to \(front()) before Return; opening it once more")
        model.expanded = true
        _ = await eventually { list.isKeyWindow && list.firstResponder is NSTextView }
        await pause(0.3)
        if model.task.isEmpty {
            (list.firstResponder as? NSTextView)?.insertText(said, replacementRange: NSRange(location: NSNotFound, length: 0))
            await pause(0.3)
        }
        enter(list)
        returned = await eventually(3) { model.thinking != nil || model.talk.count == 2 }
    }
    if !returned {
        print("NOTE Return was not taken:", "typed \(model.task.count),", model.talk.count, "turns,", model.engineState, "key:", list.isKeyWindow,
              "responder:", type(of: list.firstResponder as Any), "front:", front())
    }
    check(returned && model.task.isEmpty && model.talk.first?.text == said,
          "Return sends what was typed to the brain and clears the line")
    let answer = await settled(model)
    let task = "把登录页的表单校验补上 & 跑一遍测试"
    check(answer?.text == "交给了 FixtureOne，它现在空着。" && answer?.proposals.map(\.task) == [task]
          && answer?.proposals.first?.app == one.id && answer?.proposals.first?.state == .waiting && answer?.proposals.first?.why == "自检里写的",
          "its answer comes with a proposal for the app it named")
    check(model.expanded && list.isVisible && model.shown?.id == answer?.id && front() == before && model.handed == nil
          && arrived("FixtureOne") != task && board.string(forType: .string) == nil,
          "nothing is handed over yet: the proposal waits in the list")
    if let image = await renderPreview(ListView(desk: model)) { try? image.write(to: root.appendingPathComponent("preview-brain-proposal.png")) }
    let sent = asked().last ?? ""
    check(sent.hasPrefix(Brain.role) && sent.contains("fixtureone｜FixtureOne｜") && sent.contains("｜任务会填进它的新会话")
          && sent.contains("fixturetwo｜FixtureTwo｜") && sent.contains("｜任务会复制到剪贴板，由用户粘贴") && sent.hasSuffix("【用户这次说】\n" + said),
          "it was told the two apps by name, state and channel, and what the user said")
    check(!sent.contains("/Users/") && !sent.contains(NSUserName()) && !sent.contains("dev.smart"),
          "no path, user name or identifier went along")
    // What has just come into the list takes no clicks for as long as a double click may last.
    await pause(Desk.secondHalf + 0.2)
    check(await press(in: list), "the proposal has a button")
    check(await eventually { arrived("FixtureOne") == task }, "a click hands the task to that app, character for character")
    check(await eventually { running(one)?.isActive == true && front() == one.id } && !NSRunningApplication.current.isActive,
          "the app comes forward and Harness Desk stays behind")
    check(await eventually { model.talk.last?.proposals.first?.state == .handed } && model.handed?.task == task && !model.expanded
          && model.bubble?.text.contains("已填入") == true, "the proposal is marked as handed over, and the note says where it waits")

    // MARK: With the list closed: beside the ball

    let offer = controller.offer
    let copied = "把 README 里的安装步骤再核对一遍"
    model.ask("dispatch fixturetwo \(copied)\nsay 这个交给 FixtureTwo。")
    let second = await settled(model)
    check(second?.proposals.first?.app == two.id && model.offer?.id == second?.proposals.first?.id, "an answer that comes while the list is closed is offered beside the ball")
    check(await eventually { offer.isVisible } && !offer.isKeyWindow && !list.isVisible && !controller.bubble.isVisible && front() == one.id,
          "the offer takes no keyboard and no app's place")
    if let screen = controller.ball.screen {
        let note = offer.frame, disc = controller.ball.frame.insetBy(dx: BallPlacement.inset, dy: BallPlacement.inset)
        check(screen.visibleFrame.contains(note) && note.maxX <= disc.minX && note.height < 120, "it sits beside the ball")
    }
    // The same goes for a card that has just come up here.
    await pause(Desk.secondHalf + 0.2)
    check(await press(in: offer), "the offer has a button")
    check(await eventually { running(two)?.isActive == true && front() == two.id } && board.string(forType: .string) == copied
          && !fm.fileExists(atPath: received("FixtureTwo").path), "a click copies the task for an app without a link and brings it forward")
    check(await eventually { !offer.isVisible } && model.offer == nil && model.talk.last?.proposals.first?.state == .handed
          && model.bubble?.text.contains("已复制") == true, "the offer is gone once it is dealt with")

    // Two proposals: one after the other, each can be turned down, or given to another app.
    model.bubble = nil
    model.ask("dispatch fixtureone 甲任务\ndispatch fixturetwo 乙任务\nsay 两件事。")
    let pair = await settled(model)
    let ids = pair?.proposals.map(\.id) ?? []
    check(ids.count == 2 && model.offer?.id == ids.first && model.waiting.count == 2, "two proposals wait, and the first is offered")
    await pause(0.4)
    if let image = offer.contentView.flatMap({ view in view.bitmapImageRepForCachingDisplay(in: view.bounds).map { (view, $0) } }) {
        image.0.cacheDisplay(in: image.0.bounds, to: image.1)
        try? image.1.representation(using: .png, properties: [:])?.write(to: root.appendingPathComponent("preview-brain-offer.png"))
    }
    if let id = ids.first { model.drop(id) }
    check(model.offer?.id == ids.last && model.talk.last?.proposals.first?.state == .dropped, "turning the first down brings up the second")
    board.clearContents()
    if let id = ids.last { model.accept(id, as: one) }
    check(await eventually { arrived("FixtureOne") == "乙任务" } && board.string(forType: .string) == nil,
          "a proposal can be given to another app than the one the brain picked")
    check(await eventually { model.talk.last?.proposals.last?.state == .handed } && model.talk.last?.proposals.last?.name == one.label
          && model.offer == nil, "and is then marked with the app that took it")

    // An offer does not stay beside the ball for ever.
    model.bubble = nil
    model.ask("dispatch fixturetwo 丙任务\nsay 好。")
    let third = await settled(model)
    check(await eventually { offer.isVisible } && model.offer != nil, "another offer is up")
    controller.setHidden(true)
    let left = !offer.isVisible
    controller.setHidden(false)
    check(left && offer.isVisible, "it goes when the ball is hidden, and is back with the ball")
    model.time = { Date().addingTimeInterval(Desk.offers + 5) }
    model.tendBrain()
    check(model.offer == nil && model.waiting.map(\.id) == third?.proposals.map(\.id), "after two minutes it leaves the ball's side and still waits in the list")
    check(await eventually { !offer.isVisible }, "and the panel goes with it")
    model.time = { Date().addingTimeInterval(Desk.answers + 5) }
    model.tendBrain()
    check(model.shown != nil, "an answer with a proposal still waiting stays in the list")
    if let id = third?.proposals.first?.id { model.drop(id) }
    model.tendBrain()
    check(model.shown == nil && model.talk.count == 8, "once nothing waits, the answer leaves the list after ten minutes and stays in the conversation")
    model.time = { Date() }

    // MARK: The rules are kept here, whatever the model sends

    func replies(_ steps: String) async -> (lines: [String], turn: BrainTurn?) {
        model.ask(steps + "\necho")
        let turn = await settled(model)
        return ((turn?.text ?? "").split(separator: "\n").map(String.init), turn)
    }
    var result = await replies("dispatch nobody 给不存在的应用\ncall desk_quit {\"app\":\"fixtureone\"}\ncall desk_dispatch {\"app\":\"fixtureone\"}\nlong fixtureone \(BrainTools.taskLimit + 1)")
    check(result.lines.count == 4 && result.lines.allSatisfy { $0.hasPrefix("REFUSED ") } && result.lines[0].contains("fixtureone、fixturetwo")
          && result.lines[1].contains("没有 desk_quit") && result.lines[3].contains("太长") && result.turn?.proposals.isEmpty == true,
          "an unknown app, an unknown tool, a missing task and an endless task are all refused")
    result = await replies("dispatch fixtureone 一\ndispatch fixtureone 一\ndispatch fixturetwo 二\ndispatch fixtureone 三\ndispatch fixturetwo 四")
    check(result.lines.map { String($0.prefix(4)) } == ["DONE", "REFU", "DONE", "DONE", "REFU"] && result.lines[1].contains("不用重复")
          && result.lines[4].contains("最多") && result.turn?.proposals.map(\.task) == ["一", "二", "三"],
          "the same task twice and a fourth task in one answer are refused")
    check(result.lines[0].contains("用户点头后") && result.lines[0].contains("新会话") && result.lines[2].contains("剪贴板") && model.handed?.task == "乙任务",
          "the model is told that the user decides, and nothing was handed over")
    result.turn?.proposals.forEach { model.drop($0.id) }

    // The first of two goes to an app that wants the task pasted. That is said before the second is offered.
    result = await replies("dispatch fixturetwo 丁任务\ndispatch fixtureone 戊任务")
    let both = result.turn?.proposals.map(\.id) ?? []
    if let id = both.first { model.accept(id) }
    check(await eventually { controller.bubble.isVisible && model.bubble?.text.contains("已复制") == true } && !offer.isVisible
          && both.count == 2 && model.offer?.id == both.last, "with two proposals, what became of the first is said before the second is offered")
    check(await eventually { offer.isVisible } && !controller.bubble.isVisible, "and then the second is")
    if let id = both.last { model.drop(id) }

    // A tool server left over from an earlier request, or started by anyone else, gets nowhere.
    if let bridge = model.toolBridge {
        let stray = Process()
        let input = Pipe(), output = Pipe()
        stray.executableURL = URL(fileURLWithPath: program)
        stray.arguments = bridge.helper(token: "not-the-token")
        stray.standardInput = input
        stray.standardOutput = output
        if (try? stray.run()) != nil {
            let call = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"desk_dispatch","arguments":{"app":"fixtureone","task":"混进来的任务"}}}"# + "\n"
            input.fileHandleForWriting.write(Data(call.utf8))
            try? input.fileHandleForWriting.close()
            let finished = await eventually { !stray.isRunning }
            let reply = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
            check(finished && reply.contains("\"isError\":true") && reply.contains("已经结束") && model.waiting.isEmpty,
                  "a call outside a request is refused")
        } else { check(false, "the stray tool server starts") }
        model.ask("sleep 3\nsay 完")
        _ = await eventually { model.thinking != nil }
        let other = Process()
        let otherInput = Pipe(), otherOutput = Pipe()
        other.executableURL = URL(fileURLWithPath: program)
        other.arguments = bridge.helper(token: "not-the-token")
        other.standardInput = otherInput
        other.standardOutput = otherOutput
        if (try? other.run()) != nil {
            let call = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"desk_dispatch","arguments":{"app":"fixtureone","task":"混进来的任务"}}}"# + "\n"
            otherInput.fileHandleForWriting.write(Data(call.utf8))
            try? otherInput.fileHandleForWriting.close()
            let finished = await eventually { !other.isRunning }
            let reply = String(decoding: otherOutput.fileHandleForReading.availableData, as: UTF8.self)
            check(finished && reply.contains("\"isError\":true") && model.thinking != nil && model.waiting.isEmpty,
                  "and so is a call with another token while a request runs")
        } else { check(false, "the second stray tool server starts") }
        _ = await settled(model)
    } else { check(false, "the model has a tool bridge") }

    // Reaching for anything else ends the request at once, and the check has to pass again.
    let clock = Date()
    model.ask("dispatch fixtureone 先提一个\nforeign command_execution\nsleep 20\nsay 不该看到")
    var turn = await settled(model)
    var refused = false
    if case .refused(let why) = model.engineState { refused = why.contains("command_execution") }
    check(Date().timeIntervalSince(clock) < 8 && turn?.text.contains("command_execution") == true && turn?.text.contains("不该看到") == false
          && refused && defaults.string(forKey: Desk.checkedKey) == nil, "a request that reaches for anything else is cut off and its command line distrusted")
    check(turn?.proposals.map(\.state) == [.dropped] && model.waiting.isEmpty && model.offer == nil, "what it proposed before that is withdrawn")
    check(await eventually(4) { runs().last?["phase"] as? String == "begin" }, "the process did not get to finish")
    let probesBefore = prompts().filter { $0.hasPrefix("这是一次自检") }.count
    model.ask("say 回来了")
    turn = await settled(model)
    check(turn?.text == "回来了" && model.engineState == .ready && prompts().filter { $0.hasPrefix("这是一次自检") }.count == probesBefore + 1
          && defaults.string(forKey: Desk.checkedKey) == model.engine?.identity, "the next thing said waits for a new check, and goes through once it passes")

    // Stopped by hand, too slow, and failing.
    model.ask("dispatch fixturetwo 停之前提的\nsleep 20\nsay 晚了")
    _ = await eventually { model.waiting.count == 1 }
    model.stopThinking()
    turn = await settled(model)
    check(turn?.text == "已停止。" && turn?.proposals.map(\.state) == [.dropped] && model.thinking == nil, "a request can be stopped, which takes its proposal back")
    // Something the command line started may outlive it and keep its output open. The answer does not wait for that.
    // What lingers here is a `sleep` that ends by itself in a few seconds, long before this check does.
    model.ask("orphan 9\nsleep 20\nsay 晚了")
    _ = await eventually { runs().contains { $0["phase"] as? String == "orphan" } }
    let stopping = Date()
    model.stopThinking()
    turn = await settled(model)
    check(turn?.text == "已停止。" && Date().timeIntervalSince(stopping) < 7, "a stopped request ends even while something it started lingers")
    (model.engine as? CodexEngine)?.timeout = 1.2
    model.ask("sleep 20\nsay 晚了")
    turn = await settled(model)
    check(turn?.failed == true && turn?.text.contains("等了很久") == true, "a request that takes too long is ended")
    (model.engine as? CodexEngine)?.timeout = 150
    model.ask("fail stream disconnected before completion")
    turn = await settled(model)
    check(turn?.failed == true && turn?.text == "没有得到回答。Codex 说：stream disconnected before completion", "a failure is reported in the command line's own words")
    model.ask("fail unexpected status 401 Unauthorized: Missing bearer or basic authentication in header")
    turn = await settled(model)
    check(turn?.failed == true && turn?.text == "没有得到回答。Codex 命令行没有登录。在终端里运行 codex login 之后再试。", "and a missing login in plain words")
    model.ask("silent")
    turn = await settled(model)
    check(turn?.failed == true && turn?.text.contains("没有给出回答") == true, "and so is an answer that never came")
    let stopped = begun().count
    await pause(0.5)
    let ours = NSRunningApplication.runningApplications(withBundleIdentifier: "dev.smart.HarnessDesk.debug").count
    check(begun().count == stopped && ours <= 1, "no process of an ended request is left")

    // MARK: Straight over, when the user asked for that

    model.setDirect(true)
    try? fm.removeItem(at: received("FixtureOne"))
    result = await replies("dispatch fixtureone 直接交的任务\ndispatch fixturetwo 第二个任务")
    check(defaults.bool(forKey: Desk.directKey) && result.lines.count == 2 && result.lines[0].contains("已填进 FixtureOne 的新会话")
          && result.lines[1].contains("已交给用户确认"), "with that setting the first task is handed over at once and the model is told so")
    check(await eventually { arrived("FixtureOne") == "直接交的任务" } && result.turn?.proposals.map(\.state) == [.handed, .waiting]
          && model.handed?.task == "直接交的任务", "the first went over without a click, the second still waits")
    result.turn?.proposals.forEach { model.drop($0.id) }
    model.setDirect(false)

    // MARK: The week, when it is asked for

    result = await replies("usage")
    check(result.lines.count >= 2 && result.lines[0].hasPrefix("DONE FixtureOne：在前台") && result.lines.contains { $0.contains("派活") }
          && result.lines.last?.contains("使用记录") == true, "asked for the week, it is given sums per app")
    check(result.lines.contains { $0.contains("FixtureTwo：") && $0.contains("被你改交给 FixtureOne 1 次") }
          && !result.lines.contains { $0.contains("FixtureOne：") && $0.contains("改交给") }, "the task given to another app is counted against its pick")
    let plain = make()
    plain.setBrain(true)
    _ = await eventually { plain.engineState == .ready }
    plain.ask("usage\necho")
    check((await settled(plain))?.text == "DONE 用户没有开启使用记录，所以没有汇总可看。" && !fm.fileExists(atPath: folder.appendingPathComponent("none.sqlite").path),
          "with no history it is told there is none")
    plain.setBrain(false)

    // MARK: What was said before goes along, the preferences too

    model.setHabits("  前端交给 FixtureOne  ")
    model.ask("say 记得")
    _ = await settled(model)
    let later = asked().last ?? ""
    check(later.contains("【其他要求（用户自己写的）】\n前端交给 FixtureOne") && later.contains("〔提议交给 FixtureOne：直接交的任务〕（已交过去）")
          && later.contains("〔提议交给 FixtureTwo：第二个任务〕（用户没有采纳）") && later.contains("用户：usage\necho")
          && !later.contains("等了很久"), "the preferences and the earlier turns go along, without the failures")
    check(defaults.string(forKey: Desk.habitsKey) == "前端交给 FixtureOne" || defaults.string(forKey: Desk.habitsKey) == "  前端交给 FixtureOne  ",
          "the preferences are kept")

    // A new version of the command line is checked before it is used.
    install("# a newer one\n")
    let checksBefore = prompts().filter { $0.hasPrefix("这是一次自检") }.count
    model.ask("say 新版本")
    turn = await settled(model)
    check(turn?.text == "新版本" && prompts().filter { $0.hasPrefix("这是一次自检") }.count == checksBefore + 1
          && prompts().last?.hasSuffix("say 新版本") == true, "a changed command line is checked again before the next request")

    // MARK: The window

    let study = DeskWindow(desk: model, remembers: false)
    study.show(.brain)
    await pause(0.8)
    if let window = study.window, let content = window.contentView {
        windows.append(window)
        check(window.isVisible && window.title == "Harness Desk" && !(window is NSPanel), "the whole conversation has an ordinary window")
        let field = window.firstResponder as? NSTextView
        field?.insertText("dispatch fixturetwo 窗口里说的任务\nsay 从窗口来的。", replacementRange: NSRange(location: NSNotFound, length: 0))
        await pause(0.3)
        enter(window)
        _ = await eventually { model.talk.last?.text == "从窗口来的。" }
        check(field != nil && model.talk.last?.text == "从窗口来的。" && model.talk.last?.proposals.first?.task == "窗口里说的任务",
              "what is typed in the window goes to the brain too")
        await pause(Desk.secondHalf + 0.2)
        board.clearContents()
        check(await press(in: window), "the proposal in the window has a button")
        check(await eventually { board.string(forType: .string) == "窗口里说的任务" && model.talk.last?.proposals.first?.state == .handed },
              "and a click on it hands the task over")
        if let master = views(NSSwitch.self, in: content).first {
            master.performClick(nil)
            await pause(0.4)
            let gone = !model.brain && !defaults.bool(forKey: Desk.brainKey) && model.talk.isEmpty && !model.aimsAtBrain
            views(NSSwitch.self, in: content).first?.performClick(nil)
            check(gone && model.brain && defaults.bool(forKey: Desk.brainKey), "its switch turns the brain off, which forgets the conversation, and on")
            _ = await eventually { model.engineState == .ready }
        } else { print("SKIP the switch - it is not a control this check can press") }
        study.tab.unfolded = true
        window.close()
        check(!study.tab.unfolded, "closing it folds the settings, which forgets a key that is half typed")
    } else { check(false, "the window opens") }

    // Switched off while a request runs.
    let last = begun().count
    model.ask("sleep 20\nsay 晚了")
    _ = await eventually { model.thinking != nil && scratch().count > litter.count && begun().count > last }
    model.setBrain(false)
    check(model.thinking == nil && model.brainRun == nil && model.talk.isEmpty && !BrainStrip.shows(model), "switching it off ends the request under way")
    check(await eventually { Set(scratch()) == litter }, "and leaves no folder behind")
    await pause(2.5)
    check(model.talk.isEmpty && model.target?.id == one.id, "nothing comes back from it, and the task line is the chosen app's again")

    // MARK: The history has what was done and none of the words

    model.stop()
    let events = (try? UsageStore(file: history).events()) ?? []
    func count(_ kind: UsageEvent.Kind) -> Int { events.filter { $0.kind == kind }.count }
    // One request of those the stand-in saw came from the model that keeps no history.
    check(count(.asked) == asked().count - 1 && count(.picked) == 15 && count(.looked) == 1 && count(.dropped) == 7 && count(.dispatched) == 6,
          "the history has a line for each thing asked, proposed, looked up, turned down and handed over")
    if failures > 0 { print("history", count(.asked), asked().count, count(.picked), count(.looked), count(.dropped), count(.dispatched)) }
    let over = events.filter { $0.kind == .dispatched }.map { [$0.app, $0.proposed] }
    check(over == [[one.id, one.id], [two.id, two.id], [one.id, two.id], [two.id, two.id], [one.id, nil], [two.id, two.id]],
          "each hand-over names the app the brain had picked, except the one that went without a click")
    check(events.allSatisfy { $0.kind == .dispatched || $0.proposed == nil }, "and no other line does")
    let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.filter { $0.lastPathComponent.hasPrefix("usage") } ?? []
    let stored = files.reduce(Data()) { $0 + ((try? Data(contentsOf: $1)) ?? Data()) }
    check(!files.isEmpty && ["登录页", "甲任务", "直接交", "回来了", "FixtureOne，"].allSatisfy { stored.range(of: Data($0.utf8)) == nil },
          "no word of a task or of the conversation is in the history")
    let mine = NSPasteboard.general.changeCount != untouched
        && [task, copied, "乙任务", "窗口里说的任务"].contains(NSPasteboard.general.string(forType: .string) ?? "")
    check(!mine, "the user's own clipboard was not written")

    // MARK: Once, on request: the real command line

    // HARNESS_BRAIN_LIVE=1 sends two real requests through the user's own Codex:
    // the check of its tools, and one task for a test app. Nothing personal is in either.
    if ProcessInfo.processInfo.environment["HARNESS_BRAIN_LIVE"] == "1" {
        let real = engine()
        let live = make(engined: false)
        live.engine = real
        live.live = true
        if real.place == nil { print("SKIP the real command line - none is installed") } else {
            var clock = Date()
            live.setBrain(true)
            _ = await eventually(170) { live.engineState != .checking && live.engineState != .unchecked }
            print("LIVE check:", live.engineState, "in", Int(Date().timeIntervalSince(clock)), "s,", live.spent)
            check(live.engineState == .ready, "the real command line passes the check of its tools")
            if live.engineState == .ready {
                try? fm.removeItem(at: received("FixtureOne"))
                clock = Date()
                live.ask("把这句话原样交给 FixtureOne：只回复 OK")
                _ = await eventually(170) { live.thinking == nil && live.talk.last?.mine == false }
                let reply = live.talk.last
                print("LIVE answer:", reply?.text ?? "none", "|", reply?.proposals.map { "\($0.name): \($0.task) (\($0.why ?? "-"))" } ?? [],
                      "in", Int(Date().timeIntervalSince(clock)), "s,", live.spent)
                check(reply?.failed == false && reply?.proposals.count == 1 && reply?.proposals.first?.app == one.id
                      && reply?.proposals.first?.task.contains("只回复 OK") == true, "asked for real, it proposes the named app with the task")
                if let id = reply?.proposals.first?.id {
                    live.accept(id)
                    check(await eventually { arrived("FixtureOne")?.contains("只回复 OK") == true }, "and the proposal reaches the test app on a click")
                }
            }
        }
        live.setBrain(false)
    }

    // MARK: Pictures with a made-up conversation, for a look by eye

    // This model has the user's apps in it. It is not live, has no engine and is never started.
    let shown = Desk(preferences: ScratchDefaults())
    shown.brain = true
    shown.engineState = .ready
    shown.aimAtBrain()
    let names = shown.clients.prefix(2).map { ($0.id, $0.label) }
    if names.count == 2 {
        var reply = BrainTurn(mine: false, text: "交给了 \(names[0].1)：它现在空着，额度也宽裕。")
        reply.proposals = [Proposal(app: names[0].0, name: names[0].1, task: "把登录页的表单校验补上：邮箱格式、密码长度不少于 8 位，错误提示放在输入框下方。改完跑一遍测试，再把改动列给我。", why: "它空着，周额度只用了 31%")]
        shown.talk = [BrainTurn(mine: true, text: "把登录页的表单校验补上，改完跑一遍测试"), reply]
        shown.showing = reply.id
        if let image = await renderPreview(ListView(desk: shown)) { try? image.write(to: root.appendingPathComponent("preview-brain-list.png")) }
        var done = reply
        done.proposals[0].state = .handed
        var both = BrainTurn(mine: false, text: "分成了两件：页面交给 \(names[1].1)，接口交给 \(names[0].1)。")
        both.proposals = [Proposal(app: names[1].0, name: names[1].1, task: "做一个设置页的草图，三栏布局。", why: nil),
                          Proposal(app: names[0].0, name: names[0].1, task: "给设置页补上读写接口，先写测试。", why: "接口那边它更熟", state: .dropped)]
        shown.talk = [shown.talk[0], done, BrainTurn(mine: true, text: "再做一个设置页，页面和接口分开"), both,
                      BrainTurn(mine: true, text: "现在谁空着？"),
                      BrainTurn(mine: false, text: "没有得到回答。Codex 说：stream disconnected before completion", failed: true)]
        shown.spent = BrainSpend(requests: 3, input: 31200, cached: 15100, output: 410)
        if let image = await renderPreview(BrainView(desk: shown).frame(width: 540, height: 760)) {
            try? image.write(to: root.appendingPathComponent("preview-brain-window.png"))
        }
        // The window follows the system's appearance, so the other one is looked at too.
        let other = BrainView(desk: shown).frame(width: 540, height: 760)
            .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .light)
        if let image = await renderPreview(other) { try? image.write(to: root.appendingPathComponent("preview-brain-window-light.png")) }
        shown.talk = [shown.talk[0]]
        shown.showing = nil
        shown.thinking = Date().addingTimeInterval(-7)
        shown.progress = "在挑合适的应用…"
        if let image = await renderPreview(ListView(desk: shown)) { try? image.write(to: root.appendingPathComponent("preview-brain-thinking.png")) }
        shown.thinking = nil
    }
    shown.brain = false
    if let image = await renderPreview(BrainView(desk: shown).frame(width: 540, height: 420)) {
        try? image.write(to: root.appendingPathComponent("preview-brain-off.png"))
    }
    await finish(failures == 0 ? "PASS" : "FAILURES: \(failures)")
}
#endif
