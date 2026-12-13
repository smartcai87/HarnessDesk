import XCTest
import HarnessCore

final class SidebarDragTests: XCTestCase {
    let items = ["ChatGPT", "Antigravity", "DeepSeek", "Claude", "Orbit", "magpie"]

    func testDropAtEndAndPreview() {
        let drag = SidebarDrag(source: 1, count: items.count, distance: 900)
        XCTAssertEqual(drag.destination, 5)
        XCTAssertEqual(items.indices.map { drag.offset(for: $0) }, [0, 240, -60, -60, -60, -60])
        XCTAssertEqual(drag.applying(to: items), ["ChatGPT","DeepSeek","Claude","Orbit","magpie","Antigravity"])
    }

    func testMoveLastToFirstAndBack() {
        let up = SidebarDrag(source: 5, count: items.count, distance: -900)
        let down = SidebarDrag(source: 0, count: items.count, distance: 300)
        XCTAssertEqual(up.destination, 0)
        XCTAssertEqual(up.applying(to: items).first, items.last)
        XCTAssertEqual(down.applying(to: up.applying(to: items)), items)
    }

    func testCrossingMidpointAndReversing() {
        let near = SidebarDrag(source: 3, count: items.count, distance: -29)
        XCTAssertEqual(near.applying(to: items), items)
        let up = SidebarDrag(source: 3, count: items.count, distance: -31)
        XCTAssertEqual(up.destination, 2)
        XCTAssertEqual(up.offset(for: 2), 60)
        XCTAssertEqual(up.offset(for: 4), 0)
        XCTAssertEqual(up.applying(to: items), ["ChatGPT","Antigravity","Claude","DeepSeek","Orbit","magpie"])
        let down = SidebarDrag(source: 3, count: items.count, distance: 31)
        XCTAssertEqual(down.destination, 4)
        XCTAssertEqual(down.applying(to: items), ["ChatGPT","Antigravity","DeepSeek","Orbit","Claude","magpie"])
    }

    func testNoMotionAndShortLists() {
        XCTAssertEqual(SidebarDrag(source: 0, count: 1, distance: 100).applying(to: [1]), [1])
        XCTAssertEqual(SidebarDrag(source: 0, count: 0, distance: 100).applying(to: [Int]()), [])
        XCTAssertEqual(SidebarDrag(source: 2, count: items.count, distance: 0).applying(to: items), items)
    }
}
