import XCTest
import SQLite3
@testable import HarnessCore

final class IntegrationTests: XCTestCase {
    func testForegroundResultsStayReadAndBackgroundResultsStillNotify() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let dir = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions/test/client")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let monitor = Monitor(home: home, start: start)
        func finish(_ turn: Int, at seconds: Double) throws {
            let object: [String: Any] = [
                "completedTurns": turn, "lastAssistantUuid": "reply",
                "lastTurnEdgeAt": start.addingTimeInterval(seconds).timeIntervalSince1970 * 1000
            ]
            let file = dir.appendingPathComponent("local_\(turn).json")
            try JSONSerialization.data(withJSONObject: object).write(to: file, options: .atomic)
        }
        XCTAssertTrue(monitor.poll(.claude).available)
        try finish(1, at: 1)
        XCTAssertEqual(monitor.poll(.claude).count, 1)
        monitor.setFocus(.claude, at: start.addingTimeInterval(2))
        try finish(2, at: 3)
        let muted = monitor.poll(.claude)
        XCTAssertNil(muted.activity)
        XCTAssertEqual(muted.sessions, 2)
        try finish(3, at: 4)
        monitor.setFocus(.codex, at: start.addingTimeInterval(5))
        XCTAssertNil(monitor.poll(.claude).activity)
        try finish(4, at: 6)
        XCTAssertEqual(monitor.poll(.claude).count, 1)
        monitor.setFocus(.claude, at: start.addingTimeInterval(7))
        monitor.setFocus(nil, at: start.addingTimeInterval(8))
        XCTAssertNil(monitor.poll(.claude).activity)
    }

    /// The list keeps quiet about the app in front. Whoever picks an app for a task still has to know that it works.
    func testTheAppInFrontStillTellsWhatItsSessionsDo() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let dir = home.appendingPathComponent(".dsh/storages/session_projcache/sessions")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let start = Date().addingTimeInterval(-60)
        let monitor = Monitor(home: home, start: start)
        func write(_ turn: Int, open: Bool) throws {
            var boundary: [String: Any] = ["lastTurn": turn, "lastStepBoundary": ["kind": "end"]]
            if open { boundary["openTurnStartSeq"] = 1 }
            let rows: [String: Any] = ["turnBoundary": ["val": boundary],
                                       "turnOutline": ["val": ["turns": [["turn": turn, "response": open ? "" : "ok"]]]]]
            let record: [String: Any] = ["identity": ["createdAt": start.timeIntervalSince1970 * 1000], "rows": rows]
            try JSONSerialization.data(withJSONObject: ["record": record]).write(to: dir.appendingPathComponent("one.json"), options: .atomic)
        }
        XCTAssertNil(monitor.survey(.deepSeek).work.activity)
        try write(1, open: true)
        var survey = monitor.survey(.deepSeek)
        XCTAssertEqual(survey.report.active, 1)
        XCTAssertEqual(survey.work, survey.report)
        monitor.setFocus(.deepSeek)
        survey = monitor.survey(.deepSeek)
        XCTAssertNil(survey.report.activity)
        XCTAssertEqual(survey.work.active, 1)
        XCTAssertTrue(survey.work.available)
        // What finishes in front of the user is not unread.
        try write(1, open: false)
        survey = monitor.survey(.deepSeek)
        XCTAssertEqual(survey.work.active, 0)
        XCTAssertEqual(survey.work.count, 0)
        // Files that cannot be read say nothing, in front or not.
        try fm.removeItem(at: dir)
        XCTAssertFalse(monitor.survey(.deepSeek).work.available)
    }

    func testCodexReadOnlyDatabaseToBadge() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = home.appendingPathComponent(".codex")
        let logs = root.appendingPathComponent("sessions")
        try fm.createDirectory(at:logs,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:home) }
        let db = root.appendingPathComponent("state_5.sqlite")
        var writer: OpaquePointer?
        XCTAssertEqual(sqlite3_open(db.path,&writer),SQLITE_OK)
        defer { sqlite3_close(writer) }
        let event = logs.appendingPathComponent("local.jsonl")
        let child = logs.appendingPathComponent("child.jsonl")
        let start = Date(timeIntervalSince1970:1_780_000_000)
        let sql = """
        PRAGMA journal_mode=WAL;
        CREATE TABLE threads (id TEXT, rollout_path TEXT, archived INTEGER, source TEXT, originator TEXT, thread_source TEXT, updated_at INTEGER);
        INSERT INTO threads VALUES ('local','\(event.path)',0,'vscode','Codex Desktop','user',1780000000);
        INSERT INTO threads VALUES ('background','\(child.path)',0,'vscode','Codex Desktop','guardian_review',1780000000);
        """
        XCTAssertEqual(sqlite3_exec(writer,sql,nil,nil,nil),SQLITE_OK)
        let monitor = Monitor(home:home,start:start)
        func write(_ path:URL, _ type:String, _ id:String) throws {
            let line = #"{"timestamp":"2026-12-13T02:02:01.000Z","type":"event_msg","payload":{"type":"\#(type)","turn_id":"\#(id)"}}"#
            try line.write(to:path,atomically:true,encoding:.utf8)
        }
        try write(event,"task_started","A")
        XCTAssertEqual(monitor.poll(.codex).count,0)
        try write(child,"task_complete","child")
        XCTAssertEqual(monitor.poll(.codex).count,0)
        try write(event,"task_complete","A")
        XCTAssertEqual(monitor.poll(.codex).count,1)
        XCTAssertEqual(monitor.poll(.codex).count,1)
        monitor.clear(.codex)
        XCTAssertEqual(monitor.poll(.codex).count,0)
        try write(event,"turn_aborted","B")
        XCTAssertEqual(monitor.poll(.codex).count,0)
        try write(event,"task_complete","new")
        XCTAssertEqual(monitor.poll(.codex).count,1)
    }

    func testCodexPermissionRequiresDesktopSessionAndSurvivesRead() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let dbRoot = home.appendingPathComponent(".codex")
        let log = dbRoot.appendingPathComponent("sessions/example.jsonl")
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbRoot.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let start = Date().addingTimeInterval(-30)
        let sql = """
        PRAGMA journal_mode=WAL;
        CREATE TABLE threads (id TEXT, rollout_path TEXT, archived INTEGER, source TEXT, originator TEXT, thread_source TEXT, updated_at INTEGER);
        INSERT INTO threads VALUES ('desktop','\(log.path)',0,'vscode','Codex Desktop','user',\(Int(start.timeIntervalSince1970)));
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        let monitor = Monitor(home: home, start: start)
        func write(_ type: String, _ date: Date) throws {
            let stamp = ISO8601DateFormatter().string(from: date)
            let row = #"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"\#(type)","turn_id":"test"}}"#
            try row.write(to: log, atomically: true, encoding: .utf8)
        }
        func record(_ session: String, _ name: String) throws {
            let data = Data(#"{"session_id":"\#(session)","hook_event_name":"\#(name)","tool_name":"Bash"}"#.utf8)
            monitor.record(try XCTUnwrap(HookEvent(source: .codex, input: data)))
        }
        try write("task_started", start.addingTimeInterval(2))
        XCTAssertEqual(monitor.poll(.codex).activity, .processing)
        try record("other", "PermissionRequest")
        XCTAssertEqual(monitor.poll(.codex).activity, .processing)
        try record("desktop", "PermissionRequest")
        XCTAssertEqual(monitor.poll(.codex).activity, .approval)
        monitor.setFocus(.codex)
        XCTAssertNil(monitor.poll(.codex).activity)
        monitor.setFocus(nil)
        XCTAssertEqual(monitor.poll(.codex).activity, .approval)
        monitor.clear(.codex)
        XCTAssertEqual(monitor.poll(.codex).activity, .approval)
        monitor.setFocus(.codex)
        try record("desktop", "PostToolUse")
        XCTAssertNil(monitor.poll(.codex).activity)
        monitor.setFocus(.claude)
        XCTAssertEqual(monitor.poll(.codex).activity, .processing)
        try record("desktop", "Interrupt")
        XCTAssertNil(monitor.poll(.codex).activity)
        try write("turn_aborted", Date().addingTimeInterval(1))
        XCTAssertNil(monitor.poll(.codex).activity)
    }

    func testReadOnlyAfterLastConnectionCloses() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:root) }
        let path = root.appendingPathComponent("test.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path.path,&db),SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db,"PRAGMA journal_mode=WAL; CREATE TABLE flag (id INTEGER); INSERT INTO flag VALUES (1);",nil,nil,nil),SQLITE_OK)
        XCTAssertEqual(sqlite3_close(db),SQLITE_OK)
        let before = try fm.contentsOfDirectory(atPath:root.path)
        XCTAssertEqual(try ReadOnlyQuery.rows(path,"SELECT id FROM flag"),[["1"]])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath:root.path),before)
    }
}
