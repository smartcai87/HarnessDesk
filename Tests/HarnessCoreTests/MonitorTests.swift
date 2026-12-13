import XCTest
@testable import HarnessCore

final class MonitorTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_770_000_000)
    func testReadAndDeduplicate() {
        var tracker = Tracker(start: start)
        let old = Snapshot("a","1",.finished,start.addingTimeInterval(-1))
        tracker.update([old])
        tracker.update([old])
        XCTAssertEqual(tracker.count,0)
        let a = Snapshot("a","2",.finished,start)
        let b = Snapshot("b","1",.finished,start,new:true)
        tracker.update([a,b])
        tracker.update([a])
        XCTAssertEqual(tracker.count,2)
        tracker.clear()
        tracker.update([a,b])
        XCTAssertEqual(tracker.count,0)
        tracker.update([Snapshot("a","3",.stopped,start),Snapshot("c","1",.waiting,start)])
        XCTAssertEqual(tracker.count,0)
        XCTAssertEqual(tracker.waiting,1)
        tracker.update([Snapshot("c","1",.finished,start)])
        XCTAssertEqual(tracker.count,1)
    }

    func testNoHistoricalCompletionsFromNewQueries() {
        var t = Tracker(start:start)
        t.update([])
        t.update([Snapshot("a","1",.finished,start.addingTimeInterval(-2),new:true)])
        t.update([Snapshot("b","2",.finished,start)])
        XCTAssertEqual(t.count,0)
    }

    func testCodexParsingAndCancel() {
        func line(_ type: String, root: String = "a") -> String {
            #"{"timestamp":"2026-12-13T02:37:01.928Z","ordinal":1,"type":"event_msg","payload":{"type":"\#(type)","turn_id":"a","root_turn_id":"\#(root)"}}"#
        }
        func event(_ lines: [String]) -> Snapshot? {
            Parse.codex(id:"chat",data:Data(lines.joined(separator:"\n").utf8))
        }
        XCTAssertEqual(event([line("task_started"),line("task_complete"),line("token_count")])?.phase,.finished)
        XCTAssertEqual(event([line("task_complete"),line("turn_aborted")])?.phase,.stopped)
        XCTAssertNil(event([line("task_complete",root:"parent")]))
        XCTAssertNil(event([#"{"timestamp":"x","type":"response_item","text":"task_complete"}"#]))
    }

    func testDeepSeekWaitingAndIncompleteResponses() throws {
        func sample(_ open: Bool, _ text: String) throws -> Snapshot? {
            let record: Object = ["identity":["createdAt":start.timeIntervalSince1970 * 1000],
                "rows":["turnBoundary":["val":["lastTurn":3,"lastStepBoundary":["kind":"end"]]],
                        "approvalState":["val":["turnOpen":open]],
                        "turnOutline":["val":["turns":[["turn":3,"response":text]]]],
                        "userQuestions":["val":["questions":["active":[1]]]]]]
            return Parse.deepSeek(id:"one",data:try JSONSerialization.data(withJSONObject:["record":record]),date:start,start:start)
        }
        XCTAssertEqual(try sample(true,"")?.phase,.waiting)
        XCTAssertEqual(try sample(false,"")?.phase,.stopped)
        XCTAssertEqual(try sample(false,"ok")?.phase,.finished)
    }

    func testAntigravityChildStillActive() {
        var t = Tracker(start:start)
        func row(_ busy: String, _ killed: String) -> Snapshot {
            Parse.antigravity(["root","1770000001","1770000000","CASCADE_RUN_STATUS_IDLE",busy,killed,"input"],start:start)!
        }
        t.update([row("1","0")])
        XCTAssertEqual(t.count,0)
        t.update([row("0","0")])
        XCTAssertEqual(t.count,1)
        XCTAssertEqual(row("0","1").phase,.stopped)
    }

    func testClaudeSessionChangeOnDisk() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:path) }
        let dir = path.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions/org/agent")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let monitor = Monitor(home:path,start:start)
        func write(_ turns: Int, interrupted: Bool = false) throws {
            let object: Object = ["lastTurnEdgeAt":start.timeIntervalSince1970 * 1000,
                                  "completedTurns":turns,"lastAssistantUuid":"id","interruptedAwaitingPerson":interrupted]
            try JSONSerialization.data(withJSONObject:object).write(to:dir.appendingPathComponent("local_test.json"),options:.atomic)
        }
        try write(1)
        XCTAssertEqual(monitor.poll(.claude).count,0)
        try write(12)
        XCTAssertEqual(monitor.poll(.claude).count,1)
        monitor.clear(.claude)
        try write(123,interrupted:true)
        XCTAssertEqual(monitor.poll(.claude).count,0)
        XCTAssertEqual(monitor.poll(.claude).waiting,1)
    }

    func testInstalledReadersWhenRequested() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HARNESS_LOCAL_CHECK"] == "1")
        let monitor = Monitor()
        for source in Source.allCases {
            let report = monitor.poll(source)
            print(source.label, "usable sessions", report.sessions, "unread", report.count)
            XCTAssertTrue(report.available)
            XCTAssertGreaterThan(report.sessions,0)
            XCTAssertEqual(report.count,0)
            XCTAssertEqual(monitor.poll(source).count,0)
        }
    }
}
