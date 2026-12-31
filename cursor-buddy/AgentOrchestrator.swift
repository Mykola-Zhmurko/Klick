//
//  AgentOrchestrator.swift
//  cursor-buddy
//
//  Extracted from CompanionManager.swift (Phase 2 structural refactoring).
//  Hosts background-agent session lifecycle, observation, persistence,
//  barge-in/cancellation, follow-up routing, selection, voice-agent launch,
//  dock state updates, completion announcements, and UI prompt submission.
//

import AppKit
import Combine
import Foundation
@preconcurrency import OCBrowser
import OCCore
import OCUI

struct KlickAgentSelectionRequest {
    let agentName: String
    let followUpText: String?
    let instruction: String
}


@MainActor
protocol AgentOrchestratorDependencies: AnyObject {
    var agentOrchestratorCodexSessions: [CodexAgentSession] { get set }
    var agentOrchestratorActiveSessionID: UUID { get set }
    var agentOrchestratorCurrentSession: CodexAgentSession { get }
    var agentOrchestratorArchivedSessionIDs: Set<UUID> { get set }
    var agentOrchestratorDockItems: [ClickyAgentDockItem] { get set }
    var agentOrchestratorClaudeAgentSDKAPI: ClaudeAgentSDKAPI? { get }
    var agentOrchestratorCursorOverlayState: CursorOverlayState { get }
    var agentOrchestratorVoiceState: CompanionVoiceState { get set }
    var agentOrchestratorLatestVoiceResponseCard: ClickyResponseCard? { get set }
    var agentOrchestratorActiveRequestTiming: KlickRequestTiming? { get set }
    var agentOrchestratorCurrentResponseTask: Task<Void, Never>? { get set }
    var agentOrchestratorCurrentResponseTaskToken: UUID? { get set }
    var agentOrchestratorIsAdvancedModeEnabled: Bool { get }
    var agentOrchestratorIsAnyTTSPlaying: Bool { get }
    var agentOrchestratorIsOpenAIRealtimeSpeechPlaying: Bool { get }
    var agentOrchestratorIsDeepgramVoiceAgentPlaying: Bool { get }
    var agentOrchestratorIsVoiceTTSClientPlaying: Bool { get }
    var agentOrchestratorIsDictationInProgress: Bool { get }
    var agentOrchestratorIsRealtimeBidirectionalVoiceCaptureActive: Bool { get }
    var agentOrchestratorPendingAgentOfferInstruction: String? { get set }
    var agentOrchestratorPendingAgentOfferAt: Date? { get set }
    var agentOrchestratorLastVoiceUserTranscript: String? { get }
    var agentOrchestratorLastVoiceUserTranscriptAt: Date? { get }
    var agentOrchestratorPreviousVoiceUserTranscript: String? { get }
    var agentOrchestratorPreviousVoiceUserTranscriptAt: Date? { get }
    var agentOrchestratorPendingCircleSelectStroke: CircleSelectSealedStroke? { get }
    var agentOrchestratorHandoffQueue: [HandoffQueuedRegionScreenshot] { get }

    func agentOrchestratorNotifyObjectWillChange()
    func agentOrchestratorCancelActiveAPIAgentLoop()
    func agentOrchestratorRefreshNotchLiveActivity()
    func agentOrchestratorScheduleWidgetSnapshotPublish()
    func agentOrchestratorRefreshAgentDockFollowBehavior()
    func agentOrchestratorShowMainInterfacePanel(focusedAgentSessionID: UUID?)
    func agentOrchestratorShowDockWindow(onScreen: NSScreen?)
    func agentOrchestratorHideDockWindow()
    func agentOrchestratorShowCodexHUD()
    func agentOrchestratorAgentDockTargetScreen() -> NSScreen?
    func agentOrchestratorClearAgentDockCaption(for itemID: UUID)
    func agentOrchestratorAnimateAgentSpawnProxyFromCursorToDock(accentTheme: ClickyAccentTheme, dockItemID: UUID?)
    func agentOrchestratorClearDetectedElementLocation()
    func agentOrchestratorEnsureCursorOverlayVisibleForAgentTask()
    func agentOrchestratorOpenDocument(_ url: URL)
    func agentOrchestratorPrepareForVoiceFollowUp()
    func agentOrchestratorShowNotchTextInput(submitText: @escaping (String) -> Void)
    func agentOrchestratorInterruptCurrentVoiceResponse()
    func agentOrchestratorSpeakShortSystemResponse(_ text: String, interruptExisting: Bool)
    func agentOrchestratorSpeakTextWithActiveTTS(_ text: String, onPlaybackStarted: (() -> Void)?) async throws
    func agentOrchestratorSpeakResponseFailureFallback(_ error: Error)
    func agentOrchestratorClearCurrentResponseTask(ifMatches token: UUID)
    func agentOrchestratorScheduleTransientHideIfNeeded()
    func agentOrchestratorRememberVoiceExchange(userTranscript: String, assistantResponse: String, reason: String)
    func agentOrchestratorRememberSilentAgentHandoff(userTranscript: String, instruction: String, reason: String)
    func agentOrchestratorBeginRequestTiming(source: String, text: String) -> KlickRequestTiming
    func agentOrchestratorMarkRequestExecutionStarted(
        route: String,
        timing: KlickRequestTiming?,
        extra: [String: Any]
    ) -> Date
    func agentOrchestratorMarkRequestStageCompleted(
        route: String,
        stage: String,
        stageStartedAt: Date,
        timing: KlickRequestTiming?,
        status: String,
        extra: [String: Any]
    )
    func agentOrchestratorMarkRequestCompleted(
        route: String,
        executionStartedAt: Date?,
        timing: KlickRequestTiming?,
        status: String,
        extra: [String: Any]
    )
    func agentOrchestratorHandleDirectComputerUseRequest(from transcript: String, source: String) -> Bool
    func agentOrchestratorConsumePendingCircleSelectHandoff(instruction: String) async -> HandoffQueuedRegionScreenshot?
    func agentOrchestratorQueueHandoffRegion(selection: HandoffRegionSelection, imageData: Data)
    func agentOrchestratorPrepareAgentScreenContextForNextTurn(
        minimumPasteboardChangeCount: Int,
        forceClipboardSelection: Bool
    ) async -> CodexAgentScreenContext?

    // Read-only bridges to untouched private parsers in CompanionManager.swift
    func agentOrchestratorClickyAgentInstruction(from transcript: String) -> String?
    func agentOrchestratorIsReferentialAgentInstruction(_ instruction: String) -> Bool
    func agentOrchestratorIsAgentTaskPlaceholderInstruction(_ instruction: String) -> Bool
    func agentOrchestratorIsProbablyIncompleteAgentVoiceFollowUp(_ transcript: String) -> Bool
    func agentOrchestratorShouldStartNewAgentInsteadOfPendingFollowUp(_ transcript: String) -> Bool
    func agentOrchestratorIsExplicitNewTaskRequest(_ transcript: String) -> Bool
    func agentOrchestratorIsLikelyAgentFollowUpPhrasing(_ transcript: String) -> Bool
    func agentOrchestratorAgentSelectionRequest(from transcript: String) -> KlickAgentSelectionRequest?
    func agentOrchestratorNormalizedAgentLookupText(_ value: String) -> String
    func agentOrchestratorIsSteerableAgentStatus(_ status: CodexAgentSessionStatus) -> Bool
    func agentOrchestratorIsAffirmativeConfirmation(_ transcript: String) -> Bool
    func agentOrchestratorIsAgentStatusQuestion(_ transcript: String) -> Bool
    func agentOrchestratorSpokenCount(_ count: Int, singular: String, plural: String) -> String
    func agentOrchestratorParallelAgentInstructions(from instruction: String) -> [String]
    func agentOrchestratorIsRawTransportDiagnosticEvent(_ transcript: String) -> Bool
    func agentOrchestratorLogEvidenceAnalysisInstruction(from transcript: String) -> String?
    func agentOrchestratorVoiceArchiveSnippet(_ text: String, limit: Int) -> String
}

/// Orchestrates background-agent session lifecycle, cancellation, follow-up
/// routing, launch, dock presentation, completion narration, and prompt
/// submission extracted from `CompanionManager`.
@MainActor
final class AgentOrchestrator {
    private weak var dependencies: (any AgentOrchestratorDependencies)?

    private var pendingAgentVoiceFollowUpSessionID: UUID?
    private var pendingAgentVoiceFollowUpCreatedAt: Date?
    private var pendingAgentVoiceFollowUpSource: String?
    static let pendingAgentVoiceFollowUpTTL: TimeInterval = 90
    static let pendingAgentOfferTTL: TimeInterval = 90

    private var lastVoiceAgentStartFingerprint: String?
    private var lastVoiceAgentStartAt: Date?
    private var lastVoiceAgentStartSessionID: UUID?
    var suppressNextVoiceAgentStartAcknowledgement = false
    static let voiceAgentStartDuplicateTTL: TimeInterval = 8

    private var lastAgentContextSessionID: UUID?
    private var announcedAgentFileURLs: Set<String> = []
    private var pendingSystemAnnouncementTask: Task<Void, Never>?
    private var pendingSystemAnnouncementSessionID: UUID?
    private var speakingSystemAnnouncementSessionID: UUID?
    private var silencedAgentSpeechSessionIDs: Set<UUID> = []
    private var lastAgentProgressNarrationAt: Date?
    private var lastAgentProgressNarrationSignatures: [UUID: String] = [:]
    static let agentProgressVoiceUpdatesDefaultsKey = "agentProgressVoiceUpdatesEnabled"
    private var agentRequestTimingsBySessionID: [UUID: KlickRequestTiming] = [:]
    private var agentExecutionStartDatesBySessionID: [UUID: Date] = [:]
    private var lastNarratedAgentOutcomeBySessionID: [UUID: String] = [:]

    private var agentTaskBubbleClearTask: Task<Void, Never>?
    private var agentStatusCancellables: [UUID: AnyCancellable] = [:]
    private var agentActivityCancellables: [UUID: AnyCancellable] = [:]
    private var agentLoopActivityCancellables: [UUID: AnyCancellable] = [:]
    private var agentProgressStageCancellables: [UUID: AnyCancellable] = [:]
    private var agentTitleCancellables: [UUID: AnyCancellable] = [:]
    private var pendingAgentActivityRefreshTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingRelaunchableSnapshotPersistTask: Task<Void, Never>?
    private var pendingAgentDockItemRemovalTasks: [UUID: DispatchWorkItem] = [:]
    private let cancelledDockItemHoldDuration: TimeInterval = 0.45

    init(dependencies: any AgentOrchestratorDependencies) {
        self.dependencies = dependencies
    }

    func stopAllTimersAndCancellables() {
        agentTaskBubbleClearTask?.cancel()
        agentTaskBubbleClearTask = nil
        pendingAgentActivityRefreshTasks.values.forEach { $0.cancel() }
        pendingAgentActivityRefreshTasks.removeAll()
        pendingRelaunchableSnapshotPersistTask?.cancel()
        pendingRelaunchableSnapshotPersistTask = nil
        pendingAgentDockItemRemovalTasks.values.forEach { $0.cancel() }
        pendingAgentDockItemRemovalTasks.removeAll()
        agentStatusCancellables.removeAll()
        agentActivityCancellables.removeAll()
        agentLoopActivityCancellables.removeAll()
        agentProgressStageCancellables.removeAll()
        agentTitleCancellables.removeAll()
    }

    private func speakShortSystemResponse(_ text: String, interruptExisting: Bool = true) {
        dependencies?.agentOrchestratorSpeakShortSystemResponse(text, interruptExisting: interruptExisting)
    }

    private func markRequestExecutionStarted(
        route: String,
        timing: KlickRequestTiming? = nil,
        extra: [String: Any] = [:]
    ) -> Date {
        guard let deps = dependencies else { return Date() }
        return deps.agentOrchestratorMarkRequestExecutionStarted(route: route, timing: timing, extra: extra)
    }

    private func markRequestStageCompleted(
        route: String,
        stage: String,
        stageStartedAt: Date,
        timing: KlickRequestTiming? = nil,
        status: String = "success",
        extra: [String: Any] = [:]
    ) {
        dependencies?.agentOrchestratorMarkRequestStageCompleted(
            route: route,
            stage: stage,
            stageStartedAt: stageStartedAt,
            timing: timing,
            status: status,
            extra: extra
        )
    }

    private func markRequestCompleted(
        route: String,
        executionStartedAt: Date? = nil,
        timing: KlickRequestTiming? = nil,
        status: String = "success",
        extra: [String: Any] = [:]
    ) {
        dependencies?.agentOrchestratorMarkRequestCompleted(
            route: route,
            executionStartedAt: executionStartedAt,
            timing: timing,
            status: status,
            extra: extra
        )
    }

    // MARK: - Cluster A: Session Restoration, Observation, Creation, Persistence, Archive & Close

    static func restoredArchivedSessions(from archivedSessionIDs: Set<UUID>) -> [CodexAgentSession] {
        ChatWorkspaceArchiveStore.loadSnapshots().compactMap { snapshot in
            guard archivedSessionIDs.contains(snapshot.id) else { return nil }
            let accentTheme = ClickyAccentTheme(rawValue: snapshot.accentThemeRawValue) ?? .blue
            let session = CodexAgentSession(id: snapshot.id, title: snapshot.title, accentTheme: accentTheme)
            session.restoreArchivedState(
                entries: snapshot.entries,
                activeThreadID: snapshot.activeThreadID,
                lastSubmittedPrompt: snapshot.lastSubmittedPrompt
            )
            session.restoreUserRenamedTitle(snapshot.wasRenamedByUser ?? false)
            return session
        }
    }

    static func restoredRelaunchSessions(archivedSessionIDs: Set<UUID>) -> [CodexAgentSession] {
        ChatWorkspaceArchiveStore.loadRelaunchableSnapshots().compactMap { snapshot in
            guard !archivedSessionIDs.contains(snapshot.id) else { return nil }
            let accentTheme = ClickyAccentTheme(rawValue: snapshot.accentThemeRawValue) ?? .blue
            let session = CodexAgentSession(id: snapshot.id, title: snapshot.title, accentTheme: accentTheme)
            session.restoreArchivedState(
                entries: snapshot.entries,
                activeThreadID: snapshot.activeThreadID,
                lastSubmittedPrompt: snapshot.lastSubmittedPrompt
            )
            session.restoreUserRenamedTitle(snapshot.wasRenamedByUser ?? false)
            if snapshot.wasRelaunchResumeCandidate == true {
                session.appendInterruptedTaskNoticeAfterRelaunch()
            }
            return session
        }
    }

    func bindAgentSessionObservation() {
        guard let deps = dependencies else { return }
        deps.agentOrchestratorCodexSessions.forEach { observeCodexAgentSession($0) }
    }

    func observeCodexAgentSession(_ session: CodexAgentSession) {
        guard let deps = dependencies else { return }
        guard agentStatusCancellables[session.id] == nil else { return }

        session.onOpenableFileFound = { [weak self, weak session] fileURL in
            guard let self, let session else { return }
            self.handleAgentFoundOpenableFile(fileURL, session: session)
        }

        agentStatusCancellables[session.id] = session.$status
            .receive(on: DispatchQueue.main)
            .sink { [weak self, sessionID = session.id] status in
                guard let self else { return }
                if status != .stopped {
                    self.cancelPendingAgentDockItemRemoval(for: sessionID)
                }
                self.updateAgentDockItem(for: sessionID, status: status)
                self.refreshNotchAgentLiveActivity()
                deps.agentOrchestratorScheduleWidgetSnapshotPublish()
                self.scheduleRelaunchableAgentSessionsPersist()
                self.updateAgentProgressNarration()
            }

        agentActivityCancellables[session.id] = session.$entries
            .receive(on: DispatchQueue.main)
            .sink { [weak self, sessionID = session.id] _ in
                self?.scheduleAgentActivityRefresh(for: sessionID)
                self?.scheduleRelaunchableAgentSessionsPersist()
            }

        agentLoopActivityCancellables[session.id] = session.$activityStatusLines
            .receive(on: DispatchQueue.main)
            .sink { [weak self, sessionID = session.id] _ in
                self?.scheduleAgentActivityRefresh(for: sessionID)
            }

        agentProgressStageCancellables[session.id] = session.$progressStage
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshNotchAgentLiveActivity()
                self?.scheduleRelaunchableAgentSessionsPersist()
            }

        agentTitleCancellables[session.id] = session.$title
            .receive(on: DispatchQueue.main)
            .sink { [weak self, sessionID = session.id] title in
                self?.updateAgentDockTitle(for: sessionID, title: title)
                self?.refreshNotchAgentLiveActivity()
                self?.scheduleRelaunchableAgentSessionsPersist()
            }
    }

    private func refreshNotchAgentLiveActivity() {
        guard let deps = dependencies else { return }
        deps.agentOrchestratorRefreshNotchLiveActivity()
    }

    func persistRelaunchableAgentSessions() {
        guard let deps = dependencies else { return }
        pendingRelaunchableSnapshotPersistTask?.cancel()
        pendingRelaunchableSnapshotPersistTask = nil
        ChatWorkspaceArchiveStore.saveRelaunchableSnapshots(
            for: deps.agentOrchestratorCodexSessions,
            archivedSessionIDs: deps.agentOrchestratorArchivedSessionIDs
        )
    }

    func scheduleRelaunchableAgentSessionsPersist() {
        pendingRelaunchableSnapshotPersistTask?.cancel()
        pendingRelaunchableSnapshotPersistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.persistRelaunchableAgentSessions()
            }
        }
    }

    private func updateAgentDockTitle(for sessionID: UUID, title: String) {
        guard let deps = dependencies else { return }
        guard let itemIndex = deps.agentOrchestratorDockItems.lastIndex(where: { $0.sessionID == sessionID }) else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, deps.agentOrchestratorDockItems[itemIndex].title != trimmedTitle else { return }
        deps.agentOrchestratorDockItems[itemIndex].title = trimmedTitle
        deps.agentOrchestratorScheduleWidgetSnapshotPublish()
    }

    private func scheduleAgentActivityRefresh(for sessionID: UUID) {
        guard pendingAgentActivityRefreshTasks[sessionID] == nil else { return }

        // Short debounce so streaming assistant deltas feel real-time in the
        // dock caption. The old 450ms interval batched too aggressively and
        // produced visibly "stalled" updates while tokens were arriving.
        pendingAgentActivityRefreshTasks[sessionID] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            await MainActor.run {
                guard let self, let deps = self.dependencies else { return }
                self.pendingAgentActivityRefreshTasks[sessionID] = nil
                guard let session = deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID }) else { return }
                self.updateAgentDockItem(for: sessionID, status: session.status)
                self.refreshNotchAgentLiveActivity()
                deps.agentOrchestratorScheduleWidgetSnapshotPublish()
                self.updateAgentProgressNarration()
            }
        }
    }

    @discardableResult
    func createAndSelectNewCodexAgentSession(title: String? = nil, accentTheme: ClickyAccentTheme? = nil) -> CodexAgentSession {
        guard let deps = dependencies else { preconditionFailure("AgentOrchestrator dependencies released") }
        let resolvedAccentTheme = accentTheme ?? Self.nextAgentDockAccentTheme(existingCount: deps.agentOrchestratorCodexSessions.count)
        // Inject the persistent Claude Agent SDK bridge so title generation
        // follows the money rule (SDK first, direct REST fallback). See
        // CodexAgentSession.fastFriendlyTitle.
        let session = CodexAgentSession(
            title: title ?? "Ask Agent",
            accentTheme: resolvedAccentTheme,
            claudeAgentSDKAPI: deps.agentOrchestratorClaudeAgentSDKAPI
        )
        deps.agentOrchestratorCodexSessions.append(session)
        observeCodexAgentSession(session)
        deps.agentOrchestratorActiveSessionID = session.id
        KlickMessageLogStore.shared.append(lane: "agent", direction: "incoming", event: "openclicky.agent_session.created", fields: ["sessionID": session.id.uuidString])
        lastAgentContextSessionID = session.id
        deps.agentOrchestratorScheduleWidgetSnapshotPublish()
        scheduleRelaunchableAgentSessionsPersist()
        return session
    }

    private func resolvedNewAgentTaskPrompt(from prompt: String) -> String {
        guard let deps = dependencies else { return "" }
        let explicitInstruction = CompanionManager.agentTaskCreationInstruction(from: prompt)
            ?? CompanionManager.permissiveAgentInstruction(from: prompt)
            ?? deps.agentOrchestratorClickyAgentInstruction(from: prompt)
        guard let explicitInstruction else { return prompt }

        var instruction = SpokenText.normalizedAgentTaskInstruction(from: explicitInstruction)
        if deps.agentOrchestratorIsReferentialAgentInstruction(instruction),
           let resolvedInstruction = referentialAgentInstructionContext(excluding: prompt) {
            instruction = resolvedInstruction
        }

        instruction = SpokenText.cleanedAgentTaskInstruction(instruction)
        guard !instruction.isEmpty,
              !deps.agentOrchestratorIsAgentTaskPlaceholderInstruction(instruction) else {
            return prompt
        }
        return instruction
    }

    /// Creates a brand-new agent session, stages it into the same dock/menu
    /// surfaces as a normal agent task, then submits the initial prompt.
    @discardableResult
    func createAndLaunchCodexAgentSession(
        title: String? = nil,
        prompt: String,
        accentTheme: ClickyAccentTheme? = nil,
        includeScreenContext: Bool = true,
        restrictedExecutionPolicy: Bool = false
    ) -> CodexAgentSession {
        let session = createAndSelectNewCodexAgentSession(title: title, accentTheme: accentTheme)
        if restrictedExecutionPolicy {
            session.configureRestrictedExecutionPolicy()
        }
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else { return session }
        guard KlickHarnessAccess.hasAgentExecutionBackend else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.createAndLaunchCodexAgentSession"]
            )
            return session
        }
        stageDashboardAgentSubmission(prompt: trimmedPrompt, session: session)
        let effectiveIncludeScreenContext = includeScreenContext && !restrictedExecutionPolicy
        submitAgentPrompt(trimmedPrompt, to: session, includeScreenContext: effectiveIncludeScreenContext)
        return session
    }

    private func handleAgentFoundOpenableFile(_ fileURL: URL, session: CodexAgentSession) {
        guard let deps = dependencies else { return }
        guard let resolvedURL = CompanionManager.validatedOpenableDocumentURL(from: fileURL) else {
            return
        }
        let eventKey = "\(session.id.uuidString)|\(resolvedURL.path)"
        guard !announcedAgentFileURLs.contains(eventKey) else { return }

        announcedAgentFileURLs.insert(eventKey)
        guard CompanionManager.confirmOpeningAgentFile(
            resolvedURL: resolvedURL,
            agentName: session.spokenAgentSentenceName
        ) else {
            return
        }
        deps.agentOrchestratorOpenDocument(resolvedURL)
        speakShortSystemResponse("\(session.spokenAgentSentenceName) says it found \(Self.spokenFileName(for: resolvedURL)), showing it now.")
    }

    private static func spokenFileName(for fileURL: URL) -> String {
        let name = fileURL.deletingPathExtension().lastPathComponent
        let cleanedName = name
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        return cleanedName.isEmpty ? "the file" : cleanedName
    }

    func selectCodexAgentSession(_ sessionID: UUID) {
        guard let deps = dependencies else { return }
        guard deps.agentOrchestratorCodexSessions.contains(where: { $0.id == sessionID }) else { return }
        deps.agentOrchestratorActiveSessionID = sessionID
        lastAgentContextSessionID = sessionID
    }

    /// Mark a session as archived. Keeps the session alive so its transcript and state
    /// are preserved; the sidebar groups archived sessions under a separate header.
    func archiveSession(_ sessionID: UUID, allowIncomplete: Bool = false) {
        guard let deps = dependencies else { return }
        guard let session = deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID }) else { return }
        let isActivelyRunning: Bool = {
            switch session.status {
            case .starting, .running:
                return true
            case .stopped, .ready, .failed:
                return false
            }
        }()
        guard !isActivelyRunning, !session.isTurnActiveForChatQueue else {
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "incoming",
                event: "openclicky.agent_task.archive_blocked_running",
                fields: [
                    "sessionID": sessionID.uuidString,
                    "title": session.title
                ]
            )
            return
        }
        guard allowIncomplete || session.isFinishedForArchive else {
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "incoming",
                event: "openclicky.agent_task.archive_blocked_incomplete",
                fields: [
                    "sessionID": sessionID.uuidString,
                    "title": session.title,
                    "progressStage": session.progressStage.label
                ]
            )
            return
        }
        var updatedArchivedSessionIDs = deps.agentOrchestratorArchivedSessionIDs
        updatedArchivedSessionIDs.insert(sessionID)
        deps.agentOrchestratorArchivedSessionIDs = updatedArchivedSessionIDs
        ChatWorkspaceArchiveStore.save(deps.agentOrchestratorArchivedSessionIDs)
        ChatWorkspaceArchiveStore.saveSnapshot(for: session)
        ChatWorkspaceArchiveStore.removeRelaunchableSnapshot(for: sessionID)
        cancelPendingAgentDockItemRemoval(for: sessionID)
        silenceAgentSpeech(for: sessionID, reason: "agent_session_archived")
        deps.agentOrchestratorDockItems.removeAll { $0.sessionID == sessionID }
        if deps.agentOrchestratorDockItems.isEmpty {
            deps.agentOrchestratorHideDockWindow()
        }
        deps.agentOrchestratorRefreshAgentDockFollowBehavior()
        refreshNotchAgentLiveActivity()
        if deps.agentOrchestratorActiveSessionID == sessionID {
            if let next = deps.agentOrchestratorCodexSessions.first(where: { !deps.agentOrchestratorArchivedSessionIDs.contains($0.id) }) {
                selectCodexAgentSession(next.id)
            } else {
                _ = createAndSelectNewCodexAgentSession()
            }
        }
        deps.agentOrchestratorScheduleWidgetSnapshotPublish()
    }

    /// Restore a previously archived session.
    func unarchiveSession(_ sessionID: UUID) {
        guard let deps = dependencies else { return }
        guard deps.agentOrchestratorArchivedSessionIDs.contains(sessionID) else { return }
        var updatedArchivedSessionIDs = deps.agentOrchestratorArchivedSessionIDs
        updatedArchivedSessionIDs.remove(sessionID)
        deps.agentOrchestratorArchivedSessionIDs = updatedArchivedSessionIDs
        ChatWorkspaceArchiveStore.save(deps.agentOrchestratorArchivedSessionIDs)
        ChatWorkspaceArchiveStore.removeSnapshot(for: sessionID)
        persistRelaunchableAgentSessions()
        deps.agentOrchestratorScheduleWidgetSnapshotPublish()
    }

    func renameSession(_ sessionID: UUID, to newTitle: String) {
        guard let deps = dependencies else { return }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let session = deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID }) else {
            return
        }
        deps.agentOrchestratorNotifyObjectWillChange()
        session.rename(to: trimmed)
        if deps.agentOrchestratorArchivedSessionIDs.contains(sessionID) {
            ChatWorkspaceArchiveStore.saveSnapshot(for: session)
        } else {
            scheduleRelaunchableAgentSessionsPersist()
        }
    }

    func deleteSession(_ sessionID: UUID) {
        closeCodexAgentSession(sessionID)
    }

    /// Launch a new chat session pre-configured as a specialist OpenClicky
    /// agent. The agent's soul/instructions/memory are layered into the
    /// session's system prompt via `prependedSystemContext`.
    @discardableResult
    func createAndSelectNewCodexAgentSession(asAgent agent: KlickAgentDefinition) -> CodexAgentSession {
        let session = createAndSelectNewCodexAgentSession(title: agent.metadata.displayName)
        session.prependedSystemContext = agent.renderedSystemContext()
        session.specialistAgentSlug = agent.slug
        return session
    }

    func closeCodexAgentSession(_ sessionID: UUID) {
        guard let deps = dependencies else { return }
        guard let closingIndex = deps.agentOrchestratorCodexSessions.firstIndex(where: { $0.id == sessionID }) else { return }

        let closingSession = deps.agentOrchestratorCodexSessions[closingIndex]
        closingSession.stop(reason: "chat_session_closed")
        closingSession.onOpenableFileFound = nil

        cancelPendingAgentDockItemRemoval(for: sessionID)
        pendingAgentActivityRefreshTasks[sessionID]?.cancel()
        pendingAgentActivityRefreshTasks.removeValue(forKey: sessionID)
        pendingAgentDockItemRemovalTasks.removeValue(forKey: sessionID)
        agentStatusCancellables.removeValue(forKey: sessionID)
        agentActivityCancellables.removeValue(forKey: sessionID)
        agentLoopActivityCancellables.removeValue(forKey: sessionID)
        agentProgressStageCancellables.removeValue(forKey: sessionID)
        agentTitleCancellables.removeValue(forKey: sessionID)
        agentRequestTimingsBySessionID.removeValue(forKey: sessionID)
        agentExecutionStartDatesBySessionID.removeValue(forKey: sessionID)
        lastNarratedAgentOutcomeBySessionID.removeValue(forKey: sessionID)

        var updatedArchivedSessionIDs = deps.agentOrchestratorArchivedSessionIDs
        updatedArchivedSessionIDs.remove(sessionID)
        deps.agentOrchestratorArchivedSessionIDs = updatedArchivedSessionIDs
        ChatWorkspaceArchiveStore.save(deps.agentOrchestratorArchivedSessionIDs)
        ChatWorkspaceArchiveStore.removeSnapshot(for: sessionID)
        ChatWorkspaceArchiveStore.removeRelaunchableSnapshot(for: sessionID)

        deps.agentOrchestratorCodexSessions.remove(at: closingIndex)
        deps.agentOrchestratorDockItems.removeAll { $0.sessionID == sessionID }

        if pendingAgentVoiceFollowUpSessionID == sessionID {
            pendingAgentVoiceFollowUpSessionID = nil
            pendingAgentVoiceFollowUpCreatedAt = nil
            pendingAgentVoiceFollowUpSource = nil
        }
        if lastAgentContextSessionID == sessionID {
            lastAgentContextSessionID = nil
        }

        if deps.agentOrchestratorCodexSessions.isEmpty {
            _ = createAndSelectNewCodexAgentSession()
        } else if deps.agentOrchestratorActiveSessionID == sessionID {
            let fallbackIndex = min(closingIndex, deps.agentOrchestratorCodexSessions.count - 1)
            selectCodexAgentSession(deps.agentOrchestratorCodexSessions[fallbackIndex].id)
        }

        if deps.agentOrchestratorDockItems.isEmpty {
            deps.agentOrchestratorHideDockWindow()
        }

        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_session.closed",
            fields: [
                "sessionID": sessionID.uuidString,
                "title": closingSession.title
            ]
        )
        refreshNotchAgentLiveActivity()
        deps.agentOrchestratorScheduleWidgetSnapshotPublish()
        persistRelaunchableAgentSessions()
    }

    // MARK: - Cluster B: Barge-In, Cancellation, Status & Progress Narration

    var runningAgentSessionsForBargeIn: [CodexAgentSession] {
        guard let deps = dependencies else { return [] }
        let dockSessionIDs = Set(deps.agentOrchestratorDockItems.compactMap(\.sessionID))
        return deps.agentOrchestratorCodexSessions.filter { session in
            switch session.status {
            case .starting, .running:
                return true
            default:
                guard deps.agentOrchestratorIsSteerableAgentStatus(session.status) else { return false }
                return session.hasVisibleActivity || dockSessionIDs.contains(session.id)
            }
        }
    }

    var hasRunningAgentTasksForBargeIn: Bool {
        !runningAgentSessionsForBargeIn.isEmpty
    }

    @discardableResult
    func cancelRunningAgentTasksSilentlyForBargeIn(source: String) -> Int {
        let sessionsToCancel = runningAgentSessionsForBargeIn
        guard !sessionsToCancel.isEmpty else { return 0 }

        for session in sessionsToCancel {
            cancelAgentTask(sessionID: session.id, removeDockItems: true, reason: "agent.cancel")
        }

        pendingAgentVoiceFollowUpSessionID = nil
        pendingAgentVoiceFollowUpCreatedAt = nil
        pendingAgentVoiceFollowUpSource = nil

        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_tasks.cancelled_for_barge_in",
            fields: [
                "source": source,
                "count": sessionsToCancel.count
            ]
        )
        return sessionsToCancel.count
    }

    func handleAgentCancellationRequestIfNeeded(from transcript: String) -> Bool {
        guard let deps = dependencies else { return false }
        let trimmedTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTranscript.isEmpty else { return false }

        if CompanionManager.isCancelAllAgentTasksRequest(trimmedTranscript) {
            cancelAllAgentTasks()
            deps.agentOrchestratorCancelActiveAPIAgentLoop()
            return true
        }

        if CompanionManager.isCancelCurrentAgentTaskRequest(trimmedTranscript) {
            cancelCurrentAgentTask()
            deps.agentOrchestratorCancelActiveAPIAgentLoop()
            return true
        }

        return false
    }

    private func cancelAllAgentTasks(reason: String = "agent.cancel_all") {
        guard let deps = dependencies else { return }
        let timing = deps.agentOrchestratorActiveRequestTiming
        let executionStartedAt = markRequestExecutionStarted(
            route: "agent.cancel_all",
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.stop",
                "controller": "CodexAgentSession"
            ]
        )
        let sessionIDsToCancel = Set(deps.agentOrchestratorDockItems.compactMap(\.sessionID))
        var cancelledCount = 0

        for session in deps.agentOrchestratorCodexSessions {
            guard sessionIDsToCancel.contains(session.id) || deps.agentOrchestratorIsSteerableAgentStatus(session.status) else {
                continue
            }
            cancelAgentTask(sessionID: session.id, removeDockItems: true, reason: reason)
            cancelledCount += 1
        }

        pendingAgentVoiceFollowUpSessionID = nil
        pendingAgentVoiceFollowUpCreatedAt = nil
        pendingAgentVoiceFollowUpSource = nil
        lastAgentContextSessionID = nil

        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_tasks.cancelled_all",
            fields: [
                "count": cancelledCount
            ]
        )
        markRequestCompleted(
            route: "agent.cancel_all",
            executionStartedAt: executionStartedAt,
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.stop",
                "controller": "CodexAgentSession",
                "cancelledCount": cancelledCount
            ]
        )

        let response: String
        if cancelledCount == 0 {
            response = "there aren't any active agent tasks to cancel."
        } else if cancelledCount == 1 {
            response = "cancelled the agent task."
        } else {
            response = "cancelled all agent tasks."
        }
        deps.agentOrchestratorLatestVoiceResponseCard = ClickyResponseCard(
            source: .voice,
            rawText: response,
            contextTitle: "Agent tasks"
        )
        speakShortSystemResponse(response)
    }

    private func cancelCurrentAgentTask() {
        guard let deps = dependencies else { return }
        let timing = deps.agentOrchestratorActiveRequestTiming
        let executionStartedAt = markRequestExecutionStarted(
            route: "agent.cancel_current",
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.stop",
                "controller": "CodexAgentSession"
            ]
        )
        guard let session = latestSteerableAgentSession() else {
            speakShortSystemResponse("there isn't an active agent task to cancel.")
            markRequestCompleted(
                route: "agent.cancel_current",
                executionStartedAt: executionStartedAt,
                timing: timing,
                status: "failed",
                extra: [
                    "executor": "agent_mode",
                    "executionMethod": "latestSteerableAgentSession",
                    "controller": "CompanionManager",
                    "error": "No active agent task"
                ]
            )
            return
        }

        cancelAgentTask(sessionID: session.id, removeDockItems: true, reason: "agent.cancel_current")
        markRequestCompleted(
            route: "agent.cancel_current",
            executionStartedAt: executionStartedAt,
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.stop",
                "controller": "CodexAgentSession",
                "sessionID": session.id.uuidString,
                "title": session.title
            ]
        )
        speakShortSystemResponse("cancelled \(session.spokenAgentName).")
    }

    func stopCodexAgentSession(_ sessionID: UUID, reason: String = "agent.stop_button") {
        cancelAgentTask(sessionID: sessionID, removeDockItems: true, reason: reason)
    }

    func cancelAgentTask(sessionID: UUID, removeDockItems: Bool, reason: String = "agent.cancel") {
        guard let deps = dependencies else { return }
        cancelPendingAgentDockItemRemoval(for: sessionID)
        let normalizedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetSession = deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID })
        targetSession?.stop(reason: normalizedReason.isEmpty ? nil : normalizedReason)
        completeAgentRequestTimingIfNeeded(
            sessionID: sessionID,
            status: "cancelled",
            extra: [
                "cancelReason": normalizedReason.isEmpty ? "unknown" : normalizedReason
            ]
        )
        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_task.cancelled",
            fields: [
                "sessionID": sessionID.uuidString,
                "title": targetSession?.title ?? "Agent",
                "reason": normalizedReason.isEmpty ? "unknown" : normalizedReason
            ]
        )
        let announcementReason = Self.prettyCancelReason(for: normalizedReason)
        announceAgentCompletionIfNeeded(
            sessionID: sessionID,
            outcome: "cancelled",
            summary: announcementReason,
            cancelReason: normalizedReason
        )
        if removeDockItems {
            scheduleAgentDockItemRemoval(for: sessionID)
        }
        if pendingAgentVoiceFollowUpSessionID == sessionID {
            pendingAgentVoiceFollowUpSessionID = nil
            pendingAgentVoiceFollowUpCreatedAt = nil
            pendingAgentVoiceFollowUpSource = nil
        }
        if lastAgentContextSessionID == sessionID {
            lastAgentContextSessionID = nil
        }
        if deps.agentOrchestratorDockItems.isEmpty {
            deps.agentOrchestratorHideDockWindow()
        }
        deps.agentOrchestratorScheduleWidgetSnapshotPublish()
    }

    func referentialAgentInstructionContext(excluding transcript: String) -> String? {
        guard let deps = dependencies else { return nil }
        let now = Date()
        if let pendingInstruction = deps.agentOrchestratorPendingAgentOfferInstruction,
           let offeredAt = deps.agentOrchestratorPendingAgentOfferAt,
           now.timeIntervalSince(offeredAt) <= Self.pendingAgentOfferTTL {
            deps.agentOrchestratorPendingAgentOfferInstruction = nil
            deps.agentOrchestratorPendingAgentOfferAt = nil
            return pendingInstruction
        }

        if let offeredAt = deps.agentOrchestratorPendingAgentOfferAt,
           now.timeIntervalSince(offeredAt) > Self.pendingAgentOfferTTL {
            deps.agentOrchestratorPendingAgentOfferInstruction = nil
            deps.agentOrchestratorPendingAgentOfferAt = nil
        }

        let candidates: [(String?, Date?)] = [
            (deps.agentOrchestratorLastVoiceUserTranscript, deps.agentOrchestratorLastVoiceUserTranscriptAt),
            (deps.agentOrchestratorPreviousVoiceUserTranscript, deps.agentOrchestratorPreviousVoiceUserTranscriptAt)
        ]
        for (candidate, candidateAt) in candidates {
            guard let candidate,
                  let candidateAt,
                  now.timeIntervalSince(candidateAt) <= Self.pendingAgentOfferTTL else {
                continue
            }
            let trimmedCandidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedCandidate.isEmpty,
                  SpokenText.normalizedSpokenCommandText(trimmedCandidate) != SpokenText.normalizedSpokenCommandText(transcript),
                  !deps.agentOrchestratorIsReferentialAgentInstruction(trimmedCandidate) else {
                continue
            }
            return trimmedCandidate
        }

        return nil
    }

    func handleAgentStatusQuestionIfNeeded(from transcript: String) -> Bool {
        guard let deps = dependencies else { return false }
        guard deps.agentOrchestratorIsAgentStatusQuestion(transcript) else { return false }
        let timing = deps.agentOrchestratorActiveRequestTiming
        let executionStartedAt = markRequestExecutionStarted(
            route: "agent.status",
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "agentStatusSpokenSummary",
                "controller": "CompanionManager"
            ]
        )

        let summary = agentStatusSpokenSummary()
        deps.agentOrchestratorLatestVoiceResponseCard = ClickyResponseCard(
            source: .voice,
            rawText: summary,
            contextTitle: "Agent status"
        )
        if deps.agentOrchestratorCodexSessions.contains(where: { $0.hasVisibleActivity && !deps.agentOrchestratorArchivedSessionIDs.contains($0.id) }) {
            deps.agentOrchestratorEnsureCursorOverlayVisibleForAgentTask()
            deps.agentOrchestratorShowDockWindow(onScreen: nil)
        }
        speakShortSystemResponse(summary)
        markRequestCompleted(
            route: "agent.status",
            executionStartedAt: executionStartedAt,
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "agentStatusSpokenSummary",
                "controller": "CompanionManager",
                "visibleAgentCount": deps.agentOrchestratorCodexSessions.filter { session in
                    session.hasVisibleActivity && !deps.agentOrchestratorArchivedSessionIDs.contains(session.id)
                }.count
            ]
        )
        return true
    }

    private func agentStatusSpokenSummary() -> String {
        guard let deps = dependencies else { return "" }
        let visibleSessions = deps.agentOrchestratorCodexSessions.filter { session in
            session.hasVisibleActivity && !deps.agentOrchestratorArchivedSessionIDs.contains(session.id)
        }
        guard !visibleSessions.isEmpty else {
            return "no agents are running yet."
        }

        let runningCount = visibleSessions.filter { session in
            switch session.status {
            case .starting, .running:
                return true
            case .stopped, .ready, .failed:
                return false
            }
        }.count
        let failedCount = visibleSessions.filter { session in
            if case .failed = session.status { return true }
            return false
        }.count
        let readyCount = visibleSessions.filter { session in
            if case .ready = session.status { return true }
            return false
        }.count

        let headline: String
        if runningCount > 0 {
            headline = "\(deps.agentOrchestratorSpokenCount(runningCount, singular: "agent", plural: "agents")) running"
        } else if failedCount > 0 {
            headline = "\(deps.agentOrchestratorSpokenCount(failedCount, singular: "agent", plural: "agents")) needing attention"
        } else {
            headline = "\(deps.agentOrchestratorSpokenCount(readyCount, singular: "agent", plural: "agents")) ready"
        }

        let details = visibleSessions
            .suffix(3)
            .map(\.statusSummaryLine)
            .joined(separator: " ")

        return "you have \(deps.agentOrchestratorSpokenCount(visibleSessions.count, singular: "agent", plural: "agents")): \(headline). \(details)"
    }

    private func updateAgentProgressNarration() {
        let now = Date()
        if let lastAgentProgressNarrationAt,
           now.timeIntervalSince(lastAgentProgressNarrationAt) < 30 {
            return
        }

        speakAgentProgressUpdateIfAppropriate(now: now)
    }

    private func speakAgentProgressUpdateIfAppropriate(now: Date = Date()) {
        guard let deps = dependencies else { return }
        // Default OFF: users asked to stop automatic "working on it"
        // style voice updates while agents are still in flight.
        let progressVoiceEnabled = UserDefaults.standard.object(forKey: Self.agentProgressVoiceUpdatesDefaultsKey) as? Bool ?? false
        guard progressVoiceEnabled else { return }

        let runningSessions = deps.agentOrchestratorCodexSessions.filter { session in
            switch session.status {
            case .starting, .running:
                return true
            case .stopped, .ready, .failed:
                return false
            }
        }

        guard !runningSessions.isEmpty else { return }
        guard deps.agentOrchestratorVoiceState == .idle, !deps.agentOrchestratorIsAnyTTSPlaying else { return }

        // Only narrate sessions that have substantively new activity since
        // the last time we spoke about them. No filler — "we're working"
        // / "we're starting" no longer counts. If nothing meaningful has
        // changed, stay silent. This replaces the old behavior of
        // speaking "the agent says we're working" every 30 seconds.
        let updates: [(session: CodexAgentSession, phrase: String, signature: String)] =
            runningSessions.compactMap { session in
                guard let phrase = Self.agentProgressPhrase(for: session) else { return nil }
                let signature = "\(session.id.uuidString)|\(phrase)"
                if lastAgentProgressNarrationSignatures[session.id] == phrase {
                    return nil
                }
                return (session, phrase, signature)
            }

        guard !updates.isEmpty else { return }

        let updateText: String
        if updates.count == 1, let only = updates.first {
            updateText = "\(only.session.spokenAgentSentenceName) says \(only.phrase)."
        } else {
            let details = updates
                .prefix(3)
                .map { "\($0.session.spokenAgentSentenceName) says \($0.phrase)" }
                .joined(separator: ". ")
            let remainingCount = updates.count - min(updates.count, 3)
            if remainingCount > 0 {
                updateText = "\(details). \(remainingCount) more running."
            } else {
                updateText = details + "."
            }
        }

        for update in updates {
            lastAgentProgressNarrationSignatures[update.session.id] = update.phrase
        }
        lastAgentProgressNarrationAt = now
        speakShortSystemResponse(updateText)
    }

    /// Build the spoken phrase for an in-flight agent. Returns `nil` when
    /// there is nothing substantive to say — never returns filler like
    /// "we're working" or "we're starting", because the narration policy
    /// is now silence-by-default.
    private static func agentProgressPhrase(for session: CodexAgentSession) -> String? {
        guard let activity = session.latestActivitySummary?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !activity.isEmpty else {
            return nil
        }

        // Map a few well-known activity shapes to natural-sounding phrases.
        // For anything else, just speak the raw activity verbatim.
        if activity.contains("matching files") || activity.contains("looking for") {
            return "we're checking the files"
        }
        if activity.contains("focusing") || activity.contains("showing") {
            return "we're opening what we found"
        }
        if activity.contains("checking the work") {
            return "we're checking the work"
        }
        // Suppress the "we're working" / "still working" filler — we want
        // silence when nothing concrete has happened. If the activity is
        // genuinely just a "working" word with no detail, return nil.
        if activity == "working" || activity == "still working"
            || activity == "running" || activity == "in progress" {
            return nil
        }
        return "we're \(activity)"
    }

    // MARK: - Cluster C: Follow-Up Routing, Selection, Offer Confirmation & Steerable Lookup

    func submitPendingAgentVoiceFollowUp(_ transcript: String) -> Bool {
        guard let deps = dependencies else { return false }
        let trimmedTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTranscript.isEmpty else { return false }
        guard let sessionID = pendingAgentVoiceFollowUpSessionID else { return false }
        let pendingSource = pendingAgentVoiceFollowUpSource ?? "pending_voice_followup"
        if let createdAt = pendingAgentVoiceFollowUpCreatedAt,
           Date().timeIntervalSince(createdAt) > Self.pendingAgentVoiceFollowUpTTL {
            pendingAgentVoiceFollowUpSessionID = nil
            pendingAgentVoiceFollowUpCreatedAt = nil
            pendingAgentVoiceFollowUpSource = nil
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "internal",
                event: "openclicky.agent_followup.voice_target_expired",
                fields: [
                    "source": pendingSource,
                    "sessionID": sessionID.uuidString,
                    "ageMs": Int(Date().timeIntervalSince(createdAt) * 1000)
                ]
            )
            return false
        }
        if deps.agentOrchestratorShouldStartNewAgentInsteadOfPendingFollowUp(trimmedTranscript) {
            pendingAgentVoiceFollowUpSessionID = nil
            pendingAgentVoiceFollowUpCreatedAt = nil
            pendingAgentVoiceFollowUpSource = nil
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "internal",
                event: "openclicky.agent_followup.bypassed_for_new_agent_request",
                fields: [
                    "source": pendingSource,
                    "sessionID": sessionID.uuidString,
                    "instructionPreview": String(trimmedTranscript.prefix(160)),
                    "requestID": deps.agentOrchestratorActiveRequestTiming?.requestID ?? ""
                ]
            )
            return false
        }
        if deps.agentOrchestratorIsProbablyIncompleteAgentVoiceFollowUp(trimmedTranscript) {
            let timing = deps.agentOrchestratorActiveRequestTiming
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "outgoing",
                event: "openclicky.agent_followup.deferred_incomplete_voice",
                fields: [
                    "source": pendingSource,
                    "sessionID": sessionID.uuidString,
                    "requestID": timing?.requestID ?? "",
                    "instructionLength": trimmedTranscript.count,
                    "instructionPreview": String(trimmedTranscript.prefix(120))
                ]
            )
            speakShortSystemResponse("i only caught part of that. try the agent follow-up again.")
            return true
        }
        // The user explicitly targeted an agent from the dock/HUD — either by
        // opening its overlay or pressing Voice — so the next utterance belongs
        // to that agent even if it sounds like a normal local OpenClicky
        // command such as “open Clicky.” Keep this ahead of new-task, direct
        // computer-use, and quick local routing.
        pendingAgentVoiceFollowUpSessionID = nil
        pendingAgentVoiceFollowUpCreatedAt = nil
        pendingAgentVoiceFollowUpSource = nil
        let timing = deps.agentOrchestratorActiveRequestTiming
        let executionStartedAt = markRequestExecutionStarted(
            route: "agent.followup",
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.submitPromptFromUI",
                "controller": "CodexAgentSession",
                "source": pendingSource,
                "sessionID": sessionID.uuidString,
                "instructionLength": trimmedTranscript.count
            ]
        )

        guard let session = deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID }) else {
            speakShortSystemResponse("i lost track of that agent. open the agent dock and try again.")
            markRequestCompleted(
                route: "agent.followup",
                executionStartedAt: executionStartedAt,
                timing: timing,
                status: "failed",
                extra: [
                    "executor": "agent_mode",
                    "executionMethod": "CodexAgentSession.lookup",
                    "controller": "CompanionManager",
                    "source": pendingSource,
                    "sessionID": sessionID.uuidString,
                    "error": "Missing agent session"
                ]
            )
            return true
        }

        selectCodexAgentSession(sessionID)
        submitAgentPrompt(trimmedTranscript, to: session)
        lastAgentContextSessionID = sessionID
        markRequestCompleted(
            route: "agent.followup",
            executionStartedAt: executionStartedAt,
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.submitPromptFromUI",
                "controller": "CodexAgentSession",
                "source": pendingSource,
                "sessionID": sessionID.uuidString,
                "title": session.title,
                "model": session.resolvedModel
            ]
        )
        speakShortSystemResponse("sent that to \(session.spokenAgentName).")
        return true
    }

    func submitContextualAgentFollowUp(_ transcript: String, source: String) -> Bool {
        guard let deps = dependencies else { return false }
        let trimmedTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTranscript.isEmpty else { return false }
        guard !deps.agentOrchestratorIsExplicitNewTaskRequest(trimmedTranscript) else { return false }
        // Require an actual follow-up cue — a connector word, the literal
        // word "agent", or a clearly-imperative micro-utterance. Without
        // this gate, any random question (e.g. "can you search the web?")
        // gets eaten by a still-running agent purely because it exists.
        guard deps.agentOrchestratorIsLikelyAgentFollowUpPhrasing(trimmedTranscript) else { return false }
        guard let session = latestSteerableAgentSession() else { return false }
        let timing = deps.agentOrchestratorActiveRequestTiming
        let executionStartedAt = markRequestExecutionStarted(
            route: "agent.followup",
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.submitPromptFromUI",
                "controller": "CodexAgentSession",
                "source": source,
                "sessionID": session.id.uuidString,
                "title": session.title,
                "instructionLength": trimmedTranscript.count
            ]
        )

        selectCodexAgentSession(session.id)
        submitAgentPrompt(trimmedTranscript, to: session)
        lastAgentContextSessionID = session.id
        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_followup.steered",
            fields: [
                "sessionID": session.id.uuidString,
                "title": session.title,
                "source": source,
                "instruction": trimmedTranscript
            ]
        )
        markRequestCompleted(
            route: "agent.followup",
            executionStartedAt: executionStartedAt,
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.submitPromptFromUI",
                "controller": "CodexAgentSession",
                "source": source,
                "sessionID": session.id.uuidString,
                "title": session.title,
                "model": session.resolvedModel
            ]
        )
        speakShortSystemResponse("sent that to \(session.spokenAgentName).")
        return true
    }

    func handleAgentSelectionRequestIfNeeded(from transcript: String, source: String) -> Bool {
        guard let deps = dependencies else { return false }
        guard let request = deps.agentOrchestratorAgentSelectionRequest(from: transcript) else { return false }
        let timing = deps.agentOrchestratorActiveRequestTiming
        let route = request.followUpText == nil ? "agent.select" : "agent.select_and_followup"
        let executionStartedAt = markRequestExecutionStarted(
            route: route,
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CompanionManager.selectCodexAgentSession",
                "controller": "CompanionManager",
                "source": source,
                "agentName": request.agentName,
                "hasFollowUpText": request.followUpText != nil
            ]
        )

        guard let session = agentSession(matchingSpokenName: request.agentName) else {
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "error",
                event: "openclicky.agent_select.not_found",
                fields: [
                    "source": source,
                    "agentName": request.agentName,
                    "instruction": request.instruction
                ]
            )
            speakShortSystemResponse("i couldn't find an agent called \(request.agentName).")
            markRequestCompleted(
                route: route,
                executionStartedAt: executionStartedAt,
                timing: timing,
                status: "failed",
                extra: [
                    "executor": "agent_mode",
                    "executionMethod": "CompanionManager.agentSession",
                    "controller": "CompanionManager",
                    "source": source,
                    "agentName": request.agentName,
                    "error": "No matching agent session"
                ]
            )
            return true
        }

        selectCodexAgentSession(session.id)
        if deps.agentOrchestratorIsAdvancedModeEnabled {
            deps.agentOrchestratorShowCodexHUD()
        } else {
            deps.agentOrchestratorShowDockWindow(onScreen: nil)
        }

        var extra: [String: String] = [
            "source": source,
            "agentName": request.agentName,
            "sessionID": session.id.uuidString,
            "title": session.title
        ]
        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_select.selected",
            fields: extra.merging([
                "instruction": request.instruction
            ]) { current, _ in current }
        )

        if let followUpText = request.followUpText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !followUpText.isEmpty {
            submitAgentPrompt(followUpText, to: session)
            extra["followUpTextLength"] = "\(followUpText.count)"
            speakShortSystemResponse("sent that to \(session.spokenAgentName).")
        } else {
            speakShortSystemResponse("switched to \(session.spokenAgentName).")
        }

        markRequestCompleted(
            route: route,
            executionStartedAt: executionStartedAt,
            timing: timing,
            extra: extra.merging([
                "executor": "agent_mode",
                "executionMethod": "CompanionManager.selectCodexAgentSession",
                "controller": "CompanionManager"
            ]) { current, _ in current }
        )
        return true
    }

    private func agentSession(matchingSpokenName name: String) -> CodexAgentSession? {
        guard let deps = dependencies else { return nil }
        let needle = deps.agentOrchestratorNormalizedAgentLookupText(name)
        guard !needle.isEmpty else { return nil }

        for dockItem in deps.agentOrchestratorDockItems.reversed() {
            let title = deps.agentOrchestratorNormalizedAgentLookupText(dockItem.title)
            guard title == needle || title.contains(needle) || needle.contains(title) else { continue }
            if let sessionID = dockItem.sessionID,
               let session = deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID }) {
                return session
            }
        }

        return deps.agentOrchestratorCodexSessions.reversed().first { session in
            let title = deps.agentOrchestratorNormalizedAgentLookupText(session.title)
            return title == needle || title.contains(needle) || needle.contains(title)
        }
    }

    private func latestSteerableAgentSession() -> CodexAgentSession? {
        guard let deps = dependencies else { return nil }
        if let activeSession = deps.agentOrchestratorCodexSessions.first(where: { $0.id == deps.agentOrchestratorActiveSessionID }),
           deps.agentOrchestratorIsSteerableAgentStatus(activeSession.status),
           activeSession.hasVisibleActivity {
            return activeSession
        }

        if let lastAgentContextSessionID,
           let lastContextSession = deps.agentOrchestratorCodexSessions.first(where: { $0.id == lastAgentContextSessionID }),
           deps.agentOrchestratorIsSteerableAgentStatus(lastContextSession.status),
           lastContextSession.hasVisibleActivity {
            return lastContextSession
        }

        for dockItem in deps.agentOrchestratorDockItems.reversed() {
            guard let sessionID = dockItem.sessionID,
                  let session = deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID }),
                  deps.agentOrchestratorIsSteerableAgentStatus(session.status),
                  session.hasVisibleActivity else {
                continue
            }
            return session
        }

        return nil
    }

    func acceptPendingAgentOfferIfConfirmed(from transcript: String) -> Bool {
        guard let deps = dependencies else { return false }
        guard let instruction = deps.agentOrchestratorPendingAgentOfferInstruction,
              let offeredAt = deps.agentOrchestratorPendingAgentOfferAt,
              Date().timeIntervalSince(offeredAt) <= Self.pendingAgentOfferTTL else {
            // Stale or absent — clear it so a fresh offer can land later.
            deps.agentOrchestratorPendingAgentOfferInstruction = nil
            deps.agentOrchestratorPendingAgentOfferAt = nil
            return false
        }

        guard deps.agentOrchestratorIsAffirmativeConfirmation(transcript) else { return false }
        guard KlickHarnessAccess.hasAgentExecutionBackend else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.acceptPendingAgentOfferIfConfirmed"]
            )
            return false
        }

        deps.agentOrchestratorPendingAgentOfferInstruction = nil
        deps.agentOrchestratorPendingAgentOfferAt = nil
        let acknowledgement = "on it, starting an agent for that."
        startVoiceAgentTaskPlan(instruction: instruction, acknowledgement: acknowledgement)
        return true
    }

    // MARK: - Cluster D: Voice Agent Launch, Dock State, Completion Announcement & Prompt Submission

    func startVoiceAgentTaskPlan(
        instruction: String,
        acknowledgement: String? = nil,
        route: String = "agent.start",
        speakAcknowledgement: Bool = true,
        interruptVoiceResponse: Bool = false,
        voiceContextUserTranscript: String? = nil
    ) {
        guard let deps = dependencies else { return }
        let effectiveSpeakAcknowledgement: Bool
        if suppressNextVoiceAgentStartAcknowledgement {
            effectiveSpeakAcknowledgement = false
            suppressNextVoiceAgentStartAcknowledgement = false
        } else {
            effectiveSpeakAcknowledgement = speakAcknowledgement
        }

        let plannedInstructions = deps.agentOrchestratorParallelAgentInstructions(from: instruction)
        guard plannedInstructions.count > 1 else {
            startVoiceAgentTask(
                instruction: instruction,
                acknowledgement: acknowledgement,
                route: route,
                speakAcknowledgement: effectiveSpeakAcknowledgement,
                interruptVoiceResponse: interruptVoiceResponse,
                voiceContextUserTranscript: voiceContextUserTranscript
            )
            return
        }

        let splitAcknowledgement = acknowledgement ?? "i’ll split that into \(plannedInstructions.count) background agents."
        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_task.split_route",
            fields: [
                "originalInstruction": instruction,
                "taskCount": plannedInstructions.count,
                "executor": "agent_mode",
                "route": "\(route).split",
                "requestID": deps.agentOrchestratorActiveRequestTiming?.requestID ?? "none"
            ]
        )

        for (index, plannedInstruction) in plannedInstructions.enumerated() {
            startVoiceAgentTask(
                instruction: plannedInstruction,
                acknowledgement: index == 0 ? splitAcknowledgement : nil,
                route: "\(route).split",
                speakAcknowledgement: effectiveSpeakAcknowledgement && index == 0,
                interruptVoiceResponse: interruptVoiceResponse && index == 0,
                voiceContextUserTranscript: voiceContextUserTranscript ?? instruction
            )
        }
    }

    func startVoiceAgentTask(
        instruction: String,
        acknowledgement: String? = nil,
        route: String = "agent.start",
        speakAcknowledgement: Bool = true,
        interruptVoiceResponse: Bool = false,
        voiceContextUserTranscript: String? = nil
    ) {
        guard let deps = dependencies else { return }
        guard KlickHarnessAccess.hasAgentExecutionBackend else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.startVoiceAgentTask"]
            )
            return
        }
        // Note: when the user explicitly said "agent" we do NOT route
        // through `handleDirectComputerUseRequest` here — that path
        // tries to hijack the request into Background Computer Use /
        // native CUA and fails silently when the BCU runtime isn't
        // running. Agent invocation always means "delegate to the
        // coder agent". Inline shortcuts (open-app / type / press /
        // open-folder) are still handled in `startExplicitAgentTaskIfRequested`
        // before we reach this function.
        var instruction = instruction
        if dependencies?.agentOrchestratorIsRawTransportDiagnosticEvent(instruction) == true {
            // A prompt that carries log evidence plus user intent is a
            // real task ("find out why these logs..."), not transport echo
            // — refuse only when no analysis instruction can be derived.
            guard let logInstruction = deps.agentOrchestratorLogEvidenceAnalysisInstruction(from: instruction) else {
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "incoming",
                    event: "openclicky.agent_task.raw_transport_event_ignored",
                    fields: [
                        "source": "voice_agent_task",
                        "instructionPreview": deps.agentOrchestratorVoiceArchiveSnippet(instruction, limit: 240),
                        "requestID": deps.agentOrchestratorActiveRequestTiming?.requestID ?? "none"
                    ]
                )
                speakShortSystemResponse("that looks like an internal Klick runtime event, not a task.")
                return
            }
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "incoming",
                event: "openclicky.agent_task.log_evidence_rescued",
                fields: [
                    "source": "voice_agent_task",
                    "instructionPreview": deps.agentOrchestratorVoiceArchiveSnippet(instruction, limit: 240),
                    "requestID": deps.agentOrchestratorActiveRequestTiming?.requestID ?? "none"
                ]
            )
            instruction = logInstruction
        }

        let startFingerprint = Self.voiceAgentStartFingerprint(
            instruction: instruction,
            route: route
        )
        let now = Date()
        if lastVoiceAgentStartFingerprint == startFingerprint,
           let previousStart = lastVoiceAgentStartAt,
           now.timeIntervalSince(previousStart) <= Self.voiceAgentStartDuplicateTTL {
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "incoming",
                event: "openclicky.agent_task.duplicate_start_suppressed",
                fields: [
                    "route": route,
                    "instruction": instruction,
                    "ageMs": Int(now.timeIntervalSince(previousStart) * 1000),
                    "requestID": deps.agentOrchestratorActiveRequestTiming?.requestID ?? "none"
                ]
            )
            return
        }
        lastVoiceAgentStartFingerprint = startFingerprint
        lastVoiceAgentStartAt = now

        let timing = deps.agentOrchestratorActiveRequestTiming
        let executionStartedAt = markRequestExecutionStarted(
            route: route,
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.submitPromptFromUI",
                "controller": "CodexAgentSession",
                "instructionLength": instruction.count
            ]
        )
        if interruptVoiceResponse && !deps.agentOrchestratorIsAnyTTSPlaying && !deps.agentOrchestratorIsOpenAIRealtimeSpeechPlaying && !deps.agentOrchestratorIsDeepgramVoiceAgentPlaying {
            deps.agentOrchestratorInterruptCurrentVoiceResponse()
        }
        deps.agentOrchestratorEnsureCursorOverlayVisibleForAgentTask()

        let dockItemID = UUID()
        // Keep the spoken handoff intentionally generic. The dock still gets
        // the compact task title, but voice should not read the task name
        // back when launching an agent.
        let acknowledgement = acknowledgement ?? Self.acknowledgementForAgentInstruction(instruction)
        let dockScreen = deps.agentOrchestratorAgentDockTargetScreen()
        let voiceContextTranscript = voiceContextUserTranscript?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let voiceContextUserTranscript = (voiceContextTranscript?.isEmpty == false)
            ? voiceContextTranscript!
            : instruction

        if speakAcknowledgement {
            deps.agentOrchestratorLatestVoiceResponseCard = ClickyResponseCard(
                source: .voice,
                rawText: acknowledgement,
                contextTitle: "Klick Agent"
            )
            deps.agentOrchestratorRememberVoiceExchange(
                userTranscript: voiceContextUserTranscript,
                assistantResponse: acknowledgement,
                reason: "agent_start"
            )
        } else {
            deps.agentOrchestratorRememberSilentAgentHandoff(
                userTranscript: voiceContextUserTranscript,
                instruction: instruction,
                reason: "agent_start_silent"
            )
        }

        // Spawn the dock representation while the live OpenClicky buddy makes
        // a short handoff flight to the corner and then returns to the user's
        // cursor, so the task start feels intentional without leaving the
        // working position abandoned.
        deps.agentOrchestratorClearDetectedElementLocation()

        Task { @MainActor in
            let accentTheme = Self.nextAgentDockAccentTheme(existingCount: deps.agentOrchestratorCodexSessions.count)
            let agentSession = createAndSelectNewCodexAgentSession(
                title: self.shortAgentInstructionSummary(instruction),
                accentTheme: accentTheme
            )
            if let timing {
                agentRequestTimingsBySessionID[agentSession.id] = timing
            }
            lastVoiceAgentStartSessionID = agentSession.id
            agentExecutionStartDatesBySessionID[agentSession.id] = executionStartedAt
            let dockItem = ClickyAgentDockItem(
                id: dockItemID,
                sessionID: agentSession.id,
                title: self.shortAgentInstructionSummary(instruction),
                userInstruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
                accentTheme: accentTheme,
                status: .starting,
                progressStageLabel: "Starting",
                progressStepText: acknowledgement,
                activityStatusLines: [acknowledgement],
                caption: acknowledgement,
                suggestedNextActions: [],
                createdAt: Date()
            )

            deps.agentOrchestratorDockItems.append(dockItem)
            if deps.agentOrchestratorDockItems.count > 6 {
                deps.agentOrchestratorDockItems.removeFirst(deps.agentOrchestratorDockItems.count - 6)
            }
            deps.agentOrchestratorRefreshAgentDockFollowBehavior()
            deps.agentOrchestratorScheduleWidgetSnapshotPublish()
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "outgoing",
                event: "openclicky.agent_task.created",
                fields: [
                    "executor": "agent_mode",
                    "executionMethod": "CodexAgentSession.submitPromptFromUI",
                    "controller": "CodexAgentSession",
                    "model": agentSession.resolvedModel,
                    "sessionID": agentSession.id.uuidString,
                    "title": agentSession.title,
                    "instruction": instruction,
                    "requestID": timing?.requestID ?? "none",
                    "spawnChoreography": "cursor_to_dock_and_back",
                    "spokenAcknowledgement": speakAcknowledgement
                ]
            )
            markRequestStageCompleted(
                route: route,
                stage: "agent_created",
                stageStartedAt: executionStartedAt,
                timing: timing,
                extra: [
                    "executor": "agent_mode",
                    "executionMethod": "createAndSelectNewCodexAgentSession",
                    "controller": "CompanionManager",
                    "model": agentSession.resolvedModel,
                    "sessionID": agentSession.id.uuidString,
                    "title": agentSession.title,
                    "spawnChoreography": "cursor_to_dock_and_back",
                    "spokenAcknowledgement": speakAcknowledgement
                ]
            )

            if let dockScreen {
                deps.agentOrchestratorShowDockWindow(onScreen: dockScreen)
            } else {
                deps.agentOrchestratorShowDockWindow(onScreen: nil)
            }
            deps.agentOrchestratorAnimateAgentSpawnProxyFromCursorToDock(accentTheme: accentTheme, dockItemID: dockItem.id)
            submitAgentPrompt(
                instruction,
                to: agentSession,
                includeScreenContext: CompanionManager.shouldAttachScreenContext(to: instruction)
                    || deps.agentOrchestratorPendingCircleSelectStroke != nil,
                attachPendingVoiceCircle: true
            )

            guard speakAcknowledgement else { return }

            // Give the dock item a short settle window before speaking.
            // The cursor remains in place while the separate agent
            // representation appears in the dock.
            try? await Task.sleep(nanoseconds: 350_000_000)

            let responseTaskToken = UUID()
            deps.agentOrchestratorCurrentResponseTaskToken = responseTaskToken
            deps.agentOrchestratorCurrentResponseTask = Task { [acknowledgement, dockItemID] in
                defer { deps.agentOrchestratorClearCurrentResponseTask(ifMatches: responseTaskToken) }
                guard await self.waitForSystemAnnouncementSlot(sessionID: nil, maxWaitSeconds: 8.0) else { return }
                await MainActor.run { deps.agentOrchestratorVoiceState = .processing }
                do {
                    try await deps.agentOrchestratorSpeakTextWithActiveTTS(acknowledgement) {
                        Task { @MainActor in deps.agentOrchestratorVoiceState = .responding }
                    }
                } catch {
                    guard !CompanionManager.isExpectedCancellation(error) else { return }
                    ClickyAnalytics.trackTTSError(error: error.localizedDescription)
                    print("ElevenLabs TTS error: \(error)")
                    await MainActor.run { deps.agentOrchestratorSpeakResponseFailureFallback(error) }
                }

                try? await Task.sleep(nanoseconds: 4_000_000_000)
                await MainActor.run {
                    deps.agentOrchestratorClearAgentDockCaption(for: dockItemID)
                    if !Task.isCancelled {
                        deps.agentOrchestratorVoiceState = .idle
                        deps.agentOrchestratorScheduleTransientHideIfNeeded()
                    }
                }
            }
        }
    }

    static func voiceAgentStartFingerprint(instruction: String, route: String) -> String {
        let normalizedInstruction = instruction
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedRoute = route
            .replacingOccurrences(of: #"\.split$"#, with: "", options: .regularExpression)
        return "\(normalizedRoute)|\(normalizedInstruction)"
    }

    private func cancelPendingAgentDockItemRemoval(for sessionID: UUID) {
        pendingAgentDockItemRemovalTasks[sessionID]?.cancel()
        pendingAgentDockItemRemovalTasks.removeValue(forKey: sessionID)
    }

    private func scheduleAgentDockItemRemoval(for sessionID: UUID, delay: TimeInterval? = nil) {
        guard let deps = dependencies else { return }
        cancelPendingAgentDockItemRemoval(for: sessionID)
        guard deps.agentOrchestratorDockItems.contains(where: { $0.sessionID == sessionID }) else { return }

        let effectiveDelay = delay ?? cancelledDockItemHoldDuration
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, let deps = self.dependencies else { return }
            deps.agentOrchestratorDockItems.removeAll { $0.sessionID == sessionID }
            if deps.agentOrchestratorDockItems.isEmpty {
                deps.agentOrchestratorHideDockWindow()
            }
            self.pendingAgentDockItemRemovalTasks[sessionID] = nil
            deps.agentOrchestratorRefreshAgentDockFollowBehavior()
            deps.agentOrchestratorScheduleWidgetSnapshotPublish()
        }
        pendingAgentDockItemRemovalTasks[sessionID] = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + effectiveDelay, execute: workItem)
    }

    private func shortAgentInstructionSummary(_ instruction: String) -> String {
        var title = instruction
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " `\"'.,:;!?-–—[](){}<>"))

        if dependencies?.agentOrchestratorIsRawTransportDiagnosticEvent(instruction) == true {
            return "Runtime Event Filter"
        }

        let directTitleRules: [(pattern: String, title: String)] = [
            (#"(?i)\b(?:see\s+(?:the\s+)?issue\s+here|look\s+at\s+this|fix\s+this)\b.*\b(?:OpenClickyLog|NSXPCDecoder|ViewBridge|unifiedReasons|NSXPCConnection|agent_sdk_query|_sdk_query|kDragIPC|Reentrant\s+message)\b"#, "Log Issue Review"),
            (#"(?i)\b(?:OpenClickyLog|NSXPCDecoder|NSXPCInterface|NSXPCConnection|ViewBridge|NSViewBridgeError|Unable to obtain a task name port right|nw_protocol_instance|nw_read_request_report|unifiedReasons|agent_sdk_query|_sdk_query|Bridge SDK Message|kDragIPC|Reentrant\s+message)\b"#, "Log Issue Review"),
            (#"(?i)\b(?:lozenge|pill|caption|label)\b.*\b(?:too\s+long|wide|overflow|cut\s*off|trim|shorter|shorten|compact)\b"#, "Lozenge Sizing"),
            (#"(?i)\b(?:too\s+long|wide|overflow|cut\s*off|trim|shorter|shorten|compact)\b.*\b(?:lozenge|pill|caption|label)\b"#, "Lozenge Sizing"),
            (#"(?i)\b(?:whole|full)\s+(?:task\s+)?names?\b"#, "Task Status Wording"),
            (#"(?i)\bshort\s+(?:version|task\s+name|name)\b"#, "Task Status Wording"),
            (#"(?i)\b(?:read(?:ing)?\s+out|speak(?:ing)?|say(?:ing)?)\b.*\b(?:whole|full|long|raw)\b.*\b(?:task\s+)?(?:name|title|request)\b"#, "Task Title Cleanup"),
            (#"(?i)\b(?:whole|full|long|raw)\b.*\b(?:task\s+)?(?:name|title|request)\b.*\b(?:read(?:ing)?\s+out|speak(?:ing)?|say(?:ing)?)\b"#, "Task Title Cleanup"),
            (#"(?i)\b(?:short|compact)\s+(?:version|label|title|name)\b"#, "Task Title Cleanup"),
            (#"(?i)\b(?:proper|better|concise|short|compact)\s+(?:task\s+)?titles?\b"#, "Task Title Cleanup"),
            (#"(?i)\btask\s+titles?\b.*\b(?:read(?:ing)?\s+out|raw|asked\s+for|request)\b"#, "Task Title Cleanup"),
            (#"(?i)\b(?:read(?:ing)?\s+out|raw)\b.*\b(?:asked\s+for|request)\b"#, "Task Title Cleanup"),
            (#"(?i)\b(?:titles?|task\s+titles?)\b.*\b(?:out\s+of\s+order|wrong\s+order|scrambl(?:ed|ing)|jumbled)\b"#, "Task Title Ordering"),
            (#"(?i)\b(?:out\s+of\s+order|wrong\s+order|scrambl(?:ed|ing)|jumbled)\b.*\b(?:titles?|task\s+titles?)\b"#, "Task Title Ordering"),
            (#"(?i)\b(?:titles?|task\s+titles?)\b.*\b(?:mix(?:ed|ing)?|backwards?|forwards?|flip(?:ping)?|jump(?:ing)?|changing)\b"#, "Task Title Stability"),
            (#"(?i)\b(?:mix(?:ed|ing)?|backwards?|forwards?|flip(?:ping)?|jump(?:ing)?|changing)\b.*\b(?:titles?|task\s+titles?)\b"#, "Task Title Stability")
        ]
        for rule in directTitleRules where title.range(of: rule.pattern, options: .regularExpression) != nil {
            return rule.title
        }

        let attachmentPathPatterns = [
            #"(?i)^/.*?\.(?:png|jpe?g|jpeg|heic|webp|gif|pdf|mov|mp4|m4v)\b"#,
            #"(?i)(?:^|\s)/(?:Users|var|tmp|private|Applications|Volumes)/\S+"#
        ]
        for pattern in attachmentPathPatterns {
            title = title.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }

        let fillerPatterns = [
            #"(?i)^hey\s+(?:clicky\s+)?agent[,\s]+"#,
            #"(?i)^clicky\s+agent[,\s]+"#,
            #"(?i)^(?:can|could|would)\s+you\s+"#,
            #"(?i)^(?:please\s+)?(?:help\s+me\s+)?(?:do|make|handle|sort|take\s+care\s+of)\s+"#,
            #"(?i)^the\s+(?:updates?|changes?)\s+(?:we(?:'|’)ve|we\s+have|we\s+were)\s+(?:just\s+)?(?:been\s+)?talking\s+about[,\s]+"#,
            #"(?i)^(?:we(?:'|’)ve|we\s+have|we\s+were)\s+(?:just\s+)?(?:been\s+)?talking\s+about[,\s]+"#,
            #"(?i)^(?:to|for|about)\s+"#
        ]
        for pattern in fillerPatterns {
            title = title.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }

        title = title.replacingOccurrences(
            of: #"(?i)\b(?:please|just|maybe|basically|actually|kind\s+of|sort\s+of|you\s+know|everything\s+else)\b"#,
            with: " ",
            options: .regularExpression
        )
        title = title.replacingOccurrences(
            of: #"(?i)\b(?:can\s+you|could\s+you|would\s+you|we(?:'|’)ve|we\s+have|we\s+were|talking\s+about)\b"#,
            with: " ",
            options: .regularExpression
        )
        title = title.replacingOccurrences(
            of: #"(?i)\b(?:so\s+that|and\s+then|which\s+is\s+to|that\s+you)\b"#,
            with: " ",
            options: .regularExpression
        )
        title = title.replacingOccurrences(
            of: #"(?i)\b(?:shorten|remove|make|making|sound|sounding|turn|change|update|fix|clean\s+up)\b"#,
            with: " ",
            options: .regularExpression
        )
        title = title.replacingOccurrences(
            of: #"(?i)\b(?:the|a|an|this|that|it|them|you|your|then|also|with|from|into|and|or|but|for|of|to|in|on|as|is|are|be|have|has|had|asked)\b"#,
            with: " ",
            options: .regularExpression
        )
        title = title.replacingOccurrences(
            of: #"(?i)\b(?:find|out|why|when|sure|use|uses?|using|start|starts|started|starting|speak|speaks|speaking|say|says|saying|read|reads|reading|whole|full|long|name|version|words?|thing|stuff|phrases?|responses?)\b"#,
            with: " ",
            options: .regularExpression
        )

        let words = title
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { word in
                guard !word.isEmpty else { return false }
                return word.count > 1 || word.rangeOfCharacter(from: .decimalDigits) != nil
            }
            .prefix(5)

        let cleaned = words
            .map { word in word.prefix(1).uppercased() + word.dropFirst().lowercased() }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleaned.isEmpty else { return "Agent Task" }
        guard cleaned.count > 44 else { return cleaned }
        let endIndex = cleaned.index(cleaned.startIndex, offsetBy: 44)
        let prefix = String(cleaned[..<endIndex])
        if let lastSpace = prefix.lastIndex(of: " "), lastSpace > prefix.startIndex {
            return String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return prefix.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Build the spoken/displayed acknowledgement for a freshly invoked
    /// agent task. Keep it generic so OpenClicky does not speak the task
    /// name back to the user; the compact title remains visual-only in the
    /// dock and task history.
    private static func acknowledgementForAgentInstruction(_ _: String) -> String {
        "got it — i’ll get on with that in the background."
    }

    static func nextAgentDockAccentTheme(existingCount: Int) -> ClickyAccentTheme {
        let accentThemes: [ClickyAccentTheme] = [.blue, .mint, .rose, .amber, .white]
        return accentThemes[existingCount % accentThemes.count]
    }

    private func updateAgentDockItem(for sessionID: UUID, status: CodexAgentSessionStatus) {
        guard let deps = dependencies else { return }
        defer { refreshCursorAgentTaskLabel() }

        guard let itemIndex = deps.agentOrchestratorDockItems.lastIndex(where: { $0.sessionID == sessionID }) else { return }
        let session = deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID })
        let activitySummary = session?.latestActivitySummary
        let activityDisplaySummary = session?.latestActivityDisplaySummary ?? activitySummary
        let stageLabel = session?.progressStage.label ?? (status == .starting ? "Starting" : "Working")
        let suggestedNextActions = session?.latestResponseCard?.suggestedNextActions ?? []
        let activityStatusLines = Self.agentDockActivityStatusLines(for: session, fallback: activitySummary)
        let responseDisplaySummary = Self.agentDockResponseDisplaySummary(for: session)
        let displayActivity = responseDisplaySummary ?? activityDisplaySummary ?? activityStatusLines.last ?? activitySummary
        let trimmedActivitySummary = displayActivity?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasActivitySummary = trimmedActivitySummary?.isEmpty == false

        deps.agentOrchestratorDockItems[itemIndex].progressStageLabel = stageLabel
        deps.agentOrchestratorDockItems[itemIndex].progressStepText = hasActivitySummary ? trimmedActivitySummary : nil
        deps.agentOrchestratorDockItems[itemIndex].activityStatusLines = activityStatusLines
        deps.agentOrchestratorDockItems[itemIndex].suggestedNextActions = suggestedNextActions

        switch status {
        case .starting:
            deps.agentOrchestratorDockItems[itemIndex].status = .starting
            // Only overwrite the caption when we actually have real assistant
            // activity. Otherwise preserve the existing caption (the user's
            // acknowledgement message) instead of replacing it with the
            // generic "An agent is getting ready." placeholder. When neither
            // is present, leave caption nil so the view can render its own
            // streaming "thinking" affordance.
            if let displayActivity, hasActivitySummary {
                deps.agentOrchestratorDockItems[itemIndex].caption = displayActivity
            }
        case .running:
            deps.agentOrchestratorDockItems[itemIndex].status = .running
            // Same rationale as .starting — never replace the caption with
            // "An agent is working on this." Leave nil to surface the
            // animated thinking indicator until real tokens stream in.
            if let displayActivity, hasActivitySummary {
                deps.agentOrchestratorDockItems[itemIndex].caption = displayActivity
            }
        case .ready:
            // Codex briefly reports `.ready` after thread startup and before
            // the actual turn starts. Do not turn that preflight ready state
            // into "done"; assigning/queueing an agent is not task completion.
            let isCompletedTurn = session?.progressStage == .completed || responseDisplaySummary != nil
            guard isCompletedTurn else {
                // Preflight ready, even with the acknowledgement/activity text
                // we seeded at assignment time, should stay visibly queued or
                // working until a real completed turn arrives.
                return
            }
            if deps.agentOrchestratorDockItems[itemIndex].status == .running
                || deps.agentOrchestratorDockItems[itemIndex].status == .starting
                || (deps.agentOrchestratorDockItems[itemIndex].status == .failed && isCompletedTurn) {
                deps.agentOrchestratorDockItems[itemIndex].status = .done
                deps.agentOrchestratorDockItems[itemIndex].caption = "The agent has completed the task — \(displayActivity ?? activitySummary ?? "open the agent for details")"
                deps.agentOrchestratorDockItems[itemIndex].progressStageLabel = "Completed"
                deps.agentOrchestratorDockItems[itemIndex].progressStepText = displayActivity ?? activitySummary
            }
            completeAgentRequestTimingIfNeeded(sessionID: sessionID, status: "success")
            let completionSpeechSummary = Self.completionSpeechSummary(for: session, fallback: activitySummary)
            announceAgentCompletionIfNeeded(sessionID: sessionID, outcome: "success", summary: completionSpeechSummary)
        case .failed:
            deps.agentOrchestratorDockItems[itemIndex].status = .failed
            deps.agentOrchestratorDockItems[itemIndex].caption = activityDisplaySummary ?? "The agent stopped. Open the agent for details."
            deps.agentOrchestratorDockItems[itemIndex].progressStageLabel = "Stopped"
            deps.agentOrchestratorDockItems[itemIndex].progressStepText = activityDisplaySummary ?? activitySummary
            completeAgentRequestTimingIfNeeded(
                sessionID: sessionID,
                status: "failed",
                extra: [
                    "activitySummary": activitySummary ?? ""
                ]
            )
            let completionSpeechSummary = Self.completionSpeechSummary(for: session, fallback: activitySummary)
            announceAgentCompletionIfNeeded(sessionID: sessionID, outcome: "failed", summary: completionSpeechSummary)
        case .stopped:
            if session?.status != .stopped {
                break
            }
            let stopReason = session?.stopReason?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasExplicitStopReason = stopReason?.isEmpty == false
            if deps.agentOrchestratorDockItems[itemIndex].status == .starting,
               !hasExplicitStopReason {
                // New sessions publish their initial `.stopped` value once
                // the Combine observer is attached. That delivery can arrive
                // after the prompt has been queued, so `hasVisibleActivity`
                // is already true even though the agent has not actually
                // stopped. Do not convert that preflight value into an
                // immediate cancellation; wait for `.starting` / `.running`,
                // or for an explicit stop reason from a real stop action.
                break
            }
            let normalizedStopReason = stopReason?.isEmpty == false ? (stopReason ?? "") : "session_stopped"
            deps.agentOrchestratorDockItems[itemIndex].status = .failed
            if let summary = activitySummary,
               !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                deps.agentOrchestratorDockItems[itemIndex].caption = "Cancelled while: \(summary)"
                deps.agentOrchestratorDockItems[itemIndex].progressStepText = summary
            } else {
                deps.agentOrchestratorDockItems[itemIndex].caption = "The agent was cancelled (\(Self.prettyCancelReason(for: normalizedStopReason)))."
                deps.agentOrchestratorDockItems[itemIndex].progressStepText = Self.prettyCancelReason(for: normalizedStopReason)
            }
            deps.agentOrchestratorDockItems[itemIndex].progressStageLabel = "Stopped"
            completeAgentRequestTimingIfNeeded(
                sessionID: sessionID,
                status: "cancelled",
                extra: [
                    "activitySummary": activitySummary ?? "",
                    "cancelledAt": Date().ISO8601Format(),
                    "cancelReason": normalizedStopReason
                ]
            )
            announceAgentCompletionIfNeeded(
                sessionID: sessionID,
                outcome: "cancelled",
                summary: Self.prettyCancelReason(for: normalizedStopReason),
                cancelReason: normalizedStopReason
            )
            break
        }
        deps.agentOrchestratorScheduleWidgetSnapshotPublish()
    }

    private static func agentDockActivityStatusLines(for session: CodexAgentSession?, fallback: String?) -> [String] {
        var lines: [String] = []
        for line in session?.activityStatusLines ?? [] {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if lines.last != trimmed {
                lines.append(trimmed)
            }
        }
        if let fallback {
            let trimmedFallback = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedFallback.isEmpty, lines.last != trimmedFallback {
                lines.append(trimmedFallback)
            }
        }
        return Array(lines.suffix(8))
    }

    private static func agentDockResponseDisplaySummary(for session: CodexAgentSession?) -> String? {
        guard let raw = session?.latestResponseCard?.rawText else { return nil }
        let displayText = ClickyResponseCard.sanitizedDisplayText(from: raw, maximumCharacters: 1_200)
            .replacingOccurrences(
                of: #"(?im)^\s*TASK_TITLE\s*:\s*.*$"#,
                with: " ",
                options: .regularExpression
            )
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return displayText.isEmpty ? nil : displayText
    }

    private func refreshCursorAgentTaskLabel() {
        guard let deps = dependencies else { return }
        guard let item = deps.agentOrchestratorDockItems.reversed().first(where: { dockItem in
            dockItem.status == .starting || dockItem.status == .running
        }) else {
            clearAgentTaskBubbleText()
            return
        }

        let session = item.sessionID.flatMap { sessionID in
            deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID })
        }
        let nextLabel = Self.cursorAgentTaskLabel(for: item, session: session)
        guard !nextLabel.isEmpty else {
            clearAgentTaskBubbleText()
            return
        }

        deps.agentOrchestratorCursorOverlayState.agentTaskBubbleText = nextLabel
        scheduleAgentTaskBubbleClear(matching: nextLabel)
    }

    private func clearAgentTaskBubbleText() {
        guard let deps = dependencies else { return }
        agentTaskBubbleClearTask?.cancel()
        agentTaskBubbleClearTask = nil
        deps.agentOrchestratorCursorOverlayState.agentTaskBubbleText = nil
    }

    private func scheduleAgentTaskBubbleClear(matching label: String, after delay: TimeInterval = 3.0) {
        agentTaskBubbleClearTask?.cancel()
        agentTaskBubbleClearTask = Task { [weak self] in
            let nanoseconds = UInt64(max(0.2, delay) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            await MainActor.run {
                guard let self, let deps = self.dependencies, deps.agentOrchestratorCursorOverlayState.agentTaskBubbleText == label else { return }
                deps.agentOrchestratorCursorOverlayState.agentTaskBubbleText = nil
                self.agentTaskBubbleClearTask = nil
            }
        }
    }

    private static func cursorAgentTaskLabel(for item: ClickyAgentDockItem, session: CodexAgentSession?) -> String {
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = title.isEmpty ? "Agent task" : title
        let stageLabel = session?.progressStage.label ?? (item.status == .starting ? "Starting" : "Working")

        // The cursor bubble is only a transient cue; the dock/HUD owns detailed progress.
        // Keeping it title-based prevents long streamed status lines from wrapping into
        // clipped, ellipsis-heavy captions beside the cursor.
        return shortCursorAgentTaskLabel("\(stageLabel): \(fallbackTitle)")
    }

    private static func shortCursorAgentTaskLabel(_ text: String) -> String {
        let flattened = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        let maxCharacters = 64
        guard flattened.count > maxCharacters else { return flattened }

        let endIndex = flattened.index(flattened.startIndex, offsetBy: maxCharacters)
        let prefix = String(flattened[..<endIndex])
        if let lastSpace = prefix.lastIndex(of: " "), lastSpace > prefix.startIndex {
            return String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return prefix.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func completeAgentRequestTimingIfNeeded(
        sessionID: UUID,
        status: String,
        extra: [String: Any] = [:]
    ) {
        guard let deps = dependencies else { return }
        let timing = agentRequestTimingsBySessionID.removeValue(forKey: sessionID)
        let executionStartedAt = agentExecutionStartDatesBySessionID.removeValue(forKey: sessionID)
        // Drop the dedup signature for terminal sessions so the map can't
        // grow without bound across long-running OpenClicky sessions.
        lastAgentProgressNarrationSignatures.removeValue(forKey: sessionID)
        guard timing != nil || executionStartedAt != nil else { return }

        var fields = extra
        if status == "cancelled" {
            if fields["cancelledAt"] == nil {
                fields["cancelledAt"] = Date().ISO8601Format()
            }
            if fields["cancelReason"] == nil,
               let stoppedSession = deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID })?.stopReason,
               !stoppedSession.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fields["cancelReason"] = stoppedSession
            }
            fields["executionMethod"] = "CodexAgentSession.status"
            fields["executionStatus"] = "cancelled"
        }

        fields["sessionID"] = sessionID.uuidString
        fields["executor"] = "agent_mode"
        fields["executionMethod"] = fields["executionMethod"] as? String ?? "CodexAgentSession.status"
        fields["controller"] = "CodexAgentSession"
        markRequestCompleted(
            route: "agent.start",
            executionStartedAt: executionStartedAt,
            timing: timing,
            status: status,
            extra: fields
        )
    }

    /// Speaks a short completion line the first time a delegated agent
    /// reaches a terminal outcome. Suppresses duplicate announcements
    /// when Combine republishes, and avoids stepping on a voice response
    /// that's already mid-flight.
    private func announceAgentCompletionIfNeeded(
        sessionID: UUID,
        outcome: String,
        summary: String?,
        cancelReason: String? = nil
    ) {
        guard let deps = dependencies else { return }
        if lastNarratedAgentOutcomeBySessionID[sessionID] == outcome { return }
        lastNarratedAgentOutcomeBySessionID[sessionID] = outcome

        guard let session = deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID }) else { return }
        let taskTitle = Self.agentCompletionSpokenTaskTitle(for: session)

        // User-initiated cancellation: the user just clicked Stop / said
        // "cancel" — they already know what happened. Don't narrate it back.
        // Only system-initiated cancellations get spoken/notified (those would
        // otherwise be invisible to the user).
        if outcome == "cancelled", Self.isUserInitiatedCancelReason(cancelReason) {
            return
        }

        let trimmedSummary = summary?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let line: String
        switch outcome {
        case "cancelled":
            line = trimmedSummary.isEmpty
                ? "\(taskTitle) was cancelled"
                : "\(taskTitle) was cancelled \(Self.briefCompletionSummary(trimmedSummary))"
        case "failed":
            line = trimmedSummary.isEmpty
                ? "\(taskTitle) stopped"
                : "\(taskTitle) stopped \(Self.briefCompletionSummary(trimmedSummary))"
        default:
            line = trimmedSummary.isEmpty
                ? "\(taskTitle) is done"
                : "\(taskTitle) is done \(Self.briefCompletionSummary(trimmedSummary))"
        }

        let notificationTitle: String
        switch outcome {
        case "cancelled": notificationTitle = "Klick task cancelled"
        case "failed": notificationTitle = "Klick task stopped"
        default: notificationTitle = "Klick task done"
        }
        KlickDesktopNotificationCenter.shared.post(
            title: notificationTitle,
            body: line,
            threadID: "openclicky.agent.\(sessionID.uuidString)",
            playSound: outcome == "success",
            userInfo: [
                "source": "agent_completion",
                "sessionID": sessionID.uuidString,
                "outcome": outcome
            ]
        )

        guard AppBundleConfiguration.agentCompletionVoiceEnabled() else { return }

        // Skip narration if the user is mid-conversation with the voice
        // responder — the dock item still updates visually, and the desktop
        // notification now carries the update without talking over them.
        if deps.agentOrchestratorVoiceState == .listening { return }

        // Sequence behind any in-flight TTS or voice capture instead of
        // cutting in. The queued path is important: an agent can finish
        // while the user has already started the next push-to-talk turn,
        // and completion speech must not feed back into the microphone.
        // Previously this called `speakShortSystemResponse(line)` directly,
        // whose `interruptCurrentVoiceResponse()` would chop the
        // acknowledgement TTS mid-sentence when fast tasks completed
        // before the acknowledgement finished playing. Now we wait for
        // the audio device to go idle, then play the chime (success
        // only), then speak the announcement — so the success line is
        // always heard, never elided, and never overlaps prior audio.
        let playChime = (outcome == "success")
        speakSystemAnnouncementAfterCurrentTTS(line, for: sessionID, withChime: playChime)
    }

    private static func agentCompletionSpokenTaskTitle(for session: CodexAgentSession) -> String {
        let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != "Agent" else {
            return "the agent task"
        }
        return title
    }

    /// Queue a system announcement to play *after* any currently-playing
    /// TTS finishes. Polls `deps.agentOrchestratorIsVoiceTTSClientPlaying` rather than awaiting
    /// a Task, because the relevant signal is "audio device idle", not
    /// "Swift Task completed" — TTS playback can outlive its dispatching
    /// task by a few hundred milliseconds while audio buffers drain.
    ///
    /// When `withChime` is true, the agent-done chime is played first,
    /// followed by a settle gap, then the announcement. This is how
    /// success completion announces — chime, then the spoken summary.
    /// Play an agent-completion announcement. Chime first (if requested),
    /// then the spoken line. Anything currently playing is cut so the
    /// chime never overlaps speech and never gets cut by speech.
    private func speakSystemAnnouncementAfterCurrentTTS(
        _ line: String,
        for sessionID: UUID?,
        withChime: Bool = false
    ) {
        let previousTask = pendingSystemAnnouncementTask
        pendingSystemAnnouncementSessionID = sessionID
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            if let previousTask {
                _ = await previousTask.result
            }
            if let sessionID, self.silencedAgentSpeechSessionIDs.contains(sessionID) { return }
            if Task.isCancelled { return }
            guard await self.waitForSystemAnnouncementSlot(sessionID: sessionID) else { return }
            if let sessionID, self.silencedAgentSpeechSessionIDs.contains(sessionID) { return }
            if withChime {
                let chimeDuration = self.playAgentDoneChime()
                let settleSeconds = max(0.12, chimeDuration + 0.08)
                try? await Task.sleep(nanoseconds: UInt64(settleSeconds * 1_000_000_000))
                if Task.isCancelled { return }
                if let sessionID, self.silencedAgentSpeechSessionIDs.contains(sessionID) { return }
                guard await self.waitForSystemAnnouncementSlot(sessionID: sessionID) else { return }
            }
            self.speakingSystemAnnouncementSessionID = sessionID
            self.speakShortSystemResponse(line, interruptExisting: false)
            await self.waitForVoicePlaybackToIdle()
            if self.speakingSystemAnnouncementSessionID == sessionID {
                self.speakingSystemAnnouncementSessionID = nil
            }
            if self.pendingSystemAnnouncementSessionID == sessionID {
                self.pendingSystemAnnouncementTask = nil
                self.pendingSystemAnnouncementSessionID = nil
            }
        }
        pendingSystemAnnouncementTask = task
    }

    private func silenceAgentSpeech(for sessionID: UUID, reason: String) {
        guard let deps = dependencies else { return }
        var didSilenceSpeech = false
        silencedAgentSpeechSessionIDs.insert(sessionID)
        if pendingSystemAnnouncementSessionID == sessionID {
            pendingSystemAnnouncementTask?.cancel()
            pendingSystemAnnouncementTask = nil
            pendingSystemAnnouncementSessionID = nil
            didSilenceSpeech = true
        }
        if speakingSystemAnnouncementSessionID == sessionID {
            deps.agentOrchestratorInterruptCurrentVoiceResponse()
            speakingSystemAnnouncementSessionID = nil
            didSilenceSpeech = true
        }
        guard didSilenceSpeech else { return }
        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_task.speech_silenced",
            fields: [
                "sessionID": sessionID.uuidString,
                "reason": reason
            ]
        )
    }

    @MainActor
    private func waitForVoicePlaybackToIdle(maxWaitSeconds: TimeInterval = 8.0) async {
        guard let deps = dependencies else { return }
        let start = Date()
        while deps.agentOrchestratorIsAnyTTSPlaying || deps.agentOrchestratorIsOpenAIRealtimeSpeechPlaying || deps.agentOrchestratorIsDeepgramVoiceAgentPlaying {
            if Task.isCancelled { return }
            if Date().timeIntervalSince(start) >= maxWaitSeconds { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    @MainActor
    private func waitForSystemAnnouncementSlot(
        sessionID: UUID?,
        maxWaitSeconds: TimeInterval = 30.0
    ) async -> Bool {
        guard let deps = dependencies else { return false }
        let start = Date()
        while systemAnnouncementAudioWouldCollideWithVoiceInput {
            if Task.isCancelled { return false }
            if let sessionID, silencedAgentSpeechSessionIDs.contains(sessionID) { return false }
            if Date().timeIntervalSince(start) >= maxWaitSeconds {
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "internal",
                    event: "openclicky.agent_completion.speech_deferred_timeout",
                    fields: [
                        "sessionID": sessionID?.uuidString ?? "",
                        "voiceState": String(describing: deps.agentOrchestratorVoiceState),
                        "dictationInProgress": deps.agentOrchestratorIsDictationInProgress,
                        "realtimeCaptureActive": deps.agentOrchestratorIsRealtimeBidirectionalVoiceCaptureActive,
                        "ttsPlaying": deps.agentOrchestratorIsVoiceTTSClientPlaying
                    ]
                )
                return false
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return true
    }

    @MainActor
    private var systemAnnouncementAudioWouldCollideWithVoiceInput: Bool {
        guard let deps = dependencies else { return false }
        if deps.agentOrchestratorIsAnyTTSPlaying || deps.agentOrchestratorIsOpenAIRealtimeSpeechPlaying || deps.agentOrchestratorIsDeepgramVoiceAgentPlaying { return true }
        if deps.agentOrchestratorIsDictationInProgress { return true }
        if deps.agentOrchestratorIsRealtimeBidirectionalVoiceCaptureActive { return true }
        switch deps.agentOrchestratorVoiceState {
        case .listening, .processing, .responding:
            return true
        case .idle:
            return false
        }
    }

    /// Play the bundled "agent-done" chime via NSSound on a system
    /// audio channel separate from TTS. Caller is responsible for
    /// timing this so it doesn't overlap in-flight TTS.
    @discardableResult
    private func playAgentDoneChime() -> TimeInterval {
        guard let url = Bundle.main.url(forResource: "agent-done", withExtension: "mp3") else {
            return 0.55
        }
        guard let sound = NSSound(contentsOf: url, byReference: false) else {
            return 0.55
        }
        sound.play()
        return sound.duration > 0 ? sound.duration : 0.55
    }

    /// Trims an agent activity summary to a sentence-length spoken line.
    /// Activity summaries can be multi-line tool output; we want one
    /// short clause for TTS.
    private static func prettyCancelReason(for reason: String) -> String {
        let normalized = reason
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch normalized {
        case "", "unknown", "session_stopped":
            return "session was stopped"
        case "agent.cancel_current", "agent.cancel":
            return "the user requested cancellation"
        case "agent.cancel_all":
            return "all agents were cancelled"
        case "agent_dock_stop":
            return "dock stop"
        case "response_card_dismissed":
            return "response card dismissed"
        case "api_key_reconfigured":
            return "API configuration changed"
        case "model_changed":
            return "model changed"
        default:
            return reason
        }
    }

    /// Whether a cancellation reason was *initiated by the user* (Stop
    /// click, "cancel" voice command, dismiss response card). Those
    /// cancellations should be silent — the user already knows. Only
    /// system-initiated cancellations (API key changed, model changed,
    /// session externally stopped with no other context) get spoken.
    private static func isUserInitiatedCancelReason(_ reason: String?) -> Bool {
        guard let reason = reason?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !reason.isEmpty else {
            return false
        }
        switch reason {
        case "agent_dock_stop",
             "agent.cancel",
             "agent.cancel_current",
             "agent.cancel_all",
             "response_card_dismissed":
            return true
        case "api_key_reconfigured",
             "model_changed",
             "session_stopped",
             "unknown":
            return false
        default:
            // For anything else, default to "system" — user-initiated
            // reasons are explicit and known. Unknown reasons get a
            // narration so the user can find out what happened.
            return false
        }
    }

    private static func briefCompletionSummary(_ summary: String) -> String {
        cleanedNaturalSpeech(summary, maxLength: 180)
    }

    /// For completion TTS, use a short cleaned final-response summary after
    /// the compact task title. Do not read the whole task or result aloud.
    private static func completionSpeechSummary(
        for session: CodexAgentSession?,
        fallback: String?
    ) -> String? {
        if let raw = session?.latestResponseCard?.rawText {
            var text = ClickyResponseCard.sanitizedDisplayText(from: raw, maximumCharacters: 10_000)
            text = text.replacingOccurrences(
                of: #"(?im)^\s*TASK_TITLE\s*:\s*.*$"#,
                with: " ",
                options: .regularExpression
            )
            text = text.components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                let maxSpokenLength = 180
                let cleaned = cleanedNaturalSpeech(text, maxLength: maxSpokenLength)
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "outgoing",
                    event: "openclicky.agent_completion.speech_budget",
                    fields: [
                        "rawLength": raw.count,
                        "sanitizedLength": text.count,
                        "spokenLength": cleaned.count,
                        "maxLength": maxSpokenLength
                    ]
                )
                return cleaned.isEmpty ? nil : cleaned
            }
        }
        if let fallback {
            let maxSpokenLength = 180
            let cleaned = cleanedNaturalSpeech(fallback, maxLength: maxSpokenLength)
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "outgoing",
                event: "openclicky.agent_completion.speech_budget",
                fields: [
                    "rawLength": fallback.count,
                    "sanitizedLength": fallback.count,
                    "spokenLength": cleaned.count,
                    "maxLength": maxSpokenLength,
                    "source": "fallback"
                ]
            )
            return cleaned.isEmpty ? nil : cleaned
        }
        return nil
    }

    /// Sanitizes assistant text into short, natural spoken English for TTS.
    /// Removes paths/filenames and punctuation-heavy fragments that sound
    /// robotic when read aloud.
    private static func cleanedNaturalSpeech(_ text: String, maxLength: Int) -> String {
        var value = text
        value = trimmedCompletionSpeechBeforeTechnicalTail(value)
        value = value.replacingOccurrences(
            of: #"(?is)\s+(?:in|at|under|inside)\s+`?(?:/Users|/Volumes|~)/[^\s,;:()\[\]{}<>"]+`?"#,
            with: " ",
            options: .regularExpression
        )
        value = value.replacingOccurrences(of: #"(?i)\b(?:/Users|/Volumes|~)/[^\s,;:()\[\]{}<>"]+"#, with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"(?i)\b\S+\.(swift|md|json|jsonl|toml|yaml|yml|txt|csv|ts|tsx|js|jsx|py|sh)\b"#, with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"`[^`]*`"#, with: " ", options: .regularExpression)
        value = Self.naturallyBoundedCompletionSpeech(value, maxLength: maxLength)
        value = value.replacingOccurrences(of: #"[#*_>\[\]\(\)\{\}:;|\\/]+"#, with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"[-–—]+"#, with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"[.!?,]+"#, with: " ", options: .regularExpression)
        value = value.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard value.count > maxLength else { return value }
        let endIndex = value.index(value.startIndex, offsetBy: maxLength)
        let prefix = String(value[..<endIndex])
        if let lastSpace = prefix.lastIndex(of: " "), lastSpace > prefix.startIndex {
            return String(prefix[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return prefix.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Keeps spoken task-completion summaries from sounding like the
    /// audio was cut off. Prefer a real sentence boundary; when the
    /// only available text is long, end with a deliberate handoff to
    /// the on-screen task transcript instead of stopping mid-thought.
    private static func naturallyBoundedCompletionSpeech(_ text: String, maxLength: Int) -> String {
        let flattened = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard flattened.count > maxLength else { return flattened }

        let limitIndex = flattened.index(flattened.startIndex, offsetBy: maxLength)
        let prefix = String(flattened[..<limitIndex])
        let minimumBoundary = flattened.index(
            flattened.startIndex,
            offsetBy: min(70, max(0, flattened.count - 1))
        )
        if let sentenceBreak = prefix.lastIndex(where: { ".!?".contains($0) }),
           sentenceBreak >= minimumBoundary {
            return String(prefix[...sentenceBreak]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let suffix = " Details are in the task."
        let allowedPrefixLength = max(40, maxLength - suffix.count)
        let allowedIndex = prefix.index(prefix.startIndex, offsetBy: min(prefix.count, allowedPrefixLength))
        let boundedPrefix = String(prefix[..<allowedIndex])
        if let lastComma = boundedPrefix.lastIndex(where: { ",;".contains($0) }),
           lastComma > boundedPrefix.startIndex {
            return String(boundedPrefix[..<lastComma]).trimmingCharacters(in: .whitespacesAndNewlines) + suffix
        }
        if let lastSpace = boundedPrefix.lastIndex(of: " "), lastSpace > boundedPrefix.startIndex {
            return String(boundedPrefix[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines) + suffix
        }
        return boundedPrefix.trimmingCharacters(in: .whitespacesAndNewlines) + suffix
    }

    /// Agent final replies often include useful transcript detail like
    /// "Verified with `swiftc -parse` and `git diff --check`". That is good
    /// on-screen, but TTS used to read up to "verified with" and then lose the
    /// code-like command names. Stop before those verification tails so the
    /// spoken completion stays natural.
    private static func trimmedCompletionSpeechBeforeTechnicalTail(_ text: String) -> String {
        var value = text
        let technicalTailPatterns = [
            #"(?is)\s*(?:[,.]\s*)?(?:and\s+)?(?:I\s+)?verified\s+(?:it\s+)?with\s+`?(?:swiftc|git|xcodebuild|swift|npm|pnpm|yarn|pytest|python|cargo)\b.*$"#,
            #"(?is)\s*(?:[,.]\s*)?(?:and\s+)?verified\s+with\s+`?(?:swiftc|git|xcodebuild|swift|npm|pnpm|yarn|pytest|python|cargo)\b.*$"#,
            #"(?is)\s*(?:[,.]\s*)?(?:and\s+)?(?:I\s+)?(?:checked|tested)\s+(?:it\s+)?with\s+`?(?:swiftc|git|xcodebuild|swift|npm|pnpm|yarn|pytest|python|cargo)\b.*$"#,
            #"(?is)\s*(?:[,.]\s*)?(?:and\s+)?(?:I\s+)?verified\b[^.!?]*(?:swiftc|git\s+diff|diff\s+--check|xcodebuild|npm|pnpm|yarn|pytest|python|cargo)\b.*$"#
        ]
        for pattern in technicalTailPatterns {
            value = value.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func openAgentDockItem(_ itemID: UUID) {
        guard let deps = dependencies else { return }
        guard deps.agentOrchestratorIsAdvancedModeEnabled else {
            prepareVoiceFollowUpForAgentDockItem(itemID)
            return
        }
        if let sessionID = deps.agentOrchestratorDockItems.first(where: { $0.id == itemID })?.sessionID {
            selectCodexAgentSession(sessionID)
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "internal",
                event: "openclicky.agent_overlay.opened_selection_only",
                fields: [
                    "source": "agent_overlay_open",
                    "sessionID": sessionID.uuidString
                ]
            )
            deps.agentOrchestratorShowMainInterfacePanel(focusedAgentSessionID: sessionID)
            return
        }
        deps.agentOrchestratorShowMainInterfacePanel(focusedAgentSessionID: nil)
    }

    func closeAgentDockPanel() {
        guard let deps = dependencies else { return }
        deps.agentOrchestratorHideDockWindow()
    }

    func dismissAgentDockItem(_ itemID: UUID) {
        guard let deps = dependencies else { return }
        // The dock/menu "Archive" affordance should archive the underlying
        // task, not just hide its visual parked/menu item. Menu-bar task
        // items may be synthesized directly from Codex sessions, so their
        // item ID is the session ID and there may be no matching dock item.
        if let sessionID = deps.agentOrchestratorDockItems.first(where: { $0.id == itemID })?.sessionID
            ?? deps.agentOrchestratorCodexSessions.first(where: { $0.id == itemID })?.id {
            cancelPendingAgentDockItemRemoval(for: sessionID)
            archiveSession(sessionID, allowIncomplete: true)
            return
        }

        // Unsessioned completed cues are visual-only; remove those directly.
        deps.agentOrchestratorDockItems.removeAll { $0.id == itemID }
        if deps.agentOrchestratorDockItems.isEmpty {
            deps.agentOrchestratorHideDockWindow()
        }
        deps.agentOrchestratorScheduleWidgetSnapshotPublish()
    }

    func stopAgentDockItem(_ itemID: UUID) {
        guard let deps = dependencies else { return }
        if let stoppedSessionID = deps.agentOrchestratorDockItems.first(where: { $0.id == itemID })?.sessionID
            ?? deps.agentOrchestratorCodexSessions.first(where: { $0.id == itemID })?.id {
            cancelAgentTask(sessionID: stoppedSessionID, removeDockItems: true, reason: "agent_dock_stop")
            lastNarratedAgentOutcomeBySessionID.removeValue(forKey: stoppedSessionID)
        } else {
            deps.agentOrchestratorDockItems.removeAll { $0.id == itemID }
            if deps.agentOrchestratorDockItems.isEmpty {
                deps.agentOrchestratorHideDockWindow()
            }
            deps.agentOrchestratorScheduleWidgetSnapshotPublish()
        }
    }

    func prepareVoiceFollowUpForAgentDockItem(_ itemID: UUID) {
        guard let deps = dependencies else { return }
        guard let sessionID = deps.agentOrchestratorDockItems.first(where: { $0.id == itemID })?.sessionID else {
            deps.agentOrchestratorPrepareForVoiceFollowUp()
            return
        }
        armVoiceFollowUpTarget(sessionID, source: "agent_overlay_voice_button")
        deps.agentOrchestratorPrepareForVoiceFollowUp()
    }

    func armVoiceFollowUpTarget(_ sessionID: UUID, source: String) {
        pendingAgentVoiceFollowUpSessionID = sessionID
        pendingAgentVoiceFollowUpCreatedAt = Date()
        pendingAgentVoiceFollowUpSource = source
        selectCodexAgentSession(sessionID)
        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "internal",
            event: "openclicky.agent_followup.voice_target_armed",
            fields: [
                "source": source,
                "sessionID": sessionID.uuidString,
                "ttlSeconds": Int(Self.pendingAgentVoiceFollowUpTTL)
            ]
        )
    }

    func showTextFollowUpForAgentDockItem(_ itemID: UUID) {
        guard let deps = dependencies else { return }
        guard let sessionID = deps.agentOrchestratorDockItems.first(where: { $0.id == itemID })?.sessionID else { return }
        showTextFollowUpForAgentSession(sessionID)
    }

    func showTextFollowUpForAgentSession(_ sessionID: UUID) {
        guard let deps = dependencies else { return }
        selectCodexAgentSession(sessionID)
        deps.agentOrchestratorShowNotchTextInput { [weak self] submittedText in
            self?.submitTextFollowUp(submittedText, toAgentSessionID: sessionID)
        }
    }

    private func submitTextFollowUp(_ submittedText: String, toAgentSessionID sessionID: UUID) {
        guard let deps = dependencies else { return }
        let trimmedText = submittedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return }
        guard let session = deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID }) else {
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "error",
                event: "openclicky.agent_followup.missing_session",
                fields: [
                    "source": "agent_text_followup",
                    "sessionID": sessionID.uuidString,
                    "instructionLength": trimmedText.count
                ]
            )
            return
        }
        let timing = deps.agentOrchestratorBeginRequestTiming(source: "agent_text_followup", text: trimmedText)
        let executionStartedAt = markRequestExecutionStarted(
            route: "agent.followup",
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.submitPromptFromUI",
                "controller": "CodexAgentSession",
                "source": "agent_text_followup",
                "sessionID": session.id.uuidString,
                "title": session.title,
                "instructionLength": trimmedText.count
            ]
        )
        submitAgentPrompt(trimmedText, to: session)
        lastAgentContextSessionID = session.id
        markRequestCompleted(
            route: "agent.followup",
            executionStartedAt: executionStartedAt,
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.submitPromptFromUI",
                "controller": "CodexAgentSession",
                "source": "agent_text_followup",
                "sessionID": session.id.uuidString,
                "title": session.title,
                "model": session.resolvedModel
            ]
        )
        if deps.agentOrchestratorIsAdvancedModeEnabled {
            deps.agentOrchestratorShowMainInterfacePanel(focusedAgentSessionID: session.id)
        }
    }

    func attachDroppedAgentFiles(_ urls: [URL], toAgentDockItem itemID: UUID, source: String) {
        guard let deps = dependencies else { return }
        let standardizedURLs = urls
            .map(\.standardizedFileURL)
            .filter(\.isFileURL)
        guard !standardizedURLs.isEmpty else { return }
        guard let sessionID = deps.agentOrchestratorDockItems.first(where: { $0.id == itemID })?.sessionID,
              let session = deps.agentOrchestratorCodexSessions.first(where: { $0.id == sessionID }) else {
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "error",
                event: "openclicky.agent_attachment_drop.missing_session",
                fields: [
                    "source": source,
                    "itemID": itemID.uuidString,
                    "attachmentCount": standardizedURLs.count
                ]
            )
            return
        }

        let prompt = Self.agentAttachmentPrompt(for: standardizedURLs)
        let timing = deps.agentOrchestratorBeginRequestTiming(source: source, text: prompt)
        let executionStartedAt = markRequestExecutionStarted(
            route: "agent.followup",
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.submitPromptFromUI",
                "controller": "CodexAgentSession",
                "source": source,
                "sessionID": session.id.uuidString,
                "title": session.title,
                "attachmentCount": standardizedURLs.count
            ]
        )

        selectCodexAgentSession(session.id)
        submitAgentPrompt(prompt, to: session)
        lastAgentContextSessionID = session.id

        markRequestCompleted(
            route: "agent.followup",
            executionStartedAt: executionStartedAt,
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.submitPromptFromUI",
                "controller": "CodexAgentSession",
                "source": source,
                "sessionID": session.id.uuidString,
                "title": session.title,
                "model": session.resolvedModel,
                "attachmentCount": standardizedURLs.count
            ]
        )

        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "incoming",
            event: "openclicky.agent_attachment_drop.received",
            fields: [
                "source": source,
                "sessionID": session.id.uuidString,
                "attachmentCount": standardizedURLs.count
            ]
        )
    }

    private static func agentAttachmentPrompt(for urls: [URL]) -> String {
        let attachmentLines = urls.enumerated().map { index, url in
            "\(index + 1). \(agentAttachmentKindLabel(for: url)): \(url.path)"
        }.joined(separator: "\n")

        return """
        Please review the attached file(s).

        Klick dropped attachments:
        \(attachmentLines)
        """.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func agentAttachmentKindLabel(for url: URL) -> String {
        let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "bmp"]
        return imageExtensions.contains(url.pathExtension.lowercased()) ? "Image" : "Document"
    }

    static func conversationSource(forAgentPromptSource source: String) -> KlickConversationSource {
        let normalized = source.lowercased()
        if normalized.contains("chat_workspace") {
            return .chatWindow
        }
        if normalized.contains("panel_chat") || normalized.contains("home_chat") {
            return .panelChat
        }
        if normalized.contains("panel_agent") || normalized.contains("connect_tab") {
            return .panelAgent
        }
        if normalized.contains("panel_ask") {
            return .quickAsk
        }
        return .agentTask
    }

    @discardableResult
    func submitNewAgentTaskFromUI(_ prompt: String, source: String = "agent_new_task_prompt") -> BrowserWorkspaceAgentSessionProtocol? {
        guard let deps = dependencies else { return nil }
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else { return nil }
        var taskPrompt = trimmedPrompt
        if deps.agentOrchestratorIsRawTransportDiagnosticEvent(trimmedPrompt) {
            // Typed/pasted prompts that mix user intent with log evidence
            // are real tasks; only refuse pure transport echo that yields
            // no analysis instruction.
            guard let logInstruction = deps.agentOrchestratorLogEvidenceAnalysisInstruction(from: trimmedPrompt) else {
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "incoming",
                    event: "openclicky.agent_task.raw_transport_event_ignored",
                    fields: [
                        "source": source,
                        "instructionPreview": deps.agentOrchestratorVoiceArchiveSnippet(trimmedPrompt, limit: 240)
                    ]
                )
                speakShortSystemResponse("that looks like an internal Klick runtime event, not a task.")
                return nil
            }
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "incoming",
                event: "openclicky.agent_task.log_evidence_rescued",
                fields: [
                    "source": source,
                    "instructionPreview": deps.agentOrchestratorVoiceArchiveSnippet(trimmedPrompt, limit: 240)
                ]
            )
            taskPrompt = logInstruction
        }

        let timing = deps.agentOrchestratorBeginRequestTiming(source: source, text: trimmedPrompt)
        deps.agentOrchestratorActiveRequestTiming = timing
        defer { deps.agentOrchestratorActiveRequestTiming = nil }

        let executionStartedAt = markRequestExecutionStarted(
            route: "agent.new_task",
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CompanionManager.createAndLaunchCodexAgentSession",
                "controller": "CompanionManager",
                "source": source,
                "instructionLength": trimmedPrompt.count
            ]
        )

        let launchPrompt = resolvedNewAgentTaskPrompt(from: taskPrompt)

        let isRestricted = source == "browser_workspace_untrusted_context"
        let session = createAndLaunchCodexAgentSession(
            title: self.shortAgentInstructionSummary(launchPrompt),
            prompt: launchPrompt,
            includeScreenContext: !isRestricted && CompanionManager.shouldAttachScreenContext(to: launchPrompt),
            restrictedExecutionPolicy: isRestricted
        )
        session.conversationSource = Self.conversationSource(forAgentPromptSource: source)
        agentRequestTimingsBySessionID[session.id] = timing
        agentExecutionStartDatesBySessionID[session.id] = executionStartedAt

        KlickMessageLogStore.shared.append(
            lane: "agent",
            direction: "outgoing",
            event: "openclicky.agent_task.created",
            fields: [
                "executor": "agent_mode",
                "executionMethod": "CompanionManager.createAndLaunchCodexAgentSession",
                "controller": "CompanionManager",
                "model": session.resolvedModel,
                "sessionID": session.id.uuidString,
                "title": session.title,
                "instruction": launchPrompt,
                "originalInstruction": trimmedPrompt,
                "requestID": timing.requestID,
                "source": source
            ]
        )

        markRequestStageCompleted(
            route: "agent.new_task",
            stage: "agent_queued",
            stageStartedAt: executionStartedAt,
            timing: timing,
            status: "queued",
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CompanionManager.createAndLaunchCodexAgentSession",
                "controller": "CompanionManager",
                "source": source,
                "sessionID": session.id.uuidString,
                "title": session.title,
                "model": session.resolvedModel
            ]
        )
        return session
    }

    func submitAgentPromptFromUI(_ prompt: String) {
        guard let deps = dependencies else { return }
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else { return }
        let timing = deps.agentOrchestratorBeginRequestTiming(source: "agent_hud_prompt", text: trimmedPrompt)
        deps.agentOrchestratorActiveRequestTiming = timing
        defer { deps.agentOrchestratorActiveRequestTiming = nil }
        if handleAgentSelectionRequestIfNeeded(from: trimmedPrompt, source: "agent_hud_prompt") {
            return
        }

        if !Self.shouldSendAgentHUDPromptStraightToAgent(trimmedPrompt),
           deps.agentOrchestratorHandleDirectComputerUseRequest(from: trimmedPrompt, source: "agent_hud_prompt") {
            KlickMessageLogStore.shared.append(
                lane: "agent",
                direction: "incoming",
                event: "openclicky.agent_prompt.intercepted_native_cua",
                fields: [
                    "source": "agent_hud_prompt",
                    "instruction": trimmedPrompt,
                    "requestID": timing.requestID
                ]
            )
            return
        }

        guard KlickHarnessAccess.hasAgentExecutionBackend else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.submitAgentPromptFromUI"]
            )
            return
        }

        let executionStartedAt = markRequestExecutionStarted(
            route: "agent.followup",
            timing: timing,
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.submitPromptFromUI",
                "controller": "CodexAgentSession",
                "source": "agent_hud_prompt",
                "sessionID": deps.agentOrchestratorCurrentSession.id.uuidString,
                "title": deps.agentOrchestratorCurrentSession.title,
                "instructionLength": trimmedPrompt.count
            ]
        )
        if deps.agentOrchestratorCurrentSession.isTurnActiveForChatQueue {
            deps.agentOrchestratorCurrentSession.submitPromptFromUI(trimmedPrompt, screenContext: nil)
        } else {
            stageDashboardAgentSubmission(prompt: trimmedPrompt, session: deps.agentOrchestratorCurrentSession)
            submitAgentPrompt(trimmedPrompt, to: deps.agentOrchestratorCurrentSession)
        }
        markRequestStageCompleted(
            route: "agent.followup",
            stage: "prompt_queued",
            stageStartedAt: executionStartedAt,
            timing: timing,
            status: "queued",
            extra: [
                "executor": "agent_mode",
                "executionMethod": "CodexAgentSession.submitPromptFromUI",
                "controller": "CodexAgentSession",
                "source": "agent_hud_prompt",
                "sessionID": deps.agentOrchestratorCurrentSession.id.uuidString,
                "title": deps.agentOrchestratorCurrentSession.title,
                "model": deps.agentOrchestratorCurrentSession.resolvedModel
            ]
        )
    }

    private static func shouldSendAgentHUDPromptStraightToAgent(_ prompt: String) -> Bool {
        let lineBreakCount = prompt.reduce(0) { partial, character in
            partial + (character.isNewline ? 1 : 0)
        }
        guard lineBreakCount > 0 else { return false }

        let normalized = prompt.lowercased()
        let pastedDiagnosticSignals = [
            "[openclickylog]",
            "openclicky:",
            "voice.realtime_bidirectional",
            "codex.rpc",
            "nw_read_request_report",
            "error domain=",
            "throwing -",
            "failed!"
        ]
        return pastedDiagnosticSignals.contains { normalized.contains($0) }
    }

    /// Keeps chat-driven turns aligned with the same corner-dock UX as
    /// voice starts: hoverable dock card and a quick buddy flight to the
    /// parking corner before returning to the user's cursor.
    func stageDashboardAgentSubmission(prompt: String, session: CodexAgentSession) {
        guard let deps = dependencies else { return }
        let summary = self.shortAgentInstructionSummary(prompt)
        let activity = "Starting \(summary)"
        let screen = deps.agentOrchestratorAgentDockTargetScreen()
        deps.agentOrchestratorClearDetectedElementLocation()

        let spawnAccentTheme: ClickyAccentTheme
        let spawnDockItemID: UUID
        if let itemIndex = deps.agentOrchestratorDockItems.lastIndex(where: { $0.sessionID == session.id }) {
            deps.agentOrchestratorDockItems[itemIndex].title = summary
            deps.agentOrchestratorDockItems[itemIndex].userInstruction = prompt
            deps.agentOrchestratorDockItems[itemIndex].status = .starting
            deps.agentOrchestratorDockItems[itemIndex].progressStageLabel = "Starting"
            deps.agentOrchestratorDockItems[itemIndex].progressStepText = activity
            deps.agentOrchestratorDockItems[itemIndex].activityStatusLines = [activity]
            deps.agentOrchestratorDockItems[itemIndex].caption = "on it."
            spawnAccentTheme = deps.agentOrchestratorDockItems[itemIndex].accentTheme
            spawnDockItemID = deps.agentOrchestratorDockItems[itemIndex].id
        } else {
            let accentTheme = Self.nextAgentDockAccentTheme(existingCount: deps.agentOrchestratorDockItems.count)
            let dockItem = ClickyAgentDockItem(
                id: UUID(),
                sessionID: session.id,
                title: summary,
                userInstruction: prompt,
                accentTheme: accentTheme,
                status: .starting,
                progressStageLabel: "Starting",
                progressStepText: activity,
                activityStatusLines: [activity],
                caption: "on it.",
                suggestedNextActions: [],
                createdAt: Date()
            )
            deps.agentOrchestratorDockItems.append(dockItem)
            if deps.agentOrchestratorDockItems.count > 6 {
                deps.agentOrchestratorDockItems.removeFirst(deps.agentOrchestratorDockItems.count - 6)
            }
            spawnAccentTheme = accentTheme
            spawnDockItemID = dockItem.id
        }

        deps.agentOrchestratorRefreshAgentDockFollowBehavior()
        deps.agentOrchestratorScheduleWidgetSnapshotPublish()

        if let screen {
            deps.agentOrchestratorShowDockWindow(onScreen: screen)
        } else {
            deps.agentOrchestratorShowDockWindow(onScreen: nil)
        }
        deps.agentOrchestratorAnimateAgentSpawnProxyFromCursorToDock(accentTheme: spawnAccentTheme, dockItemID: spawnDockItemID)
    }

    func submitAgentPrompt(
        _ prompt: String,
        to session: CodexAgentSession,
        includeScreenContext: Bool = true,
        attachPendingVoiceCircle: Bool = false
    ) {
        guard let deps = dependencies else { return }
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else { return }
        guard KlickHarnessAccess.hasAgentExecutionBackend else {
            KlickMessageLogStore.shared.append(
                lane: "computer-use",
                direction: "internal",
                event: "codex_runtime_missing.skipped",
                fields: ["caller": "CompanionManager.submitAgentPrompt"]
            )
            return
        }

        lastAgentContextSessionID = session.id
        deps.agentOrchestratorActiveSessionID = session.id
        let baselinePasteboardChangeCount = NSPasteboard.general.changeCount
        let forceClipboardSelection = CompanionManager.shouldForceAgentClipboardSelection(for: trimmedPrompt)
        KlickApplicationUsageLogStore.shared.recordFrontmostApplication(source: "agent_prompt")
        Task {
            // Agent allocation should not make the main OpenClicky panel feel
            // frozen. Stage the dock card synchronously, then let the run loop
            // render pending panel/window changes before screen-context capture
            // and Codex process startup begin.
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(120))

            let effectiveIncludeScreenContext = includeScreenContext && !session.usesRestrictedExecutionPolicy

            // A freehand selection is scoped to the voice turn that explicitly
            // requested it. Typed HUD and delayed background prompts must never
            // inherit a prior sensitive crop.
            if attachPendingVoiceCircle,
               effectiveIncludeScreenContext,
               deps.agentOrchestratorHandoffQueue.allSatisfy({ !$0.selection.hasFreehandPath }),
               let circleHandoff = await deps.agentOrchestratorConsumePendingCircleSelectHandoff(instruction: trimmedPrompt) {
                deps.agentOrchestratorQueueHandoffRegion(selection: circleHandoff.selection, imageData: circleHandoff.imageData)
            }

            let screenContext = effectiveIncludeScreenContext ? await deps.agentOrchestratorPrepareAgentScreenContextForNextTurn(
                minimumPasteboardChangeCount: baselinePasteboardChangeCount,
                forceClipboardSelection: forceClipboardSelection
            ) : nil
            if !effectiveIncludeScreenContext {
                KlickMessageLogStore.shared.append(
                    lane: "agent",
                    direction: "internal",
                    event: "openclicky.agent_screen_context.skipped",
                    fields: [
                        "reason": session.usesRestrictedExecutionPolicy ? "restricted_execution_policy" : "text_only_agent_turn",
                        "sessionID": session.id.uuidString,
                        "instructionLength": trimmedPrompt.count
                    ]
                )
            }
            session.submitPromptFromUI(trimmedPrompt, screenContext: screenContext)
        }
    }
}
