// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
final class LayoutDiffExecutor {
    struct FrameOnlyPreparation {
        let frameUpdates: [AXFrameApplicationTarget]
        let terminalRecoveryFrameUpdates: [AXFrameApplicationTarget]
    }

    private unowned let refreshController: LayoutRefreshController

    init(refreshController: LayoutRefreshController) {
        self.refreshController = refreshController
    }

    static func frameBackedLayoutTransientRestoreFrame(
        hiddenState: HiddenState,
        frameChange: CGRect?
    ) -> CGRect? {
        guard hiddenState.offscreenSide != nil else { return nil }
        return frameChange
    }

    func execute(_ plan: WorkspaceLayoutPlan, controller: WMController) {
        guard let monitor = resolveMonitor(from: plan.monitor, controller: controller) else { return }
        if Self.isFrameOnly(plan.diff) {
            executeFrameOnly(plan.diff, plan: plan, monitor: monitor, controller: controller)
            return
        }
        var application = LayoutVisibilityApplication(
            plan: plan, monitor: monitor, controller: controller, refreshController: refreshController
        )
        application.execute()
    }

    nonisolated static func isFrameOnly(_ diff: WorkspaceLayoutDiff) -> Bool {
        diff.visibilityChanges.isEmpty &&
            diff.restoreChanges.isEmpty &&
            diff.deferredHides.isEmpty
    }

    func prepareFrameOnlyUpdates(
        _ changes: [LayoutFrameChange],
        controller: WMController
    ) -> FrameOnlyPreparation {
        var frameUpdates: [AXFrameApplicationTarget] = []
        frameUpdates.reserveCapacity(changes.count)
        var terminalRecoveryFrameUpdates: [AXFrameApplicationTarget] = []

        for change in changes {
            guard let (axRef, isNativeFullscreen) = controller.workspaceManager.withEntry(change.token, {
                      ($0.axRef, $0.layoutReason == .nativeFullscreen)
                  }),
                  !isNativeFullscreen
            else {
                continue
            }
            guard let axRef else {
                controller.shellAppWindowManager.setFrame(
                    change.frame,
                    for: change.token,
                    components: change.components
                )
                continue
            }
            let forceNativeFullscreenRestoreApply = refreshController
                .consumeNativeFullscreenRestoredFrameApply(for: change.token)
            if change.forceApply {
                controller.axManager.forceApplyNextFrame(for: change.token.windowId)
            }
            if forceNativeFullscreenRestoreApply {
                controller.axManager.forceApplyNextFrame(for: change.token.windowId)
            }
            let frameUpdate = AXFrameApplicationTarget(
                pid: change.token.pid,
                window: axRef,
                frame: change.frame,
                components: change.components,
                allowsPostConfirmationReversion: change.allowsPostConfirmationReversion,
                widthPresetGeneration: change.widthPresetGeneration
            )
            if change.allowsTerminalRecovery {
                terminalRecoveryFrameUpdates.append(frameUpdate)
            } else {
                frameUpdates.append(frameUpdate)
            }
        }

        return FrameOnlyPreparation(
            frameUpdates: frameUpdates,
            terminalRecoveryFrameUpdates: terminalRecoveryFrameUpdates
        )
    }

    private func executeFrameOnly(
        _ diff: WorkspaceLayoutDiff,
        plan: WorkspaceLayoutPlan,
        monitor: Monitor,
        controller: WMController
    ) {
        let preparation = prepareFrameOnlyUpdates(diff.frameChanges, controller: controller)
        Self.applyFrameUpdates(
            preparation.frameUpdates,
            isAnimationTick: plan.isAnimationTick,
            isInteractiveResize: plan.isInteractiveResize,
            presentsNiriScrollPositions: plan.presentsNiriScrollPositions,
            controller: controller
        )
        refreshController.applyWorkspaceMonitorRelocationFrameUpdates(
            preparation.terminalRecoveryFrameUpdates,
            workspaceId: plan.workspaceId,
            monitorId: monitor.id,
            controller: controller
        )
    }

    private static func presentNiriScrollPositions(
        _ updates: [AXFrameApplicationTarget], controller: WMController
    ) -> Bool {
        let axManager = controller.axManager
        var positions: [SkyLightPositionTarget] = []
        positions.reserveCapacity(updates.count)
        for update in updates {
            let token = WindowToken(pid: update.pid, windowId: update.windowId)
            guard update.components == .position,
                  update.widthPresetGeneration == .none,
                  !axManager.hasOutstandingFrameWrite(for: token),
                  controller.workspaceManager.entry(for: token)?.mode == .tiling,
                  controller.isManagedWindowDisplayable(token)
            else { return false }
            let previousOrigin = axManager.skyLightLivePosition(for: update.windowId)
                ?? axManager.lastAppliedFrame(for: update.windowId)?.origin
            if previousOrigin != update.frame.origin {
                positions.append(.init(token: token, frame: update.frame))
            }
        }
        guard !positions.isEmpty else { return true }
        guard axManager.positionsAllowedToWrite(positions, allowInactive: false).count == positions.count
        else { return false }
        guard axManager.applyPositionsViaSkyLight(positions) != .unavailable else { return false }

        // The settled layout submits a verified AX write for each live position.
        for position in positions {
            axManager.recordSkyLightMove(windowId: position.token.windowId, origin: position.frame.origin)
        }
        return true
    }

    static func applyFrameUpdates(
        _ frameUpdates: [AXFrameApplicationTarget],
        isAnimationTick: Bool,
        isInteractiveResize: Bool = false,
        presentsNiriScrollPositions: Bool = false,
        controller: WMController
    ) {
        guard !frameUpdates.isEmpty else { return }
        if presentsNiriScrollPositions, presentNiriScrollPositions(frameUpdates, controller: controller) { return }
        let axManager = controller.axManager
        for update in frameUpdates where axManager.skyLightLivePosition(for: update.windowId) != nil {
            if !isAnimationTick || !axManager.isAwaitingFrameWrite(update.windowId) {
                axManager.forceApplyNextFrame(for: update.windowId)
            }
        }
        guard isInteractiveResize else {
            axManager.applyFramesParallel(frameUpdates, verify: !isAnimationTick)
            return
        }
        let moves = frameUpdates.filter { $0.components == .position }
        axManager.applyFramesParallel(moves, verify: false)
        axManager.applyFramesParallel(frameUpdates.filter { $0.components != .position })
    }

    private func resolveMonitor(
        from snapshot: LayoutMonitorSnapshot,
        controller: WMController
    ) -> Monitor? {
        if let monitor = controller.workspaceManager.monitor(byId: snapshot.monitorId) {
            return monitor
        }

        return controller.workspaceManager.monitors.first(where: { $0.displayId == snapshot.displayId })
    }
}
