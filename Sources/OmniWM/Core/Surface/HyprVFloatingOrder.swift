// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import CoreGraphics
import Foundation
import HyprVInput

@MainActor
final class HyprVFloatingOrder {
    struct Move: Hashable {
        let window: UInt32
        let tile: UInt32
    }

    static let shared = HyprVFloatingOrder()
    private var pending: Task<Void, Never>?
    private var verifyTask: Task<Void, Never>?
    private var lastRepair: TimeInterval = -.infinity
    private var attempted: Set<Move> = []

    func refresh(_ controller: WMController, retry: Bool = false) {
        guard HyprVEnabled() else { return }
        if retry {
            attempted.removeAll()
            verifyTask?.cancel()
            verifyTask = Task { @MainActor [weak controller] in
                do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
                if let controller { self.repairNativeRaise(controller) }
            }
        }
        guard pending == nil else { return }
        pending = Task { @MainActor [weak controller] in
            try? await Task.sleep(for: .milliseconds(8))
            guard !Task.isCancelled else { return }
            self.pending = nil
            if let controller { self.update(controller) }
        }
    }

    func cancel() {
        HyprVVerifyOrder(nil)
        verifyTask?.cancel()
        verifyTask = nil
        pending?.cancel()
        pending = nil
        attempted.removeAll()
    }

    // A native click can bring an entire app above other apps even when the
    // WindowServer transaction and AXRaise both returned success. Only repair
    // a confirmed inversion, after release, in the still-focused workspace.
    private func repairNativeRaise(_ controller: WMController) {
        let manager = controller.workspaceManager
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastRepair > 0.35,
              controller.isEnabled, !controller.isLockScreenActive, !controller.isSystemModalFocusActive,
              controller.automationRefusal == nil, !controller.isOverviewOpen(),
              !controller.layoutRefreshController.workspaceSwipe.hasPresentation,
              NSEvent.pressedMouseButtons == 0,
              let token = manager.nativeManagedFocusToken,
              let tile = manager.entry(for: token), tile.mode == .tiling,
              let reference = tile.axRef, controller.isManagedWindowDisplayable(tile),
              manager.visibleWorkspaceIds().contains(tile.workspaceId),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == token.pid,
              controller.canFocusWindow(pid: token.pid, windowId: token.windowId)
        else { return }
        let floats = manager.floatingEntries(in: tile.workspaceId).filter {
            $0.pid != token.pid && $0.axRef != nil && manager.isFloatingWindowDisplayable($0)
        }
        guard !floats.isEmpty else { return }
        let sky = SkyLight.shared
        let ranks = sky.onScreenWindowRanksFrontToBack()
        guard let info = sky.queryWindowInfo(windowIds: Set(ranks.keys)),
              let id = UInt32(exactly: token.windowId), info[id]?.pid == token.pid,
              !info.values.contains(where: { $0.parentId == id })
        else { return }
        let candidates = Set(floats.compactMap { entry -> UInt32? in
            guard let wid = UInt32(exactly: entry.windowId), info[wid]?.pid == entry.pid,
                  let rect = info[wid]?.frame, let target = info[id]?.frame, rect.intersects(target)
            else { return nil }
            return wid
        })
        let ordered = ranks.keys.sorted { ranks[$0]! < ranks[$1]! }.compactMap { info[$0] }
        let moves = Self.plan(ordered: ordered, tiles: [id], floats: candidates)
        guard !moves.isEmpty else { return }
        lastRepair = now
        HyprVVerifyOrder(nil)
        // No asynchronous gap between fronting the covered batch and returning
        // keyboard ownership. Never AXRaise the tile in the final handoff.
        var changed = false
        for move in moves.reversed() {
            guard let entry = floats.first(where: { $0.windowId == Int(move.window) }) else { continue }
            if controller.performWindowFronting(entry) { changed = true }
        }
        if changed {
            controller.windowFocusOperations.focusSpecificWindow(token.pid, id, reference.element)
        }
    }

    private func update(_ controller: WMController) {
        guard controller.automationRefusal == nil, !controller.isLockScreenActive,
              !controller.isSystemModalFocusActive,
              !controller.hasStartedServices || !controller.isFrontmostAppLockScreen(),
              !controller.layoutRefreshController.workspaceSwipe.hasPresentation else { return }

        let manager = controller.workspaceManager
        let workspaces = manager.visibleWorkspaceIds().compactMap { id -> ([WindowState], [WindowState])? in
            let tiles = manager.tiledEntries(in: id).filter { controller.isManagedWindowDisplayable($0) }
            let floats = manager.floatingEntries(in: id).filter { manager.isFloatingWindowDisplayable($0) }
            return tiles.isEmpty || floats.isEmpty ? nil : (tiles, floats)
        }
        guard !workspaces.isEmpty else { return }

        let sky = SkyLight.shared
        let ranks = sky.onScreenWindowRanksFrontToBack()
        guard let info = sky.queryWindowInfo(windowIds: Set(ranks.keys)) else { return }
        let ordered = ranks.keys.sorted { ranks[$0, default: 0] < ranks[$1, default: 0] }.compactMap { info[$0] }

        func matchingIDs(_ entries: [WindowState]) -> Set<UInt32> {
            Set(entries.compactMap { entry -> UInt32? in
                guard let id = UInt32(exactly: entry.windowId), info[id]?.pid == entry.pid else { return nil }
                return id
            })
        }

        let groups = workspaces.map { (matchingIDs($0.0), matchingIDs($0.1)) }
        let moves = groups.flatMap { tiles, floats in
            Self.plan(ordered: ordered, tiles: tiles, floats: floats)
        }
        // Order notifications from our transaction can arrive even when WindowServer
        // rejects a move. Retry it on a new focus, activation or pointer event.
        attempted.formIntersection(moves)
        let outstanding = moves.filter { !attempted.contains($0) }
        guard !outstanding.isEmpty else { return }
        let tiles = Set(outstanding.map(\.tile)).map { String($0) }.joined(separator: ",")
        let floats = outstanding.map { String($0.window) }.joined(separator: ",")
        // A correctly stacked frontmost panel may own focus while another
        // float is covered. Include it for validation, never as a raise target.
        let eligible = Self.focusOwners(for: outstanding, groups: groups)
        let owners = eligible.map { String($0) }.joined(separator: ",")
        HyprVVerifyOrder("order:" + tiles + ":" + floats + ":" + owners)
        attempted.formUnion(outstanding)
        _ = sky.withTransaction { transaction in
            for move in outstanding {
                sky.transactions.transactionOrderWindow(transaction, move.window, SkyLightWindowOrder.above.rawValue, move.tile)
            }
        }
    }

    nonisolated static func focusOwners(
        for moves: [Move], groups: [(Set<UInt32>, Set<UInt32>)]
    ) -> Set<UInt32> {
        var owners = Set<UInt32>()
        for (tiles, floats) in groups where moves.contains(where: {
            tiles.contains($0.tile) && floats.contains($0.window)
        }) {
            owners.formUnion(tiles)
            owners.formUnion(floats)
        }
        return owners
    }

    nonisolated static func plan(
        ordered: [WindowServerInfo],
        tiles: Set<UInt32>,
        floats: Set<UInt32>
    ) -> [Move] {
        let parents = Set(ordered.lazy.map(\.parentId).filter { $0 != 0 })
        var firstTileByLevel: [Int32: UInt32] = [:]
        var moves: [Move] = []
        for window in ordered {
            guard !window.hasModalTag, !window.hasParentWindow else { continue }
            if tiles.contains(window.id) {
                if firstTileByLevel[window.level] == nil {
                    firstTileByLevel[window.level] = window.id
                }
            } else if floats.contains(window.id), !parents.contains(window.id),
                      let tile = firstTileByLevel[window.level] {
                // Inserting each float directly above the tile preserves their front-to-back order.
                moves.append(Move(window: window.id, tile: tile))
            }
        }
        return moves
    }
}
