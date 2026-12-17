// SPDX-License-Identifier: GPL-2.0-only
import CoreGraphics
@testable import OmniWM
import XCTest

final class HyprVFloatingOrderTests: XCTestCase {
    func testFocusedHubCanValidateTheCoveredFloatWithoutBeingRaised() {
        let ordered = [10, 20, 11, 21].map { window(UInt32($0)) }
        let moves = HyprVFloatingOrder.plan(ordered: ordered, tiles: [20, 21], floats: [10, 11])
        XCTAssertEqual(moves, [.init(window: 11, tile: 20)])
        let owners = HyprVFloatingOrder.focusOwners(
            for: moves, groups: [([20, 21], [10, 11]), ([30], [31])]
        )
        XCTAssertEqual(owners, [10, 11, 20, 21])
    }

    func testRestacksOnlyFloatsBehindTilesEvenWhenAnUnmanagedPanelIsInFront() {
        let ordered = [90, 10, 20, 11, 21, 12].map { window(UInt32($0)) }

        XCTAssertEqual(
            HyprVFloatingOrder.plan(ordered: ordered, tiles: [20, 21], floats: [10, 11, 12]),
            [.init(window: 11, tile: 20), .init(window: 12, tile: 20)]
        )
        let settled = [90, 10, 11, 12, 20, 21].map { window(UInt32($0)) }
        XCTAssertTrue(HyprVFloatingOrder.plan(ordered: settled, tiles: [20, 21], floats: [10, 11, 12]).isEmpty)
    }

    func testPreservesNativeLevelsAndAttachedWindows() {
        let ordered = [
            window(20), window(11, parent: 20), window(12, level: 3),
            window(13, modal: true), window(14), window(91, parent: 14), window(15)
        ]

        XCTAssertEqual(
            HyprVFloatingOrder.plan(ordered: ordered, tiles: [20], floats: [11, 12, 13, 14, 15]),
            [.init(window: 15, tile: 20)]
        )
    }

    private func window(
        _ id: UInt32,
        level: Int32 = 0,
        parent: UInt32 = 0,
        modal: Bool = false
    ) -> WindowServerInfo {
        WindowServerInfo(
            id: id, pid: 100, level: level, frame: .zero,
            tags: modal ? 0x8000_0000 : 0, parentId: parent
        )
    }
}
