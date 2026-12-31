//
//  CompanionOnboardingCoordinator.swift
//  cursor-buddy
//
//  Extracted from CompanionManager.swift (Phase 3 structural refactoring).
//  Hosts the Klick guided tour, tutorial start/finish helpers, onboarding
//  entry/replay/music lifecycle, and permission drag assistant pointer helper.
//
//  Note: Onboarding video/demo/HUD/voice-capture helpers remain in
//  `cursor-buddy/CompanionManager+Onboarding.swift`.
//

@preconcurrency import AVFoundation
import AppKit
import Foundation
import OCCore
import OCUI

enum KlickTourStep: Int, CaseIterable {
    case openWindow
    case menuBar
    case menuBarSettings

    var anchor: KlickTourAnchor? {
        switch self {
        case .openWindow: return .notchOpenWindowButton
        case .menuBar: return .menuBarIcon
        case .menuBarSettings: return .panelSettingsButton
        }
    }
}

struct KlickTourSettingsTarget: Equatable {
    let sectionRawValue: String
    let groupID: String
    let nonce: Int
}

struct KlickTourSettingsSectionStep {
    let sectionRawValue: String
    let groupID: String
    let sidebarAnchor: KlickTourAnchor
    let anchor: KlickTourAnchor
    let caption: String
}

@MainActor
protocol CompanionOnboardingCoordinatorDependencies: AnyObject {
    var onboardingRuntimeMode: KlickCompanionRuntimeMode { get }
    var onboardingIsKlickTutorialActive: Bool { get set }
    var onboardingKlickTutorialStepIndex: Int { get set }
    var onboardingHasCompletedKlickTutorial: Bool { get set }
    var onboardingHasCompletedOnboarding: Bool { get set }
    var onboardingIsKlickTourActive: Bool { get set }
    var onboardingKlickTourStep: KlickTourStep { get set }
    var onboardingKlickTourIsPaused: Bool { get set }
    var onboardingKlickTourSettingsTarget: KlickTourSettingsTarget? { get set }
    var onboardingCursorOverlayState: CursorOverlayState { get }
    var onboardingHasVisibleSettingsWindow: Bool { get }
    var onboardingSettingsWindowManager: KlickSettingsWindowManager { get }
    var onboardingNotchCaptureWindowManager: KlickNotchCaptureWindowManager { get }
    var onboardingOverlayWindowManager: OverlayWindowManager { get }
    var onboardingIsOverlayVisible: Bool { get set }
    var onboardingIsClickyCursorEnabled: Bool { get }
    var onboardingHasAccessibilityPermission: Bool { get }
    var onboardingSelectedModel: String { get }
    var onboardingDetectedElementBubbleText: String? { get set }
    var onboardingDetectedElementDisplayFrame: CGRect? { get set }
    var onboardingDetectedElementScreenLocation: CGPoint? { get set }
    func onboardingShowSettingsWindow()
    func onboardingShowCursorOverlayIfAvailable()
    func onboardingOpenMainPanelForTour()
    func onboardingShowOverlayOnAllScreens()
}

/// Hosts guided tour orchestration, tutorial entry points, onboarding music
/// fade lifecycle, and the permission drag assistant pointer helper extracted
/// from `CompanionManager`.
@MainActor
final class CompanionOnboardingCoordinator {
    private weak var dependencies: (any CompanionOnboardingCoordinatorDependencies)?

    init(dependencies: any CompanionOnboardingCoordinatorDependencies) {
        self.dependencies = dependencies
    }

    // MARK: - Guided Tour State

    private var klickTourTask: Task<Void, Never>?
    private var klickTourOverlayYieldObserver: NSObjectProtocol?
    private var klickTourOverlayResumeObserver: NSObjectProtocol?
    private var klickTourAppActivationObserver: NSObjectProtocol?
    private var klickTourWindowsHiddenByPause: [NSWindow] = []
    private var klickTourIsSuppressedForMenu = false
    private var klickTourSkipStepRequested = false
    private var klickTourLastSkipStepRequestAt: Date?
    private var klickTourPauseEpoch = 0
    private var klickTourFrontmostTimer: Timer?
    private var klickTourForeignFrontmostTicks = 0

    // MARK: - Onboarding Music State

    private var onboardingMusicPlayer: AVAudioPlayer?
    private var onboardingMusicFadeTimer: Timer?
    private var onboardingMusicFadeStepsRemaining = 0
    private var onboardingMusicFadeVolumeDecrement: Float = 0

    // MARK: - Tutorial Entry Points

    func startKlickTutorial() {
        guard let dependencies else { return }
        dependencies.onboardingKlickTutorialStepIndex = 0
        dependencies.onboardingIsKlickTutorialActive = true
        dependencies.onboardingShowSettingsWindow()
    }

    func finishKlickTutorial() {
        guard let dependencies else { return }
        dependencies.onboardingIsKlickTutorialActive = false
        dependencies.onboardingHasCompletedKlickTutorial = true
    }

    // MARK: - Klick Guided Tour

    private enum KlickTourStepOutcome {
        case completed
        case restart
        case aborted
    }

    private func klickTourStopOutcome(pauseEpoch: Int) -> KlickTourStepOutcome? {
        guard let dependencies else { return .aborted }
        if Task.isCancelled || !dependencies.onboardingIsKlickTourActive { return .aborted }
        if klickTourSkipStepRequested {
            klickTourSkipStepRequested = false
            klickTourLastSkipStepRequestAt = nil
            print("[OpenClicky][Tour] skip step applied (step: \(dependencies.onboardingKlickTourStep))")
            return .completed
        }
        if dependencies.onboardingKlickTourIsPaused || klickTourPauseEpoch != pauseEpoch { return .restart }
        return nil
    }

    var willStartKlickTourIfNeeded: Bool {
        guard let dependencies else { return false }
        return !dependencies.onboardingIsKlickTourActive && !UserDefaults.standard.bool(forKey: "openClickyTutorialCompleted")
    }

    func startKlickTourIfNeeded() {
        guard let dependencies else { return }
        guard !dependencies.onboardingIsKlickTourActive else { return }
        guard !UserDefaults.standard.bool(forKey: "openClickyTutorialCompleted") else { return }
        startKlickTour()
    }

    func startKlickTour() {
        guard let dependencies else { return }
        guard !dependencies.onboardingIsKlickTourActive else { return }
        dependencies.onboardingKlickTourStep = .openWindow
        dependencies.onboardingKlickTourIsPaused = false
        klickTourPauseEpoch = 0
        klickTourIsSuppressedForMenu = false
        klickTourSkipStepRequested = false
        dependencies.onboardingKlickTourSettingsTarget = nil
        klickTourLastSkipStepRequestAt = nil
        KlickInputFocusReturn.resetForKlickTour()
        dependencies.onboardingIsKlickTourActive = true
        dependencies.onboardingCursorOverlayState.isKlickTourActive = true
        if dependencies.onboardingHasVisibleSettingsWindow {
            dependencies.onboardingSettingsWindowManager.close()
        }
        if dependencies.onboardingNotchCaptureWindowManager.isMainPanelVisible {
            dependencies.onboardingNotchCaptureWindowManager.closeMainPanelForTour()
        }
        KlickTourAnchorStore.shared.clear()
        NotificationCenter.default.post(name: .openClickyTourRefreshAnchors, object: nil)
        print("[OpenClicky][Tour] start")
        installKlickTourOverlayYieldObservers()
        installKlickTourPauseObservers()
        KlickTourOverlayWindowManager.shared.onSkipRequested = { [weak self] in self?.skipKlickTour() }
        KlickTourOverlayWindowManager.shared.onSkipStepRequested = { [weak self] in self?.skipKlickTourStep() }
        KlickTourOverlayWindowManager.shared.show(on: NSScreen.screens)
        klickTourTask?.cancel()
        klickTourTask = Task { @MainActor [weak self] in
            await self?.runKlickTourSteps()
        }
        NotificationCenter.default.post(name: .openClickyKlickTourActiveDidChange, object: nil)
        startKlickTourFrontmostTimer()
        KlickSelfActivation.activateFromInside("start_klick_tour")
    }

    func finishKlickTour(reason: String) {
        guard let dependencies else { return }
        guard dependencies.onboardingIsKlickTourActive || klickTourTask != nil || KlickTourOverlayWindowManager.shared.isShowing else { return }
        klickTourTask?.cancel()
        klickTourTask = nil
        stopKlickTourFrontmostTimer()
        removeKlickTourOverlayYieldObservers()
        removeKlickTourPauseObservers()
        dependencies.onboardingKlickTourIsPaused = false
        klickTourPauseEpoch = 0
        klickTourIsSuppressedForMenu = false
        klickTourSkipStepRequested = false
        dependencies.onboardingKlickTourSettingsTarget = nil
        klickTourLastSkipStepRequestAt = nil
        restoreKlickTourWindowsAfterPause()
        KlickTourOverlayWindowManager.shared.hide()
        dependencies.onboardingNotchCaptureWindowManager.endTourTextInput()
        KlickTourAnchorStore.shared.clear()
        dependencies.onboardingIsKlickTourActive = false
        dependencies.onboardingCursorOverlayState.isKlickTourActive = false
        if dependencies.onboardingIsClickyCursorEnabled && dependencies.onboardingHasAccessibilityPermission {
            dependencies.onboardingShowCursorOverlayIfAvailable()
            print("[OpenClicky][Cursor] overlay shown after tour")
        }
        UserDefaults.standard.set(true, forKey: "openClickyTutorialCompleted")
        KlickInputFocusReturn.resetForKlickTour()
        print("[OpenClicky][Tour] finish (reason: \(reason))")
        NotificationCenter.default.post(name: .openClickyKlickTourActiveDidChange, object: nil)
    }

    func skipKlickTour() {
        print("[OpenClicky][Tour] skip requested (overlay button)")
        finishKlickTour(reason: "skipped")
    }

    func skipKlickTourStep() {
        guard let dependencies else { return }
        guard dependencies.onboardingIsKlickTourActive else { return }
        if let last = klickTourLastSkipStepRequestAt, Date().timeIntervalSince(last) < 0.4 { return }
        klickTourLastSkipStepRequestAt = Date()
        print("[OpenClicky][Tour] skip step requested (step: \(dependencies.onboardingKlickTourStep))")
        klickTourSkipStepRequested = true
    }

    private func runKlickTourSteps() async {
        let steps: [KlickTourStep] = [.openWindow, .menuBar, .menuBarSettings]
        var index = 0
        while index < steps.count {
            await klickTourWaitWhilePaused()
            guard !Task.isCancelled, dependencies?.onboardingIsKlickTourActive == true else { return }
            let pauseEpoch = klickTourPauseEpoch
            let outcome: KlickTourStepOutcome
            switch steps[index] {
            case .openWindow:
                outcome = await runKlickTourOpenWindowStep(pauseEpoch: pauseEpoch)
            case .menuBar:
                outcome = await runKlickTourMenuBarStep(pauseEpoch: pauseEpoch)
            case .menuBarSettings:
                outcome = await runKlickTourMenuBarSettingsStep(pauseEpoch: pauseEpoch)
            }
            switch outcome {
            case .completed:
                index += 1
            case .restart:
                continue
            case .aborted:
                return
            }
        }
        await runKlickTourSettingsSteps()
    }

    private func runKlickTourOpenWindowStep(pauseEpoch: Int) async -> KlickTourStepOutcome {
        guard let dependencies else { return .aborted }
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        KlickTourOverlayWindowManager.shared.setBubbleText(nil)
        dependencies.onboardingKlickTourStep = .openWindow
        print("[OpenClicky][Tour] step -> openWindow")
        dependencies.onboardingNotchCaptureWindowManager.showTextInputForTour()
        var openWindowButtonRect = await KlickTourAnchorStore.shared.waitForScreenRect(.notchOpenWindowButton, timeout: 2.5)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        if openWindowButtonRect == nil {
            dependencies.onboardingNotchCaptureWindowManager.showTextInputForTour()
            openWindowButtonRect = await KlickTourAnchorStore.shared.waitForScreenRect(.notchOpenWindowButton, timeout: 2.0)
            if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        }
        let openWindowPoint: CGPoint
        if let buttonRect = openWindowButtonRect {
            openWindowPoint = CGPoint(x: buttonRect.midX, y: buttonRect.midY)
        } else {
            let screen = NSScreen.openClickyActiveInteractionScreen() ?? NSScreen.main ?? NSScreen.screens.first
            if let screen {
                openWindowPoint = CGPoint(x: screen.frame.midX, y: screen.frame.maxY - 120)
            } else {
                openWindowPoint = CGPoint(x: 720, y: 780)
            }
            print("[OpenClicky][Tour] notchOpenWindowButton anchor missing; using top-center fallback")
        }
        let flew = await flyAndShowTourStep(to: openWindowPoint)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        guard flew else { return .aborted }
        KlickTourOverlayWindowManager.shared.pulseClick(at: openWindowPoint)
        await klickTourSleepRespectingPause(nanoseconds: 300_000_000)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        if !dependencies.onboardingNotchCaptureWindowManager.isMainPanelVisible {
            dependencies.onboardingOpenMainPanelForTour()
        }
        let openWindowVisible = await waitForTourMainPanelToOpen(timeout: 4.0)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        guard openWindowVisible else {
            finishKlickTour(reason: "openWindow timeout")
            return .aborted
        }
        await klickTourSleepRespectingPause(nanoseconds: 2_200_000_000)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        return .completed
    }

    private func runKlickTourMenuBarStep(pauseEpoch: Int) async -> KlickTourStepOutcome {
        guard let dependencies else { return .aborted }
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        KlickTourOverlayWindowManager.shared.setBubbleText(nil)
        dependencies.onboardingKlickTourStep = .menuBar
        print("[OpenClicky][Tour] step -> menuBar")
        dependencies.onboardingNotchCaptureWindowManager.closeMainPanelForTour()
        NotificationCenter.default.post(name: .openClickyTourRefreshAnchors, object: nil)
        let menuBarRect = await KlickTourAnchorStore.shared.waitForScreenRect(.menuBarIcon, timeout: 1.5)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        let menuBarPoint: CGPoint
        if let rect = menuBarRect {
            menuBarPoint = CGPoint(x: rect.midX, y: rect.midY)
        } else {
            let screen = NSScreen.main ?? NSScreen.screens.first
            if let screen {
                menuBarPoint = CGPoint(x: screen.frame.maxX - 180, y: screen.frame.maxY - 14)
            } else {
                menuBarPoint = CGPoint(x: 1200, y: 880)
            }
            print("[OpenClicky][Tour] menuBarIcon anchor missing; using top-right fallback")
        }
        let flew = await flyAndShowTourStep(to: menuBarPoint)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        guard flew else { return .aborted }
        KlickTourOverlayWindowManager.shared.pulseClick(at: menuBarPoint)
        await klickTourSleepRespectingPause(nanoseconds: 300_000_000)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        if !dependencies.onboardingNotchCaptureWindowManager.isMainPanelVisible {
            dependencies.onboardingOpenMainPanelForTour()
        }
        let menuBarPanelVisible = await waitForTourMainPanelToOpen(timeout: 4.0)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        guard menuBarPanelVisible else {
            finishKlickTour(reason: "menuBar timeout")
            return .aborted
        }
        await klickTourSleepRespectingPause(nanoseconds: 1_800_000_000)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        return .completed
    }

    private func runKlickTourMenuBarSettingsStep(pauseEpoch: Int) async -> KlickTourStepOutcome {
        guard let dependencies else { return .aborted }
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        KlickTourOverlayWindowManager.shared.setBubbleText(nil)
        dependencies.onboardingKlickTourStep = .menuBarSettings
        print("[OpenClicky][Tour] step -> menuBarSettings")
        if !dependencies.onboardingNotchCaptureWindowManager.isMainPanelVisible {
            dependencies.onboardingOpenMainPanelForTour()
        }
        NotificationCenter.default.post(name: .openClickyTourRefreshAnchors, object: nil)
        let settingsButtonRect = await KlickTourAnchorStore.shared.waitForScreenRect(.panelSettingsButton, timeout: 2.0)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        if let rect = settingsButtonRect {
            let settingsPoint = CGPoint(x: rect.midX, y: rect.midY)
            let flew = await flyAndShowTourStep(to: settingsPoint)
            if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
            guard flew else { return .aborted }
            KlickTourOverlayWindowManager.shared.pulseClick(at: settingsPoint)
            await klickTourSleepRespectingPause(nanoseconds: 300_000_000)
            if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        } else {
            print("[OpenClicky][Tour] panelSettingsButton anchor missing; opening settings window anyway")
        }
        if !dependencies.onboardingHasVisibleSettingsWindow {
            dependencies.onboardingShowSettingsWindow()
        }
        let settingsVisible = await waitForTourSettingsWindowVisible(timeout: 4.0)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        guard settingsVisible else {
            finishKlickTour(reason: "settings timeout")
            return .aborted
        }
        return .completed
    }

    private func flyAndShowTourStep(
        to screenPoint: CGPoint,
        caption: String? = nil
    ) async -> Bool {
        await klickTourWaitWhilePaused()
        guard !Task.isCancelled, dependencies?.onboardingIsKlickTourActive == true else { return false }
        KlickTourOverlayWindowManager.shared.setBubbleText(nil)
        KlickTourOverlayWindowManager.shared.moveCursor(to: screenPoint, animated: true)
        try? await Task.sleep(nanoseconds: UInt64(KlickTourOverlayWindowManager.flightDuration * 1_000_000_000))
        await klickTourWaitWhilePaused()
        guard !Task.isCancelled, dependencies?.onboardingIsKlickTourActive == true else { return false }
        if let caption, !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            KlickTourOverlayWindowManager.shared.setBubbleText(caption)
        } else {
            KlickTourOverlayWindowManager.shared.setBubbleText(nil)
        }
        return true
    }

    private var klickTourAnswerIsConfigured: Bool {
        guard let id = dependencies?.onboardingSelectedModel else { return false }
        let model = KlickModelCatalog.isSpeechModelID(id)
            ? KlickModelCatalog.voiceAnalysisModel(withID: id)
            : KlickModelCatalog.voiceResponseModel(withID: id)
        let isConfigured: Bool
        switch model.provider {
        case .apple:
            isConfigured = AppleFoundationModelsVoiceClient.isAvailable
        case .openAI:
            let hasKey = !(AppBundleConfiguration.openAIAPIKey() ?? "").isEmpty
            isConfigured = hasKey || !ClickyCodexBackend.configuredCustomProviderModelID().isEmpty
        case .anthropic:
            isConfigured = !(AppBundleConfiguration.anthropicAPIKey() ?? "").isEmpty
        default:
            isConfigured = false
        }
        print("[OpenClicky][Tour] answer configured: \(isConfigured) (model: \(model.id))")
        return isConfigured
    }

    private func klickTourWaitWhilePaused() async {
        while dependencies?.onboardingKlickTourIsPaused == true && dependencies?.onboardingIsKlickTourActive == true && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// Sleeps for the requested duration while freezing countdown during tour pauses.
    private func klickTourSleepRespectingPause(nanoseconds: UInt64) async {
        let chunk: UInt64 = 100_000_000
        var remaining = nanoseconds
        while remaining > 0 {
            if klickTourSkipStepRequested && dependencies?.onboardingKlickTourIsPaused != true { return }
            if Task.isCancelled || dependencies?.onboardingIsKlickTourActive != true { return }
            if dependencies?.onboardingKlickTourIsPaused == true {
                try? await Task.sleep(nanoseconds: chunk)
                continue
            }
            let step = min(remaining, chunk)
            try? await Task.sleep(nanoseconds: step)
            remaining -= step
        }
    }

    private func runKlickTourSettingsSteps() async {
        guard let dependencies else { return }
        klickTourSkipStepRequested = false
        if !dependencies.onboardingHasVisibleSettingsWindow {
            dependencies.onboardingShowSettingsWindow()
            _ = await waitForTourSettingsWindowVisible(timeout: 4.0)
        }
        let answerConfigured = klickTourAnswerIsConfigured
        let steps: [KlickTourSettingsSectionStep] = [
            KlickTourSettingsSectionStep(
                sectionRawValue: "models",
                groupID: "settings-group-Main model",
                sidebarAnchor: .settingsSidebarModels,
                anchor: .settingsModelGroup,
                caption: answerConfigured
                    ? "Here you choose and set up your models: what answers, what speaks, and what listens."
                    : "Here you choose and set up your answer model: on-device is free, or connect a cloud key."
            ),
            KlickTourSettingsSectionStep(
                sectionRawValue: "appearance",
                groupID: "settings-group-Theme & glass",
                sidebarAnchor: .settingsSidebarAppearance,
                anchor: .settingsAppearanceSection,
                caption: "Here you adjust how Klick looks: theme, glass, fonts, and the cursor."
            ),
            KlickTourSettingsSectionStep(
                sectionRawValue: "basic",
                groupID: "settings-group-Voice controls",
                sidebarAnchor: .settingsSidebarBasic,
                anchor: .settingsVoiceSection,
                caption: "Here you set how you talk to Klick: push to talk, wake word, and how answers come back."
            ),
            KlickTourSettingsSectionStep(
                sectionRawValue: "system",
                groupID: "settings-group-Core permissions",
                sidebarAnchor: .settingsSidebarSystem,
                anchor: .settingsPermissionsSection,
                caption: "Here you allow the microphone and screen recording so Klick can hear you and see your screen."
            )
        ]
        var index = 0
        while index < steps.count {
            await klickTourWaitWhilePaused()
            guard !Task.isCancelled, dependencies.onboardingIsKlickTourActive else { return }
            let pauseEpoch = klickTourPauseEpoch
            switch await runKlickTourSettingsSection(steps[index], pauseEpoch: pauseEpoch) {
            case .completed:
                index += 1
            case .restart:
                KlickTourOverlayWindowManager.shared.setBubbleText(nil)
                continue
            case .aborted:
                return
            }
        }
        guard !Task.isCancelled, dependencies.onboardingIsKlickTourActive else { return }
        KlickTourOverlayWindowManager.shared.setBubbleText(nil)
        finishKlickTour(reason: "settings_sections_done")
    }

    private func runKlickTourSettingsSection(
        _ step: KlickTourSettingsSectionStep,
        pauseEpoch: Int
    ) async -> KlickTourStepOutcome {
        guard let dependencies else { return .aborted }
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        NotificationCenter.default.post(name: .openClickyTourRefreshAnchors, object: nil)
        let tabRect = await KlickTourAnchorStore.shared.waitForScreenRect(step.sidebarAnchor, timeout: 1.0)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        if let tabRect {
            let tabPoint = CGPoint(x: tabRect.midX, y: tabRect.midY)
            let flew = await flyAndShowTourStep(to: tabPoint)
            if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
            guard flew else { return .aborted }
            KlickTourOverlayWindowManager.shared.pulseClick(at: tabPoint)
            await klickTourSleepRespectingPause(nanoseconds: 300_000_000)
            if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        } else {
            print("[OpenClicky][Tour] settings sidebar anchor missing (section: \(step.sectionRawValue)); switching without tab click")
        }
        let nextNonce = (dependencies.onboardingKlickTourSettingsTarget?.nonce ?? 0) + 1
        dependencies.onboardingKlickTourSettingsTarget = KlickTourSettingsTarget(
            sectionRawValue: step.sectionRawValue,
            groupID: step.groupID,
            nonce: nextNonce
        )
        NotificationCenter.default.post(name: .openClickyTourRefreshAnchors, object: nil)
        let rect = await KlickTourAnchorStore.shared.waitForScreenRect(step.anchor, timeout: 4.0)
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        guard let rect else {
            print("[OpenClicky][Tour] settings group anchor missing (section: \(step.sectionRawValue)); continuing")
            return .completed
        }
        KlickTourOverlayWindowManager.shared.setBubbleText(nil)
        KlickTourOverlayWindowManager.shared.moveCursor(to: CGPoint(x: rect.midX, y: rect.midY), animated: true)
        try? await Task.sleep(nanoseconds: UInt64(KlickTourOverlayWindowManager.flightDuration * 1_000_000_000))
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        KlickTourOverlayWindowManager.shared.setBubbleText(step.caption)
        let hold = min(ResponseOverlayAutoHidePolicy.holdSeconds(forTextLength: step.caption.count), 7)
        let holdDeadline = Date().addingTimeInterval(hold)
        while Date() < holdDeadline {
            if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if let outcome = klickTourStopOutcome(pauseEpoch: pauseEpoch) { return outcome }
        return .completed
    }

    private func waitForTourMainPanelToOpen(timeout: TimeInterval) async -> Bool {
        guard let dependencies else { return false }
        var deadline = Date().addingTimeInterval(max(0, timeout))
        while Date() < deadline {
            if klickTourSkipStepRequested { return false }
            if Task.isCancelled || !dependencies.onboardingIsKlickTourActive { return false }
            if dependencies.onboardingNotchCaptureWindowManager.isMainPanelVisible { return true }
            if dependencies.onboardingKlickTourIsPaused {
                let pauseStart = Date()
                try? await Task.sleep(nanoseconds: 50_000_000)
                deadline = deadline.addingTimeInterval(Date().timeIntervalSince(pauseStart))
                continue
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return dependencies.onboardingNotchCaptureWindowManager.isMainPanelVisible
    }

    private func waitForTourSettingsWindowVisible(timeout: TimeInterval) async -> Bool {
        guard let dependencies else { return false }
        var deadline = Date().addingTimeInterval(max(0, timeout))
        while Date() < deadline {
            if klickTourSkipStepRequested { return false }
            if Task.isCancelled || !dependencies.onboardingIsKlickTourActive { return false }
            if dependencies.onboardingHasVisibleSettingsWindow { return true }
            if dependencies.onboardingKlickTourIsPaused {
                let pauseStart = Date()
                try? await Task.sleep(nanoseconds: 50_000_000)
                deadline = deadline.addingTimeInterval(Date().timeIntervalSince(pauseStart))
                continue
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return dependencies.onboardingHasVisibleSettingsWindow
    }

    private func installKlickTourOverlayYieldObservers() {
        removeKlickTourOverlayYieldObservers()
        klickTourOverlayYieldObserver = NotificationCenter.default.addObserver(
            forName: .openClickyMenuBarOverlayYield,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.dependencies?.onboardingIsKlickTourActive == true else { return }
                self.klickTourIsSuppressedForMenu = true
                self.applyKlickTourOverlaySuppression()
            }
        }
        klickTourOverlayResumeObserver = NotificationCenter.default.addObserver(
            forName: .openClickyMenuBarOverlayResume,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.klickTourIsSuppressedForMenu = false
                self.applyKlickTourOverlaySuppression()
            }
        }
    }

    /// The overlay is hidden while either reason (menu/panel yield, other app frontmost) is active.
    private func applyKlickTourOverlaySuppression() {
        KlickTourOverlayWindowManager.shared.setOverlaySuppressed(klickTourIsSuppressedForMenu || (dependencies?.onboardingKlickTourIsPaused ?? false))
    }

    private func installKlickTourPauseObservers() {
        removeKlickTourPauseObservers()
        klickTourAppActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self else { return }
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let bundleID = app?.bundleIdentifier
                if let bundleID, bundleID != Bundle.main.bundleIdentifier {
                    self.pauseKlickTourForOtherApp(appBundleID: bundleID)
                } else {
                    self.resumeKlickTourAfterAppSwitch()
                }
            }
        }
    }

    private func pauseKlickTourForOtherApp(appBundleID: String) {
        guard let dependencies else { return }
        guard dependencies.onboardingIsKlickTourActive, !dependencies.onboardingKlickTourIsPaused else { return }
        klickTourPauseEpoch += 1
        dependencies.onboardingKlickTourIsPaused = true
        applyKlickTourOverlaySuppression()
        hideKlickTourWindowsForPause()
        print("[OpenClicky][Tour] paused (app: \(appBundleID))")
    }

    private func resumeKlickTourAfterAppSwitch() {
        guard let dependencies else { return }
        guard dependencies.onboardingIsKlickTourActive, dependencies.onboardingKlickTourIsPaused else { return }
        dependencies.onboardingKlickTourIsPaused = false
        applyKlickTourOverlaySuppression()
        restoreKlickTourWindowsAfterPause()
        print("[OpenClicky][Tour] resumed")
    }

    private func removeKlickTourPauseObservers() {
        if let observer = klickTourAppActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            klickTourAppActivationObserver = nil
        }
    }

    private func isKlickTourPausableWindow(_ window: NSWindow) -> Bool {
        if dependencies?.onboardingNotchCaptureWindowManager.statusSurfaceWindows.contains(where: { $0 === window }) == true { return false }
        let className = NSStringFromClass(type(of: window))
        return !className.contains("StatusBar")
            && !className.contains("MenuWindow")
            && !className.contains("ToolTip")
    }

    /// Snapshots and orders out visible non-chrome app windows while the tour is paused.
    private func hideKlickTourWindowsForPause() {
        let windows = NSApp.windows.filter { window in
            window.isVisible && !window.isMiniaturized && isKlickTourPausableWindow(window)
        }
        klickTourWindowsHiddenByPause = windows
        for window in windows {
            window.orderOut(nil)
        }
        print("[OpenClicky][Tour] paused: hid \(windows.count) window(s)")
    }

    private func startKlickTourFrontmostTimer() {
        stopKlickTourFrontmostTimer()
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickKlickTourFrontmostGuard()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        klickTourFrontmostTimer = timer
    }

    private func stopKlickTourFrontmostTimer() {
        klickTourFrontmostTimer?.invalidate()
        klickTourFrontmostTimer = nil
        klickTourForeignFrontmostTicks = 0
    }

    /// Pauses the tour whenever another app is frontmost and keeps every own window hidden while paused.
    private func tickKlickTourFrontmostGuard() {
        guard let dependencies else { return }
        guard dependencies.onboardingIsKlickTourActive else { return }
        let frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let klickIsFrontmost = NSApp.isActive || frontmostBundleID == Bundle.main.bundleIdentifier
        if klickIsFrontmost {
            klickTourForeignFrontmostTicks = 0
            resumeKlickTourAfterAppSwitch()
        } else {
            klickTourForeignFrontmostTicks += 1
            if klickTourForeignFrontmostTicks >= 2 {
                pauseKlickTourForOtherApp(appBundleID: frontmostBundleID ?? "unknown")
            }
        }
        if dependencies.onboardingKlickTourIsPaused {
            enforceKlickTourWindowsHiddenForPause()
        }
    }

    /// Re-hides own windows that something ordered in front again while the tour is paused.
    private func enforceKlickTourWindowsHiddenForPause() {
        for window in NSApp.windows where isKlickTourPausableWindow(window) && window.isVisible && !window.isMiniaturized {
            if !klickTourWindowsHiddenByPause.contains(where: { $0 === window }) {
                klickTourWindowsHiddenByPause.append(window)
            }
            window.orderOut(nil)
            print("[OpenClicky][Tour] paused: re-hid \(NSStringFromClass(type(of: window)))")
        }
    }

    /// Re-orders windows hidden during a tour pause back on screen.
    private func restoreKlickTourWindowsAfterPause() {
        let windows = klickTourWindowsHiddenByPause
        klickTourWindowsHiddenByPause = []
        guard !windows.isEmpty else { return }
        for window in windows {
            window.orderFrontRegardless()
        }
        print("[OpenClicky][Tour] resumed: restored \(windows.count) window(s)")
    }

    private func removeKlickTourOverlayYieldObservers() {
        if let observer = klickTourOverlayYieldObserver {
            NotificationCenter.default.removeObserver(observer)
            klickTourOverlayYieldObserver = nil
        }
        if let observer = klickTourOverlayResumeObserver {
            NotificationCenter.default.removeObserver(observer)
            klickTourOverlayResumeObserver = nil
        }
    }

    // MARK: - Onboarding Entry & Music

    /// Called by BlueCursorView after the buddy finishes its pointing
    /// animation and returns to cursor-following mode.
    /// Completes the old onboarding entry path and shows the cursor without
    /// any welcome, video, or demo sequence.
    func triggerOnboarding() {
        guard let dependencies else { return }
        NotificationCenter.default.post(name: .clickyDismissPanel, object: nil)
        dependencies.onboardingHasCompletedOnboarding = true

        ClickyAnalytics.trackOnboardingStarted()

        if dependencies.onboardingRuntimeMode == .menuBar {
            dependencies.onboardingOverlayWindowManager.hasShownOverlayBefore = true
            dependencies.onboardingShowOverlayOnAllScreens()
            dependencies.onboardingIsOverlayVisible = true
        }
    }

    /// Onboarding replay is disabled. Keep this as a no-op for old call sites.
    func replayOnboarding() {
        stopOnboardingMusic()
    }

    private func stopOnboardingMusic() {
        onboardingMusicFadeTimer?.invalidate()
        onboardingMusicFadeTimer = nil
        onboardingMusicPlayer?.stop()
        onboardingMusicPlayer = nil
    }

    private func startOnboardingMusic() {
        stopOnboardingMusic()
        guard let musicURL = Bundle.main.url(forResource: "ff", withExtension: "mp3") else {
            print("⚠️ OpenClicky: ff.mp3 not found in bundle")
            return
        }

        do {
            let player = try AVAudioPlayer(contentsOf: musicURL)
            player.volume = 0.3
            player.play()
            self.onboardingMusicPlayer = player

            // After 1m 30s, fade the music out over 3s
            onboardingMusicFadeTimer = Timer.scheduledTimer(withTimeInterval: 90.0, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.fadeOutOnboardingMusic()
                }
            }
        } catch {
            print("⚠️ OpenClicky: Failed to play onboarding music: \(error)")
        }
    }

    private func fadeOutOnboardingMusic() {
        guard let player = onboardingMusicPlayer else { return }

        let fadeSteps = 30
        let fadeDuration: Double = 3.0
        let stepInterval = fadeDuration / Double(fadeSteps)
        onboardingMusicFadeStepsRemaining = fadeSteps
        onboardingMusicFadeVolumeDecrement = player.volume / Float(fadeSteps)

        onboardingMusicFadeTimer = Timer.scheduledTimer(withTimeInterval: stepInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.advanceOnboardingMusicFade()
            }
        }
    }

    private func advanceOnboardingMusicFade() {
        guard let player = onboardingMusicPlayer else {
            onboardingMusicFadeTimer?.invalidate()
            onboardingMusicFadeTimer = nil
            return
        }

        onboardingMusicFadeStepsRemaining -= 1
        player.volume -= onboardingMusicFadeVolumeDecrement

        if onboardingMusicFadeStepsRemaining <= 0 {
            onboardingMusicFadeTimer?.invalidate()
            player.stop()
            onboardingMusicPlayer = nil
            onboardingMusicFadeTimer = nil
        }
    }

    // MARK: - Permission Drag Assistant

    func pointAtPermissionDragAssistant() {
        guard let dependencies else { return }
        let mouseLocation = NSEvent.mouseLocation
        let targetScreen = NSScreen.screen(containingOrNearestTo: mouseLocation)
        guard let targetScreen else { return }

        let visibleFrame = targetScreen.visibleFrame
        let assistantCenterY = visibleFrame.minY + max(70, visibleFrame.height * 0.22) + 70
        dependencies.onboardingDetectedElementBubbleText = WindowPositionManager.permissionDragAssistantMessage
        dependencies.onboardingDetectedElementDisplayFrame = targetScreen.frame
        dependencies.onboardingDetectedElementScreenLocation = CGPoint(
            x: visibleFrame.midX - 285,
            y: assistantCenterY
        )
    }
}
