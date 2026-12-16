// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import HyprVInput
import QuartzCore

/// AX clients acknowledge positions independently. Present the layout's frames
/// together until the clients catch up, without taking focus or intercepting input.
@MainActor
final class HyprVScrollStrip {
    static let shared = HyprVScrollStrip()
    private let backdrop = WorkspaceSwipeBackdrop()
    private var panel: WorkspaceSwipePreviewPanel?
    private var layers: [WindowToken: CALayer] = [:]
    private var workspace: WorkspaceDescriptor.ID?
    private var expiry: Task<Void, Never>?
    private var refused = false

    func clear() {
        expiry?.cancel()
        expiry = nil
        panel?.orderOut(nil)
        panel = nil
        workspace = nil
        layers.removeAll()
        refused = false
    }

    func draw(_ wm: WMController, engine: NiriLayoutEngine, ws: WorkspaceDescriptor.ID,
              monitor: Monitor, moving: Bool) {
        guard HyprVEnabled() else { return }
        if workspace != ws { clear() }
        guard moving || panel != nil else { refused = false; return }
        guard !refused, !wm.isLockScreenActive, !wm.isSystemModalFocusActive, wm.automationRefusal == nil,
              !wm.layoutRefreshController.workspaceSwipe.hasPresentation,
              !wm.mouseEventHandler.state.gestureOwnsWindowInteraction,
              ScreenCapturePermissionMonitor.shared.isGranted,
              let windows = engine.root(for: ws)?.allWindows else { clear(); return }
        let area = wm.niriWorkingFrame(for: monitor)
        let tiles = windows.compactMap { node -> (WindowToken, CGRect)? in
            guard let frame = node.renderedFrame, !node.isFullscreen,
                  frame.intersection(area).width > 2,
                  wm.workspaceManager.entry(for: node.token)?.mode == .tiling else { return nil }
            return (node.token, frame)
        }
        guard tiles.count >= 2, tiles.allSatisfy({ $0.1.height > 1 }) else { clear(); return }
        // Restrict the cover to the occupied strip. Leave other displays, menu and Dock alone.
        let rect = area.intersection(tiles.reduce(CGRect.null) { $0.union($1.1) }.insetBy(dx: -2, dy: -2))
        guard !rect.isEmpty else { clear(); return }
        let host: WorkspaceSwipePreviewPanel
        if let panel { host = panel }
        else {
            guard let image = backdrop.image(for: monitor) else { return }
            host = WorkspaceSwipePreviewPanel(frame: rect, waitingFor: [])
            host.level = .normal
            host.collectionBehavior = [.transient, .ignoresCycle]
            host.contentView?.wantsLayer = true
            let wall = CALayer()
            wall.contents = image
            wall.contentsGravity = .resizeAspectFill
            host.contentView?.layer?.addSublayer(wall)
            panel = host
            workspace = ws
        }
        guard let root = host.contentView?.layer else { clear(); return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if host.frame != rect { host.setFrame(rect, display: false) }
        root.sublayers?.first?.frame = monitor.frame.offsetBy(dx: -rect.minX, dy: -rect.minY)
        for (token, layer) in layers { layer.isHidden = !tiles.contains { $0.0 == token } }
        for (token, frame) in tiles {
            let layer: CALayer
            if let cached = layers[token] {
                guard cached.bounds.size == frame.size else { clear(); refused = true; workspace = ws; return }
                layer = cached
            }
            else {
                guard let image = SkyLight.shared.scrollBackingImage(token.windowId, size: frame.size, scale: monitor.backingScale) else {
                    clear()
                    refused = true
                    workspace = ws
                    return
                }
                layer = CALayer()
                layer.contentsScale = monitor.backingScale
                layer.contentsGravity = .center
                layer.contents = image
                layer.masksToBounds = true
                layer.cornerRadius = 16
                layer.borderWidth = 2
                root.addSublayer(layer)
                layers[token] = layer
            }
            let active = token == wm.workspaceManager.renderableFocusToken
            layer.borderColor = active ? NSColor(srgbRed: 0.804, green: 0.839, blue: 0.957, alpha: 1).cgColor
                : NSColor(white: 0.35, alpha: 0.67).cgColor
            layer.frame = frame.offsetBy(dx: -rect.minX, dy: -rect.minY)
        }
        if !host.isVisible {
            let floats = wm.workspaceManager.floatingEntries(in: ws).filter { wm.workspaceManager.isFloatingWindowDisplayable($0) }
            if let front = floats.first {
                host.order(.below, relativeTo: front.windowId)
            } else { host.orderFrontRegardless() }
        }
        expiry?.cancel()
        expiry = Task { @MainActor [weak self] in
            do {
                if moving { try await Task.sleep(for: .milliseconds(150)) }
                else {
                    for _ in 0..<10 {
                        try await Task.sleep(for: .milliseconds(10))
                        if tiles.allSatisfy({ token, frame in
                            guard let actual = SkyLight.shared.currentWindowBounds(UInt32(token.windowId)) else { return true }
                            return abs(actual.minX - frame.minX) < 2
                        }) { break }
                    }
                }
                try Task.checkCancellation()
                self?.clear()
            } catch {}
        }
    }
}
