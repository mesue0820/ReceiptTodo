import AppKit
import SwiftUI

enum ReceiptLayoutMetrics {
    @MainActor
    static func maxTodoListHeight(for screen: NSScreen? = nil) -> CGFloat {
        let visibleHeight = (screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.height ?? 860
        // Keep visible receipt comfortably bounded on desktop; scroll smoothly once tasks exceed ~5–6 rows
        if visibleHeight < 780 {
            return max(172, visibleHeight - 540)
        }
        return 236
    }
}

final class FloatingReceiptPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.isFloatingPanel = true
        self.becomesKeyOnlyIfNeeded = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        // Lock hanging paper body completely stationary so dragging todos/groups NEVER drags the window!
        // Window movement is handled explicitly by the top metallic bezel & DAILY RECEIPT header.
        self.isMovableByWindowBackground = false
        self.hidesOnDeactivate = false
        self.animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard let visible = (screen ?? self.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else {
            return frameRect
        }
        var r = frameRect
        let margin: CGFloat = 8
        // Always prevent the top metallic bezel from sliding behind the macOS menu bar
        if r.maxY > visible.maxY - margin {
            r.origin.y = visible.maxY - margin - r.height
        }
        return r
    }
}

/// Borderless transparent floating panel that presents the torn-off shareable check-in poster directly on screen.
final class SharePosterPanel: NSPanel {
    var onEscapeClose: (() -> Void)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.isMovableByWindowBackground = true
        self.hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscapeClose?()
    }
}

/// Borderless warm minimalist floating card panel for the Image-1 style Settings window.
final class SettingsCardPanel: NSPanel {
    var onEscapeClose: (() -> Void)?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = false
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.isMovableByWindowBackground = true
        self.hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscapeClose?()
    }
}

@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    let panel: FloatingReceiptPanel
    private let store: TodoStore
    private var hostingView: NSHostingView<RootWidgetView>
    private var settingsWindow: NSWindow?
    private var shareWindow: NSWindow?

    private let anchorEdgeXKey = "ReceiptTodo.AnchorEdgeX"
    private let anchorTopYKey = "ReceiptTodo.AnchorTopY"
    private let anchorLeftKey = "ReceiptTodo.AnchorIsLeft"

    private let collapsedSize = CGSize(width: 266, height: 96)
    private let expandedWidth: CGFloat = 394
    private var isProgrammaticResize = false

    // AppKit screen-space hover tracker (zero SwiftUI resize-bounce!)
    private var hoverPollTimer: Timer?
    private var localClickMonitor: Any?
    private var hoverEnterTimestamp: TimeInterval?
    private var hoverLeaveTimestamp: TimeInterval?
    private var hoverExpandedAt: TimeInterval = 0
    private var requireExitBeforeHoverExpand: Bool = false

    init(store: TodoStore) {
        self.store = store
        let rootView = RootWidgetView(store: store, speech: store.speechService)
        self.hostingView = NSHostingView(rootView: rootView)
        self.hostingView.wantsLayer = true
        self.hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        let initialSize = CGSize(width: 394, height: 560)
        let initialFrame = Self.defaultFrame(for: initialSize)
        self.panel = FloatingReceiptPanel(contentRect: initialFrame)
        self.panel.contentView = hostingView

        super.init()

        self.panel.delegate = self
        self.panel.level = store.settings.alwaysOnTop ? .floating : .normal

        store.onWindowLayoutChange = { [weak self] animated in
            self?.updatePanelSize(animated: animated)
        }
        store.onAlwaysOnTopChange = { [weak self] alwaysOnTop in
            self?.panel.level = alwaysOnTop ? .floating : .normal
        }
        store.onHoverPreferenceChange = { [weak self] enabled in
            self?.configureHoverTracking(enabled: enabled)
        }
        store.onManualCollapse = { [weak self] in
            self?.requireExitBeforeHoverExpand = true
            self?.hoverEnterTimestamp = nil
            self?.hoverLeaveTimestamp = nil
        }
        store.onOpenSettings = { [weak self] in
            self?.showSettingsWindow()
        }
        store.onResetPosition = { [weak self] in
            self?.resetToDefaultCorner()
        }
        store.onShowShareCard = { [weak self] receipt, streak, canUndo in
            self?.showShareWindow(receipt: receipt, streakDays: streak, canUndoTearOff: canUndo)
        }
        store.onCloseShareCard = { [weak self] in
            self?.shareWindow?.close()
            self?.shareWindow = nil
        }

        restoreAnchorOrDefault()
        updatePanelSize(animated: false)
        setupAppResignObservers()
        setupScreenChangeObservers()
        configureHoverTracking(enabled: store.settings.hoverAutoExpand)
    }

    // MARK: - Screen Layout Safety

    private func setupScreenChangeObservers() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensurePanelOnVisibleScreen(animated: false)
            }
        }
    }

    private func ensurePanelOnVisibleScreen(animated: Bool) {
        let current = panel.frame
        let clamped = clampFrameToVisibleScreen(current)
        if abs(clamped.origin.x - current.origin.x) > 0.5
            || abs(clamped.origin.y - current.origin.y) > 0.5
            || abs(clamped.size.height - current.size.height) > 0.5 {
            setPanelFrame(clamped, animated: animated)
            saveAnchor(from: clamped, isLeft: store.isAnchoredLeft)
        }
    }

    // MARK: - Rock-Solid AppKit Screen-Space Hover Auto-Expand (H1 Pin-on-Click / H3 Pure Dock)

    private func setupAppResignObservers() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.store.settings.hoverAutoExpand, self.store.isHoverPinned else { return }
                // If user switched to another app and mouse isn't over receipt, gently release pin
                let cushion = self.panel.frame.insetBy(dx: -28, dy: -28)
                if !cushion.contains(NSEvent.mouseLocation) {
                    self.store.unpinHoverExpanded()
                }
            }
        }
    }

    private func configureHoverTracking(enabled: Bool) {
        hoverPollTimer?.invalidate()
        hoverPollTimer = nil
        if let monitor = localClickMonitor {
            NSEvent.removeMonitor(monitor)
            localClickMonitor = nil
        }
        hoverEnterTimestamp = nil
        hoverLeaveTimestamp = nil
        requireExitBeforeHoverExpand = false

        guard enabled else {
            store.unpinHoverExpanded()
            return
        }

        // Pin open when user clicks inside the expanded receipt (when H1 hoverPinOnClick is enabled)
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self,
                      event.window === self.panel,
                      self.store.isExpanded,
                      self.store.settings.hoverAutoExpand,
                      self.store.settings.hoverPinOnClick else { return }
                // Only pin clicks below the top bezel bar (so clicking the top bezel collapse bar doesn't pin!)
                let clickYInPanel = event.locationInWindow.y
                let bezelBottomY = self.panel.frame.height - (PrinterSlotMetrics.bezelHeight + 10)
                if clickYInPanel < bezelBottomY {
                    self.store.pinHoverExpanded()
                }
            }
            return event
        }

        hoverPollTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateScreenSpaceHover()
            }
        }
    }

    private func hasVisibleAuxiliaryMenuOrWindow() -> Bool {
        if let sw = settingsWindow, sw.isVisible { return true }
        if let sh = shareWindow, sh.isVisible { return true }
        return NSApp.windows.contains { win in
            guard win.isVisible, win !== panel else { return false }
            let cls = String(describing: type(of: win))
            return cls.contains("Menu") || cls.contains("Popover") || win.level.rawValue > panel.level.rawValue
        }
    }

    private func evaluateScreenSpaceHover() {
        guard store.settings.hoverAutoExpand, panel.isVisible else { return }
        let mouse = NSEvent.mouseLocation
        let now = ProcessInfo.processInfo.systemUptime

        if !store.isExpanded {
            // Collapsed state: precise trigger area over metallic bezel + paper stub
            let triggerRect = panel.frame.insetBy(dx: 6, dy: 4)
            let insideTrigger = triggerRect.contains(mouse)

            if !insideTrigger {
                requireExitBeforeHoverExpand = false
                hoverEnterTimestamp = nil
                return
            }

            if requireExitBeforeHoverExpand || hasVisibleAuxiliaryMenuOrWindow() {
                return
            }

            if let enteredAt = hoverEnterTimestamp {
                // Anti-swipe dwell: must stay calmly over slot for 0.26s before expanding
                if now - enteredAt >= 0.26 {
                    hoverEnterTimestamp = nil
                    hoverLeaveTimestamp = nil
                    hoverExpandedAt = now
                    store.expandFromSlot(silent: true)
                }
            } else {
                hoverEnterTimestamp = now
            }
        } else {
            // Expanded state: generous +28pt invisible safety cushion around entire panel!
            let cushionRect = panel.frame.insetBy(dx: -28, dy: -28)
            let insideCushion = cushionRect.contains(mouse)

            if insideCushion
                || store.isHoverPinned
                || store.shouldPreventAutoCollapse
                || hasVisibleAuxiliaryMenuOrWindow() {
                hoverLeaveTimestamp = nil
                return
            }

            // Respect 0.80s post-expand cooldown so it NEVER bounces back immediately after opening!
            let effectiveStart = max(hoverLeaveTimestamp ?? now, hoverExpandedAt + 0.80)
            if hoverLeaveTimestamp == nil {
                hoverLeaveTimestamp = now
            }
            if now - effectiveStart >= 0.82 {
                hoverLeaveTimestamp = nil
                store.collapseToSlot(silent: true)
            }
        }
    }

    func show() {
        ensurePanelOnVisibleScreen(animated: false)
        panel.orderFrontRegardless()
    }

    func toggleVisibility() {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            ensurePanelOnVisibleScreen(animated: false)
            panel.orderFrontRegardless()
        }
    }

    func resetToDefaultCorner() {
        UserDefaults.standard.removeObject(forKey: anchorEdgeXKey)
        UserDefaults.standard.removeObject(forKey: anchorTopYKey)
        UserDefaults.standard.removeObject(forKey: anchorLeftKey)
        store.isAnchoredLeft = false

        let targetSize = desiredSize()
        let frame = Self.defaultFrame(for: targetSize)
        setPanelFrame(frame, animated: true)
        saveAnchor(from: frame, isLeft: false)
    }

    func updatePanelSize(animated: Bool) {
        let newSize = desiredSize()
        let oldFrame = panel.frame
        let topY = oldFrame.maxY

        // Pin LEFT edge when positioned on the left half of the screen;
        // pin RIGHT edge when positioned on the right half of the screen!
        let newOriginX: CGFloat = store.isAnchoredLeft
            ? oldFrame.minX
            : (oldFrame.maxX - newSize.width)

        var newFrame = NSRect(
            x: newOriginX,
            y: topY - newSize.height,
            width: newSize.width,
            height: newSize.height
        )
        newFrame = clampFrameToVisibleScreen(newFrame)

        guard abs(newFrame.width - oldFrame.width) > 0.5
            || abs(newFrame.height - oldFrame.height) > 0.5
            || abs(newFrame.origin.x - oldFrame.origin.x) > 0.5
            || abs(newFrame.origin.y - oldFrame.origin.y) > 0.5 else {
            return
        }

        setPanelFrame(newFrame, animated: animated)
    }

    private func setPanelFrame(_ frame: NSRect, animated: Bool) {
        isProgrammaticResize = true
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.isProgrammaticResize = false
                }
            })
        } else {
            panel.setFrame(frame, display: true)
            isProgrammaticResize = false
        }
    }

    private func desiredSize() -> CGSize {
        if !store.isExpanded {
            return collapsedSize
        }

        // Single-task Focus Lock Mode: high-urgency giant countdown black slip hanging from the metal slot!
        if store.focusedItem != nil {
            return CGSize(width: expandedWidth, height: 280)
        }

        // Right after tearing off today: compact serene NEXT ROLL stub (~252pt) instead of a huge blank form!
        if store.isShowingPostTearStub {
            return CGSize(width: expandedWidth, height: 252)
        }

        // Sleeker inline ghost composer + optional reminder strip + carry-over picker + Image-2 groups + subtasks
        // + 64pt transparent bottom runway (click-through on macOS) so gentle pull-down & drift-away tear never clips!
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visibleHeight = screen?.visibleFrame.height ?? 860
        let maxListHeight = ReceiptLayoutMetrics.maxTodoListHeight(for: screen)
        let baseHeight: CGFloat = (store.isViewingActiveDay ? 404 : 394) + 64
        let itemsCount = store.receipt.items.count
        let expandedSubtasks = store.receipt.items.reduce(0) { acc, item in
            acc + (item.isSubtasksCollapsed ? 0 : item.subtasks.count)
        }
        let groupHeaderCount = store.hasActiveCustomGroups ? (store.settings.customGroups.count + (store.visibleUngroupedItems.isEmpty ? 0 : 1)) : 0
        let visibleItemsInExpandedGroups: Int = {
            if !store.hasActiveCustomGroups { return itemsCount }
            var total = 0
            for g in store.settings.customGroups where !g.isCollapsed {
                total += max(1, store.items(inGroup: g.id).count)
            }
            if !store.settings.isUngroupedCollapsed {
                total += store.visibleUngroupedItems.count
            }
            return total
        }()
        let rawListHeight: CGFloat = (itemsCount == 0 && !store.hasActiveCustomGroups)
            ? 78
            : CGFloat(visibleItemsInExpandedGroups) * 42 + CGFloat(expandedSubtasks) * 24 + CGFloat(groupHeaderCount) * 32 + 16
        let listHeight: CGFloat = min(rawListHeight, maxListHeight)
        let reminderHeight: CGFloat = store.activeReminderItem == nil ? 0 : 114
        let rolloverHeight: CGFloat = {
            guard store.isViewingActiveDay, !store.carryOverCandidates.isEmpty else { return 0 }
            if store.isCarryOverPickerOpen {
                return min(CGFloat(store.carryOverCandidates.count) * 26 + 76, 176)
            }
            return 48
        }()
        // In-place voice recording expands by at most ~24pt compared to idle ghost row!
        let recordingHeight: CGFloat = (store.speechService.isRecording || store.isParsingVoice) ? 28 : 0
        let aiErrorHeight: CGFloat = store.aiErrorBanner == nil ? 0 : 122
        let toastHeight: CGFloat = store.toastMessage == nil ? 0 : 38
        // Circular overprint stamp overlays the bottom-right corner with zero extra vertical height!
        let pushFooterHeight: CGFloat = {
            if store.settings.pushUrgeEnabled && store.isViewingActiveDay && !store.receipt.items.isEmpty {
                return 22
            }
            return 0
        }()

        // Keep desktop footprint bounded and always comfortably inside the visible screen height
        let desktopCeiling = min(740, max(480, visibleHeight - 24))
        let totalHeight = min(
            max(baseHeight + listHeight + reminderHeight + rolloverHeight + recordingHeight + aiErrorHeight + toastHeight + pushFooterHeight, 488),
            desktopCeiling
        )
        return CGSize(width: expandedWidth, height: totalHeight)
    }

    func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticResize else { return }
        let rawFrame = panel.frame
        let clamped = clampFrameToVisibleScreen(rawFrame)
        if abs(clamped.origin.y - rawFrame.origin.y) > 1.0 {
            setPanelFrame(clamped, animated: false)
        }
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let isLeft: Bool
        if let visible = screen?.visibleFrame {
            isLeft = clamped.midX < visible.midX
        } else {
            isLeft = false
        }
        if store.isAnchoredLeft != isLeft {
            store.isAnchoredLeft = isLeft
        }
        saveAnchor(from: clamped, isLeft: isLeft)
    }

    private func saveAnchor(from frame: NSRect, isLeft: Bool) {
        let edgeX = isLeft ? frame.minX : frame.maxX
        UserDefaults.standard.set(Double(edgeX), forKey: anchorEdgeXKey)
        UserDefaults.standard.set(Double(frame.maxY), forKey: anchorTopYKey)
        UserDefaults.standard.set(isLeft, forKey: anchorLeftKey)
    }

    private func restoreAnchorOrDefault() {
        let defaults = UserDefaults.standard
        let size = desiredSize()
        if defaults.object(forKey: anchorEdgeXKey) != nil,
           defaults.object(forKey: anchorTopYKey) != nil {
            let isLeft = defaults.bool(forKey: anchorLeftKey)
            let edgeX = CGFloat(defaults.double(forKey: anchorEdgeXKey))
            let topY = CGFloat(defaults.double(forKey: anchorTopYKey))
            store.isAnchoredLeft = isLeft

            let originX = isLeft ? edgeX : (edgeX - size.width)
            let rawFrame = NSRect(
                x: originX,
                y: topY - size.height,
                width: size.width,
                height: size.height
            )
            let frame = clampFrameToVisibleScreen(rawFrame)
            panel.setFrame(frame, display: false)
            // Auto-heal any previously corrupted off-screen or above-menu-bar saved anchor
            if abs(frame.origin.x - rawFrame.origin.x) > 1.0 || abs(frame.maxY - rawFrame.maxY) > 1.0 {
                saveAnchor(from: frame, isLeft: isLeft)
            }
        } else {
            store.isAnchoredLeft = false
            let frame = Self.defaultFrame(for: size)
            panel.setFrame(frame, display: false)
        }
    }

    private func clampFrameToVisibleScreen(_ frame: NSRect) -> NSRect {
        let matchingScreen = NSScreen.screens.first { $0.frame.intersects(frame) }
        let screen = matchingScreen ?? panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return frame }
        var clamped = frame
        let margin: CGFloat = 10

        // 1. Cap height/width first so vertical clamping can NEVER push the top bezel above the menu bar
        let maxAllowedHeight = max(200, visible.height - margin * 2)
        if clamped.size.height > maxAllowedHeight {
            let previousTop = clamped.maxY
            clamped.size.height = maxAllowedHeight
            clamped.origin.y = previousTop - clamped.size.height
        }
        let maxAllowedWidth = max(200, visible.width - margin * 2)
        if clamped.size.width > maxAllowedWidth {
            clamped.size.width = maxAllowedWidth
        }

        // 2. Horizontal bounds
        if clamped.maxX > visible.maxX - margin {
            clamped.origin.x = visible.maxX - margin - clamped.width
        }
        if clamped.minX < visible.minX + margin {
            clamped.origin.x = visible.minX + margin
        }

        // 3. Vertical bounds: check bottom FIRST, top LAST so top metallic bezel ALWAYS stays clickable below menu bar!
        if clamped.minY < visible.minY + margin {
            clamped.origin.y = visible.minY + margin
        }
        if clamped.maxY > visible.maxY - margin {
            clamped.origin.y = visible.maxY - margin - clamped.height
        }
        return clamped
    }

    private static func defaultFrame(for size: CGSize) -> NSRect {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = 18
        let cappedHeight = min(size.height, max(200, visible.height - margin * 2))
        return NSRect(
            x: visible.maxX - size.width - margin,
            y: visible.maxY - cappedHeight - margin,
            width: size.width,
            height: cappedHeight
        )
    }

    // MARK: - Settings Window (Frameless Warm Minimalist Card inspired by Image 1)

    func showSettingsWindow() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let settingsView = SettingsView(store: store) { [weak self] in
            self?.settingsWindow?.close()
            self?.settingsWindow = nil
        }
        let hosting = NSHostingView(rootView: settingsView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor

        let size = CGSize(width: 492, height: 654)
        let visible = (panel.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = NSRect(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2,
            width: size.width,
            height: size.height
        )

        let window = SettingsCardPanel(contentRect: frame)
        window.contentView = hosting
        window.onEscapeClose = { [weak self] in
            self?.settingsWindow?.close()
            self?.settingsWindow = nil
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = window
    }

    // MARK: - Frameless Direct-Display Torn-Off Check-In Poster

    func showShareWindow(receipt: DailyReceipt, streakDays: Int, canUndoTearOff: Bool) {
        shareWindow?.close()
        shareWindow = nil

        let view = ShareReceiptWindowView(
            receipt: receipt,
            streakDays: streakDays,
            canUndoTearOff: canUndoTearOff,
            onUndoTearOff: { [weak self] in
                self?.store.undoTearOffToday()
            },
            onClose: { [weak self] in
                self?.shareWindow?.close()
                self?.shareWindow = nil
            }
        )

        let hosting = NSHostingView(rootView: view)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        let fitSize = hosting.fittingSize
        let width = max(436, fitSize.width)
        let height = min(736, max(440, fitSize.height))

        // Place gracefully right beside the receipt printer so it feels like the torn sheet landed beside it!
        let visible = (panel.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let widgetFrame = panel.frame
        let preferredX: CGFloat = store.isAnchoredLeft
            ? (widgetFrame.maxX + 16)
            : (widgetFrame.minX - width - 16)
        var targetFrame = NSRect(
            x: preferredX,
            y: visible.midY - height / 2,
            width: width,
            height: height
        )
        // Clamp neatly inside screen bounds
        let margin: CGFloat = 18
        if targetFrame.minX < visible.minX + margin || targetFrame.maxX > visible.maxX - margin {
            targetFrame.origin.x = visible.midX - width / 2
        }
        if targetFrame.maxY > visible.maxY - margin {
            targetFrame.origin.y = visible.maxY - margin - height
        }
        if targetFrame.minY < visible.minY + margin {
            targetFrame.origin.y = visible.minY + margin
        }

        let posterPanel = SharePosterPanel(contentRect: targetFrame)
        posterPanel.contentView = hosting
        posterPanel.onEscapeClose = { [weak self] in
            self?.shareWindow?.close()
            self?.shareWindow = nil
        }
        posterPanel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.shareWindow = posterPanel
    }
}
