// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

final class SpringAnimationTests: XCTestCase {
    func testLateFocusTickKeepsValueAndVelocityOnOneClock() {
        let spring = SpringAnimation(from: 0, to: 700, startTime: 0)
        let reference = SpringAnimation(from: 0, to: 700, startTime: 0)
        spring.paceFocusTick(at: 0.016)
        XCTAssertEqual(spring.startTime, 0)
        spring.paceFocusTick(at: 0.096)
        let expected = 0.016 + 1.0 / 48
        XCTAssertEqual(spring.value(at: 0.096), reference.value(at: expected), accuracy: 0.0001)
        XCTAssertEqual(spring.velocity(at: 0.096), reference.velocity(at: expected), accuracy: 0.0001)
        XCTAssertLessThan(spring.value(at: 0.096), reference.value(at: 0.096))
    }

    func testLateFocusTicksCannotDelayLandingIndefinitely() {
        let spring = SpringAnimation(from: 700, to: 0, startTime: 0)
        for tick in 1 ... 20 {
            spring.paceFocusTick(at: Double(tick) / 16)
        }
        XCTAssertLessThanOrEqual(spring.startTime, 0.080001)
        XCTAssertTrue(spring.isComplete(at: spring.duration + 0.081))
        XCTAssertEqual(spring.value(at: spring.duration + 0.081), 0)
    }

    func testFocusTickAfterSuspensionDoesNotReplayExpiredAnimation() {
        let spring = SpringAnimation(from: 0, to: 700, startTime: 0)
        spring.paceFocusTick(at: .nan)
        spring.paceFocusTick(at: -1)
        spring.paceFocusTick(at: spring.duration + 1)
        XCTAssertEqual(spring.startTime, 0)
        XCTAssertTrue(spring.isComplete(at: spring.duration + 1))
    }

    func testZeroDampingSettlesImmediately() {
        let animation = SpringAnimation(
            from: 10,
            to: 100,
            startTime: 0,
            config: SpringConfig(
                dampingRatio: 0,
                stiffness: 800,
                epsilon: 0.0001,
                velocityEpsilon: 0.01
            )
        )

        XCTAssertEqual(animation.value(at: 0), 100)
        XCTAssertEqual(animation.velocity(at: 0), 0)
        XCTAssertTrue(animation.isComplete(at: 0))
    }

    func testNonpositiveCompletionThresholdsSettleImmediately() {
        let animation = SpringAnimation(
            from: 10,
            to: 100,
            startTime: 0,
            config: SpringConfig(
                dampingRatio: 1,
                stiffness: 800,
                epsilon: 0,
                velocityEpsilon: 0
            )
        )

        XCTAssertEqual(animation.value(at: 0), 100)
        XCTAssertTrue(animation.isComplete(at: 0))
    }

    func testNonfiniteInputsAndTimeFailClosed() {
        let animation = SpringAnimation(
            from: .nan,
            to: .infinity,
            initialVelocity: .nan,
            startTime: .infinity,
            config: SpringConfig(
                dampingRatio: .nan,
                stiffness: .infinity,
                epsilon: .nan,
                velocityEpsilon: .infinity
            ),
            displayRefreshRate: .nan
        )

        XCTAssertTrue(animation.value(at: 0).isFinite)
        XCTAssertEqual(animation.velocity(at: 0), 0)
        XCTAssertTrue(animation.isComplete(at: 0))
        XCTAssertTrue(animation.isComplete(at: .nan))
    }

    func testNonfiniteRebaseEndsAnimationAtFiniteTarget() {
        let animation = SpringAnimation(from: 0, to: 100, startTime: 0)
        animation.offsetBy(.infinity)

        XCTAssertTrue(animation.value(at: 0).isFinite)
        XCTAssertTrue(animation.isComplete(at: 0))
    }
}

extension SpringAnimationTests {
    func testFastLandingNeverPassesTheTarget() {
        let config = SpringConfig.niriHorizontalViewMovement
        for target in [-40.0, 40.0] {
            let velocity = config.landingVelocity(from: 0, to: target, proposed: target * 1000)
            let spring = SpringAnimation(from: 0, to: target, initialVelocity: velocity, startTime: 0, config: config)
            var previous = 0.0
            for frame in 0 ... 120 {
                let progress = spring.value(at: Double(frame) / 120) / target
                XCTAssertGreaterThanOrEqual(progress, previous - 1e-10)
                XCTAssertLessThanOrEqual(progress, 1.0000001)
                previous = progress
            }
            XCTAssertEqual(config.landingVelocity(from: 0, to: target, proposed: -target), 0)
        }
    }
}
