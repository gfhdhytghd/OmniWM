// SPDX-License-Identifier: GPL-2.0-only
import AppKit
@testable import OmniWM
import XCTest

final class HyprVMenuStripTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    private let left = CGRect(x: 0, y: 924, width: 645.5, height: 32)

    func testCompactSelectionRemainsCircularThrough99() throws {
        let area = try XCTUnwrap(HyprVStripLayout.area(
            screen: screen, visible: CGRect(x: 0, y: 0, width: 1470, height: 923), left: left
        ))
        XCTAssertEqual(area.minX, 44)
        XCTAssertLessThanOrEqual(area.maxX, left.maxX)
        XCTAssertEqual(area.height, 33)
        let layout = HyprVStripLayout(area: area, count: 11, expanded: false)
        XCTAssertEqual(layout.step, 28)
        for number in 1 ... 99 {
            let index = number % 10
            let marker = layout.highlight(index, digits: String(number).count)
            XCTAssertEqual(marker.width, marker.height)
            XCTAssertEqual(marker.width, 23)
            XCTAssertTrue(layout.cell(index).contains(marker))
        }
        let wide = layout.highlight(10, digits: 3)
        XCTAssertGreaterThan(wide.width, wide.height)
        XCTAssertLessThan(wide.maxX, layout.dots.minX)
    }

    func testOpticalBalanceOnlyMovesAsymmetricPairsWithOne() {
        XCTAssertEqual(HyprVStripLayout.opticalOffset("10"), -0.5)
        XCTAssertEqual(HyprVStripLayout.opticalOffset("21"), 0.5)
        for label in ["1", "11", "88", "99", "100"] {
            XCTAssertEqual(HyprVStripLayout.opticalOffset(label), 0)
        }
    }

    func testNativeMenusExposedWithoutDotsRetriggeringAtSamePoint() {
        let area = CGRect(x: 44, y: 923, width: 601, height: 33)
        let closed = HyprVStripLayout(area: area, count: 11, expanded: false)
        let open = HyprVStripLayout(area: area, count: 11, expanded: true)
        XCTAssertTrue(area.contains(open.frame))
        XCTAssertLessThan(open.dots.maxX, closed.dots.minX)
        let title = HyprVMenuTitle(name: "File", left: 170, width: 42)
        XCTAssertTrue(open.fits([title]))
        XCTAssertEqual(title.rect(in: area).minX + area.minX, 224)
        XCTAssertGreaterThan(title.rect(in: area).minX, open.dots.maxX)
        XCTAssertFalse(open.fits([]))
        XCTAssertFalse(open.fits([HyprVMenuTitle(name: "Help", left: 565, width: 60)]))
        XCTAssertTrue(CGRect(origin: .zero, size: open.frame.size).contains(open.dots))
    }

    func testHiddenMenuBarAndNarrowDisplaysAreLeftAlone() {
        XCTAssertNil(HyprVStripLayout.area(screen: screen, visible: screen, left: left))
        XCTAssertNil(HyprVStripLayout.area(
            screen: screen, visible: screen.insetBy(dx: 0, dy: 24),
            left: CGRect(x: 0, y: 932, width: 310, height: 24)
        ))
    }
}
