import Foundation

struct CodexAdapter: Adapter {
    let source = Source.codex
    let label = "Codex"
    let key = "codex"
    let title: String? = "ChatGPT / Codex"
    let coverage = "仅限本机 Codex 桌面端的主会话"
    let quotaCoverage = "来自 Codex 会话日志里的官方数字，在本机用过一次之后才会更新"
    let showsQuota = true
    // A log gains `task_started` as a turn begins.
    let showsWork = true
    var hooks: HookSpec? { Self.spec }
    let draft: DraftLink? = DraftLink("codex://threads/new", field: "prompt")
    /// How far back a turn's settings are looked for when the end of the log does not hold them.
    private static let farBack = 8 * 1024 * 1024
    private static let spec = HookSpec(
        client: "codex", path: ".codex/hooks.json", events: HookSpec.common + ["Interrupt"],
        reminder: "请在 Codex 的 Hooks 设置中查看并信任新增的命令。若配置未加载，请重新打开客户端。",
        permit: HookSpec.allow)

    /// OpenAI documents this link. A thread is named by a UUID, and only that may
    /// follow `threads/`: other words there start a chat or run what it has queued.
    func link(to session: String) -> URL? {
        guard session.fits("[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}") else { return nil }
        return URL(string: "codex://threads/" + session)
    }

    func sessions(_ scan: inout Scan) throws -> [Snapshot] {
        let directory = scan.home.appendingPathComponent(".codex")
        let root = directory.appendingPathComponent("sessions").resolvingSymlinksInPath().path + "/"
        // A session's name and folder are only asked for while they may be shown.
        let since = Int(scan.start.timeIntervalSince1970) - 86400
        let rows = try ReadOnlyQuery.rows(directory.appendingPathComponent("state_5.sqlite"), named: scan.reads, scan: &scan) { named in
            """
            SELECT id, rollout_path\(named ? ", substr(COALESCE(title,''), 1, 400), COALESCE(cwd,'')" : "") FROM threads
            WHERE archived = 0 AND source = 'vscode' AND originator IN ('Codex Desktop', 'codex_work_desktop')
            AND thread_source = 'user' AND updated_at >= \(since)
            """
        }
        var current = Set<String>()
        let changes: [Snapshot] = rows.compactMap { row in
            let url = URL(fileURLWithPath: row[1])
            guard url.pathExtension == "jsonl", url.resolvingSymlinksInPath().path.hasPrefix(root),
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            let id = row[0], asked = scan.requests[id]
            current.insert(id)
            if scan.keys[id] == nil { scan.keys[id] = [HookEvent.fingerprint(id)] }
            if asked != nil, scan.selfReviewed[id] == nil, let whole = scan.change(url, seen: [:]) {
                // Harness Desk was opened in the middle of a long turn. This is looked up once.
                scan.selfReviewed[id] = scan.tail(url, whole, bytes: Self.farBack).flatMap(Parse.codexReviewsItself) ?? false
            }
            guard let stamp = scan.change(url), let data = scan.tail(url, stamp) else { return nil }
            scan.stamps[url] = stamp
            if let own = Parse.codexReviewsItself(data) { scan.selfReviewed[id] = own }
            if let asked, let date = Parse.codexDecided(data, since: asked) { scan.decided[id] = date }
            // A log whose end holds no finished turn leaves the last one known in place.
            if scan.reads, var brief = Parse.codexBrief(data) ?? scan.briefs[id] {
                if row.count == 4 {
                    brief.title = Brief.line(row[2], Brief.titleLimit)
                    brief.folder = Brief.folderName(row[3])
                }
                scan.briefs[id] = brief
            }
            return Parse.codex(id: id, data: data)
        }
        scan.listed = current
        return changes
    }

    /// Limits belong to the account, so the newest session of any kind will do,
    /// one run from a terminal included. Nothing but the limits is taken from it.
    func quota(_ scan: inout Scan) throws -> Quota? {
        let directory = scan.home.appendingPathComponent(".codex")
        let root = directory.appendingPathComponent("sessions").resolvingSymlinksInPath().path + "/"
        let rows = try ReadOnlyQuery.rows(directory.appendingPathComponent("state_5.sqlite"),
                                          "SELECT rollout_path FROM threads ORDER BY updated_at DESC LIMIT 6")
        var newest: Quota?
        var current = [URL: Scan.Stamp]()
        for row in rows {
            let url = URL(fileURLWithPath: row[0])
            guard url.pathExtension == "jsonl", url.resolvingSymlinksInPath().path.hasPrefix(root) else { continue }
            if let known = scan.quotaStamps[url] { current[url] = known }
            guard let stamp = scan.change(url, seen: scan.quotaStamps), let data = scan.tail(url, stamp) else { continue }
            current[url] = stamp
            if let found = Parse.codexQuota(data), found.asOf > newest?.asOf ?? .distantPast { newest = found }
        }
        scan.quotaStamps = current
        return newest
    }
}

extension Parse {
    struct Event: Decodable {
        let timestamp: String
        let type: String
        let payload: Payload
        struct Payload: Decodable {
            let type: String
            let turn_id: String?
            let root_turn_id: String?
        }
    }

    struct Limits: Decodable {
        let timestamp: String
        let type: String
        let payload: Payload
        struct Payload: Decodable {
            let type: String
            let rate_limits: Body?
        }
        struct Body: Decodable {
            let limit_id: String?
            let plan_type: String?
            let primary: Window?
            let secondary: Window?
        }
        struct Window: Decodable {
            let used_percent: Double
            let window_minutes: Double?
            let resets_at: Double?
            /// Older logs count from the line's own time instead.
            let resets_in_seconds: Double?
        }
    }

    static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// The last limits a log reports. Codex's own limit wins over any other
    /// that shares the log.
    static func codexQuota(_ data: Data) -> Quota? {
        let decoder = JSONDecoder()
        let marker = Data("\"rate_limits\"".utf8)
        var other: Quota?
        for line in data.split(separator: 10).reversed() {
            guard line.range(of: marker) != nil, let event = try? decoder.decode(Limits.self, from: line),
                  event.type == "event_msg", event.payload.type == "token_count",
                  let body = event.payload.rate_limits, let date = date(event.timestamp) else { continue }
            let windows = [body.primary, body.secondary].compactMap { item -> Quota.Window? in
                guard let item, let minutes = item.window_minutes, minutes >= 1, item.used_percent >= 0 else { return nil }
                let resets = item.resets_at.map(Date.init(timeIntervalSince1970:))
                    ?? item.resets_in_seconds.map { date.addingTimeInterval($0) }
                return resets.map { Quota.Window(minutes: Int(minutes), used: min(item.used_percent, 100), resets: $0) }
            }
            guard !windows.isEmpty else { continue }
            let quota = Quota(windows: windows, plan: body.plan_type, asOf: date)
            if body.limit_id == nil || body.limit_id == "codex" { return quota }
            if other == nil { other = quota }
        }
        return other
    }

    struct Ending: Decodable {
        let type: String
        let payload: Payload
        struct Payload: Decodable {
            let type: String
            let turn_id: String?
            let root_turn_id: String?
            let last_agent_message: String?
            let duration_ms: Double?
        }
    }

    /// What the last finished turn of the session itself closed with: the
    /// beginning of its last reply, whether that reply ends on a question, and
    /// how long the turn ran. Codex gives no verdict of its own.
    static func codexBrief(_ data: Data) -> Brief? {
        let decoder = JSONDecoder()
        let marker = Data("task_complete".utf8)
        for line in data.split(separator: 10).reversed() {
            guard line.prefix(256).range(of: marker) != nil, let event = try? decoder.decode(Ending.self, from: line),
                  event.type == "event_msg", event.payload.type == "task_complete" else { continue }
            let payload = event.payload
            if let root = payload.root_turn_id, let turn = payload.turn_id, root != turn { continue }
            let reply = payload.last_agent_message ?? ""
            return Brief(text: Brief.line(reply, Brief.textLimit) ?? "", asks: Brief.closesOnQuestion(reply),
                         took: payload.duration_ms.map { $0 / 1000 })
        }
        return nil
    }

    struct Settings: Decodable {
        let type: String
        let payload: Payload
        struct Payload: Decodable {
            let approvals_reviewer: String?
        }
    }

    /// Whether Codex itself answers what the newest turn asks leave for ("Approve
    /// for me"). Its hook reports those requests like any other and does not say
    /// whose they are. Nil when the turn's settings lie further back than `data`.
    static func codexReviewsItself(_ data: Data) -> Bool? {
        // Where a log quotes such a line, the quotation marks are escaped. This only finds real ones.
        let marker = Data("\"turn_context\"".utf8)
        var end = data.endIndex
        while let found = data.range(of: marker, options: .backwards, in: data.startIndex..<end) {
            let from = data[..<found.lowerBound].lastIndex(of: 10).map { $0 + 1 } ?? data.startIndex
            let to = data[found.upperBound...].firstIndex(of: 10) ?? data.endIndex
            if let line = try? JSONDecoder().decode(Settings.self, from: data[from..<to]), line.type == "turn_context" {
                // Anyone Harness Desk has not heard of may well be the user.
                return ["auto_review", "guardian_subagent"].contains(line.payload.approvals_reviewer ?? "")
            }
            end = found.lowerBound
        }
        return nil
    }

    struct Call: Decodable {
        let timestamp: String
        let type: String
        let payload: Payload
        struct Payload: Decodable {
            let type: String
            let call_id: String?
        }
    }

    /// When a request that came in at `asked` had been decided. The log has no
    /// line for that. But Codex hands no result back while a request waits for
    /// the user, and results of parallel calls come in their order. So once there
    /// is a result newer than the request, and every call of the turn has its
    /// own, nothing waits any more, even if the command itself still runs.
    static func codexDecided(_ data: Data, since asked: Date) -> Date? {
        let decoder = JSONDecoder()
        var answered = Set<String>()
        var newest: Date?
        for line in data.split(separator: 10).reversed() {
            let prefix = line.prefix(256)
            // A turn that was broken off may have left calls without a result.
            if prefix.range(of: Data("event_msg".utf8)) != nil, prefix.range(of: Data("task_started".utf8)) != nil { break }
            guard prefix.range(of: Data("response_item".utf8)) != nil, prefix.range(of: Data("_call".utf8)) != nil,
                  let item = try? decoder.decode(Call.self, from: line), item.type == "response_item",
                  let call = item.payload.call_id else { continue }
            switch item.payload.type {
            case "custom_tool_call_output", "function_call_output":
                if newest == nil {
                    guard let date = date(item.timestamp), date > asked else { return nil }
                    newest = date
                }
                answered.insert(call)
            case "custom_tool_call", "function_call":
                guard answered.contains(call) else { return nil }
            default: continue
            }
        }
        return newest
    }

    static func codex(id: String, data: Data) -> Snapshot? {
        let decoder = JSONDecoder()
        for line in data.split(separator: 10).reversed() {
            let prefix = line.prefix(256)
            guard prefix.range(of: Data("event_msg".utf8)) != nil,
                  ["task_complete", "turn_aborted", "task_started", "exec_approval_request",
                   "apply_patch_approval_request", "request_permissions", "request_user_input",
                   "exec_command_begin", "patch_apply_begin"].contains(where: {
                      prefix.range(of: Data($0.utf8)) != nil
                  }),
                  let event = try? decoder.decode(Event.self, from: line),
                  event.type == "event_msg" else { continue }
            let payload = event.payload
            if let root = payload.root_turn_id, let turn = payload.turn_id, root != turn { continue }
            let phase: Snapshot.Phase
            switch payload.type {
            case "task_complete": phase = .finished
            case "turn_aborted": phase = .stopped
            case "task_started", "exec_command_begin", "patch_apply_begin": phase = .active
            case "exec_approval_request", "apply_patch_approval_request", "request_permissions": phase = .approval
            case "request_user_input": phase = .waiting
            default: continue
            }
            guard let date = date(event.timestamp) else { continue }
            return Snapshot(id, payload.turn_id ?? event.timestamp, phase, date, new: true)
        }
        return nil
    }
}
