import XCTest
import CoreGraphics
import HarnessCore

/// The guide next to System Settings, followed from the moment that page is asked for.
final class GuideCourseTests: XCTestCase {
    private let list = CGRect(x: 660, y: 150, width: 740, height: 620)
    private let apps = CGRect(x: 800, y: 296, width: 460, height: 327), files = CGRect(x: 400, y: 420, width: 880, height: 448)

    func testItWaitsForSystemSettings() {
        for way in [GuideCourse.Way.drop, .choose] {
            var course = GuideCourse(way)
            XCTAssertEqual(course.next(after: 0, settings: .gone, windows: [], trusted: false), .away)
            XCTAssertEqual(course.next(after: 1, settings: .front, windows: [], trusted: false), .away)
            XCTAssertEqual(course.next(after: 2, settings: .front, windows: [], trusted: false), .at(nil), "its window cannot be found")
            XCTAssertEqual(course.next(after: 3, settings: .front, windows: [list], trusted: false), .at(list))
            var never = GuideCourse(way)
            XCTAssertEqual(never.next(after: 9, settings: .behind, windows: [], trusted: false), .away)
            XCTAssertEqual(never.next(after: 11, settings: .behind, windows: [], trusted: false), .over)
        }
    }

    /// The windows are those of macOS 27.3, as large and where they come up: in the middle of the one with the list, what an app is to
    /// control, then which apps, and on that the prompt for the fingerprint, of about that size. The one to choose files in is in the
    /// middle of the screen, and wider than the list.
    func testTheCardHidesNothingThatHasToBePressed() {
        for (width, height) in [(1024.0, 665.0), (1280, 800), (1440, 900), (1512, 982), (1728, 1117), (2560, 1440)] {
            let screen = CGRect(x: 0, y: 70, width: width, height: height - 103)
            let files = CGRect(x: width / 2 - 440, y: screen.maxY - (screen.height - 448) / 4 - 448, width: 880, height: 448)
            var hidden = Set<String>()
            for x in stride(from: 0, through: width - 740, by: 20) { for y in stride(from: screen.minY, through: screen.maxY - 490, by: 20) {
                let list = CGRect(x: x, y: y, width: 740, height: 490)
                let what = CGRect(x: list.midX - 270, y: list.midY - 151, width: 540, height: 302)
                let which = CGRect(x: list.midX - 230, y: list.midY - 163, width: 460, height: 327)
                func part(_ window: CGRect, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
                    CGRect(x: window.minX + x, y: window.minY + y, width: width, height: height)
                }
                let prompt = CGRect(x: list.midX - 130, y: list.midY - 125, width: 260, height: 250)
                let cases: [([CGRect], [String: CGRect])] = [
                    ([list], ["+": part(list, 252, 20, 24, 24)]),
                    ([what, list], ["both ways to go on": part(what, 0, 0, 540, 50)]),
                    ([which, list], ["the + for the apps": part(which, 20, 161, 24, 24), "done": part(which, 0, 0, 460, 50)]),
                    ([files, which, list], ["names": part(files, 0, 64, 393, 320), "add": part(files, 0, 0, 880, 64), "search": part(files, 667, 403, 194, 26)]),
                    ([prompt, which, list], ["fingerprint": prompt]),
                ]
                for (windows, needed) in cases { for tall in [193.0, 255] {
                    var course = GuideCourse(.choose)
                    guard case .at(let window?) = course.next(after: 30, settings: .front, windows: windows, trusted: false) else { return XCTFail() }
                    let card = GuidePlacement.frame(CGSize(width: 360, height: tall), under: window, beside: true, on: screen)
                    if !screen.contains(card) { hidden.insert("the card itself") }
                    for (name, place) in needed where card.intersects(place) { hidden.insert(name) }
                    // With room for it on one side, it lies over nothing of that window.
                    if width >= window.width + 2 * (8 + 360 + 8), card.intersects(window) { hidden.insert("part of the window") }
                } }
            } }
            XCTAssertEqual(hidden, [], "\(width)")
        }
    }

    /// Another app can be in front for a while, and the window can be minimized.
    func testItComesBack() {
        for way in [GuideCourse.Way.drop, .choose] {
            var course = GuideCourse(way)
            _ = course.next(after: 1, settings: .front, windows: [list], trusted: false)
            for settings in [GuideCourse.Settings.behind, .front, .behind] {
                XCTAssertEqual(course.next(after: 200, settings: settings, windows: [], trusted: false), .away)
                XCTAssertEqual(course.next(after: 210, settings: .front, windows: [list], trusted: false), .at(list))
            }
            var closed = course
            XCTAssertEqual(closed.next(after: 220, settings: .gone, windows: [], trusted: false), .over)
            XCTAssertEqual(course.next(after: 600, settings: .front, windows: [list], trusted: false), .over, "it does not stay for ever")
        }
    }

    /// The first app that is allowed makes Harness Desk a trusted one. There are others to add, and the button that keeps them is still to be pressed.
    func testItStaysUntilEveryAppIsAdded() {
        var course = GuideCourse(.choose)
        _ = course.next(after: 1, settings: .front, windows: [list], trusted: false)
        XCTAssertEqual(course.next(after: 40, settings: .front, windows: [apps, list], trusted: true), .at(apps))
        XCTAssertEqual(course.next(after: 45, settings: .front, windows: [files, apps, list], trusted: true), .at(files))
        XCTAssertEqual(course.next(after: 50, settings: .behind, windows: [], trusted: true), .away)
        XCTAssertEqual(course.next(after: 60, settings: .front, windows: [list], trusted: true), .over)
    }

    func testOneSwitchIsAllThereWasToIt() {
        for settings in [GuideCourse.Settings.front, .behind] {
            var course = GuideCourse(.drop)
            _ = course.next(after: 1, settings: .front, windows: [list], trusted: false)
            XCTAssertEqual(course.next(after: 8, settings: settings, windows: [list], trusted: true), .over)
        }
    }
}
