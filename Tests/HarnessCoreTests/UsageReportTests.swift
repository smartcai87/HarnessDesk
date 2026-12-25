import XCTest
@testable import HarnessCore

final class UsageReportTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_797_800_000)
    private let a = "app.a", b = "app.b"

    private func at(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }

    private func event(_ kind: UsageEvent.Kind, _ seconds: Double, _ app: String? = nil, _ session: String? = nil) -> UsageEvent {
        UsageEvent(kind, at: at(seconds), app: app, session: session)
    }

    private func report(_ events: [UsageEvent], from: Double = 0, to: Double = 1000, live: Bool = false) -> UsageReport {
        UsageReport(events, from: at(from), to: at(to), live: live)
    }

    /// One sitting: A in front, the displays sleep for a while, then B.
    private var sitting: [UsageEvent] {
        [event(.recordingStarted, 0), event(.appOpened, 0, a), event(.focus, 0, a),
         event(.screenOff, 100), event(.screenOn, 400),
         event(.focus, 500), event(.appOpened, 550, b), event(.focus, 600, b),
         event(.recordingStopped, 1000)]
    }

    func testFrontTimeCountsOnlyWithTheDisplaysOn() {
        let result = report(sitting)
        XCTAssertEqual(result.apps[a]?.front, 200)
        XCTAssertEqual(result.apps[a]?.open, 1000)
        XCTAssertEqual(result.apps[b]?.front, 400)
        XCTAssertEqual(result.apps[b]?.open, 450)
        XCTAssertEqual(result.covered, 1000)
        XCTAssertEqual(Set(result.apps.keys), [a, b])
    }

    func testOnlyThePeriodIsCountedButEarlierLinesSayWhatWasOpen() {
        // The history is still being kept when the period ends.
        let result = report(sitting, from: 300, to: 800, live: true)
        // In front from the start, but the period begins in the dark.
        XCTAssertEqual(result.apps[a]?.front, 100)
        XCTAssertEqual(result.apps[a]?.open, 500)
        XCTAssertEqual(result.apps[b]?.front, 200)
        XCTAssertEqual(result.apps[b]?.open, 250)
        XCTAssertEqual(result.covered, 500)
    }

    func testTurnsAndTheResultsLeftWaiting() {
        let result = report([
            event(.recordingStarted, 0), event(.appOpened, 0, a), event(.appOpened, 0, b), event(.focus, 0, b),
            event(.turnStarted, 10, a, "one"), event(.turnEnded, 70, a, "one"),
            // Under way before the history began: it is counted, its length is not known.
            event(.turnEnded, 80, a, "two"),
            event(.turnStarted, 85, a, "three"), event(.turnStopped, 90, a, "three"),
            event(.focus, 100, a),
            // Seen as it arrives.
            event(.turnStarted, 110, a, "one"), event(.turnEnded, 150, a, "one"),
            // The displays are off, so this one waits until they are back.
            event(.screenOff, 200), event(.turnEnded, 220, a, "four"), event(.screenOn, 300),
            event(.focus, 400, b),
            event(.turnEnded, 500, a, "five"), event(.read, 560, a),
            // Never looked at before the history stops.
            event(.turnEnded, 600, a, "six"),
            event(.recordingStopped, 700)
        ])
        let app = try! XCTUnwrap(result.apps[a])
        XCTAssertEqual(app.turns, 6)
        XCTAssertEqual(app.stopped, 1)
        XCTAssertEqual(app.working, 60 + 5 + 40)
        XCTAssertEqual(app.seen, 4)
        XCTAssertEqual(app.unseen, 30 + 20 + 80 + 60)
        XCTAssertEqual(app.averageUnseen, 47.5)
        XCTAssertEqual(app.front, 100 + 100)
        XCTAssertNil(result.apps[b]?.averageUnseen)
        XCTAssertNil(result.apps[b]?.averageWait)
    }

    func testWhatWasDoneWithoutTheUserIsCountedApart() {
        let result = report([
            event(.recordingStarted, 0), event(.appOpened, 0, a), event(.appOpened, 0, b), event(.focus, 0, b),
            // Three results come in behind the user's back.
            event(.turnEnded, 100, a, "one"), event(.turnEnded, 110, a, "two"), event(.turnEnded, 120, a, "three"),
            // One is filed because its client called it finished: it was never looked at.
            event(.settled, 125, a, "two"),
            // One is put away by hand from the list.
            event(.read, 200, a, "one"),
            // The last is seen when the app comes to the front.
            event(.focus, 400, a),
            // Rules answered two requests here and one in the other app, so nobody was asked.
            event(.allowed, 410, a), event(.allowed, 420, a), event(.allowed, 430, b),
            // With no session named, the newest waiting result is the one filed.
            event(.focus, 500, b), event(.turnEnded, 510, a, "four"), event(.turnEnded, 520, a, "five"), event(.settled, 530, a),
            event(.focus, 600, a),
            event(.recordingStopped, 1000)
        ])
        let app = try! XCTUnwrap(result.apps[a])
        XCTAssertEqual(app.turns, 5)
        XCTAssertEqual(app.settled, 2)
        XCTAssertEqual(app.allowed, 2)
        XCTAssertEqual(result.apps[b]?.allowed, 1)
        // "one" waited 100 s, "three" 280 s and "four" 90 s. The filed ones are in neither sum.
        XCTAssertEqual(app.seen, 3)
        XCTAssertEqual(app.unseen, 100 + 280 + 90)
        XCTAssertEqual(app.asks, 0)
        XCTAssertEqual(["ask.auto", "result.auto"].compactMap(UsageEvent.Kind.init(rawValue:)), [.allowed, .settled])
        // Putting away a session that has nothing waiting is no result looked at. The filing itself still counts.
        let none = report([event(.recordingStarted, 0), event(.appOpened, 0, a), event(.turnEnded, 10, a, "one"),
                           event(.read, 20, a, "other"), event(.settled, 30, a, "other"), event(.recordingStopped, 100)])
        XCTAssertEqual(none.apps[a]?.seen, 0)
        XCTAssertEqual(none.apps[a]?.settled, 1)
    }

    func testRequestsWaitFromTheFirstQuestionToTheAnswer() {
        let result = report([
            event(.recordingStarted, 0),
            event(.approvalAsked, 10, a, "one"), event(.questionAsked, 15, a, "one"), event(.answered, 40, a, "one"),
            event(.questionAsked, 50, a, "two"),
            // An answer to something that was never seen being asked.
            event(.answered, 60, a, "three"),
            event(.approvalAsked, 70, b, "four"), event(.answered, 170, b, "four"),
            event(.recordingStopped, 200)
        ])
        XCTAssertEqual(result.apps[a]?.asks, 3)
        XCTAssertEqual(result.apps[a]?.answered, 1)
        XCTAssertEqual(result.apps[a]?.waited, 30)
        XCTAssertEqual(result.apps[a]?.averageWait, 30)
        XCTAssertEqual(result.apps[b]?.averageWait, 100)
    }

    func testARunThatNeverSaidGoodbyeEndsAtItsLastLine() {
        let crashed = [event(.recordingStarted, 0), event(.appOpened, 0, a), event(.focus, 0, a), event(.switched, 50, a),
                       event(.recordingStarted, 500), event(.appOpened, 500, a), event(.focus, 520, a)]
        let live = report(crashed, live: true)
        XCTAssertEqual(live.covered, 50 + 500)
        XCTAssertEqual(live.apps[a]?.front, 50 + 480)
        XCTAssertEqual(live.apps[a]?.open, 50 + 500)
        // With the history off by now, the second run also ends where its lines end.
        let off = report(crashed, live: false)
        XCTAssertEqual(off.covered, 50 + 20)
        XCTAssertEqual(off.apps[a]?.front, 50)
        XCTAssertEqual(off.apps[a]?.open, 50 + 20)
    }

    func testCountsBelongToThePeriod() {
        let result = report([
            event(.recordingStarted, 0), event(.switched, 10, a), event(.dispatched, 20, a), event(.retired, 30, a),
            event(.turnEnded, 40, a, "old"), event(.approvalAsked, 50, a, "old"),
            event(.switched, 110, a), event(.switched, 120, a), event(.dispatched, 130, a), event(.retired, 140, a),
            event(.switched, 150, b), event(.answered, 160, a, "old"), event(.read, 170, a),
            event(.recordingStopped, 200)
        ], from: 100, to: 200)
        XCTAssertEqual(result.apps[a]?.switches, 2)
        XCTAssertEqual(result.apps[a]?.dispatches, 1)
        XCTAssertEqual(result.apps[a]?.retired, 1)
        XCTAssertEqual(result.apps[a]?.turns, 0)
        XCTAssertEqual(result.apps[a]?.asks, 0)
        // Asked before the period, answered in it: the whole wait is the user's.
        XCTAssertEqual(result.apps[a]?.answered, 1)
        XCTAssertEqual(result.apps[a]?.waited, 110)
        XCTAssertEqual(result.apps[a]?.seen, 1)
        XCTAssertEqual(result.apps[a]?.unseen, 130)
        XCTAssertEqual(result.apps[b]?.switches, 1)
        XCTAssertEqual(result.covered, 100)
    }

    func testATaskGivenToAnotherAppIsPutDownToTheOneTheBrainHadPicked() {
        let c = "app.c"
        func handed(_ seconds: Double, to app: String, proposed: String?) -> UsageEvent {
            UsageEvent(.dispatched, at: at(seconds), app: app, proposed: proposed)
        }
        let result = report([
            event(.recordingStarted, 0), handed(50, to: b, proposed: a),
            handed(120, to: b, proposed: a), handed(140, to: c, proposed: a), handed(160, to: b, proposed: a),
            // Taken up as proposed, and never proposed at all.
            handed(180, to: b, proposed: b), handed(190, to: b, proposed: nil),
            event(.recordingStopped, 200)
        ], from: 100, to: 200)
        XCTAssertEqual(result.apps[a]?.moved, [b: 2, c: 1])
        XCTAssertEqual(result.apps[a]?.dispatches, 0)
        XCTAssertEqual(result.apps[b]?.moved, [:])
        XCTAssertEqual(result.apps[b]?.dispatches, 4)
        XCTAssertEqual(result.apps[c]?.dispatches, 1)
    }

    func testLeavingTheListOrQuittingEndsWhatIsKnown() {
        let result = report([
            event(.recordingStarted, 0), event(.appOpened, 0, a), event(.appOpened, 0, b), event(.focus, 0, a),
            event(.turnEnded, 20, b, "one"),
            event(.appQuit, 100, a),
            event(.appRemoved, 200, b), event(.focus, 300, b),
            event(.recordingStopped, 400)
        ])
        XCTAssertEqual(result.apps[a]?.front, 100)
        XCTAssertEqual(result.apps[a]?.open, 100)
        XCTAssertEqual(result.apps[b]?.open, 200)
        // The result went with the app. Coming to the front later looks at nothing.
        XCTAssertEqual(result.apps[b]?.seen, 0)
        XCTAssertEqual(result.apps[b]?.front, 100)
    }

    func testFindingsNeedMoreThanOneOccurrence() {
        let hour = 3600.0
        var events = [event(.recordingStarted, 0), event(.appOpened, 0, a), event(.appOpened, 0, b), event(.focus, 0, a)]
        // Two requests in A wait ten and twenty minutes. One in B waits an hour.
        events += [event(.approvalAsked, 100, a, "one"), event(.answered, 700, a, "one"),
                   event(.questionAsked, 800, a, "two"), event(.answered, 2000, a, "two"),
                   event(.approvalAsked, 100, b, "three"), event(.answered, 3700, b, "three")]
            .sorted { $0.at < $1.at }
        // B is looked at once after two results came in, half an hour and a quarter of an hour late.
        events += [event(.turnEnded, 4000, b, "four"), event(.turnEnded, 4900, b, "five"), event(.read, 5800, b)]
        events += [event(.focus, 2 * hour, b), event(.focus, 2 * hour + 60, a), event(.recordingStopped, 10 * hour)]
        let result = report(events, to: 10 * hour)
        XCTAssertEqual(result.findings, [
            .most(app: a, front: 10 * hour - 60),
            .waited(app: a, count: 2, average: 900),
            .unseen(app: b, count: 2, average: 1350),
            .parked(app: b, open: 10 * hour, front: 60)
        ])
        // Nothing stands out in a short, even sitting.
        XCTAssertEqual(report(sitting).findings, [])
        XCTAssertEqual(report([], live: true).findings, [])
        // In front for more than a twentieth of the time it was open is not parked.
        let used = report([event(.recordingStarted, 0), event(.appOpened, 0, a), event(.focus, 0, a),
                           event(.focus, hour), event(.recordingStopped, 10 * hour)], to: 10 * hour)
        XCTAssertEqual(used.findings, [.most(app: a, front: hour)])
    }

    func testHistoryWithNoStartInViewBeginsAtItsFirstLine() {
        let result = report([event(.focus, 20, a), event(.focus, 60)], to: 100, live: true)
        XCTAssertEqual(result.apps[a]?.front, 40)
        XCTAssertEqual(result.covered, 80)
        let none = report([], live: true)
        XCTAssertEqual(none.covered, 0)
        XCTAssertTrue(none.apps.isEmpty)
        // Lines after the period are not looked at.
        XCTAssertEqual(report([event(.recordingStarted, 0), event(.switched, 2000, a)], live: true).apps[a], nil)
    }
}
