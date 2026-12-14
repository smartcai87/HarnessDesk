import Foundation
import XCTest
@testable import HarnessCore

final class ActivityTests: XCTestCase {
    private let start = Date()
    private let fm = FileManager.default

    func testFocusBoundaryUsesResultTimeEvenWhenPollFinishesLate() {
        var tracker = Tracker(start: start)
        func finish(_ id: String, _ seconds: Double) -> Snapshot {
            Snapshot(id, "1", .finished, start.addingTimeInterval(seconds), new: true)
        }
        tracker.update([])
        // The worker saw both results before handling the focus change.
        tracker.update([finish("foreground", 1), finish("background", 3)])
        tracker.clear(through: start.addingTimeInterval(2))
        XCTAssertEqual(tracker.count, 1)
        // Older records can also arrive in the next poll, including the boundary itself.
        tracker.update([finish("late", 1.5), finish("boundary", 2)])
        XCTAssertEqual(tracker.count, 1)
        tracker.update([finish("another", 4)])
        XCTAssertEqual(tracker.count, 2)
        tracker.clear()
        tracker.update([finish("late", 5)])
        XCTAssertEqual(tracker.count, 0)
    }

    func testPriorityAndReadOnlyClearsResults() {
        var tracker = Tracker(start: start)
        func row(_ id: String, _ phase: Snapshot.Phase) -> Snapshot {
            Snapshot(id, "1", phase, start, new: true)
        }
        func report() -> Report { tracker.activity([:], now: start) }
        tracker.update([])
        tracker.update([row("work", .active)])
        XCTAssertEqual(report().activity, .processing)
        tracker.update([row("one", .finished), row("two", .finished)])
        XCTAssertEqual(report().activity, .result)
        tracker.update([row("input", .waiting)])
        XCTAssertEqual(report().activity, .question)
        tracker.update([row("permission", .approval)])
        XCTAssertEqual(report().activity, .approval)
        XCTAssertEqual(report().count, 2)
        tracker.clear()
        XCTAssertEqual(report().count, 0)
        XCTAssertEqual(report().activity, .approval)
        tracker.update([row("permission", .stopped)])
        XCTAssertEqual(report().activity, .question)
        tracker.update([row("input", .finished)])
        XCTAssertEqual(report().activity, .result)
        XCTAssertEqual(report().count, 1)
        tracker.clear()
        XCTAssertEqual(report().activity, .processing)
        tracker.update([], completeList: true)
        XCTAssertNil(report().activity)
    }

    func testMenuAndControlEvidence() {
        var a = Report(), b = Report()
        a.count = 3
        b.observeControls(.question)
        XCTAssertEqual(Report.combined([a,b]).activity, .question)
        b.observeControls(.approval)
        b.observeControls(.approval)
        let total = Report.combined([b,a])
        XCTAssertEqual(total.activity, .approval)
        XCTAssertEqual(total.approvals, 1)
        XCTAssertEqual(total.count, 3)
        b.hideLiveActivity()
        XCTAssertNil(b.activity)
        XCTAssertEqual(Report.combined([a,b]).activity, .result)
        XCTAssertEqual(ControlSignals.classify(["允许一次", "拒绝"]), .approval)
        XCTAssertEqual(ControlSignals.classify([" Yes, proceed ", "No, and tell Codex what to do differently"]), .approval)
        XCTAssertEqual(ControlSignals.classify(["Submit answers", "Stop generating"]), .question)
        XCTAssertEqual(ControlSignals.classify(["停止生成"]), .processing)
        for names in [["取消", "确定"], ["Allow"], ["Accept", "Reject"], ["A reply says allow", "Deny"], ["Send"]] {
            XCTAssertNil(ControlSignals.classify(names))
        }
    }

    func testBackgroundEventsAreNarrowAndDoNotCreateCompletion() throws {
        func signal(_ event: String, _ tool: String = "Bash", _ id: String = "cli-session") throws -> HookEvent {
            let input = try JSONSerialization.data(withJSONObject: [
                "session_id":id,"hook_event_name":event,"tool_name":tool,"tool_input":"private-value"
            ])
            return try XCTUnwrap(HookEvent(source:.claude,input:input))
        }
        let event = try signal("PermissionRequest")
        let encoded = String(decoding:try JSONEncoder().encode(event),as:UTF8.self)
        XCTAssertFalse(encoded.contains("private-value"))
        XCTAssertFalse(encoded.contains("cli-session"))
        XCTAssertFalse(encoded.contains("Bash"))
        XCTAssertEqual(try signal("PermissionRequest", "AskUserQuestion").state, .question)
        XCTAssertEqual(try signal("PreToolUse", "request_user_input").state, .question)
        XCTAssertNil(HookEvent(source:.claude,input:Data(#"{"session_id":"test","agent_id":"child","hook_event_name":"PermissionRequest"}"#.utf8)))
        XCTAssertNil(HookEvent(source:.codex,input:Data(#"{"session_id":"test","hook_event_name":"PreToolUse","tool_name":"Bash"}"#.utf8)))
        XCTAssertNil(HookEvent(source:.claude,input:Data("incomplete".utf8)))

        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let dir = root.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions/simulated/client")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("local_test.json")
        try Data(#"{"cliSessionId":"cli-session"}"#.utf8).write(to: file)
        let monitor = Monitor(home: root, start: start)
        XCTAssertNil(monitor.poll(.claude).activity)
        monitor.record(try signal("PermissionRequest", "Bash", "standalone"))
        XCTAssertNil(monitor.poll(.claude).activity)
        monitor.record(event)
        XCTAssertEqual(monitor.poll(.claude).activity, .approval)
        monitor.clear(.claude)
        XCTAssertEqual(monitor.poll(.claude).activity, .approval)
        monitor.record(try signal("PostToolUse", "OtherTool"))
        XCTAssertEqual(monitor.poll(.claude).activity, .approval)
        monitor.record(try signal("PostToolUse"))
        XCTAssertEqual(monitor.poll(.claude).activity, .processing)
        monitor.record(try signal("PreToolUse","AskUserQuestion"))
        XCTAssertEqual(monitor.poll(.claude).activity, .question)
        monitor.setFocus(.claude, at: start)
        XCTAssertNil(monitor.poll(.claude).activity)
        monitor.setFocus(nil, at: start.addingTimeInterval(1))
        XCTAssertEqual(monitor.poll(.claude).activity, .question)
        monitor.record(try signal("Stop"))
        XCTAssertNil(monitor.poll(.claude).activity)
        let completed: [String: Any] = ["cliSessionId":"cli-session","completedTurns":1,
            "lastTurnEdgeAt":start.addingTimeInterval(2).timeIntervalSince1970 * 1000,"lastAssistantUuid":"reply"]
        try JSONSerialization.data(withJSONObject:completed).write(to: file,options:.atomic)
        XCTAssertEqual(monitor.poll(.claude).count, 1)
        monitor.record(try signal("PermissionRequest"), at:start.addingTimeInterval(3))
        XCTAssertEqual(monitor.poll(.claude).activity, .approval)
        try fm.removeItem(at: file)
        XCTAssertEqual(monitor.poll(.claude).activity, .result)
        monitor.clear(.claude)
        XCTAssertNil(monitor.poll(.claude).activity)
    }

    func testExplicitSignalsAndOrdinaryOpenTurns() throws {
        let request = #"{"timestamp":"2026-12-13T00:00:00Z","type":"event_msg","payload":{"type":"exec_approval_request","turn_id":"T"}}"#
        let aborted = request.replacingOccurrences(of:"exec_approval_request",with:"turn_aborted")
        XCTAssertEqual(Parse.codex(id:"a",data:Data(request.utf8))?.phase,.approval)
        XCTAssertEqual(Parse.codex(id:"a",data:Data((request+"\n"+aborted).utf8))?.phase,.stopped)
        let session: Object = ["interruptedAwaitingPerson":["type":"permission_request"]]
        XCTAssertEqual(Parse.claude(id:"a",object:session,modified:start,start:start)?.phase,.approval)
        let ended: Object = ["lastTurnCutShort":true,"completedTurns":1,"lastTurnEdgeAt":1000,"lastAssistantUuid":"reply"]
        XCTAssertEqual(Parse.claude(id:"a",object:ended,modified:start,start:start)?.phase,.stopped)
        func sample(_ awaiting: Bool) throws -> Snapshot? {
            let val: Object = ["turnOpen":true,"policy":"ask","awaitingApproval":awaiting]
            let record: Object = ["identity":Object(),"rows":["turnBoundary":["val":["lastTurn":2]],"approvalState":["val":val]]]
            return try Parse.deepSeek(id:"a",data:JSONSerialization.data(withJSONObject:["record":record]),date:start,start:start)
        }
        XCTAssertEqual(try sample(false)?.phase,.active)
        XCTAssertEqual(try sample(true)?.phase,.approval)
    }

    func testHookConfigPreservesExistingCommandsAndRejectsBadFiles() throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:root) }
        for source in [Source.codex,.claude] {
            let app = root.appendingPathComponent("Owner's App.app/Contents/MacOS/HarnessDesk")
            let config = try HookConfiguration(source: source, home: root, executable: app)
            let file = config.file
            try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            let base = #"{"other":1,"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"existing"}]}]}}"#
            try Data(base.utf8).write(to:file)
            XCTAssertFalse(try config.installed())
            try config.setEnabled(true)
            try config.setEnabled(true)
            XCTAssertTrue(try config.installed())
            let settings = try JSONSerialization.jsonObject(with:Data(contentsOf:file)) as! Object
            let hooks = settings["hooks"] as! [String: [Object]]
            XCTAssertEqual(hooks["PermissionRequest"]?.count,1)
            XCTAssertEqual(hooks["SessionStart"]?.count,1)
            let command = ((hooks["PermissionRequest"]?.first?["hooks"] as? [Object])?.first?["command"] as? String)
            XCTAssertTrue(command?.contains("Owner'\\''s App.app") == true)
            try config.setEnabled(false)
            XCTAssertFalse(try config.installed())
            let restored = try JSONSerialization.jsonObject(with:Data(contentsOf:file)) as! NSDictionary
            XCTAssertTrue(restored.isEqual(try JSONSerialization.jsonObject(with:Data(base.utf8))))
            try Data("not json".utf8).write(to:file)
            XCTAssertThrowsError(try config.setEnabled(true))
            XCTAssertEqual(try Data(contentsOf:file),Data("not json".utf8))
            try fm.removeItem(at:file)
            try fm.createSymbolicLink(at:file,withDestinationURL:root.appendingPathComponent("other"))
            XCTAssertThrowsError(try config.setEnabled(true))
        }
    }
}
