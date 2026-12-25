import AppKit
import HarnessCore

/// Hook processes never launch the app. A per-login-session message port carries
/// the reduced event, as it always did. Once the user has switched the waiting
/// list on, it also carries what a request for leave is about, and the helper
/// may tell the client that a rule of the user's allows it. The helper reads
/// the rules itself, from a file a command confined to a project cannot write,
/// and it says so to the client only after the running app has agreed and
/// written the request down. With the app not running, nothing is allowed.
final class HookBridge {
    /// Each build has a port of its own. A check names another.
    static var standardName: String {
        #if DEBUG
        if let name = ProcessInfo.processInfo.environment["HARNESS_DESK_CHECK_PORT"], !name.isEmpty { return name }
        #endif
        return (Bundle.main.bundleIdentifier ?? "dev.smart.HarnessDesk.debug") + ".activity.v1"
    }

    /// Where the rule book and the record of what it answered are kept, beside
    /// the usage history. A check names a folder of its own.
    static var folder: URL? {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["HARNESS_DESK_CHECK_RULES"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        #endif
        let name = Bundle.main.bundleIdentifier ?? "dev.smart.HarnessDesk.debug"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(name)
    }
    static func rules(in folder: URL) -> URL { folder.appendingPathComponent("rules.json") }
    static func record(in folder: URL) -> URL { folder.appendingPathComponent("handled.jsonl") }

    private var port: CFMessagePort?
    private let receive: (HookEvent) -> Void
    private let asked: (HookAsk) -> Bool

    /// `asked` hears what a request is about and says whether the app agrees
    /// with the rule the helper named.
    init(name: String = HookBridge.standardName, receive: @escaping (HookEvent) -> Void,
         asked: @escaping (HookAsk) -> Bool = { _ in false }) {
        self.receive = receive
        self.asked = asked
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        port = CFMessagePortCreateLocal(nil, name as CFString, { _, kind, data, info in
            guard let data, let info else { return nil }
            let bridge = Unmanaged<HookBridge>.fromOpaque(info).takeUnretainedValue()
            let bytes = data as Data
            switch kind {
            case 1:
                guard bytes.count <= 512, let event = try? JSONDecoder().decode(HookEvent.self, from: bytes) else { return nil }
                bridge.receive(event)
                return nil
            case 2:
                guard bytes.count <= HookAsk.limit, let ask = try? JSONDecoder().decode(HookAsk.self, from: bytes) else { return nil }
                let agreed = bridge.asked(ask)
                return Unmanaged.passRetained(Data([agreed ? 1 : 0]) as CFData)
            default:
                return nil
            }
        }, &context, nil)
        if let port, let source = CFMessagePortCreateRunLoopSource(nil, port, 0) {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    deinit { if let port { CFMessagePortInvalidate(port) } }

    /// The helper: one call from a client, read from standard input.
    static func send(_ client: String) {
        guard let source = Source(hookClient: client),
              let port = CFMessagePortCreateRemote(nil, standardName as CFString) else { return }
        let input = FileHandle.standardInput
        var data = Data()
        while let chunk = try? input.read(upToCount: 65536), !chunk.isEmpty {
            guard data.count + chunk.count <= 4 * 1024 * 1024 else { return }
            data.append(chunk)
        }
        let plan = HookPlan(source: source, input: data, book: folder.flatMap { RuleBook.load(rules(in: $0)) })
        if var ask = plan.ask {
            ask.sent = Date().timeIntervalSince1970
            if let payload = try? JSONEncoder().encode(ask), payload.count <= HookAsk.limit {
                if let reply = plan.reply {
                    // A rule fits. The client is told so only once the app has agreed and written it down.
                    var answer: Unmanaged<CFData>?
                    let sent = CFMessagePortSendRequest(port, 2, payload as CFData, 0.3, HookAsk.patience,
                                                        CFRunLoopMode.defaultMode.rawValue, &answer)
                    if sent == kCFMessagePortSuccess, (answer?.takeRetainedValue() as Data?) == Data([1]) {
                        // The client never got to ask, so there is no waiting to report.
                        FileHandle.standardOutput.write(reply)
                        return
                    }
                } else {
                    // Only for the list: nothing to wait for.
                    CFMessagePortSendRequest(port, 2, payload as CFData, 0.1, 0, nil, nil)
                }
            }
        }
        guard let event = plan.event, let payload = try? JSONEncoder().encode(event) else { return }
        CFMessagePortSendRequest(port, 1, payload as CFData, 0.1, 0, nil, nil)
    }
}

extension Application {
    func configure(_ source: Source) {
        let alert = NSAlert()
        NSApp.activate(ignoringOtherApps: true)
        do {
            guard Bundle.main.bundleURL.pathExtension == "app", let exe = Bundle.main.executableURL else {
                alert.messageText = "请从已安装的 Harness Desk.app 配置提醒"
                alert.runModal()
                return
            }
            let config = try HookConfiguration(source: source, home: FileManager.default.homeDirectoryForCurrentUser,
                                               executable: exe)
            let installed = try config.installed()
            alert.messageText = "\(source.label) 增强提醒"
            let path = (config.file.path as NSString).abbreviatingWithTildeInPath
            alert.informativeText = """
            \(installed ? "已配置。移动应用后可更新路径。" : "可在后台识别等待授权、提问和运行状态。请先将应用移到固定位置。")

            确认后将备份并更新 \(path)。客户端会在本机调用此 App，输入可能包含命令、提问或工具结果。默认只向 Harness Desk 传递状态，以及会话和工具调用标识的摘要，不保存内容、不自动授权。

            只有你在「待处理」页开启清单后，授权请求的内容（命令、文件，或其他工具拿到的网址、搜索词或提示词，以及所在文件夹）才会交给 Harness Desk 显示。只有你另外开启「自动允许」并写下规则后，符合规则的请求才会被直接允许，每一次都记在本机。这两项现在是：清单\(reading.list ? "已开启" : "未开启")，自动允许\(reading.allows ? "已开启" : "未开启")。

            配置影响该客户端的所有会话。Harness Desk 仅显示能匹配到的桌面会话。
            """
            alert.addButton(withTitle: installed ? "更新路径" : "启用增强提醒")
            alert.addButton(withTitle: "取消")
            if installed { alert.addButton(withTitle: "移除增强提醒") }
            let result = alert.runModal()
            guard result == .alertFirstButtonReturn || result == .alertThirdButtonReturn else { return }
            let enabled = result == .alertFirstButtonReturn
            try config.setEnabled(enabled)
            if !enabled { resetHooks(source) }
            let done = NSAlert()
            done.messageText = enabled ? "已写入 \(source.label) 配置" : "已移除 \(source.label) 增强提醒"
            done.informativeText = (enabled ? source.adapter.hooks?.reminder : nil)
                ?? "请在客户端确认配置已生效。部分更改需要重新打开客户端。"
            done.runModal()
        } catch {
            let failure = NSAlert()
            failure.messageText = "未能更新增强提醒配置"
            failure.informativeText = "请检查配置是否为可写的标准 JSON 文件。符号链接或不兼容的配置会被跳过。"
            failure.runModal()
        }
    }
}
