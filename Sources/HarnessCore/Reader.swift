import Foundation
import SQLite3

typealias Object = [String: Any]

enum ReadError: Error { case sqlite(Int32) }

/// The app reads selected metadata locally. Database handles never outlive a poll.
struct ReadOnlyQuery {
    static func rows(_ file: URL, _ sql: String) throws -> [[String]] {
        // Some apps close the last WAL connection between turns. With no sidecars
        // SQLite can then fail a read-only prepare (SQLITE_CANTOPEN on macOS).
        // Use one short snapshot only while the closed file remains unchanged.
        let fm = FileManager.default
        func noJournal() -> Bool {
            !fm.fileExists(atPath: file.path + "-wal") && !fm.fileExists(atPath: file.path + "-journal")
        }
        func stamp() -> [Double]? {
            guard let attributes = try? fm.attributesOfItem(atPath:file.path),
                  let date = attributes[.modificationDate] as? Date,
                  let bytes = attributes[.size] as? NSNumber,
                  let inode = attributes[.systemFileNumber] as? NSNumber else { return nil }
            return [date.timeIntervalSince1970, bytes.doubleValue, inode.doubleValue]
        }
        let baseline = noJournal() ? stamp() : nil
        let filename = baseline == nil ? file.path : file.absoluteString + "?mode=ro&immutable=1"
        var handle: OpaquePointer?
        let resultCode = sqlite3_open_v2(filename, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI, nil)
        guard resultCode == SQLITE_OK else {
            sqlite3_close(handle)
            throw ReadError.sqlite(resultCode)
        }
        defer { sqlite3_close(handle) }
        sqlite3_busy_timeout(handle, 120)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw ReadError.sqlite(sqlite3_errcode(handle))
        }
        defer { sqlite3_finalize(statement) }
        var result: [[String]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE:
                if let baseline, !noJournal() || stamp() != baseline { throw ReadError.sqlite(SQLITE_BUSY) }
                return result
            case SQLITE_ROW:
                result.append((0..<sqlite3_column_count(statement)).map { column in
                    sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
                })
            default: throw ReadError.sqlite(sqlite3_errcode(handle))
            }
        }
    }
}

enum Parse {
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
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let date = formatter.date(from: event.timestamp) ?? ISO8601DateFormatter().date(from: event.timestamp)
            else { continue }
            return Snapshot(id, payload.turn_id ?? event.timestamp, phase, date, new: true)
        }
        return nil
    }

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

    static func deepSeek(id: String, data: Data, date: Date, start: Date) -> Snapshot? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? Object,
              let record = object["record"] as? Object, let rows = record["rows"] as? Object,
              let identity = record["identity"] as? Object else { return nil }
        func value(_ key: String) -> Object? { (rows[key] as? Object)?["val"] as? Object }
        guard let boundary = value("turnBoundary"), let turn = boundary["lastTurn"] as? Int else { return nil }
        let isNew = (identity["createdAt"] as? Double ?? 0) / 1000 >= start.timeIntervalSince1970
        let approval = value("approvalState")
        let active = boundary["openTurnStartSeq"] is NSNumber || approval?["turnOpen"] as? Bool == true
        // turnOpen and policy describe a run, not a pending decision.
        let requiresApproval = approval?["awaitingApproval"] as? Bool == true ||
            (approval?["pendingApprovals"] as? [Any])?.isEmpty == false
        let questions = value("userQuestions")?["questions"] as? Object
        let waiting = (questions?["active"] as? [Any])?.isEmpty == false
        let ended = (boundary["lastStepBoundary"] as? Object)?["kind"] as? String == "end"
        let last = (value("turnOutline")?["turns"] as? [Object])?.last
        let replied = last?["turn"] as? Int == turn && !(last?["response"] as? String ?? "").isEmpty
        let phase: Snapshot.Phase
        if active { phase = requiresApproval ? .approval : (waiting ? .waiting : .active) }
        else if turn > 0 && ended && replied { phase = .finished }
        else { phase = .stopped }
        return Snapshot(id, String(turn), phase, date, new: isNew)
    }

    static func antigravity(_ row: [String], start: Date) -> Snapshot? {
        guard row.count == 7, let modified = Double(row[1]), let input = Double(row[2]), input > 0 else { return nil }
        let phase: Snapshot.Phase
        if row[5] != "0" { phase = .stopped }
        else if row[3] == "CASCADE_RUN_STATUS_IDLE" && row[4] == "0" { phase = .finished }
        else if row[3] == "CASCADE_RUN_STATUS_RUNNING" || row[4] == "1" { phase = .active }
        else { phase = .stopped }
        return Snapshot(row[0], row[6], phase, Date(timeIntervalSince1970: modified),
                        new: input >= start.timeIntervalSince1970)
    }
}

/// Confined to the monitor's serial queue. Only counts leave this object.
public final class Monitor {
    private struct Stamp: Equatable {
        let date: Date
        let bytes: Int
    }
    private let home: URL
    private let start: Date
    private var stamps = [URL: Stamp]()
    private var trackers = [Source: Tracker]()
    private var seen = [Source: Set<String>]()
    private var sessionKeys = [Source: [String: Set<String>]]()
    private var hooks = [Source: [String: LiveEvent]]()
    private var focused: Source?

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, start: Date = Date()) {
        self.home = home
        self.start = start
    }

    public func clear(_ source: Source) { trackers[source]?.clear() }

    public func setFocus(_ source: Source?, at date: Date = Date()) {
        guard source != focused else { return }
        if let previous = focused {
            trackers[previous, default: Tracker(start: start)].clear(through: date)
        }
        focused = source
        if let source { trackers[source]?.clear(through: date) }
    }

    public func record(_ event: HookEvent, at date: Date = Date()) {
        guard event.session.utf8.count == 44, event.source == .codex || event.source == .claude else { return }
        if let previous = hooks[event.source]?[event.session],
           previous.date > date || !previous.accepts(event) { return }
        hooks[event.source, default: [:]][event.session] = LiveEvent(event: event, date: date)
    }

    public func resetLiveEvents(_ source: Source) { hooks[source] = nil }

    private func mappedEvents(_ source: Source, now: Date) -> [String: LiveEvent] {
        guard var pending = hooks[source], !pending.isEmpty else { return [:] }
        var result = [String: LiveEvent]()
        var matched = Set<String>()
        for (id, keys) in sessionKeys[source] ?? [:] {
            for key in keys {
                guard let event = pending[key], now.timeIntervalSince(event.date) < 12 * 3600 else { continue }
                matched.insert(key)
                if (result[id]?.date ?? .distantPast) < event.date { result[id] = event }
            }
        }
        // Ignore CLI sessions. Allow time for the desktop index to catch up.
        pending = pending.filter { matched.contains($0.key) || now.timeIntervalSince($0.value.date) < 30 }
        hooks[source] = pending
        return result
    }

    public func poll(_ source: Source) -> Report {
        var available = false
        do {
            let observations: [Snapshot]
            switch source {
            case .codex: observations = try codex()
            case .deepSeek: observations = try jsonFiles(claude: false)
            case .claude: observations = try jsonFiles(claude: true)
            case .antigravity: observations = try antigravity()
            }
            seen[source, default: []].formUnion(observations.map(\.id))
            trackers[source, default: Tracker(start: start)].update(observations, completeList: source == .antigravity)
            available = true
        } catch {
            // An atomic replacement or busy db must never generate a new event or clear unread items.
            #if DEBUG
            print("Read error", source.label, (error as NSError).code)
            #endif
        }
        let now = Date()
        let events = mappedEvents(source, now: now)
        // Read sessions and hooks even while muted. On focus loss setFocus
        // consumes the viewed results and leaves unresolved requests intact.
        var report = Report()
        if source != focused, let tracker = trackers[source] {
            report = tracker.activity(events, now: now)
        }
        report.available = available
        report.sessions = seen[source]?.count ?? 0
        return report
    }

    private func change(_ file: URL, limit: Int = .max) -> Stamp? {
        guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey,
                                                               .isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let date = values.contentModificationDate, let size = values.fileSize,
              size > 0 && size <= limit else { return nil }
        let stamp = Stamp(date: date, bytes: size)
        return stamps[file] == stamp ? nil : stamp
    }

    private func codex() throws -> [Snapshot] {
        let directory = home.appendingPathComponent(".codex")
        let root = directory.appendingPathComponent("sessions").resolvingSymlinksInPath().path + "/"
        let rows = try ReadOnlyQuery.rows(directory.appendingPathComponent("state_5.sqlite"), """
            SELECT id, rollout_path FROM threads WHERE archived = 0 AND source = 'vscode'
            AND originator IN ('Codex Desktop', 'codex_work_desktop')
            AND thread_source = 'user' AND updated_at >= \(Int(start.timeIntervalSince1970) - 86400)
            """)
        var current = Set<String>()
        let changes: [Snapshot] = rows.compactMap { row in
            let url = URL(fileURLWithPath: row[1])
            guard url.pathExtension == "jsonl", url.resolvingSymlinksInPath().path.hasPrefix(root),
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            current.insert(row[0])
            if sessionKeys[.codex]?[row[0]] == nil {
                sessionKeys[.codex, default: [:]][row[0]] = [HookEvent.fingerprint(row[0])]
            }
            guard let stamp = change(url), let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            let offset = max(0, stamp.bytes - 512 * 1024)
            guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
                  let data = try? handle.read(upToCount: stamp.bytes - offset) else { return nil }
            stamps[url] = stamp
            return Parse.codex(id: row[0], data: data)
        }
        retain(.codex, ids: current)
        return changes
    }

    private func retain(_ source: Source, ids: Set<String>) {
        trackers[source]?.retainSessions(ids)
        sessionKeys[source] = sessionKeys[source]?.filter { ids.contains($0.key) }
    }

    private func jsonFiles(claude: Bool) throws -> [Snapshot] {
        let path = claude ? "Library/Application Support/Claude/claude-code-sessions"
                          : ".dsh/storages/session_projcache/sessions"
        var folders = [home.appendingPathComponent(path)]
        let fm = FileManager.default
        if claude {
            for _ in 0..<2 {
                folders = try folders.flatMap { folder in
                    try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                               options: .skipsHiddenFiles).filter {
                        guard let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
                        return v.isDirectory == true && v.isSymbolicLink == false
                    }
                }
            }
        }
        var current = Set<String>()
        let changes = try folders.flatMap { directory -> [Snapshot] in
            let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                                                   options: .skipsHiddenFiles)
            return files.compactMap { file in
                guard file.pathExtension == "json", !claude || file.lastPathComponent.hasPrefix("local_") else { return nil }
                let id = file.lastPathComponent
                current.insert(id)
                guard let stamp = change(file, limit: 12 * 1024 * 1024),
                      let data = try? Data(contentsOf: file) else { return nil }
                if claude {
                    guard let object = try? JSONSerialization.jsonObject(with: data) as? Object else { return nil }
                    stamps[file] = stamp
                    if object["isArchived"] as? Bool == true {
                        sessionKeys[.claude]?[id] = nil
                        return Snapshot(id, "", .stopped, stamp.date)
                    }
                    let keys = ["cliSessionId", "sessionId"].compactMap { object[$0] as? String }
                    sessionKeys[.claude, default: [:]][id] = Set(keys.filter { !$0.isEmpty }.map(HookEvent.fingerprint))
                    return Parse.claude(id: id, object: object, modified: stamp.date, start: start)
                        ?? Snapshot(id, "", .stopped, .distantPast)
                }
                let item = Parse.deepSeek(id: id, data: data, date: stamp.date, start: start)
                if item != nil || (try? JSONSerialization.jsonObject(with: data)) != nil { stamps[file] = stamp }
                return item
            }
        }
        retain(claude ? .claude : .deepSeek, ids: current)
        return changes
    }

    private func antigravity() throws -> [Snapshot] {
        try ReadOnlyQuery.rows(home.appendingPathComponent(".gemini/antigravity/conversation_summaries.db"), """
            SELECT conversation_id, strftime('%s',last_modified_time) || substr(strftime('%f',last_modified_time),3),
            strftime('%s',last_user_input_time) || substr(strftime('%f',last_user_input_time),3),
            status, not_fully_idle, killed, last_user_input_time
            FROM conversation_summaries WHERE nesting_depth = 0 AND COALESCE(parent_conversation_id,'') = ''
            AND COALESCE(source,'') != 'CORTEX_TRAJECTORY_SOURCE_CLI' AND last_user_input_step_index >= 0
            """).compactMap { Parse.antigravity($0, start: start) }
    }
}
