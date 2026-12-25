import SQLite3
import XCTest
@testable import HarnessCore

final class AdapterTests: XCTestCase {
    private let fm = FileManager.default

    private func home() throws -> URL {
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    func testDeepSeekFilesToBadge() throws {
        let home = try home()
        let dir = home.appendingPathComponent(".dsh/storages/session_projcache/sessions")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let monitor = Monitor(home: home, start: Date().addingTimeInterval(-30))
        let file = dir.appendingPathComponent("session-one.json")
        func write(open: Bool, turn: Int, asks: Bool = false) throws {
            var boundary: Object = ["lastTurn": turn, "lastStepBoundary": ["kind": open ? "step" : "end"]]
            if open { boundary["openTurnStartSeq"] = 4 }
            let rows: Object = ["turnBoundary": ["val": boundary],
                                "approvalState": ["val": ["turnOpen": open, "awaitingApproval": asks]],
                                "turnOutline": ["val": ["turns": [["turn": turn, "response": open ? "" : "done"]]]]]
            let record: Object = ["identity": ["createdAt": Date().timeIntervalSince1970 * 1000], "rows": rows]
            try JSONSerialization.data(withJSONObject: ["record": record]).write(to: file, options: .atomic)
        }
        XCTAssertTrue(monitor.poll(.deepSeek).available)
        XCTAssertNil(monitor.poll(.deepSeek).activity)
        try write(open: true, turn: 1)
        XCTAssertEqual(monitor.poll(.deepSeek).activity, .processing)
        try write(open: true, turn: 1, asks: true)
        XCTAssertEqual(monitor.poll(.deepSeek).activity, .approval)
        // A file caught in the middle of a write is read again, not mistaken for an ending.
        try Data("{".utf8).write(to: file, options: .atomic)
        XCTAssertEqual(monitor.poll(.deepSeek).activity, .approval)
        try write(open: false, turn: 1)
        let done = monitor.poll(.deepSeek)
        XCTAssertEqual(done.count, 1)
        XCTAssertEqual(done.activity, .result)
        XCTAssertEqual(done.sessions, 1)
        monitor.clear(.deepSeek)
        try write(open: true, turn: 2)
        XCTAssertEqual(monitor.poll(.deepSeek).activity, .processing)
        try fm.removeItem(at: file)
        XCTAssertNil(monitor.poll(.deepSeek).activity)
        try fm.removeItem(at: dir)
        XCTAssertFalse(monitor.poll(.deepSeek).available)
    }

    func testAntigravityIndexToBadge() throws {
        let home = try home()
        let dir = home.appendingPathComponent(".gemini/antigravity")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("conversation_summaries.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        func run(_ sql: String) { XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql) }
        let now = Date()
        func time(_ seconds: Double) -> String {
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.timeZone = TimeZone(identifier: "UTC")
            format.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
            return format.string(from: now.addingTimeInterval(seconds))
        }
        func row(_ id: String, _ status: String, busy: Int, modified: Double, depth: Int = 0, source: String = "") -> String {
            """
            INSERT OR REPLACE INTO conversation_summaries VALUES ('\(id)','\(time(modified))','\(time(-5))',
            'CASCADE_RUN_STATUS_\(status)',\(busy),0,\(depth),'','\(source)',0);
            """
        }
        run("""
            CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, last_modified_time TEXT,
            last_user_input_time TEXT, status TEXT, not_fully_idle INTEGER, killed INTEGER, nesting_depth INTEGER,
            parent_conversation_id TEXT, source TEXT, last_user_input_step_index INTEGER);
            """)
        let monitor = Monitor(home: home, start: now.addingTimeInterval(-30))
        XCTAssertTrue(monitor.poll(.antigravity).available)
        run(row("root", "RUNNING", busy: 1, modified: -4))
        XCTAssertEqual(monitor.poll(.antigravity).activity, .processing)
        run(row("root", "IDLE", busy: 0, modified: -3))
        run(row("child", "IDLE", busy: 0, modified: -3, depth: 1))
        run(row("terminal", "IDLE", busy: 0, modified: -3, source: "CORTEX_TRAJECTORY_SOURCE_CLI"))
        let done = monitor.poll(.antigravity)
        XCTAssertEqual(done.count, 1)
        XCTAssertEqual(done.sessions, 1)
        monitor.clear(.antigravity)
        run(row("second", "RUNNING", busy: 1, modified: -2))
        XCTAssertEqual(monitor.poll(.antigravity).activity, .processing)
        // The index lists every conversation, so a deleted one stops counting.
        run("DELETE FROM conversation_summaries WHERE conversation_id = 'second'")
        XCTAssertNil(monitor.poll(.antigravity).activity)
    }
}

extension AdapterTests {
    func testEveryClientDescribesItself() throws {
        XCTAssertEqual(Source.allCases.map(\.label), ["Codex", "Claude Code", "DeepSeek Harness", "Antigravity"])
        for source in Source.allCases {
            XCTAssertEqual(source.adapter.source, source)
            XCTAssertFalse(source.adapter.coverage.isEmpty)
        }
        XCTAssertEqual(Source.codex.adapter.title, "ChatGPT / Codex")
        XCTAssertNil(Source.claude.adapter.title)
        XCTAssertEqual(Source.antigravity.adapter.resultLabel, "已回到空闲")
        XCTAssertNil(Source.deepSeek.adapter.resultLabel)
    }

    func testOnlyClientsWithHooksCanBeConfigured() throws {
        let home = try home()
        let app = home.appendingPathComponent("Harness Desk.app/Contents/MacOS/HarnessDesk")
        XCTAssertEqual(try HookConfiguration(source: .codex, home: home, executable: app).file.path, home.path + "/.codex/hooks.json")
        XCTAssertEqual(try HookConfiguration(source: .claude, home: home, executable: app).file.path, home.path + "/.claude/settings.json")
        XCTAssertEqual(Source(hookClient: "codex"), .codex)
        XCTAssertEqual(Source(hookClient: "claude"), .claude)
        XCTAssertNil(Source(hookClient: "antigravity"))
        XCTAssertNil(Source(hookClient: ""))
        let event = Data(#"{"session_id":"one","hook_event_name":"Stop"}"#.utf8)
        for source in Source.allCases {
            let hooked = source.adapter.hooks != nil
            XCTAssertEqual(hooked, source == .codex || source == .claude)
            XCTAssertEqual(HookEvent(source: source, input: event) != nil, hooked)
            if !hooked { XCTAssertThrowsError(try HookConfiguration(source: source, home: home, executable: app)) }
        }
        XCTAssertEqual(Source.codex.adapter.hooks?.events.contains("Interrupt"), true)
        XCTAssertEqual(Source.claude.adapter.hooks?.events.contains("Notification"), true)
        XCTAssertNotNil(Source.codex.adapter.hooks?.reminder)
        XCTAssertNil(Source.claude.adapter.hooks?.reminder)
    }
}
