//
//  MenuBarPanelManager.swift
//  cursor-buddy
//
//  Manages the NSStatusItem (menu bar icon) and a custom borderless NSPanel
//  that drops down below it when clicked. The panel hosts a SwiftUI view
//  (CompanionPanelView) via NSHostingView. Uses the same NSPanel pattern as
//  FloatingSessionButton and GlobalPushToTalkOverlay for consistency.
//
//  The panel is non-activating so it does not steal focus from the user's
//  current app, and auto-dismisses when the user clicks outside unless pinned.
//

import AppKit
import SwiftUI
import OCCore
import OCUI

extension Notification.Name {
    static let clickyDismissPanel = Notification.Name("clickyDismissPanel")
    static let clickyShowPanel = Notification.Name("clickyShowPanel")
    static let clickyPanelContentSizeDidChange = Notification.Name("clickyPanelContentSizeDidChange")
    static let clickyMainPanelResizeStateDidChange = Notification.Name("clickyMainPanelResizeStateDidChange")
    static let clickyMainPanelFullScreenStateDidChange = Notification.Name("clickyMainPanelFullScreenStateDidChange")
    static let openClickyMenuBarOverlayYield = Notification.Name("openClickyMenuBarOverlayYield")
    static let openClickyMenuBarOverlayResume = Notification.Name("openClickyMenuBarOverlayResume")
}

/// Custom NSPanel subclass that can become the key window even with
/// .nonactivatingPanel style, allowing text fields to receive focus.
private class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class MenuBarPanelManager: NSObject {
    private var statusItem: NSStatusItem?
    private var panel: NSPanel?
    private var clickOutsideMonitor: Any?
    private var dismissPanelObserver: NSObjectProtocol?
    private var showPanelObserver: NSObjectProtocol?
    private var contentSizeObserver: NSObjectProtocol?
    private var contentResizeWorkItem: DispatchWorkItem?
    private var isPanelPinned = false
    private var themeObserver: NSObjectProtocol?
    private var glassBackdrop: OpenClickyLiquidGlassBackdropView?
    private weak var observedStatusItemWindow: NSWindow?
    private var statusItemMoveObserver: NSObjectProtocol?
    private var statusItemResizeObserver: NSObjectProtocol?
    private var statusItemScreenObserver: NSObjectProtocol?
    private var tourRefreshAnchorObserver: NSObjectProtocol?
    private var isTourOverlayYielded = false

    private let companionManager: CompanionManager
    private let panelWidth: CGFloat = 356
    private let panelHeight: CGFloat = 318
    private let panelMinimumSize = NSSize(width: 356, height: 300)
    private let transientPanelScreenEdgePadding: CGFloat = 12
    private let transientPanelMaximumContentHeight: CGFloat = 720

    init(companionManager: CompanionManager) {
        self.companionManager = companionManager
        super.init()
        createStatusItem()

        dismissPanelObserver = NotificationCenter.default.addObserver(
            forName: .clickyDismissPanel,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hidePanel()
            }
        }

        showPanelObserver = NotificationCenter.default.addObserver(
            forName: .clickyShowPanel,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.showPanel()
            }
        }

        contentSizeObserver = NotificationCenter.default.addObserver(
            forName: .clickyPanelContentSizeDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.resizeVisiblePanelToCurrentContent()
            }
        }

        themeObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            // M22: the closure already runs on the main queue (.main above), but
            // Swift 6 still sees it as nonisolated unless we assert main-actor
            // execution explicitly.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshThemeAppearance()
                self.refreshGlassBackdropAccent()
            }
        }
    }

    deinit {
        if let observer = themeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let observer = dismissPanelObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = showPanelObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = contentSizeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = statusItemMoveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = statusItemResizeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = statusItemScreenObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = tourRefreshAnchorObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        // Low: remove the menu-bar slot on dealloc for symmetry with the
        // observer cleanup above. Negligible today (app-lifetime owner) but
        // prevents a leaked slot if the manager is ever recreated.
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
    }

    // MARK: - Status Item

    private func createStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        guard let button = statusItem?.button else { return }

        button.image = makeClickyMenuBarIcon()
        button.image?.isTemplate = true
        button.action = #selector(statusItemClicked(_:))
        button.target = self
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        statusItemScreenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.publishMenuBarIconAnchor()
            }
        }
        tourRefreshAnchorObserver = NotificationCenter.default.addObserver(
            forName: .openClickyTourRefreshAnchors,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.publishMenuBarIconAnchor()
            }
        }
        publishMenuBarIconAnchor()
        DispatchQueue.main.async { [weak self] in
            self?.publishMenuBarIconAnchor()
        }
    }

    private func publishMenuBarIconAnchor() {
        guard let button = statusItem?.button,
              let buttonWindow = button.window else {
            return
        }
        attachStatusItemWindowObserversIfNeeded(for: buttonWindow)
        let rectInWindow = button.convert(button.bounds, to: nil)
        let screenRect = buttonWindow.convertToScreen(rectInWindow)
        guard screenRect.width > 0, screenRect.height > 0 else { return }
        KlickTourAnchorStore.shared.set(.menuBarIcon, screenRect: screenRect)
    }

    private func attachStatusItemWindowObserversIfNeeded(for window: NSWindow) {
        guard observedStatusItemWindow !== window else { return }
        if let observer = statusItemMoveObserver {
            NotificationCenter.default.removeObserver(observer)
            statusItemMoveObserver = nil
        }
        if let observer = statusItemResizeObserver {
            NotificationCenter.default.removeObserver(observer)
            statusItemResizeObserver = nil
        }
        observedStatusItemWindow = window
        statusItemMoveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.publishMenuBarIconAnchor()
            }
        }
        statusItemResizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.publishMenuBarIconAnchor()
            }
        }
    }

    /// Draws the clicky triangle as a menu bar icon. Uses the same shape
    /// and rotation as the in-app cursor so the menu bar icon matches.
    private func makeClickyMenuBarIcon() -> NSImage {
        let iconSize: CGFloat = 18
        let image = NSImage(size: NSSize(width: iconSize, height: iconSize))
        image.lockFocus()

        let triangleSize = iconSize * 0.7
        let cx = iconSize * 0.50
        let cy = iconSize * 0.50
        let height = triangleSize * sqrt(3.0) / 2.0

        let top = CGPoint(x: cx, y: cy + height / 1.5)
        let bottomLeft = CGPoint(x: cx - triangleSize / 2, y: cy - height / 3)
        let bottomRight = CGPoint(x: cx + triangleSize / 2, y: cy - height / 3)

        let angle = 35.0 * .pi / 180.0
        func rotate(_ point: CGPoint) -> CGPoint {
            let dx = point.x - cx, dy = point.y - cy
            let cosA = CGFloat(cos(angle)), sinA = CGFloat(sin(angle))
            return CGPoint(x: cx + cosA * dx - sinA * dy, y: cy + sinA * dx + cosA * dy)
        }

        let path = NSBezierPath()
        path.move(to: rotate(top))
        path.line(to: rotate(bottomLeft))
        path.line(to: rotate(bottomRight))
        path.close()

        NSColor.black.setFill()
        path.fill()

        image.unlockFocus()
        return image
    }

    /// Opens the panel automatically on app launch so the user sees
    /// permissions and the start button right away.
    func showPanelOnLaunch() {
        // Small delay so the status item has time to appear in the menu bar
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            self.showPanel()
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showStatusItemContextMenu(from: sender)
            return
        }

        togglePanelVisibility()
    }

    private func togglePanelVisibility() {
        if let panel, panel.isVisible {
            if isPanelPinned {
                panel.makeKeyAndOrderFront(nil)
                panel.orderFrontRegardless()
            } else {
                hidePanel()
            }
        } else {
            showMainInterfacePanel()
        }
    }

    private func showStatusItemContextMenu(from sender: NSStatusBarButton) {
        let menu = NSMenu()
        menu.delegate = self

        let quickItem = NSMenuItem(
            title: "Quick Ask Klick",
            action: #selector(quickAskOpenClickyFromStatusMenu),
            keyEquivalent: ""
        )
        quickItem.target = self
        menu.addItem(quickItem)

        menu.addItem(.separator())
        menu.addItem(agentHistoryMenuItem())

        menu.addItem(.separator())
        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettingsFromStatusMenu),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(
            title: "Quit Klick",
            action: #selector(quitOpenClickyFromStatusMenu),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command, .option]
        quitItem.target = self
        menu.addItem(quitItem)

        menu.popUp(positioning: quickItem, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    private func agentHistoryMenuItem() -> NSMenuItem {
        let historyItem = NSMenuItem(title: "Task History", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Task History")
        let sessions = companionManager.codexAgentSessions.reversed()

        if sessions.isEmpty {
            let emptyItem = NSMenuItem(title: "No tasks yet", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            submenu.addItem(emptyItem)
        } else {
            for session in sessions {
                let item = NSMenuItem(
                    title: historyTitle(for: session),
                    action: #selector(openHistorySessionFromStatusMenu(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = session.id
                submenu.addItem(item)
            }
        }

        historyItem.submenu = submenu
        return historyItem
    }

    private func historyTitle(for session: CodexAgentSession) -> String {
        let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = title.isEmpty ? "Untitled task" : title
        return "\(statusLabel(for: session.status)) · \(fallbackTitle)"
    }

    private func statusLabel(for status: CodexAgentSessionStatus) -> String {
        switch status {
        case .starting: return "Starting"
        case .running: return "Working"
        case .ready: return "Done"
        case .stopped: return "Stopped"
        case .failed: return "Failed"
        }
    }

    @objc private func quickAskOpenClickyFromStatusMenu() {
        companionManager.showQuickTextInputFromMenuBar()
    }

    @objc private func openSettingsFromStatusMenu() {
        companionManager.showSettingsWindow()
    }

    @objc private func openHistorySessionFromStatusMenu(_ sender: NSMenuItem) {
        guard let sessionID = sender.representedObject as? UUID else { return }
        companionManager.selectCodexAgentSession(sessionID)
        companionManager.showCodexHUD()
    }

    @objc private func quitOpenClickyFromStatusMenu() {
        CompanionAppDelegate.requestRealQuit(reason: "status_bar_menu")
        print("[OpenClicky][Quit] Status-menu quit item invoked.")
    }

    // MARK: - Panel Lifecycle

    private func showPanel() {
        showMainInterfacePanel()
    }

    private func showMainInterfacePanel() {
        hidePanel()
        companionManager.notchCaptureWindowManager.showMainInterfacePanel(companionManager: companionManager)
    }

    private func showLegacyStatusItemPanel() {
        let isCreatingPanel = panel == nil
        if panel == nil {
            createPanel()
        }

        if !isPanelPinned {
            positionPanelBelowStatusItem(allowFittingSize: !isCreatingPanel)
        } else {
            enforcePanelMinimumSize()
        }

        panel?.makeKeyAndOrderFront(nil)
        panel?.orderFrontRegardless()
        installClickOutsideMonitor()

        if isCreatingPanel {
            resizeVisiblePanelToCurrentContent(after: 0.08)
        }
    }

    func hidePanel() {
        panel?.orderOut(nil)
        removeClickOutsideMonitor()
    }

    private func postOverlayYield() {
        guard !isTourOverlayYielded else { return }
        isTourOverlayYielded = true
        NotificationCenter.default.post(name: .openClickyMenuBarOverlayYield, object: self)
    }

    private func postOverlayResume() {
        guard isTourOverlayYielded else { return }
        isTourOverlayYielded = false
        NotificationCenter.default.post(name: .openClickyMenuBarOverlayResume, object: self)
    }

    private func createPanel() {
        let notchPanelView = OpenClickyNotchPanelView(
            companionManager: companionManager,
            isPanelPinned: isPanelPinned,
            setPanelPinned: { [weak self] isPinned in
                self?.setPanelPinned(isPinned)
            }
        )
        .frame(
            minWidth: panelWidth,
            maxWidth: .infinity,
            alignment: .topLeading
        )

        let hostingView = NSHostingView(rootView: notchPanelView)
        hostingView.frame = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = .clear

        let menuBarPanel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )

        menuBarPanel.isFloatingPanel = true
        OpenClickyWindowLevels.applyPanelDialogLevel(to: menuBarPanel)
        menuBarPanel.isOpaque = false
        menuBarPanel.backgroundColor = .clear
        menuBarPanel.hasShadow = false
        menuBarPanel.hidesOnDeactivate = false
        menuBarPanel.isExcludedFromWindowsMenu = true
        menuBarPanel.isReleasedWhenClosed = false
        menuBarPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        menuBarPanel.isMovableByWindowBackground = true
        menuBarPanel.titleVisibility = .hidden
        menuBarPanel.titlebarAppearsTransparent = true
        applyPanelMinimumSize(to: menuBarPanel)

        let containerView = OpenClickyGlassContainerView(frame: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight))
        containerView.autoresizingMask = [.width, .height]
        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = .clear

        let backdrop = OpenClickyLiquidGlassBackdropView(cornerRadius: 28)
        backdrop.frame = containerView.bounds
        backdrop.autoresizingMask = [.width, .height]
        glassBackdrop = backdrop
        containerView.addSubview(backdrop)

        hostingView.frame = containerView.bounds
        containerView.addSubview(hostingView)

        menuBarPanel.contentView = containerView
        panel = menuBarPanel
        applyPinnedPanelBehavior()
        refreshThemeAppearance()
        refreshGlassBackdropAccent()
    }

    private func refreshGlassBackdropAccent() {
        glassBackdrop?.configure(
            cornerRadius: 28,
            roundsTopCorners: true,
            accentColor: OpenClickyNotchCaptureWindowManager.nsAccentColor(for: nil),
            strength: .expanded
        )
    }

    func refreshThemeAppearance() {
        let theme = ClickyTheme.current
        let appearanceName: NSAppearance.Name?
        switch theme {
        case .system:
            appearanceName = nil
        case .light:
            appearanceName = .aqua
        case .dark:
            appearanceName = .darkAqua
        }
        
        if let appearanceName = appearanceName {
            panel?.appearance = NSAppearance(named: appearanceName)
        } else {
            panel?.appearance = nil
        }
        glassBackdrop?.refreshAppearance()
    }

    private func positionPanelBelowStatusItem(allowFittingSize: Bool = true) {
        guard let panel else { return }
        guard let buttonWindow = statusItem?.button?.window else { return }

        let statusItemFrame = buttonWindow.frame
        let gapBelowMenuBar: CGFloat = 4
        let visibleFrame = buttonWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? statusItemFrame
        let maximumPanelWidth = max(
            panelMinimumSize.width,
            visibleFrame.width - (transientPanelScreenEdgePadding * 2)
        )
        let availablePanelHeight = max(
            panelMinimumSize.height,
            statusItemFrame.minY - visibleFrame.minY - gapBelowMenuBar - transientPanelScreenEdgePadding
        )
        let maximumPanelHeight = min(availablePanelHeight, transientPanelMaximumContentHeight)

        let actualPanelHeight = preferredPanelHeight(
            maximumPanelHeight: maximumPanelHeight,
            allowFittingSize: allowFittingSize
        )

        // Horizontally center the panel beneath the status item icon
        let currentPanelWidth = max(panel.frame.width, panelWidth)
        let actualPanelWidth = min(currentPanelWidth, maximumPanelWidth)
        let centeredPanelOriginX = statusItemFrame.midX - (actualPanelWidth / 2)
        let panelOriginX = min(
            max(centeredPanelOriginX, visibleFrame.minX + transientPanelScreenEdgePadding),
            visibleFrame.maxX - actualPanelWidth - transientPanelScreenEdgePadding
        )
        let panelOriginY = statusItemFrame.minY - actualPanelHeight - gapBelowMenuBar

        panel.setFrame(
            NSRect(x: panelOriginX, y: panelOriginY, width: actualPanelWidth, height: actualPanelHeight),
            display: true
        )
    }

    private func resizeVisiblePanelToCurrentContent() {
        resizeVisiblePanelToCurrentContent(after: 0.03)
    }

    private func resizeVisiblePanelToCurrentContent(after delay: TimeInterval) {
        guard let panel, panel.isVisible else { return }

        contentResizeWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            if self.isPanelPinned {
                self.resizePinnedPanelToCurrentContent()
            } else {
                self.positionPanelBelowStatusItem()
            }
        }
        contentResizeWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func preferredPanelHeight(maximumPanelHeight: CGFloat, allowFittingSize: Bool = true) -> CGFloat {
        if allowFittingSize,
           let panel,
           let contentView = panel.contentView {
            contentView.needsLayout = true
            contentView.invalidateIntrinsicContentSize()
            let fittingHeight = ceil(contentView.fittingSize.height)
            if fittingHeight.isFinite, fittingHeight > 0 {
                return min(max(panelMinimumSize.height, fittingHeight), maximumPanelHeight)
            }
        }

        return min(max(panelMinimumSize.height, panelHeight), maximumPanelHeight)
    }

    private func resizePinnedPanelToCurrentContent() {
        guard let panel else { return }
        guard let visibleFrame = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }

        let maximumPanelWidth = max(panelMinimumSize.width, visibleFrame.width - (transientPanelScreenEdgePadding * 2))
        let maximumPanelHeight = min(
            max(panelMinimumSize.height, visibleFrame.height - (transientPanelScreenEdgePadding * 2)),
            transientPanelMaximumContentHeight
        )
        let constrainedWidth = min(panel.frame.width, maximumPanelWidth)
        let constrainedHeight = preferredPanelHeight(maximumPanelHeight: maximumPanelHeight)

        guard constrainedWidth != panel.frame.width || constrainedHeight != panel.frame.height else { return }

        let topY = panel.frame.maxY
        let constrainedOriginX = min(
            max(panel.frame.origin.x, visibleFrame.minX + transientPanelScreenEdgePadding),
            visibleFrame.maxX - constrainedWidth - transientPanelScreenEdgePadding
        )
        let constrainedOriginY = min(
            max(topY - constrainedHeight, visibleFrame.minY + transientPanelScreenEdgePadding),
            visibleFrame.maxY - constrainedHeight - transientPanelScreenEdgePadding
        )

        panel.setFrame(
            NSRect(x: constrainedOriginX, y: constrainedOriginY, width: constrainedWidth, height: constrainedHeight),
            display: true
        )
    }

    private func applyPanelMinimumSize(to panel: NSPanel) {
        panel.minSize = panelMinimumSize
        panel.contentMinSize = panelMinimumSize
    }

    private func enforcePanelMinimumSize() {
        guard let panel else { return }
        let currentFrame = panel.frame
        let constrainedWidth = max(currentFrame.width, panelMinimumSize.width)
        let constrainedHeight = max(currentFrame.height, panelMinimumSize.height)

        guard constrainedWidth != currentFrame.width || constrainedHeight != currentFrame.height else { return }

        panel.setFrame(
            NSRect(
                x: currentFrame.origin.x,
                y: currentFrame.maxY - constrainedHeight,
                width: constrainedWidth,
                height: constrainedHeight
            ),
            display: true
        )
    }

    // MARK: - Click Outside Dismissal

    /// Installs a global event monitor that hides the panel when the user clicks
    /// anywhere outside it — the same transient dismissal behavior as NSPopover.
    /// Uses a short delay so that system permission dialogs (triggered by Grant
    /// buttons in the panel) don't immediately dismiss the panel when they appear.
    private func installClickOutsideMonitor() {
        removeClickOutsideMonitor()
        guard !isPanelPinned else { return }

        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self, let panel = self.panel else { return }

            // Check if the click is inside the status item button — if so, the
            // statusItemClicked handler will toggle the panel, so don't also hide.
            let clickLocation = NSEvent.mouseLocation
            if panel.frame.contains(clickLocation) {
                return
            }

            // Delay dismissal slightly to avoid closing the panel when
            // a system permission dialog appears (e.g. microphone access).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard panel.isVisible else { return }

                // If permissions aren't all granted yet, a system dialog
                // may have focus — don't dismiss during onboarding.
                if !self.companionManager.allPermissionsGranted && !NSApp.isActive {
                    return
                }

                self.hidePanel()
            }
        }
    }

    private func removeClickOutsideMonitor() {
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
            clickOutsideMonitor = nil
        }
    }

    private func setPanelPinned(_ isPinned: Bool) {
        guard isPanelPinned != isPinned else { return }
        isPanelPinned = isPinned
        applyPinnedPanelBehavior()

        guard let panel else { return }
        if isPinned {
            removeClickOutsideMonitor()
            panel.makeKeyAndOrderFront(nil)
            panel.orderFrontRegardless()
        } else {
            positionPanelBelowStatusItem()
            if panel.isVisible {
                installClickOutsideMonitor()
            }
        }
    }

    private func applyPinnedPanelBehavior() {
        guard let panel else { return }

        // Keep the panel visually consistent (floating + no title bar) in both
        // pinned and transient modes. Pinning now only controls auto-dismiss.
        // It still needs the shared dialog level so menu-bar overlays stay
        // above the main panel instead of tucking underneath it.
        panel.styleMask = [.borderless, .nonactivatingPanel, .resizable]
        panel.title = ""
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        OpenClickyWindowLevels.applyPanelDialogLevel(to: panel)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        applyPanelMinimumSize(to: panel)

        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.isReleasedWhenClosed = false
        enforcePanelMinimumSize()
    }
}

extension MenuBarPanelManager: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        postOverlayYield()
    }

    func menuDidClose(_ menu: NSMenu) {
        postOverlayResume()
    }
}
