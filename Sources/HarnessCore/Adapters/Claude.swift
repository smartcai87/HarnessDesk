import Foundation

struct ClaudeAdapter: Adapter {
    let source = Source.claude
    let label = "Claude Code"
    let key = "claude"
    let coverage = "仅限 Claude 桌面端的 Code 会话"
    let quotaCoverage = "Claude 不把额度写在本机，读不到"
    // `showsWork` stays false: a session record changes when a turn ends or stops
    // to ask, not when it begins. Hooks and window controls can show a turn under
    // way, but neither is there for every session.
    var hooks: HookSpec? { Self.spec }
    let draft: DraftLink? = DraftLink("claude://code/new", field: "q")
    private static let spec = HookSpec(
        client: "claude", path: ".claude/settings.json",
        events: HookSpec.common + ["PostToolUseFailure", "PermissionDenied", "StopFailure", "Notification"],
        reminder: nil, permit: HookSpec.allow)

    /// The app makes this link for its own sessions, and nothing documents it.
    /// It takes the name of the session's file, never `cliSessionId`. A session
    /// that is open in a window of its own is shown in the main window as well.
    func link(to session: String) -> URL? {
        let id = session.hasSuffix(".json") ? String(session.dropLast(5)) : ""
        guard id.fits("local_[A-Za-z0-9-]{1,64}") else { return nil }
        return URL(string: "claude://claude.ai/epitaxy/" + id)
    }

    func sessions(_ scan: inout Scan) throws -> [Snapshot] {
        var folders = [scan.home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")]
        let fm = FileManager.default
        // The session files sit two folders down.
        for _ in 0..<2 {
            folders = try folders.flatMap { folder in
                try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                           options: .skipsHiddenFiles).filter {
                    guard let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
                    return v.isDirectory == true && v.isSymbolicLink == false
                }
            }
        }
        let start = scan.start
        return try scan.sessionFiles(in: folders, where: { $0.hasPrefix("local_") }) { scan, id, file, stamp, data in
            guard let object = try? JSONSerialization.jsonObject(with: data) as? Object else { return nil }
            scan.stamps[file] = stamp
            if object["isArchived"] as? Bool == true {
                scan.keys[id] = nil
                scan.briefs[id] = nil
                return Snapshot(id, "", .stopped, stamp.date)
            }
            let keys = ["cliSessionId", "sessionId"].compactMap { object[$0] as? String }
            scan.keys[id] = Set(keys.filter { !$0.isEmpty }.map(HookEvent.fingerprint))
            if scan.reads { scan.briefs[id] = Parse.claudeBrief(object) }
            return Parse.claude(id: id, object: object, modified: stamp.date, start: start)
                ?? Snapshot(id, "", .stopped, .distantPast)
        }
    }
}

extension Parse {
    static func claude(id: String, object: Object, modified: Date, start: Date) -> Snapshot? {
        guard object["isArchived"] as? Bool != true else { return nil }
        let turns = object["completedTurns"] as? Int ?? 0
        let interrupt = object["interruptedAwaitingPerson"]
        if interrupt as? Bool == true || interrupt is Object {
            let detail = interrupt as? Object
            let isPermission = ["permission_request", "permission_prompt", "PermissionRequest"]
                .contains(detail?["type"] as? String ?? "")
            let question = detail?["toolName"] as? String == "AskUserQuestion"
            return Snapshot(id, String(turns), isPermission && !question ? .approval : .waiting, modified)
        }
        guard let edge = (object["lastTurnEdgeAt"] as? NSNumber)?.doubleValue else { return nil }
        let date = Date(timeIntervalSince1970: edge / 1000)
        let replied = !(object["lastAssistantUuid"] as? String ?? "").isEmpty
        let complete = turns > 0 && replied && object["lastTurnCutShort"] as? Bool != true
        return Snapshot(id, String(turns), complete ? .finished : .stopped, date, new: date >= start)
    }

    /// Claude Code sums up each turn itself a moment after it ends: whether it
    /// is done, wants a look or is stuck, in a few words, and what it needs.
    /// A summary of an earlier reply says nothing about the last one.
    static func claudeBrief(_ object: Object) -> Brief {
        var brief = Brief(title: Brief.line(object["title"] as? String, Brief.titleLimit),
                          folder: Brief.folderName(object["cwd"] as? String))
        let last = object["lastAssistantUuid"] as? String ?? ""
        guard !last.isEmpty, let summary = object["postTurnSummary"] as? Object,
              summary["summarizes_uuid"] as? String == last else { return brief }
        switch summary["status_category"] as? String {
        case "completed": brief.standing = .done
        case "review_ready": brief.standing = .review
        case "blocked": brief.standing = .blocked
        default: break
        }
        brief.text = Brief.line(summary["status_detail"] as? String, Brief.textLimit) ?? ""
        brief.needs = Brief.line(summary["needs_action"] as? String, Brief.needsLimit)
        return brief
    }
}
