//
//  ComputerUseCoordinator.swift
//  cursor-buddy
//
//  Extracted from CompanionManager.swift (Phase 2 structural refactoring).
//  Hosts native and background computer-use dispatch helpers: pointer, click
//  pulse, external control click, app-targeted search/key/type, and direct
//  click/type/pressKey/scroll/Messages-search execution.
//

import AppKit
import Foundation
import OCComputerUseCore

struct KlickAppOpenRequest {
    let appName: String
    let instruction: String
}

struct KlickNativeTypeRequest {
    let text: String
    let targetDescription: String
}

struct KlickNativeKeyPressRequest {
    let key: String
    let modifiers: [String]
    let targetDescription: String
}

enum KlickNativeClickKind: String {
    case single, double, right
}

struct KlickNativeClickRequest {
    let targetDescription: String
    let targetPhrase: String?
    let prefersLastPointedElement: Bool
    var clickKind: KlickNativeClickKind = .single
}

struct KlickNativeScrollRequest {
    enum Direction: String { case up, down, top, bottom }
    let direction: Direction
    let amountPixels: Int32
    let targetDescription: String
}

struct KlickMessagesSearchRequest {
    let personName: String
    let instruction: String
}

struct KlickCompositeAppSearchActionRequest {
    let appName: String
    let query: String
    let instruction: String
}


@MainActor
protocol ComputerUseCoordinatorDependencies: AnyObject {
    var computerUseCursorOverlayState: CursorOverlayState { get }
    var computerUseDetectedElementScreenLocation: CGPoint? { get set }
    var computerUseDetectedElementDisplayFrame: CGRect? { get set }
    var computerUseDetectedElementBubbleText: String? { get set }
    var computerUseDetectedElementReturnsImmediately: Bool { get set }
    var computerUseSelectedBackend: KlickComputerUseBackendID { get }
    var computerUseNativeController: KlickNativeComputerUseController { get }
    var computerUseBackgroundController: KlickBackgroundComputerUseController { get }
    var computerUseSelectedModel: String { get }
    var computerUseSelectedComputerUseModel: String { get }
    var computerUseLastTranscript: String? { get }
    var computerUseActiveRequestTiming: KlickRequestTiming? { get }
    var computerUseLastDirectHandledRequestID: String? { get set }
    var computerUseLatestVoiceResponseCard: ClickyResponseCard? { get set }
    func computerUseShowCursorOverlayIfAvailable()
    func computerUseInterruptCurrentVoiceResponse()
    func computerUseSpeakShortSystemResponse(_ text: String)
    func computerUseMarkRequestExecutionStarted(
        route: String,
        timing: KlickRequestTiming?,
        extra: [String: Any]
    ) -> Date
    func computerUseMarkRequestCompleted(
        route: String,
        executionStartedAt: Date?,
        timing: KlickRequestTiming?,
        status: String,
        extra: [String: Any]
    )
    @discardableResult
    func computerUseOpenRequestedApplication(
        _ request: KlickAppOpenRequest,
        shouldSpeak: Bool,
        logTiming: Bool
    ) -> Bool
    @discardableResult
    func computerUseRefuseActionForDisabledSetting(
        setting: KlickRequiredSetting,
        action: KlickBlockedAction
    ) -> Bool
    func computerUseActivateRunningApplication(named appName: String)
    func computerUseWaitForNativeWindow(for appName: String) async -> KlickComputerUseWindowInfo?
    func computerUseCaptureAllScreensForVoiceResponseIfAvailable() async throws -> [CompanionScreenCapture]
    func computerUseAnalyzePointingResponse(
        image: (data: Data, label: String),
        capture: CompanionScreenCapture,
        systemPrompt: String,
        userPrompt: String,
        onTextChunk: @MainActor @Sendable @escaping (String) -> Void
    ) async throws -> String
    func computerUseGlobalPoint(
        fromScreenshotPoint point: CGPoint,
        in capture: CompanionScreenCapture
    ) -> CGPoint
}

/// Coordinates native and background computer-use dispatch helpers extracted
/// from `CompanionManager`.
@MainActor
final class ComputerUseCoordinator {
    private weak var dependencies: (any ComputerUseCoordinatorDependencies)?

    var lastPointedElementScreenLocation: CGPoint?
    var lastPointedElementDisplayFrame: CGRect?
    var lastPointedElementLabel: String?
    var lastPointedElementAt: Date?
    private var clickPulseClearTask: Task<Void, Never>?

    init(dependencies: any ComputerUseCoordinatorDependencies) {
        self.dependencies = dependencies
    }

    private func markRequestExecutionStarted(
        route: String,
        timing: KlickRequestTiming? = nil,
        extra: [String: Any] = [:]
    ) -> Date {
        guard let deps = dependencies else { return Date() }
        return deps.computerUseMarkRequestExecutionStarted(route: route, timing: timing, extra: extra)
    }

    private func markRequestCompleted(
        route: String,
        executionStartedAt: Date? = nil,
        timing: KlickRequestTiming? = nil,
        status: String = "success",
        extra: [String: Any] = [:]
    ) {
        dependencies?.computerUseMarkRequestCompleted(
            route: route,
            executionStartedAt: executionStartedAt,
            timing: timing,
            status: status,
            extra: extra
        )
    }

    // MARK: - Cluster A: Pointer, Click Pulse & External Control Click Dispatch

    func clearDetectedElementLocation() {
        guard let deps = dependencies else { return }
        deps.computerUseDetectedElementScreenLocation = nil
        deps.computerUseDetectedElementDisplayFrame = nil
        deps.computerUseDetectedElementBubbleText = nil
        deps.computerUseDetectedElementReturnsImmediately = false
    }

    func showPointerAtScreenPoint(_ point: CGPoint, label: String?, displayFrame: CGRect? = nil, source: String) {
        guard let deps = dependencies else { return }
        let resolvedFrame = displayFrame ?? NSScreen.screen(containingOrNearestTo: point)?.frame
        deps.computerUseDetectedElementDisplayFrame = resolvedFrame
        deps.computerUseDetectedElementBubbleText = CompanionManager.pointingBubbleText(for: label)
        deps.computerUseDetectedElementScreenLocation = point
        Self.moveSystemPointer(to: point)
        rememberPointedElement(at: point, displayFrame: resolvedFrame, label: label)
        deps.computerUseShowCursorOverlayIfAvailable()
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.response.point_applied",
            fields: [
                "source": source,
                "label": label ?? "",
                "screenNumber": 0,
                "x": Int(point.x),
                "y": Int(point.y)
            ]
        )
    }

    func pulseClickIndicator(at screenPoint: CGPoint) {
        guard let deps = dependencies else { return }
        clickPulseClearTask?.cancel()
        let pulseID = UUID()
        deps.computerUseCursorOverlayState.clickPulseScreenPoint = screenPoint
        deps.computerUseCursorOverlayState.clickPulseID = pulseID
        clickPulseClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, let self, let deps = self.dependencies, deps.computerUseCursorOverlayState.clickPulseID == pulseID else { return }
            deps.computerUseCursorOverlayState.clickPulseID = nil
            deps.computerUseCursorOverlayState.clickPulseScreenPoint = nil
        }
    }

    func rememberPointedElement(at point: CGPoint, displayFrame: CGRect?, label: String?) {
        lastPointedElementScreenLocation = point
        lastPointedElementDisplayFrame = displayFrame
        lastPointedElementLabel = label
        lastPointedElementAt = Date()
    }

    static func clampedExternalCursorPoint(_ point: CGPoint) -> CGPoint {
        NSScreen.pointClampedToDesktop(point)
    }

    static func quartzCursorPoint(fromAppKitScreenPoint point: CGPoint) -> CGPoint {
        let targetScreen = NSScreen.screen(containingOrNearestTo: point)
        guard let frame = targetScreen?.frame else { return point }

        // Public bridge coordinates use AppKit/NSEvent space (global desktop,
        // origin at bottom-left). CGWarpMouseCursorPosition expects Quartz
        // display coordinates for the target display (Y axis flipped). Convert
        // here so /cursor x/y matches what agents read from screenshots/AppKit.
        let localY = point.y - frame.minY
        let quartzY = frame.minY + (frame.height - localY)
        return CGPoint(x: point.x, y: quartzY)
    }

    /// Moves the real macOS mouse pointer to an AppKit screen point so the user
    /// sees a pointed element with their own cursor. Quartz expects flipped Y.
    static func moveSystemPointer(to screenPoint: CGPoint) {
        CGWarpMouseCursorPosition(quartzCursorPoint(fromAppKitScreenPoint: screenPoint))
        CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
    }

    func clickExternalControlPoint(_ point: CGPoint, caption: String?) async -> KlickExternalControlResponse {
        guard let deps = dependencies else { return .error(503, "Klick is not ready") }
        let targetPoint = Self.clampedExternalCursorPoint(point)
        // H3/M10: previously this force-enabled native CUA (`setEnabled(true)`)
        // and always called `nativeComputerUseController.click` regardless of
        // the selected backend — so a user who selected Background Computer Use
        // still got a cursor-warping native click, and a user who *disabled* CUA
        // had their preference silently overridden. Now: honor the selector, and
        // treat "disabled" as authoritative (return an error, let the caller
        // decide) instead of flipping it back on.
        if !deps.computerUseNativeController.isEnabled && deps.computerUseSelectedBackend == .nativeSwift {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "error",
                event: "external_control.click_disabled",
                fields: [
                    "executor": "openClickyControl",
                    "reason": "Native computer use is disabled. Enable it in Settings to allow bridge clicks."
                ]
            )
            return .error(409, "Computer use is disabled")
        }
        if deps.computerUseSelectedBackend == .backgroundComputerUse {
            deps.computerUseBackgroundController.refreshStatus()
            if !deps.computerUseBackgroundController.status.isRuntimeReady {
                let reason = deps.computerUseBackgroundController.status.lastErrorMessage ?? deps.computerUseBackgroundController.status.summary
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "error",
                    event: "external_control.click_disabled",
                    fields: [
                        "executor": "openClickyControl",
                        "backend": "backgroundComputerUse",
                        "reason": reason
                    ]
                )
                return .error(409, reason)
            }
            return await clickExternalControlPointViaBackgroundComputerUse(targetPoint, caption: caption)
        }
        return clickExternalControlPointViaNativeComputerUse(targetPoint, caption: caption)
    }

    private func clickExternalControlPointViaNativeComputerUse(_ targetPoint: CGPoint, caption: String?) -> KlickExternalControlResponse {
        guard let deps = dependencies else { return .error(503, "Klick is not ready") }
        do {
            try deps.computerUseNativeController.click(at: targetPoint)
            deps.computerUseDetectedElementScreenLocation = targetPoint
            deps.computerUseDetectedElementDisplayFrame = NSScreen.screen(containingOrNearestTo: targetPoint)?.frame
            deps.computerUseDetectedElementBubbleText = CompanionManager.pointingBubbleText(for: caption)
            rememberPointedElement(at: targetPoint, displayFrame: deps.computerUseDetectedElementDisplayFrame, label: caption)
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "outgoing",
                event: "external_control.click",
                fields: [
                    "executor": "openClickyControl",
                    "executionMethod": "OpenClickyNativeComputerUseController.click",
                    "backend": "nativeSwift",
                    "x": Int(targetPoint.x),
                    "y": Int(targetPoint.y),
                    "caption": caption ?? ""
                ]
            )
            return .ok([
                "clicked": true,
                "x": targetPoint.x,
                "y": targetPoint.y,
                "caption": caption ?? ""
            ])
        } catch {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "error",
                event: "external_control.click_error",
                fields: [
                    "executor": "openClickyControl",
                    "executionMethod": "OpenClickyNativeComputerUseController.click",
                    "backend": "nativeSwift",
                    "x": Int(targetPoint.x),
                    "y": Int(targetPoint.y),
                    "caption": caption ?? "",
                    "error": error.localizedDescription
                ]
            )
            return .error(500, error.localizedDescription)
        }
    }

    private func clickExternalControlPointViaBackgroundComputerUse(_ targetPoint: CGPoint, caption: String?) async -> KlickExternalControlResponse {
        guard let deps = dependencies else { return .error(503, "Klick is not ready") }
        // The bridge caller gave us a GLOBAL display point. BCU clicks in
        // window-screenshot pixel space, so we capture the frontmost window
        // (which also yields the stateToken BCU requires — H4), convert the
        // global point into the window's local screenshot space using the AX
        // window bounds, and post the click through the selected backend. This
        // keeps the bridge honest about the user's backend choice (no cursor
        // warp when BCU is selected). Coordinate conversion: localPoint =
        // (globalPoint - windowOrigin) * (screenshotPixels / windowPoints).
        do {
            let capture = try await deps.computerUseBackgroundController.captureFrontmostWindowAsJPEG()
            guard let window = KlickComputerUseWindowEnumerator.frontmostTargetWindow() else {
                throw KlickComputerUseError.noTargetWindow
            }
            // AX bounds use AppKit bottom-left origin; BCU screenshot is
            // top-left. Convert: flip Y, subtract window origin, scale by
            // retina factor derived from screenshot pixels vs window points.
            let screenFrame = (NSScreen.screen(containingOrNearestTo: targetPoint) ?? NSScreen.main)?.frame ?? .zero
            let globalTopLeftY = screenFrame.height - targetPoint.y
            let localX = (targetPoint.x - window.bounds.x)
            let localY = (globalTopLeftY - (screenFrame.height - window.bounds.y))
            let pointsW = max(window.bounds.width, 1)
            let pointsH = max(window.bounds.height, 1)
            let scaleX = Double(capture.screenshotWidthInPixels) / pointsW
            let scaleY = Double(capture.screenshotHeightInPixels) / pointsH
            let scaled = CGPoint(x: localX * scaleX, y: localY * scaleY)
            _ = try await deps.computerUseBackgroundController.click(
                at: scaled,
                window: capture.windowID,
                targetAppName: caption,
                stateToken: capture.stateToken
            )
            deps.computerUseDetectedElementScreenLocation = targetPoint
            deps.computerUseDetectedElementDisplayFrame = NSScreen.screen(containingOrNearestTo: targetPoint)?.frame
            deps.computerUseDetectedElementBubbleText = CompanionManager.pointingBubbleText(for: caption)
            rememberPointedElement(at: targetPoint, displayFrame: deps.computerUseDetectedElementDisplayFrame, label: caption)
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "outgoing",
                event: "external_control.click",
                fields: [
                    "executor": "openClickyControl",
                    "executionMethod": "OpenClickyBackgroundComputerUseController.click",
                    "backend": "backgroundComputerUse",
                    "x": Int(targetPoint.x),
                    "y": Int(targetPoint.y),
                    "caption": caption ?? ""
                ]
            )
            return .ok([
                "clicked": true,
                "x": targetPoint.x,
                "y": targetPoint.y,
                "caption": caption ?? "",
                "backend": "backgroundComputerUse"
            ])
        } catch let error as KlickBackgroundComputerUseError {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "error",
                event: "external_control.click_error",
                fields: [
                    "executor": "openClickyControl",
                    "executionMethod": "OpenClickyBackgroundComputerUseController.click",
                    "backend": "backgroundComputerUse",
                    "x": Int(targetPoint.x),
                    "y": Int(targetPoint.y),
                    "caption": caption ?? "",
                    "error": error.localizedDescription
                ]
            )
            if case .runtimeUnavailable(let message) = error {
                return .error(409, message)
            }
            return .error(500, error.localizedDescription)
        } catch {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "error",
                event: "external_control.click_error",
                fields: [
                    "executor": "openClickyControl",
                    "executionMethod": "OpenClickyBackgroundComputerUseController.click",
                    "backend": "backgroundComputerUse",
                    "x": Int(targetPoint.x),
                    "y": Int(targetPoint.y),
                    "caption": caption ?? "",
                    "error": error.localizedDescription
                ]
            )
            return .error(500, error.localizedDescription)
        }
    }

    // MARK: - Cluster B: App-Targeted Search, Key Press & Typing Dispatch

    func searchInApplicationUsingSelectedComputerUse(
        _ request: KlickCompositeAppSearchActionRequest,
        backend: KlickComputerUseBackendID
    ) {
        guard let deps = dependencies else { return }
        deps.computerUseInterruptCurrentVoiceResponse()
        let timing = deps.computerUseActiveRequestTiming
        let route = "\(backend.executorID).composite_app_search"
        let executionStartedAt = markRequestExecutionStarted(
            route: route,
            timing: timing,
            extra: [
                "executor": backend.executorID,
                "executionMethod": backend == .backgroundComputerUse
                    ? "BackgroundComputerUse /v1/press_key + /v1/type_text"
                    : "OpenClickyNativeComputerUseController.pressKey/typeText",
                "controller": backend == .backgroundComputerUse
                    ? "OpenClickyBackgroundComputerUseController"
                    : "OpenClickyNativeComputerUseController",
                "appName": request.appName,
                "query": request.query
            ]
        )

        let appRequest = KlickAppOpenRequest(
            appName: request.appName,
            instruction: "Open \(request.appName)."
        )
        guard deps.computerUseOpenRequestedApplication(appRequest, shouldSpeak: false, logTiming: false) else {
            deps.computerUseSpeakShortSystemResponse("i couldn't open \(request.appName) for that search.")
            markRequestCompleted(
                route: route,
                executionStartedAt: executionStartedAt,
                timing: timing,
                status: "failed",
                extra: [
                    "executor": backend.executorID,
                    "executionMethod": "launchApplication(named:)",
                    "appName": request.appName,
                    "query": request.query,
                    "error": "Application could not be opened"
                ]
            )
            return
        }

        deps.computerUseLatestVoiceResponseCard = ClickyResponseCard(
            source: .voice,
            rawText: "searching \(request.appName) for \(request.query).",
            contextTitle: request.instruction
        )
        deps.computerUseSpeakShortSystemResponse("searching \(request.appName) for \(request.query).")

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            do {
                try await pressKeyInApplication("f", modifiers: ["command"], appName: request.appName, backend: backend)
                try? await Task.sleep(nanoseconds: 150_000_000)
                try await pressKeyInApplication("a", modifiers: ["command"], appName: request.appName, backend: backend)
                try await typeTextInApplication(request.query, appName: request.appName, backend: backend)
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "outgoing",
                    event: "\(backend.executorID).composite_app_search",
                    fields: [
                        "executor": backend.executorID,
                        "executionMethod": backend == .backgroundComputerUse
                            ? "BackgroundComputerUse /v1/press_key + /v1/type_text"
                            : "OpenClickyNativeComputerUseController.pressKey/typeText",
                        "appName": request.appName,
                        "query": request.query,
                        "instruction": request.instruction
                    ]
                )
                markRequestCompleted(
                    route: route,
                    executionStartedAt: executionStartedAt,
                    timing: timing,
                    extra: [
                        "executor": backend.executorID,
                        "executionMethod": backend == .backgroundComputerUse
                            ? "BackgroundComputerUse /v1/press_key + /v1/type_text"
                            : "OpenClickyNativeComputerUseController.pressKey/typeText",
                        "appName": request.appName,
                        "query": request.query
                    ]
                )
            } catch {
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "error",
                    event: "\(backend.executorID).composite_app_search_error",
                    fields: [
                        "executor": backend.executorID,
                        "executionMethod": backend == .backgroundComputerUse
                            ? "BackgroundComputerUse /v1/press_key + /v1/type_text"
                            : "OpenClickyNativeComputerUseController.pressKey/typeText",
                        "appName": request.appName,
                        "query": request.query,
                        "error": error.localizedDescription
                    ]
                )
                markRequestCompleted(
                    route: route,
                    executionStartedAt: executionStartedAt,
                    timing: timing,
                    status: "failed",
                    extra: [
                        "executor": backend.executorID,
                        "executionMethod": backend == .backgroundComputerUse
                            ? "BackgroundComputerUse /v1/press_key + /v1/type_text"
                            : "OpenClickyNativeComputerUseController.pressKey/typeText",
                        "appName": request.appName,
                        "query": request.query,
                        "error": error.localizedDescription
                    ]
                )
            }
        }
    }

    func pressKeyInApplicationUsingSelectedComputerUse(
        _ request: KlickNativeKeyPressRequest,
        appName: String,
        instruction: String,
        backend: KlickComputerUseBackendID
    ) {
        guard let deps = dependencies else { return }
        deps.computerUseInterruptCurrentVoiceResponse()
        let timing = deps.computerUseActiveRequestTiming
        let route = "\(backend.executorID).composite_app_key"
        let executionStartedAt = markRequestExecutionStarted(
            route: route,
            timing: timing,
            extra: [
                "executor": backend.executorID,
                "executionMethod": backend == .backgroundComputerUse
                    ? "BackgroundComputerUse /v1/press_key"
                    : "OpenClickyNativeComputerUseController.pressKey",
                "controller": backend == .backgroundComputerUse
                    ? "OpenClickyBackgroundComputerUseController"
                    : "OpenClickyNativeComputerUseController",
                "appName": appName,
                "key": request.key,
                "modifiers": request.modifiers.joined(separator: ",")
            ]
        )

        let appRequest = KlickAppOpenRequest(
            appName: appName,
            instruction: "Open \(appName)."
        )
        guard deps.computerUseOpenRequestedApplication(appRequest, shouldSpeak: false, logTiming: false) else {
            deps.computerUseSpeakShortSystemResponse("i couldn't open \(appName) for that key press.")
            markRequestCompleted(
                route: route,
                executionStartedAt: executionStartedAt,
                timing: timing,
                status: "failed",
                extra: [
                    "executor": backend.executorID,
                    "executionMethod": "launchApplication(named:)",
                    "appName": appName,
                    "key": request.key,
                    "error": "Application could not be opened"
                ]
            )
            return
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            do {
                try await pressKeyInApplication(
                    request.key,
                    modifiers: request.modifiers,
                    appName: appName,
                    backend: backend
                )
                let modifierText = request.modifiers.isEmpty ? "" : request.modifiers.joined(separator: " ") + " "
                let acknowledgement = "pressed \(modifierText)\(request.key) in \(appName)."
                deps.computerUseLatestVoiceResponseCard = ClickyResponseCard(
                    source: .voice,
                    rawText: acknowledgement,
                    contextTitle: instruction
                )
                deps.computerUseSpeakShortSystemResponse(acknowledgement)
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "outgoing",
                    event: "\(backend.executorID).composite_app_key",
                    fields: [
                        "executor": backend.executorID,
                        "executionMethod": backend == .backgroundComputerUse
                            ? "BackgroundComputerUse /v1/press_key"
                            : "OpenClickyNativeComputerUseController.pressKey",
                        "appName": appName,
                        "key": request.key,
                        "modifiers": request.modifiers.joined(separator: ",")
                    ]
                )
                markRequestCompleted(
                    route: route,
                    executionStartedAt: executionStartedAt,
                    timing: timing,
                    extra: [
                        "executor": backend.executorID,
                        "executionMethod": backend == .backgroundComputerUse
                            ? "BackgroundComputerUse /v1/press_key"
                            : "OpenClickyNativeComputerUseController.pressKey",
                        "appName": appName,
                        "key": request.key,
                        "modifiers": request.modifiers.joined(separator: ",")
                    ]
                )
            } catch {
                deps.computerUseSpeakShortSystemResponse("\(appName) key press hit a blocker: \(error.localizedDescription)")
                markRequestCompleted(
                    route: route,
                    executionStartedAt: executionStartedAt,
                    timing: timing,
                    status: "failed",
                    extra: [
                        "executor": backend.executorID,
                        "executionMethod": backend == .backgroundComputerUse
                            ? "BackgroundComputerUse /v1/press_key"
                            : "OpenClickyNativeComputerUseController.pressKey",
                        "appName": appName,
                        "key": request.key,
                        "error": error.localizedDescription
                    ]
                )
            }
        }
    }

    func pressKeyInApplication(
        _ key: String,
        modifiers: [String],
        appName: String,
        backend: KlickComputerUseBackendID
    ) async throws {
        guard let deps = dependencies else { throw CancellationError() }
        switch backend {
        case .backgroundComputerUse:
            _ = try await deps.computerUseBackgroundController.pressKey(
                key,
                modifiers: modifiers,
                targetAppName: appName
            )
        case .nativeSwift:
            guard ensureNativeComputerUseEnabledOrRefuse(action: .pressKey) else {
                throw NSError(
                    domain: "OpenClickyComputerUse",
                    code: 13,
                    userInfo: [NSLocalizedDescriptionKey: "Native computer use is disabled."]
                )
            }
            deps.computerUseActivateRunningApplication(named: appName)
            guard let targetWindow = await deps.computerUseWaitForNativeWindow(for: appName) else {
                throw NSError(
                    domain: "OpenClickyCompositeAppAction",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "No \(appName) window available"]
                )
            }
            try deps.computerUseNativeController.pressKey(key, modifiers: modifiers, toPid: targetWindow.pid)
        }
    }

    func typeTextInApplication(
        _ text: String,
        appName: String,
        backend: KlickComputerUseBackendID
    ) async throws {
        guard let deps = dependencies else { throw CancellationError() }
        switch backend {
        case .backgroundComputerUse:
            _ = try await deps.computerUseBackgroundController.typeText(text, targetAppName: appName)
        case .nativeSwift:
            guard ensureNativeComputerUseEnabledOrRefuse(action: .type) else {
                throw NSError(
                    domain: "OpenClickyComputerUse",
                    code: 13,
                    userInfo: [NSLocalizedDescriptionKey: "Native computer use is disabled."]
                )
            }
            deps.computerUseActivateRunningApplication(named: appName)
            guard let targetWindow = await deps.computerUseWaitForNativeWindow(for: appName) else {
                throw NSError(
                    domain: "OpenClickyCompositeAppAction",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "No \(appName) window available"]
                )
            }
            try deps.computerUseNativeController.typeText(text, delayMilliseconds: 8, toPid: targetWindow.pid)
        }
    }

    // MARK: - Cluster C: Native & Background Computer-Use Dispatch

    func searchMessagesUsingSelectedComputerUse(_ request: KlickMessagesSearchRequest) {
        guard let deps = dependencies else { return }
        switch deps.computerUseSelectedBackend {
        case .backgroundComputerUse:
            searchMessagesUsingBackgroundComputerUse(request)
        case .nativeSwift:
            searchMessagesUsingNativeComputerUse(request)
        }
    }

    func typeTextUsingSelectedComputerUse(_ request: KlickNativeTypeRequest) {
        guard let deps = dependencies else { return }
        switch deps.computerUseSelectedBackend {
        case .backgroundComputerUse:
            typeTextUsingBackgroundComputerUse(request)
        case .nativeSwift:
            typeTextUsingNativeComputerUse(request)
        }
    }

    func pressKeyUsingSelectedComputerUse(_ request: KlickNativeKeyPressRequest, shouldSpeak: Bool = true) {
        guard let deps = dependencies else { return }
        switch deps.computerUseSelectedBackend {
        case .backgroundComputerUse:
            pressKeyUsingBackgroundComputerUse(request, shouldSpeak: shouldSpeak)
        case .nativeSwift:
            pressKeyUsingNativeComputerUse(request, shouldSpeak: shouldSpeak)
        }
    }

    func clickUsingSelectedComputerUse(_ request: KlickNativeClickRequest) {
        guard let deps = dependencies else { return }
        switch deps.computerUseSelectedBackend {
        case .backgroundComputerUse:
            clickUsingBackgroundComputerUse(request)
        case .nativeSwift:
            clickUsingNativeComputerUse(request)
        }
    }

    /// A requested action needs "Let Klick click and type for me". When that
    /// switch is off, say so and open Settings at the switch instead of acting.
    /// Returns true when enabled (action may proceed).
    @discardableResult
    func ensureNativeComputerUseEnabledOrRefuse(action: KlickBlockedAction) -> Bool {
        guard let deps = dependencies else { return false }
        if deps.computerUseNativeController.isEnabled { return true }
        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "error",
            event: "native_cua.refused_disabled",
            fields: [
                "executor": "native_cua",
                "action": action.rawValue,
                "reason": "Native computer use is disabled; action refused instead of force-enabling."
            ]
        )
        return deps.computerUseRefuseActionForDisabledSetting(setting: .clickAndType, action: action)
    }

    private func clickUsingBackgroundComputerUse(_ request: KlickNativeClickRequest) {
        guard let deps = dependencies else { return }
        deps.computerUseInterruptCurrentVoiceResponse()
        let timing = deps.computerUseActiveRequestTiming
        let executionStartedAt = markRequestExecutionStarted(
            route: "background_computer_use.click",
            timing: timing,
            extra: [
                "executor": "background_computer_use",
                "executionMethod": "OpenClickyBackgroundComputerUseController.click",
                "controller": "OpenClickyBackgroundComputerUseController",
                "targetPhrase": request.targetPhrase ?? ""
            ]
        )

        Task { @MainActor in
            do {
                // Background Computer Use clicks in WINDOW-SCREENSHOT pixel
                // space, not global display points. Capture the BCU window,
                // point against THAT screenshot, then send the raw screenshot
                // coordinate straight to /v1/click.
                let capture = try await deps.computerUseBackgroundController.captureFrontmostWindowAsJPEG()
                let pointingCapture = CompanionScreenCapture(
                    imageData: capture.imageData,
                    label: capture.displayTitle,
                    appName: request.targetPhrase,
                    bundleIdentifier: capture.bundleID,
                    isCursorScreen: false,
                    displayWidthInPoints: capture.screenshotWidthInPixels,
                    displayHeightInPoints: capture.screenshotHeightInPixels,
                    displayNativeWidthInPixels: capture.screenshotWidthInPixels,
                    displayNativeHeightInPixels: capture.screenshotHeightInPixels,
                    displayFrame: .zero,
                    screenshotWidthInPixels: capture.screenshotWidthInPixels,
                    screenshotHeightInPixels: capture.screenshotHeightInPixels
                )
                let dimensionInfo = " (image dimensions: \(capture.screenshotWidthInPixels)x\(capture.screenshotHeightInPixels) pixels)"
                let response = try await deps.computerUseAnalyzePointingResponse(
                    image: (data: capture.imageData, label: pointingCapture.label + dimensionInfo),
                    capture: pointingCapture,
                    systemPrompt: CompanionManager.nativeClickPointingSystemPrompt,
                    userPrompt: request.targetDescription,
                    onTextChunk: { _ in }
                )
                let parseResult = CompanionManager.parsePointingCoordinates(from: response)
                guard let pointCoordinate = parseResult.coordinate else {
                    deps.computerUseSpeakShortSystemResponse("i couldn't find that to click.")
                    markRequestCompleted(
                        route: "background_computer_use.click",
                        executionStartedAt: executionStartedAt,
                        timing: timing,
                        status: "failed",
                        extra: [
                            "executor": "background_computer_use",
                            "executionMethod": "analyzeComputerUsePointingResponse",
                            "targetPhrase": request.targetPhrase ?? "",
                            "error": "No click coordinate"
                        ]
                    )
                    return
                }

                let result = try await deps.computerUseBackgroundController.click(
                    at: pointCoordinate,
                    window: capture.windowID,
                    targetAppName: request.targetPhrase,
                    stateToken: capture.stateToken
                )
                let spokenLabel = parseResult.elementLabel ?? request.targetPhrase
                deps.computerUseSpeakShortSystemResponse(spokenLabel.map { "clicked \($0)." } ?? "clicked that.")
                markRequestCompleted(
                    route: "background_computer_use.click",
                    executionStartedAt: executionStartedAt,
                    timing: timing,
                    extra: [
                        "executor": "background_computer_use",
                        "executionMethod": "OpenClickyBackgroundComputerUseController.click",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "window": capture.windowID,
                        "x": Int(pointCoordinate.x),
                        "y": Int(pointCoordinate.y),
                        "summary": result.summary
                    ]
                )
            } catch {
                deps.computerUseSpeakShortSystemResponse("i couldn't click that through background computer use.")
                markRequestCompleted(
                    route: "background_computer_use.click",
                    executionStartedAt: executionStartedAt,
                    timing: timing,
                    status: "failed",
                    extra: [
                        "executor": "background_computer_use",
                        "executionMethod": "OpenClickyBackgroundComputerUseController.click",
                        "error": error.localizedDescription
                    ]
                )
            }
        }
    }

    func scrollUsingNativeComputerUse(_ request: KlickNativeScrollRequest) {
        guard let deps = dependencies else { return }
        deps.computerUseInterruptCurrentVoiceResponse()
        let timing = deps.computerUseActiveRequestTiming
        let executionStartedAt = markRequestExecutionStarted(
            route: "native_cua.scroll",
            timing: timing,
            extra: [
                "executor": "native_cua",
                "executionMethod": "OpenClickyNativeComputerUseController.scroll",
                "direction": request.direction.rawValue,
                "amountPixels": Int(request.amountPixels)
            ]
        )

        guard ensureNativeComputerUseEnabledOrRefuse(action: .click) else { return }

        KlickInputFocusReturn.restorePreviousAppIfNeeded()

        guard let window = KlickComputerUseWindowEnumerator.frontmostTargetWindow() else {
            deps.computerUseSpeakShortSystemResponse("i don't have a target window to scroll.")
            markRequestCompleted(
                route: "native_cua.scroll",
                executionStartedAt: executionStartedAt,
                timing: timing,
                status: "failed",
                extra: ["error": "No target window"]
            )
            return
        }

        let bounds = KlickAccessibilitySnapshot.appKitFrame(from: window.bounds)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        _ = KlickAccessibilitySnapshot.activateApp(pid: window.pid)

        let deltaY: Int32 = (request.direction == .up || request.direction == .top) ? request.amountPixels : -request.amountPixels
        do {
            try deps.computerUseNativeController.scroll(at: center, deltaY: deltaY)
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "outgoing",
                event: "native_cua.scroll",
                fields: [
                    "direction": request.direction.rawValue,
                    "deltaY": Int(deltaY),
                    "target": window.agentContextNote
                ]
            )
            switch request.direction {
            case .up: deps.computerUseSpeakShortSystemResponse("scrolled up.")
            case .down: deps.computerUseSpeakShortSystemResponse("scrolled down.")
            case .top: deps.computerUseSpeakShortSystemResponse("scrolled to the top.")
            case .bottom: deps.computerUseSpeakShortSystemResponse("scrolled to the bottom.")
            }
            markRequestCompleted(
                route: "native_cua.scroll",
                executionStartedAt: executionStartedAt,
                timing: timing,
                extra: [
                    "executor": "native_cua",
                    "executionMethod": "OpenClickyNativeComputerUseController.scroll",
                    "direction": request.direction.rawValue
                ]
            )
        } catch {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "error",
                event: "native_cua.scroll_error",
                fields: [
                    "direction": request.direction.rawValue,
                    "error": error.localizedDescription
                ]
            )
            deps.computerUseSpeakShortSystemResponse("native scrolling hit a blocker: \(error.localizedDescription)")
            markRequestCompleted(
                route: "native_cua.scroll",
                executionStartedAt: executionStartedAt,
                timing: timing,
                status: "failed",
                extra: ["error": error.localizedDescription]
            )
        }
    }

    private func clickUsingNativeComputerUse(_ request: KlickNativeClickRequest) {
        guard let deps = dependencies else { return }
        deps.computerUseInterruptCurrentVoiceResponse()
        let timing = deps.computerUseActiveRequestTiming
        deps.computerUseLastDirectHandledRequestID = timing?.requestID
        let pointingResolver = CompanionManager.computerUsePointingResolver(
            selectedVoiceModelID: deps.computerUseSelectedModel,
            selectedComputerUseModelID: deps.computerUseSelectedComputerUseModel
        )
        let resolvedPointingModel: String = {
            switch pointingResolver {
            case .openAIRealtime:
                return deps.computerUseSelectedModel
            case .codexCLI, .openAIResponses:
                return ClickyCodexBackend.resolvedModelID(for: deps.computerUseSelectedComputerUseModel)
            case .anthropicAPI, .unsupported:
                return deps.computerUseSelectedComputerUseModel
            }
        }()
        let executionStartedAt = markRequestExecutionStarted(
            route: "native_cua.click",
            timing: timing,
            extra: [
                "executor": "native_cua",
                "executionMethod": "OpenClickyNativeComputerUseController.click",
                "controller": "OpenClickyNativeComputerUseController",
                "targetPhrase": request.targetPhrase ?? "",
                "prefersLastPointedElement": request.prefersLastPointedElement,
                "pointingResolver": pointingResolver.rawValue,
                "pointingModel": resolvedPointingModel
            ]
        )

        if !ensureNativeComputerUseEnabledOrRefuse(action: .click) {
            return
        }

        if request.prefersLastPointedElement,
           let point = lastPointedElementScreenLocation,
           let pointedAt = lastPointedElementAt,
           Date().timeIntervalSince(pointedAt) <= 120 {
            performNativeClick(
                at: point,
                displayFrame: lastPointedElementDisplayFrame,
                label: lastPointedElementLabel,
                request: request,
                executionStartedAt: executionStartedAt,
                timing: timing
            )
            return
        }

        Task { @MainActor in
            do {
                let screenCaptures = try await deps.computerUseCaptureAllScreensForVoiceResponseIfAvailable()
                let liveMouseLocation = NSEvent.mouseLocation
                let targetScreenCapture = screenCaptures.first { $0.displayFrame.contains(liveMouseLocation) }
                    ?? screenCaptures.first(where: { $0.isCursorScreen })
                    ?? screenCaptures.first

                guard let targetScreenCapture else {
                    throw NSError(
                        domain: "OpenClickyNativeClick",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "No screen capture available"]
                    )
                }

                let targetWindow = KlickComputerUseWindowEnumerator.frontmostTargetWindow()
                let axSnapshot = targetWindow.flatMap {
                    KlickAccessibilitySnapshot.build(
                        forPid: $0.pid,
                        targetWindowFrame: KlickAccessibilitySnapshot.appKitFrame(from: $0.bounds)
                    )
                }
                let userPrompt: String
                if let axSnapshot {
                    userPrompt = """
                    \(request.targetDescription)

                    Accessibility elements (prefer these refs):
                    \(axSnapshot.promptText)
                    """
                } else {
                    userPrompt = request.targetDescription
                }

                let dimensionInfo = " (image dimensions: \(targetScreenCapture.screenshotWidthInPixels)x\(targetScreenCapture.screenshotHeightInPixels) pixels)"
                let response = try await deps.computerUseAnalyzePointingResponse(
                    image: (data: targetScreenCapture.imageData, label: targetScreenCapture.label + dimensionInfo),
                    capture: targetScreenCapture,
                    systemPrompt: CompanionManager.nativeClickPointingSystemPrompt,
                    userPrompt: userPrompt,
                    onTextChunk: { _ in }
                )
                let parseResult = CompanionManager.parsePointingCoordinates(from: response)
                if let elementRef = parseResult.elementRef,
                   let axSnapshot,
                   let method = ({ () -> String? in
                       switch request.clickKind {
                       case .single: return KlickAccessibilitySnapshot.click(ref: elementRef, in: axSnapshot)
                       case .double: return KlickAccessibilitySnapshot.doubleClick(ref: elementRef, in: axSnapshot)
                       case .right: return KlickAccessibilitySnapshot.rightClick(ref: elementRef, in: axSnapshot)
                       }
                   })(),
                   let matchedElement = axSnapshot.elements.first(where: { $0.ref == elementRef }) {
                    let resolvedLabel = parseResult.elementLabel ?? matchedElement.title
                    let clickPoint = CGPoint(x: matchedElement.frame.midX, y: matchedElement.frame.midY)
                    let targetDisplayFrame = NSScreen.screens.first(where: { $0.frame.contains(clickPoint) })?.frame
                        ?? targetScreenCapture.displayFrame
                    KlickMessageLogStore.shared.append(
                        lane: "computer-use",
                        direction: "outgoing",
                        event: "ax_ref_click",
                        fields: [
                            "ref": elementRef,
                            "method": method,
                            "label": resolvedLabel
                        ]
                    )
                    recordNativeClickSuccess(
                        at: clickPoint,
                        displayFrame: targetDisplayFrame,
                        label: resolvedLabel,
                        request: request,
                        executionStartedAt: executionStartedAt,
                        timing: timing,
                        executionMethod: "OpenClickyAccessibilitySnapshot.click(\(method))"
                    )
                    return
                }
                let globalLocation: CGPoint
                let targetDisplayFrame: CGRect?
                let resolvedLabel: String?
                if let pointCoordinate = parseResult.coordinate {
                    globalLocation = deps.computerUseGlobalPoint(fromScreenshotPoint: pointCoordinate, in: targetScreenCapture)
                    targetDisplayFrame = targetScreenCapture.displayFrame
                    resolvedLabel = parseResult.elementLabel ?? request.targetPhrase
                } else if let elementRef = parseResult.elementRef,
                          let matchedElement = axSnapshot?.elements.first(where: { $0.ref == elementRef }),
                          matchedElement.frame.width > 1,
                          matchedElement.frame.height > 1 {
                    let frameCenter = CGPoint(x: matchedElement.frame.midX, y: matchedElement.frame.midY)
                    globalLocation = frameCenter
                    targetDisplayFrame = NSScreen.screens.first(where: { $0.frame.contains(frameCenter) })?.frame
                        ?? targetScreenCapture.displayFrame
                    resolvedLabel = parseResult.elementLabel ?? (matchedElement.title.isEmpty ? request.targetPhrase : matchedElement.title)
                } else {
                    deps.computerUseSpeakShortSystemResponse("i couldn't find that to click.")
                    markRequestCompleted(
                        route: "native_cua.click",
                        executionStartedAt: executionStartedAt,
                        timing: timing,
                        status: "failed",
                        extra: [
                            "executor": "native_cua",
                            "executionMethod": "analyzeComputerUsePointingResponse",
                            "controller": "OpenClickyNativeComputerUseController",
                            "targetPhrase": request.targetPhrase ?? "",
                            "error": "No click coordinate",
                            "pointingResolver": pointingResolver.rawValue,
                            "pointingModel": resolvedPointingModel,
                            "hadAXSnapshot": targetWindow != nil,
                            "axElementCount": axSnapshot?.elements.count ?? 0
                        ]
                    )
                    return
                }

                performNativeClick(
                    at: globalLocation,
                    displayFrame: targetDisplayFrame,
                    label: resolvedLabel,
                    request: request,
                    executionStartedAt: executionStartedAt,
                    timing: timing
                )
            } catch {
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "error",
                    event: "native_cua.click_error",
                    fields: [
                        "executor": "native_cua",
                        "executionMethod": "OpenClickyNativeComputerUseController.click",
                        "controller": "OpenClickyNativeComputerUseController",
                        "targetPhrase": request.targetPhrase ?? "",
                        "error": error.localizedDescription
                    ]
                )
                deps.computerUseSpeakShortSystemResponse("clicking hit a blocker: \(error.localizedDescription)")
                markRequestCompleted(
                    route: "native_cua.click",
                    executionStartedAt: executionStartedAt,
                    timing: timing,
                    status: "failed",
                    extra: [
                        "executor": "native_cua",
                        "executionMethod": "OpenClickyNativeComputerUseController.click",
                        "controller": "OpenClickyNativeComputerUseController",
                        "targetPhrase": request.targetPhrase ?? "",
                        "error": error.localizedDescription
                    ]
                )
            }
        }
    }

    private func performNativeClick(
        at point: CGPoint,
        displayFrame: CGRect?,
        label: String?,
        request: KlickNativeClickRequest,
        executionStartedAt: Date,
        timing: KlickRequestTiming?
    ) {
        guard let deps = dependencies else { return }
        do {
            switch request.clickKind {
            case .double:
                try deps.computerUseNativeController.doubleClick(at: point)
            case .right:
                try deps.computerUseNativeController.rightClick(at: point)
            case .single:
                try deps.computerUseNativeController.click(at: point)
            }
            recordNativeClickSuccess(
                at: point,
                displayFrame: displayFrame,
                label: label,
                request: request,
                executionStartedAt: executionStartedAt,
                timing: timing
            )
        } catch {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "error",
                event: "native_cua.click_error",
                fields: [
                    "executor": "native_cua",
                    "executionMethod": "OpenClickyNativeComputerUseController.click",
                    "controller": "OpenClickyNativeComputerUseController",
                    "targetPhrase": request.targetPhrase ?? "",
                    "error": error.localizedDescription
                ]
            )
            deps.computerUseSpeakShortSystemResponse("native clicking hit a blocker: \(error.localizedDescription)")
            markRequestCompleted(
                route: "native_cua.click",
                executionStartedAt: executionStartedAt,
                timing: timing,
                status: "failed",
                extra: [
                    "executor": "native_cua",
                    "executionMethod": "OpenClickyNativeComputerUseController.click",
                    "controller": "OpenClickyNativeComputerUseController",
                    "targetPhrase": request.targetPhrase ?? "",
                    "error": error.localizedDescription
                ]
            )
        }
    }

    private func recordNativeClickSuccess(
        at point: CGPoint,
        displayFrame: CGRect?,
        label: String?,
        request: KlickNativeClickRequest,
        executionStartedAt: Date,
        timing: KlickRequestTiming?,
        executionMethod: String = "OpenClickyNativeComputerUseController.click"
    ) {
        guard let deps = dependencies else { return }
        deps.computerUseDetectedElementScreenLocation = point
        deps.computerUseDetectedElementDisplayFrame = displayFrame
        deps.computerUseDetectedElementBubbleText = CompanionManager.pointingBubbleText(for: label)
        rememberPointedElement(at: point, displayFrame: displayFrame, label: label)
        deps.computerUseLatestVoiceResponseCard = ClickyResponseCard(
            source: .voice,
            rawText: "clicked \(label ?? request.targetPhrase ?? "that").",
            contextTitle: request.targetDescription
        )
        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "outgoing",
            event: "native_cua.click",
            fields: [
                "executor": "native_cua",
                "executionMethod": executionMethod,
                "controller": "OpenClickyNativeComputerUseController",
                "targetPhrase": request.targetPhrase ?? "",
                "label": label ?? "",
                "x": Int(point.x),
                "y": Int(point.y)
            ]
        )
        deps.computerUseSpeakShortSystemResponse("clicked \(label ?? request.targetPhrase ?? "that").")
        markRequestCompleted(
            route: "native_cua.click",
            executionStartedAt: executionStartedAt,
            timing: timing,
            extra: [
                "executor": "native_cua",
                "executionMethod": executionMethod,
                "controller": "OpenClickyNativeComputerUseController",
                "targetPhrase": request.targetPhrase ?? "",
                "label": label ?? "",
                "x": Int(point.x),
                "y": Int(point.y)
            ]
        )
    }

    private func searchMessagesUsingBackgroundComputerUse(_ request: KlickMessagesSearchRequest) {
        guard let deps = dependencies else { return }
        deps.computerUseInterruptCurrentVoiceResponse()
        let timing = deps.computerUseActiveRequestTiming
        let executionStartedAt = markRequestExecutionStarted(
            route: "background_computer_use.messages_search",
            timing: timing,
            extra: [
                "executor": "background_computer_use",
                "executionMethod": "BackgroundComputerUse /v1/press_key + /v1/type_text",
                "controller": "OpenClickyBackgroundComputerUseController",
                "appName": "Messages",
                "personName": request.personName,
                "runtimeStatus": deps.computerUseBackgroundController.status.summary
            ]
        )
        let appRequest = KlickAppOpenRequest(appName: "Messages", instruction: "Open Messages.")
        _ = deps.computerUseOpenRequestedApplication(appRequest, shouldSpeak: false, logTiming: false)
        deps.computerUseLatestVoiceResponseCard = ClickyResponseCard(
            source: .voice,
            rawText: "searching Messages for \(request.personName).",
            contextTitle: "Background Computer Use"
        )

        let personName = request.personName
        let instruction = request.instruction
        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "outgoing",
            event: "background_computer_use.messages_search_started",
            fields: [
                "executor": "background_computer_use",
                "executionMethod": "BackgroundComputerUse /v1/press_key + /v1/type_text",
                "controller": "OpenClickyBackgroundComputerUseController",
                "appName": "Messages",
                "personName": personName,
                "instruction": instruction,
                "runtimeStatus": deps.computerUseBackgroundController.status.summary
            ]
        )

        Task { @MainActor in
            do {
                try? await Task.sleep(nanoseconds: 650_000_000)
                deps.computerUseActivateRunningApplication(named: "Messages")
                try? await Task.sleep(nanoseconds: 200_000_000)
                let openSearch = try await deps.computerUseBackgroundController.pressKey(
                    "f",
                    modifiers: ["command"],
                    targetAppName: "Messages"
                )
                try? await Task.sleep(nanoseconds: 150_000_000)
                let selectAll = try await deps.computerUseBackgroundController.pressKey(
                    "a",
                    modifiers: ["command"],
                    targetAppName: "Messages"
                )
                let typed = try await deps.computerUseBackgroundController.typeText(
                    personName,
                    targetAppName: "Messages"
                )
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "outgoing",
                    event: "background_computer_use.messages_search",
                    fields: [
                        "executor": "background_computer_use",
                        "executionMethod": "BackgroundComputerUse /v1/press_key + /v1/type_text",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "appName": "Messages",
                        "personName": personName,
                        "instruction": instruction,
                        "openSearch": openSearch.summary,
                        "selectAll": selectAll.summary,
                        "typed": typed.summary,
                        "windowID": typed.windowID
                    ]
                )
                deps.computerUseSpeakShortSystemResponse("searching Messages for \(personName).")
                markRequestCompleted(
                    route: "background_computer_use.messages_search",
                    executionStartedAt: executionStartedAt,
                    timing: timing,
                    extra: [
                        "executor": "background_computer_use",
                        "executionMethod": "BackgroundComputerUse /v1/press_key + /v1/type_text",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "appName": "Messages",
                        "personName": personName,
                        "windowID": typed.windowID
                    ]
                )
            } catch {
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "error",
                    event: "background_computer_use.messages_search_error",
                    fields: [
                        "executor": "background_computer_use",
                        "executionMethod": "BackgroundComputerUse /v1/press_key + /v1/type_text",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "appName": "Messages",
                        "personName": personName,
                        "instruction": instruction,
                        "runtimeStatus": deps.computerUseBackgroundController.status.summary,
                        "error": error.localizedDescription
                    ]
                )
                deps.computerUseSpeakShortSystemResponse("Background Computer Use hit a blocker searching Messages: \(error.localizedDescription)")
                markRequestCompleted(
                    route: "background_computer_use.messages_search",
                    executionStartedAt: executionStartedAt,
                    timing: timing,
                    status: "failed",
                    extra: [
                        "executor": "background_computer_use",
                        "executionMethod": "BackgroundComputerUse /v1/press_key + /v1/type_text",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "appName": "Messages",
                        "personName": personName,
                        "error": error.localizedDescription
                    ]
                )
            }
        }
    }

    private func typeTextUsingBackgroundComputerUse(_ request: KlickNativeTypeRequest) {
        guard let deps = dependencies else { return }
        deps.computerUseInterruptCurrentVoiceResponse()
        let executionStartedAt = markRequestExecutionStarted(
            route: "background_computer_use.type_text",
            extra: [
                "executor": "background_computer_use",
                "executionMethod": "BackgroundComputerUse /v1/type_text",
                "controller": "OpenClickyBackgroundComputerUseController",
                "textLength": request.text.count,
                "runtimeStatus": deps.computerUseBackgroundController.status.summary
            ]
        )

        Task { @MainActor in
            do {
                let result = try await deps.computerUseBackgroundController.typeText(request.text)
                let acknowledgement = "typed that with Background Computer Use."
                deps.computerUseLatestVoiceResponseCard = ClickyResponseCard(
                    source: .voice,
                    rawText: acknowledgement,
                    contextTitle: request.targetDescription
                )
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "outgoing",
                    event: "background_computer_use.type_text",
                    fields: [
                        "executor": "background_computer_use",
                        "executionMethod": "BackgroundComputerUse /v1/type_text",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "windowID": result.windowID,
                        "summary": result.summary,
                        "textLength": request.text.count
                    ]
                )
                deps.computerUseSpeakShortSystemResponse(acknowledgement)
                markRequestCompleted(
                    route: "background_computer_use.type_text",
                    executionStartedAt: executionStartedAt,
                    extra: [
                        "executor": "background_computer_use",
                        "executionMethod": "BackgroundComputerUse /v1/type_text",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "windowID": result.windowID,
                        "textLength": request.text.count
                    ]
                )
            } catch {
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "error",
                    event: "background_computer_use.type_text_error",
                    fields: [
                        "executor": "background_computer_use",
                        "executionMethod": "BackgroundComputerUse /v1/type_text",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "runtimeStatus": deps.computerUseBackgroundController.status.summary,
                        "error": error.localizedDescription
                    ]
                )
                deps.computerUseSpeakShortSystemResponse("Background Computer Use typing hit a blocker: \(error.localizedDescription)")
                markRequestCompleted(
                    route: "background_computer_use.type_text",
                    executionStartedAt: executionStartedAt,
                    status: "failed",
                    extra: [
                        "executor": "background_computer_use",
                        "executionMethod": "BackgroundComputerUse /v1/type_text",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "error": error.localizedDescription
                    ]
                )
            }
        }
    }

    private func pressKeyUsingBackgroundComputerUse(_ request: KlickNativeKeyPressRequest, shouldSpeak: Bool = true) {
        guard let deps = dependencies else { return }
        if shouldSpeak {
            deps.computerUseInterruptCurrentVoiceResponse()
        }
        let executionStartedAt = markRequestExecutionStarted(
            route: "background_computer_use.press_key",
            extra: [
                "executor": "background_computer_use",
                "executionMethod": "BackgroundComputerUse /v1/press_key",
                "controller": "OpenClickyBackgroundComputerUseController",
                "key": request.key,
                "modifiers": request.modifiers.joined(separator: ","),
                "shouldSpeak": shouldSpeak,
                "runtimeStatus": deps.computerUseBackgroundController.status.summary
            ]
        )

        Task { @MainActor in
            do {
                let result = try await deps.computerUseBackgroundController.pressKey(
                    request.key,
                    modifiers: request.modifiers
                )
                let modifierText = request.modifiers.isEmpty ? "" : request.modifiers.joined(separator: " ") + " "
                let acknowledgement = "pressed \(modifierText)\(request.key) with Background Computer Use."
                deps.computerUseLatestVoiceResponseCard = ClickyResponseCard(
                    source: .voice,
                    rawText: acknowledgement,
                    contextTitle: request.targetDescription
                )
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "outgoing",
                    event: "background_computer_use.press_key",
                    fields: [
                        "executor": "background_computer_use",
                        "executionMethod": "BackgroundComputerUse /v1/press_key",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "windowID": result.windowID,
                        "summary": result.summary,
                        "key": request.key,
                        "modifiers": request.modifiers.joined(separator: ",")
                    ]
                )
                if shouldSpeak {
                    deps.computerUseSpeakShortSystemResponse(acknowledgement)
                }
                markRequestCompleted(
                    route: "background_computer_use.press_key",
                    executionStartedAt: executionStartedAt,
                    extra: [
                        "executor": "background_computer_use",
                        "executionMethod": "BackgroundComputerUse /v1/press_key",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "windowID": result.windowID,
                        "key": request.key,
                        "modifiers": request.modifiers.joined(separator: ",")
                    ]
                )
            } catch {
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "error",
                    event: "background_computer_use.press_key_error",
                    fields: [
                        "executor": "background_computer_use",
                        "executionMethod": "BackgroundComputerUse /v1/press_key",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "runtimeStatus": deps.computerUseBackgroundController.status.summary,
                        "key": request.key,
                        "error": error.localizedDescription
                    ]
                )
                if shouldSpeak {
                    deps.computerUseSpeakShortSystemResponse("Background Computer Use key press hit a blocker: \(error.localizedDescription)")
                }
                markRequestCompleted(
                    route: "background_computer_use.press_key",
                    executionStartedAt: executionStartedAt,
                    status: "failed",
                    extra: [
                        "executor": "background_computer_use",
                        "executionMethod": "BackgroundComputerUse /v1/press_key",
                        "controller": "OpenClickyBackgroundComputerUseController",
                        "key": request.key,
                        "error": error.localizedDescription
                    ]
                )
            }
        }
    }

    private func searchMessagesUsingNativeComputerUse(_ request: KlickMessagesSearchRequest) {
        guard let deps = dependencies else { return }
        deps.computerUseInterruptCurrentVoiceResponse()
        let timing = deps.computerUseActiveRequestTiming
        let executionStartedAt = markRequestExecutionStarted(
            route: "native_cua.messages_search",
            timing: timing,
            extra: [
                "executor": "native_cua",
                "executionMethod": "OpenClickyNativeComputerUseController.pressKey/typeText",
                "controller": "OpenClickyNativeComputerUseController",
                "appName": "Messages",
                "personName": request.personName
            ]
        )
        let appRequest = KlickAppOpenRequest(appName: "Messages", instruction: "Open Messages.")
        _ = deps.computerUseOpenRequestedApplication(appRequest, shouldSpeak: false, logTiming: false)
        deps.computerUseLatestVoiceResponseCard = ClickyResponseCard(
            source: .voice,
            rawText: "searching Messages for \(request.personName).",
            contextTitle: "Native CUA"
        )

        let personName = request.personName
        let instruction = request.instruction
        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "outgoing",
            event: "native_cua.messages_search_started",
            fields: [
                "executor": "native_cua",
                "executionMethod": "OpenClickyNativeComputerUseController.pressKey/typeText",
                "controller": "OpenClickyNativeComputerUseController",
                "appName": "Messages",
                "personName": personName,
                "instruction": instruction
            ]
        )

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            deps.computerUseActivateRunningApplication(named: "Messages")

            if !ensureNativeComputerUseEnabledOrRefuse(action: .searchInApp) {
                return
            }

            try? await Task.sleep(nanoseconds: 200_000_000)
            guard let targetWindow = deps.computerUseNativeController.refreshFocusedTarget() else {
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "error",
                    event: "native_cua.messages_search_error",
                    fields: [
                        "executor": "native_cua",
                        "executionMethod": "OpenClickyNativeComputerUseController.refreshFocusedTarget",
                        "controller": "OpenClickyNativeComputerUseController",
                        "appName": "Messages",
                        "personName": personName,
                        "instruction": instruction,
                        "error": "No focused Messages window"
                    ]
                )
                deps.computerUseSpeakShortSystemResponse("opened Messages, but I couldn't focus its search field.")
                markRequestCompleted(
                    route: "native_cua.messages_search",
                    executionStartedAt: executionStartedAt,
                    timing: timing,
                    status: "failed",
                    extra: [
                        "executor": "native_cua",
                        "executionMethod": "OpenClickyNativeComputerUseController.refreshFocusedTarget",
                        "controller": "OpenClickyNativeComputerUseController",
                        "appName": "Messages",
                        "personName": personName,
                        "error": "No focused Messages window"
                    ]
                )
                return
            }

            do {
                try deps.computerUseNativeController.pressKey("f", modifiers: ["command"], toPid: targetWindow.pid)
                try? await Task.sleep(nanoseconds: 150_000_000)
                try deps.computerUseNativeController.pressKey("a", modifiers: ["command"], toPid: targetWindow.pid)
                try deps.computerUseNativeController.typeText(personName, delayMilliseconds: 8, toPid: targetWindow.pid)
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "outgoing",
                    event: "native_cua.messages_search",
                    fields: [
                        "executor": "native_cua",
                        "executionMethod": "OpenClickyNativeComputerUseController.pressKey/typeText",
                        "controller": "OpenClickyNativeComputerUseController",
                        "appName": "Messages",
                        "personName": personName,
                        "target": targetWindow.agentContextNote,
                        "instruction": instruction
                    ]
                )
                deps.computerUseSpeakShortSystemResponse("searching Messages for \(personName).")
                markRequestCompleted(
                    route: "native_cua.messages_search",
                    executionStartedAt: executionStartedAt,
                    timing: timing,
                    extra: [
                        "executor": "native_cua",
                        "executionMethod": "OpenClickyNativeComputerUseController.pressKey/typeText",
                        "controller": "OpenClickyNativeComputerUseController",
                        "appName": "Messages",
                        "personName": personName,
                        "target": targetWindow.agentContextNote
                    ]
                )
            } catch {
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "error",
                    event: "native_cua.messages_search_error",
                    fields: [
                        "executor": "native_cua",
                        "executionMethod": "OpenClickyNativeComputerUseController.pressKey/typeText",
                        "controller": "OpenClickyNativeComputerUseController",
                        "appName": "Messages",
                        "personName": personName,
                        "target": targetWindow.agentContextNote,
                        "instruction": instruction,
                        "error": error.localizedDescription
                    ]
                )
                deps.computerUseSpeakShortSystemResponse("Messages search hit a native CUA blocker: \(error.localizedDescription)")
                markRequestCompleted(
                    route: "native_cua.messages_search",
                    executionStartedAt: executionStartedAt,
                    timing: timing,
                    status: "failed",
                    extra: [
                        "executor": "native_cua",
                        "executionMethod": "OpenClickyNativeComputerUseController.pressKey/typeText",
                        "controller": "OpenClickyNativeComputerUseController",
                        "appName": "Messages",
                        "personName": personName,
                        "target": targetWindow.agentContextNote,
                        "error": error.localizedDescription
                    ]
                )
            }
        }
    }

    private func typeTextUsingNativeComputerUse(_ request: KlickNativeTypeRequest) {
        guard let deps = dependencies else { return }
        deps.computerUseInterruptCurrentVoiceResponse()
        let executionStartedAt = markRequestExecutionStarted(
            route: "native_cua.type_text",
            extra: [
                "executor": "native_cua",
                "executionMethod": "OpenClickyNativeComputerUseController.typeText",
                "controller": "OpenClickyNativeComputerUseController",
                "textLength": request.text.count
            ]
        )

        if !ensureNativeComputerUseEnabledOrRefuse(action: .type) {
            return
        }

        KlickInputFocusReturn.restorePreviousAppIfNeeded()
        guard let targetWindow = KlickComputerUseWindowEnumerator.frontmostTargetWindow() else {
            deps.computerUseSpeakShortSystemResponse("i don't have a target window to type into.")
            markRequestCompleted(
                route: "native_cua.type_text",
                executionStartedAt: executionStartedAt,
                status: "failed",
                extra: [
                    "executor": "native_cua",
                    "executionMethod": "OpenClickyNativeComputerUseController.refreshFocusedTarget",
                    "controller": "OpenClickyNativeComputerUseController",
                    "error": "No focused target window"
                ]
            )
            return
        }

        let bounds = KlickAccessibilitySnapshot.appKitFrame(from: targetWindow.bounds)
        KlickAccessibilitySnapshot.activateApp(pid: targetWindow.pid)
        KlickApplicationUsageLogStore.shared.recordFrontmostApplication(source: "native_cua_text_input")
        let insertResult = KlickAccessibilitySnapshot.insertText(
            request.text,
            forPid: targetWindow.pid,
            targetWindowFrame: bounds,
            hintedText: request.targetDescription + " " + (deps.computerUseLastTranscript ?? "")
        )
        var pointed = false
        if let point = insertResult.targetPoint {
            showPointerAtScreenPoint(
                point,
                label: request.targetDescription,
                displayFrame: nil,
                source: "type_text"
            )
            if insertResult.focusMethod == "centerClick" {
                pulseClickIndicator(at: point)
            }
            pointed = true
        }
        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "internal",
            event: "native_cua.type_text_focus",
            fields: [
                "source": "direct_type",
                "method": insertResult.method,
                "verified": insertResult.verified,
                "role": insertResult.role,
                "focusMethod": insertResult.focusMethod,
                "pointed": pointed,
                "target": targetWindow.agentContextNote
            ]
        )

        let target = targetWindow.owner.trimmingCharacters(in: .whitespacesAndNewlines)
        if insertResult.verified {
            let acknowledgement = target.isEmpty ? "typed that into the focused window." : "typed that into \(target)."
            deps.computerUseLatestVoiceResponseCard = ClickyResponseCard(
                source: .voice,
                rawText: acknowledgement,
                contextTitle: request.targetDescription
            )
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "outgoing",
                event: "native_cua.type_text",
                fields: [
                    "executor": "native_cua",
                    "executionMethod": "OpenClickyNativeComputerUseController.typeText",
                    "controller": "OpenClickyNativeComputerUseController",
                    "target": targetWindow.agentContextNote,
                    "textLength": request.text.count
                ]
            )
            deps.computerUseSpeakShortSystemResponse(acknowledgement)
            markRequestCompleted(
                route: "native_cua.type_text",
                executionStartedAt: executionStartedAt,
                extra: [
                    "executor": "native_cua",
                    "executionMethod": "OpenClickyNativeComputerUseController.typeText",
                    "controller": "OpenClickyNativeComputerUseController",
                    "target": targetWindow.agentContextNote,
                    "textLength": request.text.count
                ]
            )
        } else {
            let failureText = target.isEmpty ? "typing didn't arrive." : "typing didn't arrive in \(target)."
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "error",
                event: "native_cua.type_text_unverified",
                fields: [
                    "target": targetWindow.agentContextNote,
                    "method": insertResult.method,
                    "role": insertResult.role
                ]
            )
            deps.computerUseLatestVoiceResponseCard = ClickyResponseCard(
                source: .voice,
                rawText: failureText,
                contextTitle: request.targetDescription
            )
            deps.computerUseSpeakShortSystemResponse(failureText)
            markRequestCompleted(
                route: "native_cua.type_text",
                executionStartedAt: executionStartedAt,
                status: "failed",
                extra: [
                    "executor": "native_cua",
                    "executionMethod": "OpenClickyNativeComputerUseController.typeText",
                    "controller": "OpenClickyNativeComputerUseController",
                    "target": targetWindow.agentContextNote,
                    "error": "text not verified"
                ]
            )
        }
    }

    private func pressKeyUsingNativeComputerUse(_ request: KlickNativeKeyPressRequest, shouldSpeak: Bool = true) {
        guard let deps = dependencies else { return }
        if shouldSpeak {
            deps.computerUseInterruptCurrentVoiceResponse()
        }
        let executionStartedAt = markRequestExecutionStarted(
            route: "native_cua.press_key",
            extra: [
                "executor": "native_cua",
                "executionMethod": "OpenClickyNativeComputerUseController.pressKey",
                "controller": "OpenClickyNativeComputerUseController",
                "key": request.key,
                "modifiers": request.modifiers.joined(separator: ","),
                "shouldSpeak": shouldSpeak
            ]
        )

        if !ensureNativeComputerUseEnabledOrRefuse(action: .pressKey) {
            return
        }

        guard let targetWindow = deps.computerUseNativeController.refreshFocusedTarget() else {
            if shouldSpeak {
                deps.computerUseSpeakShortSystemResponse("i don't have a target window for that key press.")
            }
            markRequestCompleted(
                route: "native_cua.press_key",
                executionStartedAt: executionStartedAt,
                status: "failed",
                extra: [
                    "executor": "native_cua",
                    "executionMethod": "OpenClickyNativeComputerUseController.refreshFocusedTarget",
                    "controller": "OpenClickyNativeComputerUseController",
                    "key": request.key,
                    "error": "No focused target window"
                ]
            )
            return
        }

        do {
            try deps.computerUseNativeController.pressKey(request.key, modifiers: request.modifiers, toPid: targetWindow.pid)
            let modifierText = request.modifiers.isEmpty ? "" : request.modifiers.joined(separator: " ") + " "
            let target = targetWindow.owner.trimmingCharacters(in: .whitespacesAndNewlines)
            let acknowledgement = target.isEmpty
                ? "pressed \(modifierText)\(request.key) in the focused window."
                : "pressed \(modifierText)\(request.key) in \(target)."
            deps.computerUseLatestVoiceResponseCard = ClickyResponseCard(
                source: .voice,
                rawText: acknowledgement,
                contextTitle: request.targetDescription
            )
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "outgoing",
                event: "native_cua.press_key",
                fields: [
                    "executor": "native_cua",
                    "executionMethod": "OpenClickyNativeComputerUseController.pressKey",
                    "controller": "OpenClickyNativeComputerUseController",
                    "target": targetWindow.agentContextNote,
                    "key": request.key,
                    "modifiers": request.modifiers.joined(separator: ",")
                ]
            )
            if shouldSpeak {
                deps.computerUseSpeakShortSystemResponse(acknowledgement)
            }
            markRequestCompleted(
                route: "native_cua.press_key",
                executionStartedAt: executionStartedAt,
                extra: [
                    "executor": "native_cua",
                    "executionMethod": "OpenClickyNativeComputerUseController.pressKey",
                    "controller": "OpenClickyNativeComputerUseController",
                    "target": targetWindow.agentContextNote,
                    "key": request.key,
                    "modifiers": request.modifiers.joined(separator: ",")
                ]
            )
        } catch {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "error",
                event: "native_cua.press_key_error",
                fields: [
                    "executor": "native_cua",
                    "executionMethod": "OpenClickyNativeComputerUseController.pressKey",
                    "controller": "OpenClickyNativeComputerUseController",
                    "target": targetWindow.agentContextNote,
                    "key": request.key,
                    "error": error.localizedDescription
                ]
            )
            if shouldSpeak {
                deps.computerUseSpeakShortSystemResponse("native key press hit a blocker: \(error.localizedDescription)")
            }
            markRequestCompleted(
                route: "native_cua.press_key",
                executionStartedAt: executionStartedAt,
                status: "failed",
                extra: [
                    "executor": "native_cua",
                    "executionMethod": "OpenClickyNativeComputerUseController.pressKey",
                    "controller": "OpenClickyNativeComputerUseController",
                    "target": targetWindow.agentContextNote,
                    "key": request.key,
                    "error": error.localizedDescription
                ]
            )
        }
    }
}
