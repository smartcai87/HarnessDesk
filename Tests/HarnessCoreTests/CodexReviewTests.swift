import XCTest
import SQLite3
@testable import HarnessCore

/// Requests for leave in Codex: which of them are the user's to answer, and when they are over.
/// Its hook reports them all alike, so the rest has to come from the session's log.
final class CodexReviewTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")
    private var log = URL(fileURLWithPath: "/")
    private var rows = [String]()
    /// Hook events are dropped once they are half a day old, so these run on the real clock.
    private let start = Date().addingTimeInterval(-3600)

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = home.appendingPathComponent(".codex")
        log = root.appendingPathComponent("sessions/thread.jsonl")
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE threads (id TEXT, rollout_path TEXT, archived INTEGER, source TEXT, originator TEXT, thread_source TEXT, updated_at INTEGER);
            INSERT INTO threads VALUES ('thread','\(log.path)',0,'vscode','Codex Desktop','user',\(Int(start.timeIntervalSince1970)));
            """, nil, nil, nil), SQLITE_OK)
        rows = []
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: home)
    }

    private func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    private func row(_ type: String, _ seconds: Double, _ payload: String) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        rows.append(#"{"timestamp":"\#(formatter.string(from: at(seconds)))","type":"\#(type)","payload":{\#(payload)}}"#)
    }

    /// The two lines a turn begins with.
    private func turn(_ name: String, _ seconds: Double, reviewer: String?) {
        row("event_msg", seconds, #""type":"task_started","turn_id":"\#(name)""#)
        let who = reviewer.map { #","approvals_reviewer":"\#($0)""# } ?? ""
        row("turn_context", seconds, #""turn_id":"\#(name)","cwd":"/tmp","approval_policy":"on-request"\#(who),"model":"m""#)
    }

    private func call(_ id: String, _ seconds: Double) {
        row("response_item", seconds, #""type":"custom_tool_call","status":"completed","call_id":"\#(id)","name":"exec","input":"…""#)
    }

    private func result(_ id: String, _ seconds: Double) {
        row("response_item", seconds, #""type":"custom_tool_call_output","call_id":"\#(id)","output":"…""#)
    }

    private func write() throws {
        try rows.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8)
    }

    private func monitor() -> HarnessCore.Monitor {
        let monitor = Monitor(home: home, start: start)
        monitor.keepsBriefs = true
        monitor.keepsUsage = true
        return monitor
    }

    private func hook(_ monitor: HarnessCore.Monitor, _ name: String, _ seconds: Double) throws {
        let input = Data(#"{"session_id":"thread","hook_event_name":"\#(name)","tool_name":"Bash"}"#.utf8)
        monitor.record(try XCTUnwrap(HookEvent(source: .codex, input: input)), at: at(seconds))
    }

    private let build = Ask(tool: "Bash", kind: .command, detail: "make release", folder: "/tmp")

    /// A request for leave, with what it is about, as the hook helper reports it.
    private func ask(_ monitor: HarnessCore.Monitor, _ seconds: Double) throws {
        try hook(monitor, "PermissionRequest", seconds)
        monitor.record(build, source: .codex, session: HookEvent.fingerprint("thread"), at: at(seconds))
    }

    private func look(_ monitor: HarnessCore.Monitor, _ seconds: Double) -> (activity: Activity?, pending: [Pending], noted: [UsageEvent.Kind]) {
        let survey = monitor.survey(.codex, now: at(seconds))
        return (survey.report.activity, survey.pending, monitor.takeUsage().map(\.kind))
    }

    func testWhatCodexReviewsItselfIsNotPutToTheUser() throws {
        for reviewer in ["auto_review", "guardian_subagent"] {
            rows = []
            let monitor = monitor()
            turn("A", 1, reviewer: reviewer)
            try write()
            XCTAssertEqual(look(monitor, 2).activity, .processing)
            call("one", 3)
            try write()
            try ask(monitor, 3.1)
            for seconds in [3.2, 8, 43] {
                let seen = look(monitor, seconds)
                XCTAssertEqual(seen.activity, .processing, reviewer)
                XCTAssertEqual(seen.pending, [], reviewer)
                XCTAssertEqual(seen.noted, [], "the time Codex takes is not the user's")
            }
            result("one", 44)
            try write()
            XCTAssertEqual(look(monitor, 45).activity, .processing)
            // Long after the request, which stays decided although its command still runs.
            XCTAssertEqual(look(monitor, 600).activity, .processing)
        }
    }

    func testWhatIsTheUsersIsPutToThemAtOnce() throws {
        // Also when the log does not say who decides, or names someone Harness Desk has not heard of.
        for reviewer in ["user", nil, "committee"] {
            rows = []
            let monitor = monitor()
            turn("A", 1, reviewer: reviewer)
            call("one", 3)
            try write()
            _ = look(monitor, 3)
            try ask(monitor, 3.1)
            let seen = look(monitor, 3.2)
            XCTAssertEqual(seen.activity, .approval)
            XCTAssertEqual(seen.pending.map(\.ask), [build])
            XCTAssertEqual(seen.pending.first?.since, at(3.1))
            XCTAssertEqual(seen.noted, [.approvalAsked])
        }
    }

    func testARequestCodexDoesNotDecideIsTheUsersAfterAll() throws {
        let monitor = monitor()
        turn("A", 1, reviewer: "auto_review")
        call("one", 3)
        try write()
        _ = look(monitor, 3)
        try ask(monitor, 4)
        XCTAssertEqual(look(monitor, 43.9).activity, .processing)
        let seen = look(monitor, 44)
        XCTAssertEqual(seen.activity, .approval)
        XCTAssertEqual(seen.pending.map(\.ask), [build], "it still says what it is about")
        XCTAssertEqual(seen.pending.first?.since, at(4), "and since when it has really been waiting")
        XCTAssertEqual(seen.noted, [.approvalAsked])
        // Being shown late changes nothing about how it ends.
        result("one", 90)
        try write()
        XCTAssertEqual(look(monitor, 91).activity, .processing)
    }

    func testARequestIsOverOnceEveryCallHasItsResult() throws {
        let monitor = monitor()
        turn("A", 1, reviewer: "user")
        call("quick", 2)
        call("asks", 2.1)
        call("later", 2.2)
        try write()
        _ = look(monitor, 3)
        try ask(monitor, 3)
        XCTAssertEqual(look(monitor, 4).noted, [.approvalAsked])
        // The result of another call that ran beside it says nothing about the request.
        result("quick", 5)
        try write()
        XCTAssertEqual(look(monitor, 6).activity, .approval)
        // The next call may be the one that waits now.
        result("asks", 400)
        try write()
        XCTAssertEqual(look(monitor, 401).activity, .approval)
        result("later", 410)
        try write()
        let seen = look(monitor, 411)
        XCTAssertEqual(seen.activity, .processing, "though no hook has said that the command ended")
        XCTAssertEqual(seen.pending, [])
        XCTAssertEqual(seen.noted, [.answered])
        try hook(monitor, "PostToolUse", 500)
        XCTAssertEqual(look(monitor, 501).activity, .processing)
    }

    func testTheHistorySaysWhenARequestWasDecided() throws {
        let monitor = monitor()
        turn("A", 1, reviewer: "user")
        call("one", 2)
        try write()
        _ = look(monitor, 2)
        try ask(monitor, 3)
        _ = monitor.survey(.codex, now: at(4))
        XCTAssertEqual(monitor.takeUsage().map(\.at), [at(3)])
        result("one", 420)
        try write()
        _ = monitor.survey(.codex, now: at(422))
        let answered = try XCTUnwrap(monitor.takeUsage().first)
        XCTAssertEqual(answered.kind, .answered)
        XCTAssertEqual(answered.at.timeIntervalSince(at(420)), 0, accuracy: 0.002)
    }

    func testEveryRequestIsWeighedByItself() throws {
        let monitor = monitor()
        turn("A", 1, reviewer: "user")
        call("one", 2)
        try write()
        _ = look(monitor, 2)
        try ask(monitor, 3)
        result("one", 10)
        try write()
        XCTAssertEqual(look(monitor, 11).activity, .processing)
        // What came before a request does not decide it.
        call("two", 12)
        try write()
        try ask(monitor, 12.1)
        XCTAssertEqual(look(monitor, 13).activity, .approval)
        XCTAssertEqual(look(monitor, 300).activity, .approval)
        result("two", 301)
        try write()
        XCTAssertEqual(look(monitor, 302).activity, .processing)
        row("event_msg", 303, #""type":"task_complete","turn_id":"A""#)
        try write()
        XCTAssertEqual(look(monitor, 304).activity, .result)
    }

    func testTheNextTurnBringsItsOwnSettings() throws {
        let monitor = monitor()
        turn("A", 1, reviewer: "auto_review")
        // Broken off by the user, with a call that never got its result.
        call("lost", 2)
        row("event_msg", 3, #""type":"turn_aborted","turn_id":"A""#)
        turn("B", 4, reviewer: "user")
        call("one", 5)
        try write()
        _ = look(monitor, 5)
        try ask(monitor, 5.1)
        XCTAssertEqual(look(monitor, 6).activity, .approval)
        result("one", 7)
        try write()
        XCTAssertEqual(look(monitor, 8).activity, .processing, "the call of the turn before is not waited for")
    }

    func testTheSettingsOfALongTurnAreKeptOrLookedUp() throws {
        turn("A", 1, reviewer: "auto_review")
        try write()
        let early = monitor()
        _ = look(early, 2)
        // More than the end of the log that is read each time. One line only quotes such settings.
        row("response_item", 3, #""type":"message","text":"{\"type\":\"turn_context\",\"payload\":{\"approvals_reviewer\":\"user\"}}""#)
        for index in 0..<300 { row("response_item", 4, #""type":"message","text":"\#(String(repeating: "a", count: 2000)) \#(index)""#) }
        call("one", 5)
        try write()
        XCTAssertGreaterThan(try XCTUnwrap(log.resourceValues(forKeys: [.fileSizeKey]).fileSize), 512 * 1024)
        try ask(early, 5.1)
        XCTAssertEqual(look(early, 6).activity, .processing, "seen when the turn began")
        // Opened in the middle of the turn, and even when the log has not grown since the last look.
        // The turn's first line is out of reach as well, so the hook is the first to tell of it.
        let late = monitor()
        XCTAssertNil(look(late, 6).activity)
        try ask(late, 6.1)
        XCTAssertEqual(look(late, 7).activity, .processing, "looked up further back")
        XCTAssertEqual(look(late, 7).pending, [])
        XCTAssertEqual(look(late, 47).activity, .approval)
    }

    func testAReviewerIsReadFromTheNewestSettingsOnly() {
        func settings(_ reviewer: String) -> String { #"{"timestamp":"t","type":"turn_context","payload":{"approvals_reviewer":"\#(reviewer)"}}"# }
        func own(_ lines: String...) -> Bool? { Parse.codexReviewsItself(Data(lines.joined(separator: "\n").utf8)) }
        XCTAssertNil(own())
        XCTAssertNil(own(#"{"timestamp":"t","type":"event_msg","payload":{"type":"task_started"}}"#))
        XCTAssertEqual(own(settings("auto_review")), true)
        XCTAssertEqual(own(settings("auto_review"), settings("user")), false)
        XCTAssertEqual(own(settings("user"), settings("auto_review"), #"{"timestamp":"t","type":"event_msg","payload":{"type":"x"}}"#), true)
        // The end of a log mostly begins in the middle of a line.
        XCTAssertEqual(own(String(settings("user").dropFirst(9)), settings("auto_review")), true)
        XCTAssertNil(own(String(settings("user").dropFirst(9))))
        XCTAssertEqual(own(settings("auto_review"), #"{"timestamp":"t","type":"response_item","payload":{"kind":"turn_context"}}"#), true)
    }
}
