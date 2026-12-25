import SQLite3
import XCTest
@testable import HarnessCore

final class UsageTests: XCTestCase {
    private let fm = FileManager.default
    private let start = Date(timeIntervalSince1970: 1_780_000_000)

    private func folder() throws -> URL {
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testHistorySurvivesReopeningAndStaysPrivate() throws {
        let file = try folder().appendingPathComponent("Harness Desk/usage.sqlite")
        let written = [
            UsageEvent(.recordingStarted, at: start),
            UsageEvent(.focus, at: start.addingTimeInterval(1), app: "com.example.client"),
            UsageEvent(.turnEnded, at: start.addingTimeInterval(2), app: "com.example.client", session: "it's \"one\""),
            UsageEvent(.focus, at: start.addingTimeInterval(3))
        ]
        do {
            let store = try UsageStore(file: file)
            XCTAssertEqual(try store.summary().count, 0)
            XCTAssertNil(try store.summary().first)
            try store.append([])
            try store.append(Array(written.prefix(3)))
            try store.append([written[3]])
        }
        let store = try UsageStore(file: file)
        XCTAssertEqual(try store.events(), written)
        XCTAssertEqual(try store.events(since: start.addingTimeInterval(2)), Array(written.suffix(2)))
        XCTAssertEqual(try store.events(limit: 1), [written[0]])
        XCTAssertEqual(try store.summary().count, 4)
        XCTAssertEqual(try store.summary().first, start)
        // Every file SQLite keeps for the history is readable by its owner alone.
        let names = try fm.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        XCTAssertTrue(names.contains("usage.sqlite-wal"))
        for name in names {
            let path = file.deletingLastPathComponent().appendingPathComponent(name).path
            XCTAssertEqual(try fm.attributesOfItem(atPath: path)[.posixPermissions] as? Int, 0o600, name)
        }
        XCTAssertEqual(try fm.attributesOfItem(atPath: file.deletingLastPathComponent().path)[.posixPermissions] as? Int, 0o700)
    }

    func testEventsAreStoredOutOfOrderAndReadInOrder() throws {
        let store = try UsageStore(file: try folder().appendingPathComponent("usage.sqlite"))
        // A hook can report the next turn before the files confirm the last one ended.
        try store.append([UsageEvent(.turnStarted, at: start.addingTimeInterval(9), session: "a")])
        try store.append([UsageEvent(.turnEnded, at: start.addingTimeInterval(8), session: "a")])
        XCTAssertEqual(try store.events().map(\.kind), [.turnEnded, .turnStarted])
    }

    func testOldAndExcessEventsAreForgotten() throws {
        let file = try folder().appendingPathComponent("usage.sqlite")
        let store = try UsageStore(file: file, retention: 100, limit: 3)
        try store.append((0..<6).map { UsageEvent(.focus, at: start.addingTimeInterval(Double($0) * 10), app: "app\($0)") })
        // Only the first two are older than 100 seconds at this moment.
        try store.prune(now: start.addingTimeInterval(115))
        XCTAssertEqual(try store.events().map(\.app), ["app3", "app4", "app5"])
        try store.prune(now: start.addingTimeInterval(115))
        XCTAssertEqual(try store.summary().count, 3)
        try store.prune(now: start.addingTimeInterval(141))
        XCTAssertEqual(try store.events().map(\.app), ["app5"])
        try store.prune(now: start.addingTimeInterval(1000))
        XCTAssertEqual(try store.summary().count, 0)
        try store.append([UsageEvent(.focus, at: start.addingTimeInterval(990))])
        XCTAssertEqual(try store.summary().count, 1)
    }

    func testEraseRemovesEveryFileAndAllowsAFreshStart() throws {
        let file = try folder().appendingPathComponent("usage.sqlite")
        do {
            let store = try UsageStore(file: file)
            try store.append([UsageEvent(.read, at: start, app: "com.example.client")])
        }
        try UsageStore.erase(file)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: file.deletingLastPathComponent().path), [])
        try UsageStore.erase(file)
        XCTAssertEqual(try UsageStore(file: file).summary().count, 0)
    }

    func testUnknownFilesAreLeftAlone() throws {
        let folder = try folder()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // Something that is not a database.
        let text = folder.appendingPathComponent("notes.sqlite")
        try Data("not a database, and longer than the header SQLite reads before it decides".utf8).write(to: text)
        XCTAssertThrowsError(try UsageStore(file: text))
        XCTAssertEqual(try String(contentsOf: text, encoding: .utf8).prefix(14), "not a database")
        // A link is never followed.
        let target = folder.appendingPathComponent("elsewhere.sqlite")
        let link = folder.appendingPathComponent("link.sqlite")
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try UsageStore(file: link))
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        // A history written by a later version.
        let newer = folder.appendingPathComponent("newer.sqlite")
        do {
            let store = try UsageStore(file: newer)
            try store.append([UsageEvent(.focus, at: start)])
        }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(newer.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA user_version = 3; INSERT INTO events (at, kind) VALUES (1780000001, 'later.kind')", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_close(db), SQLITE_OK)
        XCTAssertThrowsError(try UsageStore(file: newer))
        XCTAssertEqual(sqlite3_open(newer.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA user_version = 2", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_close(db), SQLITE_OK)
        // A kind this version has no name for is skipped, not misread.
        XCTAssertEqual(try UsageStore(file: newer).events(), [UsageEvent(.focus, at: start)])
    }

    func testAHandOverKeepsTheAppTheBrainHadPicked() throws {
        let file = try folder().appendingPathComponent("usage.sqlite")
        let written = [
            UsageEvent(.dispatched, at: start, app: "app.b", proposed: "app.a"),
            UsageEvent(.dispatched, at: start.addingTimeInterval(1), app: "app.a", proposed: "app.a"),
            UsageEvent(.dispatched, at: start.addingTimeInterval(2), app: "app.a")
        ]
        try UsageStore(file: file).append(written)
        XCTAssertEqual(try UsageStore(file: file).events(), written)
    }

    func testAHistoryFromBeforeTheBrainsPicksWereKeptIsCarriedOn() throws {
        let folder = try folder()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("usage.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE events (id INTEGER PRIMARY KEY, at REAL NOT NULL, kind TEXT NOT NULL, app TEXT, session TEXT);
            CREATE INDEX events_at ON events (at);
            INSERT INTO events (at, kind, app, session) VALUES (1780000000, 'dispatch', 'app.a', NULL), (1780000001, 'turn.end', 'app.a', 's');
            PRAGMA user_version = 1
            """, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_close(db), SQLITE_OK)
        let before = [UsageEvent(.dispatched, at: start, app: "app.a"),
                      UsageEvent(.turnEnded, at: start.addingTimeInterval(1), app: "app.a", session: "s")]
        let later = UsageEvent(.dispatched, at: start.addingTimeInterval(2), app: "app.b", proposed: "app.a")
        do {
            let store = try UsageStore(file: file)
            XCTAssertEqual(try store.events(), before)
            try store.append([later])
        }
        XCTAssertEqual(try UsageStore(file: file).events(), before + [later])
    }

    func testEveryKindHasItsOwnStoredName() {
        let names = UsageEvent.Kind.allCases.map(\.rawValue)
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertTrue(names.allSatisfy { $0.range(of: "^[a-z]+(\\.[a-z]+)?$", options: .regularExpression) != nil })
    }
}

final class TurnHistoryTests: XCTestCase {
    private let fm = FileManager.default
    private let start = Date(timeIntervalSince1970: 1_780_000_000)
    private func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    func testTurnsAreNotedOnceAsTheyChange() {
        var tracker = Tracker(start: start)
        func row(_ phase: Snapshot.Phase, _ seconds: Double, turn: String = "1") -> Snapshot {
            Snapshot("s", turn, phase, at(seconds), new: true)
        }
        func step(_ rows: [Snapshot]) -> [UsageEvent] {
            tracker.update(rows)
            return tracker.changes([:], now: at(99))
        }
        func note(_ kind: UsageEvent.Kind, _ seconds: Double, _ session: String = "s") -> [UsageEvent] {
            [UsageEvent(kind, at: at(seconds), session: session)]
        }
        // A turn already under way when the tracker starts has no known beginning.
        XCTAssertEqual(step([Snapshot("old", "1", .active, start)]), [])
        XCTAssertEqual(step([row(.active, 1)]), note(.turnStarted, 1))
        XCTAssertEqual(step([row(.active, 2)]), [])
        XCTAssertEqual(step([row(.approval, 3)]), note(.approvalAsked, 3))
        XCTAssertEqual(step([row(.approval, 3.5)]), [])
        XCTAssertEqual(step([row(.active, 4)]), note(.answered, 4))
        XCTAssertEqual(step([row(.waiting, 5)]), note(.questionAsked, 5))
        // The ending closes the question. No separate answer is recorded.
        XCTAssertEqual(step([row(.finished, 6)]), note(.turnEnded, 6))
        XCTAssertEqual(step([row(.finished, 6)]), [])
        XCTAssertEqual(step([]), [])
        XCTAssertEqual(step([row(.active, 7, turn: "2")]), note(.turnStarted, 7))
        XCTAssertEqual(step([row(.stopped, 8, turn: "2")]), note(.turnStopped, 8))
        XCTAssertEqual(step([row(.stopped, 8, turn: "2")]), [])
        // Too short to be seen running, yet it still ended.
        XCTAssertEqual(step([row(.finished, 9, turn: "3")]), note(.turnEnded, 9))
        XCTAssertEqual(step([Snapshot("old", "2", .finished, at(10))]), note(.turnEnded, 10, "old"))
        // Unread results are counted per session, however many turns ended.
        XCTAssertEqual(tracker.count, 2)
    }

    func testAnAnsweredRequestIsNotAStop() {
        var tracker = Tracker(start: start)
        func step(_ phase: Snapshot.Phase, _ seconds: Double, turns: String, now: Double) -> [UsageEvent] {
            tracker.update([Snapshot("c", turns, phase, at(seconds), new: true)])
            return tracker.changes([:], now: at(now))
        }
        XCTAssertEqual(step(.finished, -50, turns: "4", now: 0), [])
        XCTAssertEqual(step(.approval, 5, turns: "4", now: 6), [UsageEvent(.approvalAsked, at: at(5), session: "c")])
        // Answered: the client shows its last finished turn again and works on.
        XCTAssertEqual(step(.finished, -50, turns: "4", now: 9), [UsageEvent(.answered, at: at(9), session: "c")])
        XCTAssertEqual(step(.finished, 20, turns: "5", now: 21), [UsageEvent(.turnEnded, at: at(20), session: "c")])
        XCTAssertEqual(tracker.count, 1)
        // The same in a session that has not finished a turn yet.
        var first = Tracker(start: start)
        first.update([])
        _ = first.changes([:], now: start)
        func next(_ phase: Snapshot.Phase, _ seconds: Double, now: Double) -> [UsageEvent.Kind] {
            first.update([Snapshot("n", "0", phase, at(seconds), new: true)])
            return first.changes([:], now: at(now)).map(\.kind)
        }
        XCTAssertEqual(next(.stopped, 1, now: 2), [])
        XCTAssertEqual(next(.waiting, 5, now: 6), [.questionAsked])
        XCTAssertEqual(next(.stopped, 1, now: 8), [.answered])
        XCTAssertEqual(next(.approval, 9, now: 10), [.approvalAsked])
        // Cut short while waiting: this record is newer than the request.
        XCTAssertEqual(next(.stopped, 12, now: 13), [.turnStopped])
        XCTAssertEqual(first.count, 0)
    }

    func testStaleAndForgottenSessionsLeaveNoTrace() {
        var tracker = Tracker(start: start)
        tracker.update([])
        _ = tracker.changes([:], now: start)
        // Abandoned long before the tracker started, and only touched now.
        tracker.update([Snapshot("stale", "1", .active, at(-7200))])
        XCTAssertEqual(tracker.changes([:], now: at(1)), [])
        tracker.update([Snapshot("gone", "1", .approval, at(2))])
        XCTAssertEqual(tracker.changes([:], now: at(3)).map(\.kind), [.approvalAsked])
        tracker.retainSessions([])
        XCTAssertEqual(tracker.changes([:], now: at(4)), [])
    }

    func testCodexLogBecomesHistory() throws {
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let root = home.appendingPathComponent(".codex")
        let log = root.appendingPathComponent("sessions/thread.jsonl")
        try fm.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE threads (id TEXT, rollout_path TEXT, archived INTEGER, source TEXT, originator TEXT, thread_source TEXT, updated_at INTEGER);
            INSERT INTO threads VALUES ('thread','\(log.path)',0,'vscode','Codex Desktop','user',1780000000);
            """, nil, nil, nil), SQLITE_OK)
        let monitor = Monitor(home: home, start: start)
        var lines = [String]()
        func write(_ type: String, _ seconds: Double, turn: String) throws {
            let stamp = ISO8601DateFormatter().string(from: at(seconds))
            lines.append(#"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"\#(type)","turn_id":"\#(turn)"}}"#)
            try lines.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8)
        }
        func poll() -> [UsageEvent] {
            _ = monitor.poll(.codex)
            return monitor.takeUsage()
        }
        func note(_ kind: UsageEvent.Kind, _ seconds: Double) -> [UsageEvent] {
            [UsageEvent(kind, at: at(seconds), app: "com.openai.codex", session: "thread")]
        }
        XCTAssertEqual(poll(), [])
        try write("task_started", 1, turn: "A")
        // Nothing is kept until history is switched on.
        XCTAssertEqual(poll(), [])
        monitor.keepsUsage = true
        try write("exec_approval_request", 2, turn: "A")
        XCTAssertEqual(poll(), note(.approvalAsked, 2))
        try write("exec_command_begin", 3, turn: "A")
        XCTAssertEqual(poll(), note(.answered, 3))
        // The app in front is muted, and its history is kept all the same.
        monitor.setFocus(.codex, at: at(3))
        try write("task_complete", 4, turn: "A")
        XCTAssertNil(monitor.poll(.codex).activity)
        XCTAssertEqual(monitor.takeUsage(), note(.turnEnded, 4))
        XCTAssertEqual(monitor.takeUsage(), [])
        try write("task_started", 5, turn: "B")
        XCTAssertEqual(poll(), note(.turnStarted, 5))
        try write("turn_aborted", 6, turn: "B")
        XCTAssertEqual(poll(), note(.turnStopped, 6))
        XCTAssertEqual(poll(), [])
    }

    func testHooksFillInWhatClaudeFilesLeaveOut() throws {
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let dir = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions/team/agent")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("local_one.json")
        // Hook events are dropped once they are half a day old, so this one runs on the real clock.
        let start = Date().addingTimeInterval(-60)
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        func write(turns: Int, edge: Double, asking: Bool = false, cutShort: Bool = false) throws {
            var object: [String: Any] = ["cliSessionId": "cli", "completedTurns": turns, "lastAssistantUuid": "reply",
                                         "lastTurnEdgeAt": at(edge).timeIntervalSince1970 * 1000, "lastTurnCutShort": cutShort]
            if asking { object["interruptedAwaitingPerson"] = ["type": "permission_request"] }
            try JSONSerialization.data(withJSONObject: object).write(to: file, options: .atomic)
        }
        let monitor = Monitor(home: home, start: start)
        monitor.keepsUsage = true
        func hook(_ name: String, _ seconds: Double) throws {
            let input = try JSONSerialization.data(withJSONObject: ["session_id": "cli", "hook_event_name": name, "tool_name": "Bash"])
            monitor.record(try XCTUnwrap(HookEvent(source: .claude, input: input)), at: at(seconds))
        }
        func poll() -> [UsageEvent.Kind] {
            _ = monitor.poll(.claude)
            let found = monitor.takeUsage()
            XCTAssertTrue(found.allSatisfy { $0.app == "com.anthropic.claudefordesktop" && $0.session == "local_one.json" })
            return found.map(\.kind)
        }
        try write(turns: 3, edge: -30)
        XCTAssertEqual(poll(), [])
        // The files alone never show a turn running. The hook does.
        try write(turns: 3, edge: 1)
        XCTAssertEqual(poll(), [])
        try hook("UserPromptSubmit", 2)
        XCTAssertEqual(poll(), [.turnStarted])
        try hook("PermissionRequest", 5)
        XCTAssertEqual(poll(), [.approvalAsked])
        try write(turns: 3, edge: 1, asking: true)
        XCTAssertEqual(poll(), [])
        try write(turns: 3, edge: 1)
        try hook("PostToolUse", 9)
        XCTAssertEqual(poll(), [.answered])
        // The hook only says the turn is over. How it went comes from the file.
        try hook("Stop", 12)
        XCTAssertEqual(poll(), [])
        try write(turns: 4, edge: 12.5)
        XCTAssertEqual(poll(), [.turnEnded])
        try write(turns: 4, edge: 20)
        try hook("UserPromptSubmit", 21)
        XCTAssertEqual(poll(), [.turnStarted])
        // Rewrites during the turn change nothing.
        try write(turns: 4, edge: 20, cutShort: false)
        XCTAssertEqual(poll(), [])
        try write(turns: 4, edge: 25, cutShort: true)
        XCTAssertEqual(poll(), [.turnStopped])
        XCTAssertEqual(poll(), [])
    }
}
