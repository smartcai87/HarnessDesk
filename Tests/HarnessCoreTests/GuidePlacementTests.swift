import XCTest
import CoreGraphics
import HarnessCore

final class GuidePlacementTests: XCTestCase {
    let screen = CGRect(x: 0, y: 48, width: 1440, height: 820)
    let bar = CGSize(width: 344, height: 68), card = CGSize(width: 360, height: 240)

    func testCenteredWithGapAndTracksMovement() {
        let settings = CGRect(x: 310, y: 202, width: 820, height: 610)
        let place = GuidePlacement.frame(bar, under: settings, on: screen)
        XCTAssertEqual(place.size, bar)
        XCTAssertEqual(place.midX, settings.midX)
        XCTAssertEqual(place.maxY + 8, settings.minY)
        let moved = GuidePlacement.frame(bar, under: settings.offsetBy(dx: 75, dy: -60), on: screen)
        XCTAssertEqual(moved, place.offsetBy(dx: 75, dy: -60))
    }

    func testKeepsBottomControlsAndDockFree() {
        let place = GuidePlacement.frame(bar, under: screen, on: screen)
        XCTAssertGreaterThanOrEqual(place.minY, screen.minY + 48)
        XCTAssertTrue(screen.contains(place))
    }

    func testHandlesLeftAndUpperDisplays() {
        let quartz = CGRect(x: -1080, y: -650, width: 780, height: 590)
        let settings = GuidePlacement.appKitFrame(quartz, primaryTop: 900)
        XCTAssertEqual(settings.minY, 960)
        XCTAssertEqual(settings.minX, -1080)
        let upper = CGRect(x: -1440, y: 900, width: 1440, height: 810)
        let place = GuidePlacement.frame(bar, under: settings, on: upper)
        XCTAssertTrue(upper.contains(place))
        XCTAssertEqual(place.midX, settings.midX)
    }

    func testClampsToVisibleAreaAndHasFallback() {
        for x in [-600.0, 1200.0] {
            let place = GuidePlacement.frame(bar, under: CGRect(x: x, y: 80, width: 720, height: 580), on: screen)
            XCTAssertTrue(screen.insetBy(dx: 8, dy: 8).contains(place))
        }
        let fallback = GuidePlacement.frame(bar, under: nil, on: screen)
        XCTAssertEqual(fallback.midX, screen.midX)
        XCTAssertTrue(screen.contains(fallback))
    }

    /// The card with the steps is too tall to lie across the window. Where there is no room below, it stands next to it, higher than the buttons.
    func testTheCardStandsNextToTheWindow() {
        let right = CGRect(x: 600, y: 60, width: 740, height: 780), left = CGRect(x: 40, y: 60, width: 740, height: 780)
        XCTAssertEqual(GuidePlacement.frame(card, under: right, beside: true, on: screen), CGRect(x: 600 - 8 - 360, y: 60 + 72, width: 360, height: 240))
        XCTAssertEqual(GuidePlacement.frame(card, under: left, beside: true, on: screen), CGRect(x: 780 + 8, y: 60 + 72, width: 360, height: 240))
        let high = CGRect(x: 350, y: 320, width: 740, height: 500)
        XCTAssertEqual(GuidePlacement.frame(card, under: high, beside: true, on: screen).maxY + 8, high.minY)
    }
}
