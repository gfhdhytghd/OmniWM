// SPDX-License-Identifier: GPL-2.0-only
import AppKit
import HyprVInput
import QuartzCore

@MainActor
private final class FloatPanel: NSPanel {
    var reveal: (() -> Void)?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func mouseDown(with event: NSEvent) { reveal?() }
    override func mouseMoved(with event: NSEvent) { reveal?() }
    override func scrollWheel(with event: NSEvent) { reveal?() }
    override func rightMouseDown(with event: NSEvent) { reveal?() }
}

@MainActor
final class HyprVFloatingPreview {
    static let shared = HyprVFloatingPreview()
    private var panels: [WindowToken: FloatPanel] = [:]
    private var pending: Task<Void, Never>?
    private lazy var capture: OverviewThumbnailCapture = {
        let stream = OverviewThumbnailCapture()
        stream.onPreview = { [weak self] handle, frame in
            guard let panel = self?.panels[handle.token], let frame else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.contentView?.layer?.contents = frame.surface
            panel.contentView?.layer?.contentsRect = frame.contentsRect
            CATransaction.commit()
        }
        return stream
    }()

    func refresh(_ controller: WMController) {
        guard HyprVEnabled() else { return }
        pending?.cancel()
        pending = Task { @MainActor [weak controller] in
            try? await Task.sleep(for: .milliseconds(48))
            guard !Task.isCancelled, let controller else { return }
            self.update(controller)
        }
    }

    func resolveDrag(_ number: Int) -> Int {
        guard let (token, panel) = panels.first(where: { $0.value.windowNumber == number }) else { return number }
        panel.reveal?()
        return token.windowId
    }

    func clear() {
        pending?.cancel()
        guard !panels.isEmpty else { return }
        for panel in panels.values {
            SurfaceCoordinator.shared.unregister(id: "hyprv-float-\(panel.windowNumber)")
            panel.orderOut(nil)
        }
        panels.removeAll()
        capture.clear()
    }

    private func update(_ wm: WMController) {
        let manager = wm.workspaceManager
        guard wm.automationRefusal == nil, !wm.isLockScreenActive, !wm.isSystemModalFocusActive,
              !wm.layoutRefreshController.workspaceSwipe.hasPresentation,
              ScreenCapturePermissionMonitor.shared.isGranted,
              let workspace = wm.interactionWorkspaceProjection().workspace?.id,
              let focused = manager.nativeManagedFocusToken,
              let current = manager.entry(for: focused),
              current.workspaceId == workspace,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == current.pid,
              let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]]
        else { clear(); return }
        let tiles = Set(manager.tiledEntries(in: workspace).map(\.windowId))
        var covering: [CGRect] = []
        var wants: [OverviewPreviewRequest] = []
        var order: [FloatPanel] = []
        for row in rows {
            guard row["kCGWindowLayer"] as? Int == 0, let id = row["kCGWindowNumber"] as? Int,
                  let bounds = row["kCGWindowBounds"] as? [String: Any],
                  let box = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
            if tiles.contains(id) { covering.append(box); continue }
            guard id != current.windowId, covering.contains(where: { $0.intersects(box) }),
                  let entry = manager.entry(forWindowId: id), entry.workspaceId == workspace,
                  let owner = row["kCGWindowOwnerPID"] as? Int, Int(entry.pid) == owner,
                  manager.isFloatingWindowDisplayable(entry), entry.target.hostedMetadata == nil,
                  let handle = manager.handle(for: entry.token) else { continue }
            let rect = ScreenCoordinateSpace.toAppKit(rect: box)
            guard NSScreen.screens.contains(where: { $0.visibleFrame.contains(CGPoint(x: rect.midX, y: rect.midY)) }) else { continue }
            let token = entry.token
            let panel: FloatPanel
            if let existing = panels[token] { panel = existing }
            else {
                guard let image = SkyLight.shared.swipeWindowImage(id) else { continue }
                panel = FloatPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered, defer: false)
                panel.isReleasedWhenClosed = false
                panel.animationBehavior = .none
                panel.level = .floating
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hidesOnDeactivate = false
                panel.acceptsMouseMovedEvents = true
                panel.hasShadow = true
                panel.collectionBehavior = [.transient, .ignoresCycle]
                panel.contentView?.wantsLayer = true
                panel.contentView?.layer?.contents = image
                panel.contentView?.layer?.cornerRadius = 14
                panel.contentView?.layer?.masksToBounds = true
                panel.contentView?.layer?.borderWidth = 2
                panel.contentView?.layer?.borderColor = NSColor.gray.withAlphaComponent(0.7).cgColor
                panel.reveal = { [weak wm, weak self] in
                    guard let wm, wm.isManagedWindowDisplayable(token),
                          wm.interactionWorkspaceProjection().workspace?.id == workspace else { return }
                    if let hidden = self?.panels.removeValue(forKey: token) {
                        SurfaceCoordinator.shared.unregister(id: "hyprv-float-\(hidden.windowNumber)")
                        hidden.orderOut(nil)
                    }
                    wm.focusWindow(token)
                    self?.refresh(wm)
                }
                panels[token] = panel
                SurfaceCoordinator.shared.register(window: panel, id: "hyprv-float-\(panel.windowNumber)",
                    policy: SurfacePolicy(kind: .niriEdgePicture, hitTestPolicy: .interactive,
                        capturePolicy: .excluded, suppressesManagedFocusRecovery: false))
            }
            if panel.frame != rect { panel.setFrame(rect, display: true) }
            order.append(panel)
            wants.append(WorkspaceSwipePreview.Item(handle: handle, frame: rect).captureRequest(backingScale: panel.backingScaleFactor))
        }
        let kept = Set(wants.map(\.token))
        for token in Array(panels.keys) where !kept.contains(token) {
            if let panel = panels.removeValue(forKey: token) {
                SurfaceCoordinator.shared.unregister(id: "hyprv-float-\(panel.windowNumber)")
                panel.orderOut(nil)
            }
        }
        for panel in order.reversed() {
            if current.mode == .floating {
                panel.level = .normal
                panel.order(.below, relativeTo: current.windowId)
            } else {
                panel.level = .floating
                if !panel.isVisible { panel.orderFrontRegardless() }
            }
        }
        if wants.isEmpty { capture.clear() }
        else { capture.reconcile(represented: Set(wants.map(\.handle)), visible: wants) }
    }
}
