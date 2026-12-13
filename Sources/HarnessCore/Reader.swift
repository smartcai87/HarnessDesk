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
                  ["task_complete", "turn_aborted", "task_started"].contains(where: {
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
            case "task_started": phase = .active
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

    static func claude(id: String, data: Data, start: Date) -> Snapshot? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? Object,
              object["isArchived"] as? Bool != true,
              let turns = object["completedTurns"] as? Int,
              let edge = object["lastTurnEdgeAt"] as? Double else { return nil }
        let date = Date(timeIntervalSince1970: edge / 1000)
        let interrupted = object["interruptedAwaitingPerson"] as? Bool == true ||
            object["interruptedAwaitingPerson"] is Object
        let replied = !(object["lastAssistantUuid"] as? String ?? "").isEmpty
        let state: Snapshot.Phase = interrupted ? .waiting : (turns > 0 && replied ? .finished : .stopped)
        return Snapshot(id, String(turns), state, date, new: date >= start)
    }

    static func deepSeek(id: String, data: Data, date: Date, start: Date) -> Snapshot? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? Object,
              let record = object["record"] as? Object, let rows = record["rows"] as? Object,
              let identity = record["identity"] as? Object else { return nil }
        func value(_ key: String) -> Object? { (rows[key] as? Object)?["val"] as? Object }
        guard let boundary = value("turnBoundary"), let turn = boundary["lastTurn"] as? Int else { return nil }
        let isNew = (identity["createdAt"] as? Double ?? 0) / 1000 >= start.timeIntervalSince1970
        let active = boundary["openTurnStartSeq"] is NSNumber || value("approvalState")?["turnOpen"] as? Bool == true
        let questions = value("userQuestions")?["questions"] as? Object
        let waiting = (questions?["active"] as? [Any])?.isEmpty == false
        let ended = (boundary["lastStepBoundary"] as? Object)?["kind"] as? String == "end"
        let last = (value("turnOutline")?["turns"] as? [Object])?.last
        let replied = last?["turn"] as? Int == turn && !(last?["response"] as? String ?? "").isEmpty
        let phase: Snapshot.Phase
        if active { phase = waiting ? .waiting : .active }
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

public struct Report: Equatable, Sendable {
    public var count = 0
    public var waiting = 0
    public var available = false
    public var sessions = 0
    public init() {}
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
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, start: Date = Date()) {
        self.home = home
        self.start = start
    }

    public func clear(_ source: Source) { trackers[source]?.clear() }

    public func poll(_ source: Source) -> Report {
        var report = Report()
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
            report.available = true
        } catch {
            // An atomic replacement or busy db must never generate a new event or clear unread items.
            #if DEBUG
            print("Read error", source.label, (error as NSError).code)
            #endif
            report.available = false
        }
        report.sessions = seen[source]?.count ?? 0
        report.count = trackers[source]?.count ?? 0
        report.waiting = trackers[source]?.waiting ?? 0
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
        return rows.compactMap { row in
            let url = URL(fileURLWithPath: row[1])
            guard url.pathExtension == "jsonl", url.resolvingSymlinksInPath().path.hasPrefix(root),
                  let stamp = change(url), let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            let offset = max(0, stamp.bytes - 512 * 1024)
            guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
                  let data = try? handle.read(upToCount: stamp.bytes - offset) else { return nil }
            stamps[url] = stamp
            return Parse.codex(id: row[0], data: data)
        }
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
        return try folders.flatMap { directory -> [Snapshot] in
            let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                                                   options: .skipsHiddenFiles)
            return files.compactMap { file in
                guard file.pathExtension == "json", !claude || file.lastPathComponent.hasPrefix("local_"),
                      let stamp = change(file, limit: 12 * 1024 * 1024),
                      let data = try? Data(contentsOf: file) else { return nil }
                let id = file.lastPathComponent
                let item = claude ? Parse.claude(id: id, data: data, start: start)
                                  : Parse.deepSeek(id: id, data: data, date: stamp.date, start: start)
                if item != nil || (try? JSONSerialization.jsonObject(with: data)) != nil { stamps[file] = stamp }
                return item
            }
        }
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
