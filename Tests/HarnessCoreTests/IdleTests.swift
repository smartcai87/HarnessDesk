import XCTest
@testable import HarnessCore

final class IdleTests: XCTestCase {
    func testQuietTimeGrowsOnlyWhileWatchedAndResting() {
        var clock = IdleClock()
        let start = Date(timeIntervalSince1970: 1_797_800_000)
        let gap = IdleClock.gap
        // The count begins with the first look that finds the app resting.
        clock.look(at: start, ["a": .resting, "b": .busy])
        XCTAssertEqual(clock.quiet("a"), 0)
        clock.look(at: start + 2.5, ["a": .resting, "b": .busy])
        clock.look(at: start + 5, ["a": .resting, "b": .resting])
        XCTAssertEqual(clock.quiet("a"), 5)
        XCTAssertEqual(clock.quiet("b"), 0)
        // The Mac slept for eight hours. Nobody was kept waiting by these apps.
        let woke = start + 5 + 8 * 3600
        clock.look(at: woke, ["a": .resting, "b": .resting])
        XCTAssertEqual(clock.quiet("a"), 5 + gap)
        XCTAssertEqual(clock.quiet("b"), gap)
        // Use starts the count again.
        clock.look(at: woke + 2.5, ["a": .busy, "b": .resting])
        XCTAssertEqual(clock.quiet("a"), 0)
        XCTAssertEqual(clock.quiet("b"), gap + 2.5)
        clock.look(at: woke + 5, ["a": .resting, "b": .resting])
        XCTAssertEqual(clock.quiet("a"), 0)
        clock.look(at: woke + 7.5, ["a": .resting])
        XCTAssertEqual(clock.quiet("a"), 2.5)
        // An app that was quit starts from nothing when it is opened again.
        XCTAssertEqual(clock.quiet("b"), 0)
        clock.look(at: woke + 10, ["a": .resting, "b": .resting])
        XCTAssertEqual(clock.quiet("b"), 0)
        XCTAssertEqual(clock.quiet("a"), 5)
        // A clock set back adds nothing and takes nothing away.
        clock.look(at: woke, ["a": .resting, "b": .resting])
        XCTAssertEqual(clock.quiet("a"), 5)
        XCTAssertEqual(clock.quiet("b"), 0)
        clock.reset("a")
        XCTAssertEqual(clock.quiet("a"), 0)
        clock.reset("never seen")
        XCTAssertEqual(clock.quiet("never seen"), 0)
        clock.look(at: woke + 2.5, ["a": .resting, "b": .resting])
        XCTAssertEqual(clock.quiet("a"), 2.5)
        XCTAssertEqual(clock.quiet("b"), 2.5)
    }

    func testStateThatCannotBeReadNeitherAddsNorStartsAgain() {
        var clock = IdleClock()
        let start = Date(timeIntervalSince1970: 1_797_800_000)
        clock.look(at: start, ["a": .resting, "b": .unknown])
        clock.look(at: start + 10, ["a": .resting, "b": .unknown])
        // An app first seen with its state unknown has no count to keep.
        XCTAssertEqual(clock.quiet("b"), 0)
        // One failed read does not throw hours of rest away.
        clock.look(at: start + 20, ["a": .unknown, "b": .resting])
        XCTAssertEqual(clock.quiet("a"), 10)
        clock.look(at: start + 30, ["a": .unknown, "b": .resting])
        XCTAssertEqual(clock.quiet("a"), 10)
        XCTAssertEqual(clock.quiet("b"), 10)
        clock.look(at: start + 40, ["a": .resting, "b": .resting])
        XCTAssertEqual(clock.quiet("a"), 20)
        // Work seen after the gap still starts the count again.
        clock.look(at: start + 50, ["a": .unknown, "b": .resting])
        clock.look(at: start + 60, ["a": .busy, "b": .resting])
        clock.look(at: start + 70, ["a": .unknown, "b": .resting])
        XCTAssertEqual(clock.quiet("a"), 0)
        clock.look(at: start + 80, ["a": .resting, "b": .resting])
        clock.look(at: start + 90, ["a": .resting, "b": .resting])
        XCTAssertEqual(clock.quiet("a"), 10)
    }

    func testAnAppRestsOnlyWhenNothingOfItsOwnIsSeenGoingOn() {
        var quiet = Report()
        quiet.available = true
        func state(_ change: (inout Report) -> Void) -> IdleClock.State {
            var report = quiet
            change(&report)
            return IdleClock.state(inFront: false, opening: false, watched: true, report: report)
        }
        XCTAssertEqual(state { _ in }, .resting)
        XCTAssertEqual(state { $0.active = 1 }, .busy)
        XCTAssertEqual(state { $0.approvals = 1 }, .busy)
        XCTAssertEqual(state { $0.waiting = 1 }, .busy)
        // A result nobody has read is unfinished business.
        XCTAssertEqual(state { $0.count = 1 }, .busy)
        // State that cannot be read is not taken for rest.
        XCTAssertEqual(state { $0.available = false }, .unknown)
        XCTAssertEqual(IdleClock.state(inFront: false, opening: false, watched: true, report: nil), .unknown)
        XCTAssertEqual(IdleClock.state(inFront: true, opening: false, watched: true, report: quiet), .busy)
        XCTAssertEqual(IdleClock.state(inFront: false, opening: true, watched: true, report: quiet), .busy)
        XCTAssertEqual(IdleClock.state(inFront: true, opening: false, watched: true, report: nil), .busy)
        // An app Harness Desk cannot look into rests whenever it is not in front.
        XCTAssertEqual(IdleClock.state(inFront: false, opening: false, watched: false, report: nil), .resting)
        XCTAssertEqual(IdleClock.state(inFront: true, opening: false, watched: false, report: nil), .busy)
    }
}
