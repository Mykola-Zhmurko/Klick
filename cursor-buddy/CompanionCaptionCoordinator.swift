//
//  CompanionCaptionCoordinator.swift
//  cursor-buddy
//
//  Extracted from CompanionManager.swift (Phase 4 structural refactoring).
//  Hosts cursor-following voice response caption visibility, updates, clearing,
//  auto-hide scheduling, and caption text formatting helpers.
//

import Foundation

@MainActor
protocol CompanionCaptionCoordinatorDependencies: AnyObject {
    var captionNotchCaptureWindowManager: KlickNotchCaptureWindowManager { get }
    var captionIsMainPanelHomeTabSelected: Bool { get }
    var captionHasVisibleSettingsWindow: Bool { get }
    var captionCursorOverlayState: CursorOverlayState { get }
    var captionResponseOverlayManager: CompanionResponseOverlayManager { get }
    var captionVoiceState: CompanionVoiceState { get }
    var captionShouldSpeakCurrentResponse: Bool { get }
    var captionExternalProxyClearTask: Task<Void, Never>? { get set }
    var captionLatestVoiceResponseCard: ClickyResponseCard? { get set }
    func captionShowCursorOverlayIfAvailable()
    func captionSpeakShortSystemResponse(_ text: String)
}

/// Hosts cursor-following voice response caption display, suppression, clear
/// scheduling, and playback test helpers extracted from `CompanionManager`.
@MainActor
final class CompanionCaptionCoordinator {
    private weak var dependencies: (any CompanionCaptionCoordinatorDependencies)?

    init(dependencies: any CompanionCaptionCoordinatorDependencies) {
        self.dependencies = dependencies
    }

    /// The cursor caption repeats the answer that is already readable in the
    /// chat workspace, so it stays hidden there. Settings keep it —
    /// users ask Klick how to use Settings without any chat surface on screen.
    var suppressesCursorResponseCaptionForVisibleChat: Bool {
        guard let dependencies else { return false }
        return dependencies.captionNotchCaptureWindowManager.isMainPanelWorkspaceVisible
            && dependencies.captionIsMainPanelHomeTabSelected
            && !dependencies.captionHasVisibleSettingsWindow
    }

    private var voiceResponseCaptionsEnabled: Bool {
        UserDefaults.standard.object(forKey: AppBundleConfiguration.userVoiceResponseCaptionsEnabledDefaultsKey) as? Bool ?? false
    }

    /// Clears the answer text beside the pointer as soon as the chat takes over the screen.
    func clearCursorResponseCaptionIfChatCoversIt(source: String) {
        guard let dependencies else { return }
        guard suppressesCursorResponseCaptionForVisibleChat else { return }
        guard dependencies.captionCursorOverlayState.externalPrimaryCaptionText != nil || dependencies.captionResponseOverlayManager.isVisible else { return }
        clearVoiceResponseCaptionAndInteractiveBubble()
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.response.cursor_caption_suppressed",
            fields: ["reason": "chat_visible", "source": source]
        )
    }

    func testVoiceResponseCaptionPlayback() {
        guard let dependencies else { return }
        let line = "This is Klick's caption playback test. The selected caption font should show beside the cursor."
        dependencies.captionLatestVoiceResponseCard = ClickyResponseCard(
            source: .voice,
            rawText: line,
            contextTitle: "Caption playback test"
        )
        dependencies.captionSpeakShortSystemResponse(line)
        updateVoiceResponseCaption(line, force: true, alwaysShow: true)
        scheduleVoiceResponseCaptionClear()
    }

    func updateVoiceResponseCaption(_ text: String, force: Bool = false, alwaysShow: Bool = false) {
        guard let dependencies else { return }
        let caption = Self.voiceResponseCaptionText(from: text)
        if !caption.isEmpty, suppressesCursorResponseCaptionForVisibleChat {
            if dependencies.captionCursorOverlayState.externalPrimaryCaptionText != nil || dependencies.captionResponseOverlayManager.isVisible {
                clearVoiceResponseCaptionAndInteractiveBubble()
            }
            if force {
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "internal",
                    event: "voice.response.cursor_caption_suppressed",
                    fields: ["reason": "chat_visible", "textLength": caption.count]
                )
            }
            return
        }

        // "Caption every spoken response" off: spoken replies stay caption-free.
        // Text replies keep their answer text beside the cursor.
        let captionsAllowed = voiceResponseCaptionsEnabled || alwaysShow
        guard captionsAllowed || (force && !dependencies.captionShouldSpeakCurrentResponse) else {
            if force {
                KlickMessageLogStore.shared.append(
                    lane: "voice",
                    direction: "internal",
                    event: "voice.response.cursor_caption_suppressed",
                    fields: [
                        "reason": "captions_off",
                        "voiceState": String(describing: dependencies.captionVoiceState)
                    ]
                )
            }
            return
        }
        guard !caption.isEmpty else { return }
        dependencies.captionExternalProxyClearTask?.cancel()
        dependencies.captionExternalProxyClearTask = nil
        dependencies.captionShowCursorOverlayIfAvailable()
        dependencies.captionCursorOverlayState.externalPrimaryCaptionText = caption
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.response.cursor_caption_set",
            fields: [
                "textLength": caption.count,
                "captionsEnabled": voiceResponseCaptionsEnabled,
                "voiceState": String(describing: dependencies.captionVoiceState)
            ]
        )
        dependencies.captionCursorOverlayState.externalPrimaryCaptionAccentHex = nil
    }

    /// Clears the cursor-following caption only.
    func clearVoiceResponseCaption() {
        guard let dependencies else { return }
        dependencies.captionExternalProxyClearTask?.cancel()
        dependencies.captionExternalProxyClearTask = nil
        dependencies.captionCursorOverlayState.externalPrimaryCaptionText = nil
        KlickMessageLogStore.shared.append(
            lane: "voice",
            direction: "internal",
            event: "voice.response.cursor_caption_cleared",
            fields: ["voiceState": String(describing: dependencies.captionVoiceState)]
        )
        dependencies.captionCursorOverlayState.externalPrimaryCaptionAccentHex = nil
    }

    /// Hard dismiss for interrupt/cancel paths — drops cursor caption and bubble.
    func clearVoiceResponseCaptionAndInteractiveBubble() {
        guard let dependencies else { return }
        clearVoiceResponseCaption()
        dependencies.captionResponseOverlayManager.hideOverlay()
    }

    func scheduleVoiceResponseCaptionClear(after delay: TimeInterval? = nil) {
        guard let dependencies else { return }
        let currentCaption = dependencies.captionCursorOverlayState.externalPrimaryCaptionText
        guard let currentCaption, !currentCaption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let resolvedDelay = delay ?? ResponseOverlayAutoHidePolicy.holdSeconds(forTextLength: currentCaption.count)
        dependencies.captionExternalProxyClearTask?.cancel()
        dependencies.captionExternalProxyClearTask = Task { @MainActor [weak self] in
            let nanoseconds = UInt64(max(0.1, resolvedDelay) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled,
                  let self,
                  self.dependencies?.captionCursorOverlayState.externalPrimaryCaptionText == currentCaption else { return }
            // Cursor caption only — keep the interactive bubble alive for its own hold.
            self.clearVoiceResponseCaption()
        }
    }

    static func voiceResponseCaptionText(from text: String) -> String {
        let parsed = CompanionManager.parsePointingCoordinates(from: text).spokenText
        let singleLine = parsed
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let maxCharacters = 260
        guard singleLine.count > maxCharacters else { return singleLine }

        let endIndex = singleLine.index(singleLine.startIndex, offsetBy: maxCharacters)
        let prefix = String(singleLine[..<endIndex])
        if let sentenceBreak = prefix.lastIndex(where: { ".!?".contains($0) }), sentenceBreak > prefix.startIndex {
            return String(prefix[...sentenceBreak]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let lastSpace = prefix.lastIndex(of: " "), lastSpace > prefix.startIndex {
            return String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return prefix.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
