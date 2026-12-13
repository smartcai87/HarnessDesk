import XCTest
import SQLite3
@testable import HarnessCore

final class IntegrationTests: XCTestCase {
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
