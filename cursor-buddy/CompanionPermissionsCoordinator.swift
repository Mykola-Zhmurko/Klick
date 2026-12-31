//
//  CompanionPermissionsCoordinator.swift
//  cursor-buddy
//
//  Extracted from CompanionManager.swift (Phase 4 structural refactoring).
//  Hosts macOS privacy permission polling, probing, prompting, and Settings
//  deep-link helpers.
//

@preconcurrency import AVFoundation
import AppKit
import Foundation
import ScreenCaptureKit
import Speech

@MainActor
protocol CompanionPermissionsCoordinatorDependencies: AnyObject {
    var permissionsHasAccessibilityPermission: Bool { get set }
    var permissionsHasScreenRecordingPermission: Bool { get set }
    var permissionsHasMicrophonePermission: Bool { get set }
    var permissionsHasSpeechRecognitionPermission: Bool { get set }
    var permissionsHasScreenContentPermission: Bool { get set }
    var permissionsHasFullDiskAccessPermission: Bool { get set }
    var permissionsHasSystemEventsAutomationPermission: Bool { get set }
    var permissionsHasCameraPermission: Bool { get set }
    var permissionsIsRequestingScreenContent: Bool { get set }
    var permissionsIsProbingScreenContent: Bool { get set }
    var permissionsHasCompletedOnboarding: Bool { get }
    var permissionsIsClickyCursorEnabled: Bool { get }
    var permissionsIsKlickTourActive: Bool { get }
    var permissionsIsOverlayVisible: Bool { get }
    var permissionsVoiceActivationMode: KlickVoiceActivationMode { get }
    var permissionsIsWakeWordPausedByShortcut: Bool { get set }
    var permissionsGlobalPushToTalkShortcutMonitor: GlobalPushToTalkShortcutMonitor { get }
    var permissionsWakeWordManager: KlickWakeWordManager { get }
    func permissionsShowCursorOverlayIfAvailable()
    func permissionsWarmRealtimeVoiceInputIfNeeded(reason: String)
    func permissionsStartWakeWordListeningIfNeeded(reason: String)
    func permissionsSpeakShortSystemResponse(_ text: String)
    func permissionsNativeAutomationErrorMessage(appName: String, result: KlickLocalAutomationResult) -> String
}

/// Hosts permission snapshot computation, live polling, Screen Content probing,
/// and macOS privacy permission prompts/settings links extracted from
/// `CompanionManager`.
@MainActor
final class CompanionPermissionsCoordinator {
    private weak var dependencies: (any CompanionPermissionsCoordinatorDependencies)?

    init(dependencies: any CompanionPermissionsCoordinatorDependencies) {
        self.dependencies = dependencies
    }

    private var accessibilityCheckTimer: Timer?
    private var didProbeScreenContentThisLaunch = false

    /// True when the base OpenClicky experience is ready. Camera access is
    /// deliberately excluded because Visual Intelligence and meeting notes are
    /// opt-in features, not prerequisites for voice, screen, or Agent Mode.
    var allPermissionsGranted: Bool {
        guard let dependencies else { return false }
        return dependencies.permissionsHasAccessibilityPermission
            && dependencies.permissionsHasScreenRecordingPermission
            && dependencies.permissionsHasMicrophonePermission
            && dependencies.permissionsHasScreenContentPermission
    }

    var permissionSnapshot: PermissionSnapshot {
        guard let dependencies else {
            return PermissionSnapshot(
                accessibility: .missing,
                screenRecording: .missing,
                microphone: .missing,
                camera: .missing,
                screenContent: .missing
            )
        }
        return PermissionSnapshot(
            accessibility: dependencies.permissionsHasAccessibilityPermission ? .granted : .missing,
            screenRecording: dependencies.permissionsHasScreenRecordingPermission ? .granted : .missing,
            microphone: dependencies.permissionsHasMicrophonePermission ? .granted : .missing,
            camera: dependencies.permissionsHasCameraPermission ? .granted : .missing,
            screenContent: dependencies.permissionsHasScreenContentPermission ? .granted : .missing
        )
    }

    var permissionGuideViewState: PermissionGuideAssistant.ViewState {
        PermissionGuideAssistant.viewState(
            for: permissionSnapshot,
            entryContext: (dependencies?.permissionsHasCompletedOnboarding ?? false) ? .returningUser : .onboarding
        )
    }

    func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(KlickMacPrivacyPermissionProbe.fullDiskAccessSettingsURL)
    }

    func openAutomationSettings() {
        NSWorkspace.shared.open(KlickMacPrivacyPermissionProbe.automationSettingsURL)
    }

    func requestRemindersAutomationPermission() {
        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "outgoing",
            event: "native_cua.automation_probe.started",
            fields: [
                "target": "Reminders"
            ]
        )

        Task.detached(priority: .userInitiated) { [weak self] in
            let result = KlickLocalAutomationRunner.runAppleScript("""
            tell application "Reminders"
                count reminders
            end tell
            """)

            await MainActor.run {
                guard let self, let dependencies = self.dependencies else { return }
                if result.terminationStatus == 0 {
                    KlickMessageLogStore.shared.append(
                        lane: "computer-use",
                        direction: "outgoing",
                        event: "native_cua.automation_probe.ready",
                        fields: [
                            "target": "Reminders"
                        ]
                    )
                    dependencies.permissionsSpeakShortSystemResponse("Reminders automation is ready.")
                } else {
                    KlickMessageLogStore.shared.append(
                        lane: "computer-use",
                        direction: "error",
                        event: "native_cua.automation_probe.blocked",
                        fields: [
                            "target": "Reminders",
                            "error": result.errorOutput.isEmpty ? result.output : result.errorOutput
                        ]
                    )
                    self.openAutomationSettings()
                    dependencies.permissionsSpeakShortSystemResponse(
                        dependencies.permissionsNativeAutomationErrorMessage(appName: "Reminders", result: result)
                    )
                }
            }
        }
    }

    func requestSystemEventsAutomationPermission() {
        guard let dependencies else { return }
        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "outgoing",
            event: "native_cua.automation_probe.started",
            fields: [
                "target": "System Events"
            ]
        )

        let isGranted = KlickMacPrivacyPermissionProbe.hasSystemEventsAutomationPermission(prompt: true)
        dependencies.permissionsHasSystemEventsAutomationPermission = isGranted

        if isGranted {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "outgoing",
                event: "native_cua.automation_probe.ready",
                fields: [
                    "target": "System Events"
                ]
            )
            dependencies.permissionsSpeakShortSystemResponse("System Events automation is ready.")
        } else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "error",
                event: "native_cua.automation_probe.blocked",
                fields: [
                    "target": "System Events",
                    "error": "Automation permission is missing or denied for com.apple.systemevents"
                ]
            )
            openAutomationSettings()
            dependencies.permissionsSpeakShortSystemResponse("System Events automation needs approval in Privacy & Security, Automation.")
        }
    }

    func refreshAllPermissions() {
        guard let dependencies else { return }
        let previouslyHadAccessibility = dependencies.permissionsHasAccessibilityPermission
        let previouslyHadScreenRecording = dependencies.permissionsHasScreenRecordingPermission
        let previouslyHadMicrophone = dependencies.permissionsHasMicrophonePermission
        let previouslyHadSpeechRecognition = dependencies.permissionsHasSpeechRecognitionPermission
        let previouslyHadCamera = dependencies.permissionsHasCameraPermission
        let previouslyHadScreenContent = dependencies.permissionsHasScreenContentPermission
        let previouslyHadFullDiskAccess = dependencies.permissionsHasFullDiskAccessPermission
        let previouslyHadSystemEventsAutomation = dependencies.permissionsHasSystemEventsAutomationPermission
        let previouslyHadAll = allPermissionsGranted

        let currentlyHasAccessibility = WindowPositionManager.hasAccessibilityPermission()
        dependencies.permissionsHasAccessibilityPermission = currentlyHasAccessibility

        if currentlyHasAccessibility {
            dependencies.permissionsGlobalPushToTalkShortcutMonitor.start()
        } else {
            dependencies.permissionsGlobalPushToTalkShortcutMonitor.stop()
        }

        dependencies.permissionsHasScreenRecordingPermission = WindowPositionManager.hasScreenRecordingPermission()

        let micAuthStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        dependencies.permissionsHasMicrophonePermission = micAuthStatus == .authorized
        dependencies.permissionsHasSpeechRecognitionPermission = SFSpeechRecognizer.authorizationStatus() == .authorized

        let cameraAuthStatus = AVCaptureDevice.authorizationStatus(for: .video)
        dependencies.permissionsHasCameraPermission = cameraAuthStatus == .authorized

        // Screen content permission is persisted after the ScreenCaptureKit
        // picker approves it, but it is only useful when real Screen Recording
        // permission is also present.
        // The stored flag only avoids asking macOS again. A grant made in System
        // Settings never touches it, so the probe below is the source of truth.
        let persistedScreenContentPermission = UserDefaults.standard.bool(forKey: "hasScreenContentPermission")
        if dependencies.permissionsHasScreenRecordingPermission != previouslyHadScreenRecording {
            didProbeScreenContentThisLaunch = false
        }
        dependencies.permissionsHasScreenContentPermission = dependencies.permissionsHasScreenRecordingPermission
            && (persistedScreenContentPermission || dependencies.permissionsHasScreenContentPermission)
        if dependencies.permissionsHasScreenRecordingPermission && !persistedScreenContentPermission {
            probeScreenContentPermissionIfNeeded()
        }
        dependencies.permissionsHasFullDiskAccessPermission = KlickMacPrivacyPermissionProbe.hasLikelyFullDiskAccess()
        dependencies.permissionsHasSystemEventsAutomationPermission = KlickMacPrivacyPermissionProbe.hasSystemEventsAutomationPermission(prompt: false)

        // Debug: log permission state on changes
        if previouslyHadAccessibility != dependencies.permissionsHasAccessibilityPermission
            || previouslyHadScreenRecording != dependencies.permissionsHasScreenRecordingPermission
            || previouslyHadMicrophone != dependencies.permissionsHasMicrophonePermission
            || previouslyHadSpeechRecognition != dependencies.permissionsHasSpeechRecognitionPermission
            || previouslyHadCamera != dependencies.permissionsHasCameraPermission
            || previouslyHadScreenContent != dependencies.permissionsHasScreenContentPermission
            || previouslyHadFullDiskAccess != dependencies.permissionsHasFullDiskAccessPermission
            || previouslyHadSystemEventsAutomation != dependencies.permissionsHasSystemEventsAutomationPermission {
            print("Permissions — accessibility: \(dependencies.permissionsHasAccessibilityPermission), screen: \(dependencies.permissionsHasScreenRecordingPermission), mic: \(dependencies.permissionsHasMicrophonePermission), camera: \(dependencies.permissionsHasCameraPermission), screenContent: \(dependencies.permissionsHasScreenContentPermission), fullDiskAccess: \(dependencies.permissionsHasFullDiskAccessPermission), systemEventsAutomation: \(dependencies.permissionsHasSystemEventsAutomationPermission), speechRecognition: \(dependencies.permissionsHasSpeechRecognitionPermission)")
        }

        // Track individual permission grants as they happen
        if !previouslyHadAccessibility && dependencies.permissionsHasAccessibilityPermission {
            ClickyAnalytics.trackPermissionGranted(permission: "accessibility")
            if dependencies.permissionsHasCompletedOnboarding && dependencies.permissionsIsClickyCursorEnabled && !dependencies.permissionsIsKlickTourActive {
                dependencies.permissionsShowCursorOverlayIfAvailable()
                print("[OpenClicky][Cursor] overlay shown after accessibility grant")
            }
        }
        if !previouslyHadScreenRecording && dependencies.permissionsHasScreenRecordingPermission {
            ClickyAnalytics.trackPermissionGranted(permission: "screen_recording")
        }
        if !previouslyHadMicrophone && dependencies.permissionsHasMicrophonePermission {
            ClickyAnalytics.trackPermissionGranted(permission: "microphone")
            dependencies.permissionsWarmRealtimeVoiceInputIfNeeded(reason: "microphone_permission_granted")
        }
        if !previouslyHadCamera && dependencies.permissionsHasCameraPermission {
            ClickyAnalytics.trackPermissionGranted(permission: "camera")
        }
        if !previouslyHadFullDiskAccess && dependencies.permissionsHasFullDiskAccessPermission {
            ClickyAnalytics.trackPermissionGranted(permission: "full_disk_access")
        }
        if !previouslyHadSystemEventsAutomation && dependencies.permissionsHasSystemEventsAutomationPermission {
            ClickyAnalytics.trackPermissionGranted(permission: "system_events_automation")
        }
        if !previouslyHadSpeechRecognition && dependencies.permissionsHasSpeechRecognitionPermission {
            ClickyAnalytics.trackPermissionGranted(permission: "speech_recognition")
            if dependencies.permissionsVoiceActivationMode.usesWakeWord {
                dependencies.permissionsIsWakeWordPausedByShortcut = false
                dependencies.permissionsStartWakeWordListeningIfNeeded(reason: "speech_permission_granted")
            }
        }

        if !previouslyHadAll && allPermissionsGranted {
            ClickyAnalytics.trackAllPermissionsGranted()
        }

        if dependencies.permissionsHasMicrophonePermission, dependencies.permissionsVoiceActivationMode == .alwaysWakeWord {
            if dependencies.permissionsHasSpeechRecognitionPermission {
                dependencies.permissionsStartWakeWordListeningIfNeeded(reason: "permissions_refreshed")
            }
        } else if !dependencies.permissionsHasMicrophonePermission {
            dependencies.permissionsWakeWordManager.stop(reason: "microphone_permission_missing")
        }
    }

    /// Screen Content is a ScreenCaptureKit capability, not a stored choice, so the
    /// only truthful answer comes from a real call. macOS couples it to Screen
    /// Recording, therefore the probe only runs once that permission is granted.
    func probeScreenContentPermissionIfNeeded() {
        guard let dependencies else { return }
        guard dependencies.permissionsHasScreenRecordingPermission else { return }
        guard !dependencies.permissionsIsProbingScreenContent, !didProbeScreenContentThisLaunch else { return }
        didProbeScreenContentThisLaunch = true
        dependencies.permissionsIsProbingScreenContent = true
        Task { [weak self] in
            var granted = false
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                granted = !content.displays.isEmpty
            } catch {
                granted = false
            }
            await MainActor.run {
                guard let dependencies = self?.dependencies else { return }
                dependencies.permissionsIsProbingScreenContent = false
                dependencies.permissionsHasScreenContentPermission = granted
                UserDefaults.standard.set(granted, forKey: "hasScreenContentPermission")
                print("Screen content probe — granted: \(granted)")
            }
        }
    }

    /// Triggers the macOS screen content picker by performing a dummy
    /// screenshot capture. Once the user approves, we persist the grant
    /// so they're never asked again during onboarding.
    func requestScreenContentPermission() {
        guard let dependencies else { return }
        guard !dependencies.permissionsIsRequestingScreenContent else { return }
        dependencies.permissionsIsRequestingScreenContent = true
        Task { [weak self] in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first else {
                    await MainActor.run { self?.dependencies?.permissionsIsRequestingScreenContent = false }
                    return
                }
                let filter = SCContentFilter(display: display, excludingWindows: [])
                let config = SCStreamConfiguration()
                config.width = 320
                config.height = 240
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                // Verify the capture actually returned real content — a 0x0 or
                // fully-empty image means the user denied the prompt.
                let didCapture = image.width > 0 && image.height > 0
                print("Screen content capture result - width: \(image.width), height: \(image.height), didCapture: \(didCapture)")
                await MainActor.run {
                    guard let dependencies = self?.dependencies else { return }
                    dependencies.permissionsIsRequestingScreenContent = false
                    guard didCapture else { return }
                    dependencies.permissionsHasScreenContentPermission = true
                    UserDefaults.standard.set(true, forKey: "hasScreenContentPermission")
                    ClickyAnalytics.trackPermissionGranted(permission: "screen_content")

                    // If onboarding was already completed, show the cursor overlay now
                    if dependencies.permissionsHasCompletedOnboarding && !dependencies.permissionsIsOverlayVisible && dependencies.permissionsIsClickyCursorEnabled {
                        dependencies.permissionsShowCursorOverlayIfAvailable()
                    }
                }
            } catch {
                print("Screen content permission request failed: \(error)")
                await MainActor.run {
                    guard let dependencies = self?.dependencies else { return }
                    dependencies.permissionsIsRequestingScreenContent = false
                    dependencies.permissionsHasScreenContentPermission = false
                    UserDefaults.standard.set(false, forKey: "hasScreenContentPermission")
                }
            }
        }
    }

    /// Triggers the system microphone prompt if the user has never been asked.
    /// Once granted/denied the status sticks and polling picks it up.
    private func promptForMicrophoneIfNotDetermined() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            Task { @MainActor [weak self] in
                self?.dependencies?.permissionsHasMicrophonePermission = granted
            }
        }
    }

    /// Triggers the system camera prompt if the user has never been asked.
    /// Once granted/denied the status sticks and polling picks it up.
    private func promptForCameraIfNotDetermined() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined else { return }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            Task { @MainActor [weak self] in
                self?.dependencies?.permissionsHasCameraPermission = granted
            }
        }
    }

    /// Public entry point used by the permission guide and first-run onboarding
    /// to surface the native camera prompt. If the user has already responded,
    /// fall back to opening System Settings so they can flip the toggle.
    func requestCameraPermission() {
        guard let dependencies else { return }
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .notDetermined:
            promptForCameraIfNotDetermined()
        case .denied, .restricted:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                NSWorkspace.shared.open(url)
            }
        case .authorized:
            dependencies.permissionsHasCameraPermission = true
        @unknown default:
            break
        }
    }

    func requestSpeechRecognitionPermission() {
        guard let dependencies else { return }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            dependencies.permissionsHasSpeechRecognitionPermission = true
            if dependencies.permissionsVoiceActivationMode.usesWakeWord {
                dependencies.permissionsIsWakeWordPausedByShortcut = false
                dependencies.permissionsStartWakeWordListeningIfNeeded(reason: "speech_permission_requested")
            }
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                Task { @MainActor [weak self] in
                    guard let self, let dependencies = self.dependencies else { return }
                    dependencies.permissionsHasSpeechRecognitionPermission = (status == .authorized)
                    if status == .authorized {
                        if dependencies.permissionsVoiceActivationMode.usesWakeWord {
                            dependencies.permissionsIsWakeWordPausedByShortcut = false
                            dependencies.permissionsStartWakeWordListeningIfNeeded(reason: "speech_permission_granted")
                        }
                    } else {
                        self.openSpeechRecognitionPrivacySettings()
                    }
                }
            }
        case .denied, .restricted:
            openSpeechRecognitionPrivacySettings()
        @unknown default:
            break
        }
    }

    private func openSpeechRecognitionPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Called when the permission guide or first-run onboarding becomes visible
    /// to request the base voice permission. Camera is requested only when the
    /// user enables a camera-specific feature.
    func requestPendingPermissionPrompts() {
        promptForMicrophoneIfNotDetermined()
    }

    /// Polls all permissions frequently so the UI updates live after the
    /// user grants them in System Settings. Screen Recording is the exception —
    /// macOS requires an app restart for that one to take effect.
    func startPermissionPolling() {
        accessibilityCheckTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAllPermissions()
            }
        }
    }

    func stopPermissionPolling() {
        accessibilityCheckTimer?.invalidate()
        accessibilityCheckTimer = nil
    }
}
