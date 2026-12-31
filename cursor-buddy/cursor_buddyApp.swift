//
//  cursor_buddyApp.swift
//  cursor-buddy
//
//  Menu bar-only companion app. No dock icon, no main window — just an
//  always-available status item in the macOS menu bar. Clicking the icon
//  opens a floating panel with companion voice controls.
//

import AppKit
import Carbon
import ServiceManagement
import SwiftUI
import Sparkle
import OCBrowser

extension Notification.Name {
    static let openClickyKlickTourActiveDidChange = Notification.Name("openClickyKlickTourActiveDidChange")
}

@main
struct cursor_buddyApp: App {
    @NSApplicationDelegateAdaptor(CompanionAppDelegate.self) var appDelegate

    init() { KlickAppSupportMigration.migrateLegacyLayoutIfNeeded() }

    var body: some Scene {
        // The app lives entirely in the menu bar panel managed by the AppDelegate.
        // This empty Settings scene satisfies SwiftUI's requirement for at least
        // one scene, while the app menu command below routes to OpenClicky's full
        // custom settings dialog instead of showing this placeholder scene.
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    appDelegate.showSettingsWindowFromApplicationMenu()
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(replacing: .appTermination) {
                Button("Close Window") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)

                Button("Quit Klick") {
                    appDelegate.quitApplication(reason: "app_menu_option_cmd_q")
                }
                .keyboardShortcut("q", modifiers: [.command, .option])
            }

            CommandMenu("Tools") {
                Button("Visual Intelligence…") {
                    appDelegate.showVisualIntelligenceWorkspaceFromApplicationMenu()
                }
                .keyboardShortcut("v", modifiers: [.command, .option])

                Button("Meeting Notes…") {
                    appDelegate.showVisualIntelligenceWorkspaceFromApplicationMenu()
                }
                .keyboardShortcut("m", modifiers: [.command, .option])

                Divider()

                Button("Memory Browser…") {
                    appDelegate.showMemoryWindowFromApplicationMenu()
                }

                Button("Open Memory File") {
                    appDelegate.openMemoryFileFromApplicationMenu()
                }

                Button("Open Skills Folder") {
                    appDelegate.openSkillsFolderFromApplicationMenu()
                }

                Divider()

                Button("Settings…") {
                    appDelegate.showSettingsWindowFromApplicationMenu()
                }
            }
        }
    }
}

/// Manages the companion lifecycle: creates the menu bar panel and starts
/// the companion voice pipeline on launch.
@MainActor
final class CompanionAppDelegate: NSObject, NSApplicationDelegate, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    static weak var shared: CompanionAppDelegate?
    private static let sparkleFeedOverrideDefaultsKey = "OpenClickySparkleFeedURLOverride"
    private var menuBarPanelManager: MenuBarPanelManager?
    private let companionManager = CompanionManager()
    /// Read by AppActivationPolicyController: while the guided tour runs, Klick must
    /// stay .regular so closing the Settings window does not deactivate the app.
    var isKlickTourActive: Bool { companionManager.isKlickTourActive }
    var isKlickTourPaused: Bool { companionManager.klickTourIsPaused }
    var isMainChatPanelVisible: Bool { companionManager.notchCaptureWindowManager.isMainPanelVisible }

    func refreshActivationPolicy(reason: String) {
        activationPolicyController.scheduleRecompute(reason: reason)
    }
    private var sparkleUpdaterController: SPUStandardUpdaterController?
    private let activationPolicyController = AppActivationPolicyController()
    private var allowRealTermination = false
    private var realQuitReason: String?
    private var isShuttingDown = false
    private var quitInFlight = false
    private var dataRetentionTimer: Timer?
    private var systemAppearanceObservation: NSKeyValueObservation?
    private var systemThemeDistributedObserver: NSObjectProtocol?

    deinit {
        systemAppearanceObservation?.invalidate()
        if let observer = systemThemeDistributedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    /// Triggers a full application termination (including stopping child
    /// processes such as the local mlx-audio server). Standard `NSApp.terminate`
    /// and ⌘Q are intercepted in `applicationShouldTerminate(_:)` to close
    /// windows only.
    static func requestRealQuit(reason: String) {
        if let delegate = CompanionAppDelegate.shared ?? (NSApp.delegate as? CompanionAppDelegate) {
            delegate.quitApplication(reason: reason)
        } else {
            LocalMLXAudioServerController.armHardQuitWatchdog(
                processGroupIDs: LocalMLXAudioServerController.snapshotTrackedProcessGroupIDs(),
                delay: 1.0
            )
            print("[OpenClicky][Quit] Real quit requested without CompanionAppDelegate (reason: \(reason)); armed hard-quit watchdog.")
        }
    }

    func quitApplication(reason: String) {
        guard !quitInFlight else { return }
        quitInFlight = true
        allowRealTermination = true
        realQuitReason = reason
        let pgids = LocalMLXAudioServerController.snapshotTrackedProcessGroupIDs()
        LocalMLXAudioServerController.armHardQuitWatchdog(processGroupIDs: pgids, delay: 1.0)
        print("[OpenClicky][Quit] Explicit real quit requested (reason: \(reason)); initiating full shutdown (app + local mlx-audio server).")
        // Defer teardown and NSApp.terminate until AppKit finishes menu tracking.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.performRealQuit()
            }
        }
    }

    private func performRealQuit() {
        print("[OpenClicky][Quit] Real quit running outside the menu tracking loop.")
        stopCompanionOnce()
        print("[OpenClicky][Quit] Cleanup finished; asking AppKit to terminate.")
        NSApp.terminate(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            LocalMLXAudioServerController.forceStopForHardQuit(reason: "quit_after_cleanup")
            _exit(EXIT_SUCCESS)
        }
    }

    private func stopCompanionOnce() {
        guard !isShuttingDown else { return }
        isShuttingDown = true

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 4) {
            _exit(EXIT_SUCCESS)
        }

        stopSystemAppearanceObservation()
        menuBarPanelManager?.hidePanel()
        companionManager.stop()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        KlickAppSupportMigration.migrateLegacyLayoutIfNeeded()
        Self.shared = self
        KlickLocalVoiceAvailability.shared.startMonitoring()
        print("OpenClicky: Starting...")
        print("OpenClicky: Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown")")

        resetGuidedTourForNewBuild()

        // Track window lifecycle to demote to .accessory when no real titled app window remains.
        activationPolicyController.start()

        // Terminate any duplicate running instances of OpenClicky to prevent port (error 48) and permission conflicts
        let currentApp = NSRunningApplication.current
        let runningApps = NSWorkspace.shared.runningApplications
        if let bundleID = currentApp.bundleIdentifier {
            let duplicateApps = runningApps.filter { app in
                app.bundleIdentifier == bundleID && app.processIdentifier < currentApp.processIdentifier
            }
            for app in duplicateApps {
                print("OpenClicky: Terminating duplicate running instance (PID: \(app.processIdentifier)) to free resources/ports.")
                app.forceTerminate()
            }
            if !duplicateApps.isEmpty {
                let deadline = DispatchTime.now() + 1.0
                while DispatchTime.now() < deadline && duplicateApps.contains(where: { !$0.isTerminated }) {
                    Thread.sleep(forTimeInterval: 0.05)
                }
            }
        }

        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 0])
        AppBundleConfiguration.registerDefaults()
        KlickUpdateChecker.shared.startAutomaticChecks()
        KlickSelectionHighlight.install()

        startDataRetentionSchedule()

        ClickyAnalytics.configure()
        ClickyAnalytics.trackAppOpened()
        KlickDesktopNotificationCenter.shared.configure()

        menuBarPanelManager = MenuBarPanelManager(companionManager: companionManager)
        startSystemAppearanceObservation()
        companionManager.start()
        if !companionManager.willStartKlickTourIfNeeded {
            companionManager.notchCaptureWindowManager.showMainInterfacePanel(companionManager: companionManager)
        }
        // First launch after install: open the live tour that highlights the real settings.
        Task { @MainActor [weak companionManager] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            companionManager?.startKlickTutorialIfNeeded()
        }
        companionManager.scheduleWidgetSnapshotPublish()
        registerAsLoginItemIfNeeded()
        startSparkleUpdater()
        installFullScreenMenuItemIfNeeded()
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.installFullScreenMenuItemIfNeeded()
            }
        }
        activationPolicyController.scheduleRecompute(reason: "launch")
    }

    private func startSystemAppearanceObservation() {
        guard systemAppearanceObservation == nil, systemThemeDistributedObserver == nil else { return }

        systemAppearanceObservation = NSApplication.shared.observe(
            \.effectiveAppearance,
            options: [.new]
        ) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.handleSystemAppearanceDidChange()
            }
        }

        systemThemeDistributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemAppearanceDidChange()
            }
        }
    }

    private func stopSystemAppearanceObservation() {
        systemAppearanceObservation?.invalidate()
        systemAppearanceObservation = nil
        if let observer = systemThemeDistributedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            systemThemeDistributedObserver = nil
        }
    }

    private func handleSystemAppearanceDidChange() {
        guard ClickyTheme.current == .system else { return }
        companionManager.notchCaptureWindowManager.refreshThemeAppearance()
        menuBarPanelManager?.refreshThemeAppearance()
        companionManager.codexHUDWindowManager.refreshThemeAppearance()
    }

    private func installFullScreenMenuItemIfNeeded() {
        guard let mainMenu = NSApp.mainMenu else { return }
        let action = #selector(NSWindow.toggleFullScreen(_:))
        guard !Self.menuContainsAction(mainMenu, action: action) else { return }

        let fullScreenItem = NSMenuItem(
            title: "Enter Full Screen",
            action: action,
            keyEquivalent: "f"
        )
        fullScreenItem.keyEquivalentModifierMask = [.command, .control]
        fullScreenItem.target = nil

        if let viewMenuItem = mainMenu.items.first(where: { $0.title == "View" }) {
            let viewSubmenu = viewMenuItem.submenu ?? {
                let menu = NSMenu(title: "View")
                viewMenuItem.submenu = menu
                return menu
            }()
            if !viewSubmenu.items.isEmpty, viewSubmenu.items.last?.isSeparatorItem == false {
                viewSubmenu.addItem(.separator())
            }
            viewSubmenu.addItem(fullScreenItem)
        } else {
            let viewMenuItem = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
            let viewSubmenu = NSMenu(title: "View")
            viewSubmenu.addItem(fullScreenItem)
            viewMenuItem.submenu = viewSubmenu

            if let windowIndex = mainMenu.items.firstIndex(where: { $0.title == "Window" }) {
                mainMenu.insertItem(viewMenuItem, at: windowIndex)
            } else {
                mainMenu.addItem(viewMenuItem)
            }
        }
    }

    private static func menuContainsAction(_ menu: NSMenu, action: Selector) -> Bool {
        for item in menu.items {
            if item.action == action {
                return true
            }
            if let submenu = item.submenu, menuContainsAction(submenu, action: action) {
                return true
            }
        }
        return false
    }

    private func startDataRetentionSchedule() {
        runDataRetentionCleanup()
        let timer = Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.runDataRetentionCleanup()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        dataRetentionTimer = timer
    }

    private func runDataRetentionCleanup() {
        let result = companionManager.codexHomeManager.pruneExpiredData()
        let conversationRecords = KlickConversationArchive.shared.pruneExpiredRecords()
        let compactedArchiveCleared = companionManager.clearExpiredCompactedVoiceArchive()
        let audioLogs = LocalMLXAudioServerController.pruneOldAudioLogs()
        KlickMessageLogStore.shared.pruneOldMessageLogs()
        KlickMessageLogStore.shared.append(
            lane: "app",
            direction: "internal",
            event: "openclicky.retention.cleaned",
            fields: [
                "archivedItems": result.archivedItems,
                "sessionFiles": result.sessionFiles,
                "memoryReset": result.memoryReset ? 1 : 0,
                "conversationRecords": conversationRecords,
                "compactedArchiveCleared": compactedArchiveCleared ? 1 : 0,
                "audioLogs": audioLogs
            ]
        )
    }

    private func resetGuidedTourForNewBuild() {
        guard let executableURL = Bundle.main.executableURL,
              let resourceValues = try? executableURL.resourceValues(forKeys: [.contentModificationDateKey]),
              let modificationDate = resourceValues.contentModificationDate else {
            return
        }

        let currentStamp = modificationDate.timeIntervalSince1970
        let defaults = UserDefaults.standard
        let buildStampKey = "openClickyTourBuildStamp"
        let storedStamp = defaults.object(forKey: buildStampKey) as? TimeInterval

        if let storedStamp, abs(currentStamp - storedStamp) <= 1.0 {
            return
        }

        defaults.removeObject(forKey: "openClickyTutorialCompleted")
        defaults.set(currentStamp, forKey: buildStampKey)
        print("[OpenClicky][Tour] new build detected; tutorial reset")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if allowRealTermination {
            let reason = realQuitReason ?? "explicit_quit"
            print("[OpenClicky][Quit] Real quit confirmed in applicationShouldTerminate (reason: \(reason)); returning .terminateNow so app and child processes (mlx-audio server) shut down.")
            return .terminateNow
        }

        if Self.isSystemShutdownOrLogoutAppleEvent() {
            print("[OpenClicky][Quit] System logout/shutdown detected in applicationShouldTerminate; returning .terminateNow so app and child processes (mlx-audio server) shut down.")
            return .terminateNow
        }

        // A quit request without the ⌘ key held is an explicit quit (Dock "Quit") → really quit.
        // Only the ⌘Q shortcut itself keeps the old close-windows-only behaviour.
        if !NSEvent.modifierFlags.contains(.command) {
            print("[OpenClicky][Quit] Quit without ⌘ modifier (e.g. Dock Quit); starting real quit.")
            quitApplication(reason: "dock_quit")
            return .terminateCancel
        }

        let closedWindowCount = closeAndHideVisibleWindows()
        activationPolicyController.scheduleRecompute(reason: "⌘Q, no window left")
        print("[OpenClicky][Quit] Window-close only (⌘Q / standard terminate intercepted in applicationShouldTerminate): closed/hid \(closedWindowCount) visible window(s) and kept the status pill visible; returning .terminateCancel (OpenClicky, menu-bar item, hotkeys, and local mlx-audio server remain running).")
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        print("[OpenClicky][Quit] Real quit executing applicationWillTerminate: stopping companion manager and local mlx-audio server.")
        stopCompanionOnce()
    }

    @discardableResult
    private func closeAndHideVisibleWindows() -> Int {
        let count = NSApp.windows.filter { $0.isVisible && !Self.isSystemChromeWindow($0) }.count

        menuBarPanelManager?.hidePanel()
        companionManager.closeAndHideVisibleWindows()
        KlickBrowserWorkspaceWindowManager.shared.close()
        MiniChatPanelManager.shared.destroyAll()

        for window in NSApp.windows where window.isVisible && !Self.isSystemChromeWindow(window) {
            if window is NSPanel || window.isReleasedWhenClosed {
                window.orderOut(nil)
            } else {
                window.close()
            }
        }

        return count
    }

    fileprivate static func isSystemChromeWindow(_ window: NSWindow) -> Bool {
        let className = NSStringFromClass(type(of: window))
        return className.contains("StatusBar")
            || className.contains("MenuWindow")
            || className.contains("ToolTip")
    }

    private static func isSystemShutdownOrLogoutAppleEvent() -> Bool {
        // kAEQuitReason ('why?') attribute values sent by macOS on logout/restart/shutdown:
        // 'logo' (kAELogOut), 'rlgo' (kAEReallyLogOut), 'rrst' (kAEShowRestartDialog),
        // 'rsdn' (kAEShowShutdownDialog), 'rest' (kAERestart), 'shut' (kAEShutDown).
        let quitReasonKeyword: AEKeyword = 0x7768793F
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              let descriptor = event.attributeDescriptor(forKeyword: quitReasonKeyword) else {
            return false
        }
        let reason = descriptor.enumCodeValue
        let systemQuitReasons: Set<OSType> = [
            0x6C6F676F, // 'logo'
            0x726C676F, // 'rlgo'
            0x72727374, // 'rrst'
            0x7273646E, // 'rsdn'
            0x72657374, // 'rest'
            0x73687574  // 'shut'
        ]
        return systemQuitReasons.contains(reason)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if companionManager.notchCaptureWindowManager.isMainPanelVisible {
            print("[OpenClicky][Activation] reopen -> already visible")
            companionManager.notchCaptureWindowManager.bringMainPanelToFront()
        } else {
            print("[OpenClicky][Activation] reopen -> main panel")
            companionManager.notchCaptureWindowManager.showMainInterfacePanel(companionManager: companionManager)
        }
        return false
    }

    var mainPanelWindow: NSWindow? { companionManager.notchCaptureWindowManager.mainPanelWindow }

    func applicationDidBecomeActive(_ notification: Notification) {
        reopenMainInterfaceFromUserActivation()
    }

    /// ⌘-Tab and the Dock bring Klick forward from outside: AppKit only sends
    /// `applicationShouldHandleReopen` for Dock/Finder clicks, so the main window
    /// is reopened here.
    private func reopenMainInterfaceFromUserActivation() {
        guard !KlickSelfActivation.wasRecent else { return }
        guard !isKlickTourActive, !companionManager.willStartKlickTourIfNeeded else { return }
        guard !activationPolicyController.hasVisibleNonMainManagedWindow else { return }
        let windows = companionManager.notchCaptureWindowManager
        if windows.isMainPanelVisible {
            windows.bringMainPanelToFront()
        } else {
            print("[OpenClicky][Activation] user activation -> main panel")
            windows.showMainInterfacePanel(companionManager: companionManager)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.isFileURL {
                guard let validatedURL = CompanionManager.validatedOpenableDocumentURL(from: url) else {
                    continue
                }
                companionManager.handleApplicationOpenURL(validatedURL)
            } else {
                companionManager.handleApplicationOpenURL(url)
            }
        }
    }

    func showSettingsWindowFromApplicationMenu() {
        companionManager.showSettingsWindow()
    }

    func showBrowserWorkspaceFromApplicationMenu() {
        KlickBrowserWorkspaceWindowManager.shared.show(delegate: companionManager)
    }

    func showVisualIntelligenceWorkspaceFromApplicationMenu() {
        companionManager.showVisualIntelligenceWorkspace()
    }

    func showMemoryWindowFromApplicationMenu() {
        companionManager.showMemoryWindow()
    }

    func openMemoryFileFromApplicationMenu() {
        companionManager.openOpenClickyDocument(companionManager.codexHomeManager.persistentMemoryFile)
    }

    func openSkillsFolderFromApplicationMenu() {
        NSWorkspace.shared.open(companionManager.codexHomeManager.learnedSkillsDirectory)
    }

    private static let didAttemptInitialLoginItemRegistrationDefaultsKey = "openClickyDidAttemptInitialLoginItemRegistration"

    /// Registers the app as a login item once on first launch so it starts
    /// automatically without overriding subsequent user changes in System
    /// Settings > General > Login Items.
    private func registerAsLoginItemIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.didAttemptInitialLoginItemRegistrationDefaultsKey) else {
            return
        }
        let loginItemService = SMAppService.mainApp
        if loginItemService.status == .enabled {
            UserDefaults.standard.set(true, forKey: Self.didAttemptInitialLoginItemRegistrationDefaultsKey)
            return
        }
        do {
            try loginItemService.register()
            UserDefaults.standard.set(true, forKey: Self.didAttemptInitialLoginItemRegistrationDefaultsKey)
            print("OpenClicky: Registered as login item")
        } catch {
            print("OpenClicky: Failed to register as login item: \(error)")
        }
    }

    private func startSparkleUpdater() {
        let updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        self.sparkleUpdaterController = updaterController

        if Self.sparkleFeedOverrideURLString() != nil {
            DispatchQueue.main.async {
                updaterController.updater.checkForUpdatesInBackground()
            }
        }
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        guard let override = Self.sparkleFeedOverrideURLString() else { return nil }
        print("OpenClicky: Using Sparkle feed override: \(override)")
        return override
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        allowRealTermination = true
        realQuitReason = "sparkle_update_relaunch"
        print("[OpenClicky][Quit] Allowing real quit for Sparkle update relaunch.")
    }

    var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        true
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        guard handleShowingUpdate, !state.userInitiated else { return }
        KlickSelfActivation.activateFromInside("sparkle_update")
        menuBarPanelManager?.showPanelOnLaunch()
    }

    private static func sparkleFeedOverrideURLString() -> String? {
        let override = UserDefaults.standard.string(forKey: sparkleFeedOverrideDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let override, !override.isEmpty else { return nil }
        guard let url = URL(string: override),
              ["https", "http", "file"].contains(url.scheme?.lowercased() ?? "") else {
            print("OpenClicky: Ignoring invalid Sparkle feed override: \(override)")
            return nil
        }

        if url.scheme?.lowercased() == "http" {
            let host = url.host?.lowercased() ?? ""
            guard host == "localhost" || host == "127.0.0.1" || host == "::1" else {
                print("OpenClicky: Ignoring non-local HTTP Sparkle feed override: \(override)")
                return nil
            }
        }

        return override
    }
}

/// Switches the app's activation policy between `.accessory` (menu-bar only,
/// absent from Dock and ⌘-Tab) and `.regular` (Dock icon, ⌘-Tab entry, and app
/// menu bar) depending on whether any real titled app window is visible.
@MainActor
private final class AppActivationPolicyController: NSObject {
    private var isStarted = false
    private var isRecomputeScheduled = false
    private weak var pendingTriggerWindow: NSWindow?
    private var pendingReason: String?

    func start() {
        guard !isStarted else { return }
        isStarted = true

        let center = NotificationCenter.default
        // AppKit does not provide `NSWindow.didBecomeVisibleNotification` (UIKit-only);
        // key/main and occlusion-state notifications cover showing and hiding windows
        // alongside close and miniaturize/deminiaturize lifecycle notifications.
        let windowNotifications: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.willCloseNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification
        ]
        for name in windowNotifications {
            center.addObserver(
                self,
                selector: #selector(handleWindowLifecycleNotification(_:)),
                name: name,
                object: nil
            )
        }

        center.addObserver(
            self,
            selector: #selector(handleApplicationVisibilityNotification(_:)),
            name: NSApplication.didHideNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handleApplicationVisibilityNotification(_:)),
            name: NSApplication.didUnhideNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handleKlickTourStateDidChange),
            name: .openClickyKlickTourActiveDidChange,
            object: nil
        )
    }

    func scheduleRecompute(triggerWindow: NSWindow? = nil, reason: String? = nil) {
        if let reason {
            pendingReason = reason
            pendingTriggerWindow = triggerWindow
        } else if pendingReason == nil, let triggerWindow {
            pendingTriggerWindow = triggerWindow
        }

        guard !isRecomputeScheduled else { return }
        isRecomputeScheduled = true

        DispatchQueue.main.async { [weak self] in
            self?.performRecompute()
        }
    }

    @objc private func handleWindowLifecycleNotification(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              Self.isManagedAppWindow(window) else {
            return
        }
        scheduleRecompute(triggerWindow: window)
    }

    @objc private func handleApplicationVisibilityNotification(_ notification: Notification) {
        scheduleRecompute()
    }

    @objc private func handleKlickTourStateDidChange() {
        scheduleRecompute(reason: "klick tour state changed")
    }

    private func performRecompute() {
        isRecomputeScheduled = false
        let triggerWindow = pendingTriggerWindow
        let reason = pendingReason
        pendingTriggerWindow = nil
        pendingReason = nil

        // AppKit throws when the activation policy changes while a window owns a fullscreen Space.
        if NSApp.windows.contains(where: { $0.styleMask.contains(.fullScreen) }) {
            return
        }

        let visibleWindows = NSApp.windows.filter(Self.isVisibleManagedAppWindow)
        // While the guided tour runs, keep Klick .regular (Dock icon + Cmd+Tab)
        // so the user can switch back to Klick and resume the tour.
        let tourKeepsAppActive = visibleWindows.isEmpty
            && CompanionAppDelegate.shared?.isKlickTourActive == true
        let chatPanelVisible = CompanionAppDelegate.shared?.isMainChatPanelVisible == true
        let targetPolicy: NSApplication.ActivationPolicy = (visibleWindows.isEmpty && !tourKeepsAppActive && !chatPanelVisible) ? .accessory : .regular
        guard NSApp.activationPolicy() != targetPolicy else { return }
        guard NSApp.setActivationPolicy(targetPolicy) else { return }

        switch targetPolicy {
        case .regular:
            let causeWindow = triggerWindow.flatMap { Self.isVisibleManagedAppWindow($0) ? $0 : nil }
                ?? visibleWindows.first
            let causeDescription = causeWindow.map { Self.windowDescription($0) }
                ?? (chatPanelVisible ? "main chat panel" : Self.windowDescription(nil))
            print("[OpenClicky][Activation] policy -> .regular (window: \(causeDescription))")
            KlickSelfActivation.activateFromInside("activation_policy_regular")
        case .accessory:
            if let reason {
                print("[OpenClicky][Activation] policy -> .accessory (\(reason))")
            } else if let triggerWindow {
                print("[OpenClicky][Activation] policy -> .accessory (window: \(Self.windowDescription(triggerWindow)))")
            } else {
                print("[OpenClicky][Activation] policy -> .accessory (no window left)")
            }
        case .prohibited:
            print("[OpenClicky][Activation] policy -> .prohibited")
        @unknown default:
            print("[OpenClicky][Activation] policy -> unknown (\(targetPolicy.rawValue))")
        }
    }

    /// A visible real Klick window other than the main chat panel; macOS shows it on
    /// activation by itself, so ⌘-Tab must not pop the main panel on top of it.
    var hasVisibleNonMainManagedWindow: Bool {
        let mainPanel = CompanionAppDelegate.shared?.mainPanelWindow
        return NSApp.windows.contains { window in
            window !== mainPanel && window.isVisible && Self.isManagedAppWindow(window)
        }
    }

    private static func isManagedAppWindow(_ window: NSWindow) -> Bool {
        window.styleMask.contains(.titled)
            && !window.styleMask.contains(.nonactivatingPanel)
            && !window.styleMask.contains(.utilityWindow)
            && !CompanionAppDelegate.isSystemChromeWindow(window)
    }

    private static func isVisibleManagedAppWindow(_ window: NSWindow) -> Bool {
        // A minimized window counts as present: without .regular the Dock icon
        // disappears and a minimized window could never be restored.
        (window.isVisible || window.isMiniaturized) && isManagedAppWindow(window)
    }

    private static func windowDescription(_ window: NSWindow?) -> String {
        guard let window else { return "none" }
        let trimmedTitle = window.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            return trimmedTitle
        }
        if let identifier = window.identifier?.rawValue, !identifier.isEmpty {
            return identifier
        }
        return NSStringFromClass(type(of: window))
    }
}

/// App activations Klick requested itself (opening its own notch, panel or HUD)
/// so `applicationDidBecomeActive` only reacts to the user switching to Klick
/// from outside (⌘-Tab, Dock).
@MainActor
enum KlickSelfActivation {
    private static var lastInternalActivation: TimeInterval = 0
    private static let window: TimeInterval = 1.0

    static func activateFromInside(_ reason: String) {
        lastInternalActivation = ProcessInfo.processInfo.systemUptime
        NSApp.activate(ignoringOtherApps: true)
    }

    static var wasRecent: Bool {
        ProcessInfo.processInfo.systemUptime - lastInternalActivation < window
    }
}

/// Fixed selection color for marked text: orange, clearly different from the blue glass interface.
enum KlickSelectionHighlight {
    /// #CC5803 — readable with white and with black text.
    static let color = NSColor(srgbRed: 0xCC / 255.0, green: 0x58 / 255.0, blue: 0x03 / 255.0, alpha: 1.0)

    /// Makes NSColor.selectedTextBackgroundColor (used by selectable text in this app) return
    /// the Klick selection color instead of the system accent color.
    static func install() {
        let originalSelector = #selector(getter: NSColor.selectedTextBackgroundColor)
        let replacementSelector = #selector(getter: NSColor.klickSelectedTextBackgroundColor)
        guard let original = class_getClassMethod(NSColor.self, originalSelector),
              let replacement = class_getClassMethod(NSColor.self, replacementSelector) else { return }
        method_exchangeImplementations(original, replacement)
    }
}

extension NSColor {
    @objc(klickSelectedTextBackgroundColor) class var klickSelectedTextBackgroundColor: NSColor { KlickSelectionHighlight.color }
}
