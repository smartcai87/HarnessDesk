import SQLite3
import XCTest
@testable import HarnessCore

final class QuotaTests: XCTestCase {
    private let day: TimeInterval = 86400
    private let now = Date(timeIntervalSince1970: 1_797_800_000)

    private func week(used: Double, left: TimeInterval) -> Quota.Window {
        Quota.Window(minutes: 10080, used: used, resets: now.addingTimeInterval(left))
    }

    func testWindowsNameThemselves() {
        XCTAssertEqual([10080, 300, 1440, 4320, 90].map { Quota.Window(minutes: $0, used: 0, resets: now).label },
                       ["周", "5 小时", "日", "3 天", "90 分钟"])
    }

    func testARowShowsOnlyWindowsThatHaveNotReset() {
        let five = Quota.Window(minutes: 300, used: 37.6, resets: now.addingTimeInterval(-60))
        let quota = Quota(windows: [week(used: 71.2, left: day), five], plan: "plus", asOf: now.addingTimeInterval(-7200))
        XCTAssertEqual(quota.windows.map(\.minutes), [300, 10080])
        XCTAssertEqual(quota.brief(now: now), "周 71%")
        XCTAssertEqual(quota.brief(now: now.addingTimeInterval(-120)), "5 小时 38% · 周 71%")
        XCTAssertNil(quota.brief(now: now.addingTimeInterval(2 * day)))
        XCTAssertEqual(quota.level(now: now), .fine)
        XCTAssertEqual(Quota(windows: [week(used: 80, left: day)], asOf: now).level(now: now), .tight)
        XCTAssertEqual(Quota(windows: [week(used: 95, left: day)], asOf: now).level(now: now), .critical)
        // A window that is over says nothing about the one that follows it.
        XCTAssertEqual(Quota(windows: [week(used: 99, left: -1)], asOf: now).level(now: now), .fine)
    }

    func testPaceIsOnlyToldOnceATenthOfTheWindowHasPassed() {
        // Three days into the week with 60% used: the rest lasts two more days.
        XCTAssertEqual(week(used: 60, left: 4 * day).runsOut(now: now), now.addingTimeInterval(2 * day))
        // At this pace the reset comes first.
        XCTAssertNil(week(used: 30, left: 4 * day).runsOut(now: now))
        // Half a day in is too early, whatever the figure.
        XCTAssertNil(week(used: 40, left: 6.5 * day).runsOut(now: now))
        XCTAssertNotNil(week(used: 40, left: 6.2 * day).runsOut(now: now))
        XCTAssertNil(week(used: 0, left: 4 * day).runsOut(now: now))
        XCTAssertNil(week(used: 100, left: 4 * day).runsOut(now: now))
        XCTAssertNil(week(used: 60, left: -1).runsOut(now: now))
        // The same pace, said for a line of its own.
        XCTAssertEqual(week(used: 60, left: 4 * day).outlook(now: now), .runsOut(now.addingTimeInterval(2 * day)))
        XCTAssertEqual(week(used: 30, left: 4 * day).outlook(now: now), .lasts)
        XCTAssertEqual(week(used: 0, left: 4 * day).outlook(now: now), .lasts)
        XCTAssertNil(week(used: 40, left: 6.5 * day).outlook(now: now))
        XCTAssertNil(week(used: 100, left: 4 * day).outlook(now: now))
        XCTAssertNil(week(used: 60, left: -1).outlook(now: now))
    }

    func testAdviceSaysTheMostPressingThingAboutEachWindow() {
        func about(_ windows: Quota.Window...) -> [Advice] {
            Advice.about(Quota(windows: windows, asOf: now), app: "app", now: now)
        }
        XCTAssertEqual(about(week(used: 10, left: 4 * day)), [])
        let tight = week(used: 85, left: 4 * day)
        XCTAssertEqual(about(tight), [.tight(app: "app", tight)])
        let fast = week(used: 60, left: 4 * day)
        XCTAssertEqual(about(fast), [.pace(app: "app", fast, runsOut: now.addingTimeInterval(2 * day))])
        // Running out a third of a day before the reset is not worth a line.
        XCTAssertEqual(about(week(used: 75, left: 2 * day)), [])
        // Nor is a fast start that has not used half yet.
        XCTAssertEqual(about(week(used: 40, left: 6.2 * day)), [])
        let unused = week(used: 20, left: 0.9 * day)
        XCTAssertEqual(about(unused), [.spare(app: "app", unused)])
        XCTAssertEqual(about(week(used: 20, left: 1.1 * day)), [])
        XCTAssertEqual(about(week(used: 55, left: 0.9 * day)), [])
        // A short window resets unused all the time.
        XCTAssertEqual(about(Quota.Window(minutes: 300, used: 5, resets: now.addingTimeInterval(600))), [])
        XCTAssertEqual(about(week(used: 99, left: -5)), [])
        let short = Quota.Window(minutes: 300, used: 96, resets: now.addingTimeInterval(3600))
        let long = week(used: 82, left: 3 * day)
        XCTAssertEqual(about(long, short), [.tight(app: "app", short), .tight(app: "app", long)])
        XCTAssertEqual(about(long, short).map(\.rank), [0, 1])
        XCTAssertEqual(about(fast).first?.rank, 2)
        XCTAssertEqual(about(unused).first?.rank, 3)
        XCTAssertEqual(about(unused).first?.app, "app")
    }

    func testAKeyLastsAsLongAsTheSameThingIsTrue() {
        let said = Advice.tight(app: "app", week(used: 85, left: 4 * day)).key
        XCTAssertEqual(said, Advice.tight(app: "app", week(used: 91, left: 4 * day)).key)
        // Nearly gone is said again.
        XCTAssertNotEqual(said, Advice.tight(app: "app", week(used: 96, left: 4 * day)).key)
        XCTAssertNotEqual(said, Advice.tight(app: "app", week(used: 85, left: 5 * day)).key)
        XCTAssertNotEqual(said, Advice.tight(app: "other", week(used: 85, left: 4 * day)).key)
        XCTAssertNotEqual(said, Advice.spare(app: "app", week(used: 85, left: 4 * day)).key)
        XCTAssertNotEqual(Advice.pace(app: "app", week(used: 60, left: 4 * day), runsOut: now).key,
                          Advice.spare(app: "app", week(used: 60, left: 4 * day)).key)
    }

    /// A line shaped like the ones Codex writes after each model reply.
    private func line(_ time: String, primary: String, secondary: String = "null", id: String = #""codex""#) -> String {
        #"{"timestamp":"\#(time)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1}},"rate_limits":{"limit_id":\#(id),"limit_name":null,"primary":\#(primary),"secondary":\#(secondary),"credits":{"has_credits":false,"unlimited":false,"balance":"0"},"individual_limit":null,"plan_type":"plus","rate_limit_reached_type":null}}}"#
    }

    private func weekly(_ used: Double, resets: Int = 1_798_300_800) -> String {
        #"{"used_percent":\#(used),"window_minutes":10080,"resets_at":\#(resets)}"#
    }

    func testCodexLimitsComeFromTheLastTokenCount() throws {
        let log = [
            line("2026-12-20T04:00:00.000Z", primary: weekly(21)),
            #"{"timestamp":"2026-12-20T06:00:00.000Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"a"}}"#,
            line("2026-12-20T06:30:00.500Z", primary: weekly(23)),
            #"{"timestamp":"2026-12-20T07:00:00.000Z","type":"response_item","payload":{"type":"message","content":"the words \"rate_limits\" in a reply are not a limit"}}"#,
            #"{"timestamp":"2026-12-20T07:00:01.000Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":null}}"#,
            #"{"timestamp":"2026-12-20T07:0"#
        ].joined(separator: "\n")
        let quota = try XCTUnwrap(Parse.codexQuota(Data(log.utf8)))
        XCTAssertEqual(quota.windows, [Quota.Window(minutes: 10080, used: 23, resets: Date(timeIntervalSince1970: 1_798_300_800))])
        XCTAssertEqual(quota.plan, "plus")
        XCTAssertEqual(quota.asOf.timeIntervalSince1970, 1_797_748_200.5, accuracy: 0.001)
        XCTAssertNil(Parse.codexQuota(Data()))
        XCTAssertNil(Parse.codexQuota(Data(#"{"timestamp":"2026-12-20T07:00:01Z","type":"event_msg","payload":{"type":"token_count"}}"#.utf8)))
    }

    func testCodexLimitsWithTwoWindowsAndOlderShapes() throws {
        let both = line("2026-12-20T07:00:00Z", primary: #"{"used_percent":37.5,"window_minutes":300,"resets_in_seconds":3600}"#,
                        secondary: weekly(140))
        let quota = try XCTUnwrap(Parse.codexQuota(Data(both.utf8)))
        let written = Date(timeIntervalSince1970: 1_797_750_000)
        XCTAssertEqual(quota.asOf, written)
        XCTAssertEqual(quota.windows, [
            Quota.Window(minutes: 300, used: 37.5, resets: written.addingTimeInterval(3600)),
            // More than everything is still everything.
            Quota.Window(minutes: 10080, used: 100, resets: Date(timeIntervalSince1970: 1_798_300_800))
        ])
        // A window that does not say how long it is, or when it resets, is left out.
        let partial = line("2026-12-20T07:00:00Z", primary: #"{"used_percent":5}"#,
                           secondary: #"{"used_percent":6,"window_minutes":300}"#)
        XCTAssertNil(Parse.codexQuota(Data(partial.utf8)))
        // The line before it is then the last one that says anything.
        let earlier = line("2026-12-20T06:00:00Z", primary: weekly(9))
        XCTAssertEqual(Parse.codexQuota(Data((earlier + "\n" + partial).utf8))?.windows.first?.used, 9)
    }

    func testCodexOwnLimitWinsOverOthersInTheSameLog() throws {
        let own = line("2026-12-20T06:00:00Z", primary: weekly(11))
        let other = line("2026-12-20T07:00:00Z", primary: weekly(50), id: #""another_model""#)
        XCTAssertEqual(Parse.codexQuota(Data((own + "\n" + other).utf8))?.windows.first?.used, 11)
        XCTAssertEqual(Parse.codexQuota(Data(other.utf8))?.windows.first?.used, 50)
        let unnamed = line("2026-12-20T08:00:00Z", primary: weekly(12), id: "null")
        XCTAssertEqual(Parse.codexQuota(Data((own + "\n" + other + "\n" + unnamed).utf8))?.windows.first?.used, 12)
    }

    func testMonitorKeepsTheNewestLimitsOfAnySession() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let root = home.appendingPathComponent(".codex")
        let logs = root.appendingPathComponent("sessions/2026/12/20")
        try fm.createDirectory(at: logs, withIntermediateDirectories: true)
        let monitor = Monitor(home: home, start: Date())
        // No record at all is not an error.
        XCTAssertNil(monitor.quota(.codex))
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let desktop = logs.appendingPathComponent("desktop.jsonl"), terminal = logs.appendingPathComponent("terminal.jsonl")
        let stray = home.appendingPathComponent("elsewhere.jsonl")
        func run(_ sql: String) { XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql) }
        run("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE threads (id TEXT, rollout_path TEXT, archived INTEGER, source TEXT, originator TEXT, thread_source TEXT, updated_at INTEGER);
            INSERT INTO threads VALUES ('desktop','\(desktop.path)',0,'vscode','Codex Desktop','user',100);
            INSERT INTO threads VALUES ('terminal','\(terminal.path)',0,'cli','codex_cli_rs','user',300);
            INSERT INTO threads VALUES ('stray','\(stray.path)',0,'cli','codex_cli_rs','user',400);
            INSERT INTO threads VALUES ('gone','\(logs.path)/gone.jsonl',0,'cli','codex_cli_rs','user',500);
            """)
        try line("2026-12-20T07:00:00Z", primary: weekly(99)).write(to: stray, atomically: true, encoding: .utf8)
        XCTAssertNil(monitor.quota(.codex))
        try line("2026-12-20T05:00:00Z", primary: weekly(7)).write(to: desktop, atomically: true, encoding: .utf8)
        // The thread touched last is not the one with the newest figure.
        try line("2026-12-20T04:00:00Z", primary: weekly(3)).write(to: terminal, atomically: true, encoding: .utf8)
        XCTAssertEqual(monitor.quota(.codex)?.windows.first?.used, 7)
        XCTAssertEqual(monitor.quota(.codex)?.windows.first?.used, 7)
        // A session in a terminal draws on the same account.
        try (line("2026-12-20T04:00:00Z", primary: weekly(3)) + "\n" + line("2026-12-20T06:00:00Z", primary: weekly(8)))
            .write(to: terminal, atomically: true, encoding: .utf8)
        let newer = try XCTUnwrap(monitor.quota(.codex))
        XCTAssertEqual(newer.windows.first?.used, 8)
        XCTAssertEqual(newer.plan, "plus")
        // Limits can be reset early. The newest line is believed, not the highest.
        try line("2026-12-20T09:00:00.000Z", primary: weekly(0, resets: 1_798_400_000)).write(to: desktop, atomically: true, encoding: .utf8)
        XCTAssertEqual(monitor.quota(.codex)?.windows.first, Quota.Window(minutes: 10080, used: 0, resets: Date(timeIntervalSince1970: 1_798_400_000)))
        // A database that cannot be read keeps what was known.
        run("DROP TABLE threads")
        XCTAssertEqual(monitor.quota(.codex)?.windows.first?.used, 0)
        XCTAssertFalse(monitor.poll(.codex).available)
        for source in Source.allCases where source != .codex { XCTAssertNil(monitor.quota(source)) }
    }

    func testReadingLimitsDoesNotHideAFileFromTheSessionScan() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let root = home.appendingPathComponent(".codex")
        let log = root.appendingPathComponent("sessions/one.jsonl")
        try fm.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let start = Date().addingTimeInterval(-60)
        XCTAssertEqual(sqlite3_exec(db, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE threads (id TEXT, rollout_path TEXT, archived INTEGER, source TEXT, originator TEXT, thread_source TEXT, updated_at INTEGER);
            INSERT INTO threads VALUES ('one','\(log.path)',0,'vscode','Codex Desktop','user',\(Int(start.timeIntervalSince1970)));
            """, nil, nil, nil), SQLITE_OK)
        let monitor = Monitor(home: home, start: start)
        func write(_ lines: String...) throws { try lines.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8) }
        func time(_ seconds: Double) -> String { ISO8601DateFormatter().string(from: start.addingTimeInterval(seconds)) }
        let begun = #"{"timestamp":"\#(time(10))","type":"event_msg","payload":{"type":"task_started","turn_id":"A"}}"#
        let done = #"{"timestamp":"\#(time(30))","type":"event_msg","payload":{"type":"task_complete","turn_id":"A"}}"#
        try write(begun, line(time(20), primary: weekly(4)))
        // Limits first, then the session scan, on the same unchanged file.
        XCTAssertEqual(monitor.quota(.codex)?.windows.first?.used, 4)
        XCTAssertEqual(monitor.poll(.codex).activity, .processing)
        try write(begun, line(time(20), primary: weekly(4)), done, line(time(30), primary: weekly(5)))
        // And the other way round.
        XCTAssertEqual(monitor.poll(.codex).count, 1)
        XCTAssertEqual(monitor.quota(.codex)?.windows.first?.used, 5)
    }

    func testEveryClientSaysWhereItsLimitsStand() {
        for source in Source.allCases { XCTAssertFalse(source.adapter.quotaCoverage.isEmpty) }
    }

    func testOnlyClientsWhoseFilesShowATurnUnderWayMayBeQuitForResting() {
        XCTAssertEqual(Source.allCases.filter(\.adapter.showsWork), [.codex, .deepSeek, .antigravity])
        // A Claude session record never reads as a turn under way.
        let turn: Object = ["completedTurns": 2, "lastTurnEdgeAt": 1_797_800_000_000, "lastAssistantUuid": "x"]
        let phases: [Snapshot.Phase?] = [turn, turn.merging(["lastTurnCutShort": true]) { $1 },
                                         turn.merging(["interruptedAwaitingPerson": true]) { $1 }].map {
            Parse.claude(id: "s", object: $0, modified: Date(), start: .distantPast)?.phase
        }
        XCTAssertEqual(phases, [.finished, .stopped, .waiting])
    }

    func testSpansAreRoundedDown() {
        let spans: [(TimeInterval, String)] = [
            (0, "不到 1 分钟"), (59, "不到 1 分钟"), (60, "1 分钟"), (2159, "35 分钟"), (3600, "1 小时"),
            (7800, "2 小时 10 分"), (86399, "23 小时 59 分"), (86400, "1 天"), (277_140, "3 天 4 小时"), (-5, "不到 1 分钟")
        ]
        for (seconds, said) in spans { XCTAssertEqual(Wording.span(seconds), said) }
        let megabyte: UInt64 = 1_048_576
        let sizes: [(UInt64, String)] = [
            (0, "约 0 MB"), (820 * megabyte, "约 820 MB"), (999 * megabyte + 600_000, "约 1.0 GB"),
            (1433 * megabyte, "约 1.4 GB"), (12 * 1024 * megabyte, "约 12.0 GB")
        ]
        for (bytes, said) in sizes { XCTAssertEqual(Wording.memory(bytes), said) }
    }

    func testMomentsAreSaidRelativeToToday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
        }
        // A Sunday afternoon.
        let today = at(12, 20, 15, 30)
        func say(_ date: Date) -> String { Wording.moment(date, now: today, calendar: calendar) }
        XCTAssertEqual(say(at(12, 20, 9, 5)), "今天 09:05")
        XCTAssertEqual(say(at(12, 20, 23, 59)), "今天 23:59")
        XCTAssertEqual(say(at(12, 21, 0, 0)), "明天 00:00")
        XCTAssertEqual(say(at(12, 19, 22, 10)), "昨天 22:10")
        XCTAssertEqual(say(at(12, 22, 8, 0)), "周二 08:00")
        XCTAssertEqual(say(at(12, 26, 8, 0)), "周六 08:00")
        // A week on is the same weekday again, so it gets its date.
        XCTAssertEqual(say(at(12, 27, 8, 0)), "12月27日 08:00")
        XCTAssertEqual(say(at(12, 18, 8, 0)), "12月18日 08:00")
        XCTAssertEqual(Wording.time(at(12, 21, 0, 5), calendar: calendar), "00:05")
        let week = Quota.Window(minutes: 10080, used: 84.6, resets: at(12, 24, 8, 0))
        XCTAssertEqual(week.line(now: today, calendar: calendar), "周额度已用 85%，周四 08:00 重置")
        XCTAssertEqual(Advice.tight(app: "x", week).text("Codex", now: today, calendar: calendar), "Codex 周额度已用 85%，周四 08:00 重置")
        XCTAssertEqual(Advice.pace(app: "x", week, runsOut: at(12, 21, 18, 0)).text("Codex", now: today, calendar: calendar),
                       "照现在的速度，Codex 的周额度 明天 18:00 用完，周四 08:00 才重置")
        let five = Quota.Window(minutes: 300, used: 12.9, resets: at(12, 20, 18, 0))
        XCTAssertEqual(Advice.spare(app: "x", five).text("Codex", now: today, calendar: calendar),
                       "Codex 的5 小时额度 今天 18:00 重置，还有 87% 没用")
    }
}
