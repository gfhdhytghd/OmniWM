// SPDX-License-Identifier: GPL-2.0-only
import AppKit

// Keep the system hit regions. Even a third-party status item with custom
// modifier-click or drag behavior continues receiving its original events.
struct HyprVStatusSlot: Equatable, Sendable {
    let frame: CGRect
    let pid: pid_t
    let identifier: String
    let label: String
    let value: String

    var isActivity: Bool { identifier.hasPrefix("live-activity-pill-") }
    var isClock: Bool { identifier.hasSuffix(".clock") }
    var symbol: String? {
        if identifier.hasPrefix("av-module-pill-") { return "video.fill" }
        switch identifier.lowercased().split(separator: ".").last {
        case "wifi": return label.contains("未接入") || label.contains("关闭") ? "wifi.slash" : "wifi"
        case "battery":
            if value.contains("正在充电") || value.lowercased().contains("charging") { return "battery.100.bolt" }
            let percent = Int(value.prefix(while: { $0.isNumber })) ?? 100
            return "battery.\(min(4, max(0, (percent + 12) / 25)) * 25)"
        case "controlcenter": return "switch.2"
        case "focusmode": return "moon.fill"
        case "volume", "sound": return "speaker.wave.2.fill"
        case "display": return "display"
        case "bluetooth": return "wave.3.right"
        case "spotlight": return "magnifyingglass"
        case "menu-bar-overflow-indicator": return "chevron.left.2"
        case "menu-bar-overflow-indicator-expanded": return "chevron.right.2"
        default: return nil
        }
    }

    nonisolated static func snapshot() -> [Self] {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent")
            .first?.processIdentifier else { return [] }
        let tree = NativeMenuBarOverflow.Tree<AXUIElement>.live(pid: agent)
        let keys = [kAXRoleAttribute, kAXIdentifierAttribute, kAXDescriptionAttribute,
                    kAXValueAttribute, kAXChildrenAttribute] as CFArray
        var slots: [Self] = []
        func visit(_ element: AXUIElement, depth: Int) {
            guard depth <= 3 else { return }
            var owner: pid_t = 0
            var values: CFArray?
            guard AXUIElementGetPid(element, &owner) == .success,
                  AXUIElementCopyMultipleAttributeValues(MenuBarItemLocator.bounded(element), keys, [], &values) == .success,
                  let fields = values as? [Any], fields.count == 5 else { return }
            let role = fields[0] as? String ?? ""
            let id = fields[1] as? String ?? ""
            if owner == agent && role == kAXGroupRole && id.isEmpty {
                for child in fields[4] as? [AXUIElement] ?? [] { visit(child, depth: depth + 1) }
                return
            }
            guard let frame = tree.frame(element), frame.width >= 8, frame.height > 0, frame.height <= 48 else { return }
            let label = fields[2] as? String ?? ""
            let value = id.hasSuffix(".battery") || id.hasSuffix(".clock") ? fields[3] as? String ?? "" : ""
            // Retain only the fields needed for rendering, never app tooltip contents.
            let description = owner == agent || label.contains("拼音") || label == "ABC" ? label : ""
            slots.append(Self(frame: frame, pid: owner, identifier: id, label: description, value: value))
        }
        for window in tree.menuBars() {
            for item in tree.children(window) { visit(item, depth: 1) }
        }
        return slots.sorted { $0.frame.minX < $1.frame.minX }
    }

    static func extras(_ slots: [Self], in region: CGRect) -> [Self] {
        guard let arrow = slots.first(where: {
            $0.identifier == "menu-bar-overflow-indicator" && region.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
        }) else { return [] }
        return slots.filter {
            $0.identifier.isEmpty && region.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) && $0.frame.midX < arrow.frame.maxX
        }
    }

    static func visible(_ slots: [Self], in region: CGRect) -> [Self] {
        let bar = slots.filter { region.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        // macOS stacks collapsed extras underneath the overflow chevron.
        let edge = bar.first { $0.identifier == "menu-bar-overflow-indicator" }?.frame.maxX
        return bar.filter { slot in
            if slot.isActivity { return false }
            guard let edge, slot.identifier.isEmpty else { return true }
            return slot.frame.midX >= edge
        }
    }
}

@MainActor
private final class HyprVStatusView: NSView {
    var slots: [HyprVStatusSlot] = []
    var apple = false
    private let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日 EEE  HH:mm"
        return formatter
    }()

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        if apple {
            drawSymbol("apple.logo", in: bounds.offsetBy(dx: 5, dy: 0), size: 16)
            return
        }
        guard let window else { return }
        for slot in slots where !slot.isActivity {
            let cell = CGRect(x: slot.frame.minX - window.frame.minX, y: 0,
                              width: slot.frame.width, height: bounds.height)
            guard cell.intersects(bounds) else { continue }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: cell).addClip()
            defer { NSGraphicsContext.restoreGraphicsState() }
            if slot.isClock {
                drawText(slot.value.isEmpty ? clock.string(from: Date()) : slot.value, in: cell, size: 13)
            } else if let icon = slot.symbol {
                drawSymbol(icon, in: cell, size: icon.hasPrefix("battery") ? 17 : 14)
                if slot.identifier.hasPrefix("av-module-pill-") {
                    NSColor.systemBlue.setFill()
                    NSBezierPath(ovalIn: CGRect(x: cell.midX + 10, y: cell.midY + 5, width: 5, height: 5)).fill()
                }
            } else if slot.label.contains("拼音") || slot.label.contains("输入法") {
                drawText("拼", in: cell, size: 13)
            } else if slot.label == "ABC" || slot.label.contains("U.S.") {
                drawText("ABC", in: cell, size: 10)
            } else if let app = NSRunningApplication(processIdentifier: slot.pid),
                      let icon = app.icon, app.bundleIdentifier != "com.apple.MenuBarAgent" {
                let side = min(18, cell.width - 2)
                icon.draw(in: CGRect(x: cell.midX - side / 2, y: cell.midY - side / 2, width: side, height: side))
            } else {
                drawSymbol("circle.grid.2x2.fill", in: cell, size: 13)
            }
        }
    }

    private func drawText(_ text: String, in cell: CGRect, size: CGFloat) {
        let font = NSFont.systemFont(ofSize: size, weight: .medium)
        let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let measured = string.size()
        if measured.width > cell.width - 2, size > 10 {
            drawText(text, in: cell, size: size - 1)
            return
        }
        string.draw(at: CGPoint(x: cell.midX - measured.width / 2, y: cell.midY - measured.height / 2))
    }

    private func drawSymbol(_ name: String, in cell: CGRect, size: CGFloat) {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
            .applying(.init(paletteColors: [.white]))
        guard let icon = (NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil))?
            .withSymbolConfiguration(configuration) else { return }
        let extent = icon.size
        icon.draw(in: CGRect(x: cell.midX - extent.width / 2, y: cell.midY - extent.height / 2,
                             width: extent.width, height: extent.height))
    }
}

@MainActor
private final class HyprVTrayButton: NSView {
    var slots: [HyprVStatusSlot] = []
    private var shown: [HyprVStatusSlot] = []
    private var selection: HyprVStatusSlot?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) { mouseDown(with: event) }
    override func mouseDown(with event: NSEvent) {
        guard let window, shown.isEmpty else { return }
        shown = slots
        defer { shown = []; selection = nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let icons = NSStackView()
        icons.orientation = .horizontal
        icons.spacing = 3
        icons.edgeInsets = NSEdgeInsets(top: 3, left: 7, bottom: 3, right: 7)
        for (index, slot) in shown.enumerated() {
            guard let app = NSRunningApplication(processIdentifier: slot.pid), !app.isTerminated,
                  let image = app.icon?.copy() as? NSImage else { continue }
            let title = app.localizedName ?? app.bundleIdentifier ?? "Application"
            image.size = NSSize(width: 24, height: 24)
            let button = NSButton(image: image, target: self, action: #selector(choose(_:)))
            button.tag = index
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.showsBorderOnlyWhileMouseInside = true
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.widthAnchor.constraint(equalToConstant: 32).isActive = true
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
            icons.addArrangedSubview(button)
        }
        guard !icons.arrangedSubviews.isEmpty else { return }
        let item = NSMenuItem()
        icons.setFrameSize(icons.fittingSize)
        item.view = icons
        menu.addItem(item)
        menu.appearance = NSAppearance(named: .darkAqua)
        trackingMenu = menu
        defer { trackingMenu = nil }
        menu.popUp(positioning: nil, at: CGPoint(x: window.frame.midX - menu.size.width / 2,
                                                y: window.frame.minY), in: nil)
        guard let slot = selection else { return }
        Task.detached(priority: .userInitiated) {
            // Resolve the selected app again. All collapsed icons overlap, so
            // injecting a coordinate click could activate a different app.
            let index = MenuBarItemLocator.HostedItemIndex()
            guard let items = index.items(for: slot.pid) else { return }
            let matches = items.filter { $0.frame == slot.frame }
            guard let item = matches.count == 1 ? matches.first : (items.count == 1 ? items.first : nil) else { return }
            let element = MenuBarItemLocator.bounded(item.element)
            if AXUIElementPerformAction(element, kAXPressAction as CFString) == .actionUnsupported {
                AXUIElementPerformAction(element, kAXShowMenuAction as CFString)
            }
        }
    }

    private weak var trackingMenu: NSMenu?

    @objc private func choose(_ item: NSButton) {
        if shown.indices.contains(item.tag) { selection = shown[item.tag] }
        trackingMenu?.cancelTracking()
    }
}

@MainActor
final class HyprVStatusRail {
    private let tray = HyprVTrayButton()
    private lazy var trigger: NSPanel = {
        let button = Self.panel(tray)
        button.isOpaque = false
        button.backgroundColor = .clear
        button.ignoresMouseEvents = false
        button.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        return button
    }()
    private let apple = HyprVStatusView()
    private let status = HyprVStatusView()
    private lazy var leading = Self.panel(apple)
    private lazy var trailing = Self.panel(status)
    private var pending: Task<Void, Never>?
    private var nextRead: TimeInterval = 0
    private var misses = 0
    private let overflow = NativeMenuBarOverflowWatcher()

    init() {
        overflow.onChange = { [weak self] in self?.nextRead = 0 }
    }

    private static func panel(_ view: NSView) -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = true
        panel.backgroundColor = .black
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.contentView = view
        return panel
    }

    func hide() {
        overflow.setActive(false)
        pending?.cancel()
        pending = nil
        if trigger.isVisible { trigger.orderOut(nil) }
        if leading.isVisible { leading.orderOut(nil) }
        if trailing.isVisible { trailing.orderOut(nil) }
        nextRead = 0
    }

    func refresh(area: CGRect, screen: CGRect) {
        overflow.setActive(true)
        apple.apple = true
        let first = CGRect(x: screen.minX, y: area.minY, width: area.minX - screen.minX, height: area.height)
        if leading.frame != first { leading.setFrame(first, display: true) }
        if !leading.isVisible { leading.orderFrontRegardless() }
        let now = ProcessInfo.processInfo.systemUptime
        guard pending == nil, now >= nextRead else { return }
        nextRead = now + (overflow.overflow.itemFrames.isEmpty ? 1 : 0.25)
        let frame = CGRect(x: area.maxX, y: area.minY, width: screen.maxX - area.maxX, height: area.height)
        let native = ScreenCoordinateSpace.toWindowServer(rect: frame)
        pending = Task { [weak self] in
            let all = await Task.detached(priority: .utility) { HyprVStatusSlot.snapshot() }.value
            guard !Task.isCancelled, let self else { return }
            pending = nil
            let slots = HyprVStatusSlot.visible(all, in: native)
            guard slots.contains(where: { $0.isClock }) else {
                misses += 1
                if misses >= 2 { trailing.orderOut(nil); trigger.orderOut(nil) }
                return
            }
            misses = 0
            if status.slots != slots || trailing.frame != frame {
                status.slots = slots
                trailing.setFrame(frame, display: false)
                status.needsDisplay = true
            }
            if !trailing.isVisible { trailing.orderFrontRegardless() }
            tray.slots = HyprVStatusSlot.extras(all, in: native)
            if !tray.slots.isEmpty, let arrow = slots.first(where: { $0.identifier == "menu-bar-overflow-indicator" }) {
                let hit = CGRect(x: arrow.frame.minX - 3, y: area.minY,
                                 width: arrow.frame.width + 6, height: area.height)
                if trigger.frame != hit { trigger.setFrame(hit, display: false) }
                if !trigger.isVisible { trigger.orderFrontRegardless() }
            } else if trigger.isVisible {
                trigger.orderOut(nil)
            }
        }
    }
}
