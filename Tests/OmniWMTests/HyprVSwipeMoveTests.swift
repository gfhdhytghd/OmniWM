// SPDX-License-Identifier: GPL-2.0-only
import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class HyprVSwipeMoveTests: XCTestCase {
    func testTurnAfterHorizontalEntry() {
        XCTAssertEqual(HyprVSwipeMove.direction(for: CGPoint(x: 0.08, y: 0.23)), .up)
        XCTAssertEqual(HyprVSwipeMove.direction(for: CGPoint(x: -0.12, y: -0.32)), .down)
        XCTAssertEqual(HyprVSwipeMove.direction(for: CGPoint(x: 0, y: -0.09)), .down)
    }

    func testNetTravelBeforeVisualClamping() {
        XCTAssertEqual(HyprVSwipeMove.direction(for: CGPoint(x: 0.32, y: -0.43)), .down)
        XCTAssertEqual(HyprVSwipeMove.direction(for: CGPoint(x: -0.41, y: 0.28)), .left)
        XCTAssertEqual(HyprVSwipeMove.direction(for: CGPoint(x: 0.2, y: -0.01)), .right)
        XCTAssertNil(HyprVSwipeMove.direction(for: CGPoint(x: -0.01, y: 0.02)))
    }
}
