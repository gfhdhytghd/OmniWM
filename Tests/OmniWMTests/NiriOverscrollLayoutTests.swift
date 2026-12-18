// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class NiriOverscrollLayoutTests: XCTestCase {
    private let frame = CGRect(x: 0, y: 0, width: 1_000, height: 800)

    private var workingArea: WorkingAreaContext {
        WorkingAreaContext(workingFrame: frame, viewFrame: frame, scale: 2)
    }

    private func engine(orientation: Monitor.Orientation) -> (NiriLayoutEngine, WorkspaceDescriptor.ID) {
        let engine = NiriLayoutEngine()
        engine.edgeOverscroll = .enabled(visibleFraction: 0.05)
        let workspaceId = WorkspaceDescriptor.ID()
        let monitor = Monitor(
            id: Monitor.ID(displayId: 7), displayId: 7, frame: frame, visibleFrame: frame,
            hasNotch: false, name: "Overscroll layout"
        )
        engine.syncWorkspaceAssignments(
            [(workspaceId: workspaceId, monitor: monitor)], orientations: [monitor.id: orientation]
        )
        return (engine, workspaceId)
    }

    func testHyprVReleasePreservesFullyVisibleMiddleTileDespiteMomentum() throws {
        let engine = NiriLayoutEngine(isHyprVEnabled: { true })
        engine.policies.fitsVisibleContainerCount = false
        let ws = WorkspaceDescriptor.ID()
        for id in 1...3 {
            _ = engine.addWindow(token: WindowToken(pid: 10, windowId: id), to: ws, afterSelection: nil)
        }
        let columns = engine.columns(in: ws)
        let middle = try XCTUnwrap(columns[1].windowNodes.first)
        for column in columns { column.width = .proportion(0.6); column.cachedWidth = 0 }
        let context = NiriInteractionContext(workspaceId: ws, motion: .disabled, workingFrame: frame,
                                             gaps: 10, orientation: .horizontal)
        for predicted in [-900.0, 900.0] {
            var state = ViewportState(activeColumnIndex: 1, selectedNodeId: middle.id)
            let selected = engine.endProjectedGesture(state: &state, context: context,
                currentOffset: -170, projectedOffset: predicted)
            XCTAssertEqual(selected?.token, middle.token)
            XCTAssertEqual(state.viewOffset, -170, accuracy: 0.5)
            XCTAssertFalse(state.hasPendingOffsetAnimation)
        }
    }

    func testHyprVFocusKeepsVisibleTileAndRevealsClippedTileAtItsNearestEdge() throws {
        let engine = NiriLayoutEngine(isHyprVEnabled: { true })
        engine.policies.fitsVisibleContainerCount = false
        let workspace = WorkspaceDescriptor.ID()
        for id in 1 ... 3 {
            _ = engine.addWindow(token: WindowToken(pid: 10, windowId: id), to: workspace, afterSelection: nil)
        }
        let columns = engine.columns(in: workspace)
        for column in columns {
            column.width = .proportion(0.6)
            column.cachedWidth = 0
        }
        let middle = try XCTUnwrap(columns[1].windowNodes.first)
        let context = NiriInteractionContext(
            workspaceId: workspace, motion: .disabled, workingFrame: frame, gaps: 10, orientation: .horizontal
        )
        engine.resolvePrimaryContainerSpans(
            in: workspace, workingFrame: frame, gaps: 10, orientation: .horizontal
        )
        let position = columns[0].cachedWidth + context.gaps
        let span = columns[1].cachedWidth
        let rightAligned = span + context.gaps - frame.width

        // The visible sample has less than one inner gap to the left of the tile.
        let cases: [(start: CGFloat, expectedOffset: CGFloat)] = [
            (position - 4, -4),
            (position + 24, -context.gaps),
            (position + rightAligned - 34, rightAligned)
        ]
        for (start, expectedOffset) in cases {
            var state = ViewportState(viewOffset: start, selectedNodeId: middle.id)
            engine.ensureSelectionVisible(node: middle, context: context, state: &state)
            XCTAssertEqual(state.activeColumnIndex, 1)
            XCTAssertEqual(state.viewOffset, expectedOffset, accuracy: 0.001)

            let frames = engine.calculateLayout(
                state: state, workspaceId: workspace, monitorFrame: frame,
                gaps: (horizontal: 10, vertical: 10), orientation: .horizontal
            )
            let middleFrame = try XCTUnwrap(frames[middle.token])
            if middleFrame.maxX + context.gaps < frame.maxX {
                let right = try XCTUnwrap(columns[2].windowNodes.first)
                let rightFrame = try XCTUnwrap(frames[right.token])
                XCTAssertEqual(rightFrame.minX - middleFrame.maxX, context.gaps, accuracy: 0.5)
            }
        }
    }

    func testHyprVGestureReleaseClampsLeftEndEvenWithEdgeOverscroll() throws {
        let engine = NiriLayoutEngine(isHyprVEnabled: { true })
        engine.policies.fitsVisibleContainerCount = false
        engine.edgeOverscroll = .enabled(visibleFraction: 0.05)
        let workspace = WorkspaceDescriptor.ID()
        for id in 1 ... 3 {
            _ = engine.addWindow(token: WindowToken(pid: 10, windowId: id), to: workspace, afterSelection: nil)
        }
        let columns = engine.columns(in: workspace)
        for column in columns {
            column.width = .proportion(0.6)
            column.cachedWidth = 0
        }
        let first = try XCTUnwrap(columns[0].windowNodes.first)
        var state = ViewportState(selectedNodeId: first.id)
        let context = NiriInteractionContext(
            workspaceId: workspace, motion: .enabled, workingFrame: frame, gaps: 10, orientation: .horizontal
        )
        let bounds = try XCTUnwrap(engine.projectedGestureOffsetBounds(
            state: state, context: context, viewFrame: frame, scale: 2, snapToColumn: true
        ))
        XCTAssertEqual(bounds.lowerBound, -10, accuracy: 0.001)
        let selected = engine.endProjectedGesture(
            state: &state, context: context, currentOffset: -400, projectedOffset: -900
        )
        XCTAssertEqual(selected?.token, first.token)
        XCTAssertEqual(state.activeColumnIndex, 0)
        XCTAssertEqual(state.viewOffset, -10, accuracy: 0.001)
        XCTAssertTrue(state.hasPendingOffsetAnimation)
    }

    func testLoneWindowUsesActualFitSizeAndRendersGestureOffsetsOnBothAxes() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for fit in [SingleWindowFit.fullScreen, SingleWindowFit(mode: .custom, width: 400, height: 300)] {
                for snap in [false, true] {
                    for projected in [-10_000.0, 10_000.0] {
                        let (engine, workspaceId) = engine(orientation: orientation)
                        engine.singleWindowFit = fit
                        let token = WindowToken(pid: 1, windowId: 1)
                        _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
                        var state = ViewportState()
                        let original = try XCTUnwrap(engine.calculateLayout(
                            state: state, workspaceId: workspaceId, monitorFrame: frame,
                            gaps: (horizontal: 10, vertical: 10), orientation: orientation
                        )[token])
                        engine.resolvePrimaryContainerSpans(
                            in: workspaceId, workingFrame: frame, gaps: 10, orientation: orientation
                        )
                        let column = try XCTUnwrap(engine.columns(in: workspaceId).first)
                        let cachedWidth = column.cachedWidth
                        let context = NiriInteractionContext(
                            workspaceId: workspaceId, motion: .disabled, workingFrame: frame,
                            gaps: 10, orientation: orientation
                        )
                        XCTAssertNotNil(engine.endProjectedGesture(
                            state: &state, context: context,
                            currentOffset: 0, projectedOffset: projected, snapToColumn: snap
                        ))
                        let rendered = try XCTUnwrap(engine.calculateLayout(
                            state: state, workspaceId: workspaceId, monitorFrame: frame,
                            gaps: (horizontal: 10, vertical: 10), orientation: orientation
                        )[token])
                        let visible = rendered.intersection(frame)
                        let actualSpan = orientation == .horizontal ? original.width : original.height
                        let visibleSpan = orientation == .horizontal ? visible.width : visible.height
                        XCTAssertEqual(visibleSpan, actualSpan * 0.05 + 10)
                        XCTAssertEqual(rendered.size, original.size)
                        XCTAssertEqual(column.cachedWidth, cachedWidth)
                        XCTAssertTrue(state.preservesGestureOffset)
                    }
                }
            }
        }
    }

    func testColumnRemovalCorrectionPreservesIntentionalOverscrollAndClampsStaleLimits() throws {
        let (engine, workspaceId) = engine(orientation: .horizontal)
        for index in 1 ... 3 {
            _ = engine.addWindow(token: WindowToken(pid: 1, windowId: index), to: workspaceId, afterSelection: nil)
        }
        let context = NiriInteractionContext(
            workspaceId: workspaceId, motion: .disabled, workingFrame: frame,
            gaps: 10, orientation: .horizontal
        )
        var state = ViewportState()
        XCTAssertNotNil(engine.endProjectedGesture(
            state: &state, context: context, currentOffset: 0, projectedOffset: -10_000
        ))
        let overscrolled = state.viewOffset
        XCTAssertFalse(engine.correctViewportAfterColumnRemoval(context: context, state: &state))
        XCTAssertEqual(state.viewOffset, overscrolled)
        state.jumpOffset(to: -20_000)
        XCTAssertTrue(engine.correctViewportAfterColumnRemoval(context: context, state: &state))
        XCTAssertEqual(state.viewOffset, overscrolled)
    }

    func testIncreasingVisibleStripReboundsPreservedLoneWindowOnBothAxes() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for fit in [SingleWindowFit.fullScreen, SingleWindowFit(mode: .custom, width: 400, height: 300)] {
                for projected in [-10_000.0, 10_000.0] {
                    let (engine, workspaceId) = engine(orientation: orientation)
                    engine.singleWindowFit = fit
                    let token = WindowToken(pid: 1, windowId: 1)
                    _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
                    var state = ViewportState()
                    let original = try XCTUnwrap(engine.calculateLayout(
                        state: state, workspaceId: workspaceId, monitorFrame: frame,
                        gaps: (horizontal: 10, vertical: 10), orientation: orientation
                    )[token])
                    let context = NiriInteractionContext(
                        workspaceId: workspaceId, motion: .disabled, workingFrame: frame,
                        gaps: 10, orientation: orientation
                    )
                    XCTAssertNotNil(engine.endProjectedGesture(
                        state: &state, context: context, currentOffset: 0, projectedOffset: projected
                    ))
                    let overscrolled = state.viewOffset
                    engine.edgeOverscroll = .enabled(visibleFraction: 1)
                    XCTAssertTrue(engine.correctSingleWindowGestureOffset(
                        context: context,
                        state: &state,
                        workingArea: workingArea
                    ))
                    XCTAssertNotEqual(state.viewOffset, overscrolled)
                    let rendered = try XCTUnwrap(engine.calculateLayout(
                        state: state, workspaceId: workspaceId, monitorFrame: frame,
                        gaps: (horizontal: 10, vertical: 10), orientation: orientation
                    )[token])
                    XCTAssertEqual(rendered.intersection(frame).size, original.size)
                    XCTAssertFalse(engine.correctSingleWindowGestureOffset(
                        context: context,
                        state: &state,
                        workingArea: workingArea
                    ))
                    XCTAssertTrue(state.preservesGestureOffset)
                }
            }
        }
    }

    func testFitChangeReclampsPreservedLoneWindowAgainstNewSpanOnBothAxes() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            let (engine, workspaceId) = engine(orientation: orientation)
            engine.singleWindowFit = SingleWindowFit(mode: .custom, width: 700, height: 500)
            let token = WindowToken(pid: 1, windowId: 1)
            _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
            var state = ViewportState()
            _ = engine.calculateLayout(
                state: state, workspaceId: workspaceId, monitorFrame: frame,
                gaps: (horizontal: 10, vertical: 10), orientation: orientation
            )
            engine.resolvePrimaryContainerSpans(
                in: workspaceId, workingFrame: frame, gaps: 10, orientation: orientation
            )
            let context = NiriInteractionContext(
                workspaceId: workspaceId, motion: .disabled, workingFrame: frame,
                gaps: 10, orientation: orientation
            )
            XCTAssertNotNil(engine.endProjectedGesture(
                state: &state, context: context, currentOffset: 0, projectedOffset: 10_000
            ))
            let overscrolled = state.viewOffset
            engine.singleWindowFit = SingleWindowFit(mode: .custom, width: 100, height: 100)
            XCTAssertTrue(engine.correctSingleWindowGestureOffset(
                context: context,
                state: &state,
                workingArea: workingArea
            ))
            XCTAssertNotEqual(state.viewOffset, overscrolled)
            XCTAssertTrue(state.preservesGestureOffset)
            let rendered = try XCTUnwrap(engine.calculateLayout(
                state: state, workspaceId: workspaceId, monitorFrame: frame,
                gaps: (horizontal: 10, vertical: 10), orientation: orientation
            )[token])
            XCTAssertEqual(rendered.size, CGSize(width: 100, height: 100))
            let visible = rendered.intersection(frame)
            let visibleSpan = orientation == .horizontal ? visible.width : visible.height
            // Trailing boundary keeps only the strip visible: 5% of the 100-point
            // span plus the gap padding.
            XCTAssertEqual(visibleSpan, 15)
        }
    }

    func testCustomToFillReclampsAgainstPendingFillFrameOnBothAxes() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for projected in [-10_000.0, 10_000.0] {
                let (engine, workspaceId) = engine(orientation: orientation)
                engine.singleWindowFit = SingleWindowFit(mode: .custom, width: 100, height: 100)
                engine.edgeOverscroll = .enabled(visibleFraction: 1)
                let token = WindowToken(pid: 1, windowId: 1)
                _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
                var state = ViewportState()
                let custom = try XCTUnwrap(engine.calculateLayout(
                    state: state, workspaceId: workspaceId, monitorFrame: frame,
                    gaps: (horizontal: 10, vertical: 10), orientation: orientation
                )[token])
                let context = NiriInteractionContext(
                    workspaceId: workspaceId, motion: .disabled, workingFrame: frame,
                    gaps: 10, orientation: orientation
                )
                XCTAssertNotNil(engine.endProjectedGesture(
                    state: &state, context: context, currentOffset: 0, projectedOffset: projected
                ))
                engine.singleWindowFit = .fullScreen
                let column = try XCTUnwrap(engine.columns(in: workspaceId).first)
                XCTAssertEqual(column.frame, custom)
                XCTAssertTrue(engine.correctSingleWindowGestureOffset(
                    context: context, state: &state, workingArea: workingArea
                ))
                XCTAssertEqual(state.viewOffset, 0)
                XCTAssertTrue(state.preservesGestureOffset)
                let rendered = try XCTUnwrap(engine.calculateLayout(
                    state: state, workspaceId: workspaceId, monitorFrame: frame,
                    gaps: (horizontal: 10, vertical: 10), workingArea: workingArea, orientation: orientation
                )[token])
                XCTAssertEqual(rendered, frame)
            }
        }
    }

    func testLoneWindowGestureUsesRenderedFrameWhenInteractionFrameDiffersOnBothAxes() throws {
        // edgeGaps off: the interaction frame extends past the single-window frame by the gap.
        let interactionFrame = frame.insetBy(dx: -10, dy: -10)
        let area = WorkingAreaContext(
            workingFrame: interactionFrame, singleWindowFrame: frame, viewFrame: frame, scale: 2
        )
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for projected in [-10_000.0, 10_000.0] {
                let (engine, workspaceId) = engine(orientation: orientation)
                engine.singleWindowFit = SingleWindowFit(mode: .custom, width: 2_000, height: 2_000)
                let token = WindowToken(pid: 1, windowId: 1)
                _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
                var state = ViewportState()
                let original = try XCTUnwrap(engine.calculateLayout(
                    state: state, workspaceId: workspaceId, monitorFrame: frame,
                    gaps: (horizontal: 10, vertical: 10), workingArea: area, orientation: orientation
                )[token])
                XCTAssertEqual(original, frame)
                let context = NiriInteractionContext(
                    workspaceId: workspaceId, motion: .disabled, workingFrame: interactionFrame,
                    gaps: 10, orientation: orientation
                )
                XCTAssertNotNil(engine.endProjectedGesture(
                    state: &state, context: context, currentOffset: 0, projectedOffset: projected
                ))
                let rendered = try XCTUnwrap(engine.calculateLayout(
                    state: state, workspaceId: workspaceId, monitorFrame: frame,
                    gaps: (horizontal: 10, vertical: 10), workingArea: area, orientation: orientation
                )[token])
                let visible = rendered.intersection(interactionFrame)
                let actualSpan = orientation == .horizontal ? original.width : original.height
                let visibleSpan = orientation == .horizontal ? visible.width : visible.height
                XCTAssertEqual(visibleSpan, actualSpan * 0.05 + 10)
            }
        }
    }

    private func assertCenteringCentersLoneWindow(
        _ command: (NiriLayoutEngine, NiriInteractionContext, inout ViewportState) -> Bool,
        orientation: Monitor.Orientation
    ) throws {
        let (engine, workspaceId) = engine(orientation: orientation)
        engine.singleWindowFit = SingleWindowFit(mode: .custom, width: 400, height: 300)
        let token = WindowToken(pid: 1, windowId: 1)
        _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
        var state = ViewportState()
        let original = try XCTUnwrap(engine.calculateLayout(
            state: state, workspaceId: workspaceId, monitorFrame: frame,
            gaps: (horizontal: 10, vertical: 10), orientation: orientation
        )[token])
        engine.resolvePrimaryContainerSpans(
            in: workspaceId, workingFrame: frame, gaps: 10, orientation: orientation
        )
        let context = NiriInteractionContext(
            workspaceId: workspaceId, motion: .disabled, workingFrame: frame,
            gaps: 10, orientation: orientation
        )
        XCTAssertNotNil(engine.endProjectedGesture(
            state: &state, context: context, currentOffset: 0, projectedOffset: -10_000
        ))
        XCTAssertTrue(command(engine, context, &state))
        let rendered = try XCTUnwrap(engine.calculateLayout(
            state: state, workspaceId: workspaceId, monitorFrame: frame,
            gaps: (horizontal: 10, vertical: 10), orientation: orientation
        )[token])
        XCTAssertEqual(rendered, original)
    }

    func testCenterColumnCentersLoneWindowOnBothAxes() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            try assertCenteringCentersLoneWindow(
                { engine, context, state in engine.alignColumn(.center, context: context, state: &state) },
                orientation: orientation
            )
        }
    }

    func testCenterVisibleColumnsCentersLoneWindowOnBothAxes() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            try assertCenteringCentersLoneWindow(
                { engine, context, state in engine.centerVisibleColumns(context: context, state: &state) },
                orientation: orientation
            )
        }
    }

    func testCenterVisibleColumnsFallsBackWhenOverscrollHidesTheBlock() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            for centerMode in [CenterFocusedColumn.never, .always] {
                let (engine, workspaceId) = engine(orientation: orientation)
                engine.centerFocusedColumn = centerMode
                for index in 1 ... 3 {
                    _ = engine.addWindow(
                        token: WindowToken(pid: 1, windowId: index),
                        to: workspaceId,
                        afterSelection: nil
                    )
                }
                let context = NiriInteractionContext(
                    workspaceId: workspaceId, motion: .disabled, workingFrame: frame,
                    gaps: 10, orientation: orientation
                )
                var state = ViewportState()
                XCTAssertNotNil(engine.endProjectedGesture(
                    state: &state, context: context, currentOffset: 0, projectedOffset: -10_000
                ))
                let overscrolled = state.viewOffset
                XCTAssertTrue(engine.centerVisibleColumns(context: context, state: &state))
                XCTAssertFalse(state.preservesGestureOffset)
                XCTAssertNotEqual(state.viewOffset, overscrolled)
                let expected = state.computeAlignedOffset(
                    .center,
                    containerIndex: state.activeColumnIndex, containers: engine.columns(in: workspaceId),
                    context: context, viewFrame: frame
                )
                XCTAssertEqual(state.viewOffset, expected)
            }
        }
    }

    func testCenteringWithoutColumnsDoesNotReleasePreservedGestureOffset() {
        let (engine, workspaceId) = engine(orientation: .horizontal)
        let context = NiriInteractionContext(
            workspaceId: workspaceId, motion: .disabled, workingFrame: frame,
            gaps: 10, orientation: .horizontal
        )
        var state = ViewportState()
        state.preservesGestureOffset = true
        state.viewOffset = -100
        let before = state
        XCTAssertFalse(engine.centerVisibleColumns(context: context, state: &state))
        XCTAssertEqual(state, before)
        XCTAssertFalse(engine.alignColumn(.center, context: context, state: &state))
        XCTAssertEqual(state, before)
    }

    func testSingleWindowLiveOffsetOverrideIsNotIgnored() throws {
        let (engine, workspaceId) = engine(orientation: .horizontal)
        let token = WindowToken(pid: 1, windowId: 1)
        _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
        let result = engine.calculateLayoutWithVisibility(
            state: ViewportState(), workspaceId: workspaceId, monitorFrame: frame,
            gaps: (horizontal: 10, vertical: 10), orientation: .horizontal, viewOffsetOverride: -200
        )
        let rendered = try XCTUnwrap(result.frames[token])
        XCTAssertEqual(rendered.minX, frame.minX + 200)
    }
}

extension NiriOverscrollLayoutTests {
    func testTrailingArrivalRetriesOnlyLostWidthAtPlannedEdge() {
        let target = CGRect(x: 228, y: 38, width: 1232, height: 903)
        var actual = target
        actual.size.width = 892
        XCTAssertTrue(NiriLayoutHandler.arrivalNeedsResize(target: target, actual: actual, rightEdge: 1460))
        XCTAssertFalse(NiriLayoutHandler.arrivalNeedsResize(target: target, actual: actual, rightEdge: 1700))
        actual.origin.x += 50
        XCTAssertFalse(NiriLayoutHandler.arrivalNeedsResize(target: target, actual: actual, rightEdge: 1460))
        actual = target
        actual.size.width -= 1
        XCTAssertFalse(NiriLayoutHandler.arrivalNeedsResize(target: target, actual: actual, rightEdge: 1460))
    }

    func testArrivalPushbackOnlyReclaimsExcessClipping() {
        func correction(_ left: CGFloat, _ right: CGFloat) -> CGFloat {
            NiriLayoutHandler.arrivalPushback(firstX: left, lastX: right, viewport: frame, gap: 5)
        }
        XCTAssertEqual(correction(-500, 655), 340)
        XCTAssertEqual(correction(-15, 655), 20)
        XCTAssertEqual(correction(5, 655), 0)
        XCTAssertEqual(correction(-500, 995), 0)
        XCTAssertEqual(correction(-500, 1100), 0)
    }
}
