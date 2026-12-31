//
//  ExternalControlBridge.swift
//  cursor-buddy
//
//  Extracted from CompanionManager.swift (Phase 3 structural refactoring).
//  Hosts the CompanionManager-side external control bridge lifecycle, command
//  dispatch, external primary/secondary cursors, agent-spawn proxy flight,
//  visual guidance overlays, and spoken proxy responses.
//
//  Note: The TCP/HTTP server `KlickExternalControlBridgeServer` and its routes
//  remain in `cursor-buddy/KlickExternalControlBridge.swift`.
//

import AppKit
import Foundation
import OCComputerUseCore
import OCCore

@MainActor
protocol ExternalControlBridgeDependencies: AnyObject {
    var externalControlCursorOverlayState: CursorOverlayState { get }
    var externalControlDetectedElementScreenLocation: CGPoint? { get set }
    var externalControlDetectedElementDisplayFrame: CGRect? { get set }
    var externalControlDetectedElementBubbleText: String? { get set }
    var externalControlDetectedElementReturnsImmediately: Bool { get set }
    var externalControlAgentDockWindowManager: ClickyAgentDockWindowManager { get }
    var externalControlAgentDockItems: [ClickyAgentDockItem] { get }
    var externalControlAgentParkingPosition: AgentParkingPosition { get }
    var externalControlScreenContextCoordinator: ScreenContextCoordinator { get }
    var externalControlIsAnyTTSPlaying: Bool { get }
    var externalControlVoiceTTSClient: any KlickTTSClient { get }
    func externalControlShowCursorOverlayIfAvailable()
    func externalControlAgentDockTargetScreen() -> NSScreen?
    func externalControlCaptureScreenshots(focused: Bool) async -> KlickExternalControlResponse
    func externalControlClickPoint(_ point: CGPoint, caption: String?) async -> KlickExternalControlResponse
    func externalControlObserve() async -> KlickExternalControlResponse
    func externalControlClickRef(_ ref: String) async -> KlickExternalControlResponse
    func externalControlTypeText(_ text: String, hint: String?, replace: Bool) async -> KlickExternalControlResponse
    func externalControlPressKey(_ key: String, modifiers: [String]) async -> KlickExternalControlResponse
    func externalControlScroll(x: Double?, y: Double?, deltaY: Double?, deltaX: Double?, direction: String?, amount: Double?) async -> KlickExternalControlResponse
    func externalControlRunTask(text: String) async -> KlickExternalControlResponse
    func externalControlStopTask() -> KlickExternalControlResponse
    func externalControlStopSystemVoiceSpeech()
    func externalControlSpeakTextWithActiveTTS(_ text: String) async throws
}

/// Hosts the external control bridge server lifecycle, command routing,
/// external proxy cursor overlays, visual guidance overlays, and external
/// spoken replies extracted from `CompanionManager`.
@MainActor
final class ExternalControlBridge {
    private weak var dependencies: (any ExternalControlBridgeDependencies)?

    init(dependencies: any ExternalControlBridgeDependencies) {
        self.dependencies = dependencies
    }

    private var externalControlBridgeServer: KlickExternalControlBridgeServer?
    var externalProxyClearTask: Task<Void, Never>?
    private var externalPrimaryCursorMoveTask: Task<Void, Never>?
    private var externalSecondaryCursorClearTasks: [UUID: Task<Void, Never>] = [:]
    private var visualGuidanceOverlayClearTasks: [UUID: Task<Void, Never>] = [:]

    func startExternalControlBridgeIfNeeded() {
        guard externalControlBridgeServer == nil else { return }
        if (AppBundleConfiguration.externalControlBridgeToken() ?? "").isEmpty {
            let token = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
            AppBundleConfiguration.setExternalControlBridgeToken(token)
            KlickMessageLogStore.shared.append(
                lane: "bridge",
                direction: "internal",
                event: "bridge.token.auto_generated",
                fields: [:]
            )
        }
        let server = KlickExternalControlBridgeServer { [weak self] command in
            guard let self else {
                return .error(503, "Klick is not ready")
            }
            return await self.handleExternalControlCommand(command)
        }
        externalControlBridgeServer = server
        server.start()
    }

    func handleExternalControlCommand(_ command: KlickExternalControlCommand) async -> KlickExternalControlResponse {
        switch command {
        case .showCursor(let point, let caption, let duration, let accentHex, let mode, let travelDuration):
            switch mode {
            case .primary:
                showExternalPrimaryCursor(at: point, caption: caption, duration: duration, accentHex: accentHex, travelDuration: travelDuration)
                return .ok(["displayed": "primary_cursor", "durationMs": Int(duration * 1000), "travelMs": Int(travelDuration * 1000)])
            case .secondary:
                showExternalSecondaryCursor(at: point, caption: caption, duration: duration, accentHex: accentHex)
                return .ok(["displayed": "secondary_cursor", "durationMs": Int(duration * 1000)])
            }
        case .showCursors(let specs):
            for spec in specs {
                showExternalSecondaryCursor(at: spec.point, caption: spec.caption, duration: spec.duration, accentHex: spec.accentHex)
            }
            return .ok(["displayed": "secondary_cursors", "count": specs.count])
        case .showVisualGuidanceOverlay(let overlay):
            showVisualGuidanceOverlay(overlay)
            return .ok(["displayed": overlay.kind.rawValue, "id": overlay.id.uuidString, "durationMs": Int(overlay.duration * 1000)])
        case .showCaption(let text, let point, let duration, let accentHex):
            let resolvedPoint = point ?? NSEvent.mouseLocation
            showExternalPrimaryCursor(at: resolvedPoint, caption: text, duration: duration, accentHex: accentHex, travelDuration: 0.35)
            return .ok(["displayed": "primary_caption", "durationMs": Int(duration * 1000)])
        case .captureScreenshot(let focused):
            guard let dependencies else { return .error(503, "Klick is not ready") }
            return await dependencies.externalControlCaptureScreenshots(focused: focused)
        case .click(let point, let caption):
            guard let dependencies else { return .error(503, "Klick is not ready") }
            return await dependencies.externalControlClickPoint(point, caption: caption)
        case .observe:
            guard let dependencies else { return .error(503, "Klick is not ready") }
            return await dependencies.externalControlObserve()
        case .clickRef(let ref):
            guard let dependencies else { return .error(503, "Klick is not ready") }
            return await dependencies.externalControlClickRef(ref)
        case .typeText(let text, let hint, let replace):
            guard let dependencies else { return .error(503, "Klick is not ready") }
            return await dependencies.externalControlTypeText(text, hint: hint, replace: replace)
        case .pressKey(let key, let modifiers):
            guard let dependencies else { return .error(503, "Klick is not ready") }
            return await dependencies.externalControlPressKey(key, modifiers: modifiers)
        case .scroll(let x, let y, let deltaY, let deltaX, let direction, let amount):
            guard let dependencies else { return .error(503, "Klick is not ready") }
            return await dependencies.externalControlScroll(x: x, y: y, deltaY: deltaY, deltaX: deltaX, direction: direction, amount: amount)
        case .runTask(let text):
            guard let dependencies else { return .error(503, "Klick is not ready") }
            return await dependencies.externalControlRunTask(text: text)
        case .stopTask:
            guard let dependencies else { return .error(503, "Klick is not ready") }
            return dependencies.externalControlStopTask()
        case .clear:
            clearExternalProxyOverlay()
            return .ok(["cleared": true])
        case .speak(let text, let interrupt):
            return speakExternalProxyText(text, interrupt: interrupt)
        case .notify(let title, let body, let threadID, let sound):
            let identifier = KlickDesktopNotificationCenter.shared.post(
                title: title,
                body: body,
                threadID: threadID ?? "openclicky.external",
                playSound: sound,
                userInfo: ["source": "external_control_bridge"]
            )
            return .accepted(["notified": true, "identifier": identifier])
        case .unavailable(let statusCode, let body):
            return KlickExternalControlResponse(statusCode: statusCode, body: body)
        }
    }

    private func showExternalPrimaryCursor(at point: CGPoint, caption: String?, duration: TimeInterval, accentHex: String?, travelDuration: TimeInterval) {
        guard let dependencies else { return }
        let targetPoint = ComputerUseCoordinator.clampedExternalCursorPoint(point)
        // Use OpenClicky's existing smooth pointing choreography — the same
        // path used when voice asks "show me the Apple menu". This makes the
        // little OpenClicky triangle detach, zip to the target, caption it, and
        // fly back to the user's real pointer. The real mouse pointer is moved
        // to the target too (moveSystemPointer), and no duplicate primary
        // cursor icon is drawn.
        dependencies.externalControlDetectedElementScreenLocation = targetPoint
        ComputerUseCoordinator.moveSystemPointer(to: targetPoint)
        dependencies.externalControlDetectedElementDisplayFrame = NSScreen.screen(containingOrNearestTo: targetPoint)?.frame
            ?? CGRect(origin: targetPoint, size: .zero)
        dependencies.externalControlDetectedElementBubbleText = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        dependencies.externalControlDetectedElementReturnsImmediately = false
        dependencies.externalControlCursorOverlayState.externalPrimaryCaptionText = nil
        dependencies.externalControlCursorOverlayState.externalPrimaryCaptionAccentHex = nil
        dependencies.externalControlShowCursorOverlayIfAvailable()
    }

    private func showExternalSecondaryCursor(at point: CGPoint, caption: String?, duration: TimeInterval, accentHex: String?) {
        guard let dependencies else { return }
        let targetPoint = ComputerUseCoordinator.clampedExternalCursorPoint(point)
        let id = UUID()
        let cursor = KlickExternalProxyCursor(
            id: id,
            screenLocation: targetPoint,
            caption: caption?.trimmingCharacters(in: .whitespacesAndNewlines),
            accentHex: accentHex
        )
        dependencies.externalControlCursorOverlayState.externalSecondaryCursors.append(cursor)
        dependencies.externalControlShowCursorOverlayIfAvailable()

        externalSecondaryCursorClearTasks[id]?.cancel()
        externalSecondaryCursorClearTasks[id] = Task { [weak self] in
            let nanoseconds = UInt64(max(0.2, duration) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            await MainActor.run {
                self?.removeExternalSecondaryCursor(id)
            }
        }
    }

    func animateAgentSpawnProxyFromCursorToDock(accentTheme: ClickyAccentTheme, caption: String? = nil, dockItemID: UUID? = nil) {
        guard let dependencies else { return }
        let startPoint = ComputerUseCoordinator.clampedExternalCursorPoint(NSEvent.mouseLocation)
        let targetPoint = dockItemID
            .flatMap { dependencies.externalControlAgentDockWindowManager.dockIconCenter(for: $0, in: dependencies.externalControlAgentDockItems) }
            .map(ComputerUseCoordinator.clampedExternalCursorPoint)
            ?? agentDockSpawnProxyTargetPoint(from: startPoint)

        // For agent starts, use the primary OpenClicky buddy itself rather
        // than a disposable proxy cursor: it should visibly fly to the agent
        // corner, tag the handoff, and immediately return to the user's real
        // pointer so the working cursor never feels abandoned.
        dependencies.externalControlDetectedElementDisplayFrame = NSScreen.screens.first { $0.frame.contains(targetPoint) }?.frame
            ?? NSScreen.screens.first { $0.frame.contains(startPoint) }?.frame
            ?? NSScreen.main?.frame
            ?? CGRect(origin: targetPoint, size: .zero)
        dependencies.externalControlDetectedElementBubbleText = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        dependencies.externalControlDetectedElementReturnsImmediately = true
        dependencies.externalControlDetectedElementScreenLocation = targetPoint
        dependencies.externalControlShowCursorOverlayIfAvailable()
    }

    private func moveExternalSecondaryCursor(_ id: UUID, to point: CGPoint) {
        guard let dependencies else { return }
        guard let index = dependencies.externalControlCursorOverlayState.externalSecondaryCursors.firstIndex(where: { $0.id == id }) else { return }
        var cursors = dependencies.externalControlCursorOverlayState.externalSecondaryCursors
        cursors[index].screenLocation = ComputerUseCoordinator.clampedExternalCursorPoint(point)
        dependencies.externalControlCursorOverlayState.externalSecondaryCursors = cursors
    }

    private func agentDockSpawnProxyTargetPoint(from startPoint: CGPoint) -> CGPoint {
        guard let dependencies else { return startPoint }
        let screen = dependencies.externalControlAgentDockTargetScreen()
            ?? NSScreen.screen(containingOrNearestTo: startPoint)

        guard let screen else { return startPoint }

        let dockSize = NSSize(width: 760, height: 500)
        let edgeInset: CGFloat
        switch dependencies.externalControlAgentParkingPosition {
        case .topLeft, .topCenter, .topRight:
            edgeInset = max(56, screen.frame.maxY - screen.visibleFrame.maxY + 56)
        default:
            edgeInset = 16
        }

        var origin = dependencies.externalControlAgentParkingPosition.originForWindow(size: dockSize, on: screen, edgeInset: edgeInset)
        if dependencies.externalControlAgentParkingPosition == .topRight {
            origin.x += 70
            origin.y += 70
        }

        let approximateDockIconCenter = CGPoint(
            x: origin.x + dockSize.width - 50,
            y: origin.y + dockSize.height - 50
        )
        return ComputerUseCoordinator.clampedExternalCursorPoint(approximateDockIconCenter)
    }

    private func clearExternalPrimaryCaption() {
        guard let dependencies else { return }
        externalProxyClearTask?.cancel()
        externalProxyClearTask = nil
        externalPrimaryCursorMoveTask?.cancel()
        externalPrimaryCursorMoveTask = nil
        dependencies.externalControlCursorOverlayState.externalPrimaryCaptionText = nil
        dependencies.externalControlCursorOverlayState.externalPrimaryCaptionAccentHex = nil
    }

    private func removeExternalSecondaryCursor(_ id: UUID) {
        externalSecondaryCursorClearTasks[id]?.cancel()
        externalSecondaryCursorClearTasks[id] = nil
        dependencies?.externalControlCursorOverlayState.externalSecondaryCursors.removeAll { $0.id == id }
    }

    func showVisualGuidanceOverlay(
        _ overlay: KlickVisualGuidanceOverlay,
        sourceCapture: CompanionScreenCapture? = nil
    ) {
        guard let dependencies else { return }
        let desktopBounds = NSScreen.screens.reduce(CGRect.null) { partial, screen in
            partial.union(screen.frame)
        }
        var clampedOverlay = overlay.clamped(to: desktopBounds)
        if clampedOverlay.kind == .rectangle {
            clampedOverlay.duration = max(clampedOverlay.duration, 30)
        } else {
            clampedOverlay.duration = max(clampedOverlay.duration, 20)
        }
        if let calibrationAnchor = ScreenContextCoordinator.pendingCalibrationAnchor(from: clampedOverlay, sourceCapture: sourceCapture) {
            clampedOverlay.duration = max(clampedOverlay.duration, 120)
            clampedOverlay.style.accentHex = "#34D399"
            dependencies.externalControlScreenContextCoordinator.pendingVisualGuidanceCalibrationAnchor = calibrationAnchor
            dependencies.externalControlScreenContextCoordinator.sampleAutomaticVisualGuidanceCalibrationAnchor(calibrationAnchor)
        }
        guard clampedOverlay.isRenderable else { return }
        dependencies.externalControlCursorOverlayState.visualGuidanceOverlays.removeAll { $0.id == clampedOverlay.id }
        dependencies.externalControlCursorOverlayState.visualGuidanceOverlays.append(clampedOverlay)
        dependencies.externalControlShowCursorOverlayIfAvailable()

        visualGuidanceOverlayClearTasks[clampedOverlay.id]?.cancel()
        visualGuidanceOverlayClearTasks[clampedOverlay.id] = Task { [weak self] in
            let nanoseconds = UInt64(max(0.2, clampedOverlay.duration) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            await MainActor.run {
                self?.removeVisualGuidanceOverlay(clampedOverlay.id)
            }
        }
    }

    private func removeVisualGuidanceOverlay(_ id: UUID) {
        visualGuidanceOverlayClearTasks[id]?.cancel()
        visualGuidanceOverlayClearTasks[id] = nil
        dependencies?.externalControlCursorOverlayState.visualGuidanceOverlays.removeAll { $0.id == id }
    }

    func clearExternalProxyOverlay() {
        guard let dependencies else { return }
        clearExternalPrimaryCaption()
        externalSecondaryCursorClearTasks.values.forEach { $0.cancel() }
        externalSecondaryCursorClearTasks.removeAll()
        dependencies.externalControlCursorOverlayState.externalSecondaryCursors.removeAll()
        visualGuidanceOverlayClearTasks.values.forEach { $0.cancel() }
        visualGuidanceOverlayClearTasks.removeAll()
        dependencies.externalControlCursorOverlayState.visualGuidanceOverlays.removeAll()
    }

    private func speakExternalProxyText(_ text: String, interrupt: Bool) -> KlickExternalControlResponse {
        guard let dependencies else { return .error(503, "Klick is not ready") }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .error(400, "Missing text") }
        if dependencies.externalControlIsAnyTTSPlaying {
            guard interrupt else {
                return .error(409, "Klick voice is already playing; retry or pass interrupt=true")
            }
            dependencies.externalControlVoiceTTSClient.stopPlayback()
            KlickWakeWordManager.shared?.stopWakePlayback()
            dependencies.externalControlStopSystemVoiceSpeech()
        }

        Task { @MainActor [weak self] in
            guard let self, let dependencies = self.dependencies else { return }
            KlickMessageLogStore.shared.append(
                lane: "voice",
                direction: "outgoing",
                event: "external_control.speak.started",
                fields: ["textLength": trimmed.count]
            )
            do {
                try await dependencies.externalControlSpeakTextWithActiveTTS(trimmed)
            } catch {
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "error",
                    event: "external_control.speak.failed",
                    fields: ["error": error.localizedDescription]
                )
            }
        }
        return .accepted(["speaking": true, "textLength": trimmed.count])
    }

    func stop() {
        externalControlBridgeServer?.stop()
        externalControlBridgeServer = nil
        externalProxyClearTask?.cancel()
        externalProxyClearTask = nil
        externalPrimaryCursorMoveTask?.cancel()
        externalPrimaryCursorMoveTask = nil
        externalSecondaryCursorClearTasks.values.forEach { $0.cancel() }
        externalSecondaryCursorClearTasks.removeAll()
        visualGuidanceOverlayClearTasks.values.forEach { $0.cancel() }
        visualGuidanceOverlayClearTasks.removeAll()
    }

    func clearOverlayAnnotations() {
        externalSecondaryCursorClearTasks.values.forEach { $0.cancel() }
        externalSecondaryCursorClearTasks.removeAll()
        dependencies?.externalControlCursorOverlayState.externalSecondaryCursors.removeAll()
        visualGuidanceOverlayClearTasks.values.forEach { $0.cancel() }
        visualGuidanceOverlayClearTasks.removeAll()
        dependencies?.externalControlCursorOverlayState.visualGuidanceOverlays.removeAll()
    }
}
