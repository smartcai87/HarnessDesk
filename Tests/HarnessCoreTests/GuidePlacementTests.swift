import XCTest
import CoreGraphics
import HarnessCore

final class GuidePlacementTests: XCTestCase {
    let screen = CGRect(x: 0, y: 48, width: 1440, height: 820)

    func testCenteredWithGapAndTracksMovement() {
        let settings = CGRect(x: 310, y: 202, width: 820, height: 610)
        let bar = GuidePlacement.frame(under: settings, on: screen)
        XCTAssertEqual(bar.midX, settings.midX)
        XCTAssertEqual(bar.maxY + 8, settings.minY)
        let moved = GuidePlacement.frame(under: settings.offsetBy(dx: 75, dy: -60), on: screen)
        XCTAssertEqual(moved, bar.offsetBy(dx: 75, dy: -60))
    }

    func testKeepsBottomControlsAndDockFree() {
        let bar = GuidePlacement.frame(under: screen, on: screen)
        XCTAssertGreaterThanOrEqual(bar.minY, screen.minY + 48)
        XCTAssertTrue(screen.contains(bar))
    }

    func testHandlesLeftAndUpperDisplays() {
        let quartz = CGRect(x: -1080, y: -650, width: 780, height: 590)
        let settings = GuidePlacement.appKitFrame(quartz, primaryTop: 900)
        XCTAssertEqual(settings.minY, 960)
        XCTAssertEqual(settings.minX, -1080)
        let upper = CGRect(x: -1440, y: 900, width: 1440, height: 810)
        let bar = GuidePlacement.frame(under: settings, on: upper)
        XCTAssertTrue(upper.contains(bar))
        XCTAssertEqual(bar.midX, settings.midX)
    }

    func testClampsToVisibleAreaAndHasFallback() {
        for x in [-600.0, 1200.0] {
            let frame = GuidePlacement.frame(under: CGRect(x: x, y: 80, width: 720, height: 580), on: screen)
            XCTAssertTrue(screen.insetBy(dx: 8, dy: 8).contains(frame))
        }
        let fallback = GuidePlacement.frame(under: nil, on: screen)
        XCTAssertEqual(fallback.midX, screen.midX)
        XCTAssertTrue(screen.contains(fallback))
    }
}
