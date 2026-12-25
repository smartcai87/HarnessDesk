import XCTest
import CoreGraphics
import HarnessCore

final class BallPlacementTests: XCTestCase {
    let screen = CGRect(x: 0, y: 48, width: 1440, height: 820)

    func testStartsOnTheRightAndKeepsTheDiscInside() {
        let ball = BallPlacement().frame(in: screen)
        let disc = ball.insetBy(dx: BallPlacement.inset, dy: BallPlacement.inset)
        XCTAssertEqual(disc.maxX, screen.maxX - BallPlacement.margin)
        XCTAssertEqual(ball.size, BallPlacement.ball)
        XCTAssertTrue(screen.contains(disc))
    }

    func testDropSnapsToTheNearerSideAndRoundTrips() {
        let left = BallPlacement(dropped: CGRect(x: 300, y: 500, width: 56, height: 56), in: screen)
        XCTAssertEqual(left.edge, .left)
        let frame = left.frame(in: screen)
        XCTAssertEqual(frame.minX + BallPlacement.inset, screen.minX + BallPlacement.margin)
        XCTAssertEqual(frame.minY, 500)
        XCTAssertEqual(BallPlacement(dropped: frame, in: screen).frame(in: screen), frame)
        XCTAssertEqual(BallPlacement(dropped: CGRect(x: 900, y: 500, width: 56, height: 56), in: screen).edge, .right)
    }

    func testDropOutsideIsPulledBackIn() {
        for y in [CGFloat(-400), 5000] {
            let ball = BallPlacement(dropped: CGRect(x: 1700, y: y, width: 56, height: 56), in: screen).frame(in: screen)
            XCTAssertTrue(screen.contains(ball.insetBy(dx: BallPlacement.inset, dy: BallPlacement.inset)))
        }
    }

    func testKeepsRelativeHeightOnAnotherDisplay() {
        let placement = BallPlacement(edge: .left, lift: 0.5)
        let upper = CGRect(x: -1080, y: 900, width: 1080, height: 600)
        let ball = placement.frame(in: upper)
        XCTAssertEqual(ball.midY, upper.midY, accuracy: 1)
        XCTAssertEqual(ball.minX + BallPlacement.inset, upper.minX + BallPlacement.margin)
        XCTAssertEqual(BallPlacement(lift: 7).lift, 1)
        XCTAssertEqual(BallPlacement(lift: -2).lift, 0)
    }

    func testListOpensTowardTheMiddleLevelWithTheDisc() {
        let size = CGSize(width: BallPlacement.listWidth, height: 300)
        let right = BallPlacement(edge: .right, lift: 0.5).frame(in: screen)
        let list = BallPlacement.list(beside: right, size: size, in: screen)
        XCTAssertEqual(list.maxX + BallPlacement.gap, right.minX + BallPlacement.inset)
        XCTAssertEqual(list.maxY, right.maxY - BallPlacement.inset)
        XCTAssertEqual(list.size, size)
        let left = BallPlacement(edge: .left, lift: 0.5).frame(in: screen)
        XCTAssertEqual(BallPlacement.list(beside: left, size: size, in: screen).minX - BallPlacement.gap,
                       left.maxX - BallPlacement.inset)
    }

    func testListStaysOnTheDisplay() {
        let low = BallPlacement(edge: .right, lift: 0).frame(in: screen)
        let list = BallPlacement.list(beside: low, size: CGSize(width: BallPlacement.listWidth, height: 300), in: screen)
        XCTAssertEqual(list.minY, screen.minY + BallPlacement.margin)
        XCTAssertEqual(list.height, 300)
        let tall = BallPlacement.list(beside: low, size: CGSize(width: BallPlacement.listWidth, height: 4000), in: screen)
        XCTAssertEqual(tall.height, screen.height - 2 * BallPlacement.margin)
        XCTAssertTrue(screen.contains(tall))
    }

    func testNoteSitsLevelWithTheMiddleOfTheDisc() {
        let size = CGSize(width: 240, height: 34)
        let right = BallPlacement(edge: .right, lift: 0.5).frame(in: screen)
        let note = BallPlacement.note(beside: right, size: size, in: screen)
        XCTAssertEqual(note.maxX + BallPlacement.gap, right.minX + BallPlacement.inset)
        XCTAssertEqual(note.midY, right.midY, accuracy: 1)
        XCTAssertEqual(note.size, size)
        let left = BallPlacement(edge: .left, lift: 0.5).frame(in: screen)
        XCTAssertEqual(BallPlacement.note(beside: left, size: size, in: screen).minX - BallPlacement.gap,
                       left.maxX - BallPlacement.inset)
        // At the very top or bottom the note stays on the display.
        for lift in [CGFloat(0), 1] {
            let edge = BallPlacement(edge: .right, lift: lift).frame(in: screen)
            XCTAssertTrue(screen.contains(BallPlacement.note(beside: edge, size: CGSize(width: 240, height: 90), in: screen)))
        }
    }
}
