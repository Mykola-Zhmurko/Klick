//
//  ScreenContextCoordinator.swift
//  cursor-buddy
//
//  Extracted from CompanionManager.swift (Phase 1 structural refactoring).
//  Hosts screen-context capture/preparation, API-agent UI snapshot caching,
//  visual-guidance coordinate calibration, and computer-use window/app helpers.
//

@preconcurrency import AVFoundation
import AppKit
import Foundation
import OCComputerUseCore
import ScreenCaptureKit

struct KlickPendingVisualGuidanceCalibrationAnchor {
    let overlayID: UUID
    let caption: String
    let predictedRect: CGRect
    let screenFrame: CGRect
    let screenshotWidthInPixels: Int?
    let screenshotHeightInPixels: Int?
    let displayNativeWidthInPixels: Int?
    let displayNativeHeightInPixels: Int?
    let createdAt: Date
}

@MainActor
protocol ScreenContextCoordinatorDependencies: AnyObject {
    var screenContextHasScreenContentPermission: Bool { get }
    var screenContextSelectedComputerUseBackend: KlickComputerUseBackendID { get }
    var screenContextNativeComputerUseController: KlickNativeComputerUseController { get }
    var screenContextBackgroundComputerUseController: KlickBackgroundComputerUseController { get }
    var screenContextHandoffQueue: [HandoffQueuedRegionScreenshot] { get }
    func screenContextRemoveHandoffItems(where shouldBeRemoved: (HandoffQueuedRegionScreenshot) -> Bool)
    var screenContextIsSettingsPresented: Bool { get }
    var screenContextMainPanelWindowNumber: Int? { get }
    func screenContextSpeakShortSystemResponse(_ text: String)
    func screenContextNormalizedApplicationName(from rawTarget: String) -> String
}

/// Coordinates screen context capture, agent UI snapshot state, visual guidance
/// coordinate calibration, and computer-use window/app resolution helpers.
@MainActor
final class ScreenContextCoordinator {
    private weak var dependencies: (any ScreenContextCoordinatorDependencies)?

    init(dependencies: any ScreenContextCoordinatorDependencies) {
        self.dependencies = dependencies
    }

    // MARK: - Cluster A: Prewarmed Voice Screenshot & Camera Context

    /// Screenshot captured in parallel with audio recording. Started the
    /// instant push-to-talk is pressed so capture latency overlaps with
    /// the user actually speaking instead of running serially after the
    /// final transcript arrives. Consumed by the voice response path and
    /// reset after every request.
    var prewarmedScreenshotTask: Task<[CompanionScreenCapture], Error>?
    var prewarmedScreenshotStartedAt: Date?
    /// Maximum age before a prewarmed screenshot is considered stale.
    /// Push-to-talk plus model latency rarely exceeds this; if it does,
    /// we fall back to a fresh capture so the AI sees current screen state.
    static let prewarmedScreenshotMaxAge: TimeInterval = 8.0

    private static let visualFollowUpHistoryDepth = 3

    func captureAllScreensForVoiceResponseIfAvailable() async throws -> [CompanionScreenCapture] {
        // Prefer the prewarmed capture started at keyDown if it's fresh.
        // Otherwise fall back to a synchronous capture so the AI still
        // gets a screenshot when the prewarm path was skipped (e.g. text
        // input, programmatic transcript).
        if let prewarmed = prewarmedScreenshotTask,
           let startedAt = prewarmedScreenshotStartedAt,
           Date().timeIntervalSince(startedAt) <= Self.prewarmedScreenshotMaxAge {
            prewarmedScreenshotTask = nil
            prewarmedScreenshotStartedAt = nil
            do {
                return try await prewarmed.value
            } catch {
                print("⚠️ Prewarmed screenshot failed, falling back to fresh capture: \(error)")
                return try await CompanionScreenCaptureUtility.captureAllScreensAsJPEG()
            }
        }

        // Stale or missing prewarm — discard and capture fresh.
        prewarmedScreenshotTask?.cancel()
        prewarmedScreenshotTask = nil
        prewarmedScreenshotStartedAt = nil
        return try await CompanionScreenCaptureUtility.captureAllScreensAsJPEG()
    }

    /// Starts capturing a screenshot in parallel with audio recording.
    /// Called from `.pressed` so the JPEG-encoded captures are usually
    /// ready by the time the user releases the key. No-op when screen
    /// recording permission is missing — the response path falls back
    /// to text-only in that case.
    func startPrewarmedScreenshotCaptureIfPossible() {
        guard dependencies?.screenContextHasScreenContentPermission == true else { return }

        // Cancel any stale capture from a prior press that never landed
        // (e.g. user pressed and released without speaking).
        prewarmedScreenshotTask?.cancel()

        prewarmedScreenshotStartedAt = Date()
        prewarmedScreenshotTask = Task.detached(priority: .userInitiated) {
            try await CompanionScreenCaptureUtility.captureAllScreensAsJPEG()
        }
    }

    func captureCameraFrameForVoiceResponseIfAvailable(transcript: String) async -> KlickCameraFrame? {
        let userEnabledCameraContext = UserDefaults.standard.bool(forKey: AppBundleConfiguration.userCameraVoiceContextEnabledDefaultsKey)
        let explicitCameraRequest = Self.shouldAttachCameraContext(to: transcript)
        guard userEnabledCameraContext || explicitCameraRequest else { return nil }

        // Check authorization status directly without instantiating
        // KlickCameraCaptureController.shared so normal voice turns never
        // trigger camera discovery or a camera permission prompt.
        let authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
        if !explicitCameraRequest && authorizationStatus != .authorized {
            KlickMessageLogStore.shared.append(
                lane: "voice",
                direction: "error",
                event: "voice.camera_context_unavailable",
                fields: [
                    "error": "Camera permission is not authorized for passive voice camera context.",
                    "authorizationStatus": KlickCameraCaptureController.authorizationStatusDescription(authorizationStatus),
                    "userEnabledCameraContext": userEnabledCameraContext,
                    "explicitCameraRequest": explicitCameraRequest
                ]
            )
            return nil
        }

        if explicitCameraRequest && (authorizationStatus == .denied || authorizationStatus == .restricted) {
            KlickMessageLogStore.shared.append(
                lane: "voice",
                direction: "error",
                event: "voice.camera_context_unavailable",
                fields: [
                    "error": KlickCameraCaptureController.permissionErrorMessage(for: authorizationStatus),
                    "authorizationStatus": KlickCameraCaptureController.authorizationStatusDescription(authorizationStatus),
                    "userEnabledCameraContext": userEnabledCameraContext,
                    "explicitCameraRequest": explicitCameraRequest
                ]
            )
            return nil
        }

        do {
            return try await KlickCameraCaptureController.shared.captureJPEGFrame(labelPrefix: "camera context")
        } catch {
            KlickMessageLogStore.shared.append(
                lane: "voice",
                direction: "error",
                event: "voice.camera_context_unavailable",
                fields: [
                    "error": error.localizedDescription,
                    "authorizationStatus": KlickCameraCaptureController.authorizationStatusDescription(),
                    "userEnabledCameraContext": userEnabledCameraContext,
                    "explicitCameraRequest": explicitCameraRequest
                ]
            )
            return nil
        }
    }

    static func shouldAttachScreenContext(
        to transcript: String,
        recentConversationHistory: [(userPlaceholder: String, assistantResponse: String)] = []
    ) -> Bool {
        let normalized = transcript
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        let commandText = SpokenText.normalizedSpokenCommandText(transcript)

        if shouldForceAgentClipboardSelection(for: transcript) {
            return true
        }

        if isVisualGuidanceDrawingRequest(normalized: normalized, commandText: commandText) {
            return true
        }

        let explicitVisualPhrases = [
            "my screen", "the screen", "on screen", "on the screen", "this screen",
            "start screen calibration", "begin screen calibration", "run screen calibration",
            "enter calibration mode", "calibration mode",
            "calibrate the screen", "calibrate screen", "calibrate this display",
            "calibrate our screens", "calibrate screens", "calibrate display",
            "screen calibration", "calibration anchor",
            "what am i looking", "what's on", "what is on", "what do you see",
            "look at", "take a look", "can you see", "do you see",
            "this window", "that window", "current window", "active window",
            "this app", "that app", "this page", "that page", "this button", "that button",
            "this field", "that field", "this menu", "that menu",
            "where is", "where's", "point to", "show me where", "highlight",
            "draw around", "draw round", "circle around", "circle round", "rectangle around",
            "rectangle round", "box around", "box round", "outline", "scribble", "trace",
            "selection around", "shape around", "shapes around", "logo",
            "layout", "spacing", "padding", "margin", "margins", "green symbol",
            "green mark",
            "click", "press", "select", "open this", "open that",
            "meinen bildschirm", "den bildschirm", "auf dem bildschirm", "dieser bildschirm",
            "diese seite", "dieses fenster", "diesem fenster", "dieses feld",
            "dieses menü", "diesen knopf", "was siehst du", "siehst du",
            "schau dir", "schau mal", "zeig mir wo", "wo finde ich",
            "wo ist der", "wo ist die", "wo ist das", "markiere",
            "umkreise", "rahmen um", "rechteck um", "pfeil auf",
            "на экране", "мой экран", "этот экран", "это окно",
            "это поле", "это меню", "эта кнопка", "где находится",
            "где найти", "покажи где", "что ты видишь", "ты видишь",
            "обведи", "выдели", "стрелку на",
            "на екрані", "мій екран", "це вікно", "це поле",
            "це меню", "ця кнопка", "де знаходиться", "де знайти",
            "покажи де", "що ти бачиш", "ти бачиш", "обведи", "виділи"
        ]
        if explicitVisualPhrases.contains(where: { normalized.contains($0) || commandText.contains($0) }) {
            return true
        }

        let visualTokens: Set<String> = [
            "screen", "window", "button", "field", "menu", "dialog", "popup",
            "page", "tab", "cursor", "visible", "shown", "displayed", "image",
            "screenshot", "icon", "link", "sidebar", "toolbar", "dock", "logo",
            "layout", "spacing", "padding", "margin", "margins", "size", "sized",
            "highlight", "rectangle", "rectangles", "circle", "circles",
            "shape", "shapes", "box", "outline", "scribble", "scribbles", "trace",
            "left", "right", "top", "bottom", "symbol", "green", "calibrate", "calibration",
            "bildschirm", "fenster", "menü", "schaltfläche", "seite",
            "экран", "окно", "меню", "кнопка", "страница",
            "екран", "вікно", "сторінка"
        ]
        let tokens = commandText.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if tokens.contains(where: { visualTokens.contains($0) }) { return true }

        let visualFollowUps: Set<String> = [
            "how about now",
            "what about now",
            "try again",
            "check again",
            "look again",
            "can you try again",
            "can you check again",
            "can you look again"
        ]
        if visualFollowUps.contains(commandText),
           recentConversationHistory
           .suffix(visualFollowUpHistoryDepth)
           .contains(where: { turn in
               let recentText = "\(turn.userPlaceholder) \(turn.assistantResponse)"
                   .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                   .lowercased()
               return explicitVisualPhrases.contains(where: recentText.contains)
                   || recentText
                   .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                   .contains(where: { visualTokens.contains(String($0)) })
           }) {
            return true
        }

        return false
    }

    static func isScreenCalibrationRequest(_ transcript: String) -> Bool {
        let normalized = transcript
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        let commandText = SpokenText.normalizedSpokenCommandText(transcript)
        let calibrationPhrases = [
            "start screen calibration", "begin screen calibration", "run screen calibration",
            "enter calibration mode", "calibration mode",
            "calibrate the screen", "calibrate screen", "calibrate this display",
            "calibrate our screens", "calibrate screens", "calibrate display",
            "screen calibration", "calibration anchor"
        ]
        return calibrationPhrases.contains { normalized.contains($0) || commandText.contains($0) }
    }

    static func isVisualGuidanceDrawingRequest(normalized: String, commandText: String) -> Bool {
        let visualDrawPatterns = [
            #"\b(?:draw|put|place|add|show|make)\s+(?:a\s+|an\s+|the\s+)?(?:rectangle|rect|box|circle|oval|ring|outline|shape)\s+(?:around|round|over|on|onto)\b"#,
            #"\b(?:circle|box|outline|mark|highlight)\s+(?:the\s+|this\s+|that\s+|a\s+|an\s+)?[a-z0-9][a-z0-9\s-]{0,80}\b"#,
            #"\b(?:draw|trace|scribble)\s+(?:around|round|over|on|onto)\b"#
        ]

        for text in [normalized, commandText] {
            for pattern in visualDrawPatterns {
                if text.range(of: pattern, options: .regularExpression) != nil {
                    return true
                }
            }
        }

        return false
    }

    static func shouldAttachCameraContext(to transcript: String) -> Bool {
        let normalized = transcript
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        let commandText = SpokenText.normalizedSpokenCommandText(transcript)
        let cameraTokens: Set<String> = ["camera", "webcam", "cam"]
        let normalizedTokens = normalized.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let commandTokens = commandText.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if normalizedTokens.contains(where: { cameraTokens.contains($0) })
            || commandTokens.contains(where: { cameraTokens.contains($0) }) {
            return true
        }
        let cameraPhrases = [
            "through the camera", "from the camera",
            "what am i holding", "what is this object", "what's this object",
            "what is in my hand", "what's in my hand", "on my desk", "behind me",
            "in the room", "in front of me", "scan this", "read this label",
            "look at this item", "identify this", "identify that", "what product is this"
        ]
        return cameraPhrases.contains { normalized.contains($0) || commandText.contains($0) }
    }

    // MARK: - Cluster B: Agent Screen Context Preparation & Clipboard Selection

    func prepareAgentScreenContextForNextTurn(
        minimumPasteboardChangeCount: Int,
        forceClipboardSelection: Bool = false
    ) async -> CodexAgentScreenContext? {
        guard let deps = dependencies else { return nil }
        // Drop stale circle-while-talking regions so an older hold cannot
        // leak into an unrelated agent turn.
        let circleHandoffMaxAge: TimeInterval = 45
        let now = Date()
        deps.screenContextRemoveHandoffItems { queued in
            queued.selection.hasFreehandPath
                && now.timeIntervalSince(queued.queuedAt) > circleHandoffMaxAge
        }

        let currentQueue = deps.screenContextHandoffQueue
        if !currentQueue.isEmpty {
            let queuedRegions = currentQueue
            do {
                let context = try writeQueuedHandoffScreenContext(
                    queuedRegions,
                    minimumPasteboardChangeCount: minimumPasteboardChangeCount,
                    forceClipboardSelection: forceClipboardSelection
                )
                deps.screenContextRemoveHandoffItems { queued in
                    queuedRegions.contains { $0.id == queued.id }
                }
                return context
            } catch {
                print("OpenClicky Agent Mode: failed to write queued screen context: \(error)")
            }
        }

        do {
            if deps.screenContextSelectedComputerUseBackend == .backgroundComputerUse {
                do {
                    let capture = try await deps.screenContextBackgroundComputerUseController.captureFrontmostWindowAsJPEG()
                    return try writeBackgroundComputerUseScreenContext(
                        capture,
                        minimumPasteboardChangeCount: minimumPasteboardChangeCount,
                        forceClipboardSelection: forceClipboardSelection
                    )
                } catch {
                    KlickMessageLogStore.shared.append(
                        lane: "computer-use",
                        direction: "error",
                        event: "background_computer_use.screen_context_error",
                        fields: [
                            "backend": deps.screenContextSelectedComputerUseBackend.rawValue,
                            "error": error.localizedDescription,
                            "status": deps.screenContextBackgroundComputerUseController.status.summary
                        ]
                    )
                    print("OpenClicky Agent Mode: Background Computer Use context unavailable: \(error)")
                }
            } else if deps.screenContextNativeComputerUseController.isEnabled {
                do {
                    let capture = try await deps.screenContextNativeComputerUseController.captureFocusedWindowAsJPEG()
                    return try writeNativeComputerUseScreenContext(
                        capture,
                        minimumPasteboardChangeCount: minimumPasteboardChangeCount,
                        forceClipboardSelection: forceClipboardSelection
                    )
                } catch {
                    print("OpenClicky Agent Mode: native CUA Swift focused-window context unavailable: \(error)")
                }
            }

            let captures = try await CompanionScreenCaptureUtility.captureCursorScreenAsJPEG()
            return try writeCapturedScreenContext(
                captures,
                minimumPasteboardChangeCount: minimumPasteboardChangeCount,
                forceClipboardSelection: forceClipboardSelection
            )
        } catch {
            print("OpenClicky Agent Mode: current screen context unavailable: \(error)")
            return nil
        }
    }

    func writeQueuedHandoffScreenContext(
        _ queuedRegions: [HandoffQueuedRegionScreenshot],
        minimumPasteboardChangeCount: Int,
        forceClipboardSelection: Bool = false
    ) throws -> CodexAgentScreenContext {
        let directory = try createAgentScreenContextDirectory()
        let batchID = Self.agentContextBatchID()
        let attachments = try queuedRegions.enumerated().map { index, queuedRegion in
            let fileURL = directory.appendingPathComponent("\(batchID)-handoff-\(index + 1).jpg", isDirectory: false)
            try queuedRegion.imageData.write(to: fileURL, options: .atomic)

            let rect = queuedRegion.selection.captureRect
            let comment = queuedRegion.selection.comment.trimmingCharacters(in: .whitespacesAndNewlines)
            var noteParts: [String] = [
                "Selected region x:\(Int(rect.minX)) y:\(Int(rect.minY)) width:\(Int(rect.width)) height:\(Int(rect.height))."
            ]
            if queuedRegion.selection.hasFreehandPath {
                noteParts.append(
                    "User freehand-circled this region while speaking (\(queuedRegion.selection.pathPoints.count) path points)."
                )
            }
            let ambient = queuedRegion.selection.ambientSummary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !ambient.isEmpty {
                noteParts.append(ambient)
            }
            if !comment.isEmpty {
                noteParts.append("User note / instruction: \(comment)")
            }

            return CodexAgentScreenContextAttachment(
                label: queuedRegion.selection.hasFreehandPath
                    ? "Circled handoff region \(index + 1)"
                    : "Queued handoff region \(index + 1)",
                fileURL: fileURL,
                note: noteParts.joined(separator: " ")
            )
        }

        let queuedNotes = queuedRegions
            .compactMap { $0.selection.comment.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return CodexAgentScreenContext(
            source: queuedRegions.contains(where: { $0.selection.hasFreehandPath })
                ? "circled screen handoff"
                : "queued screen handoff",
            capturedAt: Date(),
            selectedText: resolveSelectedText(
                from: queuedNotes,
                minimumPasteboardChangeCount: minimumPasteboardChangeCount,
                forceClipboardSelection: forceClipboardSelection
            ),
            attachments: attachments
        )
    }

    func writeNativeComputerUseScreenContext(
        _ capture: KlickComputerUseWindowCapture,
        minimumPasteboardChangeCount: Int,
        forceClipboardSelection: Bool = false
    ) throws -> CodexAgentScreenContext {
        KlickApplicationUsageLogStore.shared.recordApplication(
            name: capture.window.owner,
            bundleIdentifier: capture.window.bundleIdentifier,
            source: "native_cua_agent_context"
        )
        let directory = try createAgentScreenContextDirectory()
        let batchID = Self.agentContextBatchID()
        let fileURL = directory.appendingPathComponent("\(batchID)-cua-swift-window.jpg", isDirectory: false)
        try capture.imageData.write(to: fileURL, options: .atomic)

        return CodexAgentScreenContext(
            source: "native CUA Swift focused-window context",
            capturedAt: Date(),
            selectedText: readSelectedTextForAgentContext(
                minimumPasteboardChangeCount: minimumPasteboardChangeCount,
                forceClipboardSelection: forceClipboardSelection
            ),
            attachments: [
                CodexAgentScreenContextAttachment(
                    label: capture.label,
                    fileURL: fileURL,
                    note: capture.agentContextNote
                )
            ]
        )
    }

    func writeBackgroundComputerUseScreenContext(
        _ capture: KlickBackgroundComputerUseWindowCapture,
        minimumPasteboardChangeCount: Int,
        forceClipboardSelection: Bool = false
    ) throws -> CodexAgentScreenContext {
        KlickApplicationUsageLogStore.shared.recordApplication(
            name: capture.appName,
            bundleIdentifier: capture.bundleID,
            source: "background_computer_use_agent_context"
        )
        let directory = try createAgentScreenContextDirectory()
        let batchID = Self.agentContextBatchID()
        let fileURL = directory.appendingPathComponent("\(batchID)-background-computer-use-window.jpg", isDirectory: false)
        try capture.imageData.write(to: fileURL, options: .atomic)

        return CodexAgentScreenContext(
            source: "Background Computer Use focused-window context",
            capturedAt: Date(),
            selectedText: readSelectedTextForAgentContext(
                minimumPasteboardChangeCount: minimumPasteboardChangeCount,
                forceClipboardSelection: forceClipboardSelection
            ),
            attachments: [
                CodexAgentScreenContextAttachment(
                    label: capture.label,
                    fileURL: fileURL,
                    note: capture.agentContextNote
                )
            ]
        )
    }

    func writeCapturedScreenContext(
        _ captures: [CompanionScreenCapture],
        minimumPasteboardChangeCount: Int,
        forceClipboardSelection: Bool = false
    ) throws -> CodexAgentScreenContext {
        let directory = try createAgentScreenContextDirectory()
        let batchID = Self.agentContextBatchID()
        let attachments = try captures.enumerated().map { index, capture in
            let suffix = capture.isCursorScreen ? "primary" : "secondary-\(index + 1)"
            let fileURL = directory.appendingPathComponent("\(batchID)-\(suffix).jpg", isDirectory: false)
            try capture.imageData.write(to: fileURL, options: .atomic)
            KlickApplicationUsageLogStore.shared.recordApplication(
                name: capture.appName,
                bundleIdentifier: capture.bundleIdentifier,
                source: "agent_screen_context"
            )

            let note = "Image dimensions \(capture.screenshotWidthInPixels)x\(capture.screenshotHeightInPixels) pixels; display frame x:\(Int(capture.displayFrame.minX)) y:\(Int(capture.displayFrame.minY)) width:\(capture.displayWidthInPoints) height:\(capture.displayHeightInPoints)."

            return CodexAgentScreenContextAttachment(
                label: capture.label,
                fileURL: fileURL,
                note: note
            )
        }

        return CodexAgentScreenContext(
            source: "current desktop screenshot",
            capturedAt: Date(),
            selectedText: readSelectedTextForAgentContext(
                minimumPasteboardChangeCount: minimumPasteboardChangeCount,
                forceClipboardSelection: forceClipboardSelection
            ),
            attachments: attachments
        )
    }

    private func readSelectedTextForAgentContext(
        minimumPasteboardChangeCount: Int,
        forceClipboardSelection: Bool = false
    ) -> String? {
        let selection = readSelectedTextFromPasteboard(
            minimumChangeCount: minimumPasteboardChangeCount,
            allowUnchangedPasteboard: forceClipboardSelection
        )
        guard let selection else { return nil }
        return selection
    }

    private func resolveSelectedText(
        from notes: [String],
        minimumPasteboardChangeCount: Int,
        forceClipboardSelection: Bool = false
    ) -> String? {
        let cleanedNotes = notes
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let first = cleanedNotes.first {
            return first
        }

        return readSelectedTextForAgentContext(
            minimumPasteboardChangeCount: minimumPasteboardChangeCount,
            forceClipboardSelection: forceClipboardSelection
        )
    }

    private func readSelectedTextFromPasteboard(
        minimumChangeCount: Int,
        allowUnchangedPasteboard: Bool = false
    ) -> String? {
        let pasteboard = NSPasteboard.general
        let currentChangeCount = pasteboard.changeCount

        guard allowUnchangedPasteboard || currentChangeCount > minimumChangeCount else { return nil }
        guard let rawText = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawText.isEmpty else {
            return nil
        }

        let compact = rawText.replacingOccurrences(of: "\\n{2,}", with: "\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !compact.isEmpty else { return nil }
        return String(compact.prefix(1_500))
    }

    static func shouldForceAgentClipboardSelection(for prompt: String) -> Bool {
        let normalized = prompt
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()

        guard normalized.contains("clipboard") || normalized.contains("pasteboard") else {
            return false
        }

        let explicitClipboardUsePattern = #"\b(?:take|pull|use|read|get|grab|fetch|bring|copy|paste|include|attach)\b.{0,40}\b(?:my|the)?\s*(?:clipboard|pasteboard)\b|\bfrom\s+(?:my|the)\s+(?:clipboard|pasteboard)\b"#
        return normalized.range(of: explicitClipboardUsePattern, options: .regularExpression) != nil
    }

    private func createAgentScreenContextDirectory() throws -> URL {
        let fileManager = FileManager.default
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let directory = base
            .appendingPathComponent("Klick", isDirectory: true)
            .appendingPathComponent("AgentMode", isDirectory: true)
            .appendingPathComponent("ScreenContext", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static let batchIDISOFormatter = ISO8601DateFormatter()

    private static func agentContextBatchID(date: Date = Date()) -> String {
        let rawID = batchIDISOFormatter.string(from: date)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let sanitized = rawID.unicodeScalars.map { scalar in
            allowed.contains(scalar) ? String(scalar) : "-"
        }.joined()
        return sanitized + "-" + String(UUID().uuidString.prefix(8))
    }

    // MARK: - Cluster C: API-Mode Agent UI Snapshot, Vision Fallback & Browser Tab-Switch Settle

    var lastAPIAgentUISnapshot: KlickAccessibilitySnapshot.Snapshot?
    var lastAPIAgentVisionElements: [KlickAccessibilityVisionFallback.Element] = []
    var lastAPIAgentSnapshotChangeCount: Int = 0
    var lastAPIAgentUIContentSignature: String = ""
    var lastAPIAgentUIWebContentSignature: String = ""
    var lastAPIAgentWindowName: String = ""
    var lastAPIAgentWindowOwner: String = ""
    var lastAPIAgentTabSwitchPending: Bool = false
    var lastAPIAgentSnapshotAt: Date?
    var lastAPIAgentUIReadoutHeader: String = ""
    var lastAPIAgentUIReadoutBody: String = ""
    var lastAPIAgentTargetWindowPID: Int32 = 0
    static let apiAgentUISnapshotReuseMaxAge: TimeInterval = 5

    func consumeAPIAgentTabSwitchFlag() -> Bool {
        let wasPending = lastAPIAgentTabSwitchPending
        lastAPIAgentTabSwitchPending = false
        return wasPending
    }

    func resetAPIAgentUISnapshotState() {
        lastAPIAgentUISnapshot = nil
        lastAPIAgentVisionElements = []
        lastAPIAgentUIContentSignature = ""
        lastAPIAgentUIWebContentSignature = ""
        lastAPIAgentWindowName = ""
        lastAPIAgentWindowOwner = ""
        lastAPIAgentSnapshotAt = nil
        lastAPIAgentUIReadoutHeader = ""
        lastAPIAgentUIReadoutBody = ""
        lastAPIAgentTargetWindowPID = 0
    }

    func waitForBrowserTabSwitchToSettleIfNeeded(for window: KlickComputerUseWindowInfo) async {
        let pending = consumeAPIAgentTabSwitchFlag()
        guard KlickAccessibilitySnapshot.isChromiumBasedBrowser(pid: window.pid) else {
            return
        }
        let titleOrOwnerChanged = !lastAPIAgentWindowName.isEmpty
            && (lastAPIAgentWindowName != window.name || lastAPIAgentWindowOwner != window.owner)
        guard pending || titleOrOwnerChanged else {
            return
        }
        guard !lastAPIAgentUIContentSignature.isEmpty || !lastAPIAgentUIWebContentSignature.isEmpty else {
            return
        }
        let bounds = KlickAccessibilitySnapshot.appKitFrame(from: window.bounds)
        let result = await KlickAccessibilitySnapshot.waitForWebContentToChangeAndSettle(
            forPid: window.pid,
            targetWindowFrame: bounds,
            previousWebSignature: lastAPIAgentUIWebContentSignature,
            previousContentSignature: lastAPIAgentUIContentSignature
        )
        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "internal",
            event: "ax_events.tab_switch_wait",
            fields: [
                "app": window.owner,
                "changed": result.changed,
                "waitedMs": result.waitedMs,
                "polls": result.polls,
                "reason": pending ? "action" : "title"
            ]
        )
    }

    static func apiAgentTranscriptMentionsSettings(_ transcript: String) -> Bool {
        let folded = transcript
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        return folded.contains("einstellung")
            || folded.contains("einstellungen")
            || folded.contains("setting")
            || folded.contains("settings")
    }

    func apiAgentSettingsTargetWindow() -> KlickComputerUseWindowInfo? {
        guard let deps = dependencies,
              deps.screenContextIsSettingsPresented,
              let windowNumber = deps.screenContextMainPanelWindowNumber else {
            return nil
        }
        let ownPid = ProcessInfo.processInfo.processIdentifier
        return KlickComputerUseWindowEnumerator.visibleWindows().first {
            $0.pid == ownPid && $0.id == windowNumber
        }
    }

    func apiAgentTargetWindow(transcript: String) -> KlickComputerUseWindowInfo? {
        if dependencies?.screenContextIsSettingsPresented == true,
           Self.apiAgentTranscriptMentionsSettings(transcript) || lastAPIAgentWindowOwner == "Klick",
           let settingsWindow = apiAgentSettingsTargetWindow() {
            return settingsWindow
        }
        return KlickComputerUseWindowEnumerator.frontmostTargetWindow()
    }

    func activateSettingsTargetIfNeeded(transcript: String) {
        guard let target = apiAgentTargetWindow(transcript: transcript),
              target.pid == ProcessInfo.processInfo.processIdentifier else {
            return
        }
        KlickSelfActivation.activateFromInside("api_agent_loop_settings")
    }

    /// Captures the frontmost target window's UI readout (accessibility tree
    /// plus a Vision OCR fallback when the accessibility tree is missing or
    /// too small), stores it for click_ref and returns "{header, body}".
    func captureAPIAgentUIReadout(for window: KlickComputerUseWindowInfo) async -> (header: String, body: String) {
        let monitor = KlickAccessibilityEventMonitor.shared
        if !monitor.isObserving || monitor.observedProcessIdentifier != window.pid {
            monitor.start(pid: window.pid)
        }
        await self.waitForBrowserTabSwitchToSettleIfNeeded(for: window)
        let bounds = KlickAccessibilitySnapshot.appKitFrame(from: window.bounds)
        let isOwnSettingsWindow = (dependencies?.screenContextIsSettingsPresented == true) && window.pid == ProcessInfo.processInfo.processIdentifier
        let snapshot = isOwnSettingsWindow
            ? KlickAccessibilitySnapshot.build(
                forPid: window.pid,
                maxElements: 1200,
                maxPromptLines: 1200,
                targetWindowFrame: bounds
            )
            : KlickAccessibilitySnapshot.build(forPid: window.pid, targetWindowFrame: bounds)
        lastAPIAgentUISnapshot = snapshot
        lastAPIAgentWindowName = window.name
        lastAPIAgentWindowOwner = window.owner
        if let snapshot {
            lastAPIAgentUIContentSignature = snapshot.contentSignature
            lastAPIAgentUIWebContentSignature = snapshot.webContentSignature
        } else {
            lastAPIAgentUIContentSignature = ""
            lastAPIAgentUIWebContentSignature = ""
        }
        lastAPIAgentVisionElements = []
        let header = "app: \(window.owner) | window: \(window.name) | frame: x=\(Int(bounds.origin.x)),y=\(Int(bounds.origin.y)) \(Int(bounds.width))x\(Int(bounds.height))"

        var parts: [String] = []
        let accessibilityText = snapshot?.promptText ?? ""
        if !accessibilityText.isEmpty {
            parts.append(accessibilityText)
        }
        let accessibilityCount = snapshot?.elements.count ?? 0
        if accessibilityCount < KlickAccessibilityVisionFallback.minimumAccessibilityElementCount {
            if let vision = await KlickAccessibilityVisionFallback.build(for: window) {
                lastAPIAgentVisionElements = vision.elements
                parts.append("[vision OCR fallback - accessibility elements are missing or too few; clickable as v refs]\n" + vision.promptText)
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "internal",
                    event: "vision_fallback.used",
                    fields: ["elements": vision.elements.count, "accessibilityElements": accessibilityCount]
                )
            }
        }
        if parts.isEmpty {
            parts.append("no accessibility elements and no vision text found")
        }
        let body = parts.joined(separator: "\n")
        lastAPIAgentSnapshotChangeCount = monitor.changeCount
        lastAPIAgentSnapshotAt = Date()
        lastAPIAgentUIReadoutHeader = header
        lastAPIAgentUIReadoutBody = body
        lastAPIAgentTargetWindowPID = window.pid
        return (header, body)
    }

    func reusableAPIAgentUIReadout(for window: KlickComputerUseWindowInfo) -> (header: String, body: String)? {
        guard lastAPIAgentUISnapshot != nil,
              let capturedAt = lastAPIAgentSnapshotAt,
              Date().timeIntervalSince(capturedAt) <= Self.apiAgentUISnapshotReuseMaxAge,
              !lastAPIAgentUIReadoutBody.isEmpty,
              window.pid == lastAPIAgentTargetWindowPID,
              window.owner == lastAPIAgentWindowOwner,
              window.name == lastAPIAgentWindowName else {
            return nil
        }
        let monitor = KlickAccessibilityEventMonitor.shared
        guard monitor.isObserving,
              monitor.observedProcessIdentifier == window.pid,
              monitor.changeCount == lastAPIAgentSnapshotChangeCount else {
            return nil
        }
        return (lastAPIAgentUIReadoutHeader, lastAPIAgentUIReadoutBody)
    }

    /// Captures the frontmost target window's UI snapshot, waits for the
    /// accessibility-change notification so the read happens after the UI has
    /// settled, stores it for click_ref, and returns a compact "[updated UI]"
    /// suffix for tool results so the planner needs no separate get_ui
    /// round-trip after each action.
    func refreshAPIAgentUISnapshotIfPossible(transcript: String = "") async -> String {
        guard let window = apiAgentTargetWindow(transcript: transcript) else {
            return ""
        }
        let monitor = KlickAccessibilityEventMonitor.shared
        if monitor.isObserving, monitor.observedProcessIdentifier == window.pid {
            await monitor.waitForUIChange()
        }
        let readout = await captureAPIAgentUIReadout(for: window)
        guard !readout.body.isEmpty else {
            return ""
        }
        return "\n\n[updated UI]\n" + readout.body
    }

    // MARK: - Cluster D: Visual Guidance Coordinate Calibration & Global Point Conversion

    var pendingVisualGuidanceCalibrationAnchor: KlickPendingVisualGuidanceCalibrationAnchor?
    static let visualGuidanceCalibrationDefaultsPrefix = "openclicky.visualGuidance.coordinateCalibration"

    static func pendingCalibrationAnchor(
        from overlay: KlickVisualGuidanceOverlay,
        sourceCapture: CompanionScreenCapture? = nil
    ) -> KlickPendingVisualGuidanceCalibrationAnchor? {
        guard overlay.kind == .rectangle,
              isVisualGuidanceCalibrationCaption(overlay.style.caption),
              let rect = overlay.rect?.normalized.cgRect,
              !rect.isNull,
              rect.width > 1,
              rect.height > 1 else {
            return nil
        }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let screenFrame = NSScreen.screen(containingOrNearestTo: center)?.frame ?? rect
        return KlickPendingVisualGuidanceCalibrationAnchor(
            overlayID: overlay.id,
            caption: overlay.style.caption ?? "calibration anchor",
            predictedRect: rect,
            screenFrame: screenFrame,
            screenshotWidthInPixels: sourceCapture?.screenshotWidthInPixels,
            screenshotHeightInPixels: sourceCapture?.screenshotHeightInPixels,
            displayNativeWidthInPixels: sourceCapture?.displayNativeWidthInPixels,
            displayNativeHeightInPixels: sourceCapture?.displayNativeHeightInPixels,
            createdAt: Date()
        )
    }

    func sampleAutomaticVisualGuidanceCalibrationAnchor(_ anchor: KlickPendingVisualGuidanceCalibrationAnchor) {
        guard let expectedCenter = Self.expectedVisualGuidanceCalibrationCenter(
            for: anchor.caption,
            predictedRect: anchor.predictedRect,
            screenFrame: anchor.screenFrame,
            screenshotWidthInPixels: anchor.screenshotWidthInPixels,
            screenshotHeightInPixels: anchor.screenshotHeightInPixels
        ) else { return }

        let predictedCenter = CGPoint(
            x: anchor.predictedRect.midX,
            y: anchor.predictedRect.midY
        )
        let delta = CGSize(
            width: expectedCenter.x - predictedCenter.x,
            height: expectedCenter.y - predictedCenter.y
        )
        guard Self.isPlausibleVisualGuidanceCalibrationDelta(delta, for: anchor.screenFrame) else {
            let maxDelta = Self.maximumVisualGuidanceCalibrationDelta(for: anchor.screenFrame)
            KlickMessageLogStore.shared.append(
                lane: "visual_guidance",
                direction: "incoming",
                event: "openclicky.visual_guidance.auto_calibration_rejected",
                fields: [
                    "overlayID": anchor.overlayID.uuidString,
                    "label": anchor.caption,
                    "reason": "implausible_delta",
                    "predictedX": Int(predictedCenter.x.rounded()),
                    "predictedY": Int(predictedCenter.y.rounded()),
                    "expectedX": Int(expectedCenter.x.rounded()),
                    "expectedY": Int(expectedCenter.y.rounded()),
                    "sampleDeltaX": Int(delta.width.rounded()),
                    "sampleDeltaY": Int(delta.height.rounded()),
                    "maxDeltaX": Int(maxDelta.width.rounded()),
                    "maxDeltaY": Int(maxDelta.height.rounded()),
                    "mapKind": "screenshot_to_display_warp_map"
                ]
            )
            return
        }
        let calibration = Self.updatedVisualGuidanceCalibrationOffset(
            delta: delta,
            for: anchor.screenFrame
        )

        KlickMessageLogStore.shared.append(
            lane: "visual_guidance",
            direction: "incoming",
            event: "openclicky.visual_guidance.auto_calibration_sampled",
            fields: [
                "overlayID": anchor.overlayID.uuidString,
                "label": anchor.caption,
                "screenKey": calibration.screenKey,
                "predictedX": Int(predictedCenter.x.rounded()),
                "predictedY": Int(predictedCenter.y.rounded()),
                "expectedX": Int(expectedCenter.x.rounded()),
                "expectedY": Int(expectedCenter.y.rounded()),
                "sampleDeltaX": Int(delta.width.rounded()),
                "sampleDeltaY": Int(delta.height.rounded()),
                "offsetX": Int(calibration.offset.width.rounded()),
                "offsetY": Int(calibration.offset.height.rounded()),
                "sampleCount": calibration.count,
                "mapKind": "screenshot_to_display_warp_map",
                "screenshotWidthInPixels": anchor.screenshotWidthInPixels ?? 0,
                "screenshotHeightInPixels": anchor.screenshotHeightInPixels ?? 0,
                "displayWidthInPoints": Int(anchor.screenFrame.width.rounded()),
                "displayHeightInPoints": Int(anchor.screenFrame.height.rounded()),
                "displayNativeWidthInPixels": anchor.displayNativeWidthInPixels ?? 0,
                "displayNativeHeightInPixels": anchor.displayNativeHeightInPixels ?? 0
            ]
        )
    }

    static func expectedVisualGuidanceCalibrationCenter(
        for caption: String,
        predictedRect: CGRect,
        screenFrame: CGRect,
        screenshotWidthInPixels: Int? = nil,
        screenshotHeightInPixels: Int? = nil
    ) -> CGPoint? {
        let normalized = caption
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        // Calibration compares the model's detected anchor in the actual
        // screenshot it saw (for example 1280x540 after downsampling a
        // 3840x1620 display) to the expected screen-corner anchor, then
        // converts that expected pixel back into AppKit display points.
        let screenshotSize = CGSize(
            width: CGFloat(screenshotWidthInPixels ?? Int(screenFrame.width.rounded())),
            height: CGFloat(screenshotHeightInPixels ?? Int(screenFrame.height.rounded()))
        )
        let scaleX = screenFrame.width / max(1, screenshotSize.width)
        let scaleY = screenFrame.height / max(1, screenshotSize.height)
        let insetPixelX = max(18, min(64, screenshotSize.width * 0.035))
        let insetPixelY = max(12, min(42, screenshotSize.height * 0.032))
        let predictedCenter = CGPoint(x: predictedRect.midX, y: predictedRect.midY)
        let predictedPixelCenter = CGPoint(
            x: (predictedCenter.x - screenFrame.minX) / max(0.0001, scaleX),
            y: (screenFrame.maxY - predictedCenter.y) / max(0.0001, scaleY)
        )
        let predictedIsTopHalf = predictedPixelCenter.y <= screenshotSize.height / 2

        func displayPoint(fromScreenshotPixel pixel: CGPoint) -> CGPoint {
            CGPoint(
                x: screenFrame.minX + (pixel.x * scaleX),
                y: screenFrame.maxY - (pixel.y * scaleY)
            )
        }

        if normalized.contains("time") || normalized.contains("clock") {
            return displayPoint(fromScreenshotPixel: CGPoint(x: screenshotSize.width - max(52, insetPixelX), y: insetPixelY))
        }
        if normalized.contains("trash") || normalized.contains("dustbin") || normalized.contains("bin") {
            return displayPoint(fromScreenshotPixel: CGPoint(x: screenshotSize.width - insetPixelX, y: screenshotSize.height - insetPixelY))
        }
        if normalized.contains("apple") {
            return displayPoint(fromScreenshotPixel: CGPoint(x: insetPixelX, y: insetPixelY))
        }
        if normalized.contains("finder") {
            if normalized.contains("label") || normalized.contains("menu") || predictedIsTopHalf {
                return displayPoint(fromScreenshotPixel: CGPoint(x: max(52, insetPixelX), y: insetPixelY))
            }
            return displayPoint(fromScreenshotPixel: CGPoint(x: insetPixelX, y: screenshotSize.height - insetPixelY))
        }
        return nil
    }

    func handleVisualGuidanceCalibrationCursorSampleIfNeeded(from transcript: String) -> Bool {
        guard let pendingVisualGuidanceCalibrationAnchor else { return false }
        let normalized = transcript
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        let confirmsSample = [
            "mark it", "mark this", "highlight it", "highlight this",
            "lined up", "line up", "anchor it", "save anchor",
            "got it", "done", "that's it", "thats it",
            "i'm pointing", "im pointing", "pointing at it", "pointing at this",
            "i am going to point", "can you do the same", "do the same",
            "this one", "right here", "it's here", "its here", "here"
        ].contains { normalized.contains($0) }
        guard confirmsSample else { return false }

        let cursorPoint = NSEvent.mouseLocation
        guard pendingVisualGuidanceCalibrationAnchor.screenFrame.contains(cursorPoint) else {
            KlickMessageLogStore.shared.append(
                lane: "visual_guidance",
                direction: "incoming",
                event: "openclicky.visual_guidance.cursor_calibration_rejected",
                fields: [
                    "overlayID": pendingVisualGuidanceCalibrationAnchor.overlayID.uuidString,
                    "label": pendingVisualGuidanceCalibrationAnchor.caption,
                    "reason": "cursor_on_different_screen",
                    "cursorX": Int(cursorPoint.x.rounded()),
                    "cursorY": Int(cursorPoint.y.rounded()),
                    "screenKey": Self.visualGuidanceCalibrationScreenKey(for: pendingVisualGuidanceCalibrationAnchor.screenFrame)
                ]
            )
            self.pendingVisualGuidanceCalibrationAnchor = nil
            return true
        }
        let predictedCenter = CGPoint(
            x: pendingVisualGuidanceCalibrationAnchor.predictedRect.midX,
            y: pendingVisualGuidanceCalibrationAnchor.predictedRect.midY
        )
        let delta = CGSize(
            width: cursorPoint.x - predictedCenter.x,
            height: cursorPoint.y - predictedCenter.y
        )
        guard Self.isPlausibleVisualGuidanceCalibrationDelta(delta, for: pendingVisualGuidanceCalibrationAnchor.screenFrame) else {
            let maxDelta = Self.maximumVisualGuidanceCalibrationDelta(for: pendingVisualGuidanceCalibrationAnchor.screenFrame)
            KlickMessageLogStore.shared.append(
                lane: "visual_guidance",
                direction: "incoming",
                event: "openclicky.visual_guidance.cursor_calibration_rejected",
                fields: [
                    "overlayID": pendingVisualGuidanceCalibrationAnchor.overlayID.uuidString,
                    "label": pendingVisualGuidanceCalibrationAnchor.caption,
                    "reason": "implausible_delta",
                    "predictedX": Int(predictedCenter.x.rounded()),
                    "predictedY": Int(predictedCenter.y.rounded()),
                    "cursorX": Int(cursorPoint.x.rounded()),
                    "cursorY": Int(cursorPoint.y.rounded()),
                    "sampleDeltaX": Int(delta.width.rounded()),
                    "sampleDeltaY": Int(delta.height.rounded()),
                    "maxDeltaX": Int(maxDelta.width.rounded()),
                    "maxDeltaY": Int(maxDelta.height.rounded()),
                    "screenKey": Self.visualGuidanceCalibrationScreenKey(for: pendingVisualGuidanceCalibrationAnchor.screenFrame)
                ]
            )
            self.pendingVisualGuidanceCalibrationAnchor = nil
            return true
        }
        let calibration = Self.updatedVisualGuidanceCalibrationOffset(
            delta: delta,
            for: pendingVisualGuidanceCalibrationAnchor.screenFrame
        )
        let caption = pendingVisualGuidanceCalibrationAnchor.caption
        self.pendingVisualGuidanceCalibrationAnchor = nil

        KlickMessageLogStore.shared.append(
            lane: "visual_guidance",
            direction: "incoming",
            event: "openclicky.visual_guidance.cursor_calibration_sampled",
            fields: [
                "overlayID": pendingVisualGuidanceCalibrationAnchor.overlayID.uuidString,
                "label": caption,
                "screenKey": calibration.screenKey,
                "predictedX": Int(predictedCenter.x.rounded()),
                "predictedY": Int(predictedCenter.y.rounded()),
                "cursorX": Int(cursorPoint.x.rounded()),
                "cursorY": Int(cursorPoint.y.rounded()),
                "sampleDeltaX": Int(delta.width.rounded()),
                "sampleDeltaY": Int(delta.height.rounded()),
                "offsetX": Int(calibration.offset.width.rounded()),
                "offsetY": Int(calibration.offset.height.rounded()),
                "sampleCount": calibration.count
            ]
        )

        dependencies?.screenContextSpeakShortSystemResponse(Self.visualGuidanceCalibrationSampleAcknowledgement(for: caption))
        return true
    }

    func visualGuidanceCorrectionLearningPrompt() -> String {
        let calibrationSummary = Self.visualGuidanceCalibrationPromptSummary()
        guard !calibrationSummary.isEmpty else { return "" }
        return """

        visual guidance calibration memory:
        calibration is automatic: when a calibration rectangle is emitted for a known screen anchor, Klick compares that detected anchor with the expected corner position and records a screenshot-to-display warp-map sample. Do not ask the user to move Klick's square, move the calibration anchor, put their pointer anywhere, or say "mark it". After anchors are sampled, continue with voice validation by selecting visible UI targets and asking concrete "THIS" confirmation questions, for example "is THIS the Xcode icon?" or "is THIS the close button?". The user's cursor/buddy location is the ground-truth pointer when they point at the correct item and say "this one" or "I'm pointing at it", adding another warp-map correction sample. Paired-pointing checks like "I am going to point to the Finder button, can you do the same" mean Klick should point to its predicted target too, then compare both points. The warp-map validation should include opposite-side/corner targets plus interior anchors, not just one corner; sample horizontally and vertically in Klick's captured screenshot coordinate space at its current resolution, then map back to display points so Klick can correct scale, skew, and local drift; once calibrated, future pointing should use that transform regardless of the current app/content. Existing learned coordinate calibration may still be applied. \(calibrationSummary)
        """
    }

    static func isVisualGuidanceCalibrationCaption(_ caption: String?) -> Bool {
        guard let caption else { return false }
        let normalized = caption
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        return normalized.contains("calibration")
            || normalized.contains("calibrate")
            || normalized.contains("anchor")
    }

    static func visualGuidanceCalibrationScreenKey(for displayFrame: CGRect) -> String {
        [
            Int(displayFrame.minX.rounded()),
            Int(displayFrame.minY.rounded()),
            Int(displayFrame.width.rounded()),
            Int(displayFrame.height.rounded())
        ]
        .map(String.init)
        .joined(separator: "_")
    }

    static func visualGuidanceCalibrationDefaultsKey(for displayFrame: CGRect, suffix: String) -> String {
        "\(visualGuidanceCalibrationDefaultsPrefix).\(visualGuidanceCalibrationScreenKey(for: displayFrame)).\(suffix)"
    }

    static func visualGuidanceCalibrationOffset(for displayFrame: CGRect) -> CGSize {
        let defaults = UserDefaults.standard
        let countKey = visualGuidanceCalibrationDefaultsKey(for: displayFrame, suffix: "count")
        guard defaults.integer(forKey: countKey) > 0 else { return .zero }
        let offset = CGSize(
            width: defaults.double(forKey: visualGuidanceCalibrationDefaultsKey(for: displayFrame, suffix: "offsetX")),
            height: defaults.double(forKey: visualGuidanceCalibrationDefaultsKey(for: displayFrame, suffix: "offsetY"))
        )
        guard isPlausibleVisualGuidanceCalibrationDelta(offset, for: displayFrame) else {
            return .zero
        }
        return offset
    }

    static func maximumVisualGuidanceCalibrationDelta(for displayFrame: CGRect) -> CGSize {
        CGSize(
            width: max(48, min(160, displayFrame.width * 0.08)),
            height: max(48, min(160, displayFrame.height * 0.08))
        )
    }

    static func isPlausibleVisualGuidanceCalibrationDelta(_ delta: CGSize, for displayFrame: CGRect) -> Bool {
        let maximum = maximumVisualGuidanceCalibrationDelta(for: displayFrame)
        return abs(delta.width) <= maximum.width
            && abs(delta.height) <= maximum.height
    }

    @discardableResult
    static func updatedVisualGuidanceCalibrationOffset(
        delta: CGSize,
        for displayFrame: CGRect
    ) -> (screenKey: String, offset: CGSize, count: Int) {
        let defaults = UserDefaults.standard
        let countKey = visualGuidanceCalibrationDefaultsKey(for: displayFrame, suffix: "count")
        let offsetXKey = visualGuidanceCalibrationDefaultsKey(for: displayFrame, suffix: "offsetX")
        let offsetYKey = visualGuidanceCalibrationDefaultsKey(for: displayFrame, suffix: "offsetY")
        let storedCount = defaults.integer(forKey: countKey)
        let storedOffset = CGSize(
            width: defaults.double(forKey: offsetXKey),
            height: defaults.double(forKey: offsetYKey)
        )
        let oldCount = isPlausibleVisualGuidanceCalibrationDelta(storedOffset, for: displayFrame)
            ? storedCount
            : 0
        let oldOffset = oldCount > 0 ? storedOffset : .zero
        let newCount = oldCount + 1
        let newOffset = CGSize(
            width: ((oldOffset.width * Double(oldCount)) + delta.width) / Double(newCount),
            height: ((oldOffset.height * Double(oldCount)) + delta.height) / Double(newCount)
        )
        defaults.set(newCount, forKey: countKey)
        defaults.set(newOffset.width, forKey: offsetXKey)
        defaults.set(newOffset.height, forKey: offsetYKey)
        return (visualGuidanceCalibrationScreenKey(for: displayFrame), newOffset, newCount)
    }

    static func visualGuidanceCalibrationPromptSummary() -> String {
        let defaults = UserDefaults.standard
        let summaries = NSScreen.screens.compactMap { screen -> String? in
            let count = defaults.integer(forKey: visualGuidanceCalibrationDefaultsKey(for: screen.frame, suffix: "count"))
            guard count > 0 else { return nil }
            let offset = visualGuidanceCalibrationOffset(for: screen.frame)
            return " screen \(visualGuidanceCalibrationScreenKey(for: screen.frame)) has \(count) calibration sample\(count == 1 ? "" : "s") and applies an offset of x \(Int(offset.width.rounded())), y \(Int(offset.height.rounded())) points."
        }
        guard !summaries.isEmpty else { return "" }
        return " coordinate calibration is active:\(summaries.joined())"
    }

    static func visualGuidanceCalibrationSampleAcknowledgement(for caption: String) -> String {
        let normalized = caption
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        if normalized.contains("finder") {
            return "got the Finder anchor. next, ask Klick to calibrate the Trash or Dustbin anchor."
        }
        if normalized.contains("trash") || normalized.contains("dustbin") || normalized.contains("bin") {
            return "got the Trash anchor. next, ask Klick to calibrate the Apple menu anchor."
        }
        if normalized.contains("apple") {
            return "got the Apple menu anchor. next, ask Klick to calibrate the time or clock anchor."
        }
        if normalized.contains("time") || normalized.contains("clock") {
            return "got the time anchor. that gives Klick the four screen anchors."
        }
        return "got that calibration anchor. repeat with the next screen anchor when you're ready."
    }

    static func globalPoint(
        fromScreenshotPoint point: CGPoint,
        in capture: CompanionScreenCapture,
        applyingCalibration: Bool = true
    ) -> CGPoint {
        let screenshotWidth = CGFloat(capture.screenshotWidthInPixels)
        let screenshotHeight = CGFloat(capture.screenshotHeightInPixels)
        let displayWidth = CGFloat(capture.displayWidthInPoints)
        let displayHeight = CGFloat(capture.displayHeightInPoints)
        let clampedX = max(0, min(point.x, screenshotWidth))
        let clampedY = max(0, min(point.y, screenshotHeight))
        let displayLocalX = clampedX * (displayWidth / screenshotWidth)
        let displayLocalY = clampedY * (displayHeight / screenshotHeight)
        let calibrationOffset = applyingCalibration
            ? Self.visualGuidanceCalibrationOffset(for: capture.displayFrame)
            : .zero
        return CGPoint(
            x: displayLocalX + capture.displayFrame.origin.x,
            y: (displayHeight - displayLocalY) + capture.displayFrame.origin.y
        ).applying(
            CGAffineTransform(
                translationX: calibrationOffset.width,
                y: calibrationOffset.height
            )
        )
    }

    static func globalRect(
        fromScreenshotRect rect: CGRect,
        in capture: CompanionScreenCapture,
        applyingCalibration: Bool = true
    ) -> CGRect {
        let origin = globalPoint(fromScreenshotPoint: rect.origin, in: capture, applyingCalibration: applyingCalibration)
        let opposite = globalPoint(fromScreenshotPoint: CGPoint(x: rect.maxX, y: rect.maxY), in: capture, applyingCalibration: applyingCalibration)
        return CGRect(
            x: min(origin.x, opposite.x),
            y: min(origin.y, opposite.y),
            width: abs(opposite.x - origin.x),
            height: abs(opposite.y - origin.y)
        )
    }

    // MARK: - Cluster E: Computer-Use Window, App Resolution & External Control Screenshot Helpers

    func captureExternalControlScreenshots(focused: Bool) async -> KlickExternalControlResponse {
        do {
            let captures = try await (focused
                ? CompanionScreenCaptureUtility.captureFocusedWindowAsJPEG()
                : CompanionScreenCaptureUtility.captureAllScreensAsJPEG())
            let rootDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("OpenClickyExternalControlScreenshots", isDirectory: true)
            try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)

            // External callers receive paths so they can consume the image,
            // but those paths must not become an unbounded screenshot archive.
            let now = Date()
            if let oldEntries = try? FileManager.default.contentsOfDirectory(
                at: rootDirectory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) {
                for entry in oldEntries {
                    let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey])
                    if let modifiedAt = values?.contentModificationDate,
                       now.timeIntervalSince(modifiedAt) > 600 {
                        try? FileManager.default.removeItem(at: entry)
                    }
                }
            }

            let directory = rootDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

            let timestamp = Int(Date().timeIntervalSince1970 * 1000)
            let screens: [[String: Any]] = try captures.enumerated().map { index, capture in
                let fileURL = directory.appendingPathComponent("screen-\(timestamp)-\(index + 1).jpg")
                try capture.imageData.write(to: fileURL, options: .atomic)
                return [
                    "label": capture.label,
                    "path": fileURL.path,
                    "isCursorScreen": capture.isCursorScreen,
                    "displayFrame": [
                        "x": capture.displayFrame.origin.x,
                        "y": capture.displayFrame.origin.y,
                        "width": capture.displayFrame.width,
                        "height": capture.displayFrame.height
                    ],
                    "displayWidthInPoints": capture.displayWidthInPoints,
                    "displayHeightInPoints": capture.displayHeightInPoints,
                    "screenshotWidthInPixels": capture.screenshotWidthInPixels,
                    "screenshotHeightInPixels": capture.screenshotHeightInPixels
                ]
            }
            Task.detached(priority: .utility) {
                try? await Task.sleep(nanoseconds: 600_000_000_000)
                try? FileManager.default.removeItem(at: directory)
            }
            return .ok(["screens": screens, "count": screens.count, "focused": focused])
        } catch {
            return .error(500, error.localizedDescription)
        }
    }

    func nativeComputerUseWindow(for appName: String) -> KlickComputerUseWindowInfo? {
        guard let deps = dependencies else { return nil }
        let windows = deps.screenContextNativeComputerUseController.visibleWindows()
        if let matchingWindow = windows.first(where: {
            Self.applicationOwner($0.owner, matches: appName, normalizeAppName: deps.screenContextNormalizedApplicationName(from:))
        }) {
            return matchingWindow
        }
        if let focusedWindow = deps.screenContextNativeComputerUseController.refreshFocusedTarget(),
           Self.applicationOwner(focusedWindow.owner, matches: appName, normalizeAppName: deps.screenContextNormalizedApplicationName(from:)) {
            return focusedWindow
        }
        return nil
    }

    func waitForNativeComputerUseWindow(
        for appName: String,
        timeout: TimeInterval = 3.0,
        pollIntervalNanoseconds: UInt64 = 150_000_000
    ) async -> KlickComputerUseWindowInfo? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let targetWindow = nativeComputerUseWindow(for: appName) {
                return targetWindow
            }
            guard Date() < deadline else { break }
            try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        } while !Task.isCancelled
        return nativeComputerUseWindow(for: appName)
    }

    func launchApplication(named appName: String) -> Bool {
        if let appURL = Self.resolvedApplicationURL(named: appName) {
            Self.openApplication(at: appURL, appName: appName)
            return true
        }

        if let resolvedName = Self.fuzzyInstalledApplicationName(for: appName),
           let appURL = Self.resolvedApplicationURL(named: resolvedName) {
            Self.openApplication(at: appURL, appName: resolvedName)
            return true
        }

        return runOpenApplication(arguments: ["-a", appName])
    }

    static func resolvedApplicationURL(named appName: String) -> URL? {
        for bundleIdentifier in applicationBundleIdentifiers(for: appName) {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
                return appURL
            }
        }

        return standardApplicationURL(named: appName)
    }

    static func fuzzyInstalledApplicationName(for rawName: String) -> String? {
        let compactQuery = compactApplicationComparisonKey(rawName)
        guard compactQuery.count >= 4 else { return nil }

        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser.path
        let roots = [
            "/Applications",
            "/Applications/Utilities",
            "\(home)/Applications",
            "\(home)/Applications/Chrome Apps.localized",
            "/System/Applications",
            "/System/Applications/Utilities"
        ]

        var seenBundleNames = Set<String>()
        var bundleNames: [String] = []
        for root in roots {
            guard let children = try? fileManager.contentsOfDirectory(atPath: root) else { continue }
            for child in children where child.hasSuffix(".app") {
                let bundleName = String(child.dropLast(4))
                guard !bundleName.isEmpty, seenBundleNames.insert(bundleName).inserted else { continue }
                bundleNames.append(bundleName)
            }
        }

        let maxDistance = compactQuery.count <= 8 ? 1 : 2
        var bestBundleName: String?
        var bestDistance = Int.max
        var isTied = false

        for bundleName in bundleNames {
            let compactCandidate = compactApplicationComparisonKey(bundleName)
            guard !compactCandidate.isEmpty else { continue }

            if compactCandidate == compactQuery {
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "internal",
                    event: "native_cua.open_app.fuzzy_app_name",
                    fields: ["spoken": rawName, "resolved": bundleName]
                )
                return bundleName
            }

            if abs(compactQuery.count - compactCandidate.count) > maxDistance {
                continue
            }

            let distance = levenshteinDistance(compactQuery, compactCandidate)
            guard distance <= maxDistance else { continue }

            if distance < bestDistance {
                bestDistance = distance
                bestBundleName = bundleName
                isTied = false
            } else if distance == bestDistance {
                isTied = true
            }
        }

        guard let resolvedName = bestBundleName, !isTied else {
            return nil
        }

        KlickMessageLogStore.shared.append(
            lane: "computer-use",
            direction: "internal",
            event: "native_cua.open_app.fuzzy_app_name",
            fields: ["spoken": rawName, "resolved": resolvedName]
        )
        return resolvedName
    }

    static func compactApplicationComparisonKey(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
            .filter { character in
                !(character.isWhitespace || character == "-" || character == "_" || character == ".")
            }
    }

    static func levenshteinDistance(_ lhs: String, _ rhs: String) -> Int {
        let left = Array(lhs)
        let right = Array(rhs)
        if left.isEmpty { return right.count }
        if right.isEmpty { return left.count }

        var previousRow = Array(0...right.count)
        var currentRow = Array(repeating: 0, count: right.count + 1)

        for (i, leftChar) in left.enumerated() {
            currentRow[0] = i + 1
            for (j, rightChar) in right.enumerated() {
                let substitutionCost = leftChar == rightChar ? 0 : 1
                let deletion = previousRow[j + 1] + 1
                let insertion = currentRow[j] + 1
                let substitution = previousRow[j] + substitutionCost
                currentRow[j + 1] = min(deletion, insertion, substitution)
            }
            swap(&previousRow, &currentRow)
        }

        return previousRow[right.count]
    }

    static func openApplication(at appURL: URL, appName: String) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, error in
            if let error {
                KlickMessageLogStore.shared.append(
                    lane: "computer-use",
                    direction: "error",
                    event: "native_cua.open_app.activation_failed",
                    fields: [
                        "appName": appName,
                        "path": appURL.path,
                        "error": error.localizedDescription
                    ]
                )
            }
        }
    }

    func runOpenApplication(arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = arguments
        process.environment = CodexProcessManager.filteredBaseEnvironment()

        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            print("OpenClicky app open failed for arguments \(arguments): \(error)")
            return false
        }
    }

    static func applicationBundleIdentifiers(for appName: String) -> [String] {
        switch appName {
        case "Google Chrome":
            return ["com.google.Chrome"]
        case "Safari":
            return ["com.apple.Safari"]
        case "Xcode":
            return ["com.apple.dt.Xcode"]
        case "Terminal":
            return ["com.apple.Terminal"]
        case "Ghostty":
            return ["com.mitchellh.ghostty"]
        case "Finder":
            return ["com.apple.finder"]
        case "System Settings":
            return ["com.apple.SystemSettings", "com.apple.systempreferences"]
        case "Mail":
            return ["com.apple.mail"]
        case "Messages":
            return ["com.apple.MobileSMS"]
        case "Notes":
            return ["com.apple.Notes"]
        case "Reminders":
            return ["com.apple.reminders"]
        case "Calendar":
            return ["com.apple.iCal"]
        case "Slack":
            return ["com.tinyspeck.slackmacgap"]
        case "Spotify":
            return ["com.spotify.client"]
        case "GitHub Desktop":
            return ["com.github.GitHubClient"]
        default:
            return []
        }
    }

    static func canResolveApplicationWithoutShellOpen(named appName: String) -> Bool {
        resolvedApplicationURL(named: appName) != nil
    }

    static func activateRunningApplication(
        named appName: String,
        normalizeAppName: (String) -> String
    ) {
        for bundleIdentifier in applicationBundleIdentifiers(for: appName) {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first {
                app.activate(options: [.activateAllWindows])
                return
            }
        }
        if let app = NSWorkspace.shared.runningApplications.first(where: {
            if let name = $0.localizedName, applicationOwner(name, matches: appName, normalizeAppName: normalizeAppName) { return true }
            if let urlName = $0.bundleURL?.deletingPathExtension().lastPathComponent, applicationOwner(urlName, matches: appName, normalizeAppName: normalizeAppName) { return true }
            return false
        }) {
            app.activate(options: [.activateAllWindows])
        }
    }

    static func applicationOwner(
        _ owner: String,
        matches appName: String,
        normalizeAppName: (String) -> String
    ) -> Bool {
        let normalizedOwner = normalizeAppName(owner)
        if normalizedOwner == appName { return true }
        let foldedOwner = owner.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
        let foldedApp = appName.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
        return foldedOwner == foldedApp
    }

    static func standardApplicationURL(named appName: String) -> URL? {
        let applicationDirectories = [
            "/Applications",
            "/System/Applications",
            "\(NSHomeDirectory())/Applications"
        ]

        return applicationDirectories
            .map { URL(fileURLWithPath: $0).appendingPathComponent("\(appName).app", isDirectory: true) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func resolveAPIAgentFolderURL(named rawName: String) -> URL? {
        let fileManager = FileManager.default
        let expanded = (rawName as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: expanded, isDirectory: &isDirectory), isDirectory.boolValue {
                return URL(fileURLWithPath: expanded, isDirectory: true)
            }
            return nil
        }

        let germanFolderMap: [String: String] = [
            "schreibtisch": "Desktop",
            "dokumente": "Documents",
            "bilder": "Pictures",
            "musik": "Music",
            "filme": "Movies",
            "downloads": "Downloads"
        ]
        let mappedName = germanFolderMap[rawName.lowercased()] ?? rawName
        let homeURL = fileManager.homeDirectoryForCurrentUser

        if let children = try? fileManager.contentsOfDirectory(
            at: homeURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            if let match = children.first(where: { url in
                guard url.lastPathComponent.compare(mappedName, options: [.caseInsensitive]) == .orderedSame else {
                    return false
                }
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                return isDir
            }) {
                return match
            }
        }

        let directURL = homeURL.appendingPathComponent(mappedName, isDirectory: true)
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: directURL.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return directURL
        }
        return nil
    }

    private static var installedAppNamesCache: (names: [String], date: Date)?

    static func installedAppNameList() -> [String] {
        let now = Date()
        if let cache = installedAppNamesCache, now.timeIntervalSince(cache.date) < 60 {
            return cache.names
        }

        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser.path
        let roots = [
            "/Applications",
            "/Applications/Utilities",
            "\(home)/Applications",
            "\(home)/Applications/Chrome Apps.localized",
            "/System/Applications",
            "/System/Applications/Utilities"
        ]

        var seenLower = Set<String>()
        var names: [String] = []
        func addName(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let key = trimmed.lowercased()
            guard seenLower.insert(key).inserted else { return }
            names.append(trimmed)
        }

        for root in roots {
            guard let children = try? fileManager.contentsOfDirectory(atPath: root) else { continue }
            for child in children where child.hasSuffix(".app") {
                addName(String(child.dropLast(4)))
            }
        }

        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let localizedName = app.localizedName {
                addName(localizedName)
            }
        }

        names.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        installedAppNamesCache = (names: names, date: now)
        return names
    }

    static func matchingInstalledAppNames(for query: String, limit: Int = 8) -> [String] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty, limit > 0 else { return [] }

        let foldedQuery = trimmedQuery
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        let compactQuery = compactApplicationComparisonKey(trimmedQuery)
        guard !foldedQuery.isEmpty else { return [] }

        let allNames = installedAppNameList()
        var containsMatches: [(rank: Int, name: String)] = []
        var remaining: [String] = []

        for name in allNames {
            let foldedCandidate = name
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .lowercased()
            let compactCandidate = compactApplicationComparisonKey(name)

            if foldedCandidate == foldedQuery || (!compactQuery.isEmpty && compactCandidate == compactQuery) {
                containsMatches.append((0, name))
            } else if foldedCandidate.hasPrefix(foldedQuery) || (!compactQuery.isEmpty && compactCandidate.hasPrefix(compactQuery)) {
                containsMatches.append((1, name))
            } else if foldedCandidate.contains(foldedQuery) || (!compactQuery.isEmpty && compactCandidate.contains(compactQuery)) {
                containsMatches.append((2, name))
            } else {
                remaining.append(name)
            }
        }

        containsMatches.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        var results = containsMatches.map(\.name)
        if results.count < limit, compactQuery.count >= 2 {
            let maxDistance = compactQuery.count <= 4 ? 1 : (compactQuery.count <= 8 ? 2 : 3)
            var fuzzyMatches: [(distance: Int, name: String)] = []
            for name in remaining {
                let compactCandidate = compactApplicationComparisonKey(name)
                guard !compactCandidate.isEmpty else { continue }
                if abs(compactQuery.count - compactCandidate.count) > maxDistance { continue }
                let distance = levenshteinDistance(compactQuery, compactCandidate)
                if distance <= maxDistance {
                    fuzzyMatches.append((distance, name))
                }
            }
            fuzzyMatches.sort { lhs, rhs in
                if lhs.distance != rhs.distance { return lhs.distance < rhs.distance }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            results.append(contentsOf: fuzzyMatches.map(\.name))
        }

        return Array(results.prefix(limit))
    }
}
