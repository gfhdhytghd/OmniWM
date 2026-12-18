// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class NiriInteractiveResizeWriteTests: XCTestCase {
    private struct Fixture {
        let controller: WMController
        let monitor: Monitor
        let workspaceId: WorkspaceDescriptor.ID
        let engine: NiriLayoutEngine
        let tokens: [WindowToken]

        @MainActor func plan() throws -> WorkspaceLayoutPlan {
            let handler = controller.layoutRefreshController.niriHandler
            let snapshot = try XCTUnwrap(handler.makeWorkspaceSnapshot(
                workspaceId: workspaceId,
                monitor: monitor,
                options: .init(
                    viewportState: controller.workspaceManager.niriViewportState(for: workspaceId),
                    useScrollAnimationPath: true,
                    removalSeed: nil,
                    isActiveWorkspace: true
                )
            ))
            return handler.buildOnDemandLayoutPlan(
                snapshot: snapshot, engine: engine, monitor: monitor, animationTime: nil, settlesAnimation: false
            )
        }
    }

    func testScrollingMoveUsesNeighborBeforeExpellingAndNeverWraps() throws {
        let f = try makeFixture(windowCount: 3)
        let engine = f.engine, ws = f.workspaceId
        let ctx = try XCTUnwrap(f.controller.mouseEventHandler.liveColumnContext(for: ws))
        let first = try XCTUnwrap(engine.columns(in: ws).first?.windowNodes.first)
        let manager = f.controller.workspaceManager
        func move(_ direction: Direction) -> NiriStackResult {
            manager.withNiriViewportState(for: ws) { state in
                engine.consumeOrExpelWindow(first, direction: direction, context: ctx,
                    state: &state, scrollingPointerY: 600)
            }
        }
        XCTAssertEqual(move(.left), .unchanged)
        XCTAssertEqual(move(.right), .changed)
        XCTAssertEqual(engine.columns(in: ws).map { $0.windowNodes.count }, [2, 1])
        XCTAssertEqual(move(.right), .changed)
        XCTAssertEqual(engine.columns(in: ws).map { $0.windowNodes.count }, [1, 2])
        XCTAssertEqual(move(.right), .changed)
        XCTAssertEqual(engine.columns(in: ws).map { $0.windowNodes.count }, [1, 1, 1])
        XCTAssertEqual(move(.right), .unchanged)
    }

    func testMiddlePaneUsesNearestSharedEdgeAndOnlyChangesTwoHeights() throws {
        for upper in [true, false] {
            let f = try makeFixture(windowCount: 3)
            let ws = f.workspaceId
            let first = try XCTUnwrap(f.engine.columns(in: ws).first?.windowNodes.first)
            let handle = try XCTUnwrap(f.controller.workspaceManager.handle(for: first.token))
            for _ in 0 ..< 2 {
                XCTAssertTrue(f.controller.niriLayoutHandler.consumeWindowIntoColumn(containing: handle).didMutate)
            }
            let nodes = try XCTUnwrap(f.engine.columns(in: ws).first?.windowNodes)
            XCTAssertEqual(nodes.count, 3)
            guard nodes.count == 3 else { return }
            for (index, node) in nodes.enumerated() {
                node.renderedFrame = CGRect(x: 10, y: 620 - 305 * index, width: 800, height: 300)
            }
            let start = CGPoint(x: 200, y: upper ? 570 : 340)
            let mouse = f.controller.mouseEventHandler
            let edge = try XCTUnwrap(mouse.stackedHeightEdge(window: nodes[1], engine: f.engine, wsId: ws, at: start))
            XCTAssertEqual(edge, upper ? .top : .bottom)
            let original = nodes.map(\.size)
            XCTAssertTrue(mouse.beginNiriResize(window: nodes[1], engine: f.engine, wsId: ws, at: start,
                source: .trackpadGesture, sharedEdge: edge))
            mouse.updateManagedResize(at: CGPoint(x: start.x, y: start.y + 45))
            let unchanged = upper ? 2 : 0
            XCTAssertEqual(nodes[unchanged].size, original[unchanged])
            XCTAssertNotEqual(nodes[1].size, original[1])
            XCTAssertEqual(nodes.map(\.size).reduce(0, +), original.reduce(0, +), accuracy: 0.001)
            mouse.completeActiveResize()
        }
    }

    func testOptionDragFromEitherPaneResizesOnlyTheirSharedEdge() throws {
        for fromUpper in [true, false] {
            let fixture = try makeFixture(windowCount: 2)
            let engine = fixture.engine
            let ws = fixture.workspaceId
            let mouse = fixture.controller.mouseEventHandler
            let first = try XCTUnwrap(engine.columns(in: ws).first?.windowNodes.first)
            let handle = try XCTUnwrap(fixture.controller.workspaceManager.handle(for: first.token))
            XCTAssertNil(mouse.stackedHeightEdge(window: first, engine: engine, wsId: ws, at: .zero))
            XCTAssertTrue(fixture.controller.niriLayoutHandler.consumeWindowIntoColumn(containing: handle).didMutate)
            let nodes = try XCTUnwrap(engine.columns(in: ws).first?.windowNodes)
            XCTAssertEqual(nodes.count, 2)
            guard nodes.count == 2 else { return }
            let upper = nodes[0], lower = nodes[1]
            upper.renderedFrame = CGRect(x: 10, y: 510, width: 800, height: 500)
            lower.renderedFrame = CGRect(x: 10, y: 5, width: 800, height: 500)
            let selected = fromUpper ? upper : lower
            let edge = try XCTUnwrap(mouse.stackedHeightEdge(window: selected, engine: engine, wsId: ws, at: .zero))
            XCTAssertEqual(edge, fromUpper ? .bottom : .top)
            let start = CGPoint(x: 250, y: fromUpper ? 700 : 250)
            let a = upper.size, b = lower.size
            XCTAssertTrue(mouse.beginNiriResize(window: selected, engine: engine, wsId: ws, at: start,
                source: .trackpadGesture, sharedEdge: edge))
            XCTAssertNil(engine.interactiveResize?.originalContainerSpan)
            let drag = CGPoint(x: start.x + 15, y: start.y - 100)
            mouse.updateManagedResize(at: drag)
            mouse.updateManagedResize(at: drag)
            XCTAssertEqual(upper.size, a + (a + b) / 10, accuracy: 0.001)
            XCTAssertEqual(lower.size, b - (a + b) / 10, accuracy: 0.001)
            mouse.updateManagedResize(at: start)
            XCTAssertEqual(upper.size, a, accuracy: 0.001)
            XCTAssertEqual(lower.size, b, accuracy: 0.001)
            mouse.completeActiveResize()
        }
    }

    func testInteractiveResizeMovesUnchangedNeighborsWithPositionOnlyWrites() throws {
        let fixture = try makeFixture(windowCount: 3)
        let settled = try fixture.plan()
        XCTAssertFalse(settled.isInteractiveResize)
        for change in settled.diff.frameChanges {
            fixture.controller.axManager.confirmFrameWrite(for: change.token.windowId, frame: change.frame)
        }

        let resized = try XCTUnwrap(fixture.engine.findNode(for: fixture.tokens[0], in: fixture.workspaceId))
        let frame = try XCTUnwrap(resized.renderedFrame ?? resized.frame)
        let start = CGPoint(x: frame.maxX - 2, y: frame.midY)
        let mouse = fixture.controller.mouseEventHandler
        XCTAssertTrue(mouse.beginNiriResize(
            window: resized, engine: fixture.engine, wsId: fixture.workspaceId, at: start, source: .mouse(.right)
        ))
        mouse.updateManagedResize(at: CGPoint(x: start.x + 120, y: start.y))

        let interactive = try fixture.plan()
        XCTAssertTrue(interactive.isInteractiveResize)
        let components = Dictionary(
            interactive.diff.frameChanges.map { ($0.token, $0.components) },
            uniquingKeysWith: { $1 }
        )
        XCTAssertEqual(components[fixture.tokens[0]], .all)
        let movedNeighbors = fixture.tokens.dropFirst().filter { components[$0] != nil }
        XCTAssertFalse(movedNeighbors.isEmpty)
        for token in movedNeighbors {
            XCTAssertEqual(components[token], .position)
        }
    }

    func testRelayoutSnapshotPreservesFocusAndQuietArrivalDuringScrollPath() throws {
        let fixture = try makeFixture(windowCount: 2)
        let manager = fixture.controller.workspaceManager
        for token in fixture.tokens {
            manager.setCachedConstraints(.unconstrained, for: token)
        }
        let expectedFocus = try XCTUnwrap(manager.preferredFocusToken(in: fixture.workspaceId))
        let quietToken = fixture.tokens[0]
        let foreignToken = WindowToken(pid: 961_999, windowId: 961_999)
        manager.quietArrivalTokens = [quietToken, foreignToken]
        let handler = fixture.controller.layoutRefreshController.niriHandler
        let relayout = try XCTUnwrap(handler.makeWorkspaceSnapshot(
            workspaceId: fixture.workspaceId,
            monitor: fixture.monitor,
            options: .init(
                viewportState: nil,
                useScrollAnimationPath: true,
                removalSeed: nil,
                isActiveWorkspace: true
            )
        ))

        XCTAssertEqual(relayout.preferredFocusToken, expectedFocus)
        XCTAssertEqual(relayout.quietArrivalTokens, [quietToken])

        let onDemand = try XCTUnwrap(handler.makeWorkspaceSnapshot(
            workspaceId: fixture.workspaceId,
            monitor: fixture.monitor,
            options: .init(
                viewportState: manager.niriViewportState(for: fixture.workspaceId),
                useScrollAnimationPath: true,
                removalSeed: nil,
                isActiveWorkspace: true
            )
        ))

        XCTAssertNil(onDemand.preferredFocusToken)
        XCTAssertTrue(onDemand.quietArrivalTokens.isEmpty)
        XCTAssertEqual(manager.quietArrivalTokens, [quietToken, foreignToken])
    }

    private func makeFixture(windowCount: Int) throws -> Fixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: "OmniWMNiriInteractiveResizeWriteTests")
        let monitor = Monitor(
            id: .init(displayId: 91),
            displayId: 91,
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            hasNotch: false,
            name: "Main"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)
        let pid: pid_t = 961_001
        let tokens = (0 ..< windowCount).map { index in
            let windowId = 961_101 + index
            let token = controller.workspaceManager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
                pid: pid, windowId: windowId, to: workspaceId
            )
            _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
            return token
        }
        return Fixture(
            controller: controller, monitor: monitor, workspaceId: workspaceId, engine: engine, tokens: tokens
        )
    }
}
