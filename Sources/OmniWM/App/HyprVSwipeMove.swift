// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import HyprVInput

@MainActor
final class HyprVSwipeMove {
    static let shared = HyprVSwipeMove()
    private var target: WindowHandle?
    private weak var node: NiriWindow?
    private var origin = CGPoint.zero
    private var scale = CGSize.zero
    private var travel = CGPoint.zero

    static func direction(for travel: CGPoint) -> Direction? {
        guard max(abs(travel.x), abs(travel.y)) > 0.035 else { return nil }
        if abs(travel.y) > abs(travel.x) { return travel.y > 0 ? .up : .down }
        return travel.x > 0 ? .right : .left
    }

    private var lastDraw = 0.0

    func handle(_ wm: WMController, phase: Int32, x: Double, y: Double) {
        let manager = wm.workspaceManager
        if phase == 6 {
            guard wm.automationRefusal == nil, !wm.isSystemModalFocusActive,
                  !wm.mouseEventHandler.state.gestureOwnsWindowInteraction,
                  let token = manager.nativeManagedFocusToken, let entry = manager.entry(for: token),
                  wm.isManagedWindowDisplayable(entry), entry.target.hostedMetadata?.role.parent == nil,
                  let box = SkyLight.shared.currentWindowBounds(UInt32(entry.windowId)),
                  let monitor = manager.monitor(for: entry.workspaceId) else { return }
            node = entry.mode == .tiling ? wm.niriEngine?.findNode(for: token, in: entry.workspaceId) : nil
            guard entry.mode == .floating || node?.isFullscreen == false else { return }
            origin = box.origin
            scale = monitor.frame.size
            travel = .zero
            lastDraw = 0
            target = manager.handle(for: token)
            return
        }
        guard let target else { return }
        let active = manager.nativeManagedFocusToken == target.id && wm.automationRefusal == nil &&
            !wm.isSystemModalFocusActive && manager.handle(for: target.id) === target
        let ending = phase != 7 || !active
        defer {
            if ending {
                node?.gestureDisplacement = .zero
                self.target = nil
                node = nil
            }
        }
        guard let entry = manager.entry(for: target.id) else { return }
        let ws = entry.workspaceId
        let dx = x * scale.width * 1.5, dy = y * scale.height * 1.5
        guard let node else {
            if !ending, entry.mode == .floating, let element = entry.axRef?.element {
                HyprVSlideFloat(Unmanaged.passUnretained(element).toOpaque(), origin.x + dx, origin.y - dy)
            }
            return
        }
        if !ending {
            // Decide on the raw trackpad axes before display scaling and animation clamping.
            travel = CGPoint(x: x, y: y)
            let now = CACurrentMediaTime()
            guard now - lastDraw >= 0.0075 else { return }
            lastDraw = now
            node.gestureDisplacement = CGPoint(x: min(100, max(-100, dx / 2)), y: min(100, max(-100, dy / 2)))
            wm.layoutRefreshController.requestImmediateRelayout(reason: .interactiveGesture, affectedWorkspaceIds: [ws])
            return
        }
        let delta = node.gestureDisplacement
        node.gestureDisplacement = .zero
        // The column transfer spring adds its displacement to the current offset.
        // Seed it with the exact position displayed when the fingers lifted.
        node.animateMoveFrom(displacement: delta, clock: nil, animated: true)
        let handler = wm.niriLayoutHandler
        if active, phase == 8, let direction = Self.direction(for: travel) {
            let outcome = handler.moveWindow(handle: target, direction: direction)
            handler.commitNormalStructuralMutation(outcome)
            if case .changed = outcome { return }
        }
        if let engine = wm.niriEngine {
            handler.startScrollAnimationIfNeeded(for: ws, state: manager.niriViewportState(for: ws), engine: engine)
        }
        handler.requestLayoutCommandRelayout(in: ws)
    }
}
