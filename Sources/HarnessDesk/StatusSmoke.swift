#if DEBUG
import AppKit
import HarnessCore

/// Exercise the actual hook executable without loading any client settings,
/// starting session monitoring, or moving a managed window.
@MainActor
func runStatusSmoke(_ window: NSWindow) async {
    var received: [HookEvent] = []
    let listener = HookBridge { received.append($0) }
    defer { withExtendedLifetime(listener) {} }
    do {
        for client in ["codex", "claude"] {
            let input = Data(#"{"session_id":"sample","tool_name":"Bash","tool_input":{"command":"private"},"hook_event_name":"PermissionRequest"}"#.utf8)
            let task = Process()
            task.executableURL = Bundle.main.executableURL
            task.arguments = ["--harness-desk-event", client]
            let pipe = Pipe(), output = Pipe()
            task.standardInput = pipe
            task.standardOutput = output
            try task.run()
            try pipe.fileHandleForWriting.write(contentsOf: input)
            try pipe.fileHandleForWriting.close()
            for _ in 0..<100 {
                if !task.isRunning && received.last?.source == (client == "codex" ? .codex : .claude) { break }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            let source: Source = client == "codex" ? .codex : .claude
            guard !task.isRunning, task.terminationStatus == 0, output.fileHandleForReading.readDataToEndOfFile().isEmpty,
                  received.last == HookEvent(source: source, input: input) else {
                print("FAIL receiving a private hook event", client)
                exit(1)
            }
        }
        guard received.count == 2 else { exit(1) }
        print("PASS: both hook senders and local message port, no hook response")
        let suite = "dev.smart.HarnessDesk.status-check." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Desk(preferences: defaults)
        model.access = true
        model.running = Set(model.clients.map(\.id))
        var approval = Report()
        approval.approvals = 1
        approval.count = 2
        var question = Report()
        question.waiting = 1
        var result = Report()
        result.count = 1
        var running = Report()
        running.active = 1
        model.reports = [.codex: approval, .claude: result, .deepSeek: question, .antigravity: running]
        if model.clients.compactMap(\.source).count != 4 {
            print("SKIP rendering the four-client preview. Install all four client apps first.")
            NSApp.terminate(nil)
            return
        }
        let view = ClickThroughHosting(rootView: DeskView(desk: model))
        window.contentView = view
        window.setContentSize(NSSize(width: 1060, height: 650))
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 200_000_000)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(view.bounds.width),
            pixelsHigh:Int(view.bounds.height),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,
            isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        view.cacheDisplay(in:view.bounds,to:bitmap)
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath: ".build/status-preview.png"))
        guard model.summary.activity == .approval, model.total == 3 else { exit(1) }
        model.read()
        guard model.total == 0, model.summary.activity == .approval, model.summary.waiting == 1 else { exit(1) }
        print("PASS: clearing unread retained both pending requests")
        model.selected = Source.claude.rawValue
        model.reports[.codex] = approval
        model.reports[.claude] = result
        var badge = Report()
        model.onBadge = { badge = $0 }
        guard model.updateFocus(Source.codex.rawValue), model.reports[.codex] == nil,
              model.focusedID == Source.codex.rawValue, model.selected == Source.claude.rawValue,
              badge.activity == .question, badge.count == 1, badge == model.summary,
              !model.updateFocus(Source.codex.rawValue),
              model.updateFocus("com.apple.finder"), model.focusedID == nil,
              model.updateFocus(Source.claude.rawValue), badge.count == 0, badge.waiting == 1 else {
            print("FAIL: foreground app isolation")
            exit(1)
        }
        print("PASS: actual focus overrides selection, leaving background badges intact")
        NSApp.terminate(nil)
    } catch {
        print("FAIL: status check", error)
        exit(1)
    }
}
#endif
